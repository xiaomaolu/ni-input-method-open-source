import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import Foundation

enum DiagnosticsCheckKind: String, CaseIterable, Sendable {
    case installation
    case inputSource
    case rime
    case userData
    case updater
    case ai
    case accessibility
}

enum DiagnosticsCheckState: Sendable {
    case checking
    case ready
    case attention
    case problem

    var title: String {
        switch self {
        case .checking: "检查中"
        case .ready: "正常"
        case .attention: "可选设置"
        case .problem: "需处理"
        }
    }

    var symbol: String {
        switch self {
        case .checking: "arrow.trianglehead.2.clockwise.rotate.90"
        case .ready: "checkmark.circle.fill"
        case .attention: "info.circle.fill"
        case .problem: "exclamationmark.triangle.fill"
        }
    }
}

struct DiagnosticsCheck: Identifiable, Sendable {
    let kind: DiagnosticsCheckKind
    let title: String
    let detail: String
    let state: DiagnosticsCheckState

    var id: DiagnosticsCheckKind { kind }
}

private struct DiagnosticsCommandResult: Sendable {
    let status: Int32
    let output: String

    var succeeded: Bool { status == 0 }
}

private struct UpdateFeedResult: Sendable {
    let state: DiagnosticsCheckState
    let detail: String
}

private struct RepairResult: Sendable {
    let succeeded: Bool
    let message: String
}

@MainActor
final class DiagnosticsSettingsModel: ObservableObject {
    static let primaryInputModeIdentifier =
        "com.bluuemp.inputmethod.aiime.pinyin"
    static let canonicalApplicationURL = URL(
        fileURLWithPath: "/Library/Input Methods/AIIME.app",
        isDirectory: true
    )

    @Published private(set) var checks: [DiagnosticsCheck] = []
    @Published private(set) var isChecking = false
    @Published private(set) var isRepairing = false
    @Published private(set) var repairMessage: String?

    private var checkTask: Task<Void, Never>?
    private var repairTask: Task<Void, Never>?

    var problemCount: Int {
        checks.filter { $0.state == .problem }.count
    }

    var attentionCount: Int {
        checks.filter { $0.state == .attention }.count
    }

    var summaryTitle: String {
        if isChecking { return "正在检查 Ni输入法…" }
        if problemCount > 0 { return "发现 \(problemCount) 项需要处理" }
        if attentionCount > 0 { return "核心输入功能正常" }
        return "Ni输入法运行正常"
    }

    var summaryDetail: String {
        if isChecking { return "正在验证输入源、Rime 引擎和在线更新。" }
        if problemCount > 0 {
            return "可先使用下方的“一键刷新输入法”，再重新检查。"
        }
        if attentionCount > 0 {
            return "可选功能尚未完全配置，不影响普通拼音输入。"
        }
        return "安装、候选引擎、用户数据和更新通道均已就绪。"
    }

    var canRepair: Bool {
        !isChecking && !isRepairing && Self.canonicalInstallationIsValid
    }

    func runChecks(clearRepairMessage: Bool = true) {
        checkTask?.cancel()
        if clearRepairMessage {
            repairMessage = nil
        }
        isChecking = true
        checks = DiagnosticsCheckKind.allCases.map(Self.checkingPlaceholder)

        let executableURL = Bundle.main.executableURL
        let feedURL = Self.configuredFeedURL
        let localChecks = Self.localChecks()

        checkTask = Task { [weak self] in
            guard let self else { return }

            let rimeResult = await Task.detached(priority: .userInitiated) {
                guard let executableURL else {
                    return DiagnosticsCommandResult(
                        status: -1,
                        output: "找不到当前可执行文件"
                    )
                }
                return Self.runCommand(
                    executableURL,
                    arguments: ["--diagnose-engine"]
                )
            }.value

            guard !Task.isCancelled else { return }
            let updateResult = await Self.inspectUpdateFeed(at: feedURL)
            guard !Task.isCancelled else { return }

            var resolved = localChecks
            resolved.append(Self.rimeCheck(from: rimeResult))
            resolved.append(Self.updateCheck(from: updateResult))
            resolved.sort {
                Self.order(of: $0.kind) < Self.order(of: $1.kind)
            }
            checks = resolved
            isChecking = false
        }
    }

    func refreshInputMethod() {
        guard canRepair else {
            repairMessage = "未找到有效的系统安装版，请先通过 DMG 安装 Ni输入法。"
            return
        }

        repairTask?.cancel()
        isRepairing = true
        repairMessage = "正在重新注册输入源并刷新菜单…"
        let applicationURL = Self.canonicalApplicationURL

        repairTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Self.performSafeRefresh(applicationURL: applicationURL)
            }.value
            guard let self, !Task.isCancelled else { return }
            isRepairing = false
            repairMessage = result.message
            runChecks(clearRepairMessage: false)
        }
    }

    func copyReport() {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "未知"
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? "未知"
        let lines = checks.map {
            "[\($0.state.title)] \($0.title)：\($0.detail)"
        }
        let report = ([
            "Ni输入法 \(version) (\(build))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "当前程序：\(Bundle.main.bundleURL.path)",
            "用户数据：\(AIIMEPreferences.userDataURL.path)",
        ] + lines).joined(separator: "\n")
        SettingsPlatformActions.copyDiagnostics(report)
    }

    func cancel() {
        checkTask?.cancel()
        repairTask?.cancel()
    }

    static var configurationIsValid: Bool {
        DiagnosticsCheckKind.allCases.count == 7
            && primaryInputModeIdentifier.hasSuffix(".pinyin")
    }

    private static func checkingPlaceholder(
        for kind: DiagnosticsCheckKind
    ) -> DiagnosticsCheck {
        DiagnosticsCheck(
            kind: kind,
            title: title(for: kind),
            detail: "正在检查…",
            state: .checking
        )
    }

    private static func localChecks() -> [DiagnosticsCheck] {
        [
            installationCheck(),
            inputSourceCheck(),
            userDataCheck(),
            aiCheck(),
            accessibilityCheck(),
        ]
    }

    private static func installationCheck() -> DiagnosticsCheck {
        let currentURL = Bundle.main.bundleURL.standardizedFileURL
        if canonicalInstallationIsValid {
            let version = Bundle(url: canonicalApplicationURL)?
                .object(forInfoDictionaryKey: "CFBundleShortVersionString")
                as? String ?? "未知版本"
            return DiagnosticsCheck(
                kind: .installation,
                title: title(for: .installation),
                detail: "已安装到系统输入法目录 · \(version)",
                state: .ready
            )
        }
        let detail = currentURL.path.contains("/Library/Input Methods/")
            ? "系统安装位置中的 App 不完整或标识不匹配"
            : "当前是本地构建；系统目录中未找到有效安装版"
        return DiagnosticsCheck(
            kind: .installation,
            title: title(for: .installation),
            detail: detail,
            state: .problem
        )
    }

    private static var canonicalInstallationIsValid: Bool {
        let executableURL = canonicalApplicationURL
            .appendingPathComponent("Contents/MacOS/AIIME")
        guard
            FileManager.default.isExecutableFile(atPath: executableURL.path),
            let bundle = Bundle(url: canonicalApplicationURL),
            bundle.bundleIdentifier == "com.bluuemp.inputmethod.aiime"
        else {
            return false
        }
        return true
    }

    private static func inputSourceCheck() -> DiagnosticsCheck {
        let sources = TISCreateInputSourceList(nil, true).takeRetainedValue()
            as NSArray
        var matching: [TISInputSource] = []
        for case let source as TISInputSource in sources {
            if stringProperty(source, kTISPropertyInputSourceID)
                == primaryInputModeIdentifier
            {
                matching.append(source)
            }
        }
        guard let source = matching.first else {
            return DiagnosticsCheck(
                kind: .inputSource,
                title: title(for: .inputSource),
                detail: "macOS 尚未发现 Ni输入法的拼音输入源",
                state: .problem
            )
        }
        let enabled = boolProperty(
            source,
            kTISPropertyInputSourceIsEnabled
        ) ?? false
        return DiagnosticsCheck(
            kind: .inputSource,
            title: title(for: .inputSource),
            detail: enabled
                ? "已注册并在键盘输入源中启用"
                : "已注册，但尚未在键盘输入源中启用",
            state: enabled ? .ready : .problem
        )
    }

    private static func userDataCheck() -> DiagnosticsCheck {
        do {
            try FileManager.default.createDirectory(
                at: AIIMEPreferences.userDataURL,
                withIntermediateDirectories: true
            )
            let writable = FileManager.default.isWritableFile(
                atPath: AIIMEPreferences.userDataURL.path
            )
            return DiagnosticsCheck(
                kind: .userData,
                title: title(for: .userData),
                detail: writable
                    ? "用户词频、翻译缓存和个人词库可写入"
                    : "用户数据目录不可写",
                state: writable ? .ready : .problem
            )
        } catch {
            return DiagnosticsCheck(
                kind: .userData,
                title: title(for: .userData),
                detail: "无法准备用户数据目录：\(error.localizedDescription)",
                state: .problem
            )
        }
    }

    private static func aiCheck() -> DiagnosticsCheck {
        let preferences = AIIMEPreferences.aiSnapshot
        guard preferences.allowed else {
            return DiagnosticsCheck(
                kind: .ai,
                title: title(for: .ai),
                detail: "AI 已关闭，普通拼音和本地翻译不受影响",
                state: .attention
            )
        }
        let endpoint = preferences.endpoint.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let model = preferences.model.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let keyIsReady: Bool
        do {
            if preferences.provider.requiresAPIKey {
                keyIsReady = !(try AIIMEKeychain.readAPIKey()).isEmpty
            } else {
                keyIsReady = true
            }
        } catch {
            return DiagnosticsCheck(
                kind: .ai,
                title: title(for: .ai),
                detail: "无法读取 macOS 钥匙串：\(error.localizedDescription)",
                state: .problem
            )
        }
        guard !endpoint.isEmpty, !model.isEmpty, keyIsReady else {
            return DiagnosticsCheck(
                kind: .ai,
                title: title(for: .ai),
                detail: "AI 已开启，但接口地址、模型或 API Key 尚未完整配置",
                state: .problem
            )
        }
        return DiagnosticsCheck(
            kind: .ai,
            title: title(for: .ai),
            detail: "\(preferences.provider.title) 配置已就绪 · \(model)",
            state: .ready
        )
    }

    private static func accessibilityCheck() -> DiagnosticsCheck {
        let trusted = AXIsProcessTrusted()
        return DiagnosticsCheck(
            kind: .accessibility,
            title: title(for: .accessibility),
            detail: trusted
                ? "已允许访问，原位翻译可尝试替换已输入文本"
                : "未允许；仅影响原位翻译，不影响普通输入",
            state: trusted ? .ready : .attention
        )
    }

    private static func rimeCheck(
        from result: DiagnosticsCommandResult
    ) -> DiagnosticsCheck {
        let ready = result.succeeded && result.output.contains("engine=ready")
        return DiagnosticsCheck(
            kind: .rime,
            title: title(for: .rime),
            detail: ready
                ? "引擎启动正常，nihao 可生成并提交“你好”"
                : "Rime 引擎自检失败：\(compactOutput(result.output))",
            state: ready ? .ready : .problem
        )
    }

    private static func updateCheck(
        from result: UpdateFeedResult
    ) -> DiagnosticsCheck {
        DiagnosticsCheck(
            kind: .updater,
            title: title(for: .updater),
            detail: result.detail,
            state: result.state
        )
    }

    private static var configuredFeedURL: URL? {
        guard let value = Bundle.main.object(
            forInfoDictionaryKey: "SUFeedURL"
        ) as? String else {
            return nil
        }
        return URL(string: value)
    }

    private static func inspectUpdateFeed(
        at url: URL?
    ) async -> UpdateFeedResult {
        guard SoftwareUpdateController.configurationIsValid, let url else {
            return UpdateFeedResult(
                state: .problem,
                detail: "在线更新地址或签名验证配置不完整"
            )
        }
        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadRevalidatingCacheData
            request.timeoutInterval = 8
            let (data, response) = try await URLSession.shared.data(for: request)
            guard
                let http = response as? HTTPURLResponse,
                (200 ..< 300).contains(http.statusCode),
                let text = String(data: data, encoding: .utf8),
                text.contains("sparkle:shortVersionString"),
                text.contains("sparkle:edSignature")
            else {
                return UpdateFeedResult(
                    state: .problem,
                    detail: "更新源响应异常或缺少签名信息"
                )
            }
            let latest = firstCapture(
                in: text,
                pattern: #"<sparkle:shortVersionString>([^<]+)"#
            ) ?? "未知"
            return UpdateFeedResult(
                state: .ready,
                detail: "在线更新源和 Ed25519 签名信息可用 · 最新 \(latest)"
            )
        } catch {
            return UpdateFeedResult(
                state: .attention,
                detail: "暂时无法联系更新源，可在联网后重试"
            )
        }
    }

    nonisolated private static func performSafeRefresh(
        applicationURL: URL
    ) -> RepairResult {
        let executableURL = applicationURL
            .appendingPathComponent("Contents/MacOS/AIIME")
        let launchServicesURL = URL(
            fileURLWithPath:
                "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        )
        let registration = runCommand(
            launchServicesURL,
            arguments: ["-f", applicationURL.path]
        )
        guard registration.succeeded else {
            return RepairResult(
                succeeded: false,
                message: "无法刷新 LaunchServices：\(compactOutput(registration.output))"
            )
        }

        let inputSource = runCommand(
            executableURL,
            arguments: ["--install-input-source"]
        )
        guard inputSource.succeeded else {
            return RepairResult(
                succeeded: false,
                message: "输入源重新注册失败：\(compactOutput(inputSource.output))"
            )
        }

        let domain = "gui/\(getuid())/com.apple.TextInputMenuAgent"
        _ = runCommand(
            URL(fileURLWithPath: "/bin/launchctl"),
            arguments: ["kickstart", "-k", domain]
        )
        _ = runCommand(
            URL(fileURLWithPath: "/usr/bin/open"),
            arguments: ["-g", "-j", applicationURL.path]
        )
        return RepairResult(
            succeeded: true,
            message: "已重新注册并启用 Ni输入法，无需退出登录或重启。"
        )
    }

    nonisolated private static func runCommand(
        _ executableURL: URL,
        arguments: [String]
    ) -> DiagnosticsCommandResult {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return DiagnosticsCommandResult(
                status: process.terminationStatus,
                output: String(decoding: data, as: UTF8.self)
            )
        } catch {
            return DiagnosticsCommandResult(
                status: -1,
                output: error.localizedDescription
            )
        }
    }

    private static func stringProperty(
        _ source: TISInputSource,
        _ key: CFString
    ) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else {
            return nil
        }
        return Unmanaged<CFString>
            .fromOpaque(pointer)
            .takeUnretainedValue() as String
    }

    private static func boolProperty(
        _ source: TISInputSource,
        _ key: CFString
    ) -> Bool? {
        guard let pointer = TISGetInputSourceProperty(source, key) else {
            return nil
        }
        let value = Unmanaged<CFBoolean>
            .fromOpaque(pointer)
            .takeUnretainedValue()
        return CFBooleanGetValue(value)
    }

    nonisolated private static func compactOutput(_ value: String) -> String {
        let normalized = value
            .split(whereSeparator: \Character.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? "未知错误" : String(normalized.prefix(140))
    }

    private static func firstCapture(
        in value: String,
        pattern: String
    ) -> String? {
        guard
            let expression = try? NSRegularExpression(pattern: pattern),
            let match = expression.firstMatch(
                in: value,
                range: NSRange(value.startIndex..., in: value)
            ),
            let range = Range(match.range(at: 1), in: value)
        else {
            return nil
        }
        return String(value[range])
    }

    private static func order(of kind: DiagnosticsCheckKind) -> Int {
        DiagnosticsCheckKind.allCases.firstIndex(of: kind) ?? .max
    }

    private static func title(for kind: DiagnosticsCheckKind) -> String {
        switch kind {
        case .installation: "安装位置"
        case .inputSource: "输入源注册"
        case .rime: "本地拼音引擎"
        case .userData: "词库与输入记忆"
        case .updater: "在线更新"
        case .ai: "AI 配置"
        case .accessibility: "辅助功能权限"
        }
    }
}
