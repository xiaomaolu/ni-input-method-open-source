import Foundation

/// Keyboard callbacks read memory only. A missing entry schedules a background
/// noninteractive read; generation IDs discard in-flight reads after edits.
public final class AICredentialCache: @unchecked Sendable {
  private struct Entry {
    let generation: UUID
    var value: String?
    var retryAfter: Date?
  }
  private let lock = NSLock()
  private var entries: [UUID: Entry] = [:]
  private let loader: @Sendable (UUID) -> String?
  private let didLoad: @Sendable () -> Void
  private let queue = DispatchQueue(label: "com.bluuemp.ni.credentials", qos: .utility)

  public init(loader: @escaping @Sendable (UUID) -> String?,
              didLoad: @escaping @Sendable () -> Void = {}) {
    self.loader = loader; self.didLoad = didLoad
  }

  public func value(for id: UUID) -> String? {
    lock.lock()
    if let entry = entries[id] {
      if let value = entry.value { lock.unlock(); return value }
      if entry.retryAfter == nil || entry.retryAfter! > Date() { lock.unlock(); return nil }
    }
    let generation = UUID()
    entries[id] = Entry(generation: generation)
    lock.unlock()
    queue.async { [self] in
      let value = loader(id)
      lock.lock()
      guard entries[id]?.generation == generation else { lock.unlock(); return }
      entries[id]?.value = value
      entries[id]?.retryAfter = value == nil ? Date().addingTimeInterval(5) : nil
      lock.unlock()
      // A failed read must not create a notification/retry loop.
      if value != nil { didLoad() }
    }
    return nil
  }

  public func store(_ value: String, for id: UUID) {
    lock.lock(); defer { lock.unlock() }
    entries[id] = Entry(generation: UUID(), value: value)
  }

  /// Manual AI requests may wait briefly for a cold cache, without blocking
  /// the input callback. Cancellation never delivers a stale request.
  public func valueWhenReady(for id: UUID, timeout: TimeInterval = 1) async throws -> String? {
    let deadline = ProcessInfo.processInfo.systemUptime + max(0, min(timeout, 2))
    repeat {
      try Task.checkCancellation()
      if let value = value(for: id) { return value }
      if ProcessInfo.processInfo.systemUptime >= deadline { return nil }
      try await Task.sleep(for: .milliseconds(20))
    } while true
  }

  public func invalidateAll() {
    lock.lock(); defer { lock.unlock() }
    entries.removeAll()
  }
}
