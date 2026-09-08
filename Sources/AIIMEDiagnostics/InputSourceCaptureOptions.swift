/// The normal snapshot stays short; a longer window requires an explicit
/// installation-observation mode. Neither mode performs installation actions.
public struct InputSourceCaptureOptions: Equatable, Sendable {
    public let duration: Int
    public let observesInstallation: Bool

    public init?(arguments: [String]) {
        if arguments == ["--installation"] {
            duration = 300
            observesInstallation = true
            return
        }
        guard arguments.count <= 1 else { return nil }
        let value = arguments.first ?? "15"
        guard !value.isEmpty, value.count <= 2,
              value.utf8.allSatisfy({ (48...57).contains($0) }),
              let seconds = Int(value), (0...60).contains(seconds) else { return nil }
        duration = seconds
        observesInstallation = false
    }
}
