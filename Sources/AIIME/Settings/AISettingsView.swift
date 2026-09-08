import AIIMEAI
import AIIMEDiagnostics
import AIIMELocalModels
import SwiftUI

struct AISettingsView: View {
    @ObservedObject private var localModels = LocalModelCenter.shared
    @StateObject private var profiles = AIServiceProfilesStore()
    @AppStorage(AIIMEPreferences.Key.aiAllowed) private var aiAllowed = false
    @AppStorage(AIIMEPreferences.Key.aiCandidateReferenceEnabled) private var candidateReferenceEnabled = true
    @AppStorage(AIIMEPreferences.Key.aiTranslationEnabled) private var translationEnabled = true
    @AppStorage(AIIMEPreferences.Key.aiSystemTranslationEnabled) private var systemTranslationEnabled = true
    @AppStorage(AIIMEPreferences.Key.aiAutomaticTranslationNetworkEnabled) private var automaticTranslationNetworkEnabled = false
    @AppStorage(AIIMEPreferences.Key.aiContextScope) private var contextScope = AIContextScope.composition.rawValue
    @AppStorage(AIIMEPreferences.Key.aiConfirmBeforeSending) private var confirmBeforeSending = true
    @AppStorage(AIIMEPreferences.Key.inlineTranslationShortcut) private var inlineShortcut = InlineTranslationShortcut.tripleSpace.rawValue
    @State private var candidateFeedbackMessage = ""

    private var isLocal: Bool { localModels.source == .local }
    private var status: AISettingsStatus {
        if isLocal {
            return .local(enabled: localModels.enabled, supported: localModels.supported,
                          model: localModels.selectedModel,
                          installed: localModels.selectedID.map { localModels.transfers[$0] == .installed } ?? false,
                          state: localModels.serviceState)
        }
        return .online(enabled: aiAllowed, profile: profiles.activeProfile)
    }
    private var candidateBinding: Binding<Bool> {
        Binding(get: { isLocal ? localModels.candidateEnhancement : candidateReferenceEnabled },
                set: { if isLocal { localModels.setCandidateEnhancement($0) } else { candidateReferenceEnabled = $0 } })
    }

    var body: some View {
        SettingsPage(title: "AI", contentAlignment: .leading, contentPadding: 0) {
            Form {
                currentService
                featureSection
                dictionarySection
                if isLocal {
                    LocalModelsSettingsSection()
                } else {
                    AIServiceSettingsSection(profileStore: profiles)
                }
                advancedSection
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)
        }
        .task { localModels.startIfNeeded(); localModels.refreshInstalled() }
    }

    private var currentService: some View {
        Section("当前 AI") {
            Picker("AI 来源", selection: Binding(
                get: { localModels.source }, set: { localModels.setSource($0) }
            )) {
                Text("本地模型").tag(AIInferenceSource.local)
                Text("接口服务").tag(AIInferenceSource.online)
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("ai-source-picker")

            Toggle(isOn: Binding(
                get: { isLocal ? localModels.enabled : aiAllowed },
                set: { if isLocal { localModels.setEnabled($0) } else { aiAllowed = $0 } }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(status.serviceName).fontWeight(.semibold)
                    Text(status.title).font(.caption)
                        .foregroundStyle(status.availability == .ready ? Color.green : Color.secondary)
                        .accessibilityIdentifier("ai-service-status")
                }
            }
            .disabled(isLocal && (!localModels.supported || (!localModels.enabled && localModels.installedModels.isEmpty)))
            .accessibilityLabel("启用当前 AI 服务：\(status.serviceName)")
            .accessibilityIdentifier("ai-service-toggle")

            LabeledContent("候选模型", value: status.candidateModel)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ai-active-candidate-model")
            LabeledContent("翻译模型", value: status.translationModel == status.candidateModel
                           ? "同候选模型" : status.translationModel)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ai-active-translation-model")
            Text(status.location).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)

            if isLocal && localModels.serviceState == .loading {
                LocalModelStartupProgressView(stage: localModels.startupStage)
            }
            if isLocal, case let .failed(message) = localModels.serviceState {
                HStack(alignment: .top, spacing: 12) {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("重试") { localModels.setEnabled(true) }.controlSize(.small)
                }
            }
        }
    }

    private var featureSection: some View {
        Section("AI 用于哪些功能") {
            Toggle(isOn: candidateBinding) {
                featureLabel("自动 AI 候选", detail: "第 2 位 · \(status.featureStatus(enabled: candidateBinding.wrappedValue))")
            }
            .accessibilityIdentifier("ai-candidate-toggle")
            .accessibilityLabel("自动 AI 候选")

            if isLocal {
                LabeledContent {
                    Text(translationEnabled ? status.featureStatus(enabled: true) : "双语释义已隐藏")
                        .foregroundStyle(.secondary)
                } label: {
                    featureLabel("候选译文补全", detail: "跟随下方双语释义开关")
                }
            } else {
                Toggle(isOn: $automaticTranslationNetworkEnabled) {
                    featureLabel("候选译文补全", detail: !translationEnabled && automaticTranslationNetworkEnabled
                                 ? "已设置 · 双语释义已隐藏"
                                 : status.featureStatus(enabled: automaticTranslationNetworkEnabled))
                }
                .accessibilityIdentifier("ai-translation-enrichment-toggle")
                .accessibilityLabel("候选译文补全")
            }

            LabeledContent {
                Text(status.canRequest ? "AI 可参与补全" : "AI 暂不参与").foregroundStyle(.secondary)
            } label: {
                featureLabel("主动翻译", detail: "\(shortcutTitle) / ⇧ Tab · 词典、离线优先")
            }
            SettingsHelp("功能说明") {
                Text("普通拼音候选由本地输入算法提供，不受 AI 总开关影响。AI 结果复核后显示在第 2 位；没有合适结果或明确输入英文时保留普通候选。")
                Text("候选译文优先使用词典、记忆与缓存，AI 只补全缺失释义。本地模型的补全跟随双语释义开关；接口服务需要单独授权。")
                Text("隐藏双语释义或关闭自动候选，不会关闭主动翻译。当前 AI 关闭时，仍可使用词典及可用的 macOS 离线翻译。触发方式在‘快捷键’页面设置，持续翻译模式从输入法菜单切换。")
                Text("‘已设置’表示保留了功能开关，但当前 AI 尚不可用。接口服务‘已启用’只表示允许请求，不代表连接已测试成功。")
                Text("本地与接口服务各自保留自动候选开关；切换来源不会自动授予联网权限。")
            }
        }
    }

    private var dictionarySection: some View {
        Section("释义与离线翻译") {
            Toggle(isOn: $translationEnabled) {
                featureLabel("候选显示双语释义", detail: "优先词典与缓存，不一定使用 AI")
            }
            .accessibilityIdentifier("ai-gloss-toggle")
            .accessibilityLabel("候选显示双语释义")
            Toggle(isOn: $systemTranslationEnabled) {
                featureLabel("macOS 离线翻译", detail: SystemTranslationService.isAvailable
                             ? "独立于上方 AI 服务 · 需要已安装的语言包" : "需要 macOS 26 或更新版本")
            }
            .accessibilityIdentifier("ai-system-translation-toggle")
            .accessibilityLabel("macOS 离线翻译")
            .disabled(!SystemTranslationService.isAvailable)
            if #available(macOS 26.0, *) {
                DisclosureGroup("管理离线语言包") {
                    OfflineTranslationLanguagePackView().disabled(!systemTranslationEnabled)
                }
            }
        }
    }

    private var advancedSection: some View {
        Section {
            DisclosureGroup("更多选项") {
                if !isLocal {
                    Toggle("手动 AI 请求前确认", isOn: $confirmBeforeSending).disabled(!aiAllowed)
                }
                Picker("AI 可用上下文", selection: $contextScope) {
                    ForEach(AIContextScope.availableCases) { scope in Text(scope.title).tag(scope.rawValue) }
                }
                SettingsHelp("内容与学习说明") {
                    Text(contextScopeDescription)
                    Text(isLocal ? "内容只交给本机模型；轻量模型的专名识别和复杂翻译仍需核对。"
                                 : "内容交给当前接口。确认适用于 Tab / Shift-Tab 等手动请求；自动候选与后台翻译由各自开关授权。")
                    Text("AI 候选的选中或跳过记录只存于本机，不包含文稿上下文。")
                    Button("清除 AI 候选学习与缓存") {
                        AICandidateFeedbackStorage.shared.removeAll()
                        AICandidateCacheStorage.shared.removeAll()
                        candidateFeedbackMessage = "已清除本机学习与缓存"
                    }
                    if !candidateFeedbackMessage.isEmpty { Text(candidateFeedbackMessage) }
                }
            }
        }
    }

    private func featureLabel(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var shortcutTitle: String {
        (InlineTranslationShortcut(rawValue: inlineShortcut) ?? .tripleSpace).title
    }
    private var contextScopeDescription: String {
        switch AIContextScope(rawValue: contextScope) ?? .composition {
        case .composition: "使用当前拼音和当前页本地候选，不读取文稿内容。"
        case .currentSentence: "额外使用光标前最近短句，最多 40 字；编辑器不支持读取时退回当前拼音。"
        case .none: "只使用当前拼音，不包含本地候选或文稿内容。"
        }
    }
}
