import Foundation

public struct LocalCandidateMemoryEntry: Identifiable, Sendable, Equatable {
    public let composition: String
    public let candidate: String
    public let selectionCount: Int
    public let lastSelectedAt: Date
    public let isPinned: Bool

    public var id: String {
        let normalizedCandidate = candidate.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil
        ).lowercased()
        return "\(composition)\u{1F}\(normalizedCandidate)"
    }
}

public enum LocalCandidateMemoryError: LocalizedError, Sendable {
    case invalidComposition
    case invalidCandidate
    case invalidImportLine(Int)
    case emptyImport

    public var errorDescription: String? {
        switch self {
        case .invalidComposition:
            "请输入有效拼音或英文编码"
        case .invalidCandidate:
            "词语不能为空、不能超过 80 个字符，也不能包含换行或制表符"
        case let .invalidImportLine(line):
            "第 \(line) 行格式不正确，应至少包含“拼音”和“词语”两列"
        case .emptyImport:
            "文件中没有可导入的个人词条"
        }
    }
}

/// Persistent, local-only learning for candidates that do not originate from
/// Rime (for example AI references, recognized English words and user-created
/// personal entries).
///
/// Automatically learned candidates must be selected repeatedly before they
/// surface. Manually added or imported entries are pinned immediately. Both
/// paths stay behind Rime's first local candidate.
public final class LocalCandidateMemoryStore: @unchecked Sendable {
    private struct Record: Codable, Sendable {
        let composition: String
        let candidateKey: String
        var candidate: String
        var selectionCount: Int
        var lastSelectedAt: Date
        var isPinned: Bool?

        var pinned: Bool { isPinned ?? false }
    }

    public static let defaultPromotionThreshold = 2
    public static let inactivityPenaltyInterval: TimeInterval =
        90 * 24 * 60 * 60

    private let fileURL: URL
    private let maximumRecordCount: Int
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

    public func suggestions(
        for composition: String,
        minimumSelectionCount: Int = defaultPromotionThreshold,
        limit: Int = 2,
        now: Date = Date()
    ) -> [String] {
        let compositionKey = Self.compositionKey(composition)
        let threshold = max(minimumSelectionCount, 1)
        let maximum = max(limit, 0)
        guard !compositionKey.isEmpty, maximum > 0 else { return [] }

        lock.lock()
        let matches = records
            .filter {
                $0.composition == compositionKey
                    && ($0.pinned || $0.selectionCount >= threshold)
            }
            .sorted {
                let leftScore = Self.rankScore(
                    for: $0,
                    threshold: threshold,
                    now: now
                )
                let rightScore = Self.rankScore(
                    for: $1,
                    threshold: threshold,
                    now: now
                )
                if leftScore != rightScore {
                    return leftScore > rightScore
                }
                return $0.lastSelectedAt > $1.lastSelectedAt
            }
        lock.unlock()

        var seen = Set<String>()
        var result: [String] = []
        for record in matches where seen.insert(record.candidateKey).inserted {
            result.append(record.candidate)
            if result.count == maximum { break }
        }
        return result
    }

    public func entries(
        matching query: String = ""
    ) -> [LocalCandidateMemoryEntry] {
        let normalizedQuery = query.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let normalizedCompositionQuery = Self.compositionKey(query)
        lock.lock()
        let snapshot = records
        lock.unlock()

        return snapshot
            .filter { record in
                normalizedQuery.isEmpty
                    || (!normalizedCompositionQuery.isEmpty
                        && record.composition.contains(normalizedCompositionQuery))
                    || record.candidate.localizedCaseInsensitiveContains(
                        normalizedQuery
                    )
            }
            .sorted {
                if $0.pinned != $1.pinned {
                    return $0.pinned && !$1.pinned
                }
                if $0.selectionCount != $1.selectionCount {
                    return $0.selectionCount > $1.selectionCount
                }
                return $0.lastSelectedAt > $1.lastSelectedAt
            }
            .map(Self.entry(from:))
    }

    public func record(
        composition: String,
        candidate: String,
        now: Date = Date()
    ) {
        guard
            let normalized = try? Self.normalizedEntry(
                composition: composition,
                candidate: candidate
            )
        else {
            return
        }

        lock.lock()
        _ = lowerCompetingRecords(
            composition: normalized.composition,
            keepingCandidateKey: normalized.candidateKey
        )
        if let index = records.firstIndex(where: {
            $0.composition == normalized.composition
                && $0.candidateKey == normalized.candidateKey
        }) {
            records[index].candidate = normalized.candidate
            records[index].selectionCount += 1
            records[index].lastSelectedAt = now
        } else {
            records.append(Record(
                composition: normalized.composition,
                candidateKey: normalized.candidateKey,
                candidate: normalized.candidate,
                selectionCount: 1,
                lastSelectedAt: now,
                isPinned: false
            ))
        }
        trimRecordsIfNeeded()
        let snapshot = records
        lock.unlock()

        try? persist(snapshot)
    }

    /// Records that the user chose a different local candidate instead of a
    /// remembered value. Repeated corrections gradually undo stale learning
    /// without ever adding the Rime candidate to this separate memory layer.
    public func noteAlternativeSelection(
        composition: String,
        selectedCandidate: String
    ) {
        let compositionKey = Self.compositionKey(composition)
        let selectedKey = Self.candidateKey(selectedCandidate)
        guard !compositionKey.isEmpty, !selectedKey.isEmpty else { return }

        lock.lock()
        let changed = lowerCompetingRecords(
            composition: compositionKey,
            keepingCandidateKey: selectedKey
        )
        let snapshot = records
        lock.unlock()

        if changed {
            try? persist(snapshot)
        }
    }

    public func addPersonalEntry(
        composition: String,
        candidate: String,
        now: Date = Date()
    ) throws {
        let normalized = try Self.normalizedEntry(
            composition: composition,
            candidate: candidate
        )
        lock.lock()
        if let index = records.firstIndex(where: {
            $0.composition == normalized.composition
                && $0.candidateKey == normalized.candidateKey
        }) {
            records[index].candidate = normalized.candidate
            records[index].selectionCount = max(
                records[index].selectionCount,
                Self.defaultPromotionThreshold
            )
            records[index].lastSelectedAt = now
            records[index].isPinned = true
        } else {
            records.append(Record(
                composition: normalized.composition,
                candidateKey: normalized.candidateKey,
                candidate: normalized.candidate,
                selectionCount: Self.defaultPromotionThreshold,
                lastSelectedAt: now,
                isPinned: true
            ))
        }
        trimRecordsIfNeeded()
        let snapshot = records
        lock.unlock()
        try persist(snapshot)
    }

    @discardableResult
    public func remove(_ entry: LocalCandidateMemoryEntry) -> Bool {
        let candidateKey = Self.candidateKey(entry.candidate)
        lock.lock()
        let previousCount = records.count
        records.removeAll {
            $0.composition == entry.composition
                && $0.candidateKey == candidateKey
        }
        let changed = records.count != previousCount
        let snapshot = records
        lock.unlock()

        if changed {
            try? persist(snapshot)
        }
        return changed
    }

    public func removeLearnedEntries() {
        lock.lock()
        records.removeAll { !$0.pinned }
        let snapshot = records
        lock.unlock()
        if snapshot.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
        } else {
            try? persist(snapshot)
        }
    }

    public func removeAll() {
        lock.lock()
        records = []
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    public func exportTSV() -> String {
        let formatter = ISO8601DateFormatter()
        let values = entries()
        let rows = values.map { entry in
            [
                entry.composition,
                entry.candidate,
                String(entry.selectionCount),
                entry.isPinned ? "是" : "否",
                formatter.string(from: entry.lastSelectedAt),
            ].joined(separator: "\t")
        }
        return ([
            "# Ni输入法个人词库 v1",
            "拼音\t词语\t选择次数\t固定\t最后使用",
        ] + rows).joined(separator: "\n") + "\n"
    }

    @discardableResult
    public func importTSV(_ text: String, now: Date = Date()) throws -> Int {
        let formatter = ISO8601DateFormatter()
        var imported: [Record] = []

        for (offset, rawLine) in text.split(
            whereSeparator: \.isNewline
        ).enumerated() {
            let lineNumber = offset + 1
            let line = String(rawLine)
            if
                line.isEmpty
                    || line.hasPrefix("#")
                    || line.hasPrefix("拼音\t")
            {
                continue
            }
            let fields = line.split(
                separator: "\t",
                omittingEmptySubsequences: false
            )
            guard fields.count >= 2 else {
                throw LocalCandidateMemoryError.invalidImportLine(lineNumber)
            }
            let normalized: (
                composition: String,
                candidateKey: String,
                candidate: String
            )
            do {
                normalized = try Self.normalizedEntry(
                    composition: String(fields[0]),
                    candidate: String(fields[1])
                )
            } catch {
                throw LocalCandidateMemoryError.invalidImportLine(lineNumber)
            }
            let parsedCount = fields.count > 2
                ? Int(fields[2]) ?? Self.defaultPromotionThreshold
                : Self.defaultPromotionThreshold
            let pinned = fields.count > 3
                ? String(fields[3]) != "否"
                : true
            let date = fields.count > 4
                ? formatter.date(from: String(fields[4])) ?? now
                : now
            imported.append(Record(
                composition: normalized.composition,
                candidateKey: normalized.candidateKey,
                candidate: normalized.candidate,
                selectionCount: max(parsedCount, 1),
                lastSelectedAt: date,
                isPinned: pinned
            ))
        }
        guard !imported.isEmpty else {
            throw LocalCandidateMemoryError.emptyImport
        }

        lock.lock()
        for importedRecord in imported {
            if let index = records.firstIndex(where: {
                $0.composition == importedRecord.composition
                    && $0.candidateKey == importedRecord.candidateKey
            }) {
                records[index].candidate = importedRecord.candidate
                records[index].selectionCount = max(
                    records[index].selectionCount,
                    importedRecord.selectionCount
                )
                records[index].lastSelectedAt = max(
                    records[index].lastSelectedAt,
                    importedRecord.lastSelectedAt
                )
                records[index].isPinned =
                    records[index].pinned || importedRecord.pinned
            } else {
                records.append(importedRecord)
            }
        }
        trimRecordsIfNeeded()
        let snapshot = records
        lock.unlock()
        try persist(snapshot)
        return imported.count
    }

    private func lowerCompetingRecords(
        composition: String,
        keepingCandidateKey: String
    ) -> Bool {
        var changed = false
        for index in records.indices
        where records[index].composition == composition
            && records[index].candidateKey != keepingCandidateKey
            && !records[index].pinned
            && records[index].selectionCount > 1
        {
            records[index].selectionCount -= 1
            changed = true
        }
        return changed
    }

    private func trimRecordsIfNeeded() {
        guard records.count > maximumRecordCount else { return }
        records = Array(
            records.sorted {
                if $0.pinned != $1.pinned {
                    return $0.pinned && !$1.pinned
                }
                if $0.selectionCount != $1.selectionCount {
                    return $0.selectionCount > $1.selectionCount
                }
                return $0.lastSelectedAt > $1.lastSelectedAt
            }
            .prefix(maximumRecordCount)
        )
    }

    private func persist(_ snapshot: [Record]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
    }

    private static func normalizedEntry(
        composition: String,
        candidate: String
    ) throws -> (
        composition: String,
        candidateKey: String,
        candidate: String
    ) {
        let composition = compositionKey(composition)
        guard !composition.isEmpty, composition.count <= 120 else {
            throw LocalCandidateMemoryError.invalidComposition
        }
        let candidate = candidate.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let candidateKey = candidateKey(candidate)
        guard
            !candidateKey.isEmpty,
            candidate.count <= 80,
            !candidate.contains("\t"),
            candidate.rangeOfCharacter(from: .newlines) == nil
        else {
            throw LocalCandidateMemoryError.invalidCandidate
        }
        return (composition, candidateKey, candidate)
    }

    private static func entry(from record: Record) -> LocalCandidateMemoryEntry {
        LocalCandidateMemoryEntry(
            composition: record.composition,
            candidate: record.candidate,
            selectionCount: record.selectionCount,
            lastSelectedAt: record.lastSelectedAt,
            isPinned: record.pinned
        )
    }

    private static func rankScore(
        for record: Record,
        threshold: Int,
        now: Date
    ) -> Int {
        if record.pinned { return Int.max }
        let inactiveDuration = max(
            now.timeIntervalSince(record.lastSelectedAt),
            0
        )
        let penalty = Int(inactiveDuration / inactivityPenaltyInterval)
        return max(threshold, record.selectionCount - penalty)
    }

    private static func compositionKey(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(
                options: [
                    .caseInsensitive,
                    .diacriticInsensitive,
                    .widthInsensitive,
                ],
                locale: nil
            )
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private static func candidateKey(_ value: String) -> String {
        TranslationTextNormalizer.key(
            value.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
