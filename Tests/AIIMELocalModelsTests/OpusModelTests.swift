import AIIMEAI
import CryptoKit
import Foundation
import Testing
@testable import AIIMELocalModels

private func multiFileModel(_ data: [Data]) -> LocalModelDescriptor {
    let artifacts = data.enumerated().map { index, bytes in
        LocalModelArtifact(filename: "part-\(index)", byteCount: Int64(bytes.count),
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }
    return .init(id: "opus-zh-en-int8", name: "Fixture", modelName: "Fixture", detail: "",
        repository: "test/model", revision: String(repeating: "a", count: 40), filename: "part-0",
        byteCount: data.reduce(0) { $0 + Int64($1.count) }, sha256: artifacts[0].sha256,
        recommended: false, artifacts: artifacts)
}

@Test func multiFileModelRequiresEveryVerifiedPartAndPersistsReceipt() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = LocalModelFiles(root: root)
    let parts = [Data("encoder".utf8), Data("decoder".utf8)]
    let model = multiFileModel(parts)
    try files.prepare(model)
    let partial = try files.partialURL(model)
    try parts[0].write(to: partial.appendingPathComponent("part-0"))
    #expect(files.partialSize(model) == Int64(parts[0].count))
    #expect(throws: (any Error).self) { try files.finishInstall(model) }
    #expect(!files.isInstalled(model))
    try Data("corrupt".utf8).write(to: partial.appendingPathComponent("part-1"))
    #expect(throws: (any Error).self) { try files.finishInstall(model) }
    try parts[1].write(to: partial.appendingPathComponent("part-1"))
    try files.finishInstall(model)
    #expect(files.isInstalled(model))
    try files.verify(files.modelURL(model), model: model)
    try FileManager.default.removeItem(at: files.modelURL(model).appendingPathComponent("part-1"))
    #expect(!files.isInstalled(model))
    // Recover a damaged installation through the same atomic install path.
    try files.prepare(model)
    for (index, bytes) in parts.enumerated() {
        try bytes.write(to: files.partialURL(model).appendingPathComponent("part-\(index)"))
    }
    try files.finishInstall(model)
    #expect(files.isInstalled(model))
}

@Test func multiFileDownloadRejectsSymlinkDirectory() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = LocalModelFiles(root: root)
    let model = multiFileModel([Data("encoder".utf8)])
    try FileManager.default.createDirectory(at: files.directory(for: model), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: files.partialURL(model), withDestinationURL: root)
    #expect(throws: LocalModelError.invalidPath) { try files.prepare(model) }
}

@Test func opusRequestsUseOnlyChineseSourceAndRejectReverseDirection() throws {
    let source = "请在十分钟后提醒我"
    for messages in [AIStreamingTranslationGenerator.messages(text: source), AITranslationGenerator.messages(text: source),
                     LocalCandidateGlossGenerator.messages(source: source, model: OpusTranslationPolicy.modelID)] {
        let body = try OpusTranslationPolicy.requestBody(messages: messages, purpose: .translation, streaming: true)
        let value = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((value["messages"] as? [[String: String]]) == [["role": "user", "content": source]])
    }
    #expect(throws: AIClientError.unsupportedTranslationDirection) {
        try OpusTranslationPolicy.requestBody(messages: AIStreamingTranslationGenerator.messages(text: "Call me tomorrow."),
            purpose: .translation, streaming: false)
    }
    #expect(!LocalModelCatalog.model(OpusTranslationPolicy.modelID)!.supportsCandidates)
}
