import SwiftUI

struct CandidateSettingsView: View {
    @AppStorage(AIIMEPreferences.Key.candidateCount)
    private var candidateCount = 5
    @AppStorage(AIIMEPreferences.Key.candidateFontSize)
    private var fontSize = 16.0
    @AppStorage(AIIMEPreferences.Key.candidateShowPreedit)
    private var showPreedit = true
    @AppStorage(AIIMEPreferences.Key.candidateShowNumbers)
    private var showNumbers = true
    @AppStorage(AIIMEPreferences.Key.candidateLayout)
    private var layout = CandidateLayout.vertical.rawValue
    @AppStorage(AIIMEPreferences.Key.candidatePanelOpacity)
    private var opacity = 0.92
    @AppStorage(AIIMEPreferences.Key.candidateAppearance)
    private var appearance = CandidateAppearance.system.rawValue
    @AppStorage(AIIMEPreferences.Key.candidateAccentUsesSystem)
    private var accentUsesSystem = true
    @AppStorage(AIIMEPreferences.Key.candidateAccentColorHex)
    private var accentColorHex = CandidateColorDefaults.accentHex
    @AppStorage(AIIMEPreferences.Key.candidateFillUsesSystem)
    private var fillUsesSystem = true
    @AppStorage(AIIMEPreferences.Key.candidateFillColorHex)
    private var fillColorHex = CandidateColorDefaults.fillHex
    @AppStorage(AIIMEPreferences.Key.candidateBorderEnabled)
    private var borderEnabled = true
    @AppStorage(AIIMEPreferences.Key.candidateBorderUsesSystem)
    private var borderUsesSystem = true
    @AppStorage(AIIMEPreferences.Key.candidateBorderColorHex)
    private var borderColorHex = CandidateColorDefaults.borderHex
    @AppStorage(AIIMEPreferences.Key.candidateTranslationMeaningCount)
    private var translationMeaningCount = 1

    var body: some View {
        SettingsPage(
            title: "候选词",
            subtitle: "调整候选显示，实时预览效果。"
        ) {
            GroupBox {
                HStack(spacing: 12) {
                    Image(systemName: "textformat.size.smaller")
                        .foregroundStyle(.secondary)
                    Slider(value: $fontSize, in: 13...24, step: 1)
                        .accessibilityLabel("候选词字号")
                        .accessibilityValue("\(Int(fontSize)) pt")
                    Image(systemName: "textformat.size.larger")
                        .foregroundStyle(.secondary)
                }
            } label: {
                HStack {
                    Label("候选词字号", systemImage: "textformat.size")
                    Spacer()
                    Text("\(Int(fontSize)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }

            CandidatePreview(
                layout: CandidateLayout(rawValue: layout) ?? .vertical,
                count: candidateCount,
                fontSize: fontSize,
                showPreedit: showPreedit,
                showNumbers: showNumbers,
                opacity: opacity,
                appearance: CandidateAppearance(rawValue: appearance) ?? .system,
                accentUsesSystem: accentUsesSystem,
                accentColorHex: accentColorHex,
                fillUsesSystem: fillUsesSystem,
                fillColorHex: fillColorHex,
                borderEnabled: borderEnabled,
                borderUsesSystem: borderUsesSystem,
                borderColorHex: borderColorHex,
                translationMeaningCount: translationMeaningCount
            )

            Form {
                Section("显示内容") {
                    Stepper(
                        "每页候选：\(candidateCount) 个",
                        value: $candidateCount,
                        in: 3...9
                    )
                    Toggle("显示拼音预编辑", isOn: $showPreedit)
                    Toggle("显示数字序号", isOn: $showNumbers)
                }
                Section("翻译显示") {
                    Picker("每个候选显示", selection: $translationMeaningCount) {
                        Text("1 个精简释义").tag(1)
                        Text("2 个标准释义").tag(2)
                    }
                    SettingsHelp("释义排版") {
                        Text("横向排列时只显示当前候选的释义，过长的部分用省略号显示。")
                    }
                }
                Section("本地英文直输") {
                    LabeledContent("英文识别", value: "自动 · 本机处理")
                    SettingsHelp("英文输入规则") {
                        Text("英文意图明确时，原样英文为第 1 候选，中文释义显示在下方。保留大小写、缩写和连字符；Tab 可切换到拼写纠正候选。")
                        Text("空格会上屏英文并保留空格；Return 和标点一次完成提交。can / fan 等同时是拼音的输入不会抢走中文首选。")
                        Text("识别和拼写校验使用内置双语词典与 macOS 拼写词典，不联网。")
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}
