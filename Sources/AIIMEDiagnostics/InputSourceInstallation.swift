/// Installation policy only. All system operations are injected so regression
/// tests never register, enable, or select an input source on the developer Mac.
public enum InputSourceInstallation {
  public struct Snapshot: Equatable, Sendable {
    public let parentFound: Bool
    public let modeFound: Bool
    public let parentEnabled: Bool
    public let modeEnabled: Bool

    public init(parentFound: Bool, modeFound: Bool, parentEnabled: Bool, modeEnabled: Bool) {
      self.parentFound = parentFound
      self.modeFound = modeFound
      self.parentEnabled = parentEnabled
      self.modeEnabled = modeEnabled
    }

    public var registered: Bool { parentFound && modeFound }
    public var enabled: Bool { registered && parentEnabled && modeEnabled }
  }

  public enum Outcome: String, Sendable {
    case preservedEnabled = "existing_enabled_preserved"
    case registeredAndEnabled = "registered_and_enabled"
    case preservedDisabled = "registered_preserved_disabled"
    case registrationFailed = "registration_failed"
    case enablementFailed = "enablement_failed"
  }

  public static func reconcile(
    snapshot: () -> Snapshot,
    register: () -> Bool,
    enable: () -> Bool,
    waitBeforeRetry: () -> Void,
    attempts: Int = 3
  ) -> Outcome {
    // Capture intent once, before registration can create disabled records.
    // For ambiguous partial records, preserve the inactive state rather
    // than silently overriding a possible user opt-out.
    let before = snapshot()
    // An upgrade is not a new installation. Re-registering an already known
    // source churns its identity while PackageKit still has a final bundle
    // registration pending. This is a policy result, not menu verification;
    // explicit user-requested repair remains a separate path.
    if before.enabled { return .preservedEnabled }
    if before.registered && !before.modeEnabled { return .preservedDisabled }
    // A missing package receipt cannot distinguish a fresh installation from
    // a manual install or a removed receipt. Never let it override an opt-out.
    let shouldEnable = before.modeEnabled || (!before.parentFound && !before.modeFound)
    var registered = before.registered
    for attempt in 0..<(registered ? 0 : max(1, attempts)) {
      if attempt > 0 { waitBeforeRetry() }
      // Discover missing records only; don't republish complete old records.
      if register(), snapshot().registered {
        registered = true
        break
      }
    }
    guard registered else { return .registrationFailed }
    guard shouldEnable else { return .preservedDisabled }
    for attempt in 0..<max(1, attempts) {
      if attempt > 0 { waitBeforeRetry() }
      if enable(), snapshot().enabled { return .registeredAndEnabled }
    }
    return .enablementFailed
  }
}
