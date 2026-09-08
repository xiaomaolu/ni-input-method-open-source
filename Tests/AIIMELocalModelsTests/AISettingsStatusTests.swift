import AIIMEAI
import Foundation
import Testing
@testable import AIIMELocalModels

private let lite = LocalModelCatalog.models[0]

@Test func localSelectionIsNotReadiness() {
    let off = AISettingsStatus.local(enabled: false, supported: true, model: lite, installed: true, state: .ready)
    #expect(off.availability == .off)
    #expect(!off.canRequest)
    #expect(off.featureStatus(enabled: true) == "已设置 · AI 服务已关闭")
    #expect(off.featureStatus(enabled: false) == "已关闭")
    #expect(off.candidateModel == lite.modelName)
}

@Test(arguments: [LocalModelServiceState.off, .loading])
func preparingLocalModelDoesNotClaimActiveFeatures(_ state: LocalModelServiceState) {
    let status = AISettingsStatus.local(enabled: true, supported: true, model: lite, installed: true, state: state)
    #expect(status.availability == .preparing)
    #expect(!status.canRequest)
    #expect(status.featureStatus(enabled: true).contains("等待模型就绪"))
}

@Test func localReadyNamesTheActualSelectedModel() {
    for model in LocalModelCatalog.models {
        let status = AISettingsStatus.local(enabled: true, supported: true, model: model, installed: true, state: .ready)
        #expect(status.availability == .ready)
        #expect(status.canRequest)
        #expect(status.serviceName == model.name)
        #expect(status.candidateModel == model.modelName)
        #expect(status.translationModel == model.modelName)
        #expect(status.featureStatus(enabled: false) == "已关闭")
    }
}

@Test func missingModelCannotLookReadyOrFallThroughToAnOnlineService() {
    let missing = AISettingsStatus.local(enabled: true, supported: true, model: lite, installed: false, state: .ready)
    let unselected = AISettingsStatus.local(enabled: false, supported: true, model: nil, installed: false, state: .off)
    #expect(missing.availability == .needsModel)
    #expect(!missing.canRequest)
    #expect(unselected.availability == .needsModel)
    #expect(unselected.candidateModel == "未选择")
}

@Test func failedAndUnsupportedServicesRemainUnavailable() {
    let failed = AISettingsStatus.local(enabled: true, supported: true, model: lite, installed: true, state: .failed("fixture"))
    let unsupported = AISettingsStatus.local(enabled: true, supported: false, model: lite, installed: true, state: .ready)
    #expect(failed.availability == .failed)
    #expect(!failed.canRequest)
    #expect(unsupported.availability == .unsupported)
    #expect(!unsupported.canRequest)
}

@Test func onlineEnabledDoesNotClaimVerifiedConnection() {
    let profile = AIServiceProfile(name: "测试服务", provider: .custom, endpoint: "https://example.com/v1", model: "candidate-model", translationModel: "translation-model")
    let status = AISettingsStatus.online(enabled: true, profile: profile)
    #expect(status.availability == .configured)
    #expect(status.availability != .ready)
    #expect(status.serviceName == profile.name)
    #expect(status.candidateModel == "candidate-model")
    #expect(status.translationModel == "translation-model")
    #expect(status.title == "已启用 · 按需连接")
    #expect(AISettingsStatus.online(enabled: false, profile: profile).availability == .off)
}

@Test func translationModelFallbackMatchesRuntimeAndDoesNotExposeEndpointSecrets() {
    let profile = AIServiceProfile(name: "测试服务", provider: .custom,
                                  endpoint: "https://user:password@example.com/private/path?key=secret",
                                  model: "model-a", translationModel: "  \n")
    let status = AISettingsStatus.online(enabled: true, profile: profile)
    #expect(status.translationModel == "model-a")
    #expect(status.location == "接口：example.com")
}

@Test(arguments: ["", "not a URL", "http://example.com/v1"])
func invalidEndpointIsNotShownAsUsable(_ endpoint: String) {
    let profile = AIServiceProfile(name: "测试", provider: .custom, endpoint: endpoint, model: "model", translationModel: "")
    let status = AISettingsStatus.online(enabled: true, profile: profile)
    #expect(status.availability == .needsConfiguration)
    #expect(!status.canRequest)
}

@Test func emptyModelIsNotShownAsUsableButLoopbackServiceIsSupported() {
    var profile = AIServiceProfile(name: "Ollama", provider: .ollama, endpoint: "http://127.0.0.1:11434/v1", model: "  ", translationModel: "")
    #expect(AISettingsStatus.online(enabled: true, profile: profile).availability == .needsConfiguration)
    profile.model = "local-model"
    let status = AISettingsStatus.online(enabled: true, profile: profile)
    #expect(status.availability == .configured)
    #expect(status.location == "接口：127.0.0.1")
}
