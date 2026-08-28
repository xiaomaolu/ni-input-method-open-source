import Foundation
import Testing
@testable import AIIMEAI

@Test func baseEndpointIsNormalizedToChatCompletions() throws {
    let configuration = AIServiceConfiguration(
        endpoint: "https://example.com/v1/",
        model: "model",
        apiKey: "secret"
    )

    #expect(
        try configuration.validatedEndpointURL().absoluteString
            == "https://example.com/v1/chat/completions"
    )
}

@Test func fullEndpointAndQueryArePreserved() throws {
    let configuration = AIServiceConfiguration(
        endpoint: "https://example.com/proxy/chat/completions?region=cn",
        model: "model",
        apiKey: "secret"
    )

    #expect(
        try configuration.validatedEndpointURL().absoluteString
            == "https://example.com/proxy/chat/completions?region=cn"
    )
}

@Test func invalidEndpointIsRejected() {
    let configuration = AIServiceConfiguration(
        endpoint: "file:///tmp/api",
        model: "model",
        apiKey: "secret"
    )

    #expect(throws: AIClientError.invalidEndpoint) {
        try configuration.validate()
    }
}

@Test func requestUsesBearerAuthenticationAndChatMessages() throws {
    let client = OpenAICompatibleClient(
        configuration: AIServiceConfiguration(
            endpoint: "https://example.com/v1",
            model: "test-model",
            apiKey: "test-key"
        )
    )

    let request = try client.makeRequest(messages: [
        AIChatMessage(role: "user", content: "hello"),
    ])
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
    #expect(request.url?.path == "/v1/chat/completions")

    let body = try #require(request.httpBody)
    let object = try #require(
        JSONSerialization.jsonObject(with: body) as? [String: Any]
    )
    #expect(object["model"] as? String == "test-model")
    #expect(object["stream"] == nil)
    let messages = try #require(object["messages"] as? [[String: String]])
    #expect(messages.first?["content"] == "hello")
}

@Test func streamingRequestUsesSSEAndStreamFlag() throws {
    let client = OpenAICompatibleClient(
        configuration: AIServiceConfiguration(
            endpoint: "https://example.com/v1",
            model: "fast-model",
            apiKey: "test-key"
        )
    )

    let request = try client.makeRequest(
        messages: [AIChatMessage(role: "user", content: "hello")],
        streaming: true
    )
    #expect(
        request.value(forHTTPHeaderField: "Accept") == "text/event-stream"
    )
    let body = try #require(request.httpBody)
    let object = try #require(
        JSONSerialization.jsonObject(with: body) as? [String: Any]
    )
    #expect(object["stream"] as? Bool == true)
}

@Test func streamingDeltaAndCompatibleFinalMessageAreParsed() throws {
    let delta = Data(
        #"{"choices":[{"delta":{"content":"你"}}]}"#.utf8
    )
    #expect(try OpenAICompatibleStreamParser.contentDelta(from: delta) == "你")

    let finalMessage = Data(
        #"{"choices":[{"message":{"content":"你好"}}]}"#.utf8
    )
    #expect(
        try OpenAICompatibleStreamParser.contentDelta(from: finalMessage)
            == "你好"
    )
}

@Test func streamingErrorPayloadIsRejected() {
    let data = Data(#"{"error":{"message":"stream unsupported"}}"#.utf8)
    #expect(
        throws: AIClientError.streamingFailure("stream unsupported")
    ) {
        try OpenAICompatibleStreamParser.contentDelta(from: data)
    }
}

@Test func chatCompletionStringContentIsParsed() throws {
    let data = Data(
        #"{"choices":[{"message":{"role":"assistant","content":"OK"}}]}"#.utf8
    )
    #expect(try OpenAICompatibleResponseParser.content(from: data) == "OK")
}

@Test func chatCompletionContentPartsAreParsed() throws {
    let data = Data(
        #"{"choices":[{"message":{"content":[{"type":"text","text":"你"},{"type":"text","text":"好"}]}}]}"#.utf8
    )
    #expect(try OpenAICompatibleResponseParser.content(from: data) == "你好")
}

@Test func serverErrorMessageIsExtracted() {
    let data = Data(#"{"error":{"message":"unknown model"}}"#.utf8)
    #expect(
        OpenAICompatibleResponseParser.errorMessage(from: data)
            == "unknown model"
    )
}

@Test func candidateJSONIsParsedDeduplicatedAndLimited() throws {
    let response = """
    ```json
    {"suggestions":["你好","你好","你好吗","拟好"]}
    ```
    """
    let result = try AICandidateGenerator.suggestions(from: response, limit: 2)
    #expect(result == ["你好", "你好吗"])
}

@Test func candidateLineFallbackRemovesListMarkers() throws {
    let response = """
    1. 你好
    2、你好吗
    - 很高兴见到你
    """
    let result = try AICandidateGenerator.suggestions(from: response, limit: 3)
    #expect(result == ["你好", "你好吗", "很高兴见到你"])
}

@Test func candidatePromptPrioritizesNaturalIntentAndFuzzyCorrection() throws {
    let messages = AICandidateGenerator.messages(
        pinyin: "ying wei da",
        localCandidates: ["应为打", "应为大", "应为"],
        suggestionCount: 1
    )
    let systemPrompt = try #require(messages.first?.content)
    #expect(systemPrompt.contains("自然度、常用度和语义合理性优先"))
    #expect(systemPrompt.contains("yin/ying"))
    #expect(systemPrompt.contains("基础引擎的噪声参考"))
    #expect(systemPrompt.contains("因为大"))
    #expect(systemPrompt.contains("伏地魔"))
    #expect(systemPrompt.contains("不要凭空续写整句"))

    let payload = try #require(messages.last?.content.data(using: .utf8))
    let object = try #require(
        JSONSerialization.jsonObject(with: payload) as? [String: Any]
    )
    #expect(object["task"] as? String == "infer_intended_simplified_chinese")
    #expect(object["pinyin"] as? String == "ying wei da")
    #expect(
        object["pinyin_segments"] as? [String]
            == ["ying", "wei", "da"]
    )
    #expect(object["suggestion_count"] as? Int == 1)
    #expect(
        object["allow_one_common_fuzzy_pinyin_correction"] as? Bool == true
    )
    #expect(
        object["local_candidates"] as? [String]
            == ["应为打", "应为大", "应为"]
    )
}

@Test func aiCandidateCachePersistsAcrossStoreInstances() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let fileURL = directory.appendingPathComponent("AICandidateCache.json")
    let signature = "intent-v3\u{1f}model\u{1f}fu di mo"

    let first = AICandidateCacheStore(
        fileURL: fileURL,
        maximumRecordCount: 2
    )
    first.store(signature: signature, candidate: "伏地魔")

    let reloaded = AICandidateCacheStore(
        fileURL: fileURL,
        maximumRecordCount: 2
    )
    #expect(reloaded.candidate(for: signature) == "伏地魔")
}

@Test func emptyStructuredCandidateResponseIsRejected() {
    #expect(throws: AIClientError.emptySuggestions) {
        try AICandidateGenerator.suggestions(
            from: #"{"suggestions":[]}"#,
            limit: 5
        )
    }
}

@Test func nonChineseCandidateResponseIsRejected() {
    #expect(throws: AIClientError.emptySuggestions) {
        try AICandidateGenerator.suggestions(from: "1. hello", limit: 5)
    }
}

@Test func translationJSONAcceptsEnglishResult() throws {
    let response = #"{"translations":["Hello","Hi"]}"#
    let result = try AITranslationGenerator.translations(
        from: response,
        limit: 1
    )
    #expect(result == ["Hello"])
}

@Test func streamingTranslationUsesPlainTextAndNormalizesProviderNoise() throws {
    let messages = AIStreamingTranslationGenerator.messages(text: "你好")
    #expect(messages.first?.content.contains("不要给备选") == true)
    #expect(messages.first?.content.contains("JSON") == true)
    #expect(messages.last?.content == "你好")
    #expect(
        AIStreamingTranslationGenerator.displayText(
            from: "```text\n译文：Hello\n```"
        ) == "Hello"
    )
    #expect(
        AIStreamingTranslationGenerator.displayText(
            from: #"{"translations":["Hello"]}"#
        ) == "Hello"
    )
    #expect(
        try AIStreamingTranslationGenerator.translation(
            from: "Hello",
            source: "你好"
        ) == "Hello"
    )
}

@Test func incompleteStructuredStreamingTranslationStaysHidden() {
    #expect(AIStreamingTranslationGenerator.displayText(from: "{") == nil)
    #expect(throws: AIClientError.emptyTranslations) {
        try AIStreamingTranslationGenerator.translation(
            from: "same",
            source: "same"
        )
    }
}

@Test func translationLineFallbackRemovesListMarker() throws {
    let result = try AITranslationGenerator.translations(
        from: "1. 你好世界",
        limit: 1
    )
    #expect(result == ["你好世界"])
}

@Test func emptyTranslationResponseIsRejected() {
    #expect(throws: AIClientError.emptyTranslations) {
        try AITranslationGenerator.translations(
            from: #"{"translations":[]}"#
        )
    }
}

@Test func generatedCandidateDefaultsToSecondPosition() {
    #expect(AICandidatePlacementPolicy.fixedPosition == 2)
    let merged = AICandidateMerger.merge(
        localCandidates: ["你好", "你号", "拟好"],
        generated: "你好吗",
        preferredPosition: AICandidatePlacementPolicy.fixedPosition,
        limit: 3,
        badge: "✦"
    )

    #expect(merged.map(\.title) == ["你好", "✦ 你好吗", "你号"])
    #expect(merged[0].source == .local(index: 0))
    #expect(merged[1].source == .generated("你好吗"))
    #expect(merged[2].source == .local(index: 1))
}

@Test func existingLaterLocalCandidateMovesIntoFixedAISlot() {
    let merged = AICandidateMerger.merge(
        localCandidates: ["你好", "你号", "拟好"],
        generated: "拟好",
        preferredPosition: 2,
        limit: 3,
        badge: "✦"
    )

    #expect(merged.map(\.title) == ["你好", "✦ 拟好", "你号"])
    #expect(merged[1].source == .local(index: 2))
}

@Test func fixedSecondAISlotNeverDisplacesFirstLocalCandidate() {
    let merged = AICandidateMerger.merge(
        localCandidates: ["你好", "你号", "拟好"],
        generated: "你好",
        preferredPosition: AICandidatePlacementPolicy.fixedPosition,
        limit: 3,
        badge: "✦"
    )

    #expect(merged.map(\.title) == ["你好", "✦ 你好", "你号"])
    #expect(merged[0].source == .local(index: 0))
    #expect(merged[1].source == .generated("你好"))
}

@Test func mergedCandidateKeepsLocalHighlightAfterInsertion() {
    let merged = AICandidateMerger.merge(
        localCandidates: ["你好", "你号", "拟好"],
        generated: "你好吗",
        preferredPosition: 1,
        limit: 3,
        badge: "✦"
    )

    #expect(
        AICandidateMerger.highlightedIndex(
            in: merged,
            localHighlightedIndex: 0
        ) == 1
    )
}

@Test func multipleGeneratedCandidatesFillFirstTwoPositions() {
    let merged = AICandidateMerger.merge(
        localCandidates: ["你好", "你号", "拟好"],
        generated: [
            AIGeneratedCandidate(text: "hello", badge: "词"),
            AIGeneratedCandidate(text: "hi", badge: "离"),
        ],
        preferredPosition: 1,
        limit: 4
    )

    #expect(merged.map(\.title) == ["词 hello", "离 hi", "你好", "你号"])
    #expect(merged[0].source == .generated("hello"))
    #expect(merged[1].source == .generated("hi"))
}

@Test func localTranslationDictionaryLooksUpBothDirections() throws {
    let dictionary = try LocalTranslationDictionary(data: Data(
        #"[{"source":"你好","targets":["hello","hi"]}]"#.utf8
    ))

    #expect(dictionary.suggestions(for: "你好") == ["hello", "hi"])
    #expect(dictionary.suggestions(for: "HELLO") == ["你好"])
}

@Test func compactGlossaryProvidesForwardOnlyOfflineFallback() throws {
    let dictionary = try LocalTranslationDictionary(
        data: Data(#"[{"source":"你好","targets":["hello"]}]"#.utf8),
        forwardGlossaryData: Data(
            "# generated glossary\n登录\tto register · to log in\n饭\tcooked rice · meal\n"
                .utf8
        )
    )

    #expect(dictionary.suggestions(for: "你好") == ["hello"])
    #expect(dictionary.suggestions(for: "登录") == ["to register · to log in"])
    #expect(dictionary.suggestions(for: "饭") == ["cooked rice · meal"])
    #expect(dictionary.curatedSuggestions(for: "登录").isEmpty)
    #expect(
        dictionary.fallbackSuggestions(for: "登录")
            == ["to register · to log in"]
    )
    #expect(dictionary.suggestions(for: "to register").isEmpty)
}

@Test func translationMemoryPersistsAndRanksSelections() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("memory.json")

    let store = TranslationMemoryStore(fileURL: fileURL)
    store.record(source: "你好", translation: "hello")
    store.record(source: "你好", translation: "hi")
    store.record(source: "你好", translation: "hi")

    let reloaded = TranslationMemoryStore(fileURL: fileURL)
    #expect(reloaded.suggestions(for: "你好") == ["hi", "hello"])
    #expect(reloaded.suggestions(for: "HI") == ["你好"])
}

@Test func automaticTranslationCachePersistsWithoutFrequencyRanking() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("cache.json")

    let store = TranslationCacheStore(fileURL: fileURL)
    store.store(source: "测试", translation: "test")
    store.store(source: "市场", translation: "market")

    let reloaded = TranslationCacheStore(fileURL: fileURL)
    #expect(reloaded.suggestions(for: "测试") == ["test"])
    #expect(reloaded.suggestions(for: "TEST") == ["测试"])
    #expect(reloaded.suggestions(for: "市场") == ["market"])
}

@Test func localCandidateMemoryPromotesOnlyAfterRepeatedSelection() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("candidate-memory.json")
    let store = LocalCandidateMemoryStore(fileURL: fileURL)

    store.record(composition: "zuo xie shen me", candidate: "做些什么")
    #expect(store.suggestions(for: "zuoxieshenme").isEmpty)

    store.record(composition: "zuo'xie shen-me", candidate: "做些什么")
    #expect(store.suggestions(for: "ZUO XIE SHEN ME") == ["做些什么"])
}

@Test func localCandidateMemoryPersistsAndRanksFrequencyThenRecency() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("candidate-memory.json")
    let store = LocalCandidateMemoryStore(fileURL: fileURL)
    let start = Date(timeIntervalSince1970: 1_000)

    store.record(composition: "ni ce", candidate: "nice", now: start)
    store.record(composition: "nice", candidate: "nice", now: start.addingTimeInterval(1))
    store.record(composition: "nice", candidate: "尼册", now: start.addingTimeInterval(2))
    store.record(composition: "nice", candidate: "尼册", now: start.addingTimeInterval(3))
    store.record(composition: "nice", candidate: "尼册", now: start.addingTimeInterval(4))

    let reloaded = LocalCandidateMemoryStore(fileURL: fileURL)
    #expect(reloaded.suggestions(for: "ni'ce") == ["尼册"])
}

@Test func localCandidateMemoryCanBeCleared() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("candidate-memory.json")
    let store = LocalCandidateMemoryStore(fileURL: fileURL)

    store.record(composition: "nihao", candidate: "你好")
    store.record(composition: "nihao", candidate: "你好")
    store.removeAll()

    #expect(store.suggestions(for: "nihao").isEmpty)
    #expect(!FileManager.default.fileExists(atPath: fileURL.path))
}

@Test func personalEntrySurfacesImmediatelyAndSurvivesLearnedCleanup() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("candidate-memory.json")
    let store = LocalCandidateMemoryStore(fileURL: fileURL)

    try store.addPersonalEntry(composition: "xian zai", candidate: "现在")
    store.record(composition: "xianzai", candidate: "现仔")
    store.record(composition: "xianzai", candidate: "现仔")

    #expect(store.suggestions(for: "XIAN-ZAI") == ["现在", "现仔"])
    #expect(store.entries().first?.isPinned == true)
    #expect(store.entries(matching: "xian zai").count == 2)
    #expect(store.entries(matching: "现在").map(\.candidate) == ["现在"])

    store.removeLearnedEntries()
    #expect(store.suggestions(for: "xianzai") == ["现在"])
    #expect(store.entries().count == 1)
}

@Test func personalEntryCanBeRemovedIndividually() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("candidate-memory.json")
    let store = LocalCandidateMemoryStore(fileURL: fileURL)

    try store.addPersonalEntry(composition: "ni ime", candidate: "Ni输入法")
    let entry = try #require(store.entries().first)
    #expect(store.remove(entry))
    #expect(store.entries().isEmpty)
    #expect(!store.remove(entry))
}

@Test func personalLexiconTSVRoundTripsAndMergesDuplicates() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let sourceURL = directory.appendingPathComponent("source.json")
    let destinationURL = directory.appendingPathComponent("destination.json")
    let source = LocalCandidateMemoryStore(fileURL: sourceURL)

    try source.addPersonalEntry(composition: "xian zai", candidate: "现在")
    source.record(composition: "ai ime", candidate: "AI输入法")
    source.record(composition: "ai ime", candidate: "AI输入法")

    let exported = source.exportTSV()
    let destination = LocalCandidateMemoryStore(fileURL: destinationURL)
    #expect(try destination.importTSV(exported) == 2)
    #expect(try destination.importTSV(exported) == 2)
    #expect(destination.entries().count == 2)
    #expect(destination.suggestions(for: "xianzai") == ["现在"])
    #expect(destination.suggestions(for: "aiime") == ["AI输入法"])
}

@Test func choosingLocalAlternativeGraduallyUndoesStaleMemory() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("candidate-memory.json")
    let store = LocalCandidateMemoryStore(fileURL: fileURL)

    for _ in 0..<3 {
        store.record(composition: "ying wei da", candidate: "应为大")
    }
    #expect(store.suggestions(for: "yingweida") == ["应为大"])

    store.noteAlternativeSelection(
        composition: "ying wei da",
        selectedCandidate: "因为大"
    )
    store.noteAlternativeSelection(
        composition: "ying wei da",
        selectedCandidate: "因为大"
    )
    #expect(store.suggestions(for: "yingweida").isEmpty)
}

@Test func inactiveLearnedEntriesMoveBehindRecentSelections() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("candidate-memory.json")
    let store = LocalCandidateMemoryStore(fileURL: fileURL)
    let oldDate = "2024-01-01T00:00:00Z"
    let recentDate = "2024-07-19T00:00:00Z"
    let text = """
    拼音\t词语\t选择次数\t固定\t最后使用
    cishi\t旧候选\t4\t否\t\(oldDate)
    cishi\t新候选\t3\t否\t\(recentDate)
    """

    try store.importTSV(text)
    let now = try #require(ISO8601DateFormatter().date(from: recentDate))
    #expect(store.suggestions(for: "cishi", now: now) == ["新候选", "旧候选"])
}

@Test func legacyCandidateMemoryWithoutPinnedFieldStillLoads() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("candidate-memory.json")
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: true
    )
    let legacy = """
    [{"composition":"nihao","candidateKey":"你好","candidate":"你好","selectionCount":2,"lastSelectedAt":1000}]
    """
    try legacy.write(to: fileURL, atomically: true, encoding: .utf8)

    let store = LocalCandidateMemoryStore(fileURL: fileURL)
    #expect(store.suggestions(for: "nihao") == ["你好"])
    #expect(store.entries().first?.isPinned == false)
}

@Test func translationPromptRequestsTheAvailableCandidateSlots() throws {
    let messages = AITranslationGenerator.messages(
        text: "你好",
        suggestionCount: 2
    )
    let payload = try #require(
        messages.last?.content.data(using: .utf8)
    )
    let object = try #require(
        JSONSerialization.jsonObject(with: payload) as? [String: Any]
    )

    #expect(object["text"] as? String == "你好")
    #expect(object["translation_count"] as? Int == 2)
}

@Test func pageTranslationUsesStableNumericIdentifiers() throws {
    let messages = AIPageTranslationGenerator.messages(
        texts: ["翻译", "nice"]
    )
    let payload = try #require(messages.last?.content.data(using: .utf8))
    let object = try #require(
        JSONSerialization.jsonObject(with: payload) as? [String: Any]
    )
    let items = try #require(object["items"] as? [[String: Any]])
    #expect(items.count == 2)
    #expect(items[0]["id"] as? Int == 0)
    #expect(items[0]["text"] as? String == "翻译")
    #expect(items[1]["id"] as? Int == 1)
    #expect(items[1]["text"] as? String == "nice")
}

@Test func pageTranslationResponseMapsBackWithoutReordering() throws {
    let response = """
    ```json
    {"translations":[
      {"id":1,"translation":"美好的"},
      {"id":0,"translation":"translate"}
    ]}
    ```
    """
    let result = try AIPageTranslationGenerator.translations(
        from: response,
        requestedTexts: ["翻译", "nice"]
    )
    #expect(result == [
        AIPageTranslation(source: "nice", translation: "美好的"),
        AIPageTranslation(source: "翻译", translation: "translate"),
    ])
}

@Test func pageTranslationRejectsUnknownAndDuplicateIdentifiers() throws {
    let response = """
    {"translations":[
      {"id":0,"translation":"test"},
      {"id":0,"translation":"duplicate"},
      {"id":8,"translation":"unknown"}
    ]}
    """
    let result = try AIPageTranslationGenerator.translations(
        from: response,
        requestedTexts: ["测试"]
    )
    #expect(result == [
        AIPageTranslation(source: "测试", translation: "test"),
    ])
}

@Test func pageTranslationAcceptsCommonCompatibleResponseVariants() throws {
    let keyed = try AIPageTranslationGenerator.translations(
        from: #"{"results":[{"id":"1","target":"美好的"}]}"#,
        requestedTexts: ["翻译", "nice"]
    )
    #expect(keyed == [
        AIPageTranslation(source: "nice", translation: "美好的"),
    ])

    let ordered = try AIPageTranslationGenerator.translations(
        from: #"{"translations":["translate","美好的"]}"#,
        requestedTexts: ["翻译", "nice"]
    )
    #expect(ordered == [
        AIPageTranslation(source: "翻译", translation: "translate"),
        AIPageTranslation(source: "nice", translation: "美好的"),
    ])
}

@Test func translationFailureCacheRetriesAfterCooldown() {
    let cache = TranslationFailureCache(timeToLive: 60)
    let startedAt = Date(timeIntervalSince1970: 1_000)
    #expect(cache.shouldRetry("登录", now: startedAt))
    cache.recordFailure("登录", now: startedAt)
    #expect(!cache.shouldRetry("登录", now: startedAt.addingTimeInterval(59)))
    #expect(cache.shouldRetry("登录", now: startedAt.addingTimeInterval(60)))
    cache.recordFailure("登录", now: startedAt)
    cache.recordSuccess("登录")
    #expect(cache.shouldRetry("登录", now: startedAt))
}
