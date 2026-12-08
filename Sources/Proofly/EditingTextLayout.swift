import Foundation

struct UnresolvedEmDash: Error {}

struct EditingTextLayout {
    private let segments: [String]
    private let separators: [String]

    init(_ text: String) {
        var segments: [String] = []
        var separators: [String] = []
        var current = ""
        for character in text {
            if character.isNewline {
                segments.append(current)
                separators.append(String(character))
                current = ""
            } else {
                current.append(character)
            }
        }
        segments.append(current)
        self.segments = segments
        self.separators = separators
    }

    var passages: [String] {
        segments.compactMap { segment in
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            return String(trimmed.dropFirst(Self.numberedLabel(in: trimmed).count))
        }
    }

    // The number, delimiter, and following space belong to the author's layout.
    // A decimal amount like "2.5 kg" has no delimiter followed by whitespace.
    private static let numberedItem = try! NSRegularExpression(pattern: #"^\p{Nd}+(?:\.\p{Nd}+)*[.)]\h+(?=\S)"#)

    private static func numberedLabel(in text: String) -> Substring {
        guard let match = numberedItem.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return text[..<text.startIndex] }
        return text[range]
    }

    func replacingPassages(with revisions: [String], preserveSentenceEndings: Bool = false) throws -> String {
        guard revisions.count == passages.count else {
            throw TextEditingError(message: "The writing model returned the wrong number of passages. Your text was not changed.")
        }
        var result = ""
        var revisionIndex = 0
        for (index, segment) in segments.enumerated() {
            let source = segment.trimmingCharacters(in: .whitespaces)
            if source.isEmpty {
                result += segment
            } else {
                let revised = revisions[revisionIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !revised.isEmpty, !revised.contains(where: { $0.isNewline }) else {
                    throw TextEditingError(message: "The writing model changed the passage formatting. Your text was not changed. Try again with a shorter selection.")
                }
                let leading = segment.prefix(while: { $0.isWhitespace })
                let trailing = String(segment.reversed().prefix(while: { $0.isWhitespace }).reversed())
                let label = Self.numberedLabel(in: source)
                let body = String(source.dropFirst(label.count))
                // A model may supply its own numbering even when given just the item contents.
                let returnedLabel = !label.isEmpty && Self.numberedLabel(in: body).isEmpty
                    ? Self.numberedLabel(in: revised).count : 0
                let editedBody = String(revised.dropFirst(returnedLabel))
                let punctuated = try Self.restoringDashSeparators(in: editedBody, from: body)
                let passage = preserveSentenceEndings
                    ? Self.restoringSentenceEnding(of: segment.dropLast(trailing.count), in: punctuated)
                    : punctuated
                result += String(leading) + label + passage + trailing
                revisionIndex += 1
            }
            if index < separators.count { result += separators[index] }
        }
        return result
    }

    private struct WordPair: Hashable {
        let left: String?
        let right: String?
    }

    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{M}\p{N}\p{Pc}]+|[\p{S}]"#)

    private static func separators(in passage: NSString) -> [(pair: WordPair, range: NSRange)] {
        let matches = words.matches(in: passage as String, range: NSRange(location: 0, length: passage.length))
        var result: [(WordPair, NSRange)] = []
        var previous: String?
        var offset = 0
        for match in matches {
            let word = passage.substring(with: match.range).lowercased()
            result.append((WordPair(left: previous, right: word), NSRange(location: offset, length: match.range.location - offset)))
            previous = word
            offset = NSMaxRange(match.range)
        }
        result.append((WordPair(left: previous, right: nil), NSRange(location: offset, length: passage.length - offset)))
        return result
    }

    /// Recover an author's actual separator, including its spacing, when a model
    /// substitutes an em dash between the same words. An ambiguous new clause
    /// boundary needs another wording from the model.
    private static func restoringDashSeparators(in revision: String, from original: String) throws -> String {
        let dash: Unicode.Scalar = "\u{2014}"
        guard revision.unicodeScalars.contains(dash), revision != original else { return revision }
        let source = original as NSString, edited = revision as NSString
        let sourceGaps = Dictionary(grouping: separators(in: source), by: \.pair)
        let result = NSMutableString(string: revision)
        let outputGaps = separators(in: edited)
        let counts = Dictionary(grouping: outputGaps, by: \.pair).mapValues(\.count)
        var remaining = counts
        // Reverse traversal keeps ranges valid when replacements change length.
        for gap in outputGaps.reversed() {
            let occurrence = remaining[gap.pair, default: 0] - 1
            remaining[gap.pair] = occurrence
            guard edited.substring(with: gap.range).unicodeScalars.contains(dash) else { continue }
            guard let originalGaps = sourceGaps[gap.pair], originalGaps.count == counts[gap.pair] else {
                throw UnresolvedEmDash()
            }
            let separator = source.substring(with: originalGaps[occurrence].range)
            guard separator.contains(where: { $0.isPunctuation }) else { throw UnresolvedEmDash() }
            result.replaceCharacters(in: gap.range, with: separator)
        }
        return result as String
    }

    private static func restoringSentenceEnding(of original: Substring, in revision: String) -> String {
        let closers = "\"'”’»)]}"
        let terminators = ".!?…。！？"
        let closing = original.reversed().prefix { closers.contains($0) }
        let ending = original.dropLast(closing.count).reversed().prefix { terminators.contains($0) }
        guard !ending.isEmpty, revision.hasSuffix(String(closing.reversed())),
              let last = revision.last(where: { !closers.contains($0) }),
              !last.isPunctuation && !last.isWhitespace else { return revision }
        let insertion = revision.index(revision.endIndex, offsetBy: -closing.count)
        return String(revision[..<insertion]) + String(ending.reversed()) + revision[insertion...]
    }
}
