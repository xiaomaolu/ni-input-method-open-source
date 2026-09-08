import AIIMEAI
import Foundation

/// Presentation only: never starts a service, reads credentials, or changes routing.
/// An enabled remote service is not proof of a successful connection.
public struct AISettingsStatus: Equatable, Sendable {
    public enum Availability: Equatable, Sendable {
        case off, needsModel, preparing, ready, configured, needsConfiguration, failed, unsupported
    }

    public let availability: Availability
    public let serviceName: String
    public let candidateModel: String
    public let translationModel: String
    public let location: String

    public static func local(enabled: Bool, supported: Bool, model: LocalModelDescriptor?,
                             installed: Bool, state: LocalModelServiceState) -> Self {
        let availability: Availability
        if !supported { availability = .unsupported }
        else if case .failed = state { availability = .failed }
        else if model == nil || !installed { availability = .needsModel }
        else if !enabled { availability = .off }
        else {
            switch state {
            case .ready: availability = .ready
            case .off, .loading: availability = .preparing
            case .failed: availability = .failed
            }
        }
        return .init(availability: availability, serviceName: model?.name ?? "尚未选择模型",
                     candidateModel: model?.modelName ?? "未选择",
                     translationModel: model?.modelName ?? "未选择", location: "处理位置：本机 · 不自动转用接口服务")
    }

    public static func online(enabled: Bool, profile: AIServiceProfile) -> Self {
        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let translation = profile.translationModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = AIServiceConfiguration(endpoint: profile.endpoint, model: model,
                                            apiKey: "", requiresAPIKey: false, provider: profile.provider)
        let endpoint = try? config.validatedEndpointURL()
        let available: Availability = !enabled ? .off
            : (model.isEmpty || endpoint == nil ? .needsConfiguration : .configured)
        return .init(availability: available, serviceName: profile.name,
                     candidateModel: model.isEmpty ? "未填写" : model,
                     translationModel: translation.isEmpty ? (model.isEmpty ? "未填写" : model) : translation,
                     // Show only the host, never query strings, paths or credentials.
                     location: endpoint?.host.map { "接口：\($0)" } ?? "接口地址未配置或无效")
    }

    public var title: String {
        switch availability {
        case .off: "已关闭"
        case .needsModel: "待下载并启用模型"
        case .preparing: "正在准备模型"
        case .ready: "已就绪"
        case .configured: "已启用 · 按需连接"
        case .needsConfiguration: "待完善接口配置"
        case .failed: "暂不可用"
        case .unsupported: "需要 Apple 芯片 Mac"
        }
    }

    public var canRequest: Bool { availability == .ready || availability == .configured }

    public func featureStatus(enabled: Bool) -> String {
        guard enabled else { return "已关闭" }
        switch availability {
        case .ready: return "已开启"
        case .configured: return "已开启 · 按需请求"
        case .off: return "已设置 · AI 服务已关闭"
        case .needsModel: return "已设置 · 等待启用模型"
        case .preparing: return "已设置 · 等待模型就绪"
        case .needsConfiguration: return "已设置 · 等待完善接口"
        case .failed: return "已设置 · AI 暂不可用"
        case .unsupported: return "本机不支持"
        }
    }
}
