import Foundation

enum ShortcutSelectionRetry {
    enum Observation<Selection> {
        case waiting, abandoned
        case selected(Selection)
    }

    /// Embedded browsers can publish their focused window after Accessibility has been enabled.
    /// Bind the first available window and keep it for this keypress.
    @MainActor
    static func capture<Window, Selection>(
        initialWindow: Window?, sourceBundleIdentifier: String? = nil,
        requestEnhancedAccessibility: () -> Void = {}, sourceIsCurrent: () -> Bool,
        focusedWindow: () -> Window?, isFocused: (Window) -> Bool,
        selection: () -> Observation<Selection>
    ) async -> Selection? {
        var window = initialWindow
        for delay in [0, 40, 80, 160, 240] {
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return nil }
            }
            guard !Task.isCancelled, sourceIsCurrent() else { return nil }
            if delay == 0, sourceBundleIdentifier == "com.microsoft.teams2" || sourceBundleIdentifier == "com.microsoft.teams" {
                // Teams can expose its native window before publishing the WebView2 composer.
                requestEnhancedAccessibility()
            }
            if window == nil { window = focusedWindow() }
            guard let window else { continue }
            guard isFocused(window) else { return nil }
            switch selection() {
            case .waiting: continue
            case .abandoned: return nil
            case .selected(let snapshot):
                return sourceIsCurrent() && isFocused(window) ? snapshot : nil
            }
        }
        return nil
    }
}
