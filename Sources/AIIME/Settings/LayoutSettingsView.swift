import AppKit
import SwiftUI

struct LayoutSettingsView: View {
    @AppStorage(AIIMEPreferences.Key.candidateLayout)
    private var layout = CandidateLayout.horizontal.rawValue
    @AppStorage(AIIMEPreferences.Key.candidateAppearance)
    private var appearance = CandidateAppearance.system.rawValue
    @AppStorage(AIIMEPreferences.Key.candidatePanelOpacity)
    private var opacity = 0.92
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
    @AppStorage(AIIMEPreferences.Key.candidateCount)
    private var candidateCount = 5
    @AppStorage(AIIMEPreferences.Key.candidateFontSize)
    private var fontSize = 16.0
    @AppStorage(AIIMEPreferences.Key.candidateShowPreedit)
    private var showPreedit = true
    @AppStorage(AIIMEPreferences.Key.candidateShowNumbers)
    private var showNumbers = true
    @AppStorage(AIIMEPreferences.Key.candidateTranslationMeaningCount)
    private var translationMeaningCount = 1

    var body: some View {
        SettingsPage(
            title: "外观与排列",
            subtitle: "选择候选窗排列、重点色、填充、描边与透明度。"
        ) {
            CandidatePreview(
                layout: CandidateLayout(rawValue: layout) ?? .horizontal,
                count: min(candidateCount, 5),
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
                Section("排列") {
                    Picker("候选方向", selection: $layout) {
                        ForEach(CandidateLayout.allCases) { item in
                            Text(item.title).tag(item.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("外观") {
                    Picker("颜色模式", selection: $appearance) {
                        ForEach(CandidateAppearance.allCases) { item in
                            Text(item.title).tag(item.rawValue)
                        }
                    }
                }
                Section("颜色") {
                    Toggle("重点色跟随系统", isOn: $accentUsesSystem)
                    ColorPicker(
                        "自定义重点色",
                        selection: accentColorBinding,
                        supportsOpacity: false
                    )

                    Toggle("填充色跟随系统", isOn: $fillUsesSystem)
                    ColorPicker(
                        "自定义填充色",
                        selection: fillColorBinding,
                        supportsOpacity: false
                    )

                    Toggle("显示候选窗描边", isOn: $borderEnabled)
                    Group {
                        Toggle("描边色跟随系统", isOn: $borderUsesSystem)
                        ColorPicker(
                            "自定义描边色",
                            selection: borderColorBinding,
                            supportsOpacity: false
                        )
                    }
                    .disabled(!borderEnabled)

                    Text("关闭“显示候选窗描边”后不会绘制边框；选择新颜色会自动关闭对应的“跟随系统”。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("恢复系统颜色") {
                        resetColors()
                    }
                }
                Section("透明与材质") {
                    LabeledContent("填充不透明度") {
                        HStack {
                            Slider(value: $opacity, in: 0.55...1, step: 0.05)
                                .frame(width: 220)
                            Text("\(Int(opacity * 100))%")
                                .monospacedDigit()
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                    if #available(macOS 26.0, *) {
                        Label(
                            "已启用 macOS 26 Liquid Glass；填充色作为玻璃染色。",
                            systemImage: "checkmark.circle.fill"
                        )
                        .foregroundStyle(.secondary)
                    } else {
                        Label(
                            "macOS 26 及以上会自动使用 Liquid Glass；当前系统使用自定义半透明表面。",
                            systemImage: "sparkles"
                        )
                        .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Text("候选窗会自动贴近输入光标，并在屏幕边缘自动翻转位置。")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }

    private var accentColorBinding: Binding<Color> {
        colorBinding(
            hex: $accentColorHex,
            usesSystem: $accentUsesSystem,
            fallback: .controlAccentColor
        )
    }

    private var fillColorBinding: Binding<Color> {
        colorBinding(
            hex: $fillColorHex,
            usesSystem: $fillUsesSystem,
            fallback: .windowBackgroundColor
        )
    }

    private var borderColorBinding: Binding<Color> {
        colorBinding(
            hex: $borderColorHex,
            usesSystem: $borderUsesSystem,
            fallback: .separatorColor
        )
    }

    private func colorBinding(
        hex: Binding<String>,
        usesSystem: Binding<Bool>,
        fallback: NSColor
    ) -> Binding<Color> {
        Binding(
            get: {
                CandidateColorCodec.swiftUIColor(
                    hex: hex.wrappedValue,
                    fallback: fallback
                )
            },
            set: { color in
                hex.wrappedValue = CandidateColorCodec.hex(from: color)
                usesSystem.wrappedValue = false
            }
        )
    }

    private func resetColors() {
        accentUsesSystem = true
        fillUsesSystem = true
        borderEnabled = true
        borderUsesSystem = true
        accentColorHex = CandidateColorDefaults.accentHex
        fillColorHex = CandidateColorDefaults.fillHex
        borderColorHex = CandidateColorDefaults.borderHex
        opacity = 0.92
    }
}
