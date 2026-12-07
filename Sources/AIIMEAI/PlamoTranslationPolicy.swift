import Foundation

/// PLaMo's bundled chat template converts these options into PFML3.
public enum PlamoTranslationPolicy {
    public static let modelID = "plamo3-08b-q4"

    public static func requestBody(messages: [AIChatMessage], purpose: AIChatRequestPurpose,
                                   streaming: Bool) throws -> Data {
        guard purpose != .candidate else { throw AIClientError.invalidResponse }
        var source = messages.last(where: { $0.role == "user" })?.content ?? ""
        if purpose == .connectionTest { source = "明天见。" }
        if messages.first?.content == AITranslationGenerator.messages(text: "").first?.content,
           let object = try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any],
           let text = object["text"] as? String { source = text }
        guard !source.isEmpty, !source.contains("<|plamo:") else { throw AIClientError.invalidResponse }
        let target = LocalModelRequestPolicy.translationTarget(for: source) == "English" ? "en" : "zh-hans"
        let body: [String: Any] = [
            "model": modelID,
            "messages": [["role": "user", "content": source]],
            "chat_template_kwargs": ["target_lang": target],
            "temperature": 0, "max_tokens": 512, "stream": streaming,
            "stop": ["<|plamo:tag|>", "<|plamo:bos|>"],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }
}
