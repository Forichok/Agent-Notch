#!/bin/sh
# Run in a macOS GUI session after scripts/build.sh has compiled NotchCore.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/checks
sparkle=$(./scripts/fetch-sparkle.sh)
files=$(find Sources/AgentsNotch -name '*.swift' ! -name main.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macos14.0 -F "$sparkle" -framework Sparkle \
  -Xlinker -rpath -Xlinker "$sparkle" -I build/obj -L build/obj -lNotchCore \
  -o .build/checks/panel-checks $files Tests/PanelChecks/*.swift
AGENT_NOTCH_LANG=ru sh Tests/Fixtures/desk-delivery.sh .build/checks/panel-checks --panel
sh Tests/Fixtures/desk-delivery.sh .build/checks/panel-checks
sh Tests/Fixtures/connection-snapshot.sh build/AgentsNotch.app/Contents/MacOS/AgentsNotch
