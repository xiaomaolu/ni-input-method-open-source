import Foundation

public struct LocalTranslationEntry: Codable, Sendable, Equatable {
    public let source: String
    public let targets: [String]

    public init(source: String, targets: [String]) {
        self.source = source
        self.targets = targets
    }
}

public struct LocalTranslationDictionary: Sendable {
    private let values: [String: [String]]
    private let forwardGlossary: [String: String]
    private let reverseGlossary: [String: String]
    private let englishWords: Set<String>

    public init(entries: [LocalTranslationEntry]) {
        var result: [String: [String]] = [:]
        for entry in entries {
            let source = TranslationTextNormalizer.key(entry.source)
            guard !source.isEmpty else { continue }
            for targetValue in entry.targets {
                let target = targetValue.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                guard !target.isEmpty else { continue }
                Self.append(target, to: source, in: &result)
                Self.append(
                    entry.source.trimmingCharacters(in: .whitespacesAndNewlines),
                    to: TranslationTextNormalizer.key(target),
                    in: &result
                )
            }
        }
        values = result
        forwardGlossary = [:]
        reverseGlossary = [:]
        englishWords = Set(
            entries.flatMap(\.targets).flatMap(Self.englishTokens)
        )
    }

    public init(
        data: Data,
        forwardGlossaryData: Data? = nil
    ) throws {
        let entries = try JSONDecoder().decode(
            [LocalTranslationEntry].self,
            from: data
        )
        var result: [String: [String]] = [:]
        for entry in entries {
            let source = TranslationTextNormalizer.key(entry.source)
            guard !source.isEmpty else { continue }
            for targetValue in entry.targets {
                let target = targetValue.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                guard !target.isEmpty else { continue }
                Self.append(target, to: source, in: &result)
                Self.append(
                    entry.source.trimmingCharacters(in: .whitespacesAndNewlines),
                    to: TranslationTextNormalizer.key(target),
                    in: &result
                )
            }
        }
        values = result
        let glossary = try forwardGlossaryData.map(Self.decodeGlossary)
        forwardGlossary = glossary?.forward ?? [:]
        reverseGlossary = glossary?.reverse ?? [:]
        englishWords = Set(
            entries.flatMap(\.targets).flatMap(Self.englishTokens)
        ).union(glossary?.englishWords ?? [])
    }

    public init(
        contentsOf url: URL,
        forwardGlossaryURL: URL? = nil
    ) throws {
        try self.init(
            data: Data(contentsOf: url),
            forwardGlossaryData: try forwardGlossaryURL.map {
                try Data(contentsOf: $0)
            }
        )
    }

    public func suggestions(for text: String, limit: Int = 2) -> [String] {
        let key = TranslationTextNormalizer.key(text)
        let maximum = max(limit, 0)
        guard !key.isEmpty, maximum > 0 else { return [] }
        var result = curatedSuggestions(for: text, limit: maximum)
        if
            result.count < maximum,
            let fallback = fallbackSuggestions(for: text, limit: 1).first,
            !result.contains(fallback)
        {
            result.append(fallback)
        }
        return result
    }

    public func curatedSuggestions(
        for text: String,
        limit: Int = 2
    ) -> [String] {
        let maximum = max(limit, 0)
        guard maximum > 0 else { return [] }
        let key = TranslationTextNormalizer.key(text)
        var result = Array((values[key] ?? []).prefix(maximum))
        if result.isEmpty, let reverse = reverseGlossary[key] {
            result.append(reverse)
        }
        return result
    }

    public func containsEnglishWord(_ text: String) -> Bool {
        englishWords.contains(TranslationTextNormalizer.key(text))
    }

    public func fallbackSuggestions(
        for text: String,
        limit: Int = 1
    ) -> [String] {
        let maximum = max(limit, 0)
        guard
            maximum > 0,
            let value = forwardGlossary[TranslationTextNormalizer.key(text)]
        else {
            return []
        }
        return [value]
    }

    private static func append(
        _ value: String,
        to key: String,
        in values: inout [String: [String]]
    ) {
        guard !key.isEmpty else { return }
        var candidates = values[key] ?? []
        guard !candidates.contains(value) else { return }
        candidates.append(value)
        values[key] = candidates
    }

    private static func decodeGlossary(
        _ data: Data
    ) throws -> (
        forward: [String: String],
        reverse: [String: String],
        englishWords: Set<String>
    ) {
        guard let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        var forward: [String: String] = [:]
        var reverse: [String: String] = [:]
        var englishWords = Set<String>()
        for line in text.components(separatedBy: .newlines) {
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let fields = line.split(
                separator: "\t",
                maxSplits: 1,
                omittingEmptySubsequences: false
            )
            guard fields.count == 2 else { continue }
            let key = TranslationTextNormalizer.key(String(fields[0]))
            let gloss = fields[1].trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard !key.isEmpty, !gloss.isEmpty else {
                continue
            }
            if forward[key] == nil {
                forward[key] = gloss
            }
            for token in englishTokens(gloss) {
                englishWords.insert(token)
            }
            for sense in gloss.components(separatedBy: " · ") {
                let value = sense.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                guard isPlainEnglishGloss(value) else { continue }
                let reverseKey = TranslationTextNormalizer.key(value)
                if reverse[reverseKey] == nil {
                    reverse[reverseKey] = String(fields[0])
                }
            }
        }
        return (forward, reverse, englishWords)
    }

    private static func englishTokens(_ value: String) -> [String] {
        value.lowercased().split { character in
            !character.isASCII || (!character.isLetter && character != "'" && character != "-")
        }.compactMap { token in
            let word = String(token).trimmingCharacters(in: CharacterSet(
                charactersIn: "'-"
            ))
            return word.count >= 3 ? word : nil
        }
    }

    private static func isPlainEnglishGloss(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 48 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (
                CharacterSet.letters.contains(scalar)
                    || CharacterSet.whitespaces.contains(scalar)
                    || "'-".unicodeScalars.contains(scalar)
            )
        }
    }
}

public final class TranslationMemoryStore: @unchecked Sendable {
    private struct Record: Codable, Sendable {
        let source: String
        let target: String
        var selectionCount: Int
        var lastSelectedAt: Date
    }

    private let fileURL: URL
    private let maximumRecordCount: Int
    private let lock = NSLock()
    private var records: [Record]

    public init(fileURL: URL, maximumRecordCount: Int = 300) {
        self.fileURL = fileURL
        self.maximumRecordCount = max(maximumRecordCount, 10)
        if
            let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode([Record].self, from: data)
        {
            records = decoded
        } else {
            records = []
        }
    }

    public func suggestions(for text: String, limit: Int = 2) -> [String] {
        let key = TranslationTextNormalizer.key(text)
        let maximum = max(limit, 0)
        guard !key.isEmpty, maximum > 0 else { return [] }

        lock.lock()
        let matches = records
            .filter { $0.source == key }
            .sorted {
                if $0.selectionCount != $1.selectionCount {
                    return $0.selectionCount > $1.selectionCount
                }
                return $0.lastSelectedAt > $1.lastSelectedAt
            }
            .map(\.target)
        lock.unlock()
        return Array(matches.prefix(maximum))
    }

    public func record(source: String, translation: String) {
        let sourceKey = TranslationTextNormalizer.key(source)
        let target = translation.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let targetKey = TranslationTextNormalizer.key(target)
        guard
            !sourceKey.isEmpty,
            !target.isEmpty,
            sourceKey != targetKey
        else {
            return
        }

        lock.lock()
        update(source: sourceKey, target: target)
        update(
            source: targetKey,
            target: source.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if records.count > maximumRecordCount {
            records = Array(
                records.sorted {
                    if $0.selectionCount != $1.selectionCount {
                        return $0.selectionCount > $1.selectionCount
                    }
                    return $0.lastSelectedAt > $1.lastSelectedAt
                }
                .prefix(maximumRecordCount)
            )
        }
        let snapshot = records
        lock.unlock()

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Translation memory is a best-effort local optimization. A
            // filesystem failure must never block normal input.
        }
    }

    public func removeAll() {
        lock.lock()
        records = []
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func update(source: String, target: String) {
        if let index = records.firstIndex(where: {
            $0.source == source && $0.target == target
        }) {
            records[index].selectionCount += 1
            records[index].lastSelectedAt = Date()
        } else {
            records.append(Record(
                source: source,
                target: target,
                selectionCount: 1,
                lastSelectedAt: Date()
            ))
        }
    }
}

/// Persistent cache for translations obtained automatically from system or
/// remote services. Unlike TranslationMemoryStore, cache hits do not carry a
/// user-selection score and therefore cannot distort candidate learning.
public final class TranslationCacheStore: @unchecked Sendable {
    private struct Record: Codable, Sendable {
        let source: String
        let target: String
        var updatedAt: Date
        // Legacy records may contain clipped UI summaries. Retain them on
        // disk, but never return them as complete, insertable translations.
        var contentVersion: Int?
        var scope: String?
    }

    private let fileURL: URL
    private let maximumRecordCount: Int
    private let persistenceLock = NSLock()
    private let lock = NSLock()
    private var records: [Record]

    public init(fileURL: URL, maximumRecordCount: Int = 2_000) {
        self.fileURL = fileURL
        self.maximumRecordCount = max(maximumRecordCount, 50)
        if
            let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode([Record].self, from: data)
        {
            records = decoded
        } else {
            records = []
        }
    }

    public func suggestions(for text: String, limit: Int = 2, scope: String? = nil) -> [String] {
        let key = TranslationTextNormalizer.key(text)
        let maximum = max(limit, 0)
        guard !key.isEmpty, maximum > 0 else { return [] }

        lock.lock()
        let matches = records
            .filter { $0.source == key && $0.contentVersion == 2 && $0.scope == scope }
            .sorted { $0.updatedAt > $1.updatedAt }
            .map(\.target)
        lock.unlock()
        return Array(matches.prefix(maximum))
    }

    public func store(source: String, translation: String, scope: String? = nil) {
        let sourceText = source.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard let targetText = CandidateTranslationContent.complete(translation, source: sourceText) else { return }
        let sourceKey = TranslationTextNormalizer.key(sourceText)
        let targetKey = TranslationTextNormalizer.key(targetText)
        guard
            !sourceKey.isEmpty,
            !targetKey.isEmpty,
            sourceKey != targetKey
        else {
            return
        }

        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        lock.lock()
        update(source: sourceKey, target: targetText, scope: scope)
        // A generated translation is directional. Preserve reverse lookup only
        // for older callers that explicitly use the unscoped dictionary cache.
        if scope == nil { update(source: targetKey, target: sourceText, scope: nil) }
        if records.count > maximumRecordCount {
            records = Array(
                records.sorted { $0.updatedAt > $1.updatedAt }
                    .prefix(maximumRecordCount)
            )
        }
        let snapshot = records
        lock.unlock()
        persist(snapshot)
    }

    public func removeAll() {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        lock.lock()
        records = []
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func update(source: String, target: String, scope: String?) {
        if let index = records.firstIndex(where: {
            $0.source == source && $0.target == target && $0.scope == scope
        }) {
            records[index].updatedAt = Date()
            records[index].contentVersion = 2
        } else {
            records.append(Record(
                source: source,
                target: target,
                updatedAt: Date(),
                contentVersion: 2,
                scope: scope
            ))
        }
    }

    private func persist(_ snapshot: [Record]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Cache persistence is best effort and must never block input.
        }
    }
}

/// Short-lived negative cache for automatic network enrichment. A provider
/// timeout or an omitted item should not trigger another request on every
/// keystroke, while a later retry must still remain possible.
public final class TranslationFailureCache: @unchecked Sendable {
    private let timeToLive: TimeInterval
    private let lock = NSLock()
    private var failures: [String: Date] = [:]

    public init(timeToLive: TimeInterval = 3) {
        self.timeToLive = max(timeToLive, 1)
    }

    /// At most one unattended retry per composition. Wait for all failed words
    /// to leave cooldown so a partial response can be recovered in one request.
    public func automaticRetryDelay(
        for texts: [String], attempt: Int, now: Date = Date()
    ) -> TimeInterval? {
        guard attempt == 0 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let delays = texts.compactMap { text -> TimeInterval? in
            guard let failedAt = failures[TranslationTextNormalizer.key(text)] else { return nil }
            return max(0.1, timeToLive - now.timeIntervalSince(failedAt))
        }
        return delays.max()
    }

    public func reset() {
        lock.lock()
        failures.removeAll()
        lock.unlock()
    }

    public func shouldRetry(_ text: String, now: Date = Date()) -> Bool {
        let key = TranslationTextNormalizer.key(text)
        guard !key.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard let failedAt = failures[key] else { return true }
        if now.timeIntervalSince(failedAt) >= timeToLive {
            failures.removeValue(forKey: key)
            return true
        }
        return false
    }

    public func recordFailure(_ text: String, now: Date = Date()) {
        let key = TranslationTextNormalizer.key(text)
        guard !key.isEmpty else { return }
        lock.lock()
        failures[key] = now
        lock.unlock()
    }

    public func recordSuccess(_ text: String) {
        let key = TranslationTextNormalizer.key(text)
        guard !key.isEmpty else { return }
        lock.lock()
        failures.removeValue(forKey: key)
        lock.unlock()
    }
}

public struct AIGeneratedCandidate: Sendable, Equatable {
    public let text: String
    public let badge: String

    public init(text: String, badge: String) {
        self.text = text
        self.badge = badge
    }
}

enum TranslationTextNormalizer {
    static func key(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
    }
}
