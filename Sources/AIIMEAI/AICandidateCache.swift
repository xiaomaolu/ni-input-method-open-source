import Foundation

/// A small, local cache for completed AI candidate requests.
///
/// InputMethodKit may create a new input-session object when focus moves to a
/// different app. Keeping this cache on disk makes a previously generated
/// candidate available immediately across those session boundaries.
public final class AICandidateCacheStore: @unchecked Sendable {
    private struct Record: Codable {
        let signature: String
        var candidate: String
        var updatedAt: Date
    }

    private let fileURL: URL
    private let maximumRecordCount: Int
    private let maximumAge: TimeInterval
    private let lock = NSLock()
    private var records: [Record]

    public init(
        fileURL: URL,
        maximumRecordCount: Int = 300,
        maximumAge: TimeInterval = 14 * 24 * 60 * 60
    ) {
        self.fileURL = fileURL
        self.maximumRecordCount = max(maximumRecordCount, 1)
        let resolvedMaximumAge = max(maximumAge, 1)
        self.maximumAge = resolvedMaximumAge
        if
            let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode([Record].self, from: data)
        {
            let now = Date()
            records = decoded.filter {
                now.timeIntervalSince($0.updatedAt) <= resolvedMaximumAge
            }
        } else {
            records = []
        }
    }

    public func candidate(
        for signature: String,
        now: Date = Date()
    ) -> String? {
        guard !signature.isEmpty else { return nil }
        lock.lock()
        let match = records
            .filter { $0.signature == signature }
            .max { $0.updatedAt < $1.updatedAt }
        guard let match else {
            lock.unlock()
            return nil
        }
        guard now.timeIntervalSince(match.updatedAt) <= maximumAge else {
            records.removeAll { $0.signature == signature }
            let snapshot = records
            lock.unlock()
            persist(snapshot)
            return nil
        }
        lock.unlock()
        return match.candidate
    }

    public func store(signature: String, candidate: String) {
        let value = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !signature.isEmpty, !value.isEmpty else { return }

        lock.lock()
        if let index = records.firstIndex(where: {
            $0.signature == signature
        }) {
            records[index].candidate = value
            records[index].updatedAt = Date()
        } else {
            records.append(Record(
                signature: signature,
                candidate: value,
                updatedAt: Date()
            ))
        }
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
            // Caching is best effort and must never block candidate delivery.
        }
    }
}
