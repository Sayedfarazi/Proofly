import Foundation

enum AppDataMigration {
    static let appID = "com.sayedfarazi.Proofly"
    static let previousID = "com.sayedfarazi.Proofly.EnginePreview"
    static let supportDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]

    static func importPreferences(defaults: UserDefaults = .standard, previousID: String = previousID,
                                  support: URL = supportDirectory) {
        let marker = "didImportWritingPreferencesV1"
        guard !defaults.bool(forKey: marker),
              let previous = defaults.persistentDomain(forName: previousID) else { return }
        // The app and its command-line entry points can launch at the same time.
        let root = support.appendingPathComponent(appID, isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)) != nil else { return }
        let fd = open(root.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { return }
        defaults.synchronize()
        guard !defaults.bool(forKey: marker) else { return }

        if let engine = previous["writingEngine"] as? String, ["local", "apple"].contains(engine) {
            defaults.set(engine, forKey: "writingEngine")
        }
        importShortcuts(from: previous, into: defaults)
        let uses = "successfulShortcutUses"
        if let count = previous[uses] as? Int, count > defaults.integer(forKey: uses) {
            defaults.set(count, forKey: uses)
        }
        defaults.set(true, forKey: marker)
        defaults.synchronize()
    }

    private static func importShortcuts(from previous: [String: Any], into defaults: UserDefaults) {
        func key(_ action: WritingToolsAction) -> String { "hotkeyCombo." + action.rawValue }
        func combo(_ value: Any?) -> KeyCombo? {
            guard let data = value as? Data else { return nil }
            return try? JSONDecoder().decode(KeyCombo.self, from: data)
        }
        func selection(_ action: WritingToolsAction, keepingExisting: Bool) -> KeyCombo {
            combo(previous[key(action)]) ?? (keepingExisting ? combo(defaults.data(forKey: key(action))) : nil) ?? action.defaultCombo
        }
        guard WritingToolsAction.allCases.contains(where: { combo(previous[key($0)]) != nil }) else { return }
        // Two independently configured shortcut pairs can collide when merged. Use the
        // previous app's full pair in that case, including its implicit default.
        let conflict = selection(.proofread, keepingExisting: true) == selection(.rewrite, keepingExisting: true)
        if conflict && selection(.proofread, keepingExisting: false) == selection(.rewrite, keepingExisting: false) { return }
        for action in WritingToolsAction.allCases {
            let name = key(action)
            if let data = previous[name] as? Data, combo(data) != nil {
                defaults.set(data, forKey: name)
            } else if conflict {
                defaults.removeObject(forKey: name)
            }
        }
    }
}
