import CryptoKit
import Foundation
import llama

enum LocalChatTemplate {
    // Identify the embedded Jinja templates which b12995's C renderer cannot apply.
    private static let gemma31BTemplate = "845f1ee48e39fc942fe190da9df6a1c5db229e17a96ea08966ad1c9274e73d1b"
    private static let gemmaE4BTemplate = "241c50d86bdfe5e43307da87f559cd2416aacd67a8de46c15acc0105ef2200b7"
    private static let qwen35Template = "e60df41481b6ad20571cda7e2e1290cfee25670f1b50973f74576c9354c66336"

    private static func fingerprint(_ template: String) -> String {
        SHA256.hash(data: Data(template.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func isE4B(_ template: String) -> Bool { fingerprint(template) == gemmaE4BTemplate }

    static func render(embeddedTemplate: String, bosToken: String?, system: String, user: String) throws -> String {
        let digest = fingerprint(embeddedTemplate)
        if digest == qwen35Template {
            // Text-only turns with enable_thinking=false, as specified by Qwen's embedded Jinja.
            return "<|im_start|>system\n" + system.trimmingCharacters(in: .whitespacesAndNewlines) + "<|im_end|>\n"
                + "<|im_start|>user\n" + user.trimmingCharacters(in: .whitespacesAndNewlines) + "<|im_end|>\n"
                + "<|im_start|>assistant\n<think>\n\n</think>\n\n"
        }
        if digest == gemma31BTemplate || digest == gemmaE4BTemplate {
            guard let bosToken, !bosToken.isEmpty else {
                throw TextEditingError(message: "The model is missing its beginning-of-text token.")
            }
            // The embedded template's text-only system and user turns, with thinking disabled.
            let prompt = bosToken + "<|turn>system\n" + system.trimmingCharacters(in: .whitespacesAndNewlines)
                + "<turn|>\n<|turn>user\n" + user.trimmingCharacters(in: .whitespacesAndNewlines)
                + "<turn|>\n<|turn>model\n"
            return digest == gemma31BTemplate ? prompt + "<|channel>thought\n<channel|>" : prompt
        }

        return try system.withCString { systemText in
            try user.withCString { userText in
                try "system".withCString { systemRole in
                    try "user".withCString { userRole in
                        let messages = [llama_chat_message(role: systemRole, content: systemText),
                                        llama_chat_message(role: userRole, content: userText)]
                        var buffer = [CChar](repeating: 0, count: system.utf8.count + user.utf8.count + 8192)
                        let size = llama_chat_apply_template(embeddedTemplate, messages, messages.count, true, &buffer, Int32(buffer.count))
                        guard size > 0, Int(size) < buffer.count else {
                            throw TextEditingError(message: "This model’s instruction template is incompatible with the app.")
                        }
                        return String(decoding: buffer.prefix(Int(size)).map(UInt8.init(bitPattern:)), as: UTF8.self)
                    }
                }
            }
        }
    }
}
