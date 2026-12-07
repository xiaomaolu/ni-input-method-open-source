import Foundation
import Testing
@testable import AIIMEAI

@Test func distinctAICandidatePreservesVisibleLocalOrderAcrossPageSizes() {
    for size in 1...9 {
        for pref in -1...11 {
            for count in 0...10 {
                let local = (0..<count).map { "本地\($0)" }
                let result = AICandidateMerger.merge(localCandidates: local, generated: "新词",
                    preferredPosition: pref, limit: size, badge: "")
                let requested = (1...9).contains(pref) ? pref : 2
                let slot = min(count, min(size, requested) - 1)
                var expected = local
                expected.insert("新词", at: slot)
                #expect(result.map(\.title) == Array(expected.prefix(size)))
            }
        }
    }
}

@Test func reselectedSentenceSurvivesReloadWithoutAffectingOtherSpellings() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let keys = ["ming", "qing", "ting"].flatMap { a in ["tian", "wan", "zao"].map { a + $0 + "jian" } }
    let store = LocalCandidateMemoryStore(fileURL: url)
    var expected = [String:String]()
    for round in 0..<3 {
        for (i, key) in keys.enumerated() {
            let word = ["明天见", "明天建", "明天件"][(round + i) % 3]
            store.record(composition: key, candidate: word, confirmedSentence: true)
            expected[key] = word
            let reopened = LocalCandidateMemoryStore(fileURL: url)
            for other in keys {
                #expect(reopened.confirmedSentence(for: other) == expected[other])
            }
        }
    }
}
