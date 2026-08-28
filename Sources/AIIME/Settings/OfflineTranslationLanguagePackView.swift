import SwiftUI
@preconcurrency import Translation

@available(macOS 26.0, *)
struct OfflineTranslationLanguagePackView: View {
    private enum Direction: Equatable {
        case chineseToEnglish
        case englishToChinese

        var source: Locale.Language {
            Locale.Language(
                identifier: self == .chineseToEnglish ? "zh-Hans" : "en"
            )
        }

        var target: Locale.Language {
            Locale.Language(
                identifier: self == .chineseToEnglish ? "en" : "zh-Hans"
            )
        }

        var title: String {
            self == .chineseToEnglish ? "中→英" : "英→中"
        }
    }

    @State private var chineseToEnglishStatus: LanguageAvailability.Status?
    @State private var englishToChineseStatus: LanguageAvailability.Status?
    @State private var activeDirection: Direction?
    @State private var configuration: TranslationSession.Configuration?
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("macOS 离线语言包") {
                Text(statusSummary)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                installButton(
                    .chineseToEnglish,
                    status: chineseToEnglishStatus
                )
                installButton(
                    .englishToChinese,
                    status: englishToChineseStatus
                )
            }
            if !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task {
            await refreshStatuses()
        }
        .translationTask(configuration) { session in
            do {
                try await session.prepareTranslation()
                await SystemTranslationService
                    .invalidateInstalledLanguageCache()
                await refreshStatuses()
                await MainActor.run {
                    message = "离线语言包已准备；之后会优先走本机低延迟翻译。"
                    activeDirection = nil
                    configuration = nil
                }
            } catch is CancellationError {
                await MainActor.run {
                    message = "已取消离线语言包准备。"
                    activeDirection = nil
                    configuration = nil
                }
            } catch {
                let errorMessage = String(
                    error.localizedDescription.prefix(180)
                )
                await MainActor.run {
                    message = "无法准备离线语言包：\(errorMessage)"
                    activeDirection = nil
                    configuration = nil
                }
            }
        }
    }

    @ViewBuilder
    private func installButton(
        _ direction: Direction,
        status: LanguageAvailability.Status?
    ) -> some View {
        let installed = status == .installed
        Button {
            activeDirection = direction
            message = "请按系统提示准备 \(direction.title) 离线语言包。"
            if #available(macOS 26.4, *) {
                configuration = TranslationSession.Configuration(
                    source: direction.source,
                    target: direction.target,
                    preferredStrategy: .lowLatency
                )
            } else {
                configuration = TranslationSession.Configuration(
                    source: direction.source,
                    target: direction.target
                )
            }
        } label: {
            if activeDirection == direction {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在准备 \(direction.title)…")
                }
            } else {
                Text(installed
                    ? "\(direction.title) 已安装"
                    : "安装 \(direction.title)")
            }
        }
        .disabled(installed || activeDirection != nil || status == .unsupported)
    }

    @MainActor
    private func refreshStatuses() async {
        let availability: LanguageAvailability
        if #available(macOS 26.4, *) {
            availability = LanguageAvailability(
                preferredStrategy: .lowLatency
            )
        } else {
            availability = LanguageAvailability()
        }
        chineseToEnglishStatus = await availability.status(
            from: Direction.chineseToEnglish.source,
            to: Direction.chineseToEnglish.target
        )
        englishToChineseStatus = await availability.status(
            from: Direction.englishToChinese.source,
            to: Direction.englishToChinese.target
        )
    }

    private var statusSummary: String {
        "中→英：\(statusTitle(chineseToEnglishStatus)) · 英→中：\(statusTitle(englishToChineseStatus))"
    }

    private func statusTitle(
        _ status: LanguageAvailability.Status?
    ) -> String {
        switch status {
        case .installed: "已安装"
        case .supported: "可安装"
        case .unsupported: "不支持"
        case nil: "检查中"
        @unknown default: "未知"
        }
    }
}
