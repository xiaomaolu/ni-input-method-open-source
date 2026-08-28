import SwiftUI

struct PrivacySettingsView: View {
    @State private var copied = false

    var body: some View {
        SettingsPage(
            title: "数据与隐私",
            subtitle: "拼音转换与用户数据默认都保留在本机。"
        ) {
            Form {
                Section("本地数据") {
                    Label("拼音转换由本机 librime 完成", systemImage: "checkmark.shield")
                    Label("已启用 Rime 用户词频学习", systemImage: "brain.head.profile")
                    Label("模糊拼音模式只切换本机 Rime 方案", systemImage: "waveform.path")
                    Label("翻译选择记忆仅保存在本机", systemImage: "character.book.closed")
                    Label("个人词条与 AI/英文候选记忆仅保存在本机", systemImage: "sparkles.rectangle.stack")
                    Label("自动翻译缓存仅保存在本机", systemImage: "internaldrive")
                    Label("AI 候选缓存仅保存在本机", systemImage: "bolt.horizontal.circle")
                    Label("用户词库位于你的个人资料库", systemImage: "folder")
                    Button("打开用户数据文件夹…") {
                        SettingsPlatformActions.openUserDataDirectory()
                    }
                }

                Section("AI 隐私") {
                    Label("AI 默认关闭", systemImage: "network.slash")
                    Label("自动联网翻译默认关闭，必须单独开启", systemImage: "hand.tap")
                    Label("自动 AI 候选开启时，仅发送当前拼音与当前页候选", systemImage: "text.bubble")
                    Label("AI 候选有约 0.3 秒防抖，输入变化会取消旧请求", systemImage: "timer")
                    Label("Shift + Tab 仅发送当前待翻译文本", systemImage: "character.book.closed")
                    Label("AI 翻译仅合并发送当前页仍缺少释义的候选", systemImage: "text.badge.checkmark")
                    Label("API Key 使用 macOS 钥匙串保存", systemImage: "key")
                    Label("诊断信息不会包含 API Key", systemImage: "doc.text.magnifyingglass")
                }

                Section("诊断") {
                    Button(copied ? "已复制诊断摘要" : "复制诊断摘要") {
                        SettingsPlatformActions.copyDiagnostics()
                        copied = true
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}
