import Foundation

/// Persistent, local-only learning for candidates that do not originate from
/// Rime (for example AI references and recognized English words).
///
/// A candidate must be selected repeatedly before it is surfaced. This avoids
/// turning a single accidental AI choice into a permanent offline suggestion.
public final class LocalCandidateMemoryStore: @unchecked Sendable {
    private struct Record: Codable, Sendable {
        let composition: String
        let candidateKey: String
        var candidate: String
        var selectionCount: Int
        var lastSelectedAt: Date
    }

    public static let defaultPromotionThreshold = 2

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
        limit: Int = 2
    ) -> [String] {
        let compositionKey = Self.compositionKey(composition)
        let threshold = max(minimumSelectionCount, 1)
        let maximum = max(limit, 0)
        guard !compositionKey.isEmpty, maximum > 0 else { return [] }

        lock.lock()
        let matches = records
            .filter {
                $0.composition == compositionKey
                    && $0.selectionCount >= threshold
            }
            .sorted {
                if $0.selectionCount != $1.selectionCount {
                    return $0.selectionCount > $1.selectionCount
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

    public func record(
        composition: String,
        candidate: String,
        now: Date = Date()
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
            records[index].selectionCount += 1
            records[index].lastSelectedAt = now
        } else {
            records.append(Record(
                composition: compositionKey,
                candidateKey: candidateKey,
                candidate: candidateText,
                selectionCount: 1,
                lastSelectedAt: now
            ))
        }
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

        persist(snapshot)
    }

    public func removeAll() {
        lock.lock()
        records = []
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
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
            // Candidate memory is a best-effort local optimization. A disk
            // failure must never prevent the selected text from being sent.
        }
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
