import AppKit
import ApplicationServices
import Combine

private struct SourceWindow {
    let element: AXUIElement
    private let documentID: String?
    private let conversationTitle: String?

    init?(app: AXUIElement, bundleIdentifier: String?) {
        guard let window: AXUIElement = axAttribute(app, kAXFocusedWindowAttribute as String) else { return nil }
        element = window
        documentID = axAttribute(window, kAXDocumentAttribute as String)
        let chatClient = EditorText.isChat(bundleIdentifier)
        conversationTitle = chatClient ? axTitle(window) : nil
    }

    func isFocused(in app: AXUIElement) -> Bool {
        guard let current: AXUIElement = axAttribute(app, kAXFocusedWindowAttribute as String),
              CFEqual(current, element) else { return false }
        let id: String? = axAttribute(current, kAXDocumentAttribute as String)
        return id == documentID && (conversationTitle == nil || axTitle(current) == conversationTitle)
    }
}

struct SelectedTextSnapshot {
    let app: AXUIElement
    let element: AXUIElement
    let pid: pid_t
    let range: CFRange
    private(set) var text: String
    let document: String?
    let canReplace: Bool
    var formattedText: NSAttributedString?
    let proofreadingContext: ProofreadingContext
    var window: AXUIElement? { sourceWindow?.element }
    let bundleIdentifier: String?
    fileprivate let sourceApplication: NSRunningApplication?
    private let sourceWindow: SourceWindow?

    init(app: AXUIElement, element: AXUIElement, pid: pid_t, range: CFRange, text: String,
         document: String?, canReplace: Bool) {
        self.app = app
        self.element = element
        self.pid = pid
        self.range = range
        self.text = text
        proofreadingContext = ProofreadingContext(selection: text, document: document, range: range)
        self.document = document
        self.canReplace = canReplace
        sourceApplication = NSRunningApplication(processIdentifier: pid)
        bundleIdentifier = sourceApplication?.bundleIdentifier
        sourceWindow = SourceWindow(app: app, bundleIdentifier: bundleIdentifier)
    }

    var isFocused: Bool {
        guard let sourceApplication, !sourceApplication.isTerminated,
              NSWorkspace.shared.frontmostApplication == sourceApplication,
              let focus: AXUIElement = axAttribute(app, kAXFocusedUIElementAttribute as String),
              CFEqual(focus, element) else { return false }
        return sourceWindow?.isFocused(in: app) ?? true
    }

    mutating func restoreParagraphs() {
        guard text.utf8.count <= 6000, text.contains("\n"), EditorText.isTextInput(element),
              let document, let selected = EditorParagraphLayout.readingRange(in: document, selected: text, reported: range),
              let paragraphs = EditorParagraphLayout.paragraphs(in: element) else { return }
        let additions = EditorParagraphLayout.missingBreaks(document: document, paragraphs: paragraphs,
            selection: selected)
        guard !additions.isEmpty else { return }
        let restored = NSMutableAttributedString(attributedString: formattedText ?? NSAttributedString(string: text))
        for addition in additions.reversed() {
            restored.replaceCharacters(in: NSRange(location: addition.offset, length: 0),
                                       with: String(repeating: "\n", count: addition.count))
        }
        text = restored.string
        if formattedText != nil { formattedText = restored }
    }
}

private enum EditorText {
    static func isChat(_ id: String?) -> Bool {
        id == "com.tinyspeck.slackmacgap" || id == "com.microsoft.teams2" || id == "com.microsoft.teams"
    }

    static func isTextInput(_ editor: AXUIElement) -> Bool {
        let role: String? = axAttribute(editor, kAXRoleAttribute as String)
        return role == kAXTextAreaRole as String || role == kAXTextFieldRole as String
            || role == kAXComboBoxRole as String
    }

    static func isWebTextInput(_ editor: AXUIElement) -> Bool {
        guard isTextInput(editor) else { return false }
        var ancestor: AXUIElement? = editor
        for _ in 0..<32 {
            guard let element = ancestor else { break }
            let role: String? = axAttribute(element, kAXRoleAttribute as String)
            if role == "AXWebArea" { return true }
            if role == kAXWindowRole as String { break }
            ancestor = axAttribute(element, kAXParentAttribute as String)
        }
        return false
    }

    static func isProtected(_ editor: AXUIElement) -> Bool {
        (axAttribute(editor, kAXSubroleAttribute as String) as String?) == kAXSecureTextFieldSubrole as String
            || (axAttribute(editor, NSAccessibility.Attribute.containsProtectedContent.rawValue) as Bool?) == true
    }

    static func equal(_ a: String, _ b: String) -> Bool {
        a.utf16.elementsEqual(b.utf16)
    }

    static func sameRange(_ a: CFRange, _ b: CFRange) -> Bool {
        a.location == b.location && a.length == b.length
    }

    static func selectedRange(in editor: AXUIElement) -> CFRange? {
        guard let value: AXValue = axAttribute(editor, kAXSelectedTextRangeAttribute as String),
              AXValueGetType(value) == .cfRange else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value, .cfRange, &range), range.location >= 0,
              range.length >= 0, range.length <= Int.max - range.location else { return nil }
        return range
    }

    static func requested<T>(_ attribute: String, in editor: AXUIElement, parameter: CFTypeRef) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(editor, attribute as CFString, parameter, &result) == .success else { return nil }
        return result as? T
    }

    static func rangeValue(_ range: CFRange) -> AXValue? {
        guard range.location >= 0, range.length >= 0, range.length <= Int.max - range.location else { return nil }
        var range = range
        return AXValueCreate(.cfRange, &range)
    }

    static func substring(_ text: String, at range: CFRange) -> String? {
        let string = text as NSString
        guard range.location >= 0, range.location <= string.length, range.length >= 0,
              range.length <= string.length - range.location else { return nil }
        return string.substring(with: NSRange(location: range.location, length: range.length))
    }

    static func selectedText(in editor: AXUIElement, range: CFRange?, document: String?, allowTextMarkers: Bool = true) -> String? {
        if let selected: String = axAttribute(editor, kAXSelectedTextAttribute as String), !selected.isEmpty {
            return selected
        }
        if let range, range.length > 0, let value = rangeValue(range) {
            if let selected: String = requested(kAXStringForRangeParameterizedAttribute as String, in: editor, parameter: value),
               !selected.isEmpty { return selected }
            if let document, let selected = substring(document, at: range), !selected.isEmpty { return selected }
        }
        if allowTextMarkers, let marker: CFTypeRef = axAttribute(editor, kAXSelectedTextMarkerRangeAttribute as String) {
            return requested(kAXStringForTextMarkerRangeParameterizedAttribute as String, in: editor, parameter: marker)
        }
        return nil
    }

    private static func selectedMarkersInsideEditor(_ editor: AXUIElement) -> AXTextMarkerRange? {
        guard isTextInput(editor),
              let value: CFTypeRef = axAttribute(editor, kAXSelectedTextMarkerRangeAttribute as String),
              CFGetTypeID(value) == AXTextMarkerRangeGetTypeID() else { return nil }
        let markers = value as! AXTextMarkerRange
        let start = AXTextMarkerRangeCopyStartMarker(markers)
        let end = AXTextMarkerRangeCopyEndMarker(markers)

        func belongsToEditor(_ marker: AXTextMarker) -> Bool {
            var owner: AXUIElement? = requested(kAXUIElementForTextMarkerParameterizedAttribute as String,
                                                in: editor, parameter: marker)
            for _ in 0..<16 {
                guard let node = owner else { return false }
                if CFEqual(node, editor) { return true }
                owner = axAttribute(node, kAXParentAttribute as String)
            }
            return false
        }
        // Chromium's markers are document-wide. Verify both anchors before asking for the passage.
        guard !CFEqual(start, end), belongsToEditor(start), belongsToEditor(end) else { return nil }
        return markers
    }

    static func markerSelection(in editor: AXUIElement, requireEditorMarkers: Bool) -> String? {
        guard let marker: CFTypeRef = axAttribute(editor, kAXSelectedTextMarkerRangeAttribute as String) else { return nil }
        // Web text markers may refer to a selection elsewhere on the page.
        // Native read-only controls can still report their own selected text via markers.
        if requireEditorMarkers || isWebTextInput(editor) {
            guard let markers = selectedMarkersInsideEditor(editor) else { return nil }
            return requested(kAXStringForTextMarkerRangeParameterizedAttribute as String, in: editor, parameter: markers)
        }
        return requested(kAXStringForTextMarkerRangeParameterizedAttribute as String, in: editor, parameter: marker)
    }

    enum Formatting {
        case available(NSAttributedString?)
        case unresolvedWebFont
    }

    static func formatting(for selection: SelectedTextSnapshot) -> Formatting {
        guard selection.text.utf8.count <= 6000 else { return .available(nil) }
        let text = selection.text
        let editor = selection.element
        let document: String? = selection.window.flatMap { axAttribute($0, kAXDocumentAttribute as String) }
        let extensionName = document.flatMap { URL(string: $0)?.pathExtension.lowercased() }
        let richDocument = ["rtf", "rtfd", "doc", "docx", "odt", "pages"].contains(extensionName ?? "")
        func normalize(_ source: NSAttributedString?) -> NSAttributedString? {
            source.flatMap { ReviewSourceFormatting.normalize($0, matching: text, knownRichDocument: richDocument) }
        }
        if selection.range.length == text.utf16.count, let range = rangeValue(selection.range) {
            let webEditor = isChat(selection.bundleIdentifier) || isWebTextInput(editor)
            func accessibilityStyles() -> NSAttributedString? {
                requested(kAXAttributedStringForRangeParameterizedAttribute as String, in: editor, parameter: range)
            }
            // Web editors can omit font traits from generated RTF while exposing them in AXFont.
            let webStyles = webEditor ? accessibilityStyles() : nil
            if let source = normalize(webStyles) { return .available(source) }
            if !text.contains("\u{FFFC}"),
               let rtf: Data = requested(kAXRTFForRangeParameterizedAttribute as String, in: editor, parameter: range),
               let source = normalize(NSAttributedString(rtf: rtf, documentAttributes: nil)) { return .available(source) }
            if let webStyles, ReviewSourceFormatting.hasUnresolvedFont(webStyles, matching: text) { return .unresolvedWebFont }
            return .available(webEditor ? nil : normalize(accessibilityStyles()))
        }
        guard let markers = selectedMarkersInsideEditor(editor) else { return .available(nil) }
        return .available(normalize(requested(kAXAttributedStringForTextMarkerRangeParameterizedAttribute as String,
                                             in: editor, parameter: markers)))
    }

    static func requestWebFont(for source: SelectedTextSnapshot) -> ContinuousClock.Instant? {
        guard source.isFocused, axRequestEnhancedAccessibility(in: source.app) else { return nil }
        return ContinuousClock.now.advanced(by: .seconds(3))
    }

    @MainActor
    static func resolvedWebFont(for source: SelectedTextSnapshot, until deadline: ContinuousClock.Instant,
                                whileReviewIsOpen: () -> Bool) async -> NSAttributedString? {
        func sameSelection() -> Bool {
            guard whileReviewIsOpen(), source.isFocused, !isProtected(source.element),
                  let range = selectedRange(in: source.element), sameRange(range, source.range) else { return false }
            let document: String? = axAttribute(source.element, kAXValueAttribute as String)
            guard source.document == document,
                  let text = selectedText(in: source.element, range: range, document: document, allowTextMarkers: false)
            else { return false }
            return equal(text, source.text)
        }
        // The host may take two seconds to publish full styling. Inference runs during its setup.
        while !Task.isCancelled, sameSelection() {
            if case .available(let value) = formatting(for: source) { return sameSelection() ? value : nil }
            guard ContinuousClock.now < deadline else { break }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { break }
        }
        return nil
    }

    static func isPlainReplacementSafe(in editor: AXUIElement, range: CFRange, text: String) -> Bool {
        guard !text.contains("\u{FFFC}"), let parameter = rangeValue(range) else { return false }
        guard let attributed: NSAttributedString = requested(kAXAttributedStringForRangeParameterizedAttribute as String,
                                                               in: editor, parameter: parameter) else { return true }
        guard equal(attributed.string, text) else { return false }
        let spelling = Set(["AXMisspelled", "AXMarkedMisspelled", "AXAutocorrected"])
        var first: NSDictionary?
        var safe = true
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, _, stop in
            let style = attributes.filter { !spelling.contains($0.key.rawValue) } as NSDictionary
            if style.allKeys.contains(where: { key in
                let name = String(describing: key).lowercased()
                return name.contains("link") || name.contains("attachment") || name.contains("textelement")
            }) || (first.map { !$0.isEqual(style) } ?? false) {
                safe = false
                stop.pointee = true
            }
            first = style
        }
        return safe
    }
}

@MainActor
final class InlineWritingReview: ObservableObject {
    enum State: Equatable { case ready, applied, reverted, unchanged, copyOnly(String) }

    let action: WritingToolsAction
    let original: SelectedTextSnapshot
    let revised: String
    let engine: WritingEngine
    @Published private(set) var state: State = .ready
    @Published private(set) var isBusy = false

    private var expectedSelection: CFRange
    private var finished = false
    private let revisedDocument: String?
    private let usesWebTextInput: Bool

    private var shortcutKeysAreDown: Bool {
        let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        return !CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty
    }

    init(action: WritingToolsAction, original: SelectedTextSnapshot, revised: String, engine: WritingEngine) {
        self.action = action
        self.original = original
        self.revised = revised
        self.engine = engine
        usesWebTextInput = EditorText.isChat(original.bundleIdentifier) || EditorText.isWebTextInput(original.element)
        expectedSelection = original.range
        if let document = original.document, let value = EditorText.substring(document, at: original.range),
           EditorText.equal(value, original.text) {
            revisedDocument = (document as NSString).replacingCharacters(in: NSRange(location: original.range.location,
                length: original.range.length), with: revised)
        } else {
            revisedDocument = nil
        }
    }

    func finish() { finished = true }

    func prepareForReview() {
        if EditorText.equal(original.text, revised) {
            state = .unchanged
            return
        }
        guard original.canReplace, !EditorText.isProtected(original.element), original.range.location >= 0,
              original.range.length == original.text.utf16.count,
              original.document == nil || revisedDocument != nil else {
            state = .copyOnly("Copy the revision to use it in this editor.")
            return
        }
        guard axIsWritable(kAXSelectedTextRangeAttribute as CFString, in: original.element),
              EditorText.isPlainReplacementSafe(in: original.element, range: original.range, text: original.text) else {
            state = .copyOnly("Use Copy to preserve the editor’s selection and formatting.")
            return
        }
        if usesWebTextInput {
            let excluded = CharacterSet.controlCharacters.union(.newlines)
            guard original.document != nil, EditorText.isTextInput(original.element),
                  original.text.rangeOfCharacter(from: excluded) == nil, revised.rangeOfCharacter(from: excluded) == nil else {
                state = .copyOnly("Copy the revision to use it in this editor.")
                return
            }
        }
        if EditorText.isChat(original.bundleIdentifier) {
            let mention = #"(?:^|[\s(<])[@#][\p{L}\p{N}_-]"#
            guard original.text.range(of: mention, options: .regularExpression) == nil,
                  revised.range(of: mention, options: .regularExpression) == nil else {
                state = .copyOnly("Use Copy to keep control of the mentions and channels in your draft.")
                return
            }
        }
        if original.document == nil {
            guard let parameter = EditorText.rangeValue(original.range),
                  let confirmed: String = EditorText.requested(kAXStringForRangeParameterizedAttribute as String,
                      in: original.element, parameter: parameter), EditorText.equal(confirmed, original.text) else {
                state = .copyOnly("This editor cannot verify an inline edit. Use Copy to keep the revision.")
                return
            }
        }
        guard original.isFocused,
              let selected = EditorText.selectedRange(in: original.element),
              EditorText.sameRange(selected, original.range),
              matches(original.document, span: original.range, text: original.text) else {
            state = .copyOnly("The text or selection changed. Copy the revision to keep it.")
            return
        }
    }

    func chooseVersion(from displayed: State) {
        guard !finished, !isBusy, displayed == state else { return }
        let showRevision: Bool
        switch displayed {
        case .applied: showRevision = false
        case .ready, .reverted: showRevision = true
        default: return
        }
        // Reserve immediately so two rapid clicks cannot queue opposing writes.
        isBusy = true
        Task { await replace(showRevision: showRevision) }
    }

    private func matches(_ document: String?, span: CFRange, text: String) -> Bool {
        let element = original.element
        let currentDocument: String? = axAttribute(element, kAXValueAttribute as String)
        if let document {
            guard let currentDocument else { return false }
            return EditorText.equal(currentDocument, document)
        }
        if let parameter = EditorText.rangeValue(span),
           let current: String = EditorText.requested(kAXStringForRangeParameterizedAttribute as String, in: element, parameter: parameter) {
            return EditorText.equal(current, text)
        }
        guard let selected = EditorText.selectedRange(in: element), EditorText.sameRange(selected, span),
              let current = EditorText.selectedText(in: element, range: selected, document: currentDocument) else { return false }
        return EditorText.equal(current, text)
    }

    fileprivate func replace(showRevision: Bool) async {
        isBusy = true
        defer { isBusy = false }
        guard !finished, !Task.isCancelled else { return }
        let element = original.element
        let from = showRevision ? original.text : revised
        let to = showRevision ? revised : original.text
        guard original.range.location >= 0, to.utf16.count <= Int.max - original.range.location else {
            state = .copyOnly("The editor reported an invalid text range. Use Copy to keep the revision.")
            return
        }
        let before = showRevision ? original.document : revisedDocument
        let after = showRevision ? revisedDocument : original.document
        let span = CFRange(location: original.range.location, length: from.utf16.count)
        let nextSpan = CFRange(location: span.location, length: to.utf16.count)
        let stale = "The text or selection changed. Copy the revision to keep it."

        if usesWebTextInput {
            for _ in 0..<12 {
                guard shortcutKeysAreDown && !finished && !Task.isCancelled && original.isFocused else { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        guard !finished, !Task.isCancelled, original.isFocused, AccessibilityPermission.isGranted, !EditorText.isProtected(element),
              axIsWritable(kAXSelectedTextAttribute as CFString, in: element),
              axIsWritable(kAXSelectedTextRangeAttribute as CFString, in: element),
              let selected = EditorText.selectedRange(in: element),
              EditorText.sameRange(selected, expectedSelection),
              matches(before, span: span, text: from),
              EditorText.isPlainReplacementSafe(in: element, range: span, text: from) else {
            state = .copyOnly(stale)
            return
        }
        func spanIsSelected() -> Bool {
            guard let active = EditorText.selectedRange(in: element), EditorText.sameRange(active, span),
                  let current = EditorText.selectedText(in: element, range: active,
                      document: axAttribute(element, kAXValueAttribute as String)) else { return false }
            return EditorText.equal(current, from)
        }
        if !EditorText.sameRange(selected, span) {
            guard let range = EditorText.rangeValue(span),
                  AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, range) == .success else {
                state = .copyOnly("This editor could not select the passage again. You can copy the revision.")
                return
            }
            for _ in 0..<10 {
                if spanIsSelected() { break }
                guard !finished, !Task.isCancelled, original.isFocused, matches(before, span: span, text: from) else { break }
                if let observed = EditorText.selectedRange(in: element),
                   !EditorText.sameRange(observed, span), !EditorText.sameRange(observed, selected) { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        // Recheck after selecting, since remote editors may handle selection changes asynchronously.
        guard !finished, !Task.isCancelled, original.isFocused, spanIsSelected(), matches(before, span: span, text: from) else {
            state = .copyOnly(stale)
            return
        }
        if usesWebTextInput {
            // Web editors can acknowledge AXSelectedText writes without updating the document. Target the editor once
            // with literal single-line text. No action keys or clipboard data are involved.
            guard !shortcutKeysAreDown,
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
                state = .copyOnly("Release the shortcut keys and try again, or copy the revision.")
                return
            }
            let characters = Array(to.utf16)
            for event in [down, up] {
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
            }
            guard original.isFocused else { state = .copyOnly(stale); return }
            down.postToPid(original.pid)
            up.postToPid(original.pid)
        } else {
            guard AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, to as CFString) == .success else {
                state = .copyOnly("The editor could not confirm the replacement. Check the draft before using Copy.")
                return
            }
        }
        for attempt in 0..<20 {
            guard !finished, original.isFocused else { break }
            if matches(after, span: nextSpan, text: to), let selection = EditorText.selectedRange(in: element),
               EditorText.sameRange(selection, nextSpan) ||
               (selection.length == 0 && selection.location == nextSpan.location + nextSpan.length) {
                expectedSelection = selection
                state = showRevision ? .applied : .reverted
                return
            }
            if attempt < 19 { try? await Task.sleep(for: .milliseconds(35)) }
        }
        state = .copyOnly("Check your draft. The editor accepted the change but could not confirm its new text and selection.")
    }
}

enum DirectTextReplacement {
    @MainActor
    static func captureSelection(app: AXUIElement, pid: pid_t) -> SelectedTextSnapshot? {
        guard AccessibilityPermission.isGranted, pid != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let focused: AXUIElement = axAttribute(app, kAXFocusedUIElementAttribute as String) else { return nil }
        return captureSelection(in: focused, app: app, pid: pid, requireEditorMarkers: false)
    }

    @MainActor
    private static func captureSelection(in focused: AXUIElement, app: AXUIElement, pid: pid_t,
                                         requireEditorMarkers: Bool) -> SelectedTextSnapshot? {
        guard !EditorText.isProtected(focused) else { return nil }
        let range = EditorText.selectedRange(in: focused)
        let document: String? = axAttribute(focused, kAXValueAttribute as String)
        let selected = EditorText.selectedText(in: focused, range: range, document: document, allowTextMarkers: false)
        guard let text = selected ?? EditorText.markerSelection(in: focused, requireEditorMarkers: requireEditorMarkers),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        // Editor-scoped markers prove what to review, but supply no verified local offset for replacement.
        let localRange = selected == nil ? nil : range
        let snapshot = SelectedTextSnapshot(app: app, element: focused, pid: pid,
            range: localRange ?? CFRange(location: kCFNotFound, length: 0), text: text, document: selected == nil ? nil : document,
            canReplace: selected != nil && axIsWritable(kAXSelectedTextAttribute as CFString, in: focused))
        return snapshot.isFocused ? snapshot : nil
    }

    @MainActor
    private static func captureShortcutSelection(app: AXUIElement, pid: pid_t) async -> SelectedTextSnapshot? {
        guard AccessibilityPermission.isGranted, let source = NSWorkspace.shared.frontmostApplication,
              source.processIdentifier == pid else { return nil }
        let isChat = EditorText.isChat(source.bundleIdentifier)
        let window = SourceWindow(app: app, bundleIdentifier: source.bundleIdentifier)
        let initialFocus: AXUIElement? = axAttribute(app, kAXFocusedUIElementAttribute as String)
        if let initialFocus {
            guard !EditorText.isProtected(initialFocus) else { return nil }
            // A chat's web area or a toolbar may expose a document-wide selection while its
            // editor is still appearing. Wait for the focused textbox before reading it.
            if (!isChat || (window != nil && EditorText.isTextInput(initialFocus))),
               let snapshot = captureSelection(in: initialFocus, app: app, pid: pid, requireEditorMarkers: isChat),
               window?.isFocused(in: app) != false {
                return snapshot
            }
        }
        var expectedEditor = initialFocus.flatMap { EditorText.isTextInput($0) ? $0 : nil }
        // Chromium activates its native accessibility tree when an assistive app
        // asks for the application role. The focused element may appear on a later poll.
        let _: String? = axAttribute(app, kAXRoleAttribute as String)
        // Electron also offers an explicit request for its web accessibility tree.
        let manualAccessibility = "AXManualAccessibility"
        let enabled: Bool? = axAttribute(app, manualAccessibility)
        if enabled != true, axIsWritable(manualAccessibility as CFString, in: app) {
            _ = AXUIElementSetAttributeValue(app, manualAccessibility as CFString, kCFBooleanTrue)
        }
        return await ShortcutSelectionRetry.capture(initialWindow: window, sourceBundleIdentifier: source.bundleIdentifier,
            requestEnhancedAccessibility: { axRequestEnhancedAccessibility(in: app) }, sourceIsCurrent: {
            AccessibilityPermission.isGranted && !source.isTerminated && NSWorkspace.shared.frontmostApplication == source
        }, focusedWindow: {
            SourceWindow(app: app, bundleIdentifier: source.bundleIdentifier)
        }, isFocused: { $0.isFocused(in: app) }) {
            guard let focused: AXUIElement = axAttribute(app, kAXFocusedUIElementAttribute as String) else { return .waiting }
            guard !EditorText.isProtected(focused) else { return .abandoned }
            guard EditorText.isTextInput(focused) else { return .waiting }
            if let expectedEditor, !CFEqual(expectedEditor, focused) { return .abandoned }
            expectedEditor = focused
            guard let snapshot = captureSelection(in: focused, app: app, pid: pid, requireEditorMarkers: isChat)
            else { return .waiting }
            return .selected(snapshot)
        }
    }

    @MainActor
    static func replaceFromReviewWindow(_ revised: String, in original: SelectedTextSnapshot,
                                        action: WritingToolsAction) async -> InlineWritingReview.State {
        guard AccessibilityPermission.isGranted else { return .copyOnly("Allow Proofly Accessibility access or use Copy.") }
        guard !revised.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .copyOnly("Enter some text before replacing the selection.")
        }
        if EditorText.equal(original.text, revised) { return .unchanged }
        guard original.canReplace, original.window != nil else { return .copyOnly("Copy the revision to use it in this editor.") }
        guard let host = original.sourceApplication, !host.isTerminated else {
            return .copyOnly("The original app has closed. Copy the revision to keep it.")
        }
        let stale = InlineWritingReview.State.copyOnly("The editor or selection changed. Copy the revision to keep it.")
        let proofly = NSRunningApplication.current
        if NSWorkspace.shared.frontmostApplication != host {
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication == proofly else { return stale }
            NSApp.yieldActivation(to: host)
            guard host.activate(from: proofly, options: []) else { return stale }
            for _ in 0..<25 {
                let front = NSWorkspace.shared.frontmostApplication
                if front == host { break }
                guard !Task.isCancelled, !host.isTerminated, front == nil || front == proofly else { return stale }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        guard !Task.isCancelled, original.isFocused else { return stale }
        let review = InlineWritingReview(action: action, original: original, revised: revised, engine: .apple)
        review.prepareForReview()
        guard review.state == .ready else { return review.state }
        // The initial expected selection is exactly the captured span. A moved
        // caret or a different document is rejected before either write path.
        await review.replace(showRevision: true)
        return review.state
    }

    @MainActor
    static func trigger(_ action: WritingToolsAction, app: AXUIElement, pid: pid_t, engine: WritingEngine) async -> WritingToolsTriggerResult {
        guard let captured = await captureShortcutSelection(app: app, pid: pid) else { return .noSelection }
        var snapshot = captured
        let fontDeadline: ContinuousClock.Instant?
        switch EditorText.formatting(for: captured) {
        case .available(let value):
            snapshot.formattedText = value
            fontDeadline = nil
        case .unresolvedWebFont:
            fontDeadline = EditorText.requestWebFont(for: captured)
        }
        snapshot.restoreParagraphs()
        let controller = WritingPreviewController.shared
        let id = controller.begin(action: action, original: snapshot, engine: engine)
        let input = snapshot.text
        let inference = Task {
            try await TextRevision.revise(input, action: action, engine: engine, context: captured.proofreadingContext)
        }
        controller.onCancellation(of: id) { inference.cancel() }
        do {
            let revised = try await inference.value
            if let fontDeadline, let font = await EditorText.resolvedWebFont(for: captured, until: fontDeadline,
                                                                              whileReviewIsOpen: { controller.isCurrent(id) }) {
                var enriched = captured
                enriched.formattedText = font
                enriched.restoreParagraphs()
                if EditorText.equal(enriched.text, snapshot.text) { snapshot.formattedText = enriched.formattedText }
            }
            guard controller.isCurrent(id) else { return .reviewClosed }
            guard snapshot.isFocused else { return .targetChanged }
            let review = InlineWritingReview(action: action, original: snapshot, revised: revised, engine: engine)
            review.prepareForReview()
            controller.finish(id, review: review)
            return .previewReady
        } catch {
            guard controller.isCurrent(id) else { return .reviewClosed }
            let message = (error as? TextEditingError)?.message ?? "The model could not finish this revision. Try a shorter passage."
            controller.fail(id, message: message)
            return .editingFailed(message)
        }
    }
}
