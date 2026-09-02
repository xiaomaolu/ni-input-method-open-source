@preconcurrency import AppKit
import AIIMEAI
import AIIMEDiagnostics

struct EnglishWordMatch: Equatable {
    struct Suggestion: Equatable {
        let word: String
        let comment: String
        let isCorrection: Bool
    }

    let strength: EnglishIntentStrength
    let suggestions: [Suggestion]
}

/// Recognizes an English word without making a network request. Bundled
/// bilingual entries take priority; macOS spell checking is the fallback for
/// words that are not yet in the compact dictionary.
@MainActor
final class EnglishWordRecognizer {
    private static let maximumCacheCount = 512
    private var spellingCache: [String: Bool] = [:]
    private var correctionCache: [String: String] = [:]
    private var correctionMisses = Set<String>()

    func match(
        preedit: String,
        rawInput: String?,
        hasLocalCandidates: Bool,
        dictionary: LocalTranslationDictionary,
        forceEnglishIntent: Bool = false
    ) -> EnglishWordMatch? {
        guard let token = EnglishInputPolicy.token(
            rawInput: rawInput,
            rimePreedit: preedit,
            allowsPartial: forceEnglishIntent
        ) else {
            return nil
        }

        let localMeanings = meanings(
            for: token.displayText,
            dictionary: dictionary
        )
        let isKnownLocalWord = dictionary.containsEnglishWord(
            token.lookupText
        )
        // NSSpellChecker talks to a separate process and can block the input
        // thread while it launches. Normal pinyin already has local Rime
        // candidates, so only ask the spell service when local data cannot
        // decide and the token has a clear English path.
        let shouldConsultSpellChecker = localMeanings.isEmpty
            && !isKnownLocalWord
            && !token.hasExplicitEnglishSyntax
            && (!hasLocalCandidates || forceEnglishIntent)
            && token.lookupText.count >= 4
        let isSpelledCorrectly = !localMeanings.isEmpty
            || isKnownLocalWord
            || (shouldConsultSpellChecker
                && isSpelledEnglishWord(token.lookupText))
        let correction = shouldConsultSpellChecker && !isSpelledCorrectly
            ? correctionSuggestion(
                for: token,
                dictionary: dictionary
            )
            : nil
        guard
            forceEnglishIntent
                || !localMeanings.isEmpty
                || isSpelledCorrectly
                || correction != nil
                || token.hasExplicitEnglishSyntax
        else {
            return nil
        }

        let strength = EnglishInputPolicy.intentStrength(
            for: token,
            hasLocalCandidates: hasLocalCandidates,
            hasLocalMeaning: !localMeanings.isEmpty,
            isSpelledEnglishWord: isSpelledCorrectly,
            hasCorrection: correction != nil,
            forceEnglishIntent: forceEnglishIntent
        )
        guard strength != .none else { return nil }

        var suggestions = [EnglishWordMatch.Suggestion(
            word: token.displayText,
            comment: localMeanings.isEmpty
                ? (isSpelledCorrectly ? "英文直输" : "按原样输入")
                : localMeanings.joined(separator: "；"),
            isCorrection: false
        )]
        if let correction,
            correction.localizedCaseInsensitiveCompare(token.displayText)
                != .orderedSame
        {
            let correctionMeanings = meanings(
                for: correction,
                dictionary: dictionary
            )
            suggestions.append(EnglishWordMatch.Suggestion(
                word: correction,
                comment: correctionMeanings.first ?? "拼写建议",
                isCorrection: true
            ))
        }
        return EnglishWordMatch(
            strength: strength,
            suggestions: suggestions
        )
    }

    static func normalizedWord(from preedit: String) -> String? {
        EnglishInputPolicy.token(
            rawInput: nil,
            rimePreedit: preedit
        )?.lookupText
    }

    static var diagnosticsPass: Bool {
        normalizedWord(from: "ni'ce") == "nice"
            && normalizedWord(from: "ni ce") == "nice"
            && normalizedWord(from: "nice2") == nil
            && normalizedWord(from: "ni") == nil
            && EnglishInputPolicy.token(
                rawInput: "ChatGPT",
                rimePreedit: "chat gpt"
            )?.displayText == "ChatGPT"
            && EnglishInputPolicy.token(
                rawInput: "don't",
                rimePreedit: "don t"
            )?.displayText == "don't"
    }

    private func meanings(
        for word: String,
        dictionary: LocalTranslationDictionary
    ) -> [String] {
        dictionary.suggestions(for: word, limit: 2).filter {
            $0.localizedCaseInsensitiveCompare(word) != .orderedSame
        }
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
        trimCachesIfNeeded()
        spellingCache[word] = recognized
        return recognized
    }

    private func correctionSuggestion(
        for token: EnglishInputToken,
        dictionary _: LocalTranslationDictionary
    ) -> String? {
        let key = token.lookupText
        if let cached = correctionCache[key] {
            return EnglishInputPolicy.applyingCasePattern(
                of: token.displayText,
                to: cached
            )
        }
        guard !correctionMisses.contains(key) else { return nil }

        let guesses = NSSpellChecker.shared.guesses(
            forWordRange: NSRange(
                location: 0,
                length: key.utf16.count
            ),
            in: key,
            language: "en_US",
            inSpellDocumentWithTag: 0
        ) ?? []
        let maximumDistance = max(1, min(2, key.count / 4))
        let correction = guesses.compactMap { value -> String? in
            guard
                let normalized = EnglishInputPolicy.token(
                    rawInput: value,
                    rimePreedit: value
                )?.lookupText,
                !normalized.contains(" "),
                EnglishInputPolicy.editDistance(key, normalized)
                    <= maximumDistance
            else {
                return nil
            }
            return normalized
        }.first
        guard let correction else {
            trimCachesIfNeeded()
            correctionMisses.insert(key)
            return nil
        }
        trimCachesIfNeeded()
        correctionCache[key] = correction
        return EnglishInputPolicy.applyingCasePattern(
            of: token.displayText,
            to: correction
        )
    }

    private func trimCachesIfNeeded() {
        if spellingCache.count >= Self.maximumCacheCount {
            for key in Array(spellingCache.keys)
                .prefix(Self.maximumCacheCount / 4)
            {
                spellingCache.removeValue(forKey: key)
            }
        }
        if correctionCache.count >= Self.maximumCacheCount {
            for key in Array(correctionCache.keys)
                .prefix(Self.maximumCacheCount / 4)
            {
                correctionCache.removeValue(forKey: key)
            }
        }
        if correctionMisses.count >= Self.maximumCacheCount {
            correctionMisses.removeAll(keepingCapacity: true)
        }
    }
}
