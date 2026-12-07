import Testing
import Foundation
@testable import AIIMEAI

@Test func sentenceDisplayPreservesClauses() {
    #expect(TranslationDisplayFormatter.summary("Don't rush; take your time.", source: "不用着急", maximumCharacters: 80)
        == "Don't rush; take your time.")
    #expect(TranslationDisplayFormatter.summary("to survey · to measure", source: "进行测量") == "to survey")
}

@Test func translationCacheIsolatesModelsAndDirections() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("translations.json")
    let first = CandidateTranslationPolicy.cacheScope(provider: "local", endpoint: "", model: "a")
    let second = CandidateTranslationPolicy.cacheScope(provider: "local", endpoint: "", model: "b")
    #expect(first != second)
    #expect(first != CandidateTranslationPolicy.cacheScope(provider: "api", endpoint: "https://example.com", model: "a"))
    let store = TranslationCacheStore(fileURL: url)
    store.store(source: "还没收到", translation: "legacy")
    store.store(source: "还没收到", translation: "I haven't received it yet.", scope: first)
    store.store(source: "还没收到", translation: "Not received yet.", scope: second)
    let reloaded = TranslationCacheStore(fileURL: url)
    #expect(reloaded.suggestions(for: "还没收到", scope: first) == ["I haven't received it yet."])
    #expect(reloaded.suggestions(for: "还没收到", scope: second) == ["Not received yet."])
    #expect(reloaded.suggestions(for: "还没收到") == ["legacy"])
    #expect(reloaded.suggestions(for: "I haven't received it yet.", scope: first).isEmpty)
}

@Test func wholePhrasePolicyCoversPhrasesInBothDirections() {
    #expect(CandidateTranslationPolicy.requiresWholePhrase("不用着急"))
    #expect(CandidateTranslationPolicy.requiresWholePhrase("Take your time."))
    #expect(!CandidateTranslationPolicy.requiresWholePhrase("价格"))
    #expect(!CandidateTranslationPolicy.requiresWholePhrase("price"))
}

@Test func concurrentTranslationCacheWritesPersistEverySource() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("translations.json")
    let store = TranslationCacheStore(fileURL: url)
    DispatchQueue.concurrentPerform(iterations: 30) { index in
        store.store(source: "词语\(index)", translation: "translation \(index)", scope: "model")
    }
    let reloaded = TranslationCacheStore(fileURL: url)
    for index in 0..<30 {
        #expect(reloaded.suggestions(for: "词语\(index)", scope: "model") == ["translation \(index)"])
    }
    store.removeAll()
    #expect(TranslationCacheStore(fileURL: url).suggestions(for: "词语0", scope: "model").isEmpty)
}

@Test func localTranslationRequestUsesModelSpecificPromptOnce() throws {
    for model in ["qwen35-08b-q4", "qwen3-06b-q8"] {
        let client = OpenAICompatibleClient(configuration: .init(endpoint: "http://127.0.0.1:1234/v1",
            model: model, apiKey: "test-token", provider: .niLocal))
        let source = "不是今天，是明天"
        for messages in [AIStreamingTranslationGenerator.messages(text: source),
                         LocalCandidateGlossGenerator.messages(source: source, model: model)] {
            let request = try client.makeRequest(messages: messages, purpose: .translation)
            let data = try #require(request.httpBody)
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let sentMessages = try #require(body["messages"] as? [[String: String]])
            #expect(sentMessages.last?["content"] == (model == "qwen35-08b-q4" ? "待译文本：\n" + source : source))
            #expect((body["temperature"] as? NSNumber)?.doubleValue == 0)
        }
    }
}

@Test func translationDisplayUsesOneMeaningByDefault() {
    #expect(
        TranslationDisplayFormatter.summary("to survey · to measure")
            == "to survey"
    )
}

@Test func translationDisplayPrefersMeaningOverNameMetadata() {
    #expect(
        TranslationDisplayFormatter.summary("surname Che · car") == "car"
    )
}

@Test func translationDisplayCanShowTwoMeanings() {
    #expect(
        TranslationDisplayFormatter.summary(
            "cooked rice · meal · food",
            maximumMeanings: 2
        ) == "cooked rice · meal"
    )
}

@Test func translationDisplayTruncatesOneLongMeaning() {
    let value = TranslationDisplayFormatter.summary(
        "an unnecessarily long explanatory translation",
        maximumCharacters: 18
    )
    #expect(value == "an unnecessarily…")
}
