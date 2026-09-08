import SwiftUI
import AIIMEDiagnostics

struct PinyinSettingsView: View {
    @AppStorage(AIIMEPreferences.Key.inputLanguage)
    private var inputLanguage = NiInputLanguage.simplifiedChinese.rawValue

    @AppStorage(AIIMEPreferences.Key.pinyinFuzzyMode)
    private var fuzzyMode = PinyinFuzzyMode.balanced.rawValue

    private var selectedMode: PinyinFuzzyMode {
        PinyinFuzzyMode(rawValue: fuzzyMode) ?? .balanced
    }

    private var selectedLanguage: NiInputLanguage {
        NiInputLanguage(rawValue: inputLanguage) ?? .simplifiedChinese
    }

    var body: some View {
        SettingsPage(
            title: "语言与词库",
            subtitle: "选择输入语言；切换会在下一次输入时生效。"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text("输入语言")
                    .font(.headline)

                Picker("输入语言", selection: $inputLanguage) {
                    ForEach(NiInputLanguage.allCases, id: \.rawValue) { language in
                        Text(language.title).tag(language.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                SettingsHelp("输入说明") { Text(selectedLanguage.summary) }
                Text(selectedLanguage.inputExample)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            if selectedLanguage == .simplifiedChinese {
                VStack(alignment: .leading, spacing: 12) {
                    Text("模糊拼音")
                        .font(.headline)

                    ForEach(PinyinFuzzyMode.allCases) { mode in
                        Button {
                            fuzzyMode = mode.rawValue
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(
                                    systemName: selectedMode == mode
                                        ? "checkmark.circle.fill"
                                        : "circle"
                                )
                                .font(.title3)
                                .foregroundStyle(
                                    selectedMode == mode
                                        ? Color.accentColor
                                        : .secondary
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(mode.title)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(mode.summary)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(
                                            horizontal: false,
                                            vertical: true
                                        )
                                }

                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(
                                selectedMode == mode
                                    ? Color.accentColor.opacity(0.10)
                                    : Color(nsColor: .controlBackgroundColor),
                                in: RoundedRectangle(
                                    cornerRadius: 10,
                                    style: .continuous
                                )
                            )
                            .overlay {
                                RoundedRectangle(
                                    cornerRadius: 10,
                                    style: .continuous
                                )
                                .stroke(
                                    selectedMode == mode
                                        ? Color.accentColor.opacity(0.55)
                                        : Color(nsColor: .separatorColor),
                                    lineWidth: 1
                                )
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(mode.title)
                        .accessibilityValue(
                            selectedMode == mode ? "已选择" : "未选择"
                        )
                    }
                }

                SettingsHelp("输入示例") {
                    VStack(alignment: .leading, spacing: 10) {
                        exampleRow("首字母简拼", "xz → 现在 · nh → 你好")
                        Divider()
                        exampleRow("常用容错", "zongguo → 中国 · sanghai → 上海")
                        Divider()
                        exampleRow("按键错序", "dagn → 当 · tain → 天")
                        Divider()
                        exampleRow("宽松模糊", "lengli → 能力 · san → 桑")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
            } else {
                GroupBox("输入说明") {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(
                            selectedLanguage.summary,
                            systemImage: "character.cursor.ibeam"
                        )
                        Label(
                            "转换完全在本机完成，不需要 API Key 或联网。",
                            systemImage: "lock.shield"
                        )
                        if selectedLanguage == .japanese {
                            Label(
                                "首版内置常用汉字词；其余输入可选择平假名或片假名。",
                                systemImage: "text.book.closed"
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
            }

            GroupBox("本地词库") {
                VStack(alignment: .leading, spacing: 12) {
                    if selectedLanguage == .simplifiedChinese {
                        SettingsHelp("词库与学习规则") {
                        Label(
                            "基础词库、Ni 高频短语和用户词频都在本机运行。",
                            systemImage: "internaldrive"
                        )
                        Label(
                            "候选选择会持续写入 Rime 用户词库，常用表达会逐渐前移。",
                            systemImage: "brain.head.profile"
                        )
                        Label(
                            "AI 或英文候选被选中 2 次后，会成为可离线出现的 Ni 本地记忆。",
                            systemImage: "sparkles.rectangle.stack"
                        )
                        Label(
                            "手动词条、自动记忆与导入导出可在左侧“个人词库”中管理。",
                            systemImage: "books.vertical"
                        )
                        }
                    } else {
                        Label(
                            "\(selectedLanguage.localizedTitle)转换规则随应用安装，不会写入中文 Rime 用户词库。",
                            systemImage: "internaldrive"
                        )
                    }
                    Button("打开用户词库文件夹…") {
                        SettingsPlatformActions.openUserDataDirectory()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            }
        }
    }

    private func exampleRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.callout.weight(.medium))
            Text(value)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}
