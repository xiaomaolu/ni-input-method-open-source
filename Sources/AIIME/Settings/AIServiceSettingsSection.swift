import AIIMEAI
import SwiftUI

private enum AIServiceConnectionState: Equatable {
    case idle
    case testing
    case success(milliseconds: Int)
    case failure(String)
}

struct AIServiceSettingsSection: View {
    @Binding var aiAllowed: Bool

    @StateObject private var profileStore = AIServiceProfilesStore()
    @State private var isEditorExpanded = false
    @State private var apiKey = ""
    @State private var keychainMessage = ""
    @State private var connectionState = AIServiceConnectionState.idle
    @State private var connectionTask: Task<Void, Never>?

    private var selectedProvider: AIProvider {
        profileStore.activeProfile.provider
    }

    var body: some View {
        Section("服务") {
            Toggle(isOn: $aiAllowed) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("当前服务")
                    Text(currentServiceSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent("已有服务") {
                HStack(spacing: 8) {
                    Picker("", selection: activeProfileIDBinding) {
                        ForEach(profileStore.profiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    .labelsHidden()
                    .frame(minWidth: 220)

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
                    ForEach(AIProvider.allCases) { provider in
                        Button(provider.title) {
                            addProfile(provider)
                        }
                    }
                } label: {
                    Label("选择平台", systemImage: "plus.circle")
                }
            }

            DisclosureGroup(isExpanded: $isEditorExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    serviceEditor
                    connectionResult
                    if !keychainMessage.isEmpty {
                        Text(keychainMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 10)
            } label: {
                Label("编辑当前服务", systemImage: "slider.horizontal.3")
            }

            Text("配置会自动保存；每个服务的 API Key 分别保存在 macOS 钥匙串。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear {
            loadAPIKeyForActiveProfile()
        }
        .onDisappear {
            connectionTask?.cancel()
            connectionTask = nil
        }
        .onChange(of: profileStore.activeProfileID) { _, _ in
            loadAPIKeyForActiveProfile()
            resetConnectionResult()
        }
        .onChange(of: profileStore.activeProfile) { _, _ in
            resetConnectionResult()
        }
        .onChange(of: apiKey) { _, _ in resetConnectionResult() }
    }

    @ViewBuilder
    private var serviceEditor: some View {
        LabeledContent("配置名称") {
            TextField("配置名称", text: profileBinding(\.name))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 320)
        }

        LabeledContent("提供方") {
            Picker("", selection: providerBinding) {
                ForEach(AIProvider.allCases) { provider in
                    Text(provider.title).tag(provider)
                }
            }
            .labelsHidden()
            .frame(minWidth: 320)
        }

        LabeledContent("接口地址") {
            TextField("接口地址", text: profileBinding(\.endpoint))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 320)
        }

        LabeledContent("候选模型") {
            TextField(
                "候选模型",
                text: profileBinding(\.model),
                prompt: Text(modelPrompt)
            )
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 320)
        }

        LabeledContent("翻译模型") {
            TextField(
                "翻译模型",
                text: profileBinding(\.translationModel),
                prompt: Text("可选；留空沿用候选模型")
            )
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 320)
        }

        LabeledContent(selectedProvider.requiresAPIKey ? "API Key" : "API Key（可选）") {
            HStack(spacing: 8) {
                SecureField("保存在 macOS 钥匙串", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 230)
                Button("保存") {
                    saveAPIKey()
                }
            }
        }

        HStack(spacing: 10) {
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

            Text("远程服务使用 HTTPS；Ollama 可使用本机 HTTP。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var currentServiceSummary: String {
        let profile = profileStore.activeProfile
        let model = profile.model.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return model.isEmpty
            ? "\(profile.name) · \(profile.provider.title)"
            : "\(profile.name) · \(model)"
    }

    private var modelPrompt: String {
        switch selectedProvider {
        case .openAICompatible:
            "填写 OpenAI 模型 ID"
        case .deepSeek:
            "例如 deepseek-v4-flash"
        case .groq:
            "填写 Groq 模型 ID"
        case .openRouter:
            "例如 provider/model"
        case .ollama:
            "填写本机已安装的模型"
        case .custom:
            "填写服务支持的模型 ID"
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
            set: { profileStore.applyProvider($0) }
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
                ? "已移除当前服务的 Key"
                : "Key 已安全保存"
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
}
