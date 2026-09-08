import AppKit
import AIIMEAI
import SwiftUI

/// Keep secondary explanations available without competing with the controls.
struct SettingsHelp<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    init(_ title: String = "了解更多", @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8, content: content)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        } label: {
            Text(title).font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct SettingsPage<Content: View>: View {
    let title: String
    let subtitle: String?
    let contentAlignment: Alignment
    let contentPadding: CGFloat
    let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        contentAlignment: Alignment = .center,
        contentPadding: CGFloat = 28,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.contentAlignment = contentAlignment
        self.contentPadding = contentPadding
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.title2.weight(.semibold))
                if let subtitle {
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 20)

            Divider()

            ScrollView {
                content
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: contentAlignment)
            }
        }
    }
}

struct CandidatePreview: View {
    let layout: CandidateLayout
    let count: Int
    let fontSize: Double
    let showPreedit: Bool
    let showNumbers: Bool
    let opacity: Double
    let appearance: CandidateAppearance
    let accentUsesSystem: Bool
    let accentColorHex: String
    let fillUsesSystem: Bool
    let fillColorHex: String
    let borderEnabled: Bool
    let borderUsesSystem: Bool
    let borderColorHex: String
    let translationMeaningCount: Int

    private let examples = [
        ("翻译", "translate"),
        ("饭", "cooked rice · meal"),
        ("反", "contrary · in reverse"),
        ("烦", "to feel vexed · to bother"),
        ("翻", "to turn over · to flip over"),
        ("凡", "ordinary · commonplace"),
        ("范", "pattern · model"),
        ("返", "to return (to)"),
        ("犯", "to violate · to offend"),
    ]

    private var visibleCount: Int {
        layout == .vertical ? min(count, 5) : count
    }

    private var usesLiquidGlass: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    private var accentNSColor: NSColor {
        accentUsesSystem
            ? .controlAccentColor
            : CandidateColorCodec.nsColor(
                hex: accentColorHex,
                fallback: .controlAccentColor
            )
    }

    private var fillNSColor: NSColor {
        fillUsesSystem
            ? .windowBackgroundColor
            : CandidateColorCodec.nsColor(
                hex: fillColorHex,
                fallback: .windowBackgroundColor
            )
    }

    private var borderNSColor: NSColor {
        borderUsesSystem
            ? .separatorColor
            : CandidateColorCodec.nsColor(
                hex: borderColorHex,
                fallback: .separatorColor
            )
    }

    private var normalForeground: Color {
        guard !fillUsesSystem, !usesLiquidGlass else { return .primary }
        return Color(nsColor: CandidateColorCodec.contrastingTextColor(
            for: fillNSColor
        ))
    }

    private var highlightedForeground: Color {
        accentUsesSystem
            ? .white
            : Color(nsColor: CandidateColorCodec.contrastingTextColor(
                for: accentNSColor
            ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("实时预览")
                .font(.headline)
            appearanceAdjustedSurface
            if visibleCount < count {
                Text("纵向预览显示前 \(visibleCount) 个；真实候选窗每页 \(count) 个。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var appearanceAdjustedSurface: some View {
        switch appearance {
        case .system:
            styledSurface
        case .light:
            styledSurface.environment(\.colorScheme, .light)
        case .dark:
            styledSurface.environment(\.colorScheme, .dark)
        }
    }

    @ViewBuilder
    private var styledSurface: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if #available(macOS 26.0, *) {
            panelContent
                .glassEffect(
                    .regular.tint(
                        Color(nsColor: fillNSColor).opacity(
                            CandidateColorCodec.glassTintAlpha(
                                for: opacity
                            )
                        )
                    ),
                    in: shape
                )
                .overlay {
                    if borderEnabled {
                        shape.stroke(
                            Color(nsColor: borderNSColor).opacity(0.78),
                            lineWidth: 1
                        )
                    }
                }
                .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
        } else {
            panelContent
                .background(
                    Color(nsColor: fillNSColor).opacity(opacity),
                    in: shape
                )
                .overlay {
                    if borderEnabled {
                        shape.stroke(
                            Color(nsColor: borderNSColor).opacity(0.78),
                            lineWidth: 1
                        )
                    }
                }
                .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
        }
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showPreedit {
                Text("fan yi")
                    .font(.system(
                        size: max(11, fontSize - 4),
                        weight: .medium
                    ))
                .foregroundStyle(.secondary)
            }
            if layout == .horizontal {
                ScrollView(.horizontal) {
                    HStack(spacing: 5) {
                        candidateCells
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .scrollIndicators(.automatic)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    candidateCells
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var candidateCells: some View {
        ForEach(Array(examples.prefix(visibleCount).enumerated()), id: \.offset) { index, value in
            Group {
                if layout == .horizontal {
                    VStack(alignment: .center, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if showNumbers {
                                Text("\(index + 1)")
                                    .font(.system(size: fontSize))
                            }
                            Text(value.0)
                                .font(.system(size: fontSize))
                                .lineLimit(1)
                        }
                        if let comment = compactTranslation(value.1) {
                            Text(comment)
                                .font(.system(size: previewCommentFontSize))
                                .multilineTextAlignment(.center)
                                .lineLimit(4)
                                .frame(
                                    maxWidth: previewCommentMaximumWidth,
                                    alignment: .center
                                )
                                .fixedSize(horizontal: false, vertical: true)
                                .opacity(0.66)
                        }
                    }
                } else {
                    HStack(spacing: 10) {
                        Text(showNumbers ? "\(index + 1)  \(value.0)" : value.0)
                            .font(.system(size: fontSize))
                            .lineLimit(1)
                        if let comment = compactTranslation(value.1) {
                            Text(comment)
                                .font(.system(size: previewCommentFontSize))
                                .lineLimit(1)
                                .opacity(0.66)
                        }
                    }
                }
            }
                .foregroundStyle(
                    index == 0 ? highlightedForeground : normalForeground
                )
                .fixedSize(
                    horizontal: layout == .horizontal,
                    vertical: true
                )
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .frame(
                    maxWidth: layout == .vertical ? .infinity : nil,
                    alignment: .leading
                )
                .background(
                    index == 0
                        ? Color(nsColor: accentNSColor)
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
        }
    }

    private func compactTranslation(_ value: String) -> String? {
        let summary = TranslationDisplayFormatter.summary(
            value,
            maximumMeanings: translationMeaningCount,
            maximumCharacters: layout == .horizontal ? 24 : 40
        )
        return layout == .horizontal
            ? summary?.replacingOccurrences(of: " · ", with: "\n")
            : summary
    }

    private var previewCommentFontSize: Double {
        min(max(10.5, fontSize * 0.68), 15)
    }

    private var previewCommentMaximumWidth: Double {
        min(max(72, fontSize * 4.2), 104)
    }
}
