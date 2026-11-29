#!/bin/sh
# Install rex-open into Rex's config folder.
#
#   ./install.sh             link the file and load it
#   ./install.sh --uninstall remove it again
#
# The file is symlinked, not copied, so edits in this repo take effect after
# `rex config reload`.
set -eu

REPO="$(cd "$(dirname "$0")" && pwd)"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rex"
INIT="$CONFIG_DIR/init.lua"
REQUIRE='require("open").setup()'
FILES="open.lua"

find_rex() {
  if command -v rex >/dev/null 2>&1; then command -v rex; return; fi
  app="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
  if [ -x "$app" ]; then echo "$app"; return; fi
  echo ""
}

reload() {
  rex_bin="$(find_rex)"
  if [ -z "$rex_bin" ]; then
    echo "Could not find the rex command. Run 'rex config reload' yourself."
    return
  fi
  "$rex_bin" config check "$INIT"
  "$rex_bin" config reload
}

if [ "${1:-}" = "--uninstall" ]; then
  for f in $FILES; do
    if [ -L "$CONFIG_DIR/$f" ]; then rm "$CONFIG_DIR/$f"; echo "removed $CONFIG_DIR/$f"; fi
  done
  if [ -f "$CONFIG_DIR/.open-settings.json" ]; then
    rm "$CONFIG_DIR/.open-settings.json"
    echo "removed the settings in $CONFIG_DIR/.open-settings.json"
  fi
  if [ -f "$INIT" ]; then
    # Every require("open") line, with or without setup options, whose call
    # ends on the same line. A call spread over several lines is left alone,
    # since removing only its first line would break init.lua.
    { grep -vE '^[[:space:]]*require\("open"\)(\.setup(\(\)|\(?\{.*\}\)?))?[[:space:]]*;?[[:space:]]*$' "$INIT" || true; } > "$INIT.tmp"
    if ! cmp -s "$INIT" "$INIT.tmp"; then echo "removed require(\"open\") from $INIT"; fi
    mv "$INIT.tmp" "$INIT"
    if grep -qF 'require("open")' "$INIT"; then
      echo "$INIT still mentions require(\"open\"); remove that by hand."
    fi
  fi
  reload
  exit 0
fi

mkdir -p "$CONFIG_DIR"

for f in $FILES; do
  target="$CONFIG_DIR/$f"
  if [ -e "$target" ] && [ ! -L "$target" ]; then
    mv "$target" "$target.bak"
    echo "backed up existing $target to $target.bak"
  fi
  ln -sfn "$REPO/$f" "$target"
  echo "linked $target -> $REPO/$f"
done

# Leave init.lua alone if it already calls setup, perhaps with options.
if [ ! -f "$INIT" ] || ! grep -qF 'require("open").setup' "$INIT"; then
  echo "$REQUIRE" >> "$INIT"
  echo "added $REQUIRE to $INIT"
fi

reload
echo "Done. In Rex, press cmd+o to choose an app, or cmd+shift+o for the default app."
