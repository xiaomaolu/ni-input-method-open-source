import AppKit
import SwiftUI

struct AboutSettingsView: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "开发版"
    }

    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion")
            as? String ?? "—"
    }

    private var appIcon: NSImage {
        NSImage(named: "AIIMEAppIcon") ?? NSApp.applicationIconImage
    }

    var body: some View {
        SettingsPage(
            title: "关于",
            subtitle: "轻量、原生、以本地输入为核心的 macOS 拼音输入法。"
        ) {
            HStack(alignment: .top, spacing: 22) {
                Image(nsImage: appIcon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 104, height: 104)

                VStack(alignment: .leading, spacing: 8) {
                    Text(ProductBrand.displayName)
                        .font(.largeTitle.weight(.semibold))
                    Text("版本 \(version)（\(build)）")
                        .foregroundStyle(.secondary)
                    Text("当前输入引擎：librime 1.17")
                        .foregroundStyle(.secondary)
                    Text("macOS 原生 InputMethodKit + SwiftUI 设置界面")
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Label("本地拼音与候选窗", systemImage: "text.cursor")
                Label("用户词频记忆与 Emoji / 符号", systemImage: "brain.head.profile")
                Label("三级模糊拼音与候选质量回归", systemImage: "checkmark.seal")
                Label("横向 / 纵向排列", systemImage: "rectangle.split.1x2")
                Label("本地优先的中英互译与 AI 候选", systemImage: "sparkles")
            }
        }
    }
}
