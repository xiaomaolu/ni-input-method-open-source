import AIIMEAI
import AIIMEDiagnostics
import AIIMELocalModels
import SwiftUI

struct AISettingsView: View {
    @ObservedObject private var localModels = LocalModelCenter.shared
    @StateObject private var profiles = AIServiceProfilesStore()
    @AppStorage(AIIMEPreferences.Key.aiAllowed) private var aiAllowed = false
    @AppStorage(AIIMEPreferences.Key.aiCandidateModelSource) private var candidateSourceRaw = ""
    @AppStorage(AIIMEPreferences.Key.aiTranslationModelSource) private var translationSourceRaw = ""
    @AppStorage(AIIMEPreferences.Key.aiCandidateReferenceEnabled) private var candidateReferenceEnabled = true
    @AppStorage(AIIMEPreferences.Key.aiTranslationEnabled) private var translationEnabled = true
    @AppStorage(AIIMEPreferences.Key.aiSystemTranslationEnabled) private var systemTranslationEnabled = true
    @AppStorage(AIIMEPreferences.Key.aiAutomaticTranslationNetworkEnabled) private var automaticTranslationNetworkEnabled = false
    @AppStorage(AIIMEPreferences.Key.aiContextScope) private var contextScope = AIContextScope.composition.rawValue
    @AppStorage(AIIMEPreferences.Key.aiConfirmBeforeSending) private var confirmBeforeSending = true
    @AppStorage(AIIMEPreferences.Key.inlineTranslationShortcut) private var inlineShortcut = InlineTranslationShortcut.tripleSpace.rawValue
    @AppStorage(AIIMEPreferences.Key.aiCandidatePosition) private var candidatePosition = 2
    @AppStorage(AIIMEPreferences.Key.candidateCount) private var pageSize = 5
    @State private var candidateFeedbackMessage = ""
    @State private var showModelManagement = false
    @State private var otherSettingsExpanded = false
    @State private var jevKeyConfigured = false

    private var candidateSource: AICandidateModelSource {
        AICandidateModelSource(rawValue: candidateSourceRaw) ?? AIIMEPreferences.candidateModelSource
    }
    private var translationSource: AITranslationModelSource {
        AITranslationModelSource(rawValue: translationSourceRaw) ?? AIIMEPreferences.translationModelSource
    }
    private var isLocal: Bool { candidateSource != .api }
    private var status: AISettingsStatus {
        if isLocal {
            return .local(enabled: localModels.enabled, supported: localModels.supported,
                          model: localModels.selectedModel,
                          installed: localModels.selectedID.map { localModels.transfers[$0] == .installed } ?? false,
                          state: localModels.serviceState)
        }
        return .online(enabled: aiAllowed, profile: profiles.activeProfile)
    }
    private var localStatus: AISettingsStatus {
        .local(enabled: localModels.enabled, supported: localModels.supported,
               model: localModels.selectedModel,
               installed: localModels.selectedID.map { localModels.transfers[$0] == .installed } ?? false,
               state: localModels.serviceState)
    }
    private var candidateDetail: String {
        if (candidateSource == .local || candidateSource == .jev),
           localModels.selectedModel?.supportsCandidates == false {
            return "\(localModels.selectedModel?.name ?? "当前模型")专用于翻译，当前使用基础拼音候选。启用 Ni Lite 可恢复本地 AI 补全。"
        }
        return switch candidateSource {
        case .off:
            "普通拼音候选照常使用。"
        case .local:
            "\(localModels.selectedModel?.name ?? "未安装本地模型") · \(localStatus.title)"
        case .jev:
            "\(localModels.selectedModel?.name ?? "未安装本地模型") · \(localStatus.title) · \(jevKeyConfigured ? "Jev 联网复核" : "待添加 Jev 密钥")"
        case .api:
            "\(profiles.activeProfile.model.isEmpty ? "待填写模型" : profiles.activeProfile.model) · \(status.title) · 可能产生费用"
        }
    }
    private var translationDetail: String {
        switch translationSource {
        case .local:
            return "\(localModels.selectedModel?.name ?? "未安装本地模型") · \(localStatus.title)"
        case .api:
            let model = profiles.activeProfile.translationModel.isEmpty
                ? profiles.activeProfile.model : profiles.activeProfile.translationModel
            let name = model.isEmpty ? "待填写模型" : model
            let state = model.isEmpty ? "待配置" : (aiAllowed ? "按需连接" : "未启用")
            return "\(name) · \(state) · 可能产生费用"
        case .system:
            return SystemTranslationService.isAvailable
                ? "优先词典，使用已安装的 macOS 离线语言包"
                : "当前系统不支持离线翻译，词典仍可用"
        }
    }
    private var candidateNeedsSetup: Bool {
        if (candidateSource == .local || candidateSource == .jev), localModels.selectedModel?.supportsCandidates == false {
            return false
        }
        return candidateSource != .off
            && (status.availability != .ready && status.availability != .configured
                || candidateSource == .jev && !jevKeyConfigured)
    }
    private var translationNeedsSetup: Bool {
        switch translationSource {
        case .local: return localStatus.availability != .ready
        case .api:
            let model = profiles.activeProfile.translationModel.isEmpty
                ? profiles.activeProfile.model : profiles.activeProfile.translationModel
            return model.isEmpty || !aiAllowed
        case .system: return false
        }
    }

    var body: some View {
        SettingsPage(title: "AI", contentAlignment: .leading, contentPadding: 0) {
            Form {
                currentService
                Section {
                    expansionButton("其他设置", expanded: $otherSettingsExpanded)
                }
                if otherSettingsExpanded {
                    featureSection
                    dictionarySection
                    advancedSection
                }
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)
        }
        .sheet(isPresented: $showModelManagement) {
            modelManagementSheet
        }
        .task {
            localModels.startIfNeeded()
            localModels.refreshInstalled()
            refreshJevKeyState()
        }
        .onChange(of: candidateSourceRaw) { _, _ in refreshJevKeyState() }
        .onChange(of: localModels.selectedID) { _, _ in updateLocalRuntime() }
        .onChange(of: showModelManagement) { _, shown in
            if !shown {
                localModels.refreshInstalled()
                refreshJevKeyState()
            }
        }
    }

    private func updateLocalRuntime() {
        let needsCandidates = (candidateSource == .local || candidateSource == .jev)
            && localModels.selectedModel?.supportsCandidates != false
        let needsLocalModel = needsCandidates || translationSource == .local
        if !needsLocalModel {
            localModels.setEnabled(false)
        } else if !localModels.enabled && !localModels.installedModels.isEmpty {
            localModels.setEnabled(true)
        }
    }

    private var currentService: some View {
        Group {
        Section("智能候选") {
            Picker("补全方式", selection: Binding(
                get: { candidateSource },
                set: { source in
                    candidateSourceRaw = source.rawValue
                    if source == .api {
                        candidateReferenceEnabled = true
                        aiAllowed = true
                    } else if source == .local || source == .jev {
                        localModels.setCandidateEnhancement(true)
                    }
                    updateLocalRuntime()
                }
            )) {
                Text("关闭 AI 补全").tag(AICandidateModelSource.off)
                Text("本地").tag(AICandidateModelSource.local)
                Text("本地 + Jev 复核").tag(AICandidateModelSource.jev)
                Text("API · \(profiles.activeProfile.name)").tag(AICandidateModelSource.api)
            }
            .accessibilityIdentifier("ai-candidate-model-picker")
            Picker("AI 候选位置", selection: Binding(
                get: { AICandidatePlacementPolicy.position(candidatePosition, pageSize: min(max(pageSize, 3), 9)) },
                set: { candidatePosition = $0 }
            )) {
                ForEach(1...min(max(pageSize, 3), 9), id: \.self) { Text("第 \($0) 位").tag($0) }
            }
            .accessibilityIdentifier("ai-candidate-position")
            Text(candidateDetail).font(.caption).foregroundStyle(.secondary)
            if candidateNeedsSetup {
                Button(candidateSource == .jev && !jevKeyConfigured && localStatus.availability == .ready
                       ? "添加 Jev 密钥…" : "完成候选设置…") {
                    showModelManagement = true
                }
                .accessibilityIdentifier("ai-candidate-setup")
            }
            if candidateSource == .jev && localModels.selectedModel?.supportsCandidates != false {
                Text("本地模型生成新词，Jev 联网判断是否显示。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Section("翻译") {
            Picker("翻译模型", selection: Binding(
                get: { translationSource },
                set: { source in
                    translationSourceRaw = source.rawValue
                    if source == .api { aiAllowed = true }
                    updateLocalRuntime()
                }
            )) {
                Text("词典与系统离线").tag(AITranslationModelSource.system)
                Text("本地模型").tag(AITranslationModelSource.local)
                Text("API · \(profiles.activeProfile.name)").tag(AITranslationModelSource.api)
            }
            .accessibilityIdentifier("ai-translation-model-picker")
            Text(translationDetail).font(.caption).foregroundStyle(.secondary)
            if translationNeedsSetup {
                Button("完成翻译设置…") { showModelManagement = true }
                    .accessibilityIdentifier("ai-translation-setup")
            }

            if (isLocal || translationSource == .local) && localModels.serviceState == .loading {
                LocalModelStartupProgressView(stage: localModels.startupStage)
            }
            if (isLocal || translationSource == .local), case let .failed(message) = localModels.serviceState {
                HStack(alignment: .top, spacing: 12) {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("重试") { localModels.setEnabled(true) }.controlSize(.small)
                }
            }
        }
        Section {
            Button {
                showModelManagement = true
            } label: {
                HStack {
                    Text("管理模型与密钥")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ai-manage-models")
        }
        }
    }

    private var featureSection: some View {
        Section("候选释义") {
            if translationSource == .api {
                Toggle(isOn: $automaticTranslationNetworkEnabled) {
                    featureLabel("联网补全缺失释义", detail: "词典与缓存没有释义时才请求当前翻译 API")
                }
                .accessibilityIdentifier("ai-translation-enrichment-toggle")
            } else if translationSource == .local {
                Text("词典与缓存没有释义时，可由本地模型补全。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("优先使用词典、缓存和已安装的离线语言包。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SettingsHelp("功能说明") {
                Text("AI 有结果时显示在选定位置，无结果时仍可按数字选择普通候选。")
                Text("候选释义优先使用词典、记忆与缓存；只对缺失的释义尝试翻译补全。")
                Text("隐藏双语释义不会关闭主动翻译。主动翻译可通过 \(shortcutTitle) 或 ⇧ Tab 触发。")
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
            if translationSource != .system {
                Toggle(isOn: $systemTranslationEnabled) {
                    featureLabel("额外尝试 macOS 离线翻译", detail: SystemTranslationService.isAvailable
                                 ? "需要已安装的语言包" : "需要 macOS 26 或更新版本")
                }
                .accessibilityIdentifier("ai-system-translation-toggle")
                .disabled(!SystemTranslationService.isAvailable)
            }
            if #available(macOS 26.0, *) {
                DisclosureGroup("管理离线语言包") {
                    OfflineTranslationLanguagePackView()
                        .disabled(!systemTranslationEnabled && translationSource != .system)
                }
            }
        }
    }

    private var advancedSection: some View {
        Section {
            DisclosureGroup("更多选项") {
                if candidateSource == .api || translationSource == .api {
                    Toggle("手动 AI 请求前确认", isOn: $confirmBeforeSending).disabled(!aiAllowed)
                }
                Picker("AI 可用上下文", selection: $contextScope) {
                    ForEach(AIContextScope.availableCases) { scope in Text(scope.title).tag(scope.rawValue) }
                }
                SettingsHelp("内容与学习说明") {
                    Text(contextScopeDescription)
                    Text("本地模型在本机处理；Jev 审核和 API 模型会联网。手动请求确认适用于 Tab / Shift-Tab。")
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

    private var modelManagementSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("模型与密钥").font(.title2).fontWeight(.semibold)
                Spacer()
                Button("完成") { showModelManagement = false }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            Form {
                LocalModelsSettingsSection()
                AIServiceSettingsSection(profileStore: profiles)
                JevCandidateReviewSettingsSection()
            }
            .formStyle(.grouped)
        }
        .frame(width: 760, height: 640)
        .accessibilityIdentifier("ai-model-management-sheet")
    }

    private func refreshJevKeyState() {
        guard candidateSource == .jev, localModels.selectedModel?.supportsCandidates != false else { return }
        Task {
            let key = try? await AIIMEKeychain.inputJevAPIKeyWhenReady()
            guard !Task.isCancelled, candidateSource == .jev else { return }
            jevKeyConfigured = !(key ?? "").isEmpty
        }
    }

    private func featureLabel(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func expansionButton(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: expanded.wrappedValue ? "chevron.up" : "chevron.down")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(title == "其他设置" ? "ai-other-settings" : "ai-add-model")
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
