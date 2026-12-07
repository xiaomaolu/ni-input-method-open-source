import Foundation

/// Produces a compact candidate-window annotation without altering the full
/// translation kept in memory or the persistent cache.
public enum TranslationDisplayFormatter {
    public static func summary(
        _ value: String?,
        source: String? = nil,
        maximumMeanings: Int = 1,
        maximumCharacters: Int = 32
    ) -> String? {
        guard let value else { return nil }
        let meaningLimit = max(maximumMeanings, 1)
        let characterLimit = max(maximumCharacters, 8)
        if let source, CandidateTranslationPolicy.requiresWholePhrase(source),
           !value.contains(" · ") {
            let sentence = value.replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return sentence.isEmpty ? nil : truncated(sentence, limit: characterLimit)
        }
        let pieces = rankedPieces(from: value)
        guard !pieces.isEmpty else { return nil }

        var selected: [String] = []
        for piece in pieces where selected.count < meaningLimit {
            let candidate = (selected + [piece]).joined(separator: " · ")
            if candidate.count > characterLimit {
                if selected.isEmpty {
                    selected.append(truncated(piece, limit: characterLimit))
                }
                break
            }
            selected.append(piece)
        }
        let result = selected.joined(separator: " · ")
        return result.isEmpty ? nil : result
    }

    private static func rankedPieces(from value: String) -> [String] {
        var pieces = [value.replacingOccurrences(of: "\n", with: " · ")]
        for separator in [" · ", "；", ";", " | "] {
            pieces = pieces.flatMap { piece in
                piece.components(separatedBy: separator)
            }
        }

        var seen = Set<String>()
        let unique = pieces.enumerated().compactMap { index, raw -> Piece? in
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = text.folding(
                options: [.caseInsensitive, .widthInsensitive],
                locale: nil
            )
            guard !text.isEmpty, seen.insert(key).inserted else { return nil }
            return Piece(text: text, index: index, penalty: metadataPenalty(text))
        }
        return unique.sorted {
            if $0.penalty != $1.penalty { return $0.penalty < $1.penalty }
            return $0.index < $1.index
        }.map(\.text)
    }

    private static func metadataPenalty(_ value: String) -> Int {
        let text = value.lowercased()
        if text.hasPrefix("surname ") { return 100 }
        if text.contains("variant of") || text.contains("old form") {
            return 90
        }
        if text.contains("taiwan pr.") || text.contains("see also") {
            return 80
        }
        if text.contains("archaic") || text.contains("dialect") {
            return 70
        }
        if text.hasPrefix("abbr.") || text.hasPrefix("classifier") {
            return 50
        }
        return 0
    }

    private static func truncated(_ value: String, limit: Int) -> String {
        guard value.count > limit else { return value }
        let prefix = String(value.prefix(max(limit - 1, 1)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix + "…"
    }

    private struct Piece {
        let text: String
        let index: Int
        let penalty: Int
    }
}
