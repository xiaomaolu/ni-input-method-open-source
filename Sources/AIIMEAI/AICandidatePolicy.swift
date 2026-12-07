import Foundation

public struct AICandidateFeedbackSnapshot: Sendable, Equatable {
    public let preferredCandidates: [String]
    public let rejectedCandidates: [String]

    public init(
        preferredCandidates: [String] = [],
        rejectedCandidates: [String] = []
    ) {
        self.preferredCandidates = preferredCandidates
        self.rejectedCandidates = rejectedCandidates
    }

    public static let empty = AICandidateFeedbackSnapshot()
}

public struct AICandidateRequestContext: Sendable, Equatable {
    public let pinyin: String
    public let localCandidates: [String]
    public let previousText: String?
    public let feedback: AICandidateFeedbackSnapshot
    public let allowedFuzzyPairs: [String]
    public let allowsInitialAbbreviation: Bool

    public init(
        pinyin: String,
        localCandidates: [String],
        previousText: String? = nil,
        feedback: AICandidateFeedbackSnapshot = .empty,
        allowedFuzzyPairs: [String] = [],
        allowsInitialAbbreviation: Bool = false
    ) {
        self.pinyin = pinyin
        self.localCandidates = localCandidates
        self.previousText = previousText
        self.feedback = feedback
        self.allowedFuzzyPairs = allowedFuzzyPairs
        self.allowsInitialAbbreviation = allowsInitialAbbreviation
    }
}

public struct AICandidateSuggestion: Sendable, Equatable {
    public let text: String
    public let confidence: Double
    public let kind: String?
    public let gloss: String?

    public init(
        text: String,
        confidence: Double,
        kind: String? = nil,
        gloss: String? = nil
    ) {
        self.text = text
        self.confidence = min(max(confidence, 0), 1)
        self.kind = kind
        self.gloss = gloss
    }
}

public enum AICandidateContextPolicy {
    public static let maximumCharacterCount = 40

    public static func previousText(
        in contextBeforeCaret: String,
        maximumCharacterCount: Int = maximumCharacterCount
    ) -> String? {
        let maximum = max(maximumCharacterCount, 1)
        var value = contextBeforeCaret
            .replacingOccurrences(of: "\u{0}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        while let last = value.last, isClosingDelimiter(last) {
            value.removeLast()
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !value.isEmpty else { return nil }

        if let boundary = value.lastIndex(where: isSentenceBoundary) {
            let start = value.index(after: boundary)
            value = String(value[start...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard containsUsefulText(value) else { return nil }
        return String(value.suffix(maximum))
    }

    private static func isSentenceBoundary(_ character: Character) -> Bool {
        "。！？!?；;\n\r".contains(character)
    }

    private static func isClosingDelimiter(_ character: Character) -> Bool {
        "”’\"'）)]】》」』".contains(character)
    }

    private static func containsUsefulText(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (scalar.isASCII && CharacterSet.letters.contains(scalar))
        }
    }
}

public enum AICandidateRankingPolicy {
    public static func rank(
        _ suggestions: [AICandidateSuggestion],
        for context: AICandidateRequestContext,
        excluding excludedCandidates: [String] = [],
        limit: Int
    ) -> [String] {
        rankedSuggestions(
            suggestions,
            for: context,
            excluding: excludedCandidates,
            limit: limit
        ).map(\.text)
    }

    public static func rankedSuggestions(
        _ suggestions: [AICandidateSuggestion],
        for context: AICandidateRequestContext,
        excluding excludedCandidates: [String] = [],
        limit: Int
    ) -> [AICandidateSuggestion] {
        let maximum = max(limit, 0)
        guard maximum > 0 else { return [] }

        let preferredKeys = Set(
            context.feedback.preferredCandidates.map {
                TranslationTextNormalizer.key($0)
            }
        )
        let rejectedKeys = Set(
            context.feedback.rejectedCandidates.map {
                TranslationTextNormalizer.key($0)
            }
        )
        let excludedKeys = Set(
            excludedCandidates.map {
                TranslationTextNormalizer.key($0)
            }
        )
        let localRanks = Dictionary(
            context.localCandidates.enumerated().map {
                (TranslationTextNormalizer.key($0.element), $0.offset)
            },
            uniquingKeysWith: min
        )

        var seen = Set<String>()
        let ranked = suggestions.enumerated().compactMap { index, suggestion -> (
            suggestion: AICandidateSuggestion,
            score: Double,
            originalIndex: Int
        )? in
            let text = suggestion.text.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            let key = TranslationTextNormalizer.key(text)
            guard
                !key.isEmpty,
                !excludedKeys.contains(key),
                seen.insert(key).inserted,
                isPlausible(text, for: context)
            else {
                return nil
            }

            var score = suggestion.confidence * 100 - Double(index * 4)
            if let localRank = localRanks[key] {
                // The local engine is useful evidence, but the AI slot should
                // correct a plausible homophone rather than blindly mirror it.
                score += max(6 - Double(localRank), 2)
            }
            switch suggestion.kind?.lowercased() {
            case "context":
                score += 8
            case "entity":
                score += 10
            case "local":
                score += 2
            case "fuzzy":
                score += 3
            default:
                break
            }
            if preferredKeys.contains(key) {
                score += 70
            }
            if rejectedKeys.contains(key) {
                score -= 90
            }
            let gloss = suggestion.gloss?
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                AICandidateSuggestion(
                    text: text,
                    confidence: suggestion.confidence,
                    kind: suggestion.kind,
                    gloss: CandidateTranslationContent.complete(gloss, source: text)
                ),
                score,
                index
            )
        }
        .sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.originalIndex < $1.originalIndex
        }

        return Array(ranked.prefix(maximum).map(\.suggestion))
    }

    /// Prevents weak or mechanically fabricated results from becoming an
    /// instant answer on subsequent keystrokes. A result already known by the
    /// local engine is safe at a lower threshold; novel results must carry
    /// stronger contextual/entity evidence.
    public static func isCacheWorthy(
        _ suggestion: AICandidateSuggestion,
        for context: AICandidateRequestContext
    ) -> Bool {
        guard isPlausible(suggestion.text, for: context) else { return false }
        let key = TranslationTextNormalizer.key(suggestion.text)
        let localKeys = Set(context.localCandidates.map {
            TranslationTextNormalizer.key($0)
        })
        if localKeys.contains(key) {
            return suggestion.confidence >= 0.55
        }
        if context.feedback.preferredCandidates.contains(where: {
            TranslationTextNormalizer.key($0) == key
        }) {
            return suggestion.confidence >= 0.55
        }
        guard suggestion.confidence >= 0.82 else { return false }
        switch suggestion.kind?.lowercased() {
        case "context", "entity", "fuzzy":
            return true
        default:
            return suggestion.confidence >= 0.94
        }
    }

    public static func isPlausible(
        _ candidate: String,
        for context: AICandidateRequestContext
    ) -> Bool {
        let value = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !value.isEmpty,
            value.count <= 80,
            containsCJK(value),
            value.rangeOfCharacter(from: .newlines) == nil
        else {
            return false
        }

        let hanCount = value.unicodeScalars.filter(isHan).count
        let pinyinLetters = context.pinyin.unicodeScalars.filter {
            $0.isASCII && CharacterSet.letters.contains($0)
        }.count
        let explicitSegments = context.pinyin.split {
            $0 == " " || $0 == "'"
        }.count
        let containsLatin = value.unicodeScalars.contains {
            $0.isASCII && CharacterSet.letters.contains($0)
        }
        // A completed full-pinyin candidate must not silently drop a trailing
        // syllable merely to differ from the first local candidate. Mixed
        // brand names are exempt because one Latin token may represent several
        // spoken syllables (for example an English product name).
        if explicitSegments > 1, !containsLatin {
            guard hanCount >= explicitSegments else { return false }
            let parts = context.pinyin.split { $0 == " " || $0 == "'" }
            // With fully spelled, segmented pinyin, extra Han characters are
            // untyped syllables. Allow one written 儿 per erhua syllable.
            if parts.allSatisfy({ $0.count > 1 || ["a", "o", "e"].contains(String($0)) }) {
                let erhua = min(value.filter { $0 == "儿" }.count,
                                parts.filter { $0.hasSuffix("r") && $0 != "er" }.count)
                guard hanCount <= explicitSegments + erhua else { return false }
            }
        }
        let estimatedSyllables = explicitSegments > 1
            ? explicitSegments
            : max(1, Int(ceil(Double(pinyinLetters) / 2.0)))
        let largestLocalHanCount = context.localCandidates
            .map { $0.unicodeScalars.filter(isHan).count }
            .max() ?? 0
        let maximumHanCount = max(
            estimatedSyllables + 2,
            largestLocalHanCount + 2,
            4
        )
        guard hanCount <= maximumHanCount else { return false }
        return value.count <= maximumHanCount * 2 + 6
    }

    private static func containsCJK(_ value: String) -> Bool {
        value.unicodeScalars.contains(where: isHan)
    }

    private static func isHan(_ scalar: UnicodeScalar) -> Bool {
        (0x3400...0x4DBF).contains(scalar.value)
            || (0x4E00...0x9FFF).contains(scalar.value)
            || (0x20000...0x2FA1F).contains(scalar.value)
    }
}

public enum AICandidateLatencyPolicy {
    /// Short enough to feel attached to typing while still coalescing the
    /// final keystrokes of a pinyin syllable. Stale requests are independently
    /// cancelled by the input session's generation identifier.
    public static let debounceNanoseconds: UInt64 = 90_000_000
}

public enum AICandidateNaturalnessPolicy {
    public static func shouldUse(
        _ suggestion: AICandidateSuggestion,
        for context: AICandidateRequestContext,
        firstLocalCandidateIsEstablished: Bool,
        suggestionIsEstablished: Bool
    ) -> Bool {
        guard AICandidateRankingPolicy.isPlausible(
            suggestion.text,
            for: context
        ) else {
            return false
        }
        let key = TranslationTextNormalizer.key(suggestion.text)
        let localKeys = Set(context.localCandidates.map {
            TranslationTextNormalizer.key($0)
        })
        if localKeys.contains(key) {
            return true
        }
        if context.feedback.preferredCandidates.contains(where: {
            TranslationTextNormalizer.key($0) == key
        }) {
            return true
        }
        guard suggestion.confidence >= 0.5 else { return false }
        guard
            context.previousText == nil,
            firstLocalCandidateIsEstablished,
            !suggestionIsEstablished
        else {
            return true
        }

        // Without sentence context, a known everyday first candidate is much
        // stronger evidence than an unknown two-character homophone. Novel
        // contextual corrections and longer stable entities can still win.
        let hanCount = suggestion.text.unicodeScalars.filter {
            (0x3400...0x4DBF).contains($0.value)
                || (0x4E00...0x9FFF).contains($0.value)
                || (0x20000...0x2FA1F).contains($0.value)
        }.count
        switch suggestion.kind?.lowercased() {
        case "context":
            return suggestion.confidence >= 0.92
        case "entity":
            return suggestion.confidence >= 0.88 && hanCount >= 3
        default:
            return false
        }
    }
}

public enum AITranslationNetworkPurpose: Sendable {
    case automaticEnrichment
    case userInitiated
}

public enum AITranslationNetworkPolicy {
    public static func allowsRemoteRequest(
        aiAllowed: Bool,
        automaticEnrichmentEnabled: Bool,
        purpose: AITranslationNetworkPurpose
    ) -> Bool {
        guard aiAllowed else { return false }
        switch purpose {
        case .automaticEnrichment:
            return automaticEnrichmentEnabled
        case .userInitiated:
            return true
        }
    }
}

public enum AIClientCancellationPolicy {
    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? URLError)?.code == .cancelled
    }
}
