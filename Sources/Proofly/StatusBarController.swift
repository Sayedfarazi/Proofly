import AppKit
import ApplicationServices
import Combine

final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let accessibilityStatusMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let shortcutErrorItem = NSMenuItem(title: "Shortcut unavailable — open Settings", action: #selector(openSettings), keyEquivalent: "")
    private let modelUpdateItem = NSMenuItem(title: "Independent model update available…", action: #selector(openSettings), keyEquivalent: "")
    private let appleHeading = NSMenuItem.sectionHeader(title: "Apple Intelligence")
    private let sideBySideItem = NSMenuItem(title: "Open Side-by-Side Review…", action: #selector(openSideBySideReview), keyEquivalent: "")
    private let nativeToolsItem = NSMenuItem(title: "Open Apple Writing Tools…", action: #selector(openNativeTools), keyEquivalent: "")
    private let appleSectionEnd = NSMenuItem.separator()
    private var menuSource: NSRunningApplication?
    private var nativePalette: WritingToolsAutomator.NativePalette?
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void
    private var activitySubscription: AnyCancellable?

    init(onOpenSettings: @escaping () -> Void, onQuit: @escaping () -> Void) {
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        let idleIcon = Self.makeMenuBarIcon()
        if let button = statusItem.button {
            button.image = idleIcon
            button.toolTip = "Proofly"
            button.setAccessibilityLabel("Proofly")
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        accessibilityStatusMenuItem.isEnabled = false
        menu.addItem(accessibilityStatusMenuItem)
        shortcutErrorItem.target = self
        shortcutErrorItem.isHidden = true
        menu.addItem(shortcutErrorItem)
        modelUpdateItem.target = self
        modelUpdateItem.isHidden = true
        menu.addItem(modelUpdateItem)
        menu.addItem(.separator())

        menu.addItem(appleHeading)
        sideBySideItem.target = self
        menu.addItem(sideBySideItem)
        nativeToolsItem.target = self
        menu.addItem(nativeToolsItem)
        menu.addItem(appleSectionEnd)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Proofly", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        activitySubscription = HotkeyManager.shared.$isTriggering.sink { [weak self] isWorking in
            self?.statusItem.button?.image = isWorking
                ? NSImage(systemSymbolName: "hourglass", accessibilityDescription: "Proofly is editing your selection")
                : idleIcon
        }
    }

    private static func makeMenuBarIcon() -> NSImage? {
        guard let url = Bundle.main.url(forResource: "MenuBarIconTemplate", withExtension: "png"),
              let image = NSImage(contentsOf: url) else {
            return NSImage(systemSymbolName: "text.magnifyingglass", accessibilityDescription: "Proofly")
        }
        image.size = NSSize(width: 20, height: 20)
        image.isTemplate = true
        image.accessibilityDescription = "Proofly"
        return image
    }

    @MainActor func menuWillOpen(_ menu: NSMenu) {
        let appleSelected = WritingEnginePreferences.shared.engine == .apple
        appleHeading.isHidden = !appleSelected
        appleSectionEnd.isHidden = !appleSelected
        nativeToolsItem.isHidden = !appleSelected
        if #available(macOS 26.0, *) {
            sideBySideItem.isHidden = !appleSelected
        } else {
            sideBySideItem.isHidden = true
        }
        menuSource = sideBySideItem.isHidden ? nil : NSWorkspace.shared.frontmostApplication
        nativePalette = appleSelected ? WritingToolsAutomator.nativePalette() : nil
        nativeToolsItem.isEnabled = nativePalette != nil
        modelUpdateItem.isHidden = WritingEnginePreferences.shared.engine != .local || !LocalModelStore.shared.updateAvailable
        shortcutErrorItem.isHidden = HotkeyManager.shared.registrationErrors.isEmpty
        accessibilityStatusMenuItem.title = AccessibilityPermission.isGranted
            ? "Accessibility access granted"
            : "Accessibility access needed — open Settings"
    }

    @MainActor @objc private func openNativeTools() {
        guard nativePalette?.open() == true else { NSSound.beep(); return }
    }

    @MainActor @objc private func openSideBySideReview() {
        guard #available(macOS 26.0, *), WritingEnginePreferences.shared.engine == .apple else { return }
        var original: SelectedTextSnapshot?
        if let source = menuSource, !source.isTerminated, source != .current,
           source == NSWorkspace.shared.frontmostApplication, AccessibilityPermission.isGranted {
            let pid = source.processIdentifier
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 1)
            original = DirectTextReplacement.captureSelection(app: app, pid: pid)
        }
        AppleReviewWindow.shared.show(action: .proofread, original: original)
    }

    @objc private func openSettings() {
        onOpenSettings()
    }

    @objc private func quit() {
        onQuit()
    }
}
