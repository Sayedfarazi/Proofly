import AppKit
import Combine
import SwiftUI

private final class ReviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class ReviewHostingView: NSHostingView<FloatingReviewView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class WritingPreviewController: NSObject {
    static let shared = WritingPreviewController()

    private struct Presentation {
        let id: UUID
        let action: WritingToolsAction
        let original: SelectedTextSnapshot
        let initialPointer: NSPoint
        let engine: WritingEngine
        var review: InlineWritingReview?
        var text: ReviewTextFormatting?
        var error: String?
        var cancelInference: (() -> Void)?
        var copied = false
        var showingChanges = false
    }

    private var current: Presentation?
    private var panel: ReviewPanel?
    private var hostingView: ReviewHostingView?
    private var contentSize: NSSize = .zero
    private var subscription: AnyCancellable?
    private var contextTimer: Timer?
    private var mouseMonitors: [Any] = []

    override init() {
        super.init()
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(activeAppChanged(_:)),
                                  name: NSWorkspace.didActivateApplicationNotification, object: nil)
        notifications.addObserver(self, selector: #selector(spaceChanged),
                                  name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    func begin(action: WritingToolsAction, original: SelectedTextSnapshot, engine: WritingEngine) -> UUID {
        dismiss()
        let id = UUID()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == original.pid else { return id }
        current = Presentation(id: id, action: action, original: original,
                               initialPointer: NSEvent.mouseLocation, engine: engine)
        let window = ReviewPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        window.title = "Proofly — " + action.displayName
        window.isFloatingPanel = true
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isMovable = false
        window.animationBehavior = .none
        panel = window
        render()
        window.orderFrontRegardless()
        monitorOutsideClicks(for: id)

        let timer = Timer(timeInterval: 0.85, target: self, selector: #selector(checkContext),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        contextTimer = timer
        return id
    }

    func isCurrent(_ id: UUID) -> Bool {
        guard let current, current.id == id else { return false }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == current.original.pid
    }

    func onCancellation(of id: UUID, _ cancel: @escaping () -> Void) {
        guard isCurrent(id) else { cancel(); return }
        current?.cancelInference = cancel
    }

    func finish(_ id: UUID, review: InlineWritingReview) {
        guard isCurrent(id) else { review.finish(); return }
        current?.review = review
        current?.text = ReviewTextFormatting(original: review.original.text, formattedOriginal: review.original.formattedText,
                                             revised: review.revised, proofread: review.action == .proofread)
        current?.cancelInference = nil
        subscription = review.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isCurrent(id) else { return }
                self.render()
            }
        render()
    }

    func fail(_ id: UUID, message: String) {
        guard isCurrent(id) else { return }
        current?.cancelInference = nil
        current?.error = message
        render()
    }

    @objc private func activeAppChanged(_ notification: Notification) {
        guard let current, let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != current.original.pid else { return }
        dismiss()
    }

    @objc private func spaceChanged() { dismiss() }

    @objc private func checkContext() {
        guard let current else { return }
        guard current.original.isFocused else { dismiss(); return }
        reposition()
    }

    private func monitorOutsideClicks(for id: UUID) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // The review is nonactivating, so clicking the source editor does not change the active app.
        let global = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            guard let self, self.current?.id == id else { return }
            self.dismiss()
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            if let self, self.current?.id == id, event.window !== self.panel { self.dismiss() }
            return event
        }
        mouseMonitors = [global, local].compactMap { $0 }
    }

    private func dismiss() {
        mouseMonitors.forEach(NSEvent.removeMonitor)
        mouseMonitors.removeAll()
        contextTimer?.invalidate()
        contextTimer = nil
        subscription = nil
        current?.cancelInference?()
        current?.review?.finish()
        current = nil
        panel?.close()
        panel = nil
        hostingView = nil
    }

    private func render() {
        guard let current, let panel else { return }
        let id = current.id
        var content = FloatingReviewView(action: current.action.displayName)
        content.source = current.engine == .local ? "Independent model" : "Apple Intelligence"
        if let text = current.text {
            if let changes = text.rewriteChanges {
                content.toggleChanges = { [weak self] in
                    guard let self, self.isCurrent(id) else { return }
                    self.current?.showingChanges.toggle()
                    self.render()
                }
                if current.showingChanges {
                    content.changeDetails = changes
                }
            }
            content.revised = ReviewPassage.displayString(content.changeDetails?.display ?? text.revisedDisplay)
        }
        content.copied = current.copied
        if let review = current.review {
            content.busy = review.isBusy
            let displayed = review.state
            switch displayed {
            case .ready: content.mode = .ready
            case .applied: content.mode = .applied
            case .reverted: content.mode = .reverted
            case .unchanged: content.mode = .unchanged
            case .copyOnly(let message): content.mode = .copyOnly; content.message = message
            }
            content.changeVersion = { [weak self, weak review] in
                guard let self, self.isCurrent(id) else { return }
                review?.chooseVersion(from: displayed)
            }
        } else if let error = current.error {
            content.mode = .failed
            content.message = error
        }
        content.done = { [weak self] in
            guard let self, self.isCurrent(id) else { return }
            self.dismiss()
        }
        content.copy = { [weak self] in
            guard let self, self.isCurrent(id), let revision = self.current?.text?.revised else { return }
            self.current?.copied = ReviewClipboard.write(revision)
            self.render()
        }
        let sizeChanged = hostingView == nil || contentSize != content.size
        contentSize = content.size
        if let hostingView {
            hostingView.rootView = content
        } else {
            let view = ReviewHostingView(rootView: content)
            view.sizingOptions = []
            hostingView = view
            panel.contentView = view
        }
        if sizeChanged {
            reposition()
            panel.invalidateShadow()
        }
    }

    private func reposition() {
        guard let current, let panel else { return }
        let frame = FloatingReviewAnchor.frame(for: current.original, panelSize: contentSize,
                                               pointer: current.initialPointer)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
}

private struct ReviewMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .popover
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// An AppKit label draws the original and correction underline styles, including double rules.
private struct ReviewPassage: NSViewRepresentable {
    let text: NSAttributedString

    static func displayString(_ source: NSAttributedString) -> NSAttributedString {
        let styled = NSMutableAttributedString(attributedString: source)
        let body = NSFont.preferredFont(forTextStyle: .body)
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { attributes, range, _ in
            let font = (attributes[.font] as? NSFont).map { NSFontManager.shared.convert($0, toSize: body.pointSize) } ?? body
            styled.addAttribute(.font, value: font, range: range)
            if attributes[.foregroundColor] == nil {
                styled.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            }
        }
        return styled
    }

    func makeNSView(context: Context) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.maximumNumberOfLines = 0
        label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    func updateNSView(_ label: NSTextField, context: Context) {
        label.attributedStringValue = text
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, let cell = nsView.cell else { return nil }
        let size = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }
}

/// Use the same glyph layout for the passage and its margin marks so a wrapped sentence stays aligned.
private final class SentenceMarginTextView: NSTextView {
    static let inset: CGFloat = 5
    var markedRanges: [NSRange] = [] { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        // NSTextView clips drawing to its text container, which excludes the margin.
        defer { super.draw(dirtyRect) }
        guard let manager = layoutManager, let container = textContainer else { return }
        NSColor.controlAccentColor.setFill()
        for characters in markedRanges {
            let glyphs = manager.glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
            let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
            guard !rect.isEmpty else { continue }
            let mark = NSRect(x: 0, y: textContainerOrigin.y + rect.minY + 1,
                              width: 2, height: max(2, rect.height - 2))
            NSBezierPath(roundedRect: mark, xRadius: 1, yRadius: 1).fill()
        }
    }
}

private struct SentenceMarginPassage: NSViewRepresentable {
    let text: NSAttributedString
    let ranges: [NSRange]

    func makeNSView(context: Context) -> SentenceMarginTextView {
        let view = SentenceMarginTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = false
        view.drawsBackground = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainerInset = NSSize(width: SentenceMarginTextView.inset, height: 0)
        view.textContainer?.lineFragmentPadding = 0
        return view
    }

    func updateNSView(_ view: SentenceMarginTextView, context: Context) {
        view.textStorage?.setAttributedString(text)
        view.markedRanges = ranges
        let string = text.string as NSString
        let markedSentences = ranges.map { string.substring(with: $0) }.joined(separator: " ")
        view.setAccessibilityHelp("The margin marks “\(markedSentences)”.")
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SentenceMarginTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite,
              let manager = nsView.layoutManager, let container = nsView.textContainer else { return nil }
        container.size = NSSize(width: max(1, width - 2 * SentenceMarginTextView.inset), height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(manager.usedRect(for: container).height))
    }
}

private struct ReviewButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .medium))
            .padding(.horizontal, 11)
            .frame(height: 27)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background {
                Capsule().fill(prominent ? Color.accentColor : Color.primary.opacity(0.075))
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

private struct FloatingReviewView: View {
    enum Mode { case pending, ready, applied, reverted, unchanged, copyOnly, failed }

    let action: String
    var source = ""
    var revised = NSAttributedString(string: "")
    var changeDetails: ReviewTextFormatting.RewriteChanges?
    var message = ""
    var mode: Mode = .pending
    var copied = false
    var busy = false
    var done: () -> Void = {}
    var changeVersion: () -> Void = {}
    var copy: () -> Void = {}
    var toggleChanges: (() -> Void)?

    private var details: Bool { mode != .pending }
    var size: NSSize {
        let width: CGFloat = 440
        guard details else { return NSSize(width: width, height: 44) }
        func textHeight(_ text: String, font: NSFont) -> CGFloat {
            let bounds = (text as NSString).boundingRect(with: NSSize(width: width - 32, height: .greatestFiniteMagnitude),
                                                       options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                       attributes: [.font: font])
            return ceil(bounds.height)
        }
        var rows: [CGFloat] = []
        let markedSentences = changeDetails?.sentenceRanges.isEmpty == false
        func passageHeight(_ passage: NSAttributedString) -> CGFloat {
            let margin = markedSentences ? 2 * SentenceMarginTextView.inset : 0
            return ceil(passage.boundingRect(with: NSSize(width: width - 32 - margin, height: .greatestFiniteMagnitude),
                                      options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        }
        let caption = NSFont.preferredFont(forTextStyle: .caption1)
        let label = ceil(caption.ascender - caption.descender) + 4
        if !message.isEmpty { rows.append(textHeight(message, font: .preferredFont(forTextStyle: .callout))) }
        if mode != .failed {
            rows.append((toggleChanges == nil ? label : max(label, 20)) + passageHeight(revised))
            if changeDetails?.hasRemovals == true { rows.append(label) }
            if mode != .copyOnly { rows.append(27) }
        }
        let height = 44 + 1 + 28 + rows.reduce(0, +) + CGFloat(max(rows.count - 1, 0)) * 11 + 4
        return NSSize(width: width, height: min(height, 280))
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 5) {
                    leadingControls
                    Spacer(minLength: 72)
                    Button(mode == .pending ? "Cancel" : "Done", action: done)
                        .buttonStyle(ReviewButtonStyle(prominent: mode != .pending && mode != .ready))
                        .disabled(busy)
                }
                .padding(.horizontal, 9)
                VStack(spacing: 0) {
                    Text(action).font(.system(size: 15, weight: .semibold))
                    Text(source).font(.caption).foregroundStyle(.secondary)
                }
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
            }
            .frame(height: 44)
            if details {
                Divider().padding(.horizontal, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        if !message.isEmpty {
                            Text(message).font(.callout).foregroundStyle(.secondary)
                        }
                        if mode != .failed {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Revised").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    if let toggleChanges {
                                        Spacer()
                                        Button(changeDetails == nil ? "Show changes" : "Hide changes", action: toggleChanges)
                                            .buttonStyle(.link)
                                            .font(.callout)
                                            .help("Underline changed words and mark rephrased sentences in the margin.")
                                    }
                                }
                                if let ranges = changeDetails?.sentenceRanges, !ranges.isEmpty {
                                    SentenceMarginPassage(text: revised, ranges: ranges)
                                        .fixedSize(horizontal: false, vertical: true)
                                } else {
                                    ReviewPassage(text: revised).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            if changeDetails?.hasRemovals == true {
                                Text("Wording was removed.").font(.caption).foregroundStyle(.secondary)
                            }
                            if mode != .copyOnly { copyButton }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(ReviewMaterial())
        .clipShape(RoundedRectangle(cornerRadius: details ? 16 : 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: details ? 16 : 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.7)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var leadingControls: some View {
        switch mode {
        case .pending:
            ProgressView().controlSize(.small)
                .padding(.leading, 8)
                .accessibilityLabel("Preparing revision")
        case .ready:
            Button("Replace", action: changeVersion)
                .buttonStyle(ReviewButtonStyle(prominent: true)).disabled(busy)
                .help("Replace the selected text with the revision")
        case .applied, .reverted:
            Button(mode == .applied ? "Revert" : "Reapply", action: changeVersion)
                .buttonStyle(ReviewButtonStyle()).disabled(busy)
        case .unchanged:
            Text("No changes").font(.callout).foregroundStyle(.secondary).padding(.leading, 5)
        case .copyOnly:
            copyButton
        case .failed:
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(.secondary).padding(.leading, 8)
                .accessibilityLabel("Review unavailable")
        }
    }

    private var copyButton: some View {
        Button(copied ? "Copied" : "Copy", action: copy)
            .buttonStyle(ReviewButtonStyle())
            .accessibilityLabel(copied ? "Revision copied" : "Copy revision")
            .help("Copy the revised text")
    }
}
