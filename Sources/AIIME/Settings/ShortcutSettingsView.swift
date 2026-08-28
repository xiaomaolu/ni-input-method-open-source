import SwiftUI

struct ShortcutSettingsView: View {
    @AppStorage(AIIMEPreferences.Key.previousPageKey)
    private var previousPageKey = PagingShortcut.minus.rawValue
    @AppStorage(AIIMEPreferences.Key.nextPageKey)
    private var nextPageKey = PagingShortcut.equal.rawValue
    @AppStorage(AIIMEPreferences.Key.quickSendEnabled)
    private var quickSendEnabled = false

    var body: some View {
        SettingsPage(
            title: "快捷键",
            subtitle: "\(ProductBrand.displayName)处理选词与翻页；输入法切换快捷键由 macOS 统一管理。"
        ) {
            Form {
                Section("候选操作") {
                    Picker("上一页", selection: $previousPageKey) {
                        ForEach(PagingShortcut.previousOptions) { item in
                            Text(item.title).tag(item.rawValue)
                        }
                    }
                    Picker("下一页", selection: $nextPageKey) {
                        ForEach(PagingShortcut.nextOptions) { item in
                            Text(item.title).tag(item.rawValue)
                        }
                    }
                    LabeledContent("选择候选") {
                        Text("数字键 1–9")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("提交首选词") {
                        Text("空格或回车")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("取消 / 删除") {
                        Text("Esc / Delete")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("快捷发送") {
                    Toggle("回车一次上屏并发送", isOn: $quickSendEnabled)
                    Text(
                        quickSendEnabled
                            ? "输入拼音时按 Return：先上屏当前候选，再把同一个 Return 交给当前 App。"
                            : "关闭时，Return 只上屏候选，需再按一次才发送。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Label(
                        "不模拟键盘，不需要辅助功能权限",
                        systemImage: "checkmark.shield"
                    )
                    .foregroundStyle(.secondary)
                }

                Section("AI 与翻译") {
                    LabeledContent("手动刷新 AI 候选") {
                        Text("Tab")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("展开更多翻译候选") {
                        Text("⇧ Tab")
                            .foregroundStyle(.secondary)
                    }
                    Text("自动 AI 候选和普通双语释义都会跟随打字出现，不需要快捷键；Tab 只用于手动刷新，⇧ Tab 临时展开更多翻译选项。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("符号与表情") {
                    LabeledContent("全角 / 半角") {
                        Text("⇧ Space")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Emoji 匹配") {
                        Text("输入 xiaolian、kaixin、zan 等拼音")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("常用符号") {
                        Text("输入 duigou、jiantou、xinghao 等拼音")
                            .foregroundStyle(.secondary)
                    }
                    Text("中文模式下会自动匹配中文标点；切换全角后，字母、数字和符号使用全角形式。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("系统输入法切换") {
                    LabeledContent("默认快捷键") {
                        Text("Control + Space")
                            .foregroundStyle(.secondary)
                    }
                    Button("打开 macOS 键盘快捷键设置…") {
                        SettingsPlatformActions.openKeyboardSettings()
                    }
                }

                Section("系统编辑与剪贴板") {
                    LabeledContent("复制 / 剪切 / 粘贴") {
                        Text("⌘C / ⌘X / ⌘V")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("全选 / 撤销 / 重做") {
                        Text("⌘A / ⌘Z / ⇧⌘Z")
                            .foregroundStyle(.secondary)
                    }
                    Text("这些快捷键会原样交给当前 App 处理；Ni输入法不会私自保存剪贴板历史。")
                        .foregroundStyle(.secondary)
                }

                Section {
                    Text("翻页键和快捷发送只在正在输入拼音时生效，不会占用其他 App 的普通快捷键。")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }
}
