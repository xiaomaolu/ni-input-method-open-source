import Foundation
import Translation

enum SystemTranslationService {
    static var isAvailable: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    static func translateInstalledLanguage(
        _ text: String
    ) async -> String? {
        guard #available(macOS 26.0, *) else {
            return nil
        }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        let containsCJK = value.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }
        let source = Locale.Language(
            identifier: containsCJK ? "zh-Hans" : "en"
        )
        let target = Locale.Language(
            identifier: containsCJK ? "en" : "zh-Hans"
        )

        do {
            if #available(macOS 26.4, *) {
                let availability = LanguageAvailability(
                    preferredStrategy: .lowLatency
                )
                guard await availability.status(
                    from: source,
                    to: target
                ) == .installed else {
                    return nil
                }
                let session = TranslationSession(
                    installedSource: source,
                    target: target,
                    preferredStrategy: .lowLatency
                )
                return normalized(
                    try await session.translate(value).targetText,
                    excluding: value
                )
            }

            let availability = LanguageAvailability()
            guard await availability.status(
                from: source,
                to: target
            ) == .installed else {
                return nil
            }
            let session = TranslationSession(
                installedSource: source,
                target: target
            )
            return normalized(
                try await session.translate(value).targetText,
                excluding: value
            )
        } catch {
            return nil
        }
    }

    static func translateInstalledLanguages(
        _ texts: [String],
        onTranslation: @escaping @Sendable (String, String) async -> Void
    ) async {
        guard #available(macOS 26.0, *) else { return }
        var seen = Set<String>()
        let values = texts.compactMap { text -> String? in
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, seen.insert(value).inserted else {
                return nil
            }
            return value
        }
        guard !values.isEmpty else { return }

        let chineseValues = values.filter(containsCJK)
        let englishValues = values.filter { !containsCJK($0) }
        await translateInstalledLanguageGroup(
            chineseValues,
            sourceIsCJK: true,
            onTranslation: onTranslation
        )
        guard !Task.isCancelled else { return }
        await translateInstalledLanguageGroup(
            englishValues,
            sourceIsCJK: false,
            onTranslation: onTranslation
        )
    }

    private static func translateInstalledLanguageGroup(
        _ values: [String],
        sourceIsCJK: Bool,
        onTranslation: @escaping @Sendable (String, String) async -> Void
    ) async {
        guard #available(macOS 26.0, *), !values.isEmpty else { return }
        let source = Locale.Language(
            identifier: sourceIsCJK ? "zh-Hans" : "en"
        )
        let target = Locale.Language(
            identifier: sourceIsCJK ? "en" : "zh-Hans"
        )

        do {
            let session: TranslationSession
            if #available(macOS 26.4, *) {
                let availability = LanguageAvailability(
                    preferredStrategy: .lowLatency
                )
                guard await availability.status(
                    from: source,
                    to: target
                ) == .installed else {
                    return
                }
                session = TranslationSession(
                    installedSource: source,
                    target: target,
                    preferredStrategy: .lowLatency
                )
            } else {
                let availability = LanguageAvailability()
                guard await availability.status(
                    from: source,
                    to: target
                ) == .installed else {
                    return
                }
                session = TranslationSession(
                    installedSource: source,
                    target: target
                )
            }

            let requests = values.map {
                TranslationSession.Request(
                    sourceText: $0,
                    clientIdentifier: $0
                )
            }
            for try await response in session.translate(batch: requests) {
                try Task.checkCancellation()
                guard let translation = normalized(
                    response.targetText,
                    excluding: response.sourceText
                ) else {
                    continue
                }
                await onTranslation(response.sourceText, translation)
            }
        } catch is CancellationError {
            return
        } catch {
            return
        }
    }

    private static func normalized(
        _ translation: String,
        excluding source: String
    ) -> String? {
        let value = translation.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard
            !value.isEmpty,
            value.caseInsensitiveCompare(source) != .orderedSame
        else {
            return nil
        }
        return String(value.prefix(160))
    }

    private static func containsCJK(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }
    }
}
