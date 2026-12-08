import AppKit

@MainActor
final class AppleReviewWindow {
    static let shared = AppleReviewWindow()
    private var reviews: [AppleReviewController] = []

    func show(action: WritingToolsAction = .proofread, original: SelectedTextSnapshot?) {
        // Reopening the scratch window preserves anything the user has typed there.
        if original == nil, let scratch = reviews.first(where: { $0.original == nil }) {
            scratch.bringForward()
            return
        }

        let review = AppleReviewController(original: original)
        review.onClose = { [weak self, weak review] in
            self?.reviews.removeAll { $0 === review }
        }
        if let preceding = reviews.last?.window {
            review.window?.cascadeTopLeft(from: NSPoint(x: preceding.frame.minX, y: preceding.frame.maxY))
        } else {
            review.window?.center()
        }
        reviews.append(review)
        review.bringForward()
        if original != nil { review.generate(action) }
    }
}

// Proofly is a menu-bar app without an Edit menu to dispatch text-editing shortcuts.
private final class ReviewTextWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = firstResponder as? NSTextView else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == .command {
            switch key {
            case "a": editor.selectAll(nil)
            case "c": editor.copy(nil)
            case "v" where editor.isEditable: editor.paste(nil)
            case "x" where editor.isEditable: editor.cut(nil)
            case "z" where editor.isEditable: editor.undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        if modifiers == [.command, .shift], key == "z", editor.isEditable {
            editor.undoManager?.redo()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
private final class AppleReviewController: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
    let original: SelectedTextSnapshot?
    var onClose: (() -> Void)?

    private let source = NSTextView.scrollableTextView()
    private let revision = NSTextView.scrollableTextView()
    private var sourceText: NSTextView { source.documentView as! NSTextView }
    private var revisionText: NSTextView { revision.documentView as! NSTextView }
    private let status = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private lazy var proofreadButton = button("Proofread", #selector(proofread))
    private lazy var rewriteButton = button("Rewrite", #selector(rewrite))
    private lazy var copyButton = button("Copy", #selector(copyRevision))
    private lazy var replaceButton = button("Replace", #selector(replace))
    private lazy var doneButton = button("Done", #selector(done))

    private var inference: Task<Void, Never>?
    private var resultAction: WritingToolsAction?
    private var generatedSource: String?
    private var isReplacing = false
    private var copyOnly = false

    init(original: SelectedTextSnapshot?) {
        self.original = original
        let window = ReviewTextWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 460),
                                      styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                      backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Proofly — Side-by-Side Review"
        window.subtitle = "Apple Intelligence"
        window.contentMinSize = NSSize(width: 560, height: 320)
        window.isReleasedWhenClosed = false
        window.delegate = self
        configureContent(in: window)
        sourceText.string = original?.text ?? ""
        status.stringValue = original == nil ? "Type or paste text in Original, then choose Proofread or Rewrite." : ""
        copyOnly = original.map { !$0.canReplace || $0.window == nil } ?? true
        refreshControls()
    }

    required init?(coder: NSCoder) { fatalError("Use init(original:)") }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }

    private func column(_ title: String, scrollView: NSScrollView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.preferredFont(forTextStyle: .headline)
        let editor = scrollView.documentView as! NSTextView
        editor.delegate = self
        editor.setAccessibilityLabel(title + " text")
        editor.isRichText = false
        editor.allowsUndo = true
        editor.font = .preferredFont(forTextStyle: .body)
        editor.textContainerInset = NSSize(width: 8, height: 9)
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        scrollView.borderType = .bezelBorder
        scrollView.autohidesScrollers = true

        let stack = NSStackView(views: [label, scrollView])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func configureContent(in window: NSWindow) {
        guard let content = window.contentView else { return }
        let actions = NSStackView(views: [proofreadButton, rewriteButton])
        let columns = NSStackView(views: [column("Original", scrollView: source), column("Revised", scrollView: revision)])
        columns.distribution = .fillEqually
        columns.alignment = .height
        columns.spacing = 14
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        status.font = .preferredFont(forTextStyle: .callout)
        status.textColor = .secondaryLabelColor
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let notice = NSStackView(views: [progress, status])
        replaceButton.isHidden = original == nil
        replaceButton.keyEquivalent = "\r"
        replaceButton.keyEquivalentModifierMask = .command
        doneButton.keyEquivalent = "\u{1b}"
        let controls = NSStackView()
        controls.setViews([notice], in: .leading)
        controls.setViews([copyButton, replaceButton, doneButton], in: .trailing)

        for view in [actions, columns, controls] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            actions.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            actions.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            columns.topAnchor.constraint(equalTo: actions.bottomAnchor, constant: 14),
            columns.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            columns.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -16),
            controls.leadingAnchor.constraint(equalTo: columns.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: columns.trailingAnchor),
            controls.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)
        ])
        window.initialFirstResponder = original == nil ? sourceText : proofreadButton
    }

    func bringForward() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func refreshControls() {
        let busy = inference != nil || isReplacing
        sourceText.isEditable = original == nil && !busy
        revisionText.isEditable = resultAction != nil && !busy
        let canGenerate = !busy && !sourceText.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        proofreadButton.isEnabled = canGenerate
        rewriteButton.isEnabled = canGenerate
        copyButton.isEnabled = !busy && resultAction != nil && !revisionText.string.isEmpty
        replaceButton.isEnabled = copyButton.isEnabled && !copyOnly &&
            !revisionText.string.utf16.elementsEqual(sourceText.string.utf16)
        doneButton.isEnabled = !isReplacing
        if busy { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }

    func textDidChange(_ notification: Notification) {
        copyButton.title = "Copy"
        if original == nil, let generatedSource, !generatedSource.utf16.elementsEqual(sourceText.string.utf16) {
            status.stringValue = "Original edited. Choose Proofread or Rewrite to update the revision."
        } else if !copyOnly || original == nil {
            status.stringValue = ""
        }
        refreshControls()
    }

    @objc private func proofread() { generate(.proofread) }
    @objc private func rewrite() { generate(.rewrite) }

    func generate(_ action: WritingToolsAction) {
        guard inference == nil, !isReplacing else { return }
        let text = sourceText.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let context = original?.proofreadingContext ?? .standalone
        status.stringValue = action == .proofread ? "Proofreading…" : "Rewriting…"
        copyButton.title = "Copy"
        inference = Task { [weak self] in
            do {
                let revised = try await TextRevision.revise(text, action: action, engine: .apple, context: context)
                guard let self, !Task.isCancelled else { return }
                self.revisionText.string = revised
                self.resultAction = action
                self.generatedSource = text
                HotkeyManager.shared.recordUse()
                self.status.stringValue = revised.utf16.elementsEqual(text.utf16) ? "No changes suggested." :
                    (self.copyOnly && self.original != nil ? "Copy the revision to use it in your editor." : "")
            } catch {
                guard let self, !Task.isCancelled else { return }
                let message = (error as? TextEditingError)?.message ?? "Apple’s model could not finish this revision. Try again with a shorter passage."
                self.status.stringValue = self.resultAction == nil ? message : message + " The previous revision is still shown."
            }
            self?.inference = nil
            self?.refreshControls()
        }
        refreshControls()
    }

    @objc private func copyRevision() {
        guard copyButton.isEnabled else { return }
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        if clipboard.setString(revisionText.string, forType: .string) {
            copyButton.title = "Copied"
        } else {
            status.stringValue = "Select and copy the revised text in the right pane."
        }
    }

    @objc private func replace() {
        guard replaceButton.isEnabled, let original, let action = resultAction else { return }
        let edited = revisionText.string
        isReplacing = true
        status.stringValue = "Replacing the selected text…"
        refreshControls()
        Task {
            let result = await DirectTextReplacement.replaceFromReviewWindow(edited, in: original, action: action)
            isReplacing = false
            if case .applied = result {
                close()
                return
            }
            copyOnly = true
            if case .copyOnly(let message) = result {
                status.stringValue = message
            } else {
                status.stringValue = "Copy the revision to use it in your editor."
            }
            refreshControls()
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if front == original.pid || front == ProcessInfo.processInfo.processIdentifier { bringForward() }
        }
    }

    @objc private func done() { if !isReplacing { close() } }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !isReplacing }

    func windowWillClose(_ notification: Notification) {
        inference?.cancel()
        inference = nil
        onClose?()
    }
}
