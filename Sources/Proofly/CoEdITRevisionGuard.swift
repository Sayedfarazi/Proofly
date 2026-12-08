import Foundation
import NaturalLanguage

enum CoEdITRevisionGuard {
    // A spelling replacement consumes an original word. An extra noun or adjective
    // inserted beside otherwise matching words introduces detail into the grammar pass.
    static func preservesGrammarDetails(in revision: String, from source: String) -> Bool {
        guard revision != source else { return true }
        func words(_ text: String) -> [Substring] {
            text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        }
        let sourceWords = words(source)
        let before = sourceWords.map { $0.lowercased() }
        let revisedWords = words(revision)
        let after = revisedWords.map { $0.lowercased() }
        let difference = after.difference(from: before)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let index, _, _): removed.insert(index)
            case .insert(let index, _, _): inserted.insert(index)
            }
        }
        guard !inserted.isEmpty else { return true }
        func tagger(for text: String) -> NLTagger {
            let tagger = NLTagger(tagSchemes: [.lexicalClass])
            tagger.string = text
            tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
            return tagger
        }
        let sourceTagger = tagger(for: source), revisedTagger = tagger(for: revision)
        let functionTags: Set<NLTag> = [.determiner, .preposition, .conjunction, .pronoun, .particle]
        let movedWords = Set(removed.map { before[$0] })
        var old = 0, new = 0
        while old < before.count || new < after.count {
            var replacedWords = 0
            while removed.contains(old) {
                let tag = sourceTagger.tag(at: sourceWords[old].startIndex, unit: .word, scheme: .lexicalClass).0
                if tag.map(functionTags.contains) != true { replacedWords += 1 }
                old += 1
            }
            var newDetails = 0
            while inserted.contains(new) {
                if !movedWords.contains(after[new]) {
                    let tag = revisedTagger.tag(at: revisedWords[new].startIndex, unit: .word, scheme: .lexicalClass).0
                    if tag == .noun || tag == .adjective { newDetails += 1 }
                }
                new += 1
            }
            if newDetails > replacedWords { return false }
            // The next words are equal in the aligned source and revision.
            old += 1
            new += 1
        }
        return true
    }

    static func preservingPeriods(in revision: String, from source: String) -> String {
        guard revision != source else { return source }
        func ending(_ text: String) -> Range<String.Index> {
            let closing = "\"'”’)]}"
            let last = text.lastIndex(where: { !closing.contains($0) }).map { text.index(after: $0) } ?? text.startIndex
            let start = text[..<last].lastIndex(where: { $0 != "." && $0 != "…" })
                .map { text.index(after: $0) } ?? text.startIndex
            return start..<last
        }
        let originalEnd = source[ending(source)]
        let generatedEnd = ending(revision)
        var result = revision
        if originalEnd.contains("…") || originalEnd.count >= 3 {
            if generatedEnd.isEmpty, let preceding = revision[..<generatedEnd.lowerBound].last, preceding.isPunctuation {
                return source
            }
            result.replaceSubrange(generatedEnd, with: originalEnd)
        } else if revision[generatedEnd].count > 1 || revision[generatedEnd].contains("…") {
            result.replaceSubrange(generatedEnd, with: ".")
        }
        // If a model deletes or restyles an interior ellipsis in a rewritten
        // sentence, its intended position can be ambiguous. Keep the source.
        func ellipses(_ text: String) -> [Substring] {
            text.matches(of: #/\.{3,}|…+/#).map { text[$0.range] }
        }
        return ellipses(source) == ellipses(result) ? result : source
    }

    private enum TransferDirection: Hashable { case source, destination }
    private struct TransferEndpoint: Hashable {
        let verb: String
        let object: String
    }
    private typealias TaggedWord = (text: Substring, lemma: String, tag: NLTag?)
    private typealias TransferRoles = [TransferEndpoint: Set<TransferDirection>]
    private static let transferVerbs: Set<String> = [
        "copy", "move", "transfer", "send", "forward", "ship", "deliver", "paste",
        "upload", "download", "import", "export"
    ]

    // Compare the role of each named endpoint independently. Swapping the order of
    // "to the archive" and "from the draft" leaves both roles intact.
    private static func transferRoles(in words: [TaggedWord], text: String) -> TransferRoles {
        var result: TransferRoles = [:]
        var verb: String?
        for (i, word) in words.enumerated() {
            if word.tag == .verb || (i == 0 && transferVerbs.contains(word.lemma)) {
                verb = transferVerbs.contains(word.lemma) ? word.lemma : nil
                continue
            }
            guard let verb else { continue }
            let direction: TransferDirection
            switch word.lemma {
            case "from", "off": direction = .source
            case "of" where i > 0 && ["out", "off"].contains(words[i - 1].lemma): direction = .source
            case "to", "into", "onto": direction = .destination
            default: continue
            }
            // Infinitival "to" introduces an action, not an endpoint. Locate the
            // noun phrase directly following the preposition, retaining modifiers
            // that distinguish endpoints such as the old folder and the new folder.
            var object: [String] = [], hasNoun = false
            var last = word.text.endIndex
            for next in words.dropFirst(i + 1) {
                guard text[last..<next.text.startIndex].allSatisfy(\.isWhitespace) else { break }
                last = next.text.endIndex
                if next.tag == .determiner && object.isEmpty && next.text != "A" { continue }
                let isLabel = next.text.count == 1 && next.text.first?.isUppercase == true
                guard next.tag == .noun || next.tag == .adjective || isLabel else { break }
                object.append(next.lemma)
                hasNoun = hasNoun || next.tag == .noun || isLabel
            }
            if hasNoun {
                let endpoint = TransferEndpoint(verb: verb, object: object.joined(separator: " "))
                result[endpoint, default: []].insert(direction)
            }
        }
        return result
    }

    private static let scales: Set<String> = ["hundred", "thousand", "million", "billion", "trillion", "quadrillion", "quintillion"]
    private static let cardinalWords = Set("""
        zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen
        seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety
        """.split(whereSeparator: \.isWhitespace).map(String.init)).union(scales)

    // CoEdIT's clarity task can invent a purpose or destination for a perfectly good
    // sentence. Allow substitutions, but keep the mechanical edit if a paraphrase
    // expands the set of entities, nouns, or modifiers beyond the source.
    static func preservesDetails(in revision: String, from source: String) -> Bool {
        guard revision != source else { return true }
        let spelling = NumberFormatter()
        spelling.numberStyle = .spellOut
        spelling.locale = Locale(identifier: "en_US")
        func terms(in text: String) -> (nouns: Set<String>, modifiers: Set<String>, names: Set<String>, quantities: [String], transfers: TransferRoles) {
            var nouns = Set<String>(), modifiers = Set<String>(), names = Set<String>()
            var quantities: [String] = [], taggedWords: [TaggedWord] = []
            var lastNumberEnd: String.Index?, lastWasScale = false
            let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma, .nameType])
            tagger.string = text
            let range = text.startIndex..<text.endIndex
            tagger.setLanguage(.english, range: range)
            tagger.enumerateTags(in: range, unit: .word, scheme: .lexicalClass,
                                 options: [.omitWhitespace, .omitPunctuation]) { tag, span in
                let word = String(text[span]).lowercased()
                if tag == .number {
                    let number = UInt64(word).flatMap { spelling.string(from: NSNumber(value: $0)) }
                        ?? (cardinalWords.contains(word) ? word : nil)
                    if let number {
                        let normalized = number.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
                        let gap = lastNumberEnd.map { text[$0..<span.lowerBound] }
                        // Hyphenated compounds are a single quantity. A connector after
                        // a scale is optional in "one hundred (and) twenty".
                        let continuation = gap.map { gap in
                            gap.allSatisfy { $0.isWhitespace || $0 == "-" || $0 == "‐" || $0 == "‑" } ||
                                (lastWasScale && gap.trimmingCharacters(in: .whitespaces).lowercased() == "and")
                        } ?? false
                        if continuation {
                            quantities[quantities.count - 1] += " " + normalized
                        } else {
                            // A scale without an explicit coefficient means one ("a hundred").
                            quantities.append(scales.contains(normalized) ? "one " + normalized : normalized)
                        }
                        lastNumberEnd = span.upperBound
                        lastWasScale = scales.contains(word)
                    }
                }
                let lemma = tagger.tag(at: span.lowerBound, unit: .word, scheme: .lemma).0?.rawValue.lowercased() ?? word
                taggedWords.append((text[span], lemma, tag))
                if tag == .noun { nouns.insert(lemma) }
                if tag == .adjective || tag == .adverb { modifiers.insert(lemma) }
                let name = tagger.tag(at: span.lowerBound, unit: .word, scheme: .nameType).0
                if name == .personalName || name == .placeName || name == .organizationName { names.insert(word) }
                return true
            }
            return (nouns, modifiers, names, quantities.sorted(), transferRoles(in: taggedWords, text: text))
        }
        let before = terms(in: source), after = terms(in: revision)
        guard before.quantities == after.quantities else { return false }
        for (endpoint, roles) in after.transfers {
            if let originalRoles = before.transfers[endpoint], !roles.isSubset(of: originalRoles) { return false }
        }
        func words(in text: String) -> Set<String> {
            Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        }
        // Keeping a count alone can still turn rows into lines or capacity into a
        // scheduled event. For counted statements, keep the nouns that give it context.
        if !before.quantities.isEmpty {
            let revisedConcepts = after.nouns.union(after.modifiers).union(words(in: revision))
            guard before.nouns.isSubset(of: revisedConcepts) else { return false }
        }
        let sourceWords = words(in: source)
        guard after.names.isSubset(of: sourceWords) else { return false }
        // The same noun can become a modifier when the model reorders a phrase.
        let sourceConcepts = before.nouns.union(before.modifiers).union(sourceWords)
        if after.nouns.union(after.modifiers).isSubset(of: sourceConcepts) { return true }
        return after.nouns.count <= before.nouns.count && after.modifiers.count <= before.modifiers.count
    }
}
