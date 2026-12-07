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

@Test func anthropicBaseEndpointIsNormalizedToMessages() throws {
    let configuration = AIServiceConfiguration(
        endpoint: "https://api.anthropic.com/v1/",
        model: "claude-haiku-4-5-20251001",
        apiKey: "secret",
        provider: .anthropic
    )

    #expect(
        try configuration.validatedEndpointURL().absoluteString
            == "https://api.anthropic.com/v1/messages"
    )
}

@Test func modelListEndpointsFollowTheSelectedProviderProtocol() throws {
    let compatible = AIServiceConfiguration(
        endpoint: "https://example.com/v1/chat/completions",
        model: "model",
        apiKey: "secret"
    )
    #expect(
        try compatible.validatedModelsEndpointURL().absoluteString
            == "https://example.com/v1/models"
    )

    let anthropic = AIServiceConfiguration(
        endpoint: "https://api.anthropic.com/v1/messages",
        model: "model",
        apiKey: "secret",
        provider: .anthropic
    )
    #expect(
        try anthropic.validatedModelsEndpointURL().absoluteString
            == "https://api.anthropic.com/v1/models"
    )

    let ollama = AIServiceConfiguration(
        endpoint: "http://127.0.0.1:11434/v1",
        model: "model",
        apiKey: "",
        requiresAPIKey: false,
        provider: .ollama
    )
    #expect(
        try ollama.validatedModelsEndpointURL().absoluteString
            == "http://127.0.0.1:11434/api/tags"
    )
}

@Test func modelListRequestsUseProviderSpecificAuthentication() throws {
    let compatible = OpenAICompatibleClient(
        configuration: AIServiceConfiguration(
            endpoint: "https://example.com/v1",
            model: "",
            apiKey: "compatible-key"
        )
    )
    let compatibleRequest = try compatible.makeModelsRequest()
    #expect(compatibleRequest.httpMethod == "GET")
    #expect(compatibleRequest.httpBody == nil)
    #expect(
        compatibleRequest.value(forHTTPHeaderField: "Authorization")
            == "Bearer compatible-key"
    )

    let anthropic = OpenAICompatibleClient(
        configuration: AIServiceConfiguration(
            endpoint: "https://api.anthropic.com/v1/messages",
            model: "",
            apiKey: "anthropic-key",
            provider: .anthropic
        )
    )
    let anthropicRequest = try anthropic.makeModelsRequest()
    #expect(
        anthropicRequest.value(forHTTPHeaderField: "x-api-key")
            == "anthropic-key"
    )
    #expect(
        anthropicRequest.value(forHTTPHeaderField: "anthropic-version")
            == "2023-06-01"
    )
    #expect(anthropicRequest.value(forHTTPHeaderField: "Authorization") == nil)
}

@Test func modelListParserAcceptsCompatibleAndOllamaResponses() throws {
    let compatible = Data(#"""
    {
        "data": [
            {"id": "fast-model"},
            {"id": "quality-model"},
            {"id": "fast-model"}
        ]
    }
    """#.utf8)
    #expect(
        try AIModelListResponseParser.modelIdentifiers(from: compatible)
            == ["fast-model", "quality-model"]
    )

    let ollama = Data(#"""
    {
        "models": [
            {"name": "qwen3:4b", "model": "qwen3:4b"},
            {"name": "gemma3:4b", "model": "gemma3:4b"}
        ]
    }
    """#.utf8)
    #expect(
        try AIModelListResponseParser.modelIdentifiers(from: ollama)
            == ["qwen3:4b", "gemma3:4b"]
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

@Test func insecureRemoteEndpointIsRejectedButLoopbackIsAllowed() throws {
    let remote = AIServiceConfiguration(
        endpoint: "http://example.com/v1",
        model: "model",
        apiKey: "secret"
    )
    #expect(throws: AIClientError.insecureEndpoint) {
        try remote.validate()
    }

    let local = AIServiceConfiguration(
        endpoint: "http://127.0.0.1:11434/v1",
        model: "model",
        apiKey: "",
        requiresAPIKey: false
    )
    #expect(
        try local.validatedEndpointURL().absoluteString
            == "http://127.0.0.1:11434/v1/chat/completions"
    )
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
    #expect(object["thinking"] == nil)
    #expect(object["max_tokens"] == nil)
    let messages = try #require(object["messages"] as? [[String: String]])
    #expect(messages.first?["content"] == "hello")
}

@Test func anthropicRequestUsesNativeHeadersAndMessageShape() throws {
    let client = OpenAICompatibleClient(
        configuration: AIServiceConfiguration(
            endpoint: "https://api.anthropic.com/v1",
            model: "claude-haiku-4-5-20251001",
            apiKey: "anthropic-key",
            provider: .anthropic
        )
    )

    let request = try client.makeRequest(
        messages: [
            AIChatMessage(role: "system", content: "Return JSON only."),
            AIChatMessage(role: "user", content: "ni hao"),
        ],
        streaming: true,
        purpose: .candidate
    )
    #expect(request.url?.path == "/v1/messages")
    #expect(request.value(forHTTPHeaderField: "x-api-key") == "anthropic-key")
    #expect(
        request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01"
    )
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)

    let body = try #require(request.httpBody)
    let object = try #require(
        JSONSerialization.jsonObject(with: body) as? [String: Any]
    )
    #expect(object["system"] as? String == "Return JSON only.")
    #expect(object["max_tokens"] as? Int == 128)
    #expect(object["stream"] as? Bool == true)
    #expect(object["response_format"] == nil)
    let messages = try #require(object["messages"] as? [[String: String]])
    #expect(messages == [["role": "user", "content": "ni hao"]])
}

@Test func deepSeekCandidateRequestUsesLowLatencyMode() throws {
    let client = OpenAICompatibleClient(
        configuration: AIServiceConfiguration(
            endpoint: "https://api.deepseek.com/chat/completions",
            model: "deepseek-v4-flash",
            apiKey: "test-key",
            provider: .deepSeek
        )
    )

    let request = try client.makeRequest(
        messages: [AIChatMessage(role: "user", content: "ni hao")],
        streaming: true,
        purpose: .candidate
    )
    let body = try #require(request.httpBody)
    let object = try #require(
        JSONSerialization.jsonObject(with: body) as? [String: Any]
    )
    #expect(object["stream"] as? Bool == true)
    #expect(object["max_tokens"] as? Int == 128)
    #expect((object["temperature"] as? NSNumber)?.doubleValue == 0)
    #expect(
        (object["thinking"] as? [String: String])?["type"] == "disabled"
    )
    #expect(
        (object["response_format"] as? [String: String])?["type"]
            == "json_object"
    )
}

@Test func compatibleCandidateRequestDoesNotReceiveDeepSeekOnlyFields() throws {
    let client = OpenAICompatibleClient(
        configuration: AIServiceConfiguration(
            endpoint: "https://example.com/v1",
            model: "fast-model",
            apiKey: "test-key",
            provider: .custom
        )
    )
    let request = try client.makeRequest(
        messages: [AIChatMessage(role: "user", content: "ni hao")],
        purpose: .candidate
    )
    let body = try #require(request.httpBody)
    let object = try #require(
        JSONSerialization.jsonObject(with: body) as? [String: Any]
    )
    #expect(object["thinking"] == nil)
    #expect(object["response_format"] == nil)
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

@Test func anthropicMessageAndStreamingTextAreParsed() throws {
    let message = Data(
        #"{"type":"message","content":[{"type":"text","text":"你好"}]}"#.utf8
    )
    #expect(try AnthropicMessagesResponseParser.content(from: message) == "你好")

    let delta = Data(
        #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"你"}}"#.utf8
    )
    #expect(
        try AnthropicMessagesResponseParser.contentDelta(from: delta) == "你"
    )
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
    let context = AICandidateRequestContext(
        pinyin: "ying wei da",
        localCandidates: ["应为打", "应为大", "应为"],
        previousText: "我没去是",
        feedback: AICandidateFeedbackSnapshot(
            preferredCandidates: ["因为大"],
            rejectedCandidates: ["应为打"]
        ),
        allowedFuzzyPairs: ["in/ing", "en/eng"],
        allowsInitialAbbreviation: true
    )
    let messages = AICandidateGenerator.messages(
        context: context,
        suggestionCount: 3
    )
    let systemPrompt = try #require(messages.first?.content)
    #expect(systemPrompt.contains("只预测当前要上屏"))
    #expect(systemPrompt.contains("allowed_fuzzy_pairs"))
    #expect(systemPrompt.contains("不是标准答案"))
    #expect(systemPrompt.contains("因为大"))
    #expect(systemPrompt.contains("伏地魔"))
    #expect(systemPrompt.contains("万象城"))
    #expect(systemPrompt.contains("luo bo"))
    #expect(systemPrompt.contains("gloss"))
    #expect(systemPrompt.contains("禁止寒暄、解释、续句"))
    #expect(systemPrompt.contains("entity"))
    #expect(systemPrompt.contains("confidence"))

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
    #expect(object["suggestion_count"] as? Int == 3)
    #expect(
        object["allowed_fuzzy_pairs"] as? [String]
            == ["in/ing", "en/eng"]
    )
    #expect(object["allow_initial_abbreviation"] as? Bool == true)
    #expect(object["require_full_syllable_coverage"] as? Bool == true)
    #expect((object["entity_domains"] as? [String])?.contains("plants") == true)
    #expect(object["previous_text"] as? String == "我没去是")
    #expect(object["previously_selected"] as? [String] == ["因为大"])
    #expect(object["previously_rejected"] as? [String] == ["应为打"])
    #expect(
        object["local_candidates"] as? [String]
            == ["应为打", "应为大", "应为"]
    )
}

@Test func candidateResultCarriesItsCompactGloss() throws {
    let response = #"{"suggestions":[{"text":"灰犀牛","gloss":"gray rhino","confidence":0.93,"kind":"context"}]}"#
    let context = AICandidateRequestContext(
        pinyin: "hui xi niu",
        localCandidates: ["会犀牛", "会", "回"]
    )

    let result = try #require(
        AICandidateGenerator.rankedCandidateSuggestions(
            from: response,
            context: context,
            limit: 1
        ).first
    )
    #expect(result.text == "灰犀牛")
    #expect(result.gloss == "gray rhino")
    #expect(result.confidence == 0.93)
}

@Test func naturalnessPolicyConfirmsKnownWordInsteadOfFabricatingName() {
    let context = AICandidateRequestContext(
        pinyin: "luo bo",
        localCandidates: ["萝卜", "罗", "落"]
    )
    #expect(
        !AICandidateNaturalnessPolicy.shouldUse(
            AICandidateSuggestion(
                text: "罗波",
                confidence: 0.99,
                kind: "entity",
                gloss: "Luo Bo"
            ),
            for: context,
            firstLocalCandidateIsEstablished: true,
            suggestionIsEstablished: false
        )
    )
    #expect(
        AICandidateNaturalnessPolicy.shouldUse(
            AICandidateSuggestion(
                text: "萝卜",
                confidence: 0.86,
                kind: "local",
                gloss: "radish"
            ),
            for: context,
            firstLocalCandidateIsEstablished: true,
            suggestionIsEstablished: true
        )
    )
}

@Test func weakNovelCandidateIsNotAdmittedToPersistentCache() {
    let context = AICandidateRequestContext(
        pinyin: "hui xi niu",
        localCandidates: ["会犀牛", "会", "回"]
    )
    #expect(
        !AICandidateRankingPolicy.isCacheWorthy(
            AICandidateSuggestion(
                text: "灰犀牛",
                confidence: 0.61,
                kind: "context"
            ),
            for: context
        )
    )
    #expect(
        AICandidateRankingPolicy.isCacheWorthy(
            AICandidateSuggestion(
                text: "灰犀牛",
                confidence: 0.93,
                kind: "context"
            ),
            for: context
        )
    )
}

@Test func fullPinyinCandidateCannotDropTrailingSyllables() throws {
    let response = #"{"suggestions":[{"text":"三位","confidence":0.99,"kind":"local"},{"text":"散尾葵","confidence":0.91,"kind":"entity"},{"text":"三维亏","confidence":0.60,"kind":"literal"}]}"#
    let context = AICandidateRequestContext(
        pinyin: "san wei kui",
        localCandidates: ["三位亏", "三位", "三维"]
    )

    #expect(!AICandidateRankingPolicy.isPlausible("三位", for: context))
    #expect(AICandidateRankingPolicy.isPlausible("散尾葵", for: context))
    #expect(
        try AICandidateGenerator.rankedSuggestions(
            from: response,
            context: context,
            excluding: ["三位亏"],
            limit: 1
        ) == ["散尾葵"]
    )
}

@Test func entityCorrectionDoesNotCopyTheFirstLocalHomophone() throws {
    let response = #"{"suggestions":[{"text":"万象成","confidence":0.99,"kind":"local"},{"text":"万象城","confidence":0.88,"kind":"entity"},{"text":"玩想成","confidence":0.60,"kind":"literal"}]}"#
    let context = AICandidateRequestContext(
        pinyin: "wan xiang cheng",
        localCandidates: ["万象成", "玩想成", "万象"]
    )

    #expect(
        try AICandidateGenerator.rankedSuggestions(
            from: response,
            context: context,
            excluding: ["万象成"],
            limit: 1
        ) == ["万象城"]
    )
    #expect(AICandidateLatencyPolicy.debounceNanoseconds == 90_000_000)
}

@Test func structuredCandidateResponseIsParsedAndLocallyReranked() throws {
    let response = #"{"suggestions":[{"text":"应为打","confidence":0.20,"kind":"local"},{"text":"因为大","confidence":0.96,"kind":"context"},{"text":"应为大","confidence":0.70,"kind":"literal"}]}"#
    let context = AICandidateRequestContext(
        pinyin: "ying wei da",
        localCandidates: ["应为打", "应为大"]
    )

    #expect(
        try AICandidateGenerator.rankedSuggestions(
            from: response,
            context: context,
            limit: 2
        ) == ["因为大", "应为大"]
    )
}

@Test func completedCandidateCanBeUsedBeforeStreamedJSONFinishes() {
    let partial = #"{"suggestions":[{"text":"万象城","confidence":0.92},{"text":"万象"#
    let context = AICandidateRequestContext(
        pinyin: "wan xiang cheng",
        localCandidates: ["万象成", "玩想成"]
    )

    #expect(
        AICandidateGenerator.streamableRankedSuggestions(
            from: partial,
            context: context,
            excluding: ["万象成"],
            limit: 1
        ) == ["万象城"]
    )
}

@Test func candidateAndGlossCanAppearBeforeOuterJSONFinishes() throws {
    let partial = #"{"suggestions":[{"text":"万象城","gloss":"MixC mall","confidence":0.92,"kind":"entity"},{"text":"万象"#
    let context = AICandidateRequestContext(
        pinyin: "wan xiang cheng",
        localCandidates: ["万象成", "玩想成"]
    )

    let suggestion = try #require(
        AICandidateGenerator.streamableRankedCandidateSuggestions(
            from: partial,
            context: context,
            excluding: ["万象成"],
            limit: 1
        ).first
    )
    #expect(suggestion.text == "万象城")
    #expect(suggestion.gloss == "MixC mall")
    #expect(suggestion.kind == "entity")
    #expect(suggestion.confidence == 0.92)
}

@Test func synchronizedCandidatePreviewWaitsForGloss() {
    let context = AICandidateRequestContext(
        pinyin: "wan xiang cheng",
        localCandidates: ["万象成"]
    )
    #expect(
        AICandidateGenerator.streamableRankedCandidateSuggestions(
            from: #"{"suggestions":[{"text":"万象城","confidence":0.92}"#,
            context: context,
            limit: 1
        ).isEmpty
    )
}

@Test func incompleteOrExcludedStreamCandidateIsNotPreviewed() {
    let context = AICandidateRequestContext(
        pinyin: "wan xiang cheng",
        localCandidates: ["万象成"]
    )
    #expect(
        AICandidateGenerator.streamableRankedSuggestions(
            from: #"{"suggestions":[{"text":"万象"#,
            context: context,
            excluding: ["万象成"],
            limit: 1
        ).isEmpty
    )
    #expect(
        AICandidateGenerator.streamableRankedSuggestions(
            from: #"{"suggestions":[{"text":"万象成","confidence":0.9}"#,
            context: context,
            excluding: ["万象成"],
            limit: 1
        ).isEmpty
    )
}

@Test func userInitiatedTranslationDoesNotRequireAutomaticEnrichment() {
    #expect(
        AITranslationNetworkPolicy.allowsRemoteRequest(
            aiAllowed: true,
            automaticEnrichmentEnabled: false,
            purpose: .userInitiated
        )
    )
    #expect(
        !AITranslationNetworkPolicy.allowsRemoteRequest(
            aiAllowed: true,
            automaticEnrichmentEnabled: false,
            purpose: .automaticEnrichment
        )
    )
    #expect(
        !AITranslationNetworkPolicy.allowsRemoteRequest(
            aiAllowed: false,
            automaticEnrichmentEnabled: true,
            purpose: .userInitiated
        )
    )
}

@Test func cancelledURLRequestIsNotARealTranslationFailure() {
    #expect(AIClientCancellationPolicy.isCancellation(CancellationError()))
    #expect(AIClientCancellationPolicy.isCancellation(URLError(.cancelled)))
    #expect(!AIClientCancellationPolicy.isCancellation(URLError(.timedOut)))
}

@Test func bundledDictionaryTranslatesCosplayOffline() throws {
    let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let dictionary = try LocalTranslationDictionary(
        contentsOf: repositoryRoot
            .appendingPathComponent("resources/LocalTranslationDictionary.json")
    )
    #expect(dictionary.curatedSuggestions(for: "cosplay").first == "角色扮演")
}

@Test func candidateFeedbackCanOverrideAnOverconfidentRejectedResult() throws {
    let response = #"{"suggestions":[{"text":"应为打","confidence":0.99,"kind":"local"},{"text":"因为大","confidence":0.45,"kind":"context"}]}"#
    let context = AICandidateRequestContext(
        pinyin: "ying wei da",
        localCandidates: ["应为打"],
        feedback: AICandidateFeedbackSnapshot(
            preferredCandidates: ["因为大"],
            rejectedCandidates: ["应为打"]
        )
    )

    #expect(
        try AICandidateGenerator.rankedSuggestions(
            from: response,
            context: context,
            limit: 1
        ) == ["因为大"]
    )
}

@Test func implausiblyLongCandidateContinuationIsRejected() throws {
    let response = #"{"suggestions":[{"text":"你好今天天气真不错","confidence":0.99,"kind":"context"},{"text":"你好","confidence":0.70,"kind":"literal"}]}"#
    let context = AICandidateRequestContext(
        pinyin: "ni hao",
        localCandidates: ["你好"]
    )

    #expect(
        try AICandidateGenerator.rankedSuggestions(
            from: response,
            context: context,
            limit: 1
        ) == ["你好"]
    )
}

@Test func candidateContextUsesOnlyTheRecentShortSentence() {
    #expect(
        AICandidateContextPolicy.previousText(
            in: "前面的内容已经结束。现在正在输入这一句"
        ) == "现在正在输入这一句"
    )
    #expect(
        AICandidateContextPolicy.previousText(
            in: String(repeating: "中", count: 60)
        )?.count == 40
    )
    #expect(AICandidateContextPolicy.previousText(in: "。！？") == nil)
}

@Test func candidateFeedbackPersistsAndCanBeCleared() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let fileURL = directory.appendingPathComponent("AICandidateFeedback.json")
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = AICandidateFeedbackStore(fileURL: fileURL)
    store.recordSelection(composition: "ying wei da", candidate: "因为大")
    store.recordSelection(composition: "ying wei da", candidate: "因为大")
    store.recordRejections(
        composition: "ying wei da",
        candidates: ["应为打"]
    )

    let reloaded = AICandidateFeedbackStore(fileURL: fileURL)
    #expect(
        reloaded.snapshot(for: "yingweida").preferredCandidates
            == ["因为大"]
    )
    #expect(
        reloaded.snapshot(for: "ying wei da").rejectedCandidates
            == ["应为打"]
    )

    reloaded.removeAll()
    #expect(reloaded.snapshot(for: "ying wei da") == .empty)
    #expect(!FileManager.default.fileExists(atPath: fileURL.path))
}

@Test func aiCandidateCachePersistsAcrossStoreInstances() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let fileURL = directory.appendingPathComponent("AICandidateCache.json")
    let signature = "intent-v4\u{1f}model\u{1f}fu di mo"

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
    #expect(
        reloaded.candidate(
            for: signature,
            now: Date().addingTimeInterval(15 * 24 * 60 * 60)
        ) == nil
    )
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
    #expect(AICandidatePlacementPolicy.defaultPosition == 2)
    let merged = AICandidateMerger.merge(
        localCandidates: ["你好", "你号", "拟好"],
        generated: "你好吗",
        preferredPosition: AICandidatePlacementPolicy.defaultPosition,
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

@Test func aiAgreementKeepsLocalFirstAndPinsAISelection() {
    let merged = AICandidateMerger.merge(
        localCandidates: ["你好", "你号", "拟好"],
        generated: "你好",
        preferredPosition: AICandidatePlacementPolicy.defaultPosition,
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

@Test func agreementDoesNotConsumeTheNextGeneratedCandidateSlot() {
    let merged = AICandidateMerger.merge(
        localCandidates: ["你好", "你号", "拟好"],
        generated: [
            AIGeneratedCandidate(text: " 你好 ", badge: "Ni"),
            AIGeneratedCandidate(text: "你好", badge: "Ni"),
            AIGeneratedCandidate(text: "你好吗", badge: "Ni"),
        ],
        preferredPosition: 2,
        limit: 4
    )
    #expect(merged.map(\.title) == ["你好", "Ni 你好", "Ni 你好吗", "你号"])
    #expect(AICandidateMerger.highlightedIndex(in: merged, localHighlightedIndex: 0) == 0)
    #expect(AICandidateMerger.highlightedIndex(in: merged, localHighlightedIndex: 1) == 3)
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

@Test func compactGlossaryProvidesForwardAndExactReverseFallback() throws {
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
    #expect(dictionary.suggestions(for: "to register") == ["登录"])
}

@Test func bundledGlossaryAlsoProvidesALocalEnglishVocabulary() throws {
    let dictionary = try LocalTranslationDictionary(
        data: Data("[]".utf8),
        forwardGlossaryData: Data(
            "保险\tinsurance · to insure\n谷歌\tGoogle, Internet company\n".utf8
        )
    )

    #expect(dictionary.curatedSuggestions(for: "insurance") == ["保险"])
    #expect(dictionary.containsEnglishWord("insurance"))
    #expect(dictionary.containsEnglishWord("Google"))
    #expect(!dictionary.containsEnglishWord("ceshi"))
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

@Test func automaticGlossRetryRecoversPartialFailureWithoutLooping() {
    let cache = TranslationFailureCache()
    let started = Date(timeIntervalSince1970: 1_000)
    cache.recordFailure("這麼", now: started)
    cache.recordFailure("这么多", now: started)
    cache.recordSuccess("这么多")
    #expect(cache.automaticRetryDelay(for: ["这么多"], attempt: 0, now: started) == nil)
    #expect(cache.automaticRetryDelay(for: ["这么多", "這麼"], attempt: 0, now: started) == 3)
    #expect(!cache.shouldRetry("這麼", now: started.addingTimeInterval(2)))
    #expect(cache.shouldRetry("這麼", now: started.addingTimeInterval(3)))
    cache.recordFailure("這麼", now: started.addingTimeInterval(3))
    #expect(cache.automaticRetryDelay(for: ["這麼"], attempt: 1, now: started.addingTimeInterval(3)) == nil)
    // A ready/restarted model must not inherit the previous route's failures.
    cache.reset()
    #expect(cache.shouldRetry("這麼", now: started.addingTimeInterval(3)))
    #expect(cache.automaticRetryDelay(for: ["這麼"], attempt: 0, now: started.addingTimeInterval(3)) == nil)
}

@Test func localGlossNormalizesTraditionalChineseWithoutChangingSourceIdentity() throws {
    #expect(LocalCandidateGlossGenerator.messages(source: "這麼").last?.content == "这么")
    let result = try LocalCandidateGlossGenerator.translation(from: "so much", source: "這麼")
    #expect(result == AIPageTranslation(source: "這麼", translation: "so much"))
    #expect(try LocalCandidateGlossGenerator.translation(from: "你好", source: "hello").translation == "你好")
}

@Test func localGlossRejectsWrongLanguageAndRunawayOutput() {
    for response in ["如此", "So much 如此", String(repeating: "This is a very long text. ", count: 30)] {
        #expect(throws: (any Error).self) {
            try LocalCandidateGlossGenerator.translation(from: response, source: "這麼")
        }
    }
    #expect(throws: (any Error).self) {
        try LocalCandidateGlossGenerator.translation(from: "greetings", source: "hello")
    }
}

@Test func customAISlotClampsToPageAndTracksLocalSelection() {
    #expect(AICandidatePlacementPolicy.position(0, pageSize: 5) == 2)
    let rows = AICandidateMerger.merge(localCandidates: ["甲","乙","丙","丁"],
        generated: "乙", preferredPosition: 8, limit: 3, badge: "Ni")
    #expect(rows.map(\.title) == ["甲","丙","Ni 乙"])
    #expect(rows.last?.source == .local(index: 1))
}
