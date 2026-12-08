import Foundation

enum LocalProofreadingGuard {
    private static let protectedPattern = try! NSRegularExpression(
        pattern: #"\p{N}+(?:[.,:/–-]\p{N}+)*(?:[%‰])?|\b(?:(?:before|after|by|on|until|next|last|this)\s+)?(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|today|tomorrow|yesterday)\b|\b(?:might|may|must|will|not|never|at least|at most|up to)\b|n['’]t\b"#,
        options: .caseInsensitive
    )

    static func protectedExpressions(in text: String) -> [String] {
        let source = text as NSString
        return protectedPattern.matches(in: text, range: NSRange(location: 0, length: source.length)).map {
            source.substring(with: $0.range)
        }
    }

    static func preservesProtectedTerms(in revision: String, from source: String, proofread: Bool) -> Bool {
        guard let comparable = comparisonSource(source, revision: revision, proofread: proofread) else { return false }
        func comparisonTerms(in text: String) -> [String] {
            protectedExpressions(in: text).map {
                // The grammar matches the negative suffix with either apostrophe. Compare its
                // meaning independently of typography, keeping the prompt and revision verbatim.
                $0.lowercased().replacingOccurrences(of: "’", with: "'")
            }.sorted()
        }
        return comparisonTerms(in: comparable) == comparisonTerms(in: revision)
    }

    // Only match a single quoted identifier with a dash between word segments.
    // Track punctuation on both sides of the closing quote to keep it out of codes when typed that way.
    private static let quotedCodes = try! NSRegularExpression(
        pattern: #"["“]([\p{L}\p{M}\p{N}_]+(?:\p{Pd}[\p{L}\p{M}\p{N}_]+)+)([.,;:!?]?)["”]([.,;:!?]?)"#
    )

    static func restoringQuotedCodes(in revision: String, from original: String) -> String {
        guard revision != original, original.contains("“") || original.contains("\"") else { return revision }
        let source = original as NSString, edited = revision as NSString
        let before = quotedCodes.matches(in: original, range: NSRange(location: 0, length: source.length))
        guard !before.isEmpty else { return revision }
        let after = quotedCodes.matches(in: revision, range: NSRange(location: 0, length: edited.length))
        guard before.count == after.count else { return revision }

        func identifier(_ match: NSTextCheckingResult, in text: NSString) -> String {
            text.substring(with: match.range(at: 1)).replacingOccurrences(of: #"\p{Pd}"#, with: "-", options: .regularExpression)
        }
        func punctuation(_ match: NSTextCheckingResult, in text: NSString) -> String {
            text.substring(with: match.range(at: 2)) + text.substring(with: match.range(at: 3))
        }
        let result = NSMutableString(string: revision)
        for (old, new) in zip(before, after).reversed() {
            guard identifier(old, in: source) == identifier(new, in: edited),
                  punctuation(old, in: source) == punctuation(new, in: edited) else { continue }
            result.replaceCharacters(in: new.range, with: source.substring(with: old.range))
        }
        return result as String
    }

    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{M}\p{N}]+(?:['’][\p{L}\p{M}\p{N}]+)*"#)
    private static let negatives: Set<String> = [
        "aren't", "can't", "couldn't", "didn't", "doesn't", "don't", "hadn't", "hasn't",
        "haven't", "isn't", "mustn't", "needn't", "shouldn't", "wasn't", "weren't", "won't", "wouldn't"
    ]
    private static let subjects: Set<String> = ["i", "you", "he", "she", "it", "we", "they"]
    // The first and third captures identify the words next to the phrase across a rewrite.
    // The lookahead leaves the next word available as the subject of a following phrase.
    private static let willBe = try! NSRegularExpression(
        pattern: #"(?:(\b[\p{L}\p{M}\p{N}]+)\h+)?\b(?i:will)\h+(?:(nost|(?i:not))\h+)?(?i:be)\b(?=(?:\h+([\p{L}\p{M}\p{N}]+))?)"#
    )
    private static let transposedWeekdays: [String: String] = {
        var spellings: [String: String] = [:]
        for day in ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"] {
            for i in 1..<day.count {
                var letters = Array(day)
                letters.swapAt(i - 1, i)
                spellings[String(letters)] = day
            }
        }
        return spellings
    }()

    /// A specialist spelling pass can repair a missed day name. Accept only the corresponding
    /// word from its reply, keeping the rest of the first revision exactly as the author saw it.
    static func acceptingWeekdaySpellings(in text: String, from suggest: () throws -> String) rethrows -> String {
        let source = text as NSString
        let before = words.matches(in: text, range: NSRange(location: 0, length: source.length))
        let corrections = before.enumerated().compactMap { index, match -> (Int, NSRange, String)? in
            let word = source.substring(with: match.range).lowercased()
            guard let weekday = transposedWeekdays[word], weekday != word else { return nil }
            return (index, match.range, weekday)
        }
        guard !corrections.isEmpty else { return text }
        let suggestion = try suggest() as NSString
        let after = words.matches(in: suggestion as String, range: NSRange(location: 0, length: suggestion.length))
        guard before.count == after.count else { return text }
        let result = NSMutableString(string: text)
        for (index, range, weekday) in corrections.reversed() {
            let spelling = suggestion.substring(with: after[index].range)
            if spelling.lowercased() == weekday { result.replaceCharacters(in: range, with: spelling) }
        }
        return result as String
    }

    // Only the comparison copy is normalized. The user's text and the model output stay intact.
    static func comparisonSource(_ source: String, revision: String, proofread: Bool) -> String? {
        guard let source = restoringContextualNot(in: source, comparedWith: revision, checkNeighbors: !proofread) else { return nil }
        // This phrase has its own contextual anchors. The other spelling repairs rely on
        // word-for-word alignment, which is only expected during mechanical proofreading.
        guard proofread else { return source }
        let original = source as NSString
        let edited = revision as NSString
        let before = words.matches(in: source, range: NSRange(location: 0, length: original.length))
        let after = words.matches(in: revision, range: NSRange(location: 0, length: edited.length))
        guard before.count == after.count else { return source }

        let comparable = NSMutableString(string: source)
        for i in before.indices.reversed() {
            let old = original.substring(with: before[i].range).lowercased()
            let replacement = edited.substring(with: after[i].range)
            let new = replacement.lowercased().replacingOccurrences(of: "’", with: "'")
            if transposedWeekdays[old] != new {
                guard negatives.contains(new), old == new.replacingOccurrences(of: "'", with: "") else { continue }
                // "Cant" and "wont" are also words. Accept these repairs only after the same subject pronoun.
                if old == "cant" || old == "wont" {
                    guard i > 0 else { continue }
                    let subject = original.substring(with: before[i - 1].range).lowercased()
                    guard subjects.contains(subject), subject == edited.substring(with: after[i - 1].range).lowercased() else { continue }
                }
            }
            comparable.replaceCharacters(in: before[i].range, with: replacement)
        }
        return comparable as String
    }

    // "Nost" can be a name. Only lowercase "nost" between the modal and "be" is a repair.
    // Match the phrases in order so a new negative in another clause cannot stand in for this one.
    private static func restoringContextualNot(in source: String, comparedWith revision: String, checkNeighbors: Bool) -> String? {
        guard source.contains("nost") else { return source }
        func phrases(in text: String) -> [(left: String?, word: String?, right: String?, range: NSRange)] {
            let string = text as NSString
            return willBe.matches(in: text, range: NSRange(location: 0, length: string.length)).map { match in
                func word(_ group: Int) -> String? {
                    let range = match.range(at: group)
                    return range.location == NSNotFound ? nil : string.substring(with: range).lowercased()
                }
                return (word(1), word(2), word(3), match.range(at: 2))
            }
        }

        let before = phrases(in: source)
        guard before.contains(where: { $0.word == "nost" }) else { return source }
        let after = phrases(in: revision)
        guard before.count == after.count else { return nil }
        let comparable = NSMutableString(string: source)
        for (old, new) in zip(before, after).reversed() {
            if old.word == "nost", new.word == "not" {
                // A rewrite may move entire clauses while keeping the same number of negatives.
                guard !checkNeighbors || (old.left == new.left && old.right == new.right) else { return nil }
                comparable.replaceCharacters(in: old.range, with: "not")
            } else if old.word != new.word {
                return nil
            }
        }
        return comparable as String
    }
}
