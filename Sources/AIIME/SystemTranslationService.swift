import Foundation
@preconcurrency import Translation

enum SystemTranslationService {
    @available(macOS 26.0, *)
    private static let chineseToEnglishRuntime = InstalledTranslationRuntime(
        sourceIdentifier: "zh-Hans",
        targetIdentifier: "en"
    )
    @available(macOS 26.0, *)
    private static let englishToChineseRuntime = InstalledTranslationRuntime(
        sourceIdentifier: "en",
        targetIdentifier: "zh-Hans"
    )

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

        let runtime = containsCJK(value)
            ? chineseToEnglishRuntime
            : englishToChineseRuntime
        guard let target = await runtime.translate(value) else { return nil }
        return normalized(target, excluding: value)
    }

    static func prepareInstalledLanguages() async {
        guard #available(macOS 26.0, *) else { return }
        async let chineseToEnglish: Void = chineseToEnglishRuntime.prepare()
        async let englishToChinese: Void = englishToChineseRuntime.prepare()
        _ = await (chineseToEnglish, englishToChinese)
    }

    static func invalidateInstalledLanguageCache() async {
        guard #available(macOS 26.0, *) else { return }
        await chineseToEnglishRuntime.invalidate()
        await englishToChineseRuntime.invalidate()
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
        let runtime = sourceIsCJK
            ? chineseToEnglishRuntime
            : englishToChineseRuntime
        let responses = await runtime.translate(values)
        for response in responses {
            guard !Task.isCancelled else { return }
            guard let translation = normalized(
                response.target,
                excluding: response.source
            ) else {
                continue
            }
            await onTranslation(response.source, translation)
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

@available(macOS 26.0, *)
private actor InstalledTranslationRuntime {
    private let source: Locale.Language
    private let target: Locale.Language
    private var cachedStatus: LanguageAvailability.Status?
    private var session: TranslationSession?
    private var isPrepared = false
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(sourceIdentifier: String, targetIdentifier: String) {
        source = Locale.Language(identifier: sourceIdentifier)
        target = Locale.Language(identifier: targetIdentifier)
    }

    func prepare() async {
        await acquire()
        defer { release() }
        guard !Task.isCancelled, !isPrepared else { return }
        guard let session = await readySession() else { return }
        do {
            try await session.prepareTranslation()
            isPrepared = true
        } catch {
            return
        }
    }

    func translate(_ value: String) async -> String? {
        await acquire()
        defer { release() }
        guard !Task.isCancelled else { return nil }
        guard let session = await readySession() else { return nil }
        do {
            let response = try await session.translate(value)
            isPrepared = true
            return response.targetText
        } catch {
            return nil
        }
    }

    func translate(
        _ values: [String]
    ) async -> [(source: String, target: String)] {
        await acquire()
        defer { release() }
        guard !Task.isCancelled, !values.isEmpty else { return [] }
        guard let session = await readySession() else { return [] }
        let requests = values.map {
            TranslationSession.Request(
                sourceText: $0,
                clientIdentifier: $0
            )
        }
        do {
            var result: [(source: String, target: String)] = []
            for try await response in session.translate(batch: requests) {
                try Task.checkCancellation()
                result.append((response.sourceText, response.targetText))
            }
            isPrepared = true
            return result
        } catch {
            return []
        }
    }

    func invalidate() {
        cachedStatus = nil
        session = nil
        isPrepared = false
    }

    private func readySession() async -> TranslationSession? {
        if let session { return session }
        let status: LanguageAvailability.Status
        if let cachedStatus {
            status = cachedStatus
        } else if #available(macOS 26.4, *) {
            let availability = LanguageAvailability(
                preferredStrategy: .lowLatency
            )
            status = await availability.status(from: source, to: target)
            cachedStatus = status
        } else {
            let availability = LanguageAvailability()
            status = await availability.status(from: source, to: target)
            cachedStatus = status
        }
        guard status == .installed else { return nil }

        let value: TranslationSession
        if #available(macOS 26.4, *) {
            value = TranslationSession(
                installedSource: source,
                target: target,
                preferredStrategy: .lowLatency
            )
        } else {
            value = TranslationSession(installedSource: source, target: target)
        }
        session = value
        return value
    }

    private func acquire() async {
        if !isBusy {
            isBusy = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func release() {
        guard !waiters.isEmpty else {
            isBusy = false
            return
        }
        waiters.removeFirst().resume()
    }
}
