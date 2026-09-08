import AIIMEAI
import SwiftUI

private enum AIServiceConnectionState: Equatable {
    case idle
    case testing
    case success(milliseconds: Int)
    case failure(String)
}

private enum AIModelDiscoveryState: Equatable {
    case idle
    case loading
    case loaded(Int)
    case failure(String)
}

struct AIServiceSettingsSection: View {
    private static let editorLabelWidth: CGFloat = 112
    private static let internationalProviders: [AIProvider] = [
        .openAICompatible, .anthropic, .googleGemini,
    ]
    private static let mainlandChinaProviders: [AIProvider] = [
        .deepSeek, .volcengineArk, .moonshot, .zhipu,
        .alibabaBailian, .minimax, .siliconFlow,
    ]
    private static let gatewayAndLocalProviders: [AIProvider] = [
        .groq, .openRouter, .ollama,
    ]

    @ObservedObject var profileStore: AIServiceProfilesStore
    @State private var isEditorExpanded = false
    @State private var apiKey = ""
    @State private var keychainMessage = ""
    @State private var connectionState = AIServiceConnectionState.idle
    @State private var connectionTask: Task<Void, Never>?
    @State private var discoveredModels: [String] = []
    @State private var modelDiscoveryState = AIModelDiscoveryState.idle
    @State private var modelDiscoveryTask: Task<Void, Never>?
    @State private var modelDiscoveryRequestID = UUID()

    private var selectedProvider: AIProvider {
        profileStore.activeProfile.provider
    }

    var body: some View {
        Section("接口服务管理") {
            LabeledContent("已有服务") {
                HStack(spacing: 8) {
                    Picker("", selection: activeProfileIDBinding) {
                        ForEach(profileStore.profiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 240)

                    Menu {
                        Button {
                            duplicateActiveProfile()
                        } label: {
                            Label("复制当前服务", systemImage: "doc.on.doc")
                        }
                        Divider()
                        Button(role: .destructive) {
                            deleteActiveProfile()
                        } label: {
                            Label("删除当前服务", systemImage: "trash")
                        }
                        .disabled(profileStore.profiles.count <= 1)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("管理当前服务")
                }
            }

            LabeledContent("添加服务") {
                Menu {
                    Section("国际平台") {
                        ForEach(Self.internationalProviders) { provider in
                            addProviderButton(provider)
                        }
                    }
                    Section("国内平台") {
                        ForEach(Self.mainlandChinaProviders) { provider in
                            addProviderButton(provider)
                        }
                    }
                    Section("聚合与本地") {
                        ForEach(Self.gatewayAndLocalProviders) { provider in
                            addProviderButton(provider)
                        }
                    }
                    Divider()
                    addProviderButton(.custom)
                } label: {
                    Label("选择平台", systemImage: "plus.circle")
                }
            }

            DisclosureGroup(isExpanded: $isEditorExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    serviceEditor
                }
                .padding(.top, 10)
            } label: {
                Label("编辑当前服务", systemImage: "slider.horizontal.3")
            }
        }
        .onDisappear {
            connectionTask?.cancel()
            connectionTask = nil
            modelDiscoveryTask?.cancel()
            modelDiscoveryTask = nil
        }
        .onChange(of: profileStore.activeProfileID) { _, _ in
            resetModelDiscovery()
            apiKey = ""
            keychainMessage = ""
            resetConnectionResult()
            if isEditorExpanded {
                loadAPIKeyForActiveProfile()
                startModelDiscovery(reportFailure: false)
            }
        }
        .onChange(of: profileStore.activeProfile) { _, _ in
            resetConnectionResult()
        }
        .onChange(of: apiKey) { _, _ in resetConnectionResult() }
        .onChange(of: isEditorExpanded) { _, expanded in
            if expanded {
                // Viewing/downloading local models must not read cloud keys
                // or block the settings window on a Keychain access prompt.
                loadAPIKeyForActiveProfile()
                startModelDiscovery(reportFailure: false)
            }
        }
    }

    @ViewBuilder
    private var serviceEditor: some View {
        serviceEditorRow("配置名称") {
            TextField(
                "",
                text: profileBinding(\.name),
                prompt: Text("例如 Kimi")
            )
                .labelsHidden()
                .accessibilityLabel("配置名称")
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: .infinity)
        }

        serviceEditorRow("提供方") {
            Picker("", selection: providerBinding) {
                ForEach(AIProvider.allCases.filter { $0 != .niLocal }) { provider in
                    Text(provider.title).tag(provider)
                }
            }
            .labelsHidden()
            .accessibilityLabel("提供方")
            .frame(maxWidth: .infinity, alignment: .trailing)
        }

        serviceEditorRow("接口地址") {
            TextField(
                "",
                text: profileBinding(\.endpoint),
                prompt: Text("https://…")
            )
                .labelsHidden()
                .accessibilityLabel("接口地址")
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: .infinity)
        }

        serviceEditorRow("候选模型") {
            HStack(spacing: 8) {
                ModelAutocompleteField(
                    text: profileBinding(\.model),
                    suggestions: modelSuggestions,
                    prompt: modelPrompt
                )
                .frame(maxWidth: .infinity, minHeight: 24)

                Button {
                    startModelDiscovery(reportFailure: true)
                } label: {
                    if modelDiscoveryState == .loading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: modelDiscoveryButtonSymbol)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(modelDiscoveryState == .loading)
                .help(modelDiscoveryHelp)
                .accessibilityLabel("刷新可用模型")
            }
        }

        serviceEditorRow("翻译模型") {
            TextField(
                "",
                text: profileBinding(\.translationModel),
                prompt: Text("可选；留空沿用候选模型")
            )
            .labelsHidden()
            .accessibilityLabel("翻译模型")
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: .infinity)
        }

        serviceEditorRow(
            selectedProvider.requiresAPIKey ? "API Key" : "API Key（可选）"
        ) {
            HStack(spacing: 8) {
                SecureField(
                    "",
                    text: $apiKey,
                    prompt: Text("输入 API Key")
                )
                    .labelsHidden()
                    .accessibilityLabel("API Key")
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity)
                    .onSubmit(saveAPIKey)
                Button("保存") {
                    saveAPIKey()
                }
                .help("将当前服务的 API Key 保存到系统钥匙串")
            }
        }

        serviceEditorRow("") {
            HStack(spacing: 12) {
                Button {
                    startConnectionTest()
                } label: {
                    if connectionState == .testing {
                        HStack(spacing: 7) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在测试…")
                        }
                    } else {
                        Label("测试连接", systemImage: "network")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(connectionState == .testing)

                connectionResult
                Spacer(minLength: 0)
            }
        }

        serviceEditorRow("") {
            Text("远程服务使用 HTTPS；Ollama 可使用本机 HTTP。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        if !keychainMessage.isEmpty {
            serviceEditorRow("") {
                Text(keychainMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func serviceEditorRow<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            if title.isEmpty {
                Color.clear
                    .frame(width: Self.editorLabelWidth, height: 1)
                    .accessibilityHidden(true)
            } else {
                Text(title)
                    .frame(width: Self.editorLabelWidth, alignment: .leading)
            }
            content()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity)
    }

    private var modelPrompt: String {
        switch selectedProvider {
        case .openAICompatible:
            "填写 OpenAI 模型 ID"
        case .anthropic:
            "例如 claude-haiku-4-5-20251001"
        case .googleGemini:
            "例如 gemini-3.7-flash"
        case .deepSeek:
            "例如 deepseek-v4-flash"
        case .volcengineArk:
            "填写模型 ID 或推理接入点 ID"
        case .moonshot:
            "例如 kimi-k3"
        case .zhipu:
            "例如 glm-5-turbo"
        case .alibabaBailian:
            "例如 qwen3.7-flash"
        case .minimax:
            "例如 MiniMax-M2.7-highspeed"
        case .siliconFlow:
            "例如 deepseek-ai/DeepSeek-V4-Flash"
        case .groq:
            "填写 Groq 模型 ID"
        case .openRouter:
            "例如 provider/model"
        case .ollama, .niLocal:
            "填写本机已安装的模型"
        case .custom:
            "填写服务支持的模型 ID"
        }
    }

    private var modelSuggestions: [String] {
        var seen = Set<String>()
        return (selectedProvider.bundledModelSuggestions + discoveredModels)
            .filter { seen.insert($0).inserted }
    }

    private var modelDiscoveryButtonSymbol: String {
        if case .failure = modelDiscoveryState {
            return "exclamationmark.triangle"
        }
        return "arrow.clockwise"
    }

    private var modelDiscoveryHelp: String {
        switch modelDiscoveryState {
        case .idle:
            "自动读取当前服务可用的模型，也可以直接输入自定义模型 ID"
        case .loading:
            "正在读取模型列表"
        case let .loaded(count):
            "已读取 \(count) 个可用模型；点击重新加载"
        case let .failure(message):
            "模型列表读取失败：\(message)；仍可手动输入"
        }
    }

    @ViewBuilder
    private func addProviderButton(_ provider: AIProvider) -> some View {
        Button(provider.title) {
            addProfile(provider)
        }
    }

    private var activeProfileIDBinding: Binding<UUID> {
        Binding(
            get: { profileStore.activeProfileID },
            set: { profileStore.select($0) }
        )
    }

    private var providerBinding: Binding<AIProvider> {
        Binding(
            get: { profileStore.activeProfile.provider },
            set: {
                profileStore.applyProvider($0)
                resetModelDiscovery()
                if isEditorExpanded {
                    startModelDiscovery(reportFailure: false)
                }
            }
        )
    }

    private func profileBinding<Value>(
        _ keyPath: WritableKeyPath<AIServiceProfile, Value>
    ) -> Binding<Value> {
        Binding(
            get: { profileStore.activeProfile[keyPath: keyPath] },
            set: { profileStore.updateActive(keyPath, to: $0) }
        )
    }

    @ViewBuilder
    private var connectionResult: some View {
        switch connectionState {
        case .idle, .testing:
            EmptyView()
        case let .success(milliseconds):
            Label(
                "连接成功（\(milliseconds) ms）",
                systemImage: "checkmark.circle.fill"
            )
            .font(.caption)
            .foregroundStyle(.green)
        case let .failure(message):
            Label(message, systemImage: "xmark.octagon.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func loadAPIKeyForActiveProfile() {
        keychainMessage = ""
        do {
            apiKey = try AIIMEKeychain.readAPIKey(
                profileID: profileStore.activeProfileID
            )
        } catch {
            apiKey = ""
            keychainMessage = error.localizedDescription
        }
    }

    private func saveAPIKey() {
        do {
            try AIIMEKeychain.saveAPIKey(
                apiKey,
                profileID: profileStore.activeProfileID
            )
            keychainMessage = apiKey.isEmpty
                ? "已移除 Key"
                : ""
            if isEditorExpanded, !apiKey.isEmpty {
                startModelDiscovery(reportFailure: false)
            }
        } catch {
            keychainMessage = error.localizedDescription
        }
    }

    private func addProfile(_ provider: AIProvider) {
        _ = profileStore.add(provider)
        apiKey = ""
        keychainMessage = ""
        isEditorExpanded = true
    }

    private func duplicateActiveProfile() {
        let identifiers = profileStore.duplicateActive()
        do {
            let sourceKey = try AIIMEKeychain.readAPIKey(
                profileID: identifiers.sourceID
            )
            if !sourceKey.isEmpty {
                try AIIMEKeychain.saveAPIKey(
                    sourceKey,
                    profileID: identifiers.newID
                )
            }
            apiKey = sourceKey
            keychainMessage = "已复制当前服务"
        } catch {
            apiKey = ""
            keychainMessage = "服务已复制，但 Key 复制失败：\(error.localizedDescription)"
        }
        isEditorExpanded = true
    }

    private func deleteActiveProfile() {
        guard let removedID = profileStore.deleteActive() else { return }
        do {
            try AIIMEKeychain.deleteAPIKey(profileID: removedID)
            loadAPIKeyForActiveProfile()
            keychainMessage = "已删除服务"
        } catch {
            loadAPIKeyForActiveProfile()
            keychainMessage = "服务已删除，但旧 Key 清理失败：\(error.localizedDescription)"
        }
    }

    private func startConnectionTest() {
        connectionTask?.cancel()
        connectionState = .testing
        let profile = profileStore.activeProfile
        let configuration = AIServiceConfiguration(
            endpoint: profile.endpoint,
            model: profile.model,
            apiKey: apiKey,
            requiresAPIKey: selectedProvider.requiresAPIKey,
            provider: selectedProvider
        )
        connectionTask = Task { @MainActor in
            let startedAt = Date()
            do {
                _ = try await OpenAICompatibleClient(
                    configuration: configuration
                ).testConnection()
                guard !Task.isCancelled else { return }
                let milliseconds = max(
                    1,
                    Int(Date().timeIntervalSince(startedAt) * 1_000)
                )
                connectionState = .success(milliseconds: milliseconds)
            } catch is CancellationError {
                connectionState = .idle
            } catch {
                guard !Task.isCancelled else { return }
                connectionState = .failure(
                    String(error.localizedDescription.prefix(300))
                )
            }
            connectionTask = nil
        }
    }

    private func resetConnectionResult() {
        guard connectionState != .idle else { return }
        connectionTask?.cancel()
        connectionTask = nil
        connectionState = .idle
    }

    private func resetModelDiscovery() {
        modelDiscoveryTask?.cancel()
        modelDiscoveryTask = nil
        modelDiscoveryRequestID = UUID()
        discoveredModels = []
        modelDiscoveryState = .idle
    }

    private func startModelDiscovery(reportFailure: Bool) {
        modelDiscoveryTask?.cancel()
        modelDiscoveryTask = nil
        let requestID = UUID()
        modelDiscoveryRequestID = requestID
        let profile = profileStore.activeProfile
        let profileID = profile.id
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profile.endpoint.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty else {
            if reportFailure {
                modelDiscoveryState = .failure("请先填写接口地址")
            }
            return
        }
        guard !profile.provider.requiresAPIKey || !trimmedKey.isEmpty else {
            if reportFailure {
                modelDiscoveryState = .failure("请先保存 API Key")
            }
            return
        }

        modelDiscoveryState = .loading
        let configuration = AIServiceConfiguration(
            endpoint: profile.endpoint,
            model: profile.model,
            apiKey: trimmedKey,
            requiresAPIKey: profile.provider.requiresAPIKey,
            provider: profile.provider
        )
        modelDiscoveryTask = Task { @MainActor in
            do {
                let values = try await OpenAICompatibleClient(
                    configuration: configuration
                ).listModels()
                guard
                    !Task.isCancelled,
                    modelDiscoveryRequestID == requestID,
                    profileStore.activeProfileID == profileID
                else {
                    return
                }
                discoveredModels = values
                modelDiscoveryState = .loaded(values.count)
            } catch is CancellationError {
                if
                    modelDiscoveryRequestID == requestID,
                    profileStore.activeProfileID == profileID
                {
                    modelDiscoveryState = .idle
                }
            } catch {
                guard
                    !Task.isCancelled,
                    modelDiscoveryRequestID == requestID,
                    profileStore.activeProfileID == profileID
                else {
                    return
                }
                modelDiscoveryState = reportFailure
                    ? .failure(String(error.localizedDescription.prefix(160)))
                    : .idle
            }
            if modelDiscoveryRequestID == requestID {
                modelDiscoveryTask = nil
            }
        }
    }
}
