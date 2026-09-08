import Foundation

/// An explicit route, independent of whether its service is currently enabled.
/// A stopped/unavailable local model must never imply consent to use the cloud.
public enum AIInferenceSource: String, CaseIterable, Identifiable, Sendable {
    case local, online

    public static let defaultsKey = "ai.inferenceSource"
    public var id: String { rawValue }
    public var title: String { self == .local ? "本地模型" : "在线与自定义" }

    public static func selected(in defaults: UserDefaults) -> Self {
        if let value = defaults.string(forKey: defaultsKey), let source = Self(rawValue: value) {
            return source
        }
        // Preserve the route chosen before explicit source selection existed.
        return defaults.bool(forKey: LocalModelCenter.enabledKey) ? .local : .online
    }

    public static func localCandidatesEnabled(in defaults: UserDefaults) -> Bool {
        // Preserve an explicit opt-out; new installations support candidates by default.
        defaults.object(forKey: LocalModelCenter.candidateKey) == nil
            || defaults.bool(forKey: LocalModelCenter.candidateKey)
    }
}
