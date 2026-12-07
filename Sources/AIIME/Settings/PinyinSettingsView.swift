import SwiftUI
import AIIMEDiagnostics

struct PinyinSettingsView: View {
    @AppStorage(AIIMEPreferences.Key.inputLanguage)
    private var inputLanguage = NiInputLanguage.simplifiedChinese.rawValue

    @AppStorage(AIIMEPreferences.Key.pinyinFuzzyMode)
    private var fuzzyMode = PinyinFuzzyMode.balanced.rawValue

    @AppStorage(AIIMEPreferences.Key.pinyinInputScheme)
    private var inputScheme = PinyinInputScheme.full.rawValue

    @AppStorage(AIIMEPreferences.Key.pinyinLastDoubleScheme)
    private var lastDoubleScheme = PinyinInputScheme.flypy.rawValue
    @AppStorage(AIIMEPreferences.Key.pinyinFullCompatible)
    private var fullCompatible = false
    @AppStorage(AIIMEPreferences.Key.pinyinAbbreviationEnabled)
    private var abbreviationEnabled = true
    @AppStorage(AIIMEPreferences.Key.pinyinTypoCorrectionEnabled)
    private var typoCorrectionEnabled = true

    private var doublePinyinEnabled: Binding<Bool> {
        Binding(get: { selectedScheme != .full }, set: { enabled in
            if enabled {
                let saved = PinyinInputScheme(rawValue: lastDoubleScheme) ?? .flypy
                inputScheme = (saved == .full ? PinyinInputScheme.flypy : saved).rawValue
            } else {
                if selectedScheme != .full { lastDoubleScheme = inputScheme }
                inputScheme = PinyinInputScheme.full.rawValue
            }
        })
    }

    private var selectedScheme: PinyinInputScheme {
        PinyinInputScheme(rawValue: inputScheme) ?? .full
    }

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

                if selectedLanguage != .simplifiedChinese {
                    SettingsHelp("输入说明") { Text(selectedLanguage.summary) }
                    Text(selectedLanguage.inputExample)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            if selectedLanguage == .simplifiedChinese {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("输入方式", selection: doublePinyinEnabled) {
                        Text("全拼").tag(false)
                        Text("双拼").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if selectedScheme != .full {
                        Picker("双拼方案", selection: $inputScheme) {
                            ForEach([PinyinInputScheme.flypy, .ziranma]) { scheme in
                                Text(scheme.title).tag(scheme.rawValue)
                            }
                        }
                        Toggle("同时兼容全拼", isOn: $fullCompatible)
                        if fullCompatible {
                            Text("可在同一段输入中混用标准全拼与所选双拼。重码时结合词频排序。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Text(selectedScheme.example)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                }

                if selectedScheme == .full {
                    GroupBox("拼音匹配") {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("首字母简拼", isOn: $abbreviationEnabled)
                            Toggle("按键纠错", isOn: $typoCorrectionEnabled)
                            Text("全拼支持常见错序和韵母误拼。整词漏敲、多敲或误按相邻字母时，可从候选中选择纠正结果。")
                                .font(.callout).foregroundStyle(.secondary)
                            Divider()
                            Picker("模糊音", selection: $fuzzyMode) {
                                ForEach(PinyinFuzzyMode.allCases) { mode in
                                    Text(mode.title).tag(mode.rawValue)
                                }
                            }
                            Text(selectedMode.summary)
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                    }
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

    @MainActor
    static func renderDiagnosticPreview(to url: URL) throws {
        let controller = NSHostingController(rootView: PinyinSettingsView()
            .frame(width: 690, height: 900)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 690, height: 900),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 690, height: 900))
        window.orderFrontRegardless()
        controller.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        controller.view.layoutSubtreeIfNeeded()
        guard let bitmap = controller.view.bitmapImageRepForCachingDisplay(in: controller.view.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        controller.view.cacheDisplay(in: controller.view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url, options: .atomic)
        window.orderOut(nil)
    }
}
