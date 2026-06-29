#!/usr/bin/env bash
set -euo pipefail

# minas installer — copies the kit (1 skill + 6 agents + settings) into the
# current project. Run it from a local checkout; cd into your target project
# first, then run /path/to/minas/install.sh.
#
#   install.sh                     auto-detect: install from this checkout
#   install.sh --source <kit-dir>  install from an explicit kit directory
#
# Deep-merges .claude/settings.json into an existing one (your keys win;
# privacy deny patterns are unioned). Other kit files are overwritten.
# Zero dependencies — Node.js >= 20 for the resolver.

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'

SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]:-}" ]; then
  SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

SRC_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --source) SRC_DIR="${2:-}"; shift 2 ;;
    --source=*) SRC_DIR="${1#--source=}"; shift ;;
    -h|--help)
      echo "Usage: install.sh [--source <kit-dir>]"
      echo "  Installs into the current directory. cd into your target project first."
      exit 0 ;;
    *) echo "  Unknown argument: $1 (try --help)"; exit 1 ;;
  esac
done

echo ""
echo "  minas installer"
echo "  ─────────────────"
echo ""

command -v node >/dev/null 2>&1 || { echo "  Error: Node.js >= 20 required."; exit 1; }

# Resolve the kit source.
if [ -z "$SRC_DIR" ] && [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/manifest.json" ]; then
  SRC_DIR="$SCRIPT_DIR"
fi
if [ -z "$SRC_DIR" ] || [ ! -f "$SRC_DIR/manifest.json" ] || [ ! -f "$SRC_DIR/resolve-manifest.mjs" ]; then
  echo "  Error: no kit source found. Run from a minas checkout or pass --source <kit-dir>."
  exit 1
fi
SRC_DIR="$(cd -P "$SRC_DIR" && pwd)"
if [ "$SRC_DIR" = "$(pwd -P)" ]; then
  echo "  Error: target is the kit source itself. cd into your project first."
  exit 1
fi
echo -e "  Source: ${CYAN}$SRC_DIR${NC}"

MANIFEST_JSON="$(node "$SRC_DIR/resolve-manifest.mjs" --root "$SRC_DIR" --json)"
[ -n "$MANIFEST_JSON" ] || { echo "  Error: failed to resolve manifest."; exit 1; }

VERSION="$(printf '%s' "$MANIFEST_JSON" | node -e "console.log(JSON.parse(require('fs').readFileSync(0,'utf8')).version)")"
FILES="$(printf '%s' "$MANIFEST_JSON" | node -e "JSON.parse(require('fs').readFileSync(0,'utf8')).files.forEach(f=>console.log(f))")"
MERGE_FILES="$(printf '%s' "$MANIFEST_JSON" | node -e "JSON.parse(require('fs').readFileSync(0,'utf8')).merge.forEach(f=>console.log(f))")"
COPY_IF_MISSING="$(printf '%s' "$MANIFEST_JSON" | node -e "JSON.parse(require('fs').readFileSync(0,'utf8')).copyIfMissing.forEach(f=>console.log(f))")"

echo "  Installing kit v$VERSION..."

INSTALLED=0; MERGED=0; KEPT=0
in_list() { while IFS= read -r x; do [ "$1" = "$x" ] && return 0; done <<< "$2"; return 1; }

while IFS= read -r file; do
  [ -z "$file" ] && continue

  if in_list "$file" "$MERGE_FILES" && [ -f "$file" ]; then
    # Deep-merge settings: existing keys win, deny arrays are unioned.
    node -e '
      const fs=require("fs");
      const isObj=v=>v&&typeof v==="object"&&!Array.isArray(v);
      const merge=(base,over)=>{const o={...base};for(const k of Object.keys(over)){
        if(Array.isArray(base[k]))o[k]=[...new Set([...base[k],...(Array.isArray(over[k])?over[k]:[])])];
        else if(isObj(base[k])&&isObj(over[k]))o[k]=merge(base[k],over[k]);
        else o[k]=over[k];}return o;};
      const kit=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));
      const usr=JSON.parse(fs.readFileSync(process.argv[2],"utf8"));
      const dest=process.argv[2], tmp=dest+".minas-tmp-"+process.pid;
      fs.writeFileSync(tmp,JSON.stringify(merge(kit,usr),null,2)+"\n");
      fs.renameSync(tmp,dest);
    ' "$SRC_DIR/$file" "$file"
    MERGED=$((MERGED+1)); continue
  fi

  if in_list "$file" "$COPY_IF_MISSING" && [ -f "$file" ]; then
    KEPT=$((KEPT+1)); continue
  fi

  mkdir -p "$(dirname "$file")"
  cp "$SRC_DIR/$file" "$file"
  INSTALLED=$((INSTALLED+1))
done <<< "$FILES"

for _sh in .claude/hooks/*.sh .claude/statusline.sh; do
  [ -f "$_sh" ] && chmod +x "$_sh"
done

AGENTS=$(ls .claude/agents/*.md 2>/dev/null | wc -l | tr -d ' ')
SKILLS=$(ls -d .claude/skills/*/ 2>/dev/null | wc -l | tr -d ' ')

echo ""
echo -e "  ${GREEN}Install complete.${NC} (v$VERSION)"
echo -e "    ${CYAN}Agents${NC}: $AGENTS   ${CYAN}Skills${NC}: $SKILLS   ${CYAN}Files${NC}: $INSTALLED copied"
[ "$MERGED" -gt 0 ] && echo -e "    ${CYAN}settings.json${NC}: merged (your keys preserved)"
[ "$KEPT" -gt 0 ] && echo -e "    ${CYAN}Existing${NC}: $KEPT kept"
echo ""
echo "  Next: run 'claude' — the session starts in read-only plan mode."
echo "  Try: /clarify \"your vague idea\""
echo ""
