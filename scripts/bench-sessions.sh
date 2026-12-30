#!/bin/sh
# No network or installed app. Compile identical harnesses against the two source trees.
set -eu
cd "$(dirname "$0")/.."
BASE=${BENCH_BASE:-origin/master}
ROOT=$(mktemp -d /private/tmp/an06-bench.XXXXXX)
printf 'Benchmark files: %s\n' "$ROOT"
mkdir -p "$ROOT/baseline" "$ROOT/cache"
BASE=$(git rev-parse --verify "$BASE^{commit}")
git archive -o "$ROOT/sources.tar" "$BASE" Sources/NotchCore
tar -xf "$ROOT/sources.tar" -C "$ROOT/baseline"
compile_baseline() {
  xcrun swiftc -O -whole-module-optimization "$@" -module-cache-path "$ROOT/cache" -o "$ROOT/before" \
    "$ROOT"/baseline/Sources/NotchCore/*.swift scripts/SessionBenchmark/main.swift
}
# Use the same event workload on both sides when the baseline already shipped it.
SCANNER="$ROOT/baseline/Sources/NotchCore/LogScanner.swift"
if grep -q 'let activeLogInterval:' "$ROOT/baseline/Sources/NotchCore/FileWatcher.swift" 2>/dev/null; then
  compile_baseline -D EVENT_SCANNER -D ACTIVE_LOGS -D ACTIVE_LOG_INTERVAL
elif grep -q 'let activeLogs =' "$ROOT/baseline/Sources/NotchCore/FileWatcher.swift" 2>/dev/null; then
  compile_baseline -D EVENT_SCANNER -D ACTIVE_LOGS
elif grep -q 'var watchDatabasePath:' "$SCANNER"; then
  compile_baseline -D EVENT_SCANNER
elif grep -q 'var watchRootPaths:' "$SCANNER"; then
  compile_baseline -D EVENT_SCANNER -D PRE_WAL_WATCHER
else
  compile_baseline
fi
xcrun swiftc -O -whole-module-optimization -D EVENT_SCANNER -D ACTIVE_LOGS -D ACTIVE_LOG_INTERVAL -module-cache-path "$ROOT/cache" -o "$ROOT/after" \
  Sources/NotchCore/*.swift scripts/SessionBenchmark/main.swift
python3 scripts/bench-sessions.py --root "$ROOT" --base "$BASE" "$@"
