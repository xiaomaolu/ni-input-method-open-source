import AIIMEAI
import SwiftUI

private enum APIConnectionState: Equatable {
    case idle
    case testing
    case success(milliseconds: Int)
    case failure(String)
}

struct AISettingsView: View {
    @AppStorage(AIIMEPreferences.Key.aiAllowed)
    private var aiAllowed = false
    @AppStorage(AIIMEPreferences.Key.aiCandidateReferenceEnabled)
    private var candidateReferenceEnabled = true
    @AppStorage(AIIMEPreferences.Key.aiTranslationEnabled)
    private var translationEnabled = true
    @AppStorage(AIIMEPreferences.Key.aiSystemTranslationEnabled)
    private var systemTranslationEnabled = true
    @AppStorage(AIIMEPreferences.Key.aiAutomaticTranslationNetworkEnabled)
    private var automaticTranslationNetworkEnabled = false
    @AppStorage(AIIMEPreferences.Key.aiProvider)
    private var provider = AIProvider.openAICompatible.rawValue
    @AppStorage(AIIMEPreferences.Key.aiEndpoint)
    private var endpoint = "https://api.openai.com/v1"
    @AppStorage(AIIMEPreferences.Key.aiModel)
    private var model = ""
    @AppStorage(AIIMEPreferences.Key.aiTranslationModel)
    private var translationModel = ""
    @AppStorage(AIIMEPreferences.Key.aiContextScope)
    private var contextScope = AIContextScope.composition.rawValue
    @AppStorage(AIIMEPreferences.Key.aiConfirmBeforeSending)
    private var confirmBeforeSending = true

    @State private var apiKey = ""
    @State private var keychainMessage = ""
    @State private var didLoadKey = false
    @State private var connectionState = APIConnectionState.idle
    @State private var connectionTask: Task<Void, Never>?

    private var selectedProvider: AIProvider {
        AIProvider(rawValue: provider) ?? .openAICompatible
    }

    var body: some View {
        SettingsPage(
            title: "AI",
            subtitle: "本地第 1 候选保持不变；AI 候选固定在第 2 位，翻译只逐项补注。"
        ) {
            Form {
                Section("联网权限") {
                    Toggle("允许联网 AI 增强", isOn: $aiAllowed)
                    Toggle("手动快捷键请求前确认", isOn: $confirmBeforeSending)
                        .disabled(!aiAllowed)
                    Picker("允许的内容", selection: $contextScope) {
                        ForEach(AIContextScope.availableCases) { scope in
                            Text(scope.title).tag(scope.rawValue)
                        }
                    }
                    Text(
                        !aiAllowed
                            ? "联网 AI 已关闭；双语候选仍会使用本地记忆、内置词典和已安装的 macOS 离线翻译。"
                            : confirmBeforeSending
                            ? "确认只适用于 Tab / Shift-Tab 等手动请求。下方的“自动 AI 候选”和“AI 翻译补缺”是独立的明确授权。"
                            : "手动快捷键可直接发起请求；自动功能仍受各自开关控制。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Section("AI 候选") {
                    Toggle(isOn: $candidateReferenceEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("自动 AI 候选")
                            Text("输入停顿约 0.3 秒后生成 1 项，用小 Ni 图标标记。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("AI 候选位置") {
                        Text("固定为第 2 个候选")
                            .foregroundStyle(.secondary)
                    }
                    Text("第 1 位永远保留给本地算法候选；AI 结果只在第 2 位显示，旧版保存的位置也会自动纠正。开启下方双语释义后，AI 候选会同步显示对应翻译。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("候选翻译与翻译输入") {
                    Toggle(isOn: $translationEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("显示中英双语释义")
                            Text("当前页每个候选都尝试显示对应翻译，无需按 Tab。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("用 macOS 离线翻译补缺", isOn: $systemTranslationEnabled)
                    if #available(macOS 26.0, *) {
                        OfflineTranslationLanguagePackView()
                            .disabled(!systemTranslationEnabled)
                    }
                    Toggle(
                        "AI 翻译补缺（流式）",
                        isOn: $automaticTranslationNetworkEnabled
                    )
                        .disabled(!aiAllowed)
                    Text("候选释义和翻译输入模式共用同一顺序：用户记忆 → 本地词典 → 本机缓存 → macOS 离线翻译 → AI 翻译。已有结果立即出现，其余项逐渐补上。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("关闭“显示中英双语释义”只会隐藏普通候选下方的翻译，不会关闭独立的翻译输入模式。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text("候选页的 AI 补缺会合并为一次请求；翻译输入只发送当前待翻译内容。结果存入本机缓存，失败项不会立即反复请求。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text("翻译输入会优先使用 OpenAI 兼容 SSE 流式输出；接口不支持时自动回退为完整响应。macOS 离线译文会用短分段平滑显示。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                Section("服务") {
                    Picker("提供方", selection: $provider) {
                        ForEach(AIProvider.allCases) { item in
                            Text(item.title).tag(item.rawValue)
                        }
                    }
                    TextField("接口地址", text: $endpoint)
                        .textFieldStyle(.roundedBorder)
                    TextField("模型名称", text: $model, prompt: Text("例如 gpt-5-mini"))
                        .textFieldStyle(.roundedBorder)
                    TextField(
                        "翻译模型（可选）",
                        text: $translationModel,
                        prompt: Text("留空则沿用模型名称")
                    )
                    .textFieldStyle(.roundedBorder)
                    Text("翻译输入可以单独选择首 token 更快的轻量模型，不影响 AI 候选所用模型。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("输入法场景建议选择低延迟、非深度思考模型；接口或模型越慢，Ni 只会保留本地候选而不阻塞输入。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LabeledContent(selectedProvider.requiresAPIKey ? "API Key" : "API Key（可选）") {
                        HStack {
                            SecureField("保存在 macOS 钥匙串", text: $apiKey)
                                .textFieldStyle(.roundedBorder)
                                .frame(minWidth: 220)
                            Button("保存") {
                                saveAPIKey()
                            }
                        }
                    }
                    if !keychainMessage.isEmpty {
                        Text(keychainMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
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

                        Text("使用当前表单内容，不会自动保存 Key")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    connectionResult
                }

                Section {
                    Label(
                        "接口地址、模型和偏好保存在本机；API Key 单独存入 macOS 钥匙串。接口地址可填 /v1 基地址或完整的 /chat/completions 地址。",
                        systemImage: "lock.shield"
                    )
                    .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
        .onAppear {
            if contextScope == AIContextScope.currentSentence.rawValue {
                contextScope = AIContextScope.composition.rawValue
            }
            loadAPIKeyIfNeeded()
        }
        .onDisappear {
            connectionTask?.cancel()
            connectionTask = nil
        }
        .onChange(of: provider) { _, newValue in
            resetConnectionResult()
            if newValue == AIProvider.ollama.rawValue {
                endpoint = "http://127.0.0.1:11434/v1"
            } else if endpoint.isEmpty || endpoint.contains("127.0.0.1:11434") {
                endpoint = "https://api.openai.com/v1"
            }
        }
        .onChange(of: endpoint) { _, _ in resetConnectionResult() }
        .onChange(of: model) { _, _ in resetConnectionResult() }
        .onChange(of: translationModel) { _, _ in resetConnectionResult() }
        .onChange(of: apiKey) { _, _ in resetConnectionResult() }
    }

    @ViewBuilder
    private var connectionResult: some View {
        switch connectionState {
        case .idle, .testing:
            EmptyView()
        case let .success(milliseconds):
            Label(
                "连接成功（\(milliseconds) ms）：授权、地址和模型均可用",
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

    private func loadAPIKeyIfNeeded() {
        guard !didLoadKey else { return }
        didLoadKey = true
        do {
            apiKey = try AIIMEKeychain.readAPIKey()
        } catch {
            keychainMessage = error.localizedDescription
        }
    }

    private func saveAPIKey() {
        do {
            try AIIMEKeychain.saveAPIKey(apiKey)
            keychainMessage = apiKey.isEmpty ? "已从钥匙串移除" : "已安全保存到钥匙串"
        } catch {
            keychainMessage = error.localizedDescription
        }
    }

    private func startConnectionTest() {
        connectionTask?.cancel()
        connectionState = .testing
        let configuration = AIServiceConfiguration(
            endpoint: endpoint,
            model: model,
            apiKey: apiKey,
            requiresAPIKey: selectedProvider.requiresAPIKey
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
