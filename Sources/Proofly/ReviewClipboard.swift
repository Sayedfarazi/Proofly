import AppKit
import ApplicationServices

enum ReviewSourceFormatting {
    /// Chromium's basic tree supplies one empty AXFont dictionary for the entire selection.
    /// A resolved plain run supplies actual font properties even when it has no author styling.
    static func hasUnresolvedFont(_ source: NSAttributedString, matching text: String) -> Bool {
        guard source.length > 0, source.string.utf16.elementsEqual(text.utf16) else { return false }
        var run = NSRange()
        let attributes = source.attributes(at: 0, effectiveRange: &run)
        return run.length == source.length && attributes.count == 1
            && (attributes[.init("AXFont")] as? NSDictionary)?.count == 0
    }

    private static let transferable: Set<NSAttributedString.Key> = [
        .font, .foregroundColor, .backgroundColor, .underlineStyle, .underlineColor,
        .strikethroughStyle, .strikethroughColor, .superscript, .baselineOffset,
        .paragraphStyle, .link, .kern, .ligature, .writingDirection, .strokeWidth, .strokeColor
    ]

    /// Accessibility can include spelling marks, editor objects and the host's default styling.
    /// Keep only document formatting that can travel between editors.
    static func normalize(_ source: NSAttributedString, matching text: String,
                          knownRichDocument: Bool = false) -> NSAttributedString? {
        guard source.string.utf16.elementsEqual(text.utf16), source.length > 0 else { return nil }
        let result = NSMutableAttributedString(string: text)
        let full = NSRange(location: 0, length: result.length)
        var firstStyle: NSDictionary?
        var meaningful = false
        source.enumerateAttributes(in: full) { raw, range, _ in
            let style = appKitAttributes(raw)
            result.setAttributes(style, range: range)
            if let firstStyle, !firstStyle.isEqual(style as NSDictionary) { meaningful = true }
            if firstStyle == nil { firstStyle = style as NSDictionary }
            if !meaningful { meaningful = knownRichDocument ? !style.isEmpty : hasDistinctiveStyle(style) }
        }
        return meaningful ? result : nil
    }

    private static func appKitAttributes(_ raw: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var style = raw.filter { transferable.contains($0.key) }
        func value(_ key: Unmanaged<CFString>) -> Any? { raw[NSAttributedString.Key(key.takeUnretainedValue() as String)] }
        if style[.font] == nil, let font = value(kAXFontTextAttribute) as? [String: Any],
           let size = font[kAXFontSizeKey.takeUnretainedValue() as String] as? NSNumber, size.doubleValue > 0 {
            let pointSize = CGFloat(size.doubleValue)
            let name = font[kAXFontNameKey.takeUnretainedValue() as String] as? String
            let base = name.flatMap { NSFont(name: $0, size: pointSize) } ?? .systemFont(ofSize: pointSize)
            // Chromium may report a size and independent traits without identifying its web font.
            var traits: NSFontTraitMask = []
            if (font["AXFontBold"] as? NSNumber)?.boolValue == true { traits.insert(.boldFontMask) }
            if (font["AXFontItalic"] as? NSNumber)?.boolValue == true { traits.insert(.italicFontMask) }
            style[.font] = traits.isEmpty ? base : NSFontManager.shared.convert(base, toHaveTrait: traits)
        }
        let numeric: [(Unmanaged<CFString>, NSAttributedString.Key)] = [
            (kAXUnderlineTextAttribute, .underlineStyle), (kAXStrikethroughTextAttribute, .strikethroughStyle),
            (kAXSuperscriptTextAttribute, .superscript)
        ]
        for (key, target) in numeric where style[target] == nil {
            if let number = value(key) as? NSNumber, number.intValue != 0 { style[target] = number }
        }
        let colors: [(Unmanaged<CFString>, NSAttributedString.Key)] = [
            (kAXForegroundColorTextAttribute, .foregroundColor), (kAXBackgroundColorTextAttribute, .backgroundColor),
            (kAXUnderlineColorTextAttribute, .underlineColor), (kAXStrikethroughColorTextAttribute, .strikethroughColor)
        ]
        for (key, target) in colors where style[target] == nil {
            if let color = value(key), CFGetTypeID(color as CFTypeRef) == CGColor.typeID {
                style[target] = NSColor(cgColor: color as! CGColor)
            }
        }
        if style[.link] == nil, let link = value(kAXLinkTextAttribute) {
            if let url = link as? URL { style[.link] = url }
            else if CFGetTypeID(link as CFTypeRef) == AXUIElementGetTypeID() {
                var url: CFTypeRef?
                if AXUIElementCopyAttributeValue(link as! AXUIElement, kAXURLAttribute as CFString, &url) == .success,
                   let destination = url as? URL { style[.link] = destination }
            }
        }
        return style
    }

    private static func hasDistinctiveStyle(_ style: [NSAttributedString.Key: Any]) -> Bool {
        // A plain NSTextView also supplies its regular font, text color and paragraph defaults.
        let defaults: Set<NSAttributedString.Key> = [.font, .foregroundColor, .paragraphStyle]
        if style.keys.contains(where: { !defaults.contains($0) }) { return true }
        if let font = style[.font] as? NSFont,
           !font.fontDescriptor.symbolicTraits.intersection([.bold, .italic]).isEmpty { return true }
        if let color = (style[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB) {
            let colors = [color.redComponent, color.greenComponent, color.blueComponent]
            if colors.max()! - colors.min()! > 0.05 { return true }
        }
        guard let p = style[.paragraphStyle] as? NSParagraphStyle else { return false }
        return [.right, .center, .justified].contains(p.alignment) || p.lineSpacing != 0 ||
            p.paragraphSpacing != 0 || p.paragraphSpacingBefore != 0 || p.firstLineHeadIndent != 0 ||
            p.headIndent != 0 || p.tailIndent != 0 || !p.textLists.isEmpty
    }
}

enum ReviewClipboard {
    @MainActor
    static func write(_ revision: NSAttributedString, to pasteboard: NSPasteboard = .general) -> Bool {
        let item = NSPasteboardItem()
        guard item.setString(revision.string, forType: .string) else { return false }
        let full = NSRange(location: 0, length: revision.length)
        var hasStyles = false
        var hasParagraphFormatting = false
        revision.enumerateAttributes(in: full) { attributes, _, stop in
            if !attributes.isEmpty { hasStyles = true }
            if let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle, paragraph != .default {
                hasParagraphFormatting = true
                stop.pointee = true
            }
        }
        if hasStyles {
            if let rtf = revision.rtf(from: full) { item.setData(rtf, forType: .rtf) }
            // Inline markup fits inside an existing rich editor paragraph. Keep
            // block elements when alignment, lists or other paragraph styles need them.
            var excluded = ["STYLE", "HEAD", "DOCTYPE", "XML", "HTML", "BODY"]
            if !hasParagraphFormatting { excluded += ["P", "DIV"] }
            let htmlOptions: [NSAttributedString.DocumentAttributeKey: Any] = [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue,
                .excludedElements: excluded
            ]
            if let data = try? revision.data(from: full, documentAttributes: htmlOptions),
               var fragment = String(data: data, encoding: .utf8) {
                // AppKit represents authored breaks with tags and pretty-prints
                // each one with an extra LF. In a pre-wrap composer those LFs are visible.
                if fragment.hasSuffix("\n") { fragment.removeLast() }
                fragment = fragment.replacingOccurrences(of: "<br>\n", with: "<br>")
                if hasParagraphFormatting {
                    fragment = fragment.replacingOccurrences(of: "</p>\n<p", with: "</p><p")
                }
                item.setData(Data(fragment.utf8), forType: .html)
            }
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }
}
