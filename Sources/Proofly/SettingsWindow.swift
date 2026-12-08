import AppKit

/// The title bar, scrolling settings and footer share one continuous system material.
@MainActor
final class SettingsWindow: NSWindow {
    init(content: NSView) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 530, height: 620),
                   styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Proofly Settings"
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        isOpaque = false
        backgroundColor = .clear

        let surface = SettingsSurface(frame: contentRect(forFrameRect: frame))
        contentView = surface
        surface.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            content.topAnchor.constraint(equalTo: surface.safeAreaLayoutGuide.topAnchor)
        ])
        contentMinSize = NSSize(width: 420, height: 340)
        isReleasedWhenClosed = false
    }
}

@MainActor
final class SettingsSurface: NSVisualEffectView {
    private let tint = NSBox()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .underWindowBackground
        blendingMode = .behindWindow
        state = .active
        tint.boxType = .custom
        tint.borderWidth = 0
        tint.isTransparent = false
        tint.contentViewMargins = .zero
        tint.frame = bounds
        tint.autoresizingMask = [.width, .height]
        tint.setAccessibilityElement(false)
        addSubview(tint)
        refreshTint()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshTint),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func refreshTint() {
        setTint(reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTint()
    }

    func setTint(reduceTransparency: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tint.fillColor = NSColor.textBackgroundColor.withAlphaComponent(reduceTransparency ? 1 : 0.88)
        }
    }
}
