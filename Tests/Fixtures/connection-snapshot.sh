#!/bin/sh
# A connection preview must leave every externally configured vendor folder untouched.
set -eu
fixture=$(mktemp -d /tmp/notch-preview.XXXXXX)
trap 'rm -rf "$fixture"' EXIT
export CLAUDE_CONFIG_DIR="$fixture/roots/claude" CODEX_HOME="$fixture/roots/codex" ZCODE_STORAGE_DIR="$fixture/roots/zcode"
mkdir -p "$CLAUDE_CONFIG_DIR" "$CODEX_HOME" "$ZCODE_STORAGE_DIR/cli/db"
for file in "$CLAUDE_CONFIG_DIR/settings.json" "$CODEX_HOME/hooks.json" "$ZCODE_STORAGE_DIR/cli/config.json"; do
  printf '{"local": true}\n' > "$file"
done
printf 'original store' > "$ZCODE_STORAGE_DIR/cli/db/db.sqlite"
cp -R "$fixture/roots" "$fixture/before"
AN_CONNECTION_SHOT=1 "$1" --snapshot-settings "$fixture/preview.png"
test -s "$fixture/preview.png"
diff -qr "$fixture/before" "$fixture/roots"
echo 'OK connection snapshot respects custom config folders'
