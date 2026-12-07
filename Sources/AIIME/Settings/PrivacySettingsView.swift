import SwiftUI

struct PrivacySettingsView: View {
    @State private var copied = false
    @State private var cacheMessage = ""

    var body: some View {
        SettingsPage(
            title: "数据与隐私",
            subtitle: "拼音转换与用户数据默认都保留在本机。"
        ) {
            Form {
                Section("本地数据") {
                    Label("输入与词库保留在本机", systemImage: "checkmark.shield")
                    SettingsHelp("本地保存哪些数据") {
                    Label("已启用 Rime 用户词频学习", systemImage: "brain.head.profile")
                    Label("模糊拼音模式只切换本机 Rime 方案", systemImage: "waveform.path")
                    Label("翻译选择记忆仅保存在本机", systemImage: "character.book.closed")
                    Label("个人词条与 AI/英文候选记忆仅保存在本机", systemImage: "sparkles.rectangle.stack")
                    Label("自动翻译缓存仅保存在本机", systemImage: "internaldrive")
                    Label("AI 候选缓存仅保存在本机", systemImage: "bolt.horizontal.circle")
                    Label("用户词库位于你的个人资料库", systemImage: "folder")
                    Label("当前位置只在主动点选时请求，坐标不会写入磁盘", systemImage: "location.slash")
                    }
                    Button("打开用户数据文件夹…") {
                        SettingsPlatformActions.openUserDataDirectory()
                    }
                    HStack {
                        Button("清除 AI 候选缓存") {
                            AICandidateCacheStorage.shared.removeAll()
                            cacheMessage = "已清除 AI 候选缓存"
                        }
                        Button("清除翻译缓存") {
                            TranslationCacheStorage.shared.removeAll()
                            cacheMessage = "已清除翻译缓存"
                        }
                    }
                    if !cacheMessage.isEmpty {
                        Text(cacheMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("AI 隐私") {
                    Label("联网服务需要你主动开启", systemImage: "network.slash")
                    Label("本地模型不会自动转用在线服务", systemImage: "internaldrive")
                    SettingsHelp("AI 如何使用内容") {
                    Text("本地与在线只使用你选择的一个来源。以下请求内容交给当前来源；选择在线服务时才会发送到对应接口。")
                    Label("自动 AI 候选会发送当前拼音；按设置可附带当前页候选", systemImage: "text.bubble")
                    Label("选择“当前短句”时，会额外发送光标前最多 40 个字", systemImage: "text.quote")
                    Label("同一拼音下选中或跳过的 AI 候选可作为排序反馈", systemImage: "hand.point.up.left")
                    Label("Shift + Tab 仅发送当前待翻译文本", systemImage: "character.book.closed")
                    Label("AI 翻译仅合并发送当前页仍缺少释义的候选", systemImage: "text.badge.checkmark")
                    Label("API Key 使用 macOS 钥匙串保存", systemImage: "key")
                    Label("单独启用 Jev 审核后，会向 TypeSafe 发送拼音、本地候选和新 AI 候选；可选择附带光标前最多 40 字", systemImage: "checkmark.shield")
                    Label("证券名称在本机识别；只有开启联网行情后才发送证券代码", systemImage: "chart.line.uptrend.xyaxis")
                    Label("诊断日志不记录输入正文、候选内容或 API Key", systemImage: "doc.text.magnifyingglass")
                    }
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
