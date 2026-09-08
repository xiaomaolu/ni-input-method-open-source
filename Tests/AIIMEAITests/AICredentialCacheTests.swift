import Foundation
import Testing
@testable import AIIMEAI

private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<100 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(10))
  }
  return false
}

@Test func credentialsDoNotBlockCallerAndStayBoundToProfile() async {
  let blocked = DispatchSemaphore(value: 0)
  let first = UUID(), second = UUID()
  let cache = AICredentialCache(loader: { id in
    _ = blocked.wait(timeout: .now() + 2)
    return id == first ? "fixture-first" : "fixture-second"
  })
  let start = Date()
  #expect(cache.value(for: first) == nil)
  #expect(cache.value(for: second) == nil)
  #expect(Date().timeIntervalSince(start) < 0.5)
  blocked.signal(); blocked.signal()
  #expect(await eventually { cache.value(for: first) == "fixture-first" })
  #expect(await eventually { cache.value(for: second) == "fixture-second" })
}

@Test func credentialSaveRejectsLateRead() async {
  let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
  let cache = AICredentialCache(loader: { _ in
    entered.signal(); _ = release.wait(timeout: .now() + 2)
    return "obsolete-fixture"
  })
  let id = UUID()
  #expect(cache.value(for: id) == nil)
  #expect(await eventually { entered.wait(timeout: .now()) == .success })
  cache.store("saved-fixture", for: id)
  release.signal()
  try? await Task.sleep(for: .milliseconds(30))
  #expect(cache.value(for: id) == "saved-fixture")
}

@Test func manualRequestWaitsForColdCredentialsWithoutBlocking() async throws {
  let cache = AICredentialCache(loader: { _ in
    Thread.sleep(forTimeInterval: 0.05)
    return "cold-fixture"
  })
  #expect(try await cache.valueWhenReady(for: UUID()) == "cold-fixture")
}

@Test func credentialWaitIsBoundedAndCancellable() async throws {
  let cache = AICredentialCache(loader: { _ in nil })
  let id = UUID()
  let started = Date()
  #expect(try await cache.valueWhenReady(for: id, timeout: 0.04) == nil)
  #expect(Date().timeIntervalSince(started) < 0.5)
  let task = Task { try await cache.valueWhenReady(for: id) }
  task.cancel()
  do {
    _ = try await task.value
    Issue.record("Cancelled credential wait must throw")
  } catch is CancellationError { }
}

@Test func credentialInvalidationRejectsInFlightReadAndDeletionStaysEmpty() async {
  let release = DispatchSemaphore(value: 0)
  let cache = AICredentialCache(loader: { _ in
    _ = release.wait(timeout: .now() + 2); return "old-fixture"
  })
  let id = UUID()
  #expect(cache.value(for: id) == nil)
  cache.invalidateAll()
  cache.store("", for: id)
  release.signal()
  try? await Task.sleep(for: .milliseconds(30))
  #expect(cache.value(for: id) == "")
}
