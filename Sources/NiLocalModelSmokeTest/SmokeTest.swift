import AIIMEAI
import AIIMELocalModels
import Combine
import Foundation

private actor Timing {
    private(set) var first: Date?
    private(set) var candidate: Date?
    private(set) var gloss: Date?
    func mark() { if first == nil { first = Date() } }
    func markCandidate(_ response: String) {
        guard let preview = AICandidateStreamPreview.suggestion(from: response) else { return }
        if candidate == nil { candidate = Date() }
        if preview.gloss != nil, gloss == nil { gloss = Date() }
    }
}

@main
struct LocalModelSmokeTest {
    @MainActor
    static func main() async throws {
        setbuf(stdout, nil)
        guard (4...6).contains(CommandLine.arguments.count) else {
            print("Usage: NiLocalModelSmokeTest <runtime-directory> <host-executable> <model-id> [model-root] [--center-check|--candidate-check|--gloss-check|--phrase-check]")
            return
        }
        guard let model = LocalModelCatalog.model(CommandLine.arguments[3]) else {
            throw LocalModelError.notInstalled
        }
        let files = CommandLine.arguments.count >= 5
            ? LocalModelFiles(root: URL(fileURLWithPath: CommandLine.arguments[4])) : LocalModelFiles()
        let runtime = LocalModelRuntime(runtimeDirectory: URL(fileURLWithPath: CommandLine.arguments[1]),
            hostURL: URL(fileURLWithPath: CommandLine.arguments[2]))
        if CommandLine.arguments.last == "--center-check" {
            try await checkCenter(model: model, files: files, runtime: runtime)
            return
        }
        try files.verify(files.modelURL(model), model: model)
        let start = Date()
        let config = try await runtime.start(model: model, files: files)
        print("model=\(model.id) startup_ms=\(Int(Date().timeIntervalSince(start) * 1000))")
        do {
            let client = OpenAICompatibleClient(configuration: config, timeout: 30)
            if CommandLine.arguments.last == "--phrase-check" {
                let phraseSources = ["还没收到", "不用着急", "帮我看一下", "这件事先放一放", "我不是这个意思",
                               "有点意思", "差不多就行", "方便的时候回复我", "明天下午三点开会",
                               "请在十分钟后提醒我", "这个价格有点贵", "我差点没赶上车",
                               "不是今天，是明天", "我已经发给你了", "你能再说一遍吗", "暂时不用处理", "别忘了带钥匙",
                               "这个问题还没解决", "请把文件发给她", "我们可能会晚到十分钟",
                               "Don't send it yet.", "Please call me tomorrow.", "I didn't mean that.",
                               "It takes about ten minutes.", "Could you take another look?", "No rush."]
                for source in phraseSources where !model.isOpus || LocalModelRequestPolicy.translationTarget(for: source) == "English" {
                    for variant in model.supportsCandidates ? ["baseline", "current"] : ["current"] {
                        let instruction = LocalModelRequestPolicy.translationTarget(for: source) == "English"
                            ? "将用户的中文翻译成英文，只输出英文译文。"
                            : "将用户的英文翻译成简体中文，只输出中文译文。"
                        let messages: [AIChatMessage] = variant == "current"
                            ? LocalCandidateGlossGenerator.messages(source: source, model: config.model)
                            : [.init(role: "system", content: instruction), .init(role: "user", content: source)]
                        let started = Date()
                        do {
                            let response = try await client.complete(messages: messages, purpose: .translation)
                            let valid = (try? LocalCandidateGlossGenerator.translation(from: response, source: source)) != nil
                            let record: [String: Any] = ["source": source, "prompt": variant,
                                "response": response, "validFormat": valid,
                                "milliseconds": Int(Date().timeIntervalSince(started) * 1_000)]
                            let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
                            print(String(decoding: data, as: UTF8.self))
                        } catch {
                            print("phrase_failure source=\(source) variant=\(variant) error=\(AIRequestFailure(error).rawValue)")
                        }
                    }
                }
                if !model.supportsCandidates {
                    let source = "请在十分钟后提醒我"
                    let manual = try await client.complete(messages: AITranslationGenerator.messages(text: source), purpose: .translation)
                    guard try !AITranslationGenerator.translations(from: manual).isEmpty else { throw AIClientError.invalidResponse }
                    let timing = Timing()
                    let streamed = try await client.stream(messages: AIStreamingTranslationGenerator.messages(text: source), purpose: .translation) { _ in
                        await timing.mark()
                    }
                    _ = try AIStreamingTranslationGenerator.translation(from: streamed, source: source)
                    guard await timing.first != nil else { throw AIClientError.invalidResponse }
                    print("translation_manual=\(manual) streaming=\(streamed) streaming_callback=true")
                }
                await runtime.stop()
                print("runtime_stopped=\(!runtime.isRunning)")
                return
            }
            if CommandLine.arguments.last == "--gloss-check" {
                for words in [["这么多", "这么", "這麼", "这麽"],
                              ["萝卜", "保险", "价格", "会议", "登录", "明天", "文件", "谢谢", "帮助"]] {
                    let started = Date()
                    var translations: [AIPageTranslation] = []
                    let failures = TranslationFailureCache()
                    for attempt in 0...1 {
                        let missing = words.filter { source in !translations.contains { $0.source == source } }
                        guard !missing.isEmpty else { break }
                        var received: [AIPageTranslation] = []
                        for source in missing {
                            let response = try await client.complete(
                                messages: LocalCandidateGlossGenerator.messages(source: source, model: config.model), purpose: .translation
                            )
                            if let item = try? LocalCandidateGlossGenerator.translation(from: response, source: source) {
                                received.append(item)
                            }
                        }
                        translations += received
                        for source in missing where !received.contains(where: { $0.source == source }) {
                            failures.recordFailure(source)
                        }
                        print("gloss_attempt=\(attempt) received=\(received.count)/\(missing.count)")
                        if let delay = failures.automaticRetryDelay(for: missing, attempt: attempt) {
                            try await Task.sleep(for: .seconds(delay))
                        }
                    }
                    print("gloss_count=\(translations.count)/\(words.count) total_ms=\(Int(Date().timeIntervalSince(started) * 1000))")
                    print("gloss_results=\(translations.map { "\($0.source)=\($0.translation)" }.joined(separator: ";"))")
                    guard translations.count == words.count else { throw AIClientError.invalidResponse }
                }
                await runtime.stop()
                print("runtime_stopped=\(!runtime.isRunning)")
                return
            }
            if CommandLine.arguments.last == "--candidate-check" {
                try await checkCandidates(client: client)
                await runtime.stop()
                print("runtime_stopped=\(!runtime.isRunning)")
                return
            }
            let cases: [(String, [String], String)] = [
                ("luo bo", ["萝卜", "罗", "落"], "萝卜"),
                ("wan xiang cheng", ["万象成", "万象", "晚霞"], "万象城"),
                ("san wei kui", ["三位亏", "三位", "三维"], "散尾葵"),
                ("xz", ["现在", "选择", "限制"], "现在"),
            ]
            for (pinyin, candidates, expected) in cases {
                let context = AICandidateRequestContext(pinyin: pinyin, localCandidates: candidates,
                    allowsInitialAbbreviation: true)
                let timing = Timing(); let started = Date()
                let result = try await client.stream(messages: AICandidateGenerator.messages(context: context, suggestionCount: 1),
                    purpose: .candidate) { _ in await timing.mark() }
                let candidate = try? AICandidateGenerator.rankedSuggestions(from: result, context: context, limit: 1).first
                let first = await timing.first ?? Date()
                print("candidate=\(pinyin) expected=\(expected) actual=\(candidate ?? "rejected") first_ms=\(Int(first.timeIntervalSince(started) * 1000)) total_ms=\(Int(Date().timeIntervalSince(started) * 1000))")
                print("response=\(result)")
            }
            for (source, target) in [("明天见。", "English"), ("I will arrive in ten minutes.", "Simplified Chinese"),
                                     ("谢谢你的帮助。", "Japanese"), ("谢谢你的帮助。", "Korean"), ("谢谢你的帮助。", "Vietnamese")] {
                let timing = Timing(); let started = Date()
                let result = try await client.stream(messages: [
                    .init(role: "system", content: "Translate into \(target). Output only the translation."),
                    .init(role: "user", content: source)], purpose: .translation) { _ in await timing.mark() }
                let first = await timing.first ?? Date()
                print("translation=\(target) first_ms=\(Int(first.timeIntervalSince(started) * 1000)) total_ms=\(Int(Date().timeIntervalSince(started) * 1000)) result=\(result)")
            }
            // Exercise the actual IME prompts and result parsers, not only a
            // simplified translation prompt used for language comparisons.
            for source in ["明天见。", "请问会议几点开始？", "我十分钟后到。", "这个软件支持离线使用吗？",
                           "请帮我把文件发给同事。", "我们需要先测试，再决定是否发布。",
                           "I'll arrive in ten minutes.", "Could you send me the document?",
                           "The meeting starts at 10 AM.", "Please translate this sentence."] {
                let timing = Timing(); let started = Date()
                let result = try await client.stream(messages: AIStreamingTranslationGenerator.messages(text: source),
                    purpose: .translation) { _ in await timing.mark() }
                let parsed = try AIStreamingTranslationGenerator.translation(from: result, source: source)
                let expectedTarget = LocalModelRequestPolicy.translationTarget(for: source)
                let resultIsChinese = LocalModelRequestPolicy.translationTarget(for: parsed) == "English"
                guard resultIsChinese == (expectedTarget == "Simplified Chinese") else {
                    print("ime_wrong_direction source=\(source) result=\(parsed)")
                    throw AIClientError.invalidResponse
                }
                print("ime_translation=\(parsed) first_ms=\(Int((await timing.first ?? Date()).timeIntervalSince(started) * 1000)) total_ms=\(Int(Date().timeIntervalSince(started) * 1000))")
            }
            let words = ["萝卜", "保险", "价格"]
            let page = try await client.complete(messages: AIPageTranslationGenerator.messages(texts: words), purpose: .translation)
            let translations = try AIPageTranslationGenerator.translations(from: page, requestedTexts: words)
            print("page_translations=\(translations.map { "\($0.source)=\($0.translation)" }.joined(separator: ";"))")
        } catch { await runtime.stop(); throw error }
        await runtime.stop()
        print("runtime_stopped=\(!runtime.isRunning)")
    }

    private static func checkCandidates(client: OpenAICompatibleClient) async throws {
        let fixtures: [(String, [String])] = [
            ("yan chi dui lie", ["延迟","延","严"]),
            ("shu ju tuo min", ["数据","数","书"]),
            ("xian cheng chi", ["现成吃","现成","先"]),
            ("luo bo", ["萝卜", "罗", "落"]),
            ("san wei kui", ["三位亏", "三位", "三维"]),
            ("hui xi niu", ["会犀牛", "会", "回"]),
            ("ce shi fan yi x su", ["测试翻一下叔叔", "测试", "从而使"]),
            ("ming tian qing ba wen jian fa gei tong shi", ["明天请把文件发给同事", "明天", "名"])
        ]
        let hints: [String: [String: [String]]]
        if let path = ProcessInfo.processInfo.environment["NI_SMOKE_PHRASE_HINTS"] {
            hints = try JSONDecoder().decode([String: [String: [String]]].self,
                                             from: Data(contentsOf: URL(fileURLWithPath: path)))
        } else { hints = [:] }
        let cases: [(String, [String])]
        if let path = ProcessInfo.processInfo.environment["NI_SMOKE_LOCAL_CANDIDATES"] {
            let rows = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            cases = rows.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        } else { cases = fixtures }
        for (pinyin, locals) in cases {
            let context = AICandidateRequestContext(pinyin: pinyin, localCandidates: locals, allowsInitialAbbreviation: true)
            let timing = Timing()
            let started = Date()
            do {
                let response = try await client.stream(messages: AICandidateGenerator.messages(context: context, suggestionCount: 1, phraseHints: hints[pinyin] ?? [:]), purpose: .candidate) {
                    await timing.markCandidate($0)
                }
                print("fixture_response=\(response)")
                let suggestion = try AICandidateGenerator.rankedCandidateSuggestions(from: response, context: context, limit: 1).first
                print("fixture=\(pinyin) candidate=\(suggestion?.text ?? "rejected") gloss=\(suggestion?.gloss ?? "missing") candidate_ms=\(Int((await timing.candidate ?? Date()).timeIntervalSince(started) * 1_000)) gloss_ms=\(Int((await timing.gloss ?? Date()).timeIntervalSince(started) * 1_000)) total_ms=\(Int(Date().timeIntervalSince(started) * 1_000))")
            } catch { print("fixture=\(pinyin) failure=\(AIRequestFailure(error).rawValue)") }
        }
    }

    @MainActor
    private static func checkCenter(model: LocalModelDescriptor, files: LocalModelFiles,
                                    runtime: LocalModelRuntime) async throws {
        let suite = "ni-center-smoke-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = LocalModelCenter(files: files, defaults: defaults, runtime: runtime)
        var checkedBytes: Int64 = 0
        var sawLoading = false
        var sawWarming = false
        let observation = center.$startupStage.sink { stage in
            switch stage {
            case let .checking(bytes, total):
                checkedBytes = bytes
                print("verified_bytes=\(bytes)/\(total)")
            case .loading: sawLoading = true; print("stage=loading")
            case .warming: sawWarming = true; print("stage=warming")
            }
        }
        defer { observation.cancel(); center.shutdown() }
        do {
            center.select(model)
            try await waitUntil { center.serviceState == .ready }
            guard checkedBytes == model.byteCount, sawLoading, sawWarming,
                  center.candidateEnhancement,
                  let configuration = LocalModelConnection.shared.configuration else {
                throw AIClientError.invalidResponse
            }
            let client = OpenAICompatibleClient(configuration: configuration, timeout: 15)
            if model.supportsCandidates {
            let context = AICandidateRequestContext(pinyin: "ni hao", localCandidates: ["你好", "你", "尼"])
            let response = try await client.complete(messages: AICandidateGenerator.messages(context: context, suggestionCount: 1), purpose: .candidate)
            let candidates = try AICandidateGenerator.rankedSuggestions(from: response, context: context, limit: 1)
            guard candidates.first == "你好" else { throw AIClientError.emptySuggestions }
            print("local_candidate=你好")
            } else {
                let response = try await client.complete(messages: AIStreamingTranslationGenerator.messages(text: "明天见。"), purpose: .translation)
                _ = try AIStreamingTranslationGenerator.translation(from: response, source: "明天见。")
                print("translation_model_ready=true")
            }

            center.setSource(.online)
            guard LocalModelConnection.shared.configuration == nil, !center.enabled,
                  AIInferenceSource.selected(in: defaults) == .online else { throw AIClientError.invalidResponse }
            try await waitUntil { !runtime.isRunning }
            print("online_selection_stops_local=true")

            center.setSource(.local)
            center.setSource(.online)
            center.setSource(.local)
            center.setEnabled(false)
            try await waitUntil { !runtime.isRunning }
            // Let queued transitions settle before checking for stale resurrection.
            try await Task.sleep(for: .milliseconds(800))
            guard !runtime.isRunning, LocalModelConnection.shared.configuration == nil,
                  AIInferenceSource.selected(in: defaults) == .local,
                  center.serviceState == .off else { throw AIClientError.invalidResponse }
            print("rapid_switch_no_stale_restart=true")
            print("local_disabled_does_not_fall_back=true")
        } catch {
            center.setEnabled(false)
            await runtime.stop()
            throw error
        }
    }

    @MainActor
    private static func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw LocalModelError.startTimeout
    }
}
