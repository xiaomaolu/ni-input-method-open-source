import AIIMEAI
import CryptoKit
import Foundation
import Testing
@testable import AIIMELocalModels

private func descriptor(_ bytes: Data, id: String = "fixture", filename: String = "model.gguf") -> LocalModelDescriptor {
    .init(id: id, name: "Fixture", modelName: "Test", detail: "", repository: "test/model",
          revision: String(repeating: "a", count: 40), filename: filename,
          byteCount: Int64(bytes.count),
          sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), recommended: false)
}

private func temporaryFiles() throws -> LocalModelFiles {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ni-model-test-\(UUID())")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return LocalModelFiles(root: url)
}

private final class ConnectionObservations: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [AIServiceConfiguration?] = []
    func append(_ value: AIServiceConfiguration?) {
        lock.lock(); defer { lock.unlock() }; values.append(value)
    }
    var snapshot: [AIServiceConfiguration?] {
        lock.lock(); defer { lock.unlock() }; return values
    }
}

@Test func localModelReadinessNotifiesAfterPublishingAndOnlyOnChange() {
    let connection = LocalModelConnection()
    let observations = ConnectionObservations()
    let observer = NotificationCenter.default.addObserver(
        forName: LocalModelConnection.didChange, object: nil, queue: nil
    ) { note in
        guard let changed = note.object as? LocalModelConnection, changed === connection else { return }
        observations.append(changed.configuration)
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let configuration = AIServiceConfiguration(
        endpoint: "http://127.0.0.1:12345/v1", model: "test-model", apiKey: "test-key"
    )
    connection.set(nil)
    connection.set(configuration)
    connection.set(configuration)
    connection.set(nil)
    #expect(observations.snapshot == [configuration, nil])
}

@Test func validatedInstallRejectsCorruptionAndOnlyPublishesCompleteFiles() throws {
    let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
    let bytes = Data("GGUFverified model fixture".utf8)
    let model = descriptor(bytes)
    try files.prepare(model)
    try Data("GGUFwrong".utf8).write(to: files.partialURL(model))
    #expect(throws: LocalModelError.incomplete) { try files.finishInstall(model) }
    #expect(!files.isInstalled(model))
    var corrupt = bytes; corrupt[5] = 0
    try corrupt.write(to: files.partialURL(model))
    #expect(throws: LocalModelError.invalidDigest) { try files.finishInstall(model) }
    #expect(!files.isInstalled(model))
    try bytes.write(to: files.partialURL(model))
    try files.finishInstall(model)
    #expect(files.isInstalled(model))
    #expect(files.partialSize(model) == 0)
    #expect(try Data(contentsOf: files.modelURL(model)) == bytes)
    try files.remove(model)
    #expect(!files.isInstalled(model))
}

@Test func firstDownloadCreatesMissingParentDirectories() throws {
    let base = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: base.root) }
    let files = LocalModelFiles(root: base.root.appendingPathComponent("fresh/Ni/Models"))
    let model = descriptor(Data("GGUFfresh installation".utf8))
    try files.prepare(model)
    #expect(FileManager.default.fileExists(atPath: try files.directory(for: model).path))
}

@Test func displayCopyChangesDoNotInvalidateInstalledModel() throws {
    let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
    let bytes = Data("GGUFexisting installation".utf8); let model = descriptor(bytes)
    try files.prepare(model); try bytes.write(to: files.partialURL(model)); try files.finishInstall(model)
    let renamed = LocalModelDescriptor(id: model.id, name: "New label", modelName: "New name", detail: "New copy",
        repository: model.repository, revision: model.revision, filename: model.filename,
        byteCount: model.byteCount, sha256: model.sha256, recommended: !model.recommended)
    #expect(files.isInstalled(renamed))
}

@Test func rejectsNonGGUFAndTraversalOrSymlinkTargets() throws {
    let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
    let bytes = Data("NOT-a-model".utf8)
    let model = descriptor(bytes)
    try files.prepare(model); try bytes.write(to: files.partialURL(model))
    #expect(throws: LocalModelError.invalidFormat) { try files.finishInstall(model) }
    #expect(throws: LocalModelError.invalidPath) { try files.directory(for: descriptor(bytes, id: "../escape")) }
    let outside = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: outside.root) }
    let linked = descriptor(bytes, id: "linked")
    try FileManager.default.createSymbolicLink(at: files.root.appendingPathComponent("linked"),
                                               withDestinationURL: outside.root)
    #expect(throws: LocalModelError.invalidPath) { try files.remove(linked) }
    #expect(FileManager.default.fileExists(atPath: outside.root.path))
}

@Test func rangeResumeRequiresMatchingOffsetAndSize() throws {
    #expect(try LocalModelDownload.validatedOffset(status: 206, contentRange: "bytes 4-19/20",
                                                  requestedOffset: 4, expectedSize: 20) == 4)
    #expect(try LocalModelDownload.validatedOffset(status: 200, contentRange: nil,
                                                  requestedOffset: 4, expectedSize: 20) == 0)
    for header in ["bytes 0-19/20", "bytes 4-18/20", "bytes 4-19/21", "garbage"] {
        #expect(throws: LocalModelError.invalidResponse) {
            try LocalModelDownload.validatedOffset(status: 206, contentRange: header,
                                                   requestedOffset: 4, expectedSize: 20)
        }
    }
    #expect(throws: LocalModelError.invalidResponse) {
        try LocalModelDownload.validatedOffset(status: 403, contentRange: nil,
                                               requestedOffset: 0, expectedSize: 20)
    }
}

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    static let bytes = Data("GGUFnetwork fixture".utf8)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let name = request.url!.lastPathComponent
        let offset = name == "restart.gguf" ? 0
            : Int(request.value(forHTTPHeaderField: "Range")?.dropFirst(6).dropLast() ?? "0") ?? 0
        let response = HTTPURLResponse(url: request.url!, statusCode: name == "denied.gguf" ? 403 : offset > 0 ? 206 : 200,
            httpVersion: "HTTP/1.1", headerFields: offset > 0
                ? ["Content-Range": "bytes \(offset)-\(Self.bytes.count - 1)/\(Self.bytes.count)"] : [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body = name == "oversize.gguf" ? Self.bytes + Data("excess".utf8)
            : name == "short.gguf" ? Self.bytes.dropLast(2) : Self.bytes.dropFirst(offset)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func resumesPartialDownloadWithoutDuplicatingBytes() async throws {
    let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
    let model = descriptor(FixtureProtocol.bytes)
    try files.prepare(model)
    try FixtureProtocol.bytes.prefix(8).write(to: files.partialURL(model))
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FixtureProtocol.self]
    let transfer = LocalModelDownload(model: model, destination: try files.partialURL(model)) { _ in }
    try await transfer.run(configuration: config)
    try files.finishInstall(model)
    #expect(try Data(contentsOf: files.modelURL(model)) == FixtureProtocol.bytes)
}

@Test func cancellationBeforeStartNeverRequestsNetwork() async throws {
    let model = descriptor(FixtureProtocol.bytes)
    let transfer = LocalModelDownload(model: model, destination: URL(fileURLWithPath: "/not-created")) { _ in }
    transfer.cancel()
    await #expect(throws: CancellationError.self) { try await transfer.run() }
}

@Test func ignoredRangeRestartsWithoutAppendingDuplicateContent() async throws {
    let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
    let model = descriptor(FixtureProtocol.bytes, filename: "restart.gguf")
    try files.prepare(model)
    try FixtureProtocol.bytes.prefix(8).write(to: files.partialURL(model))
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FixtureProtocol.self]
    let transfer = LocalModelDownload(model: model, destination: try files.partialURL(model)) { _ in }
    try await transfer.run(configuration: config)
    try files.finishInstall(model)
    #expect(try Data(contentsOf: files.modelURL(model)) == FixtureProtocol.bytes)
}

@Test func downloadRejectsErrorOversizeAndShortResponses() async throws {
    for (filename, expected) in [("denied.gguf", LocalModelError.invalidResponse),
                                  ("oversize.gguf", .tooLarge), ("short.gguf", .incomplete)] {
        let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
        let model = descriptor(FixtureProtocol.bytes, filename: filename)
        try files.prepare(model)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FixtureProtocol.self]
        let transfer = LocalModelDownload(model: model, destination: try files.partialURL(model)) { _ in }
        await #expect(throws: expected) { try await transfer.run(configuration: config) }
        #expect(!files.isInstalled(model))
        #expect(files.partialSize(model) <= model.byteCount)
    }
}

@Test func niLocalRejectsRemoteOrNonLoopbackDestinations() {
    for endpoint in ["https://example.com/v1", "http://192.168.1.2/v1", "https://127.0.0.1/v1"] {
        let config = AIServiceConfiguration(endpoint: endpoint, model: "local", apiKey: "token", provider: .niLocal)
        #expect(throws: (any Error).self) { try config.validate() }
    }
}

@Test @MainActor func missingModelCannotEnableAndCandidatesDefaultOn() async throws {
    let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
    let suite = "ni-tests-\(UUID())"; let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let center = LocalModelCenter(files: files, defaults: defaults)
    #expect(!center.enabled)
    #expect(center.candidateEnhancement)
    center.setCandidateEnhancement(true)
    #expect(defaults.bool(forKey: LocalModelCenter.candidateKey))
    center.setCandidateEnhancement(false)
    #expect(!defaults.bool(forKey: LocalModelCenter.candidateKey))
    #expect(center.selectedID == nil)
    center.setEnabled(true)
    #expect(!center.enabled)
    #expect(!defaults.bool(forKey: LocalModelCenter.enabledKey))
}

@Test @MainActor func sourceSelectionIsPersistentAndNeverFallsBackOnLocalStop() async throws {
    let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
    let suite = "ni-tests-\(UUID())"; let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(AIInferenceSource.selected(in: defaults) == .online)
    defaults.set(true, forKey: LocalModelCenter.enabledKey)
    #expect(AIInferenceSource.selected(in: defaults) == .local)
    defaults.set(false, forKey: LocalModelCenter.candidateKey)
    let center = LocalModelCenter(files: files, defaults: defaults)
    #expect(!center.candidateEnhancement) // Preserve the user's explicit opt-out.
    center.setEnabled(false)
    #expect(AIInferenceSource.selected(in: defaults) == .local)
    #expect(!center.enabled)
    center.setSource(.online)
    #expect(AIInferenceSource.selected(in: defaults) == .online)
    #expect(!center.enabled)
    #expect(!defaults.bool(forKey: "ai.allowed")) // Selection is not network consent.
    center.setSource(.local) // No installed model: remain local, not online.
    #expect(AIInferenceSource.selected(in: defaults) == .local)
    #expect(!center.enabled)
    center.setEnabled(true) // Missing runtime/model cannot reroute to online.
    #expect(AIInferenceSource.selected(in: defaults) == .local)
    #expect(!center.enabled)
    center.shutdown()
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64] = []
    func append(_ value: Int64) { lock.lock(); defer { lock.unlock() }; values.append(value) }
    var snapshot: [Int64] { lock.lock(); defer { lock.unlock() }; return values }
}

@Test func verificationProgressReflectsReadBytesAndInstallationCompletesAfterVerification() throws {
    let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
    let bytes = Data("GGUF".utf8) + Data(repeating: 42, count: 3 * 1024 * 1024)
    let model = descriptor(bytes)
    try files.prepare(model); try bytes.write(to: files.partialURL(model))
    let progress = ProgressRecorder()
    try files.finishInstall(model, progress: { progress.append($0) }, installing: {
        #expect(progress.snapshot.last == model.byteCount)
        #expect(!files.isInstalled(model))
    })
    let values = progress.snapshot
    #expect(values.first == 0)
    #expect(values.last == model.byteCount)
    #expect(values == values.sorted())
    #expect(values.contains(where: { $0 > 0 && $0 < model.byteCount }))
    #expect(files.isInstalled(model))
}

@Test func cancelledVerificationDoesNotPublishAnInstallation() async throws {
    let files = try temporaryFiles(); defer { try? FileManager.default.removeItem(at: files.root) }
    let bytes = Data("GGUF".utf8) + Data(repeating: 42, count: 3 * 1024 * 1024)
    let model = descriptor(bytes)
    try files.prepare(model); try bytes.write(to: files.partialURL(model))
    let worker = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try files.finishInstall(model)
    }
    await #expect(throws: CancellationError.self) { try await worker.value }
    #expect(!files.isInstalled(model))
    #expect(files.partialSize(model) == model.byteCount)
}

@Test func localCandidateRequestKeepsValidationContextAndUsesShortPrompt() throws {
    let input = AICandidateGenerator.messages(context: .init(pinyin: "luo bo",
        localCandidates: ["萝卜", "罗", "落"], previousText: "买一根"), suggestionCount: 1)
    let output = LocalModelRequestPolicy.messages(input, purpose: .candidate)
    #expect(output[0].content.count < input[0].content.count)
    #expect(output[1].content.contains("萝卜"))
    #expect(output[1].content.contains("买一根"))
    #expect(output[1].content.contains("luo bo"))
    let client = OpenAICompatibleClient(configuration: .init(endpoint: "http://127.0.0.1:18080/v1",
        model: "ni-test", apiKey: "local-token", provider: .niLocal))
    let request = try client.makeRequest(messages: input, streaming: true, purpose: .candidate)
    let body = try #require(request.httpBody)
    let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer local-token")
    #expect(object["max_tokens"] as? Int == 128)
    #expect(object["stream"] as? Bool == true)
    #expect(object["response_format"] == nil)
    let grammar = try #require(object["grammar"] as? String)
    #expect(grammar.contains("candidate ::="))
    #expect(grammar.contains("character{0,96}"))
}

@Test func catalogPinsImmutableDownloads() {
    for model in LocalModelCatalog.models {
        #expect(model.revision.count == 40)
        #expect(model.sha256.count == 64)
        #expect(model.downloadURL.scheme == "https")
        #expect(model.downloadURL.path.contains(model.revision))
        #expect(model.byteCount > 0)
    }
}

@Test func localTranslationUsesExplicitDirectionInsteadOfConditionalPrompt() {
    for (source, target) in [("请问会议几点开始？", "只输出英文译文"), ("I'll arrive in ten minutes.", "只输出中文译文")] {
        let original = AIStreamingTranslationGenerator.messages(text: source)
        for model in ["qwen35-08b-q4", "qwen3-06b-q8"] {
            let local = LocalModelRequestPolicy.messages(original, purpose: .translation, model: model)
            let labelsSource = model == "qwen35-08b-q4" && source.hasPrefix("请问")
            #expect(local[0].content.contains(target))
            #expect(local[1].content == (labelsSource ? "待译文本：\n" + source : source))
            #expect(local == LocalCandidateGlossGenerator.messages(source: source, model: model))
        }
    }
}
