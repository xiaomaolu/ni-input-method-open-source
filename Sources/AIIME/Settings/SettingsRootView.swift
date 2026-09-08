import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case candidates
    case pinyin
    case personalLexicon
    case layout
    case shortcuts
    case smart
    case ai
    case privacy
    case diagnostics
    case about

    var id: String { rawValue }
    var title: String {
        switch self {
        case .candidates: "候选词"
        case .pinyin: "语言与词库"
        case .personalLexicon: "个人词库"
        case .layout: "外观与排列"
        case .shortcuts: "快捷键"
        case .smart: "智能识别"
        case .ai: "AI"
        case .privacy: "数据与隐私"
        case .diagnostics: "检查与修复"
        case .about: "关于"
        }
    }
    var symbol: String {
        switch self {
        case .candidates: "text.bubble"
        case .pinyin: "character.cursor.ibeam"
        case .personalLexicon: "books.vertical"
        case .layout: "rectangle.split.1x2"
        case .shortcuts: "keyboard"
        case .smart: "sparkles.rectangle.stack"
        case .ai: "sparkles"
        case .privacy: "hand.raised"
        case .diagnostics: "stethoscope"
        case .about: "info.circle"
        }
    }
}

struct SettingsRootView: View {
    @State private var selection: SettingsSection? = CommandLine.arguments.contains("--show-about")
        ? .about : (CommandLine.arguments.contains("--show-local-models") ? .ai : .candidates)

    var body: some View {
        HStack(spacing: 0) {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label {
                    Text(section.title).font(.body)
                } icon: {
                    Image(systemName: section.symbol)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                        .frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                }
                    .padding(.vertical, 3)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .frame(width: 210)

            Divider()

            detailView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 560)
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection ?? .candidates {
        case .candidates:
            CandidateSettingsView()
        case .pinyin:
            PinyinSettingsView()
        case .personalLexicon:
            PersonalLexiconSettingsView()
        case .layout:
            LayoutSettingsView()
        case .shortcuts:
            ShortcutSettingsView()
        case .smart:
            SmartFeaturesSettingsView()
        case .ai:
            AISettingsView()
        case .privacy:
            PrivacySettingsView()
        case .diagnostics:
            DiagnosticsSettingsView()
        case .about:
            AboutSettingsView()
        }
    }
}
