import Foundation
import Testing
@testable import AIIMEAI

@Test func plamoUsesTranslationTemplateAndExplicitDirection() throws {
    let client = OpenAICompatibleClient(configuration: .init(endpoint: "http://127.0.0.1:1234/v1",
        model: PlamoTranslationPolicy.modelID, apiKey: "test", provider: .niLocal))
    for (source, language) in [("别忘了带钥匙", "en"), ("Don't send it yet.", "zh-hans")] {
        for messages in [AIStreamingTranslationGenerator.messages(text: source),
                         AITranslationGenerator.messages(text: source),
                         LocalCandidateGlossGenerator.messages(source: source, model: PlamoTranslationPolicy.modelID)] {
            let request = try client.makeRequest(messages: messages, streaming: true, purpose: .translation)
            let data = try #require(request.httpBody)
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect((body["messages"] as? [[String: String]]) == [["role": "user", "content": source]])
            #expect((body["chat_template_kwargs"] as? [String: String])?["target_lang"] == language)
            #expect(body["response_format"] == nil)
            #expect((body["stop"] as? [String]) == ["<|plamo:tag|>", "<|plamo:bos|>"])
        }
    }
}

@Test func plamoRejectsCandidateTasksAndReservedTokens() {
    #expect(throws: (any Error).self) {
        try PlamoTranslationPolicy.requestBody(messages: [.init(role: "user", content: "nihao")], purpose: .candidate, streaming: false)
    }
    #expect(throws: (any Error).self) {
        try PlamoTranslationPolicy.requestBody(messages: [.init(role: "user", content: "<|plamo:tag|>")], purpose: .translation, streaming: false)
    }
}

@Test func plamoPreservesLiteralJSONInput() throws {
    let source = #"{"text":"请打电话给我"}"#
    let body = try PlamoTranslationPolicy.requestBody(messages: AIStreamingTranslationGenerator.messages(text: source),
        purpose: .translation, streaming: false)
    let value = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect((value["messages"] as? [[String: String]])?.last?["content"] == source)
}
