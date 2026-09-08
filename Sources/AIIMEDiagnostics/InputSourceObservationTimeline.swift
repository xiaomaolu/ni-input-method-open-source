import Foundation

/// Bounded, ordered structural events. The final slot is always reserved so
/// notification storms cannot hide completion or silently look like no change.
@MainActor public final class InputSourceObservationTimeline {
    public enum Event: String, Sendable {
        case initial, baselineComplete = "baseline_complete", poll
        case enabledNotification = "enabled_sources_notification"
        case selectedNotification = "selected_source_notification"
        case observationComplete = "observation_complete", final

        var isGlobalNotification: Bool {
            self == .enabledNotification || self == .selectedNotification
        }
    }

    public private(set) var count = 0
    public private(set) var droppedEvents = 0
    public private(set) var finished = false
    private let limit: Int
    private let started: TimeInterval
    private let uptime: () -> TimeInterval
    private let emit: (String) -> Void

    public init(limit: Int = 240,
                uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                emit: @escaping (String) -> Void) {
        self.limit = max(2, min(limit, 240))
        self.uptime = uptime
        self.started = uptime()
        self.emit = emit
    }

    public func record(_ event: Event, snapshot: () -> [String: Any]) {
        guard !finished else { return }
        guard event == .final || count < limit - 1 else {
            droppedEvents += 1
            return
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // Metadata is written after snapshot fields so callers cannot override
        // ordering, scope, or the explicit record of dropped notifications.
        var record = snapshot()
        record["time"] = formatter.string(from: Date())
        record["sequence"] = count
        record["elapsed_ms"] = Int(max(0, uptime() - started) * 1000)
        record["event"] = event.rawValue
        record["event_scope"] = event.isGlobalNotification ? "global_notification_not_necessarily_ni" : "collector_phase"
        record["scope"] = "tis_only_not_menu_validation"
        record["dropped_events"] = droppedEvents
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
        count += 1
        finished = event == .final
        emit(String(decoding: data, as: UTF8.self))
    }
}
