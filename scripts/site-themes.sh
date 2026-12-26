#!/bin/sh
# Regenerate the website panels on macOS with cwebp and the app's pinned Sparkle framework.
set -eu
cd "$(dirname "$0")/.."
command -v cwebp >/dev/null
out=site/media/themes
scratch="$PWD/.build/gallery"
mkdir -p "$scratch" "$out"
sparkle=$(scripts/fetch-sparkle.sh)
cat > "$scratch/main.swift" <<'SWIFT'
import AppKit
import SwiftUI
import NotchCore

// Freeze the harbor using the same clock as the in-app replay.
extension ProjectPanorama {
    init(projects: [ProjectNode], focused: String?, onPick: @escaping (String) -> Void) {
        self.init(projects: projects, focused: focused, replayDate: Date(timeIntervalSince1970: 1768424400),
                  replayFrame: 1245, onPick: onPick)
    }
}

@MainActor
func render() throws {
    _ = NSApplication.shared
    guard let scratch = ScratchDefaults("site-themes") else { fatalError("Missing scratch defaults") }
    defer { scratch.remove() }
    Loc.forced = .en
    let settings = AppSettings(defaults: scratch.defaults)
    settings.rows.subagentTree = .expanded
    let store = Store(settings: settings)
    let now = Date().timeIntervalSince1970
    store.useFixture([
        Agent(id: "offline", vendor: .claude, title: "Offline maps", model: "opus", state: .waiting,
              project: "Atlas", ask: "Download the full region or just this route?"),
        Agent(id: "search", vendor: .codex, title: "Add trail search", model: "astra", state: .working,
              project: "Atlas", startedAt: now - 745, activity: "Edit · TrailSearch.swift"),
        Agent(id: "tests", vendor: .codex, title: "Test fuzzy matches", model: "luna", state: .working,
              project: "Atlas", parentId: "search", startedAt: now - 145, activity: "Run · swift test --filter SearchTests"),
        Agent(id: "tides", vendor: .glm, title: "Chart the next high tide", model: "glm", state: .working,
              project: "Tidepool", startedAt: now - 320, activity: "Edit · TideChart.tsx"),
        Agent(id: "zones", vendor: .claude, title: "Fix time zones at midnight", model: "sonnet", state: .done,
              project: "Tidepool")
    ])
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    for id in ThemeID.allCases {
        settings.theme = id
        let scene = PanelView(store: store, scrolls: false)
            .fixedSize(horizontal: false, vertical: true)
            .environmentObject(settings).environmentObject(store.usage)
            .environment(\.calendar, calendar).environment(\.surfaceActive, false)
            .environment(\.themeSnapshot, true).environment(\.displayScale, 2)
        let renderer = ImageRenderer(content: scene)
        renderer.scale = 2
        guard let image = renderer.cgImage, image.width == 824,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { fatalError("Could not render " + id.rawValue) }
        try png.write(to: URL(fileURLWithPath: id.rawValue + ".png"))
        print(id.rawValue)
    }
}

try MainActor.assumeIsolated { try render() }
SWIFT
files=$(find Sources/AgentsNotch -name '*.swift' ! -name main.swift)
xcrun swiftc -whole-module-optimization -Onone -target arm64-apple-macos14.0 -parse-as-library -module-name NotchCore \
  -emit-module -emit-module-path "$scratch/NotchCore.swiftmodule" \
  -emit-library -static -o "$scratch/libNotchCore.a" Sources/NotchCore/*.swift
xcrun swiftc -j 6 -Onone -target arm64-apple-macos14.0 -F "$sparkle" -framework Sparkle \
  -Xlinker -rpath -Xlinker "$sparkle" -I "$scratch" -L "$scratch" -lNotchCore \
  -o "$scratch/render" $files "$scratch/main.swift"
(cd "$scratch" && TMPDIR="$scratch/" AGENT_NOTCH_LANG=en ./render > themes.txt)
while read -r theme; do
    cwebp -quiet -sharp_yuv -q 88 -m 4 "$scratch/$theme.png" -o "$out/$theme.webp"
done < "$scratch/themes.txt"
