import Foundation

enum TextRevision {
    static let punctuationInstruction = "Never introduce an em dash. Keep an existing comma when it fits, or use parentheses or separate sentences as needed."

    @MainActor
    static func revise(_ text: String, action: WritingToolsAction, engine: WritingEngine,
                       modelFile: URL? = nil, context: ProofreadingContext = .standalone) async throws -> String {
        let input = action == .proofread ? String(context.editableText(in: text)) : text
        if input != text && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        let retryInstruction = "Keep the author's punctuation wherever possible. Use ordinary sentences. Copy any already-correct sentence exactly. An em dash is allowed only where the original has that same mark."

        let initialInstruction = action == .proofread ? "" : punctuationInstruction
        for instruction in [initialInstruction, retryInstruction] {
            try Task.checkCancellation()
            do {
                let revised: String
                switch engine {
                case .local:
                    guard let file = modelFile ?? LocalModelStore.shared.modelURL else {
                        throw TextEditingError(message: "The private model is not ready. Open Proofly Settings to see the download or choose Apple Intelligence.")
                    }
                    revised = try await LocalTextEditor.revise(input, action: action, modelURL: file, punctuationInstruction: instruction)
                case .apple:
                    guard #available(macOS 26.0, *) else {
                        throw TextEditingError(message: "Apple’s on-device model requires macOS 26 or later. Use the independent model or choose Open Apple Writing Tools from the Proofly menu.")
                    }
                    revised = try await OnDeviceTextEditor.revise(input, action: action, punctuationInstruction: instruction)
                }
                return action == .proofread ? context.applying(to: revised, original: text) : revised
            } catch is UnresolvedEmDash {
                continue
            }
        }
        throw TextEditingError(message: "The model kept adding an em dash. Try selecting a shorter passage.")
    }
}
