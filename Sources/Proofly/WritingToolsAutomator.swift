import AppKit
import ApplicationServices

enum WritingToolsTriggerResult {
    case notTrusted
    case noFrontmostApp
    case noSelection
    case targetChanged
    case editingFailed(String)
    case previewReady
    case reviewClosed

    var countsAsUse: Bool {
        if case .previewReady = self { return true }
        return false
    }

    var succeeded: Bool {
        if case .reviewClosed = self { return true }
        return countsAsUse
    }

    func message(for action: WritingToolsAction) -> String {
        switch self {
        case .notTrusted: return "Open Proofly Settings for help enabling Accessibility access for this copy."
        case .noFrontmostApp: return "Switch to the app containing your text, select it, and try again."
        case .noSelection: return "Select the text you want to \(action.rawValue), then press the shortcut again."
        case .targetChanged: return "The active app changed. Select your text and try again."
        case .editingFailed(let message): return message
        case .previewReady: return "Review the suggestion beside your selection. Choose Replace to use it or Done to close."
        case .reviewClosed: return "Review closed."
        }
    }
}

@MainActor
enum WritingToolsAutomator {
    static func trigger(_ action: WritingToolsAction) async -> WritingToolsTriggerResult {
        guard AccessibilityPermission.isGranted else { return .notTrusted }
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return .noFrontmostApp
        }

        let app = AXUIElementCreateApplication(frontApp.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        return await DirectTextReplacement.trigger(action, app: app, pid: frontApp.processIdentifier,
                                                   engine: WritingEnginePreferences.shared.engine)
    }

    struct NativePalette {
        let item: AXUIElement
        let pid: pid_t

        @MainActor
        func open() -> Bool {
            guard AccessibilityPermission.isGranted, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let title = axTitle(item), MenuLocaleTable.paletteTitles.contains(title),
                  axEnabled(item) else { return false }
            return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
        }
    }

    static func nativePalette() -> NativePalette? {
        guard AccessibilityPermission.isGranted, let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let menuBar: AXUIElement = axAttribute(app, kAXMenuBarAttribute as String),
              let editItems = findEditMenuItems(in: axChildren(menuBar)),
              let item = findPalette(in: editItems), axEnabled(item) else { return nil }
        return NativePalette(item: item, pid: front.processIdentifier)
    }

    private static func findEditMenuItems(in topLevelItems: [AXUIElement]) -> [AXUIElement]? {
        if let edit = topLevelItems.first(where: { axTitle($0).map(MenuLocaleTable.editTitles.contains) == true }),
           let menu = axSubmenu(edit) { return axChildren(menu) }
        for item in topLevelItems {
            guard let submenu = axSubmenu(item) else { continue }
            let children = axChildren(submenu)
            if children.contains(where: { axCmdChar($0)?.lowercased() == "z" }) { return children }
        }
        return nil
    }

    private static func findPalette(in editItems: [AXUIElement]) -> AXUIElement? {
        // All of Apple's editing commands can share the showWritingTools: AX identifier.
        // Only the explicitly named palette command opens without changing the selection.
        func isPalette(_ item: AXUIElement) -> Bool {
            axTitle(item).map(MenuLocaleTable.paletteTitles.contains) == true
        }
        if let direct = editItems.first(where: isPalette) { return direct }
        guard let group = editItems.first(where: { axTitle($0).map(MenuLocaleTable.writingToolsTitles.contains) == true }),
              let submenu = axSubmenu(group) else { return nil }
        return axChildren(submenu).first(where: isPalette)
    }
}
