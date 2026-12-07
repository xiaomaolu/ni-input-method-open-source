import Foundation
import Testing
@testable import AIIMEAI

@Test func confirmedSentencePersistsOnlyForTheChosenSpelling() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("memory.json")
    let store = LocalCandidateMemoryStore(fileURL: url)
    store.record(composition: "mingtianjian", candidate: "明天见")
    #expect(store.confirmedSentence(for: "mingtianjian") == nil)
    store.record(composition: "woyaodingjipiao", candidate: "我要订机票", confirmedSentence: true)
    let reopened = LocalCandidateMemoryStore(fileURL: url)
    #expect(reopened.confirmedSentence(for: "woyaodingjipiao") == "我要订机票")
    #expect(reopened.confirmedSentence(for: "woyaoding") == nil)
    reopened.record(composition: "woyaodingjipiao", candidate: "我要定机票", confirmedSentence: true)
    #expect(reopened.confirmedSentence(for: "woyaodingjipiao") == "我要定机票")
    #expect(reopened.suggestions(for: "mingtianjian", minimumSelectionCount: 1) == ["明天见"])
}

@Test func mixedReadingNeedsFullAnchorAndAnUnambiguousConfirmedSentence() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = LocalCandidateMemoryStore(fileURL: dir.appendingPathComponent("memory.json"))
    store.record(composition: "woyaodingjipiao", candidate: "我要订机票", confirmedSentence: true)
    let mixed = try #require(LocalCandidateMemoryStore.mixedSyllables("wo yao ding j piao"))
    #expect(store.confirmedMixedSentence(for: mixed) == "我要订机票")
    #expect(store.confirmedMixedSentence(for: ["wo", "yao", "ding", "j", "po"]) == nil)
    #expect(LocalCandidateMemoryStore.mixedSyllables("w y d j p") == nil)
    #expect(LocalCandidateMemoryStore.mixedSyllables("wo yao ding ji piao") == nil)
}
