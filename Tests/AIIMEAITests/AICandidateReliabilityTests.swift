import Foundation
import Testing
@testable import AIIMEAI

private let completeGloss = "Please send the document to my colleague tomorrow morning, and do not forget to include the revised attachments."

@Test func candidateBudgetGrowsWithCompositionButRemainsBounded() throws {
    func messages(_ count: Int) -> [AIChatMessage] {
        AICandidateGenerator.messages(context: .init(pinyin: Array(repeating: "shi", count: count).joined(separator: " "),
                                                    localCandidates: []), suggestionCount: 1)
    }
    let short = AICandidateOutputBudget(messages: messages(2))
    let sentence = AICandidateOutputBudget(messages: messages(12))
    let maximum = AICandidateOutputBudget(messages: messages(100))
    #expect(short.maximumTokens == 128)
    #expect(sentence.maximumTokens > short.maximumTokens)
    #expect(sentence.maximumGlossCharacters > short.maximumGlossCharacters)
    #expect(maximum.maximumTokens <= 768)
    #expect(maximum.maximumGlossCharacters <= 1_024)
    for provider in [AIServiceProvider.niLocal, .deepSeek, .anthropic] {
        let client = OpenAICompatibleClient(configuration: .init(
            endpoint: provider == .niLocal ? "http://127.0.0.1:18080/v1" : "https://example.com/v1",
            model: "fixture", apiKey: "fixture", provider: provider))
        let request = try client.makeRequest(messages: messages(12), purpose: .candidate)
        let body = try #require(request.httpBody)
        let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(object["max_tokens"] as? Int == sentence.maximumTokens)
    }
}

@Test func localPromptPreservesFullSentenceAndOrdersMetadataBeforeGloss() throws {
    let messages = AICandidateGenerator.messages(context: .init(pinyin: "ce shi", localCandidates: ["测试"]), suggestionCount: 1)
    let system = LocalModelRequestPolicy.messages(messages, purpose: .candidate)[0].content
    #expect(!system.contains("1至5"))
    #expect(system.contains("句子完整翻译"))
    #expect(system.contains("text、confidence、kind、gloss"))
}

@Test func rankedCandidateRetainsCompleteGlossPastOldLimits() throws {
    let json = try JSONSerialization.data(withJSONObject: ["suggestions": [[
        "text": "测试", "confidence": 0.95, "kind": "local", "gloss": completeGloss
    ]]])
    let result = try AICandidateGenerator.rankedCandidateSuggestions(from: String(decoding: json, as: UTF8.self),
        context: .init(pinyin: "ce shi", localCandidates: ["测试"]), limit: 1)
    #expect(result.first?.gloss == completeGloss)
    #expect(TranslationDisplayFormatter.summary(result.first?.gloss, maximumCharacters: 32)?.hasSuffix("…") == true)
    #expect(result.first?.gloss == completeGloss)
}

@Test func completeGlossCacheRoundTripsWithoutDisplayTruncation() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("ni-gloss-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let cache = TranslationCacheStore(fileURL: file)
    cache.store(source: "测试整句", translation: completeGloss)
    #expect(TranslationCacheStore(fileURL: file).suggestions(for: "测试整句") == [completeGloss])
    cache.store(source: "不完整", translation: "This is an unfinished transla…")
    #expect(cache.suggestions(for: "不完整").isEmpty)
}

@Test func legacyTranslationCacheIsNotTreatedAsCompleteAndIsNotDeletedOnRead() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("ni-legacy-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let legacy = Data(#"[{"source":"测试","target":"Turn over the test,","updatedAt":0}]"#.utf8)
    try legacy.write(to: file)
    let cache = TranslationCacheStore(fileURL: file)
    #expect(cache.suggestions(for: "测试").isEmpty)
    #expect(try Data(contentsOf: file) == legacy)
    cache.store(source: "测试", translation: "test")
    #expect(TranslationCacheStore(fileURL: file).suggestions(for: "测试") == ["test"])
}

@Test func candidatePreviewDoesNotWaitForEnglishButNeverUsesPartialEnglish() throws {
    let response = #"{"suggestions":[{"text":"灰犀牛","confidence":0.95,"kind":"entity","gloss":"a long unfinished"#
    let preview = try #require(AICandidateStreamPreview.suggestion(from: response))
    #expect(preview.text == "灰犀牛")
    #expect(preview.gloss == nil)
    #expect(AICandidateRankingPolicy.isCacheWorthy(preview, for: .init(pinyin: "hui xi niu", localCandidates: ["会犀牛"])))
}

@Test func previewRequiresClosedMetadataAndHandlesEscapesAndBraces() throws {
    #expect(AICandidateStreamPreview.suggestion(from: #"{"suggestions":[{"text":"灰犀"#) == nil)
    #expect(AICandidateStreamPreview.suggestion(from: #"{"suggestions":[{"text":"灰犀牛","confidence":0.9"#) == nil)
    let response = #"{"suggestions":[{"text":"测试","confidence":0.95,"kind":"local","gloss":"Say \"yes\" {once}."}]"#
    #expect(AICandidateStreamPreview.suggestion(from: response)?.gloss == #"Say "yes" {once}."#)
}

@Test func oldFieldOrderRemainsCompatible() throws {
    let response = #"{"suggestions":[{"gloss":"gray rhino","kind":"entity","confidence":0.93,"text":"灰犀牛"}]}"#
    #expect(AICandidateStreamPreview.suggestion(from: response)?.gloss == "gray rhino")
}

@Test func malformedCandidateJSONCannotBecomeLiteralChineseCandidate() {
    #expect(throws: AICandidateResponseError.malformedJSON) {
        try AICandidateGenerator.rankedCandidateSuggestions(
            from: #"{"suggestions":[{"text":"测试","gloss":"broken"#,
            context: .init(pinyin: "ce shi", localCandidates: ["测试"]), limit: 1)
    }
}

@Test func rejectedFullPinyinIsLoggedSeparatelyFromEmptyModelOutput() {
    #expect(throws: AICandidateResponseError.incompleteSyllables) {
        try AICandidateGenerator.rankedCandidateSuggestions(from: #"{"suggestions":[{"text":"三位","confidence":0.95}]}"#,
            context: .init(pinyin: "san wei kui", localCandidates: ["三位亏"]), limit: 1)
    }
    #expect(throws: AICandidateResponseError.noCandidate) {
        try AICandidateGenerator.rankedCandidateSuggestions(from: #"{"suggestions":[]}"#,
            context: .init(pinyin: "ce shi", localCandidates: []), limit: 1)
    }
}

@Test func lengthLimitsAreNotRelaxedForCandidateQuality() {
    let context = AICandidateRequestContext(pinyin: "san wei kui", localCandidates: ["三位亏"])
    #expect(!AICandidateRankingPolicy.isPlausible("三位", for: context))
    #expect(AICandidateRankingPolicy.isPlausible("散尾葵", for: context))
    #expect(!AICandidateRankingPolicy.isCacheWorthy(.init(text: "散尾葵", confidence: 0.3, kind: "entity"), for: context))
}

@Test func completeSentencePageTranslationIsNotClipped() throws {
    let response = try JSONSerialization.data(withJSONObject: ["translations": [["id": 0, "translation": completeGloss + completeGloss]]])
    let result = try AIPageTranslationGenerator.translations(from: String(decoding: response, as: UTF8.self), requestedTexts: ["测试"])
    #expect(result.first?.translation == completeGloss + completeGloss)
}

@Test func completionChecksRejectTruncatedOpenAIAndAnthropicResponses() {
    for payload in [#"{"choices":[{"finish_reason":"length"}]}"#,
                    #"{"delta":{"stop_reason":"max_tokens"}}"#,
                    #"{"stop_reason":"max_tokens"}"#] {
        #expect(throws: AIClientError.outputTruncated) { try AIResponseCompletionPolicy.validate(Data(payload.utf8)) }
    }
    #expect(AIResponseCompletionPolicy.isTerminal(Data(#"{"choices":[{"finish_reason":"stop"}]}"#.utf8)))
    #expect(AIResponseCompletionPolicy.isTerminal(Data(#"{"type":"message_stop"}"#.utf8)))
}

@Test func publicFailureCodesNeverContainRemoteErrorDetails() {
    let error = AIClientError.httpStatus(401, "secret-key-and-private-input")
    #expect(AIRequestFailure(error) == .authentication)
    #expect(AIRequestFailure(AICandidateResponseError.incompleteSyllables) == .candidateSyllables)
    #expect(AIRequestFailure(URLError(.timedOut)) == .timeout)
    #expect(AIRequestFailure(URLError(.cancelled)).candidateHint == nil)
}

@Test func automaticRetryIsLimitedToTransientFailuresAndRemainingTime() {
    #expect(AICandidateRetryPolicy.shouldRetry(URLError(.networkConnectionLost), attempt: 0, remaining: 8))
    #expect(AICandidateRetryPolicy.shouldRetry(AIClientError.httpStatus(503, ""), attempt: 0, remaining: 8))
    for error: Error in [AIClientError.httpStatus(401, ""), AIClientError.httpStatus(429, ""),
                         AIClientError.outputTruncated, URLError(.cancelled), URLError(.timedOut),
                         AICandidateResponseError.rejectedByPolicy] {
        #expect(!AICandidateRetryPolicy.shouldRetry(error, attempt: 0, remaining: 8))
    }
    #expect(!AICandidateRetryPolicy.shouldRetry(URLError(.networkConnectionLost), attempt: 1, remaining: 8))
    #expect(!AICandidateRetryPolicy.shouldRetry(URLError(.networkConnectionLost), attempt: 0, remaining: 1))
}

private actor Attempts {
    private(set) var count = 0
    func increment() { count += 1 }
}

@Test func retryRunsOnceWithoutRenewingDeadline() async throws {
    let attempts = Attempts()
    let result = try await AICandidateRetryPolicy.run(mayRetry: { true }) { attempt, remaining in
        await attempts.increment()
        #expect(remaining <= 12)
        if attempt == 0 { throw URLError(.networkConnectionLost) }
        return "ok"
    }
    #expect(result == "ok")
    #expect(await attempts.count == 2)
}

@Test func staleCompositionOrUsablePreviewPreventsRetry() async {
    let attempts = Attempts()
    await #expect(throws: URLError(.networkConnectionLost)) {
        try await AICandidateRetryPolicy.run(mayRetry: { false }) { _, _ in
            await attempts.increment()
            throw URLError(.networkConnectionLost)
        }
    }
    #expect(await attempts.count == 1)
}

@Test func overallDeadlineCancelsSlowOperation() async {
    await #expect(throws: URLError(.timedOut)) {
        try await AICandidateRetryPolicy.run(timeout: 0.03, mayRetry: { true }) { _, _ in
            try await Task.sleep(for: .seconds(5))
            return "too late"
        }
    }
}

@Test func cancellingCandidateRunDoesNotRetry() async {
    let attempts = Attempts()
    let task = Task {
        try await AICandidateRetryPolicy.run(mayRetry: { true }) { _, _ in
            await attempts.increment()
            try await Task.sleep(for: .seconds(5))
            return "late"
        }
    }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await attempts.count <= 1)
}

private final class CompletionFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.path
        let body: String
        if path == "/complete-truncated" {
            body = #"{"choices":[{"message":{"content":"unfinished"},"finish_reason":"length"}]}"#
        } else {
            body = "data: {\"choices\":[{\"delta\":{\"content\":\"Hello\"}}]}\n\n" + (
                path == "/stream-truncated"
                ? "data: {\"choices\":[{\"finish_reason\":\"length\",\"delta\":{}}]}\n\n"
                : path == "/stream-interrupted" ? ""
                : "data: {\"choices\":[{\"finish_reason\":\"stop\",\"delta\":{}}]}\n\ndata: [DONE]\n\n")
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": path.hasPrefix("/stream") ? "text/event-stream" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func transportDoesNotReturnTruncatedOrDisconnectedStreamAsSuccess() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [CompletionFixtureProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    func service(_ path: String) -> OpenAICompatibleClient {
        .init(configuration: .init(endpoint: "https://example.com/\(path)", model: "fixture", apiKey: "", requiresAPIKey: false), session: session)
    }
    let messages = [AIChatMessage(role: "user", content: "fixture")]
    #expect(try await service("stream-ok").stream(messages: messages) { _ in } == "Hello")
    await #expect(throws: AIClientError.outputTruncated) {
        try await service("stream-truncated").stream(messages: messages) { _ in }
    }
    await #expect(throws: AIClientError.incompleteStream) {
        try await service("stream-interrupted").stream(messages: messages) { _ in }
    }
    await #expect(throws: AIClientError.outputTruncated) {
        try await service("complete-truncated").complete(messages: messages)
    }
}

@Test func standaloneTranslationKeepsFullOutputBeyond240Characters() throws {
    let full = completeGloss + " " + completeGloss + " " + completeGloss
    #expect(try AIStreamingTranslationGenerator.translation(from: full, source: "测试") == full)
    let messages = AIStreamingTranslationGenerator.messages(text: String(repeating: "测试", count: 100))
    #expect(AITranslationOutputBudget.maximumTokens(messages: messages, local: false) > 256)
    #expect(AITranslationOutputBudget.maximumTokens(messages: messages, local: true) <= 1_024)
}

@Test func candidateEnglishGlossRejectsSourceEchoAndGrammarClipping() {
    #expect(CandidateTranslationContent.englishGloss("测试", source: "测试") == nil)
    #expect(CandidateTranslationContent.englishGloss("灰犀牛", source: "会犀牛") == nil)
    #expect(CandidateTranslationContent.englishGloss(String(repeating: "a", count: 96), source: "测试", limit: 96) == nil)
    #expect(CandidateTranslationContent.englishGloss("gray rhino", source: "灰犀牛") == "gray rhino")
}

@Test func localGrammarKeepsCandidateBeforeGlossWithoutDictionaryOrdering() {
    let grammar = LocalModelRequestPolicy.candidateGrammar(messages: [])
    let candidateRule = grammar.split(separator: "\n").first { $0.hasPrefix("candidate ::=") }!
    #expect(candidateRule.range(of: "text")!.lowerBound < candidateRule.range(of: "confidence")!.lowerBound)
    #expect(candidateRule.range(of: "confidence")!.lowerBound < candidateRule.range(of: "kind")!.lowerBound)
    #expect(candidateRule.range(of: "kind")!.lowerBound < candidateRule.range(of: "gloss")!.lowerBound)
}

@Test func localModelEvidenceExcludesPrefixesButRetainsFullCandidate() throws {
    let input = AICandidateGenerator.messages(context: .init(pinyin: "ming tian qing ba wen jian fa gei tong shi",
        localCandidates: ["明天请把文件发给同事", "明天", "名"]), suggestionCount: 1)
    let output = LocalModelRequestPolicy.messages(input, purpose: .candidate)
    let object = try #require(JSONSerialization.jsonObject(with: Data(output[1].content.utf8)) as? [String: Any])
    #expect(object["local_candidates"] as? [String] == ["明天请把文件发给同事"])
    // The actual local candidate list/UI is not changed by request compaction.
    #expect(input[1].content.contains("明天"))
}

@Test func intendedEllipsisIsPreservedInsteadOfBeingMistakenForUITruncation() throws {
    #expect(try AIStreamingTranslationGenerator.translation(from: "I was thinking…", source: "我在想……") == "I was thinking…")
    #expect(CandidateTranslationContent.complete("An unfinished…", source: "完整句子") == nil)
}

@Test func fourSyllableInputFiltersPartialHintsEvenWhenNoWholeWordIsListed() throws {
    let messages = AICandidateGenerator.messages(context: .init(pinyin: "yan chi dui lie",
        localCandidates: ["延迟","颜","言"]), suggestionCount: 1)
    let local = LocalModelRequestPolicy.messages(messages, purpose: .candidate)
    let payload = try #require(JSONSerialization.jsonObject(with: Data(local[1].content.utf8)) as? [String: Any])
    #expect(payload["local_candidates"] as? [String] == [])
    #expect(payload["pinyin_segments"] as? [String] == ["yan","chi","dui","lie"])
}

@Test func missingWholeWordUsesSegmentReadingsWithoutAddingDictionaryEntries() throws {
    let messages = AICandidateGenerator.messages(context: .init(pinyin: "yan chi dui lie",
        localCandidates: ["延迟"]), suggestionCount: 1,
        phraseHints: ["yan chi":["延迟","盐池"], "dui lie":["队列","对立"]])
    let local = LocalModelRequestPolicy.messages(messages, purpose: .candidate)
    let payload = try #require(JSONSerialization.jsonObject(with: Data(local[1].content.utf8)) as? [String: Any])
    #expect(payload["local_candidates"] as? [String] == ["延迟队列"])
}

@Test func fullySpelledChineseRejectsAddedSyllablesButAllowsWrittenErhua() {
    let context = AICandidateRequestContext(pinyin: "kong zhi zhen yi chang", localCandidates: ["空指针异常"])
    #expect(!AICandidateRankingPolicy.isPlausible("控制着异常一场", for: context))
    #expect(AICandidateRankingPolicy.isPlausible("空指针异常", for: context))
    #expect(AICandidateRankingPolicy.isPlausible("玩儿会儿", for: .init(pinyin: "wanr huir", localCandidates: [])))
}
