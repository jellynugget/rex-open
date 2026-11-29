#!/usr/bin/env bash
# End-to-end check against your running Rex. It loads open.lua in a `rex do`
# script, with an "app" that only echoes, so nothing opens on your screen:
#
#   1. open_dir finds the folder of a real terminal pane.
#   2. The picker list for this repo has "Open on GitHub" when origin is on
#      GitHub.
#
#   bash test/e2e.sh [SESSION]   # the first session if none is given
#
# The list itself (rex.ui.pick) and the key mode need a key press in the app,
# so try cmd+o and cmd+shift+o by hand after ./install.sh.

set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

rex_bin=$(command -v rex || true)
if [[ -z $rex_bin ]]; then
  rex_bin="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
fi
[[ -x $rex_bin ]] || { echo "!! rex not found"; exit 1; }

session=${1:-$("$rex_bin" ls --json | python3 -c 'import json,sys; d=json.load(sys.stdin); d=d.get("sessions",d) if isinstance(d,dict) else d; print(d[0]["session_id"])')}
block=$("$rex_bin" block ls -s "$session" --json | python3 -c '
import json, sys
d = json.load(sys.stdin)
d = d.get("blocks", d) if isinstance(d, dict) else d
print(next(b["block_id"] for b in d if "com.superlogical.terminal" in json.dumps(b)))')

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/e2e.lua" <<'EOF'
local M = dofile(os.getenv("OPEN_LUA")).setup{
  default = "echo", default_key = false, pick_key = false,
  settings_file = os.getenv("SETTINGS_FILE"),
  apps = { echo = { cmd = { "/bin/echo" } } },
}
rex.action{ name = "e2e_items", title = "e2e", run = function(ctx)
  local ids = {}
  for _, item in ipairs(M.picker_items(os.getenv("REPO_DIR"))) do ids[#ids + 1] = item.id end
  return table.concat(ids, ",")
end }
EOF

failed=0
export SETTINGS_FILE="$tmp/settings.json"
result=$(OPEN_LUA="$root/open.lua" "$rex_bin" "do" -b "$block" "$tmp/e2e.lua" --action open_dir)
echo "open_dir: $result"
if [[ $result == *'"opened":"/'* ]]; then echo "  ok   found the pane's folder"; else echo "  FAIL no folder"; failed=1; fi

items=$(OPEN_LUA="$root/open.lua" REPO_DIR="$root" "$rex_bin" "do" -b "$block" "$tmp/e2e.lua" --action e2e_items)
echo "list for $root: $items"
origin=$(git -C "$root" remote get-url origin 2>/dev/null || true)
if [[ $origin == *github.com* ]]; then
  if [[ $items == *github* ]]; then echo "  ok   Open on GitHub is offered"; else echo "  FAIL no Open on GitHub"; failed=1; fi
else
  echo "  skip this repo has no GitHub origin"
fi

exit $failed
