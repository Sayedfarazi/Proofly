import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBarController: StatusBarController?
    private var settingsWindowController: NSWindowController?
    private var engineSubscription: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let domain = Bundle.main.bundleIdentifier ?? AppDataMigration.appID
        let persisted = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        statusBarController = StatusBarController(
            onOpenSettings: { [weak self] in self?.showSettings() },
            onQuit: { NSApp.terminate(nil) }
        )

        HotkeyManager.shared.start()

        let modelStore = LocalModelStore.shared
        modelStore.prepareForAppLaunch(persistedPreferenceKeys: Set(persisted.keys))
        engineSubscription = WritingEnginePreferences.shared.$engine.removeDuplicates().sink { engine in
            modelStore.setEnabled(engine == .local)
        }
        if !AccessibilityPermission.isGranted || (WritingEnginePreferences.shared.engine == .local && modelStore.isBusy && modelStore.modelURL == nil) {
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    @MainActor private func showSettings() {
        if settingsWindowController == nil {
            let window = SettingsWindow(content: NSHostingView(rootView:
                SettingsView(preferences: .shared, modelStore: .shared)))
            window.center()
            settingsWindowController = NSWindowController(window: window)
        }
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
