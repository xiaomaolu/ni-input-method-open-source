import Foundation

public enum OpusTranslationPolicy {
    public static let modelID = "opus-zh-en-int8"

    public static func requestBody(messages: [AIChatMessage], purpose: AIChatRequestPurpose,
                                   streaming: Bool) throws -> Data {
        guard purpose != .candidate else { throw AIClientError.invalidResponse }
        var source = messages.last(where: { $0.role == "user" })?.content ?? ""
        if purpose == .connectionTest { source = "明天见。" }
        if messages.first?.content == AITranslationGenerator.messages(text: "").first?.content,
           let object = try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any],
           let text = object["text"] as? String { source = text }
        guard !source.isEmpty else { throw AIClientError.emptyTranslations }
        guard LocalModelRequestPolicy.translationTarget(for: source) == "English" else {
            throw AIClientError.unsupportedTranslationDirection
        }
        return try JSONSerialization.data(withJSONObject: [
            "model": modelID, "messages": [["role": "user", "content": source]], "stream": streaming,
        ])
    }
}
