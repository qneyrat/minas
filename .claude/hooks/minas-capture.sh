#!/bin/sh
# minas state-capture hook — feeds the statusline's plan-mode badge and task tracker.
#
# Wired (in .claude/settings.json) to UserPromptSubmit, PostToolUse (matcher
# "TodoWrite|ExitPlanMode") and Stop. Reads the hook JSON on stdin and writes
# per-session state files that
# .claude/statusline.sh reads back:
#   ~/.claude/.minas-state/<session_id>.mode    <- permission_mode
#   ~/.claude/.minas-state/<session_id>.todos   <- "<done>\t<total>\t<current task>"
#
# Why a hook: the statusline stdin JSON exposes neither permission_mode nor todos,
# but every hook event does. The hook is the only place to capture them.
#
# Why not PostToolUse "*": mode only changes at plan-approval (ExitPlanMode) or a
# manual shift+tab, and UserPromptSubmit + Stop already bracket every turn — so
# firing on every tool was ~90% no-op. The narrow matcher keeps the badge fresh
# while dropping hundreds of needless invocations per session.
#
# Emits nothing on stdout and always exits 0, so it never interferes with other
# hooks the host project may have wired to the same events.

input=$(cat 2>/dev/null)
[ -z "$input" ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0

# Single jq call for all scalar fields — avoids 3× process startup overhead.
parsed=$(printf '%s' "$input" | jq -r '[.session_id//"", .permission_mode//"", .tool_name//"", (.hook_event_name//"")] | @tsv' 2>/dev/null)
session=$(printf '%s' "$parsed" | cut -f1)
[ -z "$session" ] && exit 0

STATE_DIR="$HOME/.claude/.minas-state"
[ -d "$STATE_DIR" ] || mkdir -p "$STATE_DIR" 2>/dev/null || exit 0

mode=$(printf '%s'  "$parsed" | cut -f2)
tool=$(printf '%s'  "$parsed" | cut -f3)
event=$(printf '%s' "$parsed" | cut -f4)

# Atomic write: stage into a temp file in the same dir, then rename. rename(2) is
# atomic on one filesystem, so the statusline (which reads these files concurrently,
# unsynchronised) never sees an empty or half-written file.
write_atomic() {
  tmp="$1.tmp.$$"
  cat > "$tmp" 2>/dev/null && mv -f "$tmp" "$1" 2>/dev/null || rm -f "$tmp" 2>/dev/null
}

# 1) Always capture the current permission mode.
if [ -n "$mode" ]; then
  printf '%s' "$mode" | write_atomic "$STATE_DIR/$session.mode"
fi

# 2) On TodoWrite, capture the task list as "<done>\t<total>\t<current>".
# content is free-text and last, so strip tab/newline/CR from it — otherwise a tab
# would add a phantom field and a newline would split the single-line .todos file.
if [ "$tool" = "TodoWrite" ]; then
  printf '%s' "$input" | jq -r '
    (.tool_input.todos // [])              as $t
    | ($t | length)                        as $total
    | ([$t[] | select(.status=="completed")] | length) as $done
    | ([$t[] | select(.status=="in_progress")] | first) as $cur
    | "\($done)\t\($total)\t\((($cur.content) // "") | gsub("[\t\n\r]";" "))"
  ' 2>/dev/null | write_atomic "$STATE_DIR/$session.todos"
fi

# 3) Prune state files older than ~2 days — only on Stop to avoid per-call overhead.
[ "$event" = "Stop" ] && find "$STATE_DIR" -type f -mtime +2 -delete 2>/dev/null

exit 0
