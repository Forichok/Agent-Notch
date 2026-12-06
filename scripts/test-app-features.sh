#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/checks
# SettingsModels.swift is compiled in: the stored settings shapes are checked against the module the app ships with.
xcrun swiftc -O -I build/obj -L build/obj -lNotchCore \
  -o .build/checks/app-feature-checks Tests/AppFeatureChecks/main.swift Sources/AgentsNotch/SettingsModels.swift
.build/checks/app-feature-checks
