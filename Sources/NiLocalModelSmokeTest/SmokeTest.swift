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
        guard (4...6).contains(CommandLine.arguments.count) else {
            print("Usage: NiLocalModelSmokeTest <runtime-directory> <host-executable> <model-id> [model-root] [--center-check]")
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
            ("luo bo", ["萝卜", "罗", "落"]),
            ("san wei kui", ["三位亏", "三位", "三维"]),
            ("hui xi niu", ["会犀牛", "会", "回"]),
            ("ce shi fan yi x su", ["测试翻一下叔叔", "测试", "从而使"]),
            ("ming tian qing ba wen jian fa gei tong shi", ["明天请把文件发给同事", "明天", "名"])
        ]
        for (pinyin, locals) in fixtures {
            let context = AICandidateRequestContext(pinyin: pinyin, localCandidates: locals, allowsInitialAbbreviation: true)
            let timing = Timing()
            let started = Date()
            do {
                let response = try await client.stream(messages: AICandidateGenerator.messages(context: context, suggestionCount: 1), purpose: .candidate) {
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
            let context = AICandidateRequestContext(pinyin: "ni hao", localCandidates: ["你好", "你", "尼"])
            let response = try await client.complete(messages: AICandidateGenerator.messages(context: context, suggestionCount: 1), purpose: .candidate)
            let candidates = try AICandidateGenerator.rankedSuggestions(from: response, context: context, limit: 1)
            guard candidates.first == "你好" else { throw AIClientError.emptySuggestions }
            print("local_candidate=你好")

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
