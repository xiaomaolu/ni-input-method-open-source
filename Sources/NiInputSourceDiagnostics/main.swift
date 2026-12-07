import AIIMEDiagnostics
import Carbon.HIToolbox
import Foundation

/// An explicit, bounded, read-only CLI. Never run this inside the IME or an
/// installer hook. In particular, no register/enable/select/open/kill commands.
@main @MainActor
enum CaptureInputSourceDiagnostics {
    static let bundleID = "com.bluuemp.inputmethod.aiime"
    static let appPath = "/Library/Input Methods/AIIME.app"
    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    static func main() async {
        guard let options = InputSourceCaptureOptions(arguments: Array(CommandLine.arguments.dropFirst())) else {
            fputs("Usage: NiInputSourceDiagnostics [seconds: 0...60 | --installation]\n", stderr)
            exit(2)
        }
        do { try await capture(options: options) }
        catch {
            fputs("Diagnostic capture failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func capture(options: InputSourceCaptureOptions) async throws {
        let duration = options.duration
        let manager = FileManager.default
        let root = manager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/NiInputMethod/Diagnostics")
        let name = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-") + "-" + UUID().uuidString
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        func save(_ name: String, _ text: String) throws {
            let url = directory.appendingPathComponent(name)
            try Data(text.utf8).write(to: url, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        func json(_ object: Any) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
        }
        func run(_ executable: String, _ arguments: [String], limit: Int = 256 * 1024) async -> DiagnosticCommandRunner.Result {
            // LS/log queries can take seconds. Keep the main actor available
            // for TIS notification delivery throughout these queries.
            await Task.detached {
                DiagnosticCommandRunner.run(URL(fileURLWithPath: executable), arguments: arguments, timeout: 15, outputLimit: limit)
            }.value
        }
        func captureRegistration(_ phase: String) async throws {
            let started = Date()
            // Do not pass an app path to lsregister: that would REGISTER it.
            let result = await run(lsregister, ["-dump"], limit: 32 * 1024 * 1024)
            // Parsing a large LS dump must not block notification delivery either.
            let records = await Task.detached {
                InputSourceDiagnosticFormatting.niRegistrations(in: result.output)
            }.value
            let data = try JSONEncoder().encode(records)
            let report: [String: Any] = [
                "time": ISO8601DateFormatter().string(from: Date()), "phase": phase,
                "query_started_at": ISO8601DateFormatter().string(from: started),
                "command_status": result.status,
                "output_truncated": result.output.contains("[诊断输出已截断]"),
                "records": try JSONSerialization.jsonObject(with: data),
                "scope": "launchservices_only_not_menu_validation",
            ]
            try save("launchservices-\(phase).json", try json(report) + "\n")
        }
        func captureProcesses(_ phase: String) async throws {
            // comm is the executable name, NOT args/command; never capture tokens.
            let result = await run("/bin/ps", ["-axo", "pid=,lstart=,comm="], limit: 2 * 1024 * 1024)
            let suffixes = ["/AIIME.app/Contents/MacOS/AIIME", "/WeType.app/Contents/MacOS/WeType", "/TextInputMenuAgent.app/Contents/MacOS/TextInputMenuAgent", "/MenuBarAgent.app/Contents/MacOS/MenuBarAgent", "/imklaunchagent"]
            let lines = result.output.split(separator: "\n").filter { line in suffixes.contains { line.hasSuffix($0) } }
            try save("processes-\(phase).log", "command_status=\(result.status)\n" + lines.joined(separator: "\n") + "\n")
        }

        func installedVersion() -> [String: String] {
            let infoURL = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/Info.plist")
            let info = (try? Data(contentsOf: infoURL)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any] ?? [:]
            return ["build": info["AIIMEBuildIdentifier"] as? String ?? "unknown",
                    "bundle_version": info["CFBundleVersion"] as? String ?? "unknown"]
        }
        let installedBefore = installedVersion()
        // Read only public input-method identity metadata, never preferences,
        // model configuration, editor content, or authentication material.
        var bundleIdentities: [[String: Any]] = []
        for path in [appPath, "/Library/Input Methods/WeType.app",
                     manager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods/AIIME.app").path,
                     manager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods/WeType.app").path] {
            let plist = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
            guard let data = try? Data(contentsOf: plist),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
            var identity: [String: Any] = ["path": path]
            for key in ["CFBundleIdentifier", "CFBundleName", "CFBundleDisplayName", "CFBundleShortVersionString",
                        "CFBundleVersion", "AIIMEBuildIdentifier", "TISInputSourceID", "InputMethodConnectionName",
                        "tsInputMethodIconFileKey", "ComponentInputModeDict"] {
                if let value = info[key] { identity[key] = value }
            }
            bundleIdentities.append(identity)
        }
        try save("bundle-identities.json", try json(bundleIdentities) + "\n")
        var summary: [String: Any] = [
            "schema": 2, "read_only": true, "capture_seconds": duration,
            "capture_complete": false,
            "mode": options.observesInstallation ? "installation_observation" : "snapshot",
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "build": installedBefore["build"]!, "bundle_version": installedBefore["bundle_version"]!,
            "build_phase": "capture_start", "installed_before": installedBefore,
            "menu_visibility": "not_verified", "physical_keyboard": "not_verified",
            "privacy": "No input text, keystrokes, clipboard, credentials, endpoints or process arguments collected",
        ]
        try save("summary.json", try json(summary) + "\n")
        try save("input-sources.jsonl", "")
        let timelineFile = try FileHandle(forWritingTo: directory.appendingPathComponent("input-sources.jsonl"))
        defer { try? timelineFile.close() }

        let snapshots = SnapshotBuffer(file: timelineFile)
        let center = DistributedNotificationCenter.default()
        let notificationEvents: [(CFString, InputSourceObservationTimeline.Event)] = [
            (kTISNotifyEnabledKeyboardInputSourcesChanged, .enabledNotification),
            (kTISNotifySelectedKeyboardInputSourceChanged, .selectedNotification),
        ]
        let observers = notificationEvents.map { name, event in
            // Notifications are global; never persist object/userInfo or treat
            // delivery as proof that Ni changed or became visible in the menu.
            center.addObserver(forName: Notification.Name(name as String), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { snapshots.record(event) }
            }
        }
        defer { observers.forEach { center.removeObserver($0) } }
        snapshots.record(.initial)
        let polling = Task { @MainActor in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if !Task.isCancelled { snapshots.record(.poll) }
            }
        }
        defer { polling.cancel() }
        print("Capturing read-only diagnostics: \(directory.path)")
        print("Listener active; collecting baseline (no system changes).")
        fflush(stdout)
        try await captureRegistration("before")
        try await captureProcesses("before")
        snapshots.record(.baselineComplete)
        print("Observation ready: \(duration) seconds. Only perform the operation agreed for this test.")
        if options.observesInstallation {
            print("监听已就绪：接下来记录 5 分钟。现在可手动打开安装包；安装后查看菜单并截图。")
            print("不要关闭这个窗口；菜单缺失时先保留现场，不要删除重加或点击修复。")
        }
        fflush(stdout)
        if duration > 0 { try await Task.sleep(for: .seconds(duration)) }
        snapshots.record(.observationComplete)
        try await captureRegistration("after")
        try await captureProcesses("after")
        snapshots.record(.final)
        polling.cancel()
        observers.forEach { center.removeObserver($0) }
        if let error = snapshots.writeError { throw error }
        try timelineFile.synchronize()

        // Only categories/messages with structural facts. Exclude AI payloads,
        // generic input text logs, arbitrary installer stdout, and all argv.
        let predicate = """
        (subsystem == "com.bluuemp.inputmethod.aiime" AND
          (category == "InputSourceTrace" OR category == "InputSourceRegistration" OR category == "Lifecycle" OR
           (category == "InputSession" AND (eventMessage == "Input method activated" OR eventMessage == "Input method deactivated")) OR
           (category == "CandidateWindow" AND (eventMessage BEGINSWITH "Candidate panel presentation " OR eventMessage BEGINSWITH "Candidate surface prepared")))) OR
        (process == "lsd" AND
          ((category == "registration" AND (eventMessage CONTAINS "will be registered launch-disabled" OR eventMessage CONTAINS "will be registered trusted")) OR
           (category == "TransactionLog" AND eventMessage BEGINSWITH "com.bluuemp.inputmethod.aiime/")))
        """
        let logs = await run("/usr/bin/log", ["show", "--last", "15m", "--style", "compact", "--info", "--debug", "--predicate", predicate])
        try save("system-timeline.log", "command_status=\(logs.status)\n" + logs.output)
        try save("README.txt", """
        Ni 输入源诊断（只读，未自动修复）
        before/after：LaunchServices 标记及进程快照；input-sources：TIS 状态。
        监听早于初始 LS 查询，持续到结束快照；Observation ready 后为指定操作窗口。
        时间线逐条落盘，含毫秒时间、顺序、会话上下文和丢弃计数，最多 240 条。
        通知是全局输入源事件，不一定由 Ni 引起；会话/UID 匹配不是菜单或授权验证。
        capture_complete=false 或缺少 final 表示采集中断；0 秒不会覆盖之后的手动操作。
        system-timeline：最近 15 分钟的有限系统/生命周期日志，最多 256 KiB。
        command_status 非 0 / output_truncated 表示证据不完整，不表示输入法故障。
        launch-disabled、TIS enabled 和菜单实际可见是不同观察，不能相互替代。
        系统登记日志中的 <private> 路径及其他登记噪声不应自动归因到 Ni。
        缺少事件可能是系统日志已清理或该版本尚未包含埋点，不代表事件未发生。
        本地保存，未上传；共享前请检查。实际菜单与实体键盘输入需人工确认。
        bundle-identities：Ni/微信的安装位置、版本、连接名、输入源 ID 和图标配置。
        input-sources：同时记录 Ni/微信的名称、图标路径及当前系统选中的输入源。
        input_source_health：Ni 拼音模式注册/启用/可选择状态与两种系统启用列表的交叉检查；不保存原始偏好列表。
        """ + "\n")
        summary["capture_complete"] = true
        summary["installed_after"] = installedVersion()
        summary["timeline_records"] = snapshots.timeline.count
        summary["dropped_events"] = snapshots.timeline.droppedEvents
        try save("summary.json", try json(summary) + "\n")
        print("Capture complete (not a functional PASS): \(directory.path)")
    }

    @MainActor private final class SnapshotBuffer {
        let file: FileHandle
        var writeError: Error?
        lazy var timeline = InputSourceObservationTimeline { [weak self] line in
            guard let self, self.writeError == nil else { return }
            do { try self.file.write(contentsOf: Data((line + "\n").utf8)) }
            catch { self.writeError = error }
        }

        init(file: FileHandle) { self.file = file }

        func record(_ event: InputSourceObservationTimeline.Event) {
            timeline.record(event) {
                let context = InputSourceSessionContext.capture()
                return [
                    "input_source_health": InputSourceHealthReader.capture().reportFields,
                    "installed": sources(allInstalled: true), "enabled_list": sources(allInstalled: false),
                    "current_source": sourceIdentity(TISCopyCurrentKeyboardInputSource().takeRetainedValue()),
                    "session_context": context.logFields,
                    "tis_sample_thread_is_main": Thread.isMainThread,
                ]
            }
        }
    }

    static func sources(allInstalled: Bool) -> [[String: Any]] {
        // TIS requires the actual main thread, not merely actor serialization.
        guard Thread.isMainThread else {
            fputs("Diagnostic capture stopped: TIS requires the main thread.\n", stderr)
            exit(1)
        }
        return [bundleID, "com.tencent.inputmethod.wetype"].flatMap { identifier -> [[String: Any]] in
            let filter = [kTISPropertyBundleID as String: identifier] as CFDictionary
            let sources = TISCreateInputSourceList(filter, allInstalled).takeRetainedValue() as NSArray
            return sources.map { sourceIdentity($0 as! TISInputSource) }
        }
    }

    static func sourceIdentity(_ source: TISInputSource) -> [String: Any] {
        func string(_ key: CFString) -> String {
            guard let pointer = TISGetInputSourceProperty(source, key) else { return "unknown" }
            return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
        }
        func flag(_ key: CFString) -> Bool {
            guard let pointer = TISGetInputSourceProperty(source, key) else { return false }
            return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue())
        }
        let icon = TISGetInputSourceProperty(source, kTISPropertyIconImageURL).map {
            (Unmanaged<CFURL>.fromOpaque($0).takeUnretainedValue() as URL).path
        } ?? "unknown"
        return ["id": string(kTISPropertyInputSourceID), "bundle": string(kTISPropertyBundleID),
                "name": string(kTISPropertyLocalizedName), "mode": string(kTISPropertyInputModeID), "icon": icon,
                "enabled": flag(kTISPropertyInputSourceIsEnabled), "selected": flag(kTISPropertyInputSourceIsSelected),
                "selectable": flag(kTISPropertyInputSourceIsSelectCapable)]
    }
}
