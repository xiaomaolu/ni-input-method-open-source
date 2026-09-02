import Foundation

public enum AIServiceProvider: String, CaseIterable, Codable, Identifiable,
    Sendable
{
    case openAICompatible
    case deepSeek
    case groq
    case openRouter
    case ollama
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openAICompatible: "OpenAI"
        case .deepSeek: "DeepSeek"
        case .groq: "Groq"
        case .openRouter: "OpenRouter"
        case .ollama: "Ollama（本机）"
        case .custom: "自定义 OpenAI 兼容接口"
        }
    }

    public var suggestedProfileName: String {
        switch self {
        case .openAICompatible: "OpenAI"
        case .deepSeek: "DeepSeek"
        case .groq: "Groq"
        case .openRouter: "OpenRouter"
        case .ollama: "本机 Ollama"
        case .custom: "自定义服务"
        }
    }

    public var suggestedEndpoint: String {
        switch self {
        case .openAICompatible:
            "https://api.openai.com/v1"
        case .deepSeek:
            // DeepSeek documents this complete OpenAI-compatible route.
            "https://api.deepseek.com/chat/completions"
        case .groq:
            "https://api.groq.com/openai/v1"
        case .openRouter:
            "https://openrouter.ai/api/v1"
        case .ollama:
            "http://127.0.0.1:11434/v1"
        case .custom:
            ""
        }
    }

    public var suggestedModel: String {
        switch self {
        case .deepSeek:
            "deepseek-v4-flash"
        case .openAICompatible, .groq, .openRouter, .ollama, .custom:
            ""
        }
    }

    public var requiresAPIKey: Bool {
        self != .ollama
    }
}

public struct AIServiceProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var provider: AIServiceProvider
    public var endpoint: String
    public var model: String
    public var translationModel: String

    public init(
        id: UUID = UUID(),
        name: String,
        provider: AIServiceProvider,
        endpoint: String,
        model: String,
        translationModel: String = ""
    ) {
        self.id = id
        self.name = name
        self.provider = provider
        self.endpoint = endpoint
        self.model = model
        self.translationModel = translationModel
    }

    public static func preset(
        _ provider: AIServiceProvider,
        id: UUID = UUID(),
        name: String? = nil
    ) -> AIServiceProfile {
        AIServiceProfile(
            id: id,
            name: name ?? provider.suggestedProfileName,
            provider: provider,
            endpoint: provider.suggestedEndpoint,
            model: provider.suggestedModel
        )
    }

    public func duplicated(id: UUID = UUID(), name: String) -> AIServiceProfile {
        AIServiceProfile(
            id: id,
            name: name,
            provider: provider,
            endpoint: endpoint,
            model: model,
            translationModel: translationModel
        )
    }
}
