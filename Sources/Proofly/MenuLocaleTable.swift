import AppKit

enum MenuLocaleTable {
    static let editTitles = localizedTitles(for: "Edit", table: "InputManager")
    static let writingToolsTitles = localizedTitles(for: "Writing Tools")
    static let proofreadTitles = localizedTitles(for: "Proofread")
    static let rewriteTitles = localizedTitles(for: "Rewrite")
    static let paletteTitles = Set(localizedTitles(for: "Show Writing Tools").flatMap {
        [$0, $0 + "…", $0 + "..."]
    })

    private static func localizedTitles(for key: String, table: String = "WritingTools") -> Set<String> {
        let appKit = Bundle(for: NSApplication.self)
        var titles = Set([key, appKit.localizedString(forKey: key, value: key, table: table)])
        if #available(macOS 15.4, *) {
            // The active editor can use a different app language from Proofly.
            for localization in appKit.localizations {
                titles.insert(appKit.localizedString(forKey: key, value: key, table: table,
                                                      localizations: [Locale.Language(identifier: localization)]))
            }
        }
        return titles
    }
}
