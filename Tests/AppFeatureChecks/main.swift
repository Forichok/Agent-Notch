import Foundation
import NotchCore

// Verify the compiled module used by the app, rather than inspecting Swift source.
let tabs = CardContent.tabs(blocks: CardBlock.allCases).map(\.rawValue)
guard tabs.contains("prompts") else {
    fputs("FAIL: this build has no Prompts tab; do not replace the installed app with it.\n", stderr)
    exit(1)
}
print("OK app features: Prompts tab is present in the compiled module")

// Settings saved before a vendor was known have no key for it: the other switches keep their values and the new one is on.
do {
    let saved = Data(#"{"openOnRequest":false,"soundName":"Bell","hiddenProjects":["one"],"claude":false,"codex":true}"#.utf8)
    let prefs = try JSONDecoder().decode(BehaviorPrefs.self, from: saved)
    guard !prefs.openOnRequest, prefs.soundName == "Bell", prefs.hiddenProjects == ["one"],
          !prefs.claude, prefs.codex, prefs.glm else {
        fputs("FAIL: settings saved before GLM do not decode with their values\n", stderr)
        exit(1)
    }
    var changed = prefs
    changed.glm = false
    let round = try JSONDecoder().decode(BehaviorPrefs.self, from: JSONEncoder().encode(changed))
    guard round == changed, !round.glm else {
        fputs("FAIL: the GLM switch does not survive a save\n", stderr)
        exit(1)
    }
} catch {
    fputs("FAIL: settings did not decode: \(error)\n", stderr)
    exit(1)
}
print("OK app features: settings saved before GLM decode, the GLM switch round-trips")

// Even if all four old bindings occupy the first choices, migration must preserve them.
do {
    var before = ShortcutPrefs()
    for (action, key) in zip(ShortcutAction.allCases, [40, 2, 4, 38] as [UInt32]) {
        before[action] = NotchCore.KeyboardShortcut(keyCode: key, modifiers: [.control, .option])
    }
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(before)) as! [String: Any]
    json.removeValue(forKey: "commands")
    let migrated = try JSONDecoder().decode(ShortcutPrefs.self, from: JSONSerialization.data(withJSONObject: json))
    guard migrated.isValid, ShortcutAction.allCases.filter({ $0 != .commands }).allSatisfy({ before[$0] == migrated[$0] }) else {
        fputs("FAIL: adding the search shortcut replaced a saved binding\n", stderr)
        exit(1)
    }
} catch {
    fputs("FAIL: shortcut migration \(error)\n", stderr)
    exit(1)
}
print("OK app features: custom shortcuts survive search migration")
