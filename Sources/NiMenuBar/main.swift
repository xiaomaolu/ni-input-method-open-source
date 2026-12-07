import AppKit
import Carbon.HIToolbox
import AIIMEDiagnostics
import Darwin

// This app has a separate identity from the IMK server. Upgrades restore the
// prior enabled state after the package receipt commits.
private let imeID = "com.bluuemp.inputmethod.aiime"
private let imeURL = URL(fileURLWithPath: "/Library/Input Methods/AIIME.app")
private let showSettings = Notification.Name(imeID + ".showSettings")
private let showSetup = Notification.Name("com.bluuemp.ni.menubar.showSetup")

private struct SourceState {
    let installed: Bool
    let registered: Bool
    let enabled: Bool
    let selected: Bool
    let health: InputSourceHealthSnapshot
    var message: String {
        if !installed { return "未找到系统安装版，请重新安装 Ni。" }
        if health.status != .recordsAgree { return health.detail }
        if selected { return "系统当前选择了 Ni输入法" }
        return "输入源记录一致；菜单里找不到时可刷新输入菜单。"
    }
    @MainActor static func read() -> SourceState {
        let health = InputSourceHealthReader.capture()
        return SourceState(
            installed: FileManager.default.isExecutableFile(atPath: imeURL.appendingPathComponent("Contents/MacOS/AIIME").path),
            registered: health.modeRegistered == true,
            enabled: health.configuredEnabled ?? health.modeEnabled ?? false,
            selected: health.modeSelected == true, health: health)
    }
}

@MainActor
private final class MenuBarDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var window: NSWindow?
    private var stateLabel: NSTextField?
    private var enableButton: NSButton?
    private var repairing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "Ni"
        item.button?.font = .systemFont(ofSize: 13, weight: .semibold)
        item.button?.setAccessibilityLabel("Ni输入法菜单")
        let menu = NSMenu()
        menu.delegate = self
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        menu.addItem(NSMenuItem(title: "Ni输入法 \(version)", action: nil, keyEquivalent: ""))
        menu.addItem(status)
        menu.addItem(.separator())
        add("启用与检查…", #selector(openSetup), to: menu)
        add("Ni 设置…", #selector(openSettings), to: menu)
        add("打开键盘设置…", #selector(openKeyboard), to: menu)
        menu.addItem(.separator())
        add("退出菜单栏入口", #selector(quit), to: menu)
        item.menu = menu
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(sourceChanged), name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(sourceChanged), name: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(openSetup), name: showSetup, object: nil)
        refresh()
        finishPendingUpgrade()
        if !CommandLine.arguments.contains("--login") { openSetup() }
    }

    private func finishPendingUpgrade() {
        guard Bundle.main.bundleURL.standardizedFileURL.path == "/Applications/Ni输入法.app",
              let data = try? Data(contentsOf: InputSourceUpgradeRequest.fileURL),
              let request = try? PropertyListDecoder().decode(InputSourceUpgradeRequest.self, from: data),
              let build = Bundle.main.object(forInfoDictionaryKey: "AIIMEBuildIdentifier") as? String,
              request.isEligible(build: build, uid: getuid(),
                completedID: UserDefaults.standard.string(forKey: "lastInputSourceUpgradeAttempt"),
                now: Date().timeIntervalSince1970) else { return }
        guard request.restoreEnabled else {
            UserDefaults.standard.set(request.installationID, forKey: "lastInputSourceUpgradeAttempt")
            return
        }
        Task {
            let deadline = Date().addingTimeInterval(90)
            while Date() < deadline {
                let receipt = await Task.detached {
                    DiagnosticCommandRunner.run(URL(fileURLWithPath: "/usr/sbin/pkgutil"),
                        arguments: ["--pkg-info-plist", "com.bluuemp.inputmethod.aiime.pkg"], timeout: 3)
                }.value
                if receipt.status == 0, request.receiptCommitted(Data(receipt.output.utf8)) {
                    guard let latestData = try? Data(contentsOf: InputSourceUpgradeRequest.fileURL),
                          let latest = try? PropertyListDecoder().decode(InputSourceUpgradeRequest.self, from: latestData),
                          latest.installationID == request.installationID else { return }
                    // A manual refresh may be in flight while the receipt commits.
                    // Keep this installation pending until it can actually run.
                    if repairing {
                        try? await Task.sleep(for: .milliseconds(500))
                        continue
                    }
                    // Failed commands remain pending for the next companion launch.
                    repairing = true
                    enableButton?.isEnabled = false
                    var arguments = ["--refresh-input-source", "--expected-build", build, "--restore-enabled"]
                    if request.restoreSelected { arguments.append("--restore-selection") }
                    let invocation = arguments
                    let result = await Task.detached {
                        DiagnosticCommandRunner.run(imeURL.appendingPathComponent("Contents/MacOS/AIIME"),
                            arguments: invocation, timeout: 20)
                    }.value
                    if result.status == 0 {
                        UserDefaults.standard.set(request.installationID, forKey: "lastInputSourceUpgradeAttempt")
                    }
                    repairing = false
                    enableButton?.isEnabled = true
                    refresh()
                    if result.status != 0 {
                        stateLabel?.stringValue = "输入菜单刷新尚未确认，可点击“刷新输入菜单”重试。"
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func add(_ title: String, _ action: Selector, to menu: NSMenu) {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        menu.addItem(entry)
    }
    func menuWillOpen(_ menu: NSMenu) { refresh() }
    @objc private func sourceChanged() { refresh() }
    private func refresh() {
        let state = SourceState.read()
        status.title = state.message
        enableButton?.title = state.enabled ? "刷新输入菜单" : "启用 Ni"
        // Status is already shown inside the menu. Reassigning a tooltip on
        // input-source notifications can leave a persistent floating help tag.
        item?.button?.toolTip = nil
        if !repairing { stateLabel?.stringValue = state.message }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSetup()
        return true
    }
    @objc private func openSetup() {
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 340), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            panel.title = "Ni输入法 · 启用与检查"
            panel.isReleasedWhenClosed = false
            let heading = NSTextField(labelWithString: "开始使用 Ni")
            heading.font = .systemFont(ofSize: 22, weight: .semibold)
            let state = NSTextField(wrappingLabelWithString: SourceState.read().message)
            state.font = .systemFont(ofSize: 14, weight: .medium)
            stateLabel = state
            let body = NSTextField(wrappingLabelWithString: "1. 首次使用请点击“启用 Ni”。\n2. 已启用却在系统输入菜单找不到时，点击“刷新输入菜单”。\n3. 从系统输入菜单选择 Ni，再到文本框试着输入。\n\n升级后会自动刷新此前已启用的 Ni。若仍找不到，请打开键盘设置确认 Ni 已添加。菜单栏的 Ni 是设置入口，实际输入法由系统输入菜单切换。")
            body.textColor = .secondaryLabelColor
            body.font = .systemFont(ofSize: 13)
            let enable = NSButton(title: "启用 Ni", target: self, action: #selector(enableSource))
            enable.bezelStyle = .rounded
            enableButton = enable
            let keyboard = NSButton(title: "键盘设置…", target: self, action: #selector(openKeyboard))
            keyboard.bezelStyle = .rounded
            let settings = NSButton(title: "Ni 设置…", target: self, action: #selector(openSettings))
            settings.bezelStyle = .rounded
            let row = NSStackView(views: [enable, keyboard, settings])
            row.spacing = 10
            let stack = NSStackView(views: [heading, state, body, row])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 16
            stack.translatesAutoresizingMaskIntoConstraints = false
            panel.contentView!.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor, constant: -24),
                stack.topAnchor.constraint(equalTo: panel.contentView!.topAnchor, constant: 24),
                stack.bottomAnchor.constraint(lessThanOrEqualTo: panel.contentView!.bottomAnchor, constant: -24),
                body.widthAnchor.constraint(equalTo: stack.widthAnchor),
                state.widthAnchor.constraint(equalTo: stack.widthAnchor),
            ])
            panel.center()
            window = panel
        }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    @objc private func enableSource() {
        guard !repairing else { return }
        repairing = true
        enableButton?.isEnabled = false
        stateLabel?.stringValue = "正在刷新 Ni 输入源…"
        let executable = imeURL.appendingPathComponent("Contents/MacOS/AIIME")
        Task {
            let result = await Task.detached {
                DiagnosticCommandRunner.run(executable, arguments: ["--refresh-input-source"], timeout: 15)
            }.value
            repairing = false
            enableButton?.isEnabled = true
            refresh()
            if result.status != 0 {
                stateLabel?.stringValue = "刷新未确认，请在键盘设置中检查 Ni，并复制诊断报告。"
            }
            openKeyboard()
        }
    }
    @objc private func openKeyboard() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }
    @objc private func openSettings() {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: imeID).first {
            $0.bundleURL?.standardizedFileURL == imeURL.standardizedFileURL
        }
        if running != nil {
            DistributedNotificationCenter.default().postNotificationName(showSettings, object: nil, userInfo: nil, deliverImmediately: true)
        } else {
            let config = NSWorkspace.OpenConfiguration()
            config.arguments = ["--show-settings"]
            NSWorkspace.shared.openApplication(at: imeURL, configuration: config) { _, error in
                guard error != nil else { return }
                Task { @MainActor in
                    self.openSetup()
                    self.stateLabel?.stringValue = "无法打开 Ni 设置，请确认系统安装版完整。"
                }
            }
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

if CommandLine.arguments.contains("--diagnose-status") {
    let state = SourceState.read()
    print("installed=\(state.installed) registered=\(state.registered) enabled=\(state.enabled) selected=\(state.selected)")
    print("configured_enabled=\(state.health.configuredEnabled.map { $0 ? "true" : "false" } ?? "unknown")")
    print(state.health.reportFields.joined(separator: "\n"))
    print("native_menu_validation=not_performed")
    exit(0)
}
// LaunchServices can expose neither process while launchd and Finder start at
// once. An OS lock, held for the complete process lifetime, closes that race.
// Do not unlink the lock file: another process may already be waiting on it.
private let lockDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.bluuemp.ni.menubar", isDirectory: true)
do {
    try FileManager.default.createDirectory(at: lockDirectory, withIntermediateDirectories: true)
} catch {
    fputs("Ni menu entry: could not create instance lock directory.\n", stderr)
    exit(EXIT_FAILURE)
}
private let instanceLock = open(lockDirectory.appendingPathComponent("instance.lock").path,
                                O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
guard instanceLock >= 0 else { exit(EXIT_FAILURE) }
if flock(instanceLock, LOCK_EX | LOCK_NB) != 0 {
    guard errno == EWOULDBLOCK else { close(instanceLock); exit(EXIT_FAILURE) }
    if !CommandLine.arguments.contains("--login") {
        DistributedNotificationCenter.default().postNotificationName(showSetup, object: nil, userInfo: nil, deliverImmediately: true)
    }
    close(instanceLock)
    exit(EXIT_SUCCESS)
}
let application = NSApplication.shared
private let delegate = MenuBarDelegate()
application.setActivationPolicy(.accessory)
application.delegate = delegate
application.run()
withExtendedLifetime(delegate) {}
close(instanceLock)
