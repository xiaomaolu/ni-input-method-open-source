import SwiftUI

struct DiagnosticsSettingsView: View {
    @StateObject private var model = DiagnosticsSettingsModel()

    var body: some View {
        SettingsPage(
            title: "检查与修复",
            subtitle: "一次检查安装、输入源、本地词库、在线更新与可选功能。"
        ) {
            summaryCard

            GroupBox("运行状态") {
                VStack(spacing: 0) {
                    ForEach(Array(model.checks.enumerated()), id: \.element.id) {
                        index,
                        check in
                        diagnosticRow(check)
                        if index < model.checks.count - 1 {
                            Divider()
                                .padding(.leading, 38)
                        }
                    }
                }
                .padding(.horizontal, 6)
            }

            GroupBox("安全刷新") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("重新发布已安装的输入源，并刷新 macOS 菜单栏的输入法列表。这不会重新安装、退出登录或重启 Mac。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Button {
                            model.refreshInputMethod()
                        } label: {
                            if model.isRepairing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label("一键刷新输入法", systemImage: "wrench.and.screwdriver")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canRepair)

                        Button("打开键盘设置…") {
                            SettingsPlatformActions.openKeyboardSettings()
                        }
                        .buttonStyle(.bordered)
                    }

                    if let repairMessage = model.repairMessage {
                        Label(
                            repairMessage,
                            systemImage: model.isRepairing
                                ? "arrow.trianglehead.2.clockwise.rotate.90"
                                : "checkmark.circle"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
            }

            GroupBox("快捷操作") {
                HStack(spacing: 10) {
                    Button("打开用户数据文件夹…") {
                        SettingsPlatformActions.openUserDataDirectory()
                    }
                    Button("打开辅助功能设置…") {
                        SettingsPlatformActions.openAccessibilitySettings()
                    }
                }
                .padding(8)
            }
        }
        .task {
            model.runChecks()
        }
        .onDisappear {
            model.cancel()
        }
    }

    private var summaryCard: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(summaryColor.opacity(0.14))
                if model.isChecking {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: summarySymbol)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(summaryColor)
                }
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 4) {
                Text(model.summaryTitle)
                    .font(.headline)
                Text(model.summaryDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 8) {
                Button("重新检查") {
                    model.runChecks()
                }
                .disabled(model.isChecking || model.isRepairing)

                Button("复制诊断报告") {
                    model.copyReport()
                }
                .buttonStyle(.link)
                .disabled(model.checks.isEmpty || model.isChecking)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(
            cornerRadius: 12,
            style: .continuous
        ))
    }

    private func diagnosticRow(_ check: DiagnosticsCheck) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if check.state == .checking {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: check.state.symbol)
                        .foregroundStyle(color(for: check.state))
                }
            }
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(check.title)
                        .font(.body.weight(.medium))
                    Spacer()
                    Text(check.state.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(color(for: check.state))
                }
                Text(check.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
    }

    private var summarySymbol: String {
        model.problemCount > 0
            ? "exclamationmark.triangle.fill"
            : "checkmark.shield.fill"
    }

    private var summaryColor: Color {
        model.problemCount > 0 ? .orange : .green
    }

    private func color(for state: DiagnosticsCheckState) -> Color {
        switch state {
        case .checking: .secondary
        case .ready: .green
        case .attention: .secondary
        case .problem: .orange
        }
    }
}
