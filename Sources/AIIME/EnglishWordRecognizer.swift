@preconcurrency import AppKit
import AIIMEAI

struct EnglishWordMatch: Equatable {
    let word: String
    let meanings: [String]

    var comment: String {
        meanings.isEmpty ? "英文单词" : meanings.joined(separator: "；")
    }
}

/// Recognizes an English word without making a network request. Bundled
/// bilingual entries take priority; macOS spell checking is the fallback for
/// words that are not yet in the compact dictionary.
@MainActor
final class EnglishWordRecognizer {
    private var spellingCache: [String: Bool] = [:]

    func match(
        preedit: String,
        dictionary: LocalTranslationDictionary
    ) -> EnglishWordMatch? {
        guard let word = Self.normalizedWord(from: preedit) else {
            return nil
        }

        let meanings = dictionary.suggestions(for: word, limit: 2)
            .filter { $0.localizedCaseInsensitiveCompare(word) != .orderedSame }
        guard !meanings.isEmpty || isSpelledEnglishWord(word) else {
            return nil
        }
        return EnglishWordMatch(word: word, meanings: meanings)
    }

    static func normalizedWord(from preedit: String) -> String? {
        let allowedSeparators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "'\u{2019}"))
        var scalars: [UnicodeScalar] = []
        for scalar in preedit.lowercased().unicodeScalars {
            if scalar.isASCII,
                (CharacterSet.lowercaseLetters.contains(scalar))
            {
                scalars.append(scalar)
            } else if allowedSeparators.contains(scalar) {
                continue
            } else {
                return nil
            }
        }
        guard (3...32).contains(scalars.count) else { return nil }
        return String(String.UnicodeScalarView(scalars))
    }

    static var diagnosticsPass: Bool {
        normalizedWord(from: "ni'ce") == "nice"
            && normalizedWord(from: "ni ce") == "nice"
            && normalizedWord(from: "nice2") == nil
            && normalizedWord(from: "ni") == nil
    }

    private func isSpelledEnglishWord(_ word: String) -> Bool {
        if let cached = spellingCache[word] {
            return cached
        }
        let range = NSSpellChecker.shared.checkSpelling(
            of: word,
            startingAt: 0,
            language: "en_US",
            wrap: false,
            inSpellDocumentWithTag: 0,
            wordCount: nil
        )
        let recognized = range.location == NSNotFound
        spellingCache[word] = recognized
        return recognized
    }
}
