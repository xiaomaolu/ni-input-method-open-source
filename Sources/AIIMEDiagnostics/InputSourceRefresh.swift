import Foundation

public struct InputSourceUpgradeRequest: Codable, Sendable {
  public static let fileURL = URL(fileURLWithPath: "/Library/Logs/NiInputMethodUpgrade.plist")
  public let installationID: String
  public let targetBuild: String
  public let consoleUID: UInt32
  public let previousReceiptTime: Int
  public let createdAt: TimeInterval
  public let restoreEnabled: Bool
  public let restoreSelected: Bool

  public func isEligible(build: String, uid: UInt32, completedID: String?, now: TimeInterval) -> Bool {
    !installationID.isEmpty && installationID != completedID && targetBuild == build
      && consoleUID == uid && now >= createdAt
  }

  public func receiptCommitted(_ data: Data) -> Bool {
    guard let receipt = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
          let timestamp = receipt["install-time"] as? Int else { return false }
    return timestamp > previousReceiptTime
  }
}

/// Refreshes only Ni after an upgrade or an explicit repair request.
/// API state readback is reported separately from native-menu acceptance.
public enum InputSourceRefresh {
  public enum Result: String, Sendable {
    case refreshed, preservedDisabled, registrationFailed, enablementFailed, selectionFailed
  }

  /// TIS notifications and state changes can arrive after a successful request.
  /// Bound confirmation so CLI callers can still enforce their timeout.
  public static func confirm(attempts: Int = 10, read: () -> Bool, wait: () -> Void) -> Bool {
    for _ in 0..<max(1, attempts) {
      if read() { return true }
      wait()
    }
    return read()
  }

  public static func run(shouldEnable: Bool, restoreSelection: Bool,
                         refreshBundle: () -> Bool, register: () -> Bool,
                         enabled: () -> Bool, enable: () -> Bool,
                         select: () -> Bool, wait: () -> Void) -> Result {
    // Preserve an intentional opt-out before any operation can change records.
    guard shouldEnable else { return .preservedDisabled }
    guard refreshBundle(), register() else { return .registrationFailed }
    // Keep existing enabled records intact during an in-place upgrade.
    if !enabled() {
      guard enable() else { return .enablementFailed }
      guard confirm(read: enabled, wait: wait) else { return .enablementFailed }
    }
    if restoreSelection, !select() { return .selectionFailed }
    return .refreshed
  }
}
