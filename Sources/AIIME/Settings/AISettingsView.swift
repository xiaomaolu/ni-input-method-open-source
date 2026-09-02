import AIIMEAI
import SwiftUI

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
    @AppStorage(AIIMEPreferences.Key.aiContextScope)
    private var contextScope = AIContextScope.composition.rawValue
    @AppStorage(AIIMEPreferences.Key.aiConfirmBeforeSending)
    private var confirmBeforeSending = true

    @State private var candidateFeedbackMessage = ""

    var body: some View {
        SettingsPage(
            title: "AI",
            subtitle: "本地第 1 候选保持不变；AI 固定第 2 位，智能识别正常显示在第 3 位。"
        ) {
            Form {
                AIServiceSettingsSection(aiAllowed: $aiAllowed)

                Section("联网权限") {
                    Toggle("手动快捷键请求前确认", isOn: $confirmBeforeSending)
                        .disabled(!aiAllowed)
                    Picker("允许的内容", selection: $contextScope) {
                        ForEach(AIContextScope.availableCases) { scope in
                            Text(scope.title).tag(scope.rawValue)
                        }
                    }
                    Text(contextScopeDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                            Text("输入短暂停顿后流式生成 2 项，经本地复核后只显示最合适的 1 项。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("AI 候选位置") {
                        Text("固定为第 2 个候选")
                            .foregroundStyle(.secondary)
                    }
                    Text("中文拼音中，第 1 位永远保留给本地算法候选，AI 结果只在第 2 位。明确输入英文时会暂停 AI 中文候选，避免出现一组互相翻译的重复行。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("清除 AI 候选学习与缓存") {
                        AICandidateFeedbackStorage.shared.removeAll()
                        AICandidateCacheStorage.shared.removeAll()
                        candidateFeedbackMessage = "已清除本机 AI 候选选择反馈与缓存"
                    }
                    if !candidateFeedbackMessage.isEmpty {
                        Text(candidateFeedbackMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Ni 只在本机记录同一拼音下你选中或跳过的 AI 候选；该学习文件不包含文稿上下文。联网请求范围以上方“允许的内容”为准。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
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
                        "后台候选 AI 翻译补缺（流式）",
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
                    Text("三次空格、直接原位翻译和已手动开启的翻译输入属于用户主动请求；只要允许联网 AI 且 API 配置有效，就会使用 AI 兜底，不受上方“后台候选”开关影响。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text("翻译输入会优先使用 OpenAI 兼容 SSE 流式输出；接口不支持时自动回退为完整响应。macOS 离线译文会用短分段平滑显示。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

            }
            .formStyle(.grouped)
        }
    }

    private var contextScopeDescription: String {
        switch AIContextScope(rawValue: contextScope) ?? .composition {
        case .composition:
            "只发送当前拼音和当前页本地候选，不读取文稿内容。"
        case .currentSentence:
            "额外发送光标前最近短句，最多 40 字，仅用于本次判断；编辑器不支持读取时自动退回当前拼音。"
        case .none:
            "只发送当前拼音，不发送本地候选或文稿内容。"
        }
    }

}
