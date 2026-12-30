#!/bin/sh
# Give both the GUI suite and the socket check a short, private home and config roots.
set -eu
case "$#:${2-}" in
    1:) language=en; set -- "$1" --desk-delivery ;;
    2:--panel) language=${AGENT_NOTCH_LANG:-ru} ;;
    *) exit 2 ;;
esac
case "$1" in
  /*) binary=$1 ;;
   *) binary="$PWD/$1" ;;
esac
test -x "$binary"
umask 077
root=$(mktemp -d /private/tmp/and.XXXXXX)
trap 'rm -rf -- "$root"' EXIT
mkdir -p "$root/.claude/projects" "$root/.claude/sessions" "$root/.codex/sessions" \
  "$root/.zcode/cli/db" "$root/tmp" "$root/config" "$root/cache" "$root/data" "$root/state"
cd "$root"
env -i PATH=/usr/bin:/bin AGENT_NOTCH_LANG="$language" AN_DESK_DELIVERY_ROOT="$root" \
  HOME="$root" CFFIXED_USER_HOME="$root" TMPDIR="$root/tmp" \
  XDG_CONFIG_HOME="$root/config" XDG_CACHE_HOME="$root/cache" \
  XDG_DATA_HOME="$root/data" XDG_STATE_HOME="$root/state" \
  CLAUDE_CONFIG_DIR="$root/.claude" CODEX_HOME="$root/.codex" ZCODE_STORAGE_DIR="$root/.zcode" \
  "$binary" "$2"
if [ "$2" = --panel ] && [ -e "$root/Library/Application Support/AgentsNotch/decisions.jsonl" ]; then
    echo "FAIL The panel suite recorded a decision in its home directory" >&2
    exit 1
fi
