import AIIMEAI
import SwiftUI

struct JevCandidateReviewSettingsSection: View {
    @AppStorage(AIIMEPreferences.Key.aiCandidateModelSource)
    private var candidateSourceRaw = ""
    @AppStorage(AIIMEPreferences.Key.jevIncludeContext)
    private var includeContext = true
    @State private var expanded = false
    @State private var apiKey = ""
    @State private var status = ""
    @State private var testing = false

    var body: some View {
        Section("Jev 复核") {
            Text("用于“本地 + Jev 复核”：本地模型生成新词，Jev 判断是否显示。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("发送光标前短句（最多 40 字）", isOn: $includeContext)
                .accessibilityIdentifier("jev-context-toggle")
            Text("Jev 会联网发送当前拼音、最多 4 个本地候选和新 AI 候选。只有选中新词且置信度达到 75% 才显示。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            DisclosureGroup("TypeSafe API Key", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 10) {
                    SecureField("TypeSafe API Key", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("jev-api-key")
                    HStack {
                        Button("保存密钥") { saveKey() }
                            .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("测试连接") { testConnection() }
                            .disabled(testing)
                        Button("移除密钥", role: .destructive) { removeKey() }
                        Spacer(minLength: 0)
                        Link("获取密钥", destination: URL(string: "https://console.typesafe.ai/keys")!)
                    }
                    .controlSize(.small)
                    if !status.isEmpty {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("jev-connection-status")
                    }
                }
                .padding(.top, 8)
            }
            .onChange(of: expanded) { _, isExpanded in
                if isExpanded { loadKey() }
            }
        }
    }

    private func loadKey() {
        do {
            apiKey = try AIIMEKeychain.readJevAPIKey()
            status = apiKey.isEmpty ? "尚未保存密钥" : "密钥已保存在 macOS 钥匙串"
        } catch {
            status = "无法读取密钥：\(error.localizedDescription)"
        }
    }

    private func saveKey() {
        do {
            try AIIMEKeychain.saveJevAPIKey(apiKey)
            status = "密钥已保存在 macOS 钥匙串"
        } catch {
            status = "保存失败：\(error.localizedDescription)"
        }
    }

    private func removeKey() {
        do {
            try AIIMEKeychain.saveJevAPIKey("")
            apiKey = ""
            if candidateSourceRaw == AICandidateModelSource.jev.rawValue {
                candidateSourceRaw = AICandidateModelSource.local.rawValue
            }
            status = "密钥已移除，候选已切回本地"
        } catch {
            status = "移除失败：\(error.localizedDescription)"
        }
    }

    private func testConnection() {
        testing = true
        status = "正在用固定示例测试…"
        let key = apiKey
        Task { @MainActor in
            defer { testing = false }
            do {
                let result = try await JevCandidateReviewClient().review(
                    input: JevCandidateReviewInput(
                        pinyin: "youxiang",
                        localCandidates: ["邮箱", "又想"],
                        generatedCandidate: "油箱",
                        previousText: "汽车"
                    ),
                    apiKey: key
                )
                status = "连接成功 · 置信度 \(Int(result.confidence * 100))% · \(result.approved ? "显示新候选" : "保留本地候选")"
            } catch {
                status = "测试失败：\(error.localizedDescription)"
            }
        }
    }
}
