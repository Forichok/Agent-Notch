#!/bin/sh
set -eu

fail() {
    printf '%s\n' 'Orca check failed.' >&2
    exit 1
}

cd "$(dirname "$0")/.." 2>/dev/null || fail
mkdir -p .build/orca-adapter 2>/dev/null || fail
build_dir=$(mktemp -d .build/orca-adapter/probe.XXXXXX 2>/dev/null) || fail
trap 'rm -f "$build_dir/check" && rmdir "$build_dir"' 0

xcrun swiftc -module-cache-path .build/orca-adapter/module-cache -o "$build_dir/check" \
    Sources/NotchCore/OrcaSnapshot.swift scripts/OrcaProbe/main.swift >/dev/null 2>&1 || fail
"$build_dir/check" "$@"
