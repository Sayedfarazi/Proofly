import AppKit

/// Only the preview carries editing marks. Copy and Replace use the author's styles in revised.
struct ReviewTextFormatting {
    let original: NSAttributedString
    let revised: NSAttributedString
    let revisedDisplay: NSAttributedString
    let rewriteChanges: RewriteChanges?

    struct RewriteChanges {
        let display: NSAttributedString
        let sentenceRanges: [NSRange]
        let hasRemovals: Bool
    }

    private struct Token {
        let text: String
        let range: NSRange
    }

    // Include apostrophes inside words, and keep individual punctuation and emoji graphemes intact.
    // Ideographs do not require intervening spaces.
    private static let words = try! NSRegularExpression(
        pattern: #"(?=\p{Ideographic})\X|[[\p{L}\p{M}\p{N}_]-[\p{Ideographic}]]+(?:['’][[\p{L}\p{M}\p{N}_]-[\p{Ideographic}]]+)*|\X"#
    )

    init(original text: String, formattedOriginal: NSAttributedString?, revised revision: String, proofread: Bool) {
        let source = formattedOriginal.flatMap { $0.string.utf16.elementsEqual(text.utf16) ? $0 : nil }
        original = source ?? NSAttributedString(string: text)
        if text.utf16.elementsEqual(revision.utf16) {
            revised = original
            revisedDisplay = original
            rewriteChanges = nil
            return
        }

        let clean = NSMutableAttributedString(string: revision)
        let before = Self.tokens(in: text)
        let after = Self.tokens(in: revision)
        let anchors = Self.matches(before.map(\.text), after.map(\.text))

        if let source {
            // Word anchors keep repeated letters in neighboring words from borrowing each other's styling.
            var oldEnd = 0, newEnd = 0
            func projectGap(until oldStart: Int, _ newStart: Int) {
                Self.projectStyles(source, NSRange(location: oldEnd, length: oldStart - oldEnd),
                                   onto: clean, NSRange(location: newEnd, length: newStart - newEnd))
            }
            for (oldIndex, newIndex) in anchors {
                let old = before[oldIndex].range, new = after[newIndex].range
                projectGap(until: old.location, new.location)
                Self.projectStyles(source, old, onto: clean, new)
                oldEnd = NSMaxRange(old)
                newEnd = NSMaxRange(new)
            }
            projectGap(until: source.length, clean.length)
        }
        revised = clean
        var changed = IndexSet(integersIn: after.indices)
        for (_, index) in anchors { changed.remove(index) }
        if proofread {
            revisedDisplay = Self.underlining(changed, in: clean, tokens: after)
            rewriteChanges = nil
        } else {
            revisedDisplay = clean
            rewriteChanges = Self.rewriteChanges(source: text, revision: clean, before: before, after: after,
                                                anchors: anchors, changed: changed)
        }
    }

    private static func underlining(_ indices: IndexSet, in clean: NSAttributedString, tokens: [Token]) -> NSAttributedString {
        guard !indices.isEmpty else { return clean }
        let display = NSMutableAttributedString(attributedString: clean)
        for index in indices {
            clean.enumerateAttribute(.underlineStyle, in: tokens[index].range) { value, range, _ in
                let existing = (value as? NSNumber)?.intValue ?? 0
                let style: NSUnderlineStyle = existing == 0 ? .single : .double
                display.addAttribute(.underlineStyle, value: style.rawValue, range: range)
            }
        }
        return display
    }

    private static func rewriteChanges(source: String, revision: NSAttributedString,
                                       before: [Token], after: [Token], anchors: [(Int, Int)],
                                       changed: IndexSet) -> RewriteChanges? {
        let old = source as NSString, new = revision.string as NSString
        var oldStart = 0, newStart = 0
        var hasRemovals = false
        var substantiveChanges = changed
        var spacingChanges = IndexSet()
        for (i, j) in anchors + [(before.count, after.count)] {
            if newStart == j {
                if oldStart < i {
                    hasRemovals = true
                } else if !after.isEmpty {
                    // Whitespace is deliberately omitted from word tokens. Keep its changes discoverable.
                    let oldEnd = i == before.count ? old.length : before[i].range.location
                    let newEnd = j == after.count ? new.length : after[j].range.location
                    let oldOffset = i == 0 ? 0 : NSMaxRange(before[i - 1].range)
                    let newOffset = j == 0 ? 0 : NSMaxRange(after[j - 1].range)
                    if old.substring(with: NSRange(location: oldOffset, length: oldEnd - oldOffset)) !=
                        new.substring(with: NSRange(location: newOffset, length: newEnd - newOffset)) {
                        spacingChanges.insert(min(j, after.count - 1))
                    }
                }
            } else if i - oldStart == j - newStart {
                // Nearby spelling corrections still read best with individual word marks.
                for (a, b) in zip(before[oldStart..<i], newStart..<j) where similarSpelling(a.text, after[b].text) {
                    substantiveChanges.remove(b)
                }
            }
            oldStart = i + 1
            newStart = j + 1
        }

        var underlines = changed
        var margins: [NSRange] = []
        var cursor = 0
        new.enumerateSubstrings(in: NSRange(location: 0, length: new.length),
                                options: [.bySentences, .substringNotRequired]) { _, sentence, _, _ in
            let start = cursor
            while cursor < after.count, after[cursor].range.location < NSMaxRange(sentence) { cursor += 1 }
            guard start < cursor else { return }
            let indices = start..<cursor
            let words = indices.filter { after[$0].text.rangeOfCharacter(from: .alphanumerics) != nil }
            let changedWords = words.filter(substantiveChanges.contains).count
            // Mark a whole sentence when most of its wording changed. Isolated replacements stay underlined.
            let rephrased = (changedWords >= 3 && changedWords * 3 >= words.count * 2) ||
                (words.count == 2 && changedWords == 2)
            if rephrased { underlines.remove(integersIn: indices) }
            if rephrased || spacingChanges.intersects(integersIn: indices) {
                // Omit trailing whitespace/newlines; the next sentence may begin on another visual line.
                margins.append(NSUnionRange(after[start].range, after[cursor - 1].range))
            }
        }
        guard !underlines.isEmpty || !margins.isEmpty || hasRemovals else { return nil }
        return RewriteChanges(display: underlining(underlines, in: revision, tokens: after),
                              sentenceRanges: margins, hasRemovals: hasRemovals)
    }

    /// Distinguish a small spelling/case change from replacing a word when choosing the sentence's marker.
    private static func similarSpelling(_ old: String, _ new: String) -> Bool {
        let left = old.lowercased(), right = new.lowercased()
        let prefix = zip(left, right).prefix(while: ==).count
        let leftTail = left.dropFirst(prefix), rightTail = right.dropFirst(prefix)
        let suffix = zip(leftTail.reversed(), rightTail.reversed()).prefix(while: ==).count
        let a = leftTail.dropLast(suffix), b = rightTail.dropLast(suffix)
        return (a.count <= 1 && b.count <= 1) || (a.count == 2 && b.elementsEqual(a.reversed()))
    }

    private static func tokens(in text: String) -> [Token] {
        let string = text as NSString
        return words.matches(in: text, range: NSRange(location: 0, length: string.length)).compactMap { match in
            let token = string.substring(with: match.range)
            guard !token.allSatisfy(\.isWhitespace) else { return nil }
            return Token(text: token, range: match.range)
        }
    }

    /// Return corresponding unchanged indices from an ordered diff. Excluding values unique to one
    /// side keeps large, substantially different passages from doing unnecessary diff work.
    private static func matches<T: Hashable>(_ old: [T], _ new: [T]) -> [(Int, Int)] {
        let shared = Set(old).intersection(new)
        guard !shared.isEmpty else { return [] }
        let left = old.indices.filter { shared.contains(old[$0]) }
        let right = new.indices.filter { shared.contains(new[$0]) }
        let changes = right.map { new[$0] }.difference(from: left.map { old[$0] })
        var removed = IndexSet(), inserted = IndexSet()
        for change in changes {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        return Array(zip(left.indices.lazy.filter { !removed.contains($0) }.map { left[$0] },
                         right.indices.lazy.filter { !inserted.contains($0) }.map { right[$0] }))
    }

    private static func projectStyles(_ source: NSAttributedString, _ old: NSRange,
                                      onto result: NSMutableAttributedString, _ new: NSRange) {
        guard new.length > 0, source.length > 0 else { return }
        if old.length == 0 {
            // A new character inherits the styles shared across its insertion point.
            var styles = source.attributes(at: max(0, old.location - 1), effectiveRange: nil)
            if old.location > 0 && old.location < source.length {
                let following = source.attributes(at: old.location, effectiveRange: nil) as NSDictionary
                styles = styles.filter { key, value in
                    (value as? NSObject)?.isEqual(following[key]) == true
                }
            }
            result.addAttributes(styles, range: new)
            return
        }

        var effective = NSRange()
        let initial = source.attributes(at: old.location, longestEffectiveRange: &effective, in: old)
        if effective == old {
            result.addAttributes(initial, range: new)
            return
        }
        let oldText = (source.string as NSString).substring(with: old)
        let newText = (result.string as NSString).substring(with: new)
        if oldText.utf16.elementsEqual(newText.utf16) {
            source.enumerateAttributes(in: old) { styles, range, _ in
                result.addAttributes(styles, range: NSRange(location: new.location + range.location - old.location,
                                                           length: range.length))
            }
            return
        }

        // A correction can span several styles within a single word. Preserve matching graphemes
        // and use the replaced grapheme's style for new letters in the intervening gaps.
        let oldChars = Array(oldText), newChars = Array(newText)
        let oldOffsets = utf16Offsets(oldChars, start: old.location), newOffsets = utf16Offsets(newChars, start: new.location)
        var oldStart = 0, newStart = 0
        for (i, j) in matches(oldChars, newChars) + [(oldChars.count, newChars.count)] {
            for k in newStart..<j {
                let index = oldStart < i ? oldStart + (k - newStart) * (i - oldStart) / (j - newStart) : oldStart
                let position = oldOffsets[min(index, oldChars.count - 1)]
                result.addAttributes(source.attributes(at: position, effectiveRange: nil),
                                     range: NSRange(location: newOffsets[k], length: newOffsets[k + 1] - newOffsets[k]))
            }
            if j < newChars.count {
                result.addAttributes(source.attributes(at: oldOffsets[i], effectiveRange: nil),
                                     range: NSRange(location: newOffsets[j], length: newOffsets[j + 1] - newOffsets[j]))
            }
            oldStart = i + 1
            newStart = j + 1
        }
    }

    private static func utf16Offsets(_ characters: [Character], start: Int) -> [Int] {
        var offsets = [start]
        for character in characters { offsets.append(offsets[offsets.count - 1] + character.utf16.count) }
        return offsets
    }
}
