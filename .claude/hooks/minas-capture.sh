#!/bin/sh
# minas state-capture hook — feeds the statusline's plan-mode badge and task tracker.
#
# Wired (in .claude/settings.json) to UserPromptSubmit, PostToolUse (matcher "*")
# and Stop. Reads the hook JSON on stdin and writes per-session state files that
# .claude/statusline.sh reads back:
#   ~/.claude/.minas-state/<session_id>.mode    <- permission_mode
#   ~/.claude/.minas-state/<session_id>.todos   <- "<done>\t<total>\t<current task>"
#
# Why a hook: the statusline stdin JSON exposes neither permission_mode nor todos,
# but every hook event does. The hook is the only place to capture them.
#
# Emits nothing on stdout and always exits 0, so it never interferes with other
# hooks the host project may have wired to the same events.

input=$(cat 2>/dev/null)
[ -z "$input" ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0

session=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)
[ -z "$session" ] && exit 0

STATE_DIR="$HOME/.claude/.minas-state"
mkdir -p "$STATE_DIR" 2>/dev/null || exit 0

# 1) Always capture the current permission mode.
mode=$(printf '%s' "$input" | jq -r '.permission_mode // empty' 2>/dev/null)
if [ -n "$mode" ]; then
  printf '%s' "$mode" > "$STATE_DIR/$session.mode" 2>/dev/null
fi

# 2) On TodoWrite, capture the task list as "<done>\t<total>\t<current>".
tool=$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null)
if [ "$tool" = "TodoWrite" ]; then
  printf '%s' "$input" | jq -r '
    (.tool_input.todos // [])              as $t
    | ($t | length)                        as $total
    | ([$t[] | select(.status=="completed")] | length) as $done
    | ([$t[] | select(.status=="in_progress")] | first) as $cur
    | "\($done)\t\($total)\t\(($cur.content) // "")"
  ' 2>/dev/null > "$STATE_DIR/$session.todos"
fi

# 3) Prune state files older than ~2 days so the dir cannot grow unbounded.
find "$STATE_DIR" -type f -mtime +2 -delete 2>/dev/null

exit 0
