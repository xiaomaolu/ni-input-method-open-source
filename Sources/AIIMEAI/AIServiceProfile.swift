import Foundation

public enum AIServiceProvider: String, CaseIterable, Codable, Identifiable,
    Sendable
{
    case openAICompatible
    case anthropic
    case googleGemini
    case deepSeek
    case volcengineArk
    case moonshot
    case zhipu
    case alibabaBailian
    case minimax
    case siliconFlow
    case groq
    case openRouter
    case ollama
    case niLocal
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openAICompatible: "OpenAI"
        case .anthropic: "Anthropic"
        case .googleGemini: "Google Gemini"
        case .deepSeek: "DeepSeek"
        case .volcengineArk: "字节跳动 · 火山方舟"
        case .moonshot: "月之暗面 · Kimi"
        case .zhipu: "智谱 AI"
        case .alibabaBailian: "阿里云百炼 · 通义千问"
        case .minimax: "MiniMax"
        case .siliconFlow: "硅基流动"
        case .groq: "Groq"
        case .openRouter: "OpenRouter"
        case .ollama: "Ollama（本机）"
        case .niLocal: "Ni 本地模型"
        case .custom: "自定义 OpenAI 兼容接口"
        }
    }

    public var suggestedProfileName: String {
        switch self {
        case .openAICompatible: "OpenAI"
        case .anthropic: "Anthropic"
        case .googleGemini: "Google Gemini"
        case .deepSeek: "DeepSeek"
        case .volcengineArk: "火山方舟"
        case .moonshot: "Kimi"
        case .zhipu: "智谱 AI"
        case .alibabaBailian: "阿里云百炼"
        case .minimax: "MiniMax"
        case .siliconFlow: "硅基流动"
        case .groq: "Groq"
        case .openRouter: "OpenRouter"
        case .ollama: "本机 Ollama"
        case .niLocal: "Ni 本地模型"
        case .custom: "自定义服务"
        }
    }

    public var suggestedEndpoint: String {
        switch self {
        case .openAICompatible:
            "https://api.openai.com/v1"
        case .anthropic:
            "https://api.anthropic.com/v1/messages"
        case .googleGemini:
            "https://generativelanguage.googleapis.com/v1beta/openai"
        case .deepSeek:
            // DeepSeek documents this complete OpenAI-compatible route.
            "https://api.deepseek.com/chat/completions"
        case .volcengineArk:
            "https://ark.cn-beijing.volces.com/api/v3"
        case .moonshot:
            "https://api.moonshot.cn/v1"
        case .zhipu:
            "https://open.bigmodel.cn/api/paas/v4"
        case .alibabaBailian:
            "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .minimax:
            "https://api.minimaxi.com/v1"
        case .siliconFlow:
            "https://api.siliconflow.cn/v1"
        case .groq:
            "https://api.groq.com/openai/v1"
        case .openRouter:
            "https://openrouter.ai/api/v1"
        case .ollama:
            "http://127.0.0.1:11434/v1"
        case .niLocal:
            ""
        case .custom:
            ""
        }
    }

    public var suggestedModel: String {
        switch self {
        case .anthropic:
            "claude-haiku-4-5-20251001"
        case .googleGemini:
            "gemini-3.7-flash"
        case .deepSeek:
            "deepseek-v4-flash"
        case .moonshot:
            "kimi-k3"
        case .zhipu:
            "glm-5-turbo"
        case .alibabaBailian:
            "qwen3.7-flash"
        case .minimax:
            "MiniMax-M2.7-highspeed"
        case .siliconFlow:
            "deepseek-ai/DeepSeek-V4-Flash"
        case .openAICompatible, .volcengineArk, .groq, .openRouter,
            .ollama, .niLocal, .custom:
            ""
        }
    }

    public var bundledModelSuggestions: [String] {
        switch self {
        case .openAICompatible:
            ["gpt-5.6-luna", "gpt-5.6-terra", "gpt-5.6-sol"]
        case .googleGemini:
            [suggestedModel, "gemini-3.6-flash", "gemini-3.5-flash-lite"]
        case .deepSeek:
            [suggestedModel, "deepseek-chat", "deepseek-reasoner"]
        case .anthropic, .moonshot, .zhipu, .alibabaBailian,
            .minimax, .siliconFlow:
            [suggestedModel].filter { !$0.isEmpty }
        case .volcengineArk, .groq, .openRouter, .ollama, .niLocal, .custom:
            []
        }
    }

    public var apiStyle: AIServiceAPIStyle {
        self == .anthropic ? .anthropicMessages : .openAIChatCompletions
    }

    public var requiresAPIKey: Bool {
        self != .ollama
    }
}

public enum AIServiceAPIStyle: String, Codable, Sendable {
    case openAIChatCompletions
    case anthropicMessages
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
