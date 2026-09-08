import Foundation
import OSLog

/// Bounded lifecycle facts, never text, key events, client identity or credentials.
/// Does not query TIS, spawn processes, or write files on the input-event path.
public final class InputSourceTrace: @unchecked Sendable {
    public enum Event: String, CaseIterable, Sendable {
        case processStarted = "process_started"
        case serverStarting = "server_starting"
        case serverReady = "server_ready"
        case serverFailed = "server_failed"
        case applicationReady = "application_ready"
        case applicationWillLaunch = "application_will_launch"
        case firstActivation = "first_activation"
        case firstMenuRequest = "first_menu_request"
        case firstCandidateVisible = "first_candidate_visible"
        case firstCandidateFailure = "first_candidate_failure"
        case terminating
    }

    private static let logger = Logger(
        subsystem: "com.bluuemp.inputmethod.aiime", category: "InputSourceTrace"
    )
    public let runID = UUID().uuidString
    private let build: String
    private let diagnostic: Bool
    private let canonicalInstallation: Bool
    private let started = ProcessInfo.processInfo.systemUptime
    private let lock = NSLock()
    private var recorded = Set<Event>()
    private let emit: @Sendable (String) -> Void

    public init(build: String, diagnostic: Bool, canonicalInstallation: Bool,
                emit: (@Sendable (String) -> Void)? = nil) {
        self.build = String(build.prefix(120))
        self.diagnostic = diagnostic
        self.canonicalInstallation = canonicalInstallation
        self.emit = emit ?? { Self.logger.notice("\($0, privacy: .public)") }
    }

    /// At most one record per phase per process, even across IMK sessions.
    public func recordOnce(_ event: Event) {
        guard lock.withLock({ recorded.insert(event).inserted }) else { return }
        let fields: [String: Any] = [
            "schema": 1, "event": event.rawValue, "run_id": runID,
            "pid": ProcessInfo.processInfo.processIdentifier, "build": build,
            "diagnostic": diagnostic, "canonical_installation": canonicalInstallation,
            "elapsed_ms": Int((ProcessInfo.processInfo.systemUptime - started) * 1000),
            "scope": "runtime_callbacks_not_native_menu_verification",
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        emit(line)
    }
}
