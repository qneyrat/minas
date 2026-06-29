#!/bin/sh
# minas statusline — visibility layer
#
# Two lines:
#   1) [mode badge] · folder · branch/worktree · model·effort · context · plan usage · tasks
#   2) git diff summary (files changed + names), shown live as Claude edits
#
# The permission mode and the task list are NOT in the statusline stdin JSON, so
# they are read from per-session state files written by .claude/hooks/minas-capture.sh:
#   ~/.claude/.minas-state/<session_id>.mode   <- current permission_mode
#   ~/.claude/.minas-state/<session_id>.todos  <- "<done>/<total>\t<current task>"
#
# ANSI 256 colours, discreet separators, threshold-coloured gauges.

input=$(cat)

# ---------------------------------------------------------------------------
# Colour helpers
# ---------------------------------------------------------------------------
ESC=$(printf '\033')
RST="${ESC}[0m"
B="${ESC}[1m"
D="${ESC}[2m"
c() { printf "%s[38;5;%sm" "$ESC" "$1"; }   # 256-colour foreground
SEP="${D}${ESC}[38;5;240m│${RST}"           # discreet separator

# Colour by percentage: green < 50, yellow < 80, red otherwise
pct_color() {
  v=$(printf "%.0f" "${1:-0}")
  if   [ "$v" -ge 80 ]; then printf 196
  elif [ "$v" -ge 50 ]; then printf 220
  else                       printf 78
  fi
}

# Format a target epoch as "Xd Yh" / "Xh Ym" / "Xm"
fmt_reset() {
  now=$(date +%s)
  diff=$(( ${1:-0} - now ))
  [ "$diff" -lt 0 ] && diff=0
  d=$((diff / 86400)); h=$(((diff % 86400) / 3600)); m=$(((diff % 3600) / 60))
  if   [ "$d" -gt 0 ]; then printf "%dd %dh" "$d" "$h"
  elif [ "$h" -gt 0 ]; then printf "%dh %dm" "$h" "$m"
  else                      printf "%dm" "$m"
  fi
}

# ---------------------------------------------------------------------------
# Field extraction
# ---------------------------------------------------------------------------
cwd=$(echo "$input"     | jq -r '.cwd // .workspace.current_dir // empty')
dir=$(basename "$cwd" 2>/dev/null)
session=$(echo "$input" | jq -r '.session_id // empty')
branch=$(git -C "$cwd" --no-optional-locks symbolic-ref --short HEAD 2>/dev/null)

wt_name=$(echo "$input" | jq -r '.worktree.name // empty')
model=$(echo "$input"   | jq -r '.model.display_name // empty')
effort=$(echo "$input"  | jq -r '.effort.level // empty')

used=$(echo "$input"  | jq -r '.context_window.total_input_tokens // empty')
total=$(echo "$input" | jq -r '.context_window.context_window_size // empty')
pct=$(echo "$input"   | jq -r '.context_window.used_percentage // empty')

usage_5h=$(echo "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty')
usage_7d=$(echo "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty')
reset_5h=$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // empty')
reset_7d=$(echo "$input" | jq -r '.rate_limits.seven_day.resets_at // empty')

STATE_DIR="$HOME/.claude/.minas-state"
mode=""
todos_done=""; todos_total=""; todos_cur=""
if [ -n "$session" ]; then
  [ -f "$STATE_DIR/$session.mode" ] && mode=$(cat "$STATE_DIR/$session.mode" 2>/dev/null)
  if [ -f "$STATE_DIR/$session.todos" ]; then
    todos_done=$(cut -f1 "$STATE_DIR/$session.todos" 2>/dev/null)
    todos_total=$(cut -f2 "$STATE_DIR/$session.todos" 2>/dev/null)
    todos_cur=$(cut -f3 "$STATE_DIR/$session.todos" 2>/dev/null)
  fi
fi
# Default to plan: minas boots every session in defaultMode "plan".
[ -z "$mode" ] && mode="plan"

# ---------------------------------------------------------------------------
# Build line 1
# ---------------------------------------------------------------------------
parts=""
add() { [ -z "$parts" ] && parts="$1" || parts="$parts  ${SEP}  $1"; }

# Permission-mode badge (prominent, first)
case "$mode" in
  plan)              add "$(c 213)${B}◆ PLAN${RST}" ;;
  acceptEdits)       add "$(c 220)${B}▲ ACCEPT${RST}" ;;
  bypassPermissions) add "$(c 196)${B}⚠ BYPASS${RST}" ;;
  *)                 add "$(c 78)${B}● EXEC${RST}" ;;
esac

# Folder
[ -n "$dir" ] && add "$(c 39)${B}${dir}${RST}"

# Branch + worktree
if [ -n "$branch" ] || [ -n "$wt_name" ]; then
  seg="$(c 213)⎇ ${branch:-?}${RST}"
  [ -n "$wt_name" ] && seg="$seg $(c 208)⑂${wt_name}${RST}"
  add "$seg"
fi

# Model · effort
if [ -n "$model" ] || [ -n "$effort" ]; then
  seg="$(c 114)${model}${RST}"
  [ -n "$effort" ] && seg="$seg $(c 245)·${RST} $(c 109)${effort}${RST}"
  add "$seg"
fi

# Context (threshold-coloured)
if [ -n "$used" ] && [ -n "$total" ] && [ -n "$pct" ]; then
  used_k=$(echo "$used $total" | awk '{printf "%dk/%dk", $1/1000, $2/1000}')
  pct_fmt=$(printf "%.0f" "$pct")
  cc=$(pct_color "$pct")
  add "$(c 245)ctx${RST} $(c "$cc")${used_k} ${pct_fmt}%${RST}"
fi

# Plan usage (Pro/Max only)
if [ -n "$usage_5h" ] || [ -n "$usage_7d" ]; then
  u5=$(printf "%.0f" "${usage_5h:-0}"); c5=$(pct_color "$u5")
  u7=$(printf "%.0f" "${usage_7d:-0}"); c7=$(pct_color "$u7")
  seg="$(c 245)usage${RST} $(c "$c5")5h ${u5}%${RST}"
  [ -n "$reset_5h" ] && seg="$seg ${D}$(c 117)↻$(fmt_reset "$reset_5h")${RST}"
  seg="$seg $(c 245)·${RST} $(c "$c7")7d ${u7}%${RST}"
  [ -n "$reset_7d" ] && seg="$seg ${D}$(c 117)↻$(fmt_reset "$reset_7d")${RST}"
  add "$seg"
fi

# Task progress
if [ -n "$todos_total" ] && [ "$todos_total" != "0" ]; then
  tc=78
  [ "$todos_done" != "$todos_total" ] && tc=220
  seg="$(c "$tc")☑ ${todos_done:-0}/${todos_total}${RST}"
  [ -n "$todos_cur" ] && seg="$seg $(c 245)▶${RST} $(c 252)${todos_cur}${RST}"
  add "$seg"
fi

# ---------------------------------------------------------------------------
# Build line 2 — live git diff
# ---------------------------------------------------------------------------
line2=""
if [ -n "$branch" ]; then
  shortstat=$(git -C "$cwd" --no-optional-locks diff --shortstat 2>/dev/null)
  if [ -n "$shortstat" ]; then
    files=$(echo "$shortstat" | grep -oE '[0-9]+ file' | grep -oE '[0-9]+')
    ins=$(echo "$shortstat"   | grep -oE '[0-9]+ insertion' | grep -oE '[0-9]+')
    del=$(echo "$shortstat"   | grep -oE '[0-9]+ deletion'  | grep -oE '[0-9]+')
    line2="$(c 245)Δ${RST} $(c 252)${files:-0} files${RST}"
    [ -n "$ins" ] && line2="$line2 $(c 78)+${ins}${RST}"
    [ -n "$del" ] && line2="$line2 $(c 203)−${del}${RST}"
    # Append up to 6 changed file names
    names=$(git -C "$cwd" --no-optional-locks diff --name-only 2>/dev/null \
            | head -6 | awk '{print}' ORS=' ' | sed 's/ $//')
    [ -n "$names" ] && line2="$line2 ${SEP} $(c 109)${names}${RST}"
    [ "${files:-0}" -gt 6 ] && line2="$line2 $(c 245)…${RST}"
  fi
fi

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------
printf "%s" "$parts"
[ -n "$line2" ] && printf "\n%s" "$line2"
