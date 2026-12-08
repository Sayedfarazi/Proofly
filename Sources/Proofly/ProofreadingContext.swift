import AppKit
import NaturalLanguage

/// The editor supplies UTF-16 offsets. Only trust surrounding text when those
/// offsets identify the exact selection used for inference.
struct ProofreadingContext {
    private var startsSentence = false
    private var continuesOnSameLine = false
    private var clippedPrefix = 0
    private var clippedSuffix = 0

    static let standalone = ProofreadingContext(startsSentence: true)

    private init(startsSentence: Bool) {
        self.startsSentence = startsSentence
    }

    init(selection: String, document: String?, range: CFRange) {
        guard let document else {
            startsSentence = range.location == 0 && range.length == selection.utf16.count
            return
        }
        guard range.location >= 0, range.length == selection.utf16.count,
              let span = Range(NSRange(location: range.location, length: range.length), in: document),
              document[span].utf16.elementsEqual(selection.utf16) else {
            startsSentence = range.location < 0 && document.utf16.elementsEqual(selection.utf16)
            return
        }

        let before = document[..<span.lowerBound]
        let after = document[span.upperBound...]
        if let previous = before.last, Self.isWordCharacter(previous) {
            clippedPrefix = selection.prefix(while: Self.isWordCharacter).count
        }
        if let next = after.first, Self.isWordCharacter(next) {
            clippedSuffix = selection.dropFirst(clippedPrefix).reversed().prefix(while: Self.isWordCharacter).count
        }

        let word = document[span].drop(while: { $0.isWhitespace || "\"'“‘(".contains($0) })
        startsSentence = clippedPrefix == 0 && Self.isSentenceBoundary(document[..<word.startIndex])
        let remainingLine = after.prefix(while: { !$0.isNewline })
        let lastSelected = selection.last(where: { !$0.isWhitespace || $0.isNewline })
        continuesOnSameLine = clippedSuffix > 0 || (lastSelected?.isNewline != true && remainingLine.contains { !$0.isWhitespace })
    }

    func editableText(in selection: String) -> Substring {
        selection.dropFirst(clippedPrefix).dropLast(clippedSuffix)
    }

    @MainActor
    func applying(to revised: String, original: String) -> String {
        let editable = editableText(in: original)
        guard !editable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return original }
        var result = applyingInitialCase(to: revised, original: String(editable))
        if continuesOnSameLine {
            // An added period would split the unselected remainder of the sentence.
            // Retain the selected ending, including any comma, closing quote or space.
            let originalSuffix = editable.reversed().prefix { $0.isWhitespace || $0.isPunctuation }
            let modelSuffix = result.reversed().prefix { $0.isWhitespace || $0.isPunctuation }
            result = String(result.dropLast(modelSuffix.count)) + String(originalSuffix.reversed())
        }
        return String(original.prefix(clippedPrefix)) + result + original.suffix(clippedSuffix)
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    private static func isSentenceBoundary(_ before: Substring) -> Bool {
        let end = before.reversed().drop { (!$0.isNewline && $0.isWhitespace) || "\"'“”‘’()".contains($0) }
        guard let last = end.first else { return true }
        if last.isNewline || "!?".contains(last) { return true }
        guard last == ".", before.last != "." else { return false }
        let word = String(end.dropFirst().prefix { $0.isLetter || $0 == "." }.reversed()).lowercased()
        return word.count > 1 && !word.contains(".") && !abbreviations.contains(word)
    }

    private static let abbreviations: Set<String> = ["dr", "mr", "mrs", "ms", "prof", "sr", "jr", "vs", "etc", "fig", "no", "st"]

    private static let firstWord = try! NSRegularExpression(pattern: #"\A[\s"'“‘(]*([A-Za-z]+)"#)
    private static let proseEnding = try! NSRegularExpression(pattern: #"\A(?:$|\s+(?!\s*(?:[(={]|--?[A-Za-z]))|[,.!?](?:\s|$)|['’](?:s|re|ll|ve|d|t)\b)"#)

    // Names and nouns can have deliberate casing. Only override the model for a
    // recognized English word used as another part of speech in this passage.
    @MainActor
    private static func takesSentenceCase(_ word: Range<String.Index>, in text: String) -> Bool {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        guard tagger.dominantLanguage == .english,
              let tag = tagger.tag(at: word.lowerBound, unit: .word, scheme: .lexicalClass).0,
              [NLTag.verb, .adverb, .adjective, .pronoun, .determiner, .preposition, .conjunction].contains(tag)
        else { return false }
        let spelling = NSSpellChecker.shared.checkSpelling(of: text[word].lowercased(), startingAt: 0,
            language: "en_US", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        return spelling.location == NSNotFound
    }

    @MainActor
    private func applyingInitialCase(to revised: String, original: String) -> String {
        func firstWord(in text: String) -> Range<String.Index>? {
            Self.firstWord.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
                .flatMap { Range($0.range(at: 1), in: text) }
        }
        guard let sourceRange = firstWord(in: original), let revisedRange = firstWord(in: revised) else { return revised }
        let source = original[sourceRange], target = revised[revisedRange]
        guard source.first?.isLowercase == true else { return revised }
        let suffix = String(original[sourceRange.upperBound...])
        let prose = Self.proseEnding.firstMatch(in: suffix, range: NSRange(suffix.startIndex..., in: suffix)) != nil
        let desired: String
        if !prose || source.contains(where: \.isUppercase) {
            guard source.lowercased() == target.lowercased() else { return revised }
            desired = String(source)
        } else if startsSentence && target.first?.isLowercase == true && Self.takesSentenceCase(revisedRange, in: revised) {
            desired = target.prefix(1).uppercased() + target.dropFirst()
        } else if !startsSentence && source != "i" && source == target.lowercased() && Self.takesSentenceCase(sourceRange, in: original) {
            desired = String(source)
        } else {
            return revised
        }
        return revised.replacingCharacters(in: revisedRange, with: desired)
    }
}
