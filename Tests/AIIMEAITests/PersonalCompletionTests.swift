import Foundation
import Testing
@testable import AIIMEAI

@Test func personalWordsAndEmailsCompleteFromTheirTextPrefix() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LocalCandidateMemoryStore(fileURL: directory.appendingPathComponent("memory.json"))
    try store.addPersonalEntry(composition: "name", candidate: "Bluue")
    try store.addPersonalEntry(composition: "yx", candidate: "bluue@example.com")
    try store.addPersonalEntry(composition: "other", candidate: "bluueye")
    let suggestions = store.suggestions(for: "BLUU", limit: 5)
    #expect(Set(suggestions) == Set(["Bluue", "bluue@example.com", "bluueye"]))
    #expect(store.suggestions(for: "yx") == ["bluue@example.com"])
    #expect(store.suggestions(for: "bl").isEmpty)
}

@Test func prefixCompletionRetainsLearningThresholdAndExactCodePriority() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LocalCandidateMemoryStore(fileURL: directory.appendingPathComponent("memory.json"))
    store.record(composition: "bluue", candidate: "bluue")
    #expect(store.suggestions(for: "bluu").isEmpty)
    store.record(composition: "bluue", candidate: "bluue")
    try store.addPersonalEntry(composition: "bluu", candidate: "固定缩写")
    #expect(store.suggestions(for: "bluu") == ["固定缩写", "bluue"])
    store.record(composition: "bluue@example.com", candidate: "bluue@example.com")
    store.record(composition: "bluue@example.com", candidate: "bluue@example.com")
    let reloaded = LocalCandidateMemoryStore(fileURL: directory.appendingPathComponent("memory.json"))
    #expect(Set(reloaded.suggestions(for: "bluu", limit: 5)) == Set(["固定缩写", "bluue", "bluue@example.com"]))
    try store.addPersonalEntry(composition: "nihao", candidate: "你好")
    #expect(store.suggestions(for: "nih").isEmpty)
}

@Test func incompleteEmailsAreEditableButNotLearnable() {
    #expect(PersonalCompletionToken.isEmailDraft("bluue@"))
    #expect(PersonalCompletionToken.isEmailDraft("bluue+work@example."))
    #expect(!PersonalCompletionToken.isLearnable("bluue@"))
    #expect(!PersonalCompletionToken.isLearnable("bluue@example"))
    #expect(PersonalCompletionToken.isLearnable("bluue+work@example.com"))
    for invalid in ["a@@example.com", ".abc@example.com", "abc@-example.com", "abc@example..com", "abc@exam_ple.com"] {
        #expect(!PersonalCompletionToken.isLearnable(invalid))
    }
    #expect(PersonalCompletionToken.isLearnable("Bluue"))
    #expect(!PersonalCompletionToken.isLearnable("你好"))
    #expect(!PersonalCompletionToken.isLearnable("ab"))
}

@Test func learningJoinsEmailSegmentsAndCountsOnlyCompletedTokens() {
    var buffer = PersonalTokenLearningBuffer()
    #expect(buffer.append("first").isEmpty)
    #expect(buffer.append(".").isEmpty)
    #expect(buffer.append("last+work@example.com").isEmpty)
    #expect(buffer.append(" ") == ["first.last+work@example.com"])
    #expect(buffer.finish() == nil)
    #expect(buffer.append("Bluue, hello. ") == ["Bluue", "hello"])
}

@Test func learningDiscardsEditsAndOversizedOrIncompleteTokens() {
    var buffer = PersonalTokenLearningBuffer()
    _ = buffer.append("old")
    buffer.invalidate()
    #expect(buffer.append("edited ") == [])
    _ = buffer.append("bluue@")
    #expect(buffer.finish() == nil)
    _ = buffer.append(String(repeating: "a", count: 255))
    #expect(buffer.finish() == nil)
    _ = buffer.append("Bluue")
    buffer.reset()
    #expect(buffer.append("another ") == ["another"])
}

@Test func personalEmailCompletionKeepsTypedPunctuation() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LocalCandidateMemoryStore(fileURL: directory.appendingPathComponent("memory.json"))
    try store.addPersonalEntry(composition: "mail", candidate: "first.last+work@example.com")
    #expect(store.suggestions(for: "first.l") == ["first.last+work@example.com"])
    #expect(store.suggestions(for: "first.last+work@ex") == ["first.last+work@example.com"])
}
