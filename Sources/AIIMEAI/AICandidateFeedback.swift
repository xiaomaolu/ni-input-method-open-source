import Foundation

/// Local-only feedback for AI candidates. It stores only the normalized pinyin
/// and offered candidate text; document context is never persisted.
public final class AICandidateFeedbackStore: @unchecked Sendable {
    private struct Record: Codable, Sendable {
        let composition: String
        let candidateKey: String
        var candidate: String
        var selectedCount: Int
        var rejectedCount: Int
        var updatedAt: Date
    }

    private let fileURL: URL
    private let maximumRecordCount: Int
    private let lock = NSLock()
    private var records: [Record]

    public init(fileURL: URL, maximumRecordCount: Int = 500) {
        self.fileURL = fileURL
        self.maximumRecordCount = max(maximumRecordCount, 20)
        if
            let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode([Record].self, from: data)
        {
            records = decoded
        } else {
            records = []
        }
    }

    public func snapshot(
        for composition: String,
        limit: Int = 4
    ) -> AICandidateFeedbackSnapshot {
        let compositionKey = Self.compositionKey(composition)
        let maximum = max(limit, 0)
        guard !compositionKey.isEmpty, maximum > 0 else { return .empty }

        lock.lock()
        let matches = records.filter { $0.composition == compositionKey }
        lock.unlock()

        let preferred = matches
            .filter { $0.selectedCount > $0.rejectedCount }
            .sorted {
                let left = $0.selectedCount - $0.rejectedCount
                let right = $1.selectedCount - $1.rejectedCount
                return left == right
                    ? $0.updatedAt > $1.updatedAt
                    : left > right
            }
            .prefix(maximum)
            .map(\.candidate)
        let rejected = matches
            .filter { $0.rejectedCount > $0.selectedCount }
            .sorted {
                let left = $0.rejectedCount - $0.selectedCount
                let right = $1.rejectedCount - $1.selectedCount
                return left == right
                    ? $0.updatedAt > $1.updatedAt
                    : left > right
            }
            .prefix(maximum)
            .map(\.candidate)
        return AICandidateFeedbackSnapshot(
            preferredCandidates: preferred,
            rejectedCandidates: rejected
        )
    }

    public func recordSelection(
        composition: String,
        candidate: String,
        now: Date = Date()
    ) {
        mutate(
            composition: composition,
            candidate: candidate,
            now: now,
            selectedDelta: 1,
            rejectedDelta: 0
        )
    }

    public func recordRejections(
        composition: String,
        candidates: [String],
        now: Date = Date()
    ) {
        var seen = Set<String>()
        for candidate in candidates {
            let key = TranslationTextNormalizer.key(candidate)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            mutate(
                composition: composition,
                candidate: candidate,
                now: now,
                selectedDelta: 0,
                rejectedDelta: 1
            )
        }
    }

    public func removeAll() {
        lock.lock()
        records = []
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func mutate(
        composition: String,
        candidate: String,
        now: Date,
        selectedDelta: Int,
        rejectedDelta: Int
    ) {
        let compositionKey = Self.compositionKey(composition)
        let candidateText = candidate.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let candidateKey = TranslationTextNormalizer.key(candidateText)
        guard
            !compositionKey.isEmpty,
            !candidateKey.isEmpty,
            candidateText.count <= 80
        else {
            return
        }

        lock.lock()
        if let index = records.firstIndex(where: {
            $0.composition == compositionKey
                && $0.candidateKey == candidateKey
        }) {
            records[index].candidate = candidateText
            records[index].selectedCount += selectedDelta
            records[index].rejectedCount += rejectedDelta
            records[index].updatedAt = now
        } else {
            records.append(Record(
                composition: compositionKey,
                candidateKey: candidateKey,
                candidate: candidateText,
                selectedCount: selectedDelta,
                rejectedCount: rejectedDelta,
                updatedAt: now
            ))
        }
        trimIfNeeded()
        let snapshot = records
        lock.unlock()
        try? persist(snapshot)
    }

    private func trimIfNeeded() {
        guard records.count > maximumRecordCount else { return }
        records = Array(
            records.sorted { $0.updatedAt > $1.updatedAt }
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
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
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
}
