import Foundation
import NaturalLanguage
import llama

/// CoEdIT uses a T5 encoder input and a separate, unprompted decoder output for each edited sentence.
enum CoEdITTextEditor {
    // Both upstream CoEdIT tokenizers specify a maximum sequence length of 512.
    private static let tokenLimit = 512

    static func revise(_ passages: [String], action: WritingToolsAction, model: OpaquePointer,
                       cpuOnly: Bool) throws -> [String] {
        var architecture = [CChar](repeating: 0, count: 32)
        guard llama_model_meta_val_str(model, "general.architecture", &architecture, architecture.count) > 0,
              String(cString: architecture) == "t5" else {
            throw TextEditingError(message: "This encoder–decoder model is incompatible with Proofly’s text editor.")
        }
        guard let vocabulary = llama_model_get_vocab(model), llama_model_decoder_start_token(model) >= 0 else {
            throw TextEditingError(message: "The editing model is missing its tokenizer or decoder start token.")
        }
        let grammar = "Fix grammatical errors in this sentence: "
        let grammarFallback = "Improve the clarity of this sentence: "
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.setLanguage(.english)

        func sentences(_ text: String) -> [Range<String.Index>] {
            tokenizer.string = text
            return tokenizer.tokens(for: text.startIndex..<text.endIndex).compactMap { range in
                let text = text[range]
                guard let first = text.firstIndex(where: { !$0.isWhitespace }),
                      let last = text.lastIndex(where: { !$0.isWhitespace }) else { return nil }
                return first..<text.index(after: last)
            }
        }
        func edit(_ prefix: String, _ source: String) throws -> String {
            var revised = try generate(prefix + source, model: model, vocabulary: vocabulary, cpuOnly: cpuOnly)
            if prefix == grammar {
                let pluralQuestion = #"(?i)^does\h+(?:those|these|we|they|you)\b"#
                if source.range(of: pluralQuestion, options: .regularExpression) != nil,
                   revised.range(of: pluralQuestion, options: .regularExpression) != nil {
                    revised = try generate("Correct the spelling and grammar of this sentence: " + source,
                                           model: model, vocabulary: vocabulary, cpuOnly: cpuOnly)
                }
                revised = try LocalProofreadingGuard.acceptingWeekdaySpellings(in: revised) {
                    try generate("Correct the spelling of the day of the week: " + revised,
                                 model: model, vocabulary: vocabulary, cpuOnly: cpuOnly)
                }
            }
            var result = LocalProofreadingGuard.restoringQuotedCodes(in: revised, from: source)
            if let last = source.last, ".!?".contains(last), let generated = result.last, ",;".contains(generated) {
                result = String(result.dropLast()) + String(last)
            }
            return result
        }
        func acceptable(_ revision: String, original: String) -> Bool {
            LocalTextEditor.preservesProtectedTerms(in: revision, from: original, action: .proofread)
                && participants(in: revision).isSubset(of: participants(in: original))
        }

        return try passages.map { passage in
            let spans = sentences(passage)
            // Give the grammar pass context from neighboring sentences when they fit in the encoder.
            var contextual: [String] = []
            if spans.count > 1, try inputTokens(grammar + passage, vocabulary: vocabulary).count <= tokenLimit {
                let candidate = try edit(grammar, passage)
                let parts = sentences(candidate)
                if parts.count == spans.count { contextual = parts.map { String(candidate[$0]) } }
            }
            var result = ""
            var previousEnd = passage.startIndex
            for (index, span) in spans.enumerated() {
                try Task.checkCancellation()
                let original = String(passage[span])
                var candidate = try contextual.isEmpty ? edit(grammar, original) : contextual[index]
                if !contextual.isEmpty, !CoEdITRevisionGuard.preservesGrammarDetails(in: candidate, from: original) {
                    // Neighbors can encourage T5 to infer the kind of date or event
                    // being discussed. Retry just this sentence without that context.
                    candidate = try edit(grammar, original)
                }
                var corrected = CoEdITRevisionGuard.preservingPeriods(in: candidate, from: original)
                if !acceptable(corrected, original: original) {
                    corrected = CoEdITRevisionGuard.preservingPeriods(in: try edit(grammarFallback, original), from: original)
                    guard acceptable(corrected, original: original) else {
                        throw TextEditingError(message: "CoEdIT changed a fact or participant in the sentence. Try another model.")
                    }
                }
                if !CoEdITRevisionGuard.preservesGrammarDetails(in: corrected, from: original) {
                    corrected = original
                }
                if action == .rewrite {
                    let rewrite = CoEdITRevisionGuard.preservingPeriods(in: try edit("Rewrite this sentence for clarity: ", corrected), from: original)
                    if acceptable(rewrite, original: original), CoEdITRevisionGuard.preservesDetails(in: rewrite, from: corrected) {
                        corrected = rewrite
                    }
                }
                result += passage[previousEnd..<span.lowerBound] + corrected
                previousEnd = span.upperBound
            }
            result += passage[previousEnd...]
            return result
        }
    }

    // A grammatical repair should not introduce a new speaker, addressee or recipient.
    private static func participants(in text: String) -> Set<Int> {
        let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        let groups = [["i", "me", "my", "mine", "myself"], ["we", "us", "our", "ours", "ourselves"],
                      ["you", "your", "yours", "yourself", "yourselves"], ["he", "him", "his", "himself"],
                      ["she", "her", "hers", "herself"], ["they", "them", "their", "theirs", "themselves"]]
        return Set(groups.indices.filter { !words.isDisjoint(with: groups[$0]) })
    }

    private static func inputTokens(_ prompt: String, vocabulary: OpaquePointer) throws -> [llama_token] {
        var tokens = [llama_token](repeating: 0, count: prompt.utf8.count + 8)
        let count = llama_tokenize(vocabulary, prompt, Int32(prompt.utf8.count), &tokens, Int32(tokens.count), true, false)
        guard count > 0 else { throw TextEditingError(message: "CoEdIT could not read the selected text.") }
        tokens.removeLast(tokens.count - Int(count))
        let eos = llama_vocab_eos(vocabulary)
        if tokens.last != eos { tokens.append(eos) }
        return tokens
    }

    private static func generate(_ prompt: String, model: OpaquePointer, vocabulary: OpaquePointer,
                                 cpuOnly: Bool) throws -> String {
        let tokens = try inputTokens(prompt, vocabulary: vocabulary)
        guard tokens.count <= tokenLimit else {
            throw TextEditingError(message: "A sentence exceeds CoEdIT’s 512-token limit. Select a shorter sentence or use another model.")
        }
        guard !tokens.contains(where: { llama_vocab_get_attr(vocabulary, $0).rawValue & LLAMA_TOKEN_ATTR_UNKNOWN.rawValue != 0 }) else {
            throw TextEditingError(message: "This sentence contains a character CoEdIT cannot represent. Try another writing model.")
        }

        var params = llama_context_default_params()
        params.n_ctx = UInt32(tokenLimit)
        params.n_ubatch = UInt32(tokens.count)
        params.n_batch = UInt32(tokens.count)
        if cpuOnly {
            params.offload_kqv = false
            params.op_offload = false
        }
        guard let context = llama_init_from_model(model, params) else {
            throw TextEditingError(message: "CoEdIT could not allocate its editing context.")
        }
        defer { llama_free(context) }
        guard let batch = llama_batch_ext_init(context) else {
            throw TextEditingError(message: "CoEdIT could not allocate its token batch.")
        }
        defer { llama_batch_ext_free(batch) }

        func process(_ input: [llama_token], position: Int32, type: llama_process_type) throws {
            try Task.checkCancellation()
            llama_batch_ext_clear(batch)
            for (index, token) in input.enumerated() {
                let entry = llama_batch_ext_add_token(batch, 0, token)
                var pos = position + Int32(index)
                guard entry >= 0, llama_batch_ext_set_pos(batch, entry, &pos),
                      llama_batch_ext_set_output_logits(batch, entry, index == input.count - 1) else {
                    throw TextEditingError(message: "CoEdIT could not process the selected sentence.")
                }
            }
            guard llama_process(context, type, batch) == 0 else {
                throw TextEditingError(message: "CoEdIT could not finish editing the selected sentence.")
            }
        }

        try process(tokens, position: 0, type: LLAMA_PROCESS_TYPE_ENCODE)
        guard let sampler = llama_sampler_init_greedy() else {
            throw TextEditingError(message: "CoEdIT could not start its decoder.")
        }
        defer { llama_sampler_free(sampler) }
        var token = llama_model_decoder_start_token(model)
        var output = [llama_token]()
        for position in 0..<min(tokenLimit, tokens.count * 2 + 48) {
            try process([token], position: Int32(position), type: LLAMA_PROCESS_TYPE_DECODE)
            token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocabulary, token) {
                guard !output.isEmpty else { throw TextEditingError(message: "CoEdIT returned an empty sentence.") }
                let size = -llama_detokenize(vocabulary, output, Int32(output.count), nil, 0, true, false)
                guard size > 0 else { throw TextEditingError(message: "CoEdIT returned unreadable text.") }
                var bytes = [CChar](repeating: 0, count: Int(size))
                guard llama_detokenize(vocabulary, output, Int32(output.count), &bytes, size, true, false) == size else {
                    throw TextEditingError(message: "CoEdIT returned unreadable text.")
                }
                return String(decoding: bytes.map(UInt8.init(bitPattern:)), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            output.append(token)
        }
        throw TextEditingError(message: "CoEdIT reached its output limit. Select a shorter sentence.")
    }
}
