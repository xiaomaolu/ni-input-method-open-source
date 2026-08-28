import AppKit
import SwiftUI

struct AboutSettingsView: View {
    @State private var automaticChecks = true
    @State private var lastCheckDescription = "尚未检查"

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

            GroupBox("软件更新") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("在线更新")
                                .font(.headline)
                            Text("自动检查新版本；安装系统级输入法更新时会请求管理员授权。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 20)
                        Button("检查更新…") {
                            SoftwareUpdateController.shared.checkForUpdates()
                            refreshUpdateState()
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Divider()

                    Toggle("自动检查更新", isOn: Binding(
                        get: { automaticChecks },
                        set: { enabled in
                            automaticChecks = enabled
                            SoftwareUpdateController.shared
                                .automaticallyChecksForUpdates = enabled
                        }
                    ))

                    HStack {
                        Label(
                            "上次检查：\(lastCheckDescription)",
                            systemImage: "clock.arrow.circlepath"
                        )
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button("查看发布记录…") {
                            SoftwareUpdateController.shared.openReleasePage()
                        }
                        .buttonStyle(.link)
                    }
                    .font(.callout)

                    Label(
                        "更新包会经过 Ed25519 签名和 Apple 代码签名双重校验。",
                        systemImage: "checkmark.shield"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .padding(8)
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
        .onAppear {
            refreshUpdateState()
        }
    }

    private func refreshUpdateState() {
        let updater = SoftwareUpdateController.shared
        automaticChecks = updater.automaticallyChecksForUpdates
        if let date = updater.lastUpdateCheckDate {
            lastCheckDescription = date.formatted(
                date: .abbreviated,
                time: .shortened
            )
        } else {
            lastCheckDescription = "尚未检查"
        }
    }
}
