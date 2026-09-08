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
        SettingsPage(title: "关于", contentAlignment: .leading) {
            VStack(alignment: .leading, spacing: 24) {
                appIdentity
                softwareUpdates
                HStack {
                    Text("联系邮箱")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Link("ni@redmud.cc", destination: URL(string: "mailto:ni@redmud.cc")!)
                        .accessibilityLabel("联系邮箱：ni@redmud.cc")
                        .help("通过邮件联系我们")
                }
                SettingsHelp("功能与技术信息") {
                    Text("本地拼音与候选窗，支持横向 / 纵向排列。")
                    Text("用户词频记忆、模糊拼音与候选优化，支持 Emoji / 符号。")
                    Text("本地优先的翻译与 AI 候选。")

                    Divider()

                    Text("输入引擎：librime 1.17")
                    Text("原生框架：InputMethodKit · SwiftUI")
                    Text("更新安全：Ed25519 签名与 Apple 代码签名双重校验。")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: refreshUpdateState)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refreshUpdateState()
        }
    }

    private var appIdentity: some View {
        HStack(spacing: 16) {
            Image(nsImage: appIcon)
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(ProductBrand.displayName)
                    .font(.title2.weight(.semibold))
                Text("版本 \(version)（\(build)）")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var softwareUpdates: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("软件更新")
                            .font(.headline)
                        Text("上次检查：\(lastCheckDescription)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button("检查更新…") {
                        SoftwareUpdateController.shared.checkForUpdates()
                        refreshUpdateState()
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                }

                Divider()

                HStack {
                    Text("自动检查更新")
                    Spacer()
                    Toggle(
                        "自动检查更新",
                        isOn: Binding(
                            get: { automaticChecks },
                            set: { enabled in
                                automaticChecks = enabled
                                SoftwareUpdateController.shared
                                    .automaticallyChecksForUpdates = enabled
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }

                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text("安装更新时需要管理员授权。")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("发布记录…") {
                        SoftwareUpdateController.shared.openReleasePage()
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                    .fixedSize()
                }
                .font(.caption)
            }
            .padding(8)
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
