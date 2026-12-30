#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

loopback=false
case "$#:${1:-}" in
  0:) ;;
  1:--loopback) loopback=true ;;
  *) echo "Usage: $0 [--loopback]" >&2; exit 2 ;;
esac

out=.build/checks-mobile
mkdir -p "$out"
compile_mobile() {
  xcrun swiftc -j 4 -module-cache-path "$out/ModuleCache" "$@"
}
compile_mobile -parse-as-library -module-name NotchCore -enable-testing \
  -emit-module -emit-module-path "$out/NotchCore.swiftmodule" \
  -emit-library -static -o "$out/libNotchCore.a" Sources/NotchCore/*.swift

status=0
for check in Tests/MobileChecks/*Checks.swift; do
  name=$(basename "$check" .swift)
  set -- "$check"
  case "$name" in
    ComputerChecks)
      set -- "$@" Mobile/Widget/Computer.swift Mobile/Shared/Board.swift Mobile/Shared/Labels.swift \
        Mobile/Shared/Pocket.swift Mobile/Shared/PocketKeychain.swift ;;
    ListingChecks) set -- "$@" Mobile/Shared/Board.swift ;;
    PocketChecks|ImportChecks) set -- "$@" Mobile/Shared/Pocket.swift Mobile/App/Incoming.swift Tests/MobileChecks/TestVault.swift ;;
    PublishingChecks) set -- "$@" Sources/AgentsNotch/MobilePublish.swift ;;
    QRChecks) set -- "$@" Sources/AgentsNotch/MobileQR.swift ;;
    VisitsChecks)
      set -- "$@" Mobile/App/Visits.swift Mobile/Shared/Board.swift Mobile/Shared/Labels.swift \
        Mobile/Shared/Pocket.swift Mobile/Shared/PocketKeychain.swift Tests/MobileChecks/TestVault.swift ;;
  esac
  # Xcode compiles shared sources in the app target. Import the testable core
  # for every file here so those same sources can link against the static library.
  if ! compile_mobile -parse-as-library -I "$out" -L "$out" -lNotchCore \
      -Xfrontend -testable-import-module -Xfrontend NotchCore -o "$out/$name" "$@"; then
    status=1
    continue
  fi
  if [ "$loopback" = false ] && { [ "$name" = TransportChecks ] || [ "$name" = QRChecks ]; }; then
    echo "Compiled $name. Pass --loopback for the pairing check (Core Image and 127.0.0.1)."
    continue
  fi
  "$out/$name" || status=1
done
python3 Tests/MobileChecks/install_checks.py || status=1
exit "$status"
