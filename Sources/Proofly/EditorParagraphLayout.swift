import AppKit
import ApplicationServices

/// Chromium editors may omit empty paragraphs from every AX text range while
/// retaining each paragraph as a separate child of the draft editor.
enum EditorParagraphLayout {
    static func paragraphs(in editor: AXUIElement) -> [String]? {
        guard let blocks: [AXUIElement] = axAttribute(editor, kAXChildrenAttribute as String),
              blocks.count >= 3 else { return nil }
        var lines: [String] = []
        func text(of node: AXUIElement, depth: Int) -> String? {
            guard depth < 16 else { return nil }
            let role: String? = axAttribute(node, kAXRoleAttribute as String)
            if role == kAXStaticTextRole as String {
                return axAttribute(node, kAXValueAttribute as String)
            }
            if role == kAXGroupRole as String,
               (axAttribute(node, kAXSubroleAttribute as String) as String?) == "AXEmptyGroup" { return "" }
            guard role == kAXGroupRole as String || role == NSAccessibility.Role.link.rawValue,
                  let children: [AXUIElement] = axAttribute(node, kAXChildrenAttribute as String) else { return nil }
            var result = ""
            for child in children {
                guard let part = text(of: child, depth: depth + 1) else { return nil }
                result += part
            }
            return result
        }
        for block in blocks {
            guard (axAttribute(block, kAXRoleAttribute as String) as String?) == kAXGroupRole as String,
                  let line = text(of: block, depth: 0) else { return nil }
            lines.append(line)
        }
        return lines
    }

    /// Chromium may count the separators preceding the selection differently in
    /// AXSelectedTextRange and AXValue. This range is only for reading paragraph layout.
    static func readingRange(in document: String, selected: String, reported: CFRange) -> NSRange? {
        let string = document as NSString
        guard !selected.isEmpty, reported.length == selected.utf16.count,
              reported.location >= 0, reported.location <= string.length else { return nil }
        let range = NSRange(location: reported.location, length: reported.length)
        if range.length <= string.length - range.location,
           string.substring(with: range).utf16.elementsEqual(selected.utf16) { return range }
        let first = string.range(of: selected, options: .literal)
        guard first.location != NSNotFound,
              first == string.range(of: selected, options: [.backwards, .literal]) else { return nil }
        return first
    }

    /// Return missing newlines only for breaks included in this selection.
    /// Require the structural and AX representations of every other character
    /// to agree before making any correction. Offsets are UTF-16 throughout.
    static func missingBreaks(document: String, paragraphs: [String], selection: NSRange) -> [(offset: Int, count: Int)] {
        let raw = Array(document.utf16)
        guard selection.location >= 0, selection.location <= raw.count, selection.length > 0,
              selection.length <= raw.count - selection.location, paragraphs.contains("") else { return [] }
        let structure = Array(paragraphs.joined(separator: "\n").utf16)
        guard structure.count > raw.count else { return [] }
        var i = 0, j = 0
        var additions: [(Int, Int)] = []
        while i < raw.count && j < structure.count {
            if raw[i] != 10 {
                guard raw[i] == structure[j] else { return [] }
                i += 1
                j += 1
                continue
            }
            let oldStart = i, newStart = j
            while i < raw.count && raw[i] == 10 { i += 1 }
            while j < structure.count && structure[j] == 10 { j += 1 }
            let difference = (j - newStart) - (i - oldStart)
            guard difference >= 0 else { return [] }
            if difference > 0, i > selection.location, i <= NSMaxRange(selection) {
                additions.append((i - selection.location, difference))
            }
        }
        guard i == raw.count, j == structure.count else { return [] }
        return additions
    }
}
