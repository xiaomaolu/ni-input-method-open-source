import Foundation
import Testing
@testable import AIIMEAI

@Test func deepSeekPresetUsesOfficialCompatibleChatRoute() {
    let profile = AIServiceProfile.preset(.deepSeek)

    #expect(profile.name == "DeepSeek")
    #expect(profile.endpoint == "https://api.deepseek.com/chat/completions")
    #expect(profile.model == "deepseek-v4-flash")
    #expect(profile.provider.requiresAPIKey)
}

@Test func ollamaPresetKeepsAPIKeyOptional() {
    let profile = AIServiceProfile.preset(.ollama)

    #expect(profile.endpoint == "http://127.0.0.1:11434/v1")
    #expect(profile.model.isEmpty)
    #expect(!profile.provider.requiresAPIKey)
}

@Test func hostedCompatiblePresetsUseDocumentedBaseURLs() {
    #expect(
        AIServiceProfile.preset(.groq).endpoint
            == "https://api.groq.com/openai/v1"
    )
    #expect(
        AIServiceProfile.preset(.openRouter).endpoint
            == "https://openrouter.ai/api/v1"
    )
}

@Test func expandedProviderPresetsUseTheirDocumentedAPIEndpoints() {
    let expected: [(AIServiceProvider, String, String)] = [
        (
            .googleGemini,
            "https://generativelanguage.googleapis.com/v1beta/openai",
            "gemini-3.7-flash"
        ),
        (
            .volcengineArk,
            "https://ark.cn-beijing.volces.com/api/v3",
            ""
        ),
        (.moonshot, "https://api.moonshot.cn/v1", "kimi-k3"),
        (
            .zhipu,
            "https://open.bigmodel.cn/api/paas/v4",
            "glm-5-turbo"
        ),
        (
            .alibabaBailian,
            "https://dashscope.aliyuncs.com/compatible-mode/v1",
            "qwen3.7-flash"
        ),
        (
            .minimax,
            "https://api.minimaxi.com/v1",
            "MiniMax-M2.7-highspeed"
        ),
        (
            .siliconFlow,
            "https://api.siliconflow.cn/v1",
            "deepseek-ai/DeepSeek-V4-Flash"
        ),
    ]

    for (provider, endpoint, model) in expected {
        let profile = AIServiceProfile.preset(provider)
        #expect(profile.endpoint == endpoint)
        #expect(profile.model == model)
        #expect(provider.apiStyle == .openAIChatCompletions)
    }
}

@Test func providerModelSuggestionsKeepFastDefaultsDiscoverable() {
    #expect(
        AIServiceProvider.googleGemini.bundledModelSuggestions.first
            == AIServiceProvider.googleGemini.suggestedModel
    )
    #expect(
        AIServiceProvider.deepSeek.bundledModelSuggestions.contains(
            "deepseek-chat"
        )
    )
    #expect(AIServiceProvider.custom.bundledModelSuggestions.isEmpty)
}

@Test func anthropicPresetUsesNativeMessagesProtocol() {
    let profile = AIServiceProfile.preset(.anthropic)

    #expect(profile.endpoint == "https://api.anthropic.com/v1/messages")
    #expect(profile.model == "claude-haiku-4-5-20251001")
    #expect(profile.provider.apiStyle == .anthropicMessages)
}

@Test func serviceProfilesRoundTripWithoutLosingStableIdentifiers() throws {
    let id = UUID(uuidString: "A031EB2F-9FBD-4551-9458-91D92CF64685")!
    let profile = AIServiceProfile(
        id: id,
        name: "工作 DeepSeek",
        provider: .deepSeek,
        endpoint: "https://api.deepseek.com/chat/completions",
        model: "deepseek-v4-flash",
        translationModel: "deepseek-v4-flash"
    )

    let data = try JSONEncoder().encode([profile])
    let decoded = try JSONDecoder().decode(
        [AIServiceProfile].self,
        from: data
    )

    #expect(decoded == [profile])
    #expect(decoded[0].id == id)
}

@Test func duplicateCreatesIndependentProfileWithSameServiceValues() {
    let source = AIServiceProfile.preset(.custom, name: "公司代理")
    let duplicateID = UUID(
        uuidString: "9D0B319E-A542-499A-AD4C-28E032165896"
    )!
    let duplicate = source.duplicated(id: duplicateID, name: "公司代理 2")

    #expect(duplicate.id == duplicateID)
    #expect(duplicate.id != source.id)
    #expect(duplicate.name == "公司代理 2")
    #expect(duplicate.provider == source.provider)
    #expect(duplicate.endpoint == source.endpoint)
    #expect(duplicate.model == source.model)
}
