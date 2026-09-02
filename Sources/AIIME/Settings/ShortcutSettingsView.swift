import AppKit
import AIIMEDiagnostics
import SwiftUI

struct ShortcutSettingsView: View {
    @AppStorage(AIIMEPreferences.Key.previousPageKey)
    private var previousPageKey = PagingShortcut.minus.rawValue
    @AppStorage(AIIMEPreferences.Key.nextPageKey)
    private var nextPageKey = PagingShortcut.equal.rawValue
    @AppStorage(AIIMEPreferences.Key.quickSendEnabled)
    private var quickSendEnabled = false
    @AppStorage(AIIMEPreferences.Key.symbolPaletteShortcut)
    private var symbolPaletteShortcut = SymbolPalettePolicy.defaultTrigger
    @AppStorage(AIIMEPreferences.Key.inlineTranslationShortcut)
    private var inlineTranslationShortcut =
        InlineTranslationShortcut.tripleSpace.rawValue
    @AppStorage(AIIMEPreferences.Key.translationInteractionMode)
    private var translationInteractionMode =
        TranslationInteractionMode.inlineReplacement.rawValue
    @State private var accessibilityGranted =
        InlineTranslationAccessibilityBridge.isTrusted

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
                    LabeledContent("始终可用的翻页键") {
                        Text("[  上一页    ]  下一页")
                            .foregroundStyle(.secondary)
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

                Section("翻译交互") {
                    Picker(
                        "交互方式",
                        selection: $translationInteractionMode
                    ) {
                        ForEach(TranslationInteractionMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    Picker("触发方式", selection: $inlineTranslationShortcut) {
                        ForEach(InlineTranslationShortcut.allCases) { shortcut in
                            Text(shortcut.title).tag(shortcut.rawValue)
                        }
                    }
                    if selectedTranslationInteraction
                        == .inlineReplacement
                    {
                        LabeledContent("默认范围") {
                            Text("选中文字 / 光标前最近一句")
                                .foregroundStyle(.secondary)
                        }
                        LabeledContent("输出方式") {
                            Text("逐字删除原文并写入译文")
                                .foregroundStyle(.secondary)
                        }
                        LabeledContent("微信/网页编辑器兼容") {
                            if accessibilityGranted {
                                Label("已开启", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else {
                                Button("开启兼容权限…") {
                                    InlineTranslationAccessibilityBridge
                                        .requestAccess()
                                    SettingsPlatformActions
                                        .openAccessibilitySettings()
                                }
                            }
                        }
                        LabeledContent("翻译中保留原文") {
                            Text("Esc")
                                .foregroundStyle(.secondary)
                        }
                        Text("微信、Codex、浏览器等编辑器需要此辅助功能权限，才能在你未选中文字时安全选中并替换原句；原生编辑器通常无需权限。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        LabeledContent("开始 / 结束") {
                            Text("再次按所选快捷键")
                                .foregroundStyle(.secondary)
                        }
                        LabeledContent("提交译文 / 原文") {
                            Text("Return / ⇧ Return")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(inlineTranslationShortcutDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("持续翻译输入") {
                    LabeledContent("快捷开关") {
                        Text("菜单栏 Ni 图标")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("提交译文 / 原文") {
                        Text("Return / ⇧ Return")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("取消当前内容") {
                        Text("Esc")
                            .foregroundStyle(.secondary)
                    }
                    Text("菜单栏开关始终可用；即使选择“完成后原位替换”，在当前 App 不允许读取文字时也会自动回退到持续翻译输入。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("符号与表情") {
                    Picker("符号面板快捷键", selection: $symbolPaletteShortcut) {
                        ForEach(SymbolPalettePolicy.allowedTriggers, id: \.self) {
                            symbol in
                            Text(symbol).tag(symbol)
                        }
                    }
                    LabeledContent("符号面板操作") {
                        Text("数字键 / 方向键 / [ ] 翻页")
                            .foregroundStyle(.secondary)
                    }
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
                    Text("只能从预设符号中选择面板快捷键，不会占用字母或数字；再按一次触发符号可直接输入它本身。切换全角后，普通字母、数字和符号使用全角形式。")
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
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in
            accessibilityGranted =
                InlineTranslationAccessibilityBridge.isTrusted
        }
    }

    private var inlineTranslationShortcutDescription: String {
        let shortcut = InlineTranslationShortcut(
            rawValue: inlineTranslationShortcut
        ) ?? .tripleSpace
        let mode = selectedTranslationInteraction
        let rangeDescription = mode == .inlineReplacement
            ? "选中文字时只替换选区；没有选区时替换光标前最近一句。"
            : "开启后只处理新输入的内容，不改动输入框里已有的文字。"
        return mode.summary + shortcut.helpText + rangeDescription
            + (shortcut.repeatedSpaceCount == nil
                ? ""
                : "未完成快捷键时，普通空格会原样输入。")
    }

    private var selectedTranslationInteraction: TranslationInteractionMode {
        TranslationInteractionMode(rawValue: translationInteractionMode)
            ?? .inlineReplacement
    }
}
