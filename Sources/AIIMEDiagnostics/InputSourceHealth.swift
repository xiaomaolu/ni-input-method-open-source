import Foundation

/// Only the membership of Ni's exact input mode is retained. Raw system
/// preference entries and other input methods never enter reports.
public enum InputSourceListMembership: String, Codable, Sendable {
    case present, absent, unavailable, invalid

    var value: Bool? {
        switch self {
        case .present: true
        case .absent: false
        case .unavailable, .invalid: nil
        }
    }

    public static func parse(_ value: Any?, bundleID: String, modeID: String) -> Self {
        guard let value else { return .unavailable }
        guard let entries = value as? [[String: Any]] else { return .invalid }
        var malformedTarget = false
        for entry in entries {
            guard let kind = entry["InputSourceKind"] as? String else {
                malformedTarget = true
                continue
            }
            // Apple's keyboard-layout records legitimately have no Bundle ID.
            if kind == "Keyboard Layout" { continue }
            guard let entryBundle = entry["Bundle ID"] as? String else {
                malformedTarget = true
                continue
            }
            guard entryBundle == bundleID else { continue }
            if kind == "Input Mode" {
                guard let mode = entry["Input Mode"] as? String else {
                    malformedTarget = true
                    continue
                }
                if mode == modeID { return .present }
            } else if kind != "Keyboard Input Method" {
                malformedTarget = true
            }
        }
        // A parent-only record is insufficient: the menu selects a mode.
        return malformedTarget ? .invalid : .absent
    }
}

public struct InputSourcePreferenceEvidence: Codable, Equatable, Sendable {
    public let modern: InputSourceListMembership
    public let legacy: InputSourceListMembership

    public init(modern: InputSourceListMembership, legacy: InputSourceListMembership) {
        self.modern = modern
        self.legacy = legacy
    }

    /// Newer macOS stores third-party modes separately. A readable modern
    /// list takes precedence over stale legacy entries, including an empty list.
    public var modeListed: Bool? { modern.value ?? legacy.value }
    public var isReliable: Bool { modern != .invalid && modeListed != nil }
}

public struct InputSourceHealthSnapshot: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case recordsAgree = "records_agree"
        case missingRegistration = "missing_registration"
        case notSelectable = "not_selectable"
        case notEnabled = "not_enabled"
        case inconsistent
        case unknown
    }

    public let parentRegistered: Bool?
    public let modeRegistered: Bool?
    public let modeEnabled: Bool?
    public let modeSelectable: Bool?
    public let modeSelected: Bool?
    public let preferences: InputSourcePreferenceEvidence

    public init(parentRegistered: Bool?, modeRegistered: Bool?, modeEnabled: Bool?,
                modeSelectable: Bool?, modeSelected: Bool?, preferences: InputSourcePreferenceEvidence) {
        self.parentRegistered = parentRegistered
        self.modeRegistered = modeRegistered
        self.modeEnabled = modeEnabled
        self.modeSelectable = modeSelectable
        self.modeSelected = modeSelected
        self.preferences = preferences
    }

    public var status: Status {
        guard let modeRegistered else { return .unknown }
        guard modeRegistered else { return .missingRegistration }
        if parentRegistered == false { return .inconsistent }
        if modeSelectable == false { return .notSelectable }
        guard let modeEnabled, modeSelectable == true else { return .unknown }
        if modeSelected == true && (modeEnabled == false || preferences.modeListed == false) {
            return .inconsistent
        }
        guard preferences.isReliable, let listed = preferences.modeListed else { return .unknown }
        guard listed == modeEnabled else { return .inconsistent }
        return modeEnabled ? .recordsAgree : .notEnabled
    }

    /// User intent for upgrade preservation, distinct from TIS' runtime flag.
    /// An unreadable preference list stays unknown rather than an opt-out.
    public var configuredEnabled: Bool? {
        preferences.isReliable ? preferences.modeListed : nil
    }

    public var detail: String {
        switch status {
        case .recordsAgree:
            return "拼音模式已注册、可选择，且与系统启用列表一致；菜单显示和实际输入仍需确认。"
        case .missingRegistration:
            return preferences.modeListed == true
                ? "系统启用列表中有 Ni，但尚未查到拼音输入源；可稍后重查或刷新输入菜单。"
                : "macOS 尚未列出 Ni 的拼音输入源；可刷新输入菜单后重查。"
        case .notSelectable:
            return "Ni 的拼音输入源已注册，但系统标记为不可选择；可刷新输入菜单后重查。"
        case .notEnabled:
            return "Ni 的拼音输入源已注册，系统启用列表与输入源标记均显示未启用；请在键盘设置中添加 Ni。"
        case .inconsistent:
            return "Ni 的注册、启用或当前选择记录不一致；可刷新输入菜单后重查。"
        case .unknown:
            return "部分系统记录无法读取或识别，暂不能确认 Ni 的启用状态；请重查并在系统输入菜单中确认。"
        }
    }

    public var reportFields: [String] {
        func flag(_ value: Bool?) -> String { value.map { $0 ? "true" : "false" } ?? "unknown" }
        return ["source_health=\(status.rawValue)",
                "parent_registered=\(flag(parentRegistered)) mode_registered=\(flag(modeRegistered))",
                "mode_enabled=\(flag(modeEnabled)) mode_selectable=\(flag(modeSelectable)) mode_selected=\(flag(modeSelected))",
                "modern_mode_list=\(preferences.modern.rawValue) legacy_mode_list=\(preferences.legacy.rawValue)",
                "menu_visibility=not_verified physical_keyboard=not_verified"]
    }
}

public struct InputSourceHealthObservation: Codable, Sendable {
    public let sampledAt: Date
    public let samples: [InputSourceHealthSnapshot]
    public var latest: InputSourceHealthSnapshot { samples[samples.count - 1] }
    public var reportLines: [String] {
        ["输入源交叉检查：\(ISO8601DateFormatter().string(from: sampledAt)) · \(samples.count) 次采样",
         "source_health_history=" + samples.map { $0.status.rawValue }.joined(separator: ",")]
            + latest.reportFields
    }
}

public enum InputSourceHealthProbe {
    /// Explicit checks only; never run in typing callbacks or change a source.
    /// Failed/unknown/disabled states get two bounded, cancellable rechecks.
    @MainActor public static func observe(
        sample: () -> InputSourceHealthSnapshot = { InputSourceHealthReader.capture() },
        pause: () async throws -> Void = { try await Task.sleep(for: .milliseconds(800)) }
    ) async throws -> InputSourceHealthObservation {
        var samples: [InputSourceHealthSnapshot] = []
        for index in 0..<3 {
            try Task.checkCancellation()
            if index > 0 { try await pause() }
            try Task.checkCancellation()
            let snapshot = sample()
            samples.append(snapshot)
            if snapshot.status == .recordsAgree { break }
        }
        return InputSourceHealthObservation(sampledAt: Date(), samples: samples)
    }
}
