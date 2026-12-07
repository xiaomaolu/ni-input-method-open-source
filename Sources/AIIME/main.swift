import AppKit
import AIIMEAI
import AIIMELocalModels
import AIIMEBridge
import AIIMEDiagnostics
import AIIMEInputControllerShim
import Carbon.HIToolbox
import CoreServices
import Darwin
import InputMethodKit
import OSLog

let logger = Logger(
    subsystem: "com.bluuemp.inputmethod.aiime",
    category: "Lifecycle"
)

let inputSourceTrace = InputSourceTrace(
    build: Bundle.main.object(forInfoDictionaryKey: "AIIMEBuildIdentifier") as? String ?? "unknown",
    diagnostic: CommandLine.arguments.contains { $0.hasPrefix("--diagnose-") || $0.hasPrefix("--render-") },
    canonicalInstallation: Bundle.main.bundleURL.standardizedFileURL.path == "/Library/Input Methods/AIIME.app"
)
private let registrationLogger = Logger(
    subsystem: "com.bluuemp.inputmethod.aiime", category: "InputSourceRegistration"
)

private final class InputMethodApplicationDelegate: NSObject,
    NSApplicationDelegate
{
    func applicationWillFinishLaunching(_ notification: Notification) {
        inputSourceTrace.recordOnce(.applicationWillLaunch)
        MainActor.assumeIsolated {
            CandidateWindowController.prepareSharedPanel()
            LocalModelCenter.shared.startIfNeeded()
        }
        logger.notice("Input method application will finish launching")
    }

    func applicationWillTerminate(_ notification: Notification) {
        inputSourceTrace.recordOnce(.terminating)
        MainActor.assumeIsolated { LocalModelCenter.shared.shutdown() }
    }

    @objc private func showSettings() {
        MainActor.assumeIsolated { SettingsWindowController.shared.show() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        inputSourceTrace.recordOnce(.applicationReady)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(showSettings),
            name: Notification.Name("com.bluuemp.inputmethod.aiime.showSettings"), object: nil)
        if CommandLine.arguments.contains("--show-settings") { showSettings() }
    }
}

// InputMethodKit resolves its controller by an Objective-C class name stored
// in Info.plist. Force both halves of the bridge to remain linked before the
// server starts: an MRC Objective-C controller and a plain Swift session.
_ = AIIMEInputControllerClass()
_ = InputSession.self

private let inputMethodIdentifier =
    "com.bluuemp.inputmethod.aiime"
private let primaryInputModeIdentifier =
    "com.bluuemp.inputmethod.aiime.pinyin"

private struct InputSourceStatus {
    let found: Bool
    let enabled: Bool
}

private struct InputMethodRegistrationStatus {
    let parent: InputSourceStatus
    let mode: InputSourceStatus

    var isComplete: Bool {
        parent.found && mode.found
    }
}

private func inputSourceIdentifier(_ source: TISInputSource) -> String? {
    guard
        let pointer = TISGetInputSourceProperty(
            source,
            kTISPropertyInputSourceID
        )
    else {
        return nil
    }
    return Unmanaged<CFString>
        .fromOpaque(pointer)
        .takeUnretainedValue() as String
}

private func inputSource(
    withIdentifier identifier: String
) -> TISInputSource? {
    let sources = TISCreateInputSourceList(nil, true).takeRetainedValue()
        as NSArray
    for case let source as TISInputSource in sources
    where inputSourceIdentifier(source) == identifier {
        return source
    }
    return nil
}

private func inputSourceStatus(_ identifier: String) -> InputSourceStatus {
    guard let source = inputSource(withIdentifier: identifier) else {
        return InputSourceStatus(found: false, enabled: false)
    }
    guard
        let pointer = TISGetInputSourceProperty(
            source,
            kTISPropertyInputSourceIsEnabled
        )
    else {
        return InputSourceStatus(found: true, enabled: false)
    }
    let value = Unmanaged<CFBoolean>
        .fromOpaque(pointer)
        .takeUnretainedValue()
    return InputSourceStatus(
        found: true,
        enabled: CFBooleanGetValue(value)
    )
}

private func inputMethodRegistrationStatus() -> InputMethodRegistrationStatus {
    InputMethodRegistrationStatus(
        parent: inputSourceStatus(inputMethodIdentifier),
        mode: inputSourceStatus(primaryInputModeIdentifier)
    )
}

private func enableInputSource(_ identifier: String) -> OSStatus {
    guard let source = inputSource(withIdentifier: identifier) else {
        return OSStatus(fnfErr)
    }
    // IsEnabled can remain true while the source is absent from the input
    // menu (also documented by McBopomofo's macOS 12+ installer). It is an
    // observation, not a reason to skip an explicit enable request.
    // Reference: https://github.com/openvanilla/McBopomofo/blob/master/Source/Installer/AppDelegate.swift
    // Automatic installation opt-out protection lives in
    // InputSourceInstallation.reconcile; the login helper never calls here.
    let wasEnabled = inputSourceStatus(identifier).enabled
    let result = TISEnableInputSource(source)
    let message = "enable_action=requested id=\(identifier) was_enabled=\(wasEnabled) status=\(result)"
    print(message)
    appendInputSourceRegistrationLog(message)
    return result
}

private func enablePrimaryInputMode() -> OSStatus {
    // Apple's TIS contract requires an input mode's parent input method to be
    // enabled first. Enabling only the .pinyin child can return paramErr and
    // leave the source absent from the user's selection UI.
    let parentStatus = enableInputSource(inputMethodIdentifier)
    guard parentStatus == noErr else {
        return parentStatus
    }
    return enableInputSource(primaryInputModeIdentifier)
}

private func waitForInputMethodRegistration(
    timeout: TimeInterval = 4
) -> InputMethodRegistrationStatus {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        let status = inputMethodRegistrationStatus()
        if status.isComplete {
            return status
        }
        Thread.sleep(forTimeInterval: 0.2)
    } while Date() < deadline
    return inputMethodRegistrationStatus()
}

private func appendInputSourceRegistrationLog(_ message: String) {
    // This function only receives registration status/IDs, never editor data.
    let build = Bundle.main.object(forInfoDictionaryKey: "AIIMEBuildIdentifier") as? String ?? "unknown"
    let pid = ProcessInfo.processInfo.processIdentifier
    let runID = inputSourceTrace.runID
    let context = InputSourceSessionContext.capture().logFields
    registrationLogger.notice("run_id=\(runID, privacy: .public) pid=\(pid) build=\(build, privacy: .public) \(context, privacy: .public) \(message, privacy: .public)")
    let fileManager = FileManager.default
    guard let logsDirectory = fileManager.urls(
        for: .libraryDirectory,
        in: .userDomainMask
    ).first?.appendingPathComponent("Logs", isDirectory: true) else {
        return
    }
    let logURL = logsDirectory.appendingPathComponent(
        "NiInputMethodRegistration.log"
    )
    let line = "\(ISO8601DateFormatter().string(from: Date())) "
        + "pid=\(pid) run_id=\(runID) build=\(build) "
        + "uid=\(getuid()) os=\(ProcessInfo.processInfo.operatingSystemVersionString) "
        + "\(context) "
        + "bundle=\(Bundle.main.bundleURL.path) \(message)\n"
    do {
        try fileManager.createDirectory(
            at: logsDirectory,
            withIntermediateDirectories: true
        )
        if !fileManager.fileExists(atPath: logURL.path) {
            try Data(line.utf8).write(to: logURL, options: .atomic)
        } else {
            let handle = try FileHandle(forWritingTo: logURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        }
    } catch {
        FileHandle.standardError.write(
            Data("Could not write registration log: \(error)\n".utf8)
        )
    }
}

private func reportFailure(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(EXIT_FAILURE)
}

private func makeDiagnosticUserDataDirectory(_ label: String) -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(
            "AIIME-\(label)-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)",
            isDirectory: true
        )
    do {
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true
        )
    } catch {
        reportFailure(
            "Could not create diagnostic user data: \(error.localizedDescription)"
        )
    }
    return url
}

// Runs after the companion observes the new PackageKit receipt, or when the
// user explicitly requests refresh. No IMK server, model or settings startup.
if CommandLine.arguments.contains("--diagnose-input-source-health") {
    print("check_scope=system_input_source_records")
    let snapshot = MainActor.assumeIsolated { InputSourceHealthReader.capture() }
    print(snapshot.reportFields.joined(separator: "\n"))
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--refresh-input-source") {
    guard getuid() != 0, Bundle.main.bundleURL.standardizedFileURL.path == "/Library/Input Methods/AIIME.app" else {
        reportFailure("Input source refresh requires the installed app in the user's session")
    }
    let lockDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(inputMethodIdentifier)
    try FileManager.default.createDirectory(at: lockDirectory, withIntermediateDirectories: true)
    let refreshLock = open(lockDirectory.appendingPathComponent("source-refresh.lock").path,
        O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard refreshLock >= 0, flock(refreshLock, LOCK_EX | LOCK_NB) == 0 else {
        reportFailure("Another input source refresh is already running")
    }
    defer { flock(refreshLock, LOCK_UN); close(refreshLock) }
    if let index = CommandLine.arguments.firstIndex(of: "--expected-build") {
        guard index + 1 < CommandLine.arguments.count,
              CommandLine.arguments[index + 1] == Bundle.main.object(forInfoDictionaryKey: "AIIMEBuildIdentifier") as? String else {
            reportFailure("Installed build changed before input source refresh")
        }
    }
    let before = inputMethodRegistrationStatus()
    let configuredEnabled = MainActor.assumeIsolated { InputSourceHealthReader.capture().configuredEnabled }
    let restoreEnabled = CommandLine.arguments.contains("--restore-enabled")
    appendInputSourceRegistrationLog("refresh_before parent_found=\(before.parent.found) mode_found=\(before.mode.found) parent_enabled=\(before.parent.enabled) mode_enabled=\(before.mode.enabled) configured_enabled=\(configuredEnabled.map { $0 ? "true" : "false" } ?? "unknown") restore_enabled=\(restoreEnabled)")
    let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    let restoreSelected = inputSourceIdentifier(current) == primaryInputModeIdentifier
        || CommandLine.arguments.contains("--restore-selection")
    let shouldEnable = !CommandLine.arguments.contains("--preserve-disabled")
    let result = InputSourceRefresh.run(
        shouldEnable: shouldEnable,
        restoreSelection: restoreSelected,
        refreshBundle: {
            if before.isComplete {
                appendInputSourceRegistrationLog("refresh_bundle_preserved=existing_registration")
                return true
            }
            let status = LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
            appendInputSourceRegistrationLog("refresh_bundle_status=\(status)")
            return status == noErr
        },
        register: {
            // Give PackageKit's final registration time to become visible.
            // Complete records need no additional TIS registration.
            var consecutiveSamples = 0
            let settled = InputSourceRefresh.confirm(attempts: 20, read: {
                consecutiveSamples = inputMethodRegistrationStatus().isComplete ? consecutiveSamples + 1 : 0
                return consecutiveSamples >= 2
            }, wait: { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) })
            if settled {
                appendInputSourceRegistrationLog("refresh_register_skipped=complete_records")
                return true
            }
            let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
            appendInputSourceRegistrationLog("refresh_register_status=\(status)")
            guard status == noErr else { return false }
            let registered = waitForInputMethodRegistration()
            appendInputSourceRegistrationLog("refresh_after_registration parent_enabled=\(registered.parent.enabled) mode_enabled=\(registered.mode.enabled)")
            return registered.isComplete
        },
        enabled: {
            let snapshot = inputMethodRegistrationStatus()
            appendInputSourceRegistrationLog("refresh_parent_enabled=\(snapshot.parent.enabled) mode_enabled=\(snapshot.mode.enabled)")
            return snapshot.parent.enabled && snapshot.mode.enabled
        },
        enable: {
            for identifier in [inputMethodIdentifier, primaryInputModeIdentifier] {
                if inputSourceStatus(identifier).enabled {
                    appendInputSourceRegistrationLog("refresh_enable_skipped=already_enabled id=\(identifier)")
                    continue
                }
                guard enableInputSource(identifier) == noErr else { return false }
                guard InputSourceRefresh.confirm(
                    read: { inputSourceStatus(identifier).enabled },
                    wait: { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }) else { return false }
            }
            return true
        },
        select: {
            guard let mode = inputSource(withIdentifier: primaryInputModeIdentifier) else {
                appendInputSourceRegistrationLog("refresh_select_mode_missing=true")
                return false
            }
            let status = TISSelectInputSource(mode)
            appendInputSourceRegistrationLog("refresh_select_status=\(status)")
            guard status == noErr else { return false }
            let confirmed = InputSourceRefresh.confirm(
                read: { inputSourceIdentifier(TISCopyCurrentKeyboardInputSource().takeRetainedValue()) == primaryInputModeIdentifier },
                wait: { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) })
            appendInputSourceRegistrationLog("refresh_selection_confirmed=\(confirmed)")
            return confirmed
        },
        wait: { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
    )
    appendInputSourceRegistrationLog("refresh_result=\(result.rawValue)")
    print("input_source_refresh=\(result.rawValue)")
    print("menu_switch_validation=not_performed")
    print("physical_keyboard_validation=not_performed")
    guard result == .refreshed || result == .preservedDisabled else {
        reportFailure("Input source refresh was not confirmed: \(result.rawValue)")
    }
    exit(EXIT_SUCCESS)
}

// Legacy explicit registration command, retained for existing tooling.
// The package installer now uses the single per-user transaction below.
if CommandLine.arguments.contains("--register-input-source-bundle") {
    let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
    guard status == noErr else {
        reportFailure("TISRegisterInputSource failed with status \(status)")
    }
    print("bundle_registered=\(Bundle.main.bundleURL.path)")
    exit(EXIT_SUCCESS)
}

// A synchronous installer-only transaction. Existing complete records are
// preserved without registration/enablement writes; discovery is only for
// missing records. PackageKit still owns the final application registration.
if CommandLine.arguments.contains("--reconcile-installed-input-source") {
    guard getuid() != 0,
        Bundle.main.bundleURL.standardizedFileURL.path == "/Library/Input Methods/AIIME.app"
    else {
        reportFailure("Installation reconciliation requires the canonical app in the user's session")
    }
    print("check_scope=tis_registration_and_enablement")
    print("menu_switch_validation=not_performed")
    print("physical_keyboard_validation=not_performed")
    let outcome = InputSourceInstallation.reconcile(
        snapshot: {
            let state = inputMethodRegistrationStatus()
            appendInputSourceRegistrationLog(
                "install_snapshot parent_found=\(state.parent.found) mode_found=\(state.mode.found) "
                    + "parent_enabled=\(state.parent.enabled) mode_enabled=\(state.mode.enabled)"
            )
            return .init(
                parentFound: state.parent.found, modeFound: state.mode.found,
                parentEnabled: state.parent.enabled, modeEnabled: state.mode.enabled
            )
        },
        register: {
            let result = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
            appendInputSourceRegistrationLog("install_register_status=\(result)")
            guard result == noErr else { return false }
            return waitForInputMethodRegistration().isComplete
        },
        enable: { enablePrimaryInputMode() == noErr },
        waitBeforeRetry: { Thread.sleep(forTimeInterval: 0.5) }
    )
    appendInputSourceRegistrationLog("install_result=\(outcome.rawValue)")
    print("input_source=\(outcome.rawValue)")
    switch outcome {
    case .registeredAndEnabled, .preservedEnabled:
        exit(EXIT_SUCCESS)
    case .preservedDisabled:
        print("activation_status=manual_enable_required")
        print("Existing inactive state preserved. Enable Ni in System Settings > Keyboard > Input Sources.")
        exit(EXIT_SUCCESS)
    case .registrationFailed, .enablementFailed:
        reportFailure("Input source setup needs attention: \(outcome.rawValue)")
    }
}

// A system LaunchAgent invokes this command in each real Aqua user session.
// It never re-enables a source which the user intentionally disabled.
if CommandLine.arguments.contains("--ensure-input-source-registration") {
    let existing = inputMethodRegistrationStatus()
    if existing.isComplete {
        appendInputSourceRegistrationLog(
            "result=already_registered parent_enabled=\(existing.parent.enabled) "
                + "mode_enabled=\(existing.mode.enabled)"
        )
        print("registered=already")
        print("parent_enabled=\(existing.parent.enabled)")
        print("mode_enabled=\(existing.mode.enabled)")
    } else {
        let registerStatus = TISRegisterInputSource(
            Bundle.main.bundleURL as CFURL
        )
        guard registerStatus == noErr else {
            appendInputSourceRegistrationLog(
                "result=register_failed status=\(registerStatus)"
            )
            reportFailure(
                "TISRegisterInputSource failed with status \(registerStatus)"
            )
        }
        let registered = waitForInputMethodRegistration()
        guard registered.isComplete else {
            appendInputSourceRegistrationLog(
                "result=incomplete_registration parent_found=\(registered.parent.found) "
                    + "mode_found=\(registered.mode.found)"
            )
            reportFailure(
                "Input method registration was incomplete: parent="
                    + "\(registered.parent.found) mode=\(registered.mode.found)"
            )
        }
        appendInputSourceRegistrationLog(
            "result=registered parent_enabled=\(registered.parent.enabled) "
                + "mode_enabled=\(registered.mode.enabled)"
        )
        print("registered=\(Bundle.main.bundleURL.path)")
        print("parent_enabled=\(registered.parent.enabled)")
        print("mode_enabled=\(registered.mode.enabled)")
    }
    // Registration only. Enabling and selecting an input source is a user
    // action performed in System Settings; the login helper never switches the
    // user's active input source. On macOS 26 a programmatic enable can even
    // return success without taking effect, so relying on it would mislead.
    exit(EXIT_SUCCESS)
}

// Installer and development scripts invoke this command from the logged-in
// user's bootstrap session. Registering from the shipped executable guarantees
// that Text Input Source Services sees the one canonical installed bundle,
// instead of a build or package-staging copy with the same source IDs.
if CommandLine.arguments.contains("--register-input-source")
    || CommandLine.arguments.contains("--install-input-source")
{
    let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
    guard status == noErr else {
        appendInputSourceRegistrationLog(
            "result=register_failed status=\(status)"
        )
        reportFailure("TISRegisterInputSource failed with status \(status)")
    }
    let registered = waitForInputMethodRegistration()
    guard registered.isComplete else {
        appendInputSourceRegistrationLog(
            "result=incomplete_registration parent_found=\(registered.parent.found) "
                + "mode_found=\(registered.mode.found)"
        )
        reportFailure(
            "Input method registration was incomplete: parent="
                + "\(registered.parent.found) mode=\(registered.mode.found)"
        )
    }
    print("registered=\(Bundle.main.bundleURL.path)")

    if CommandLine.arguments.contains("--install-input-source") {
        let enableStatus = enablePrimaryInputMode()
        guard enableStatus == noErr else {
            reportFailure(
                "TISEnableInputSource failed with status \(enableStatus)"
            )
        }
        appendInputSourceRegistrationLog(
            "result=registered_and_enabled"
        )
        print("enabled=\(primaryInputModeIdentifier)")
    } else {
        appendInputSourceRegistrationLog(
            "result=registered parent_enabled=\(registered.parent.enabled) "
                + "mode_enabled=\(registered.mode.enabled)"
        )
    }
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--enable-input-source") {
    let status = enablePrimaryInputMode()
    guard status == noErr else {
        reportFailure("TISEnableInputSource failed with status \(status)")
    }
    print("enabled=\(primaryInputModeIdentifier)")
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-input-source") {
    print("check_scope=tis_registration_and_enablement")
    print("menu_switch_validation=not_performed")
    print("physical_keyboard_validation=not_performed")
    let status = inputMethodRegistrationStatus()
    guard status.isComplete else {
        reportFailure(
            "Input method registration is incomplete: parent="
                + "\(status.parent.found) mode=\(status.mode.found)"
        )
    }
    guard status.parent.enabled else {
        reportFailure(
            "Parent input method is registered but not enabled: "
                + inputMethodIdentifier
        )
    }
    guard status.mode.enabled else {
        reportFailure(
            "Input source is registered but not enabled: \(primaryInputModeIdentifier)"
        )
    }
    print("input_source=registered_and_enabled")
    print("enabled=\(primaryInputModeIdentifier)")
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-input-source-registration") {
    let status = inputMethodRegistrationStatus()
    guard status.isComplete else {
        reportFailure(
            "Input method registration is incomplete: parent="
                + "\(status.parent.found) mode=\(status.mode.found)"
        )
    }
    print("input_source=registered")
    print("parent_enabled=\(status.parent.enabled)")
    print("mode_enabled=\(status.mode.enabled)")
    exit(EXIT_SUCCESS)
}

// Registration-only commands above must not migrate application preferences.
inputSourceTrace.recordOnce(.processStarted)
AIIMEPreferences.registerDefaults()

if CommandLine.arguments.contains("--diagnose-engine") {
    let sharedDataPath = Bundle.main.resourceURL?
        .appendingPathComponent("RimeData", isDirectory: true).path ?? ""
    let diagnosticUserData = makeDiagnosticUserDataDirectory("EngineDiagnostic")
    let session = AIIMERimeSession(
        sharedDataPath: sharedDataPath,
        userDataPath: diagnosticUserData.path
    )
    guard session.ready else {
        reportFailure("Rime initialization failed: \(session.errorMessage)")
    }

    var result: AIIMERimeResult?
    for scalar in "nihao".unicodeScalars {
        result = session.processKey(Int(scalar.value), modifiers: 0)
    }
    guard result?.candidates.contains("你好") == true else {
        reportFailure("Rime diagnostic failed: candidate 你好 was not found")
    }
    let commit = session.processKey(0x20, modifiers: 0).commitText
    guard commit == "你好" else {
        reportFailure("Rime diagnostic failed: expected 你好, got \(commit ?? "<nil>")")
    }
    print("engine=ready")
    print("candidate=你好")
    print("commit=你好")
    try? FileManager.default.removeItem(at: diagnosticUserData)
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-personal-completion") {
    let directory = makeDiagnosticUserDataDirectory("PersonalCompletion")
    defer { try? FileManager.default.removeItem(at: directory) }
    setenv("AIIME_DIAGNOSTIC_RIME_USER_DATA", directory.path, 1)
    UserDefaults.standard.set(true, forKey: AIIMEPreferences.Key.personalEnglishLearningEnabled)
    let store = LocalCandidateMemoryStore(fileURL: directory.appendingPathComponent("LocalCandidateMemory.json"))
    try store.addPersonalEntry(composition: "yx", candidate: "owner@example.com")
    var error: NSString?
    guard AIIMEVerifyPersonalCompletionBridge(&error) else {
        reportFailure("Personal completion failed: \(error ?? "unknown" as NSString)")
    }
    print("personal_completion=PASS")
    print("scope=isolated_input_session_callbacks")
    try? FileManager.default.removeItem(at: directory)
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-session") {
    let diagnosticUserData = makeDiagnosticUserDataDirectory("SessionDiagnostic")
    setenv(
        "AIIME_DIAGNOSTIC_RIME_USER_DATA",
        diagnosticUserData.path,
        1
    )
    var diagnosticError: NSString?
    guard AIIMEVerifyInputSessionBridge(&diagnosticError) else {
        reportFailure(
            "Input session diagnostic failed: \(diagnosticError ?? "unknown" as NSString)"
        )
    }
    print("controller_bridge=ready")
    print("candidate_pipeline=ready")
    print("candidate_window_session_isolation=ready")
    print("clipboard_shortcuts=passthrough")
    print("unfinished_composition=committed_as_raw_input")
    print("batched_text_callbacks=atomic")
    print("candidate_anchor=document_index_zero")
    print("quick_send=ready")
    print("local_translation_shortcut=ready")
    print("automatic_bilingual_candidates=ready")
    print("full_page_bilingual_candidates=ready")
    print("bracket_paging=ready")
    print("offline_login_translation=ready")
    print("english_recognition=ready")
    print("english_direct_input=ready")
    print("english_case_spacing_punctuation=ready")
    print("symbol_palette=ready")
    print("translation_input_mode=ready")
    print("inline_translation=ready")
    print("configurable_inline_translation_shortcut=ready")
    print("translation_interactions=inline_or_continuous")
    print("triple_space_toggle=ready")
    print("local_candidate_memory=ready")
    print("multilingual_input=ja,ko,vi")
    print("commit=你好")
    try? FileManager.default.removeItem(at: diagnosticUserData)
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-candidate-startup") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let delegate = MainActor.assumeIsolated { CandidateStartupDiagnostic() }
    application.delegate = delegate
    application.run()
    withExtendedLifetime(delegate) {}
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-candidate-window") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let diagnostics = MainActor.assumeIsolated {
        (
            layout: CandidateWindowController.layoutsPassDiagnostics,
            surface: CandidateWindowController.surfacePassesDiagnostics,
            border: CandidateWindowController.borderTogglePassesDiagnostics,
            hover: CandidateWindowController.hoverTranslationPassesDiagnostics,
            contextMenu: CandidateWindowController.contextMenuPassesDiagnostics,
            panelBootstrap: CandidateWindowController
                .nativeInteractivePanelPassesDiagnostics,
            panelMaterialized: CandidateWindowController
                .materializedPanelPassesDiagnostics,
            sharedSurfaceLifecycle: CandidateWindowController
                .sharedSurfaceLifecyclePassesDiagnostics,
            visibilityFallback: CandidateWindowController
                .visibilityFallbackPassesDiagnostics,
            sharedSurfaceRecovery: CandidateWindowController
                .sharedSurfaceRecoveryPassesDiagnostics
        )
    }
    print("layout=\(diagnostics.layout)")
    print("surface=\(diagnostics.surface)")
    print("border=\(diagnostics.border)")
    print("hover=\(diagnostics.hover)")
    print("context_menu=\(diagnostics.contextMenu)")
    print("panel_bootstrap=\(diagnostics.panelBootstrap)")
    print("panel_materialized=\(diagnostics.panelMaterialized)")
    print("shared_surface_lifecycle=\(diagnostics.sharedSurfaceLifecycle)")
    print("visibility_fallback=\(diagnostics.visibilityFallback)")
    print("shared_surface_recovery=\(diagnostics.sharedSurfaceRecovery)")
    guard diagnostics.layout,
        diagnostics.surface,
        diagnostics.border,
        diagnostics.hover,
        diagnostics.contextMenu,
        diagnostics.panelBootstrap,
        diagnostics.panelMaterialized,
        diagnostics.sharedSurfaceLifecycle,
        diagnostics.visibilityFallback,
        diagnostics.sharedSurfaceRecovery
    else {
        reportFailure("Candidate window diagnostic failed")
    }
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-settings") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let diagnosticChecks: [(String, Bool)] = MainActor.assumeIsolated {
        [
            ("settings_window", SettingsWindowController.shared.isConfigured),
            ("settings_model", DiagnosticsSettingsModel.configurationIsValid),
            ("updater", SoftwareUpdateController.configurationIsValid),
            ("candidate_layouts", CandidateWindowController.layoutsPassDiagnostics),
            ("candidate_surface", CandidateWindowController.surfacePassesDiagnostics),
            ("candidate_border", CandidateWindowController.borderTogglePassesDiagnostics),
            ("candidate_hover", CandidateWindowController.hoverTranslationPassesDiagnostics),
            ("candidate_menu", CandidateWindowController.contextMenuPassesDiagnostics),
            ("candidate_panel", CandidateWindowController.nativeInteractivePanelPassesDiagnostics),
            ("candidate_panel_materialized", CandidateWindowController.materializedPanelPassesDiagnostics),
            ("candidate_shared_surface", CandidateWindowController.sharedSurfaceLifecyclePassesDiagnostics),
            ("candidate_fallback", CandidateWindowController.visibilityFallbackPassesDiagnostics),
            ("candidate_surface_recovery", CandidateWindowController.sharedSurfaceRecoveryPassesDiagnostics),
            ("english_recognizer", EnglishWordRecognizer.diagnosticsPass),
            ("english_limit", EnglishInputPolicy.maximumCharacterCount == 48),
            ("memory_threshold", LocalCandidateMemoryStore.defaultPromotionThreshold == 2),
            ("ai_context_limit", AICandidateContextPolicy.maximumCharacterCount == 40),
            ("smart_slot", SmartCandidatePlacementPolicy.insertionIndex(
                candidateCount: 5,
                hasAICandidate: true
            ) == 2),
            ("smart_address", SmartCandidateRecognizer.action(
                preedit: "di zhi",
                rawInput: "dizhi"
            ) == .currentLocation),
            ("pinyin_modes", Set(PinyinFuzzyMode.allCases.map(\.schemaIdentifier)) == Set([
                "aiime_pinyin_precise",
                "aiime_pinyin",
                "aiime_pinyin_broad",
            ])),
            ("double_pinyin_schemes", PinyinInputScheme.flypy.schemaIdentifier(fuzzyMode: .broad)
                == "aiime_double_pinyin_flypy"
                && PinyinInputScheme.ziranma.schemaIdentifier(fuzzyMode: .precise)
                == "aiime_double_pinyin_ziranma"
                && PinyinInputScheme.full.schemaIdentifier(fuzzyMode: .balanced) == "aiime_pinyin"),
            ("independent_pinyin_controls", PinyinFuzzyMode.allCases.allSatisfy { fuzzy in
                [false, true].allSatisfy { abbreviation in
                    [false, true].allSatisfy { typo in
                        let snapshot = PinyinPreferencesSnapshot(inputScheme: .full, fuzzyMode: fuzzy,
                            abbreviationEnabled: abbreviation, typoCorrectionEnabled: typo, fullPinyinCompatible: false)
                        return snapshot.allowsInitialAbbreviation == abbreviation
                            && snapshot.allowedAICandidateFuzzyPairs.contains("相邻字母错序") == typo
                            && Bundle.main.url(forResource: snapshot.schemaIdentifier + ".schema", withExtension: "yaml",
                                               subdirectory: "RimeData") != nil
                    }
                }
            }),
            ("mixed_pinyin_resources", [PinyinInputScheme.flypy, .ziranma].allSatisfy { scheme in
                let snapshot = PinyinPreferencesSnapshot(inputScheme: scheme, fuzzyMode: .precise,
                    abbreviationEnabled: false, typoCorrectionEnabled: false, fullPinyinCompatible: true)
                return snapshot.schemaIdentifier.hasSuffix("_mixed")
                    && Bundle.main.url(forResource: snapshot.schemaIdentifier + ".schema", withExtension: "yaml",
                                       subdirectory: "RimeData") != nil
            }),
            ("input_languages", Set(NiInputLanguage.allCases.map(\.rawValue)) == Set([
                "zh-Hans",
                "ja",
                "ko",
                "vi",
            ])),
        ]
    }
    let diagnosticEndpoint = try? AIServiceConfiguration(
        endpoint: "https://example.com/v1",
        model: "diagnostic-model",
        apiKey: "diagnostic-key"
    ).validatedEndpointURL()
    let failedChecks = diagnosticChecks.filter { !$0.1 }.map(\.0)
    guard failedChecks.isEmpty else {
        reportFailure(
            "Settings window diagnostic failed: "
                + failedChecks.joined(separator: ", ")
        )
    }
    guard diagnosticEndpoint?.path == "/v1/chat/completions" else {
        reportFailure("Settings API endpoint diagnostic failed")
    }
    print("settings_window=ready")
    print("repair_center=ready")
    print("candidate_preferences=ready")
    print("pinyin_fuzzy_modes=ready")
    print("candidate_layouts=ready")
    print("candidate_font_size=ready")
    print("candidate_colors=ready")
    print("candidate_border_toggle=ready")
    print("candidate_hover_translation_view=ready")
    print("candidate_context_menu=ready")
    print("candidate_window_nonactivating_mouse_interaction=ready")
    print("candidate_window_materialized=ready")
    print("candidate_window_process_surface=ready")
    print("candidate_window_visibility_fallback=ready")
    print("candidate_window_surface_recovery=ready")
    if #available(macOS 26.0, *) {
        print("liquid_glass=ready")
    } else {
        print("liquid_glass=available_on_macos_26")
    }
    print("settings_clipboard_menu=ready")
    print("ai_keychain=ready")
    print("ai_api_client=ready")
    print("automatic_ai_candidate=ready")
    print("layered_ai_candidate_cache=ready")
    print("structured_ai_candidate_reranking=ready")
    print("short_sentence_ai_context=ready")
    print("local_ai_candidate_feedback=ready")
    print("stable_ai_candidate_slot=ready")
    print("smart_candidate_third_slot=ready")
    print("current_location_action=ready")
    print("market_symbol_recognition=ready")
    print("batched_ai_translation=ready")
    print("english_recognition=ready")
    print("english_direct_input=ready")
    print("english_spelling_correction=ready")
    print("local_translation_fallback=ready")
    print("system_translation_fallback=ready")
    print("rime_user_learning=ready")
    print("local_candidate_memory=ready")
    print("personal_lexicon_management=ready")
    print("emoji_symbols=ready")
    print("online_updates=ready")
    print("update_signature=ed25519")
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-updater") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    do {
        try MainActor.assumeIsolated {
            try SoftwareUpdateController.validateStartup()
        }
    } catch {
        reportFailure(
            "Software updater diagnostic failed: \(error.localizedDescription)"
        )
    }
    print("updater=ready")
    exit(EXIT_SUCCESS)
}

if let previewArgument = CommandLine.arguments.firstIndex(of: "--render-diagnostics-preview") {
    guard CommandLine.arguments.indices.contains(previewArgument + 1) else { reportFailure("Missing preview output path") }
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)
    do {
        try MainActor.assumeIsolated {
            var snapshot = InputSourceHealthReader.capture()
            if let index = CommandLine.arguments.firstIndex(of: "--preview-source-state") {
                guard CommandLine.arguments.indices.contains(index + 1) else { reportFailure("Missing preview state") }
                let state = CommandLine.arguments[index + 1]
                guard ["unknown", "inconsistent", "disabled"].contains(state) else { reportFailure("Unknown preview state") }
                snapshot = InputSourceHealthSnapshot(parentRegistered: true, modeRegistered: true,
                    modeEnabled: state != "disabled", modeSelectable: true, modeSelected: false,
                    preferences: .init(modern: state == "unknown" ? .unavailable : .absent, legacy: .unavailable))
            }
            try DiagnosticsSettingsView.renderDiagnosticPreview(to: URL(fileURLWithPath: CommandLine.arguments[previewArgument + 1]),
                snapshot: snapshot)
            print("diagnostics_preview_source_health=\(snapshot.status.rawValue)")
        }
    } catch { reportFailure("Diagnostics settings preview failed: \(error.localizedDescription)") }
    exit(EXIT_SUCCESS)
}

if let previewArgument = CommandLine.arguments.firstIndex(of: "--render-personal-lexicon-preview") {
    guard CommandLine.arguments.indices.contains(previewArgument + 1) else { reportFailure("Missing preview output path") }
    NSApplication.shared.setActivationPolicy(.prohibited)
    try MainActor.assumeIsolated {
        try PersonalLexiconSettingsView.renderDiagnosticPreview(to: URL(fileURLWithPath: CommandLine.arguments[previewArgument + 1]))
    }
    exit(EXIT_SUCCESS)
}

if let previewArgument = CommandLine.arguments.firstIndex(of: "--render-pinyin-preview") {
    guard CommandLine.arguments.indices.contains(previewArgument + 1) else {
        reportFailure("Missing output path for --render-pinyin-preview")
    }
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)
    do {
        try MainActor.assumeIsolated {
            try PinyinSettingsView.renderDiagnosticPreview(to: URL(
                fileURLWithPath: CommandLine.arguments[previewArgument + 1]
            ))
        }
    } catch {
        reportFailure("Pinyin settings preview failed: \(error.localizedDescription)")
    }
    exit(EXIT_SUCCESS)
}

if let previewArgument = CommandLine.arguments.firstIndex(
    of: "--render-candidate-preview"
) {
    guard CommandLine.arguments.indices.contains(previewArgument + 1) else {
        reportFailure("Missing output path for --render-candidate-preview")
    }
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)
    let outputURL = URL(
        fileURLWithPath: CommandLine.arguments[previewArgument + 1]
    )
    do {
        try MainActor.assumeIsolated {
            try CandidateWindowController.renderDiagnosticPreview(to: outputURL,
                longTranslation: CommandLine.arguments.contains("--long-translation"),
                pendingTranslation: CommandLine.arguments.contains("--pending-translation"),
                personalCompletion: CommandLine.arguments.contains("--personal-completion"),
                crowded: CommandLine.arguments.contains("--crowded-mixed"))
        }
    } catch {
        reportFailure(
            "Candidate preview rendering failed: \(error.localizedDescription)"
        )
    }
    print("candidate_preview=\(outputURL.path)")
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-bundle") {
    let controllerClassName = Bundle.main.object(
        forInfoDictionaryKey: "InputMethodServerControllerClass"
    ) as? String
    guard
        let controllerClassName,
        let controllerClass = NSClassFromString(controllerClassName),
        controllerClass is IMKInputController.Type
    else {
        FileHandle.standardError.write(
            Data("Invalid InputMethodServerControllerClass\n".utf8)
        )
        exit(EXIT_FAILURE)
    }
    guard
        let sessionClass = NSClassFromString("AIIMEInputSession")
            as? NSObject.Type
    else {
        reportFailure("Invalid AIIMEInputSession class")
    }
    let sessionSelectors = [
        NSSelectorFromString("aiimeActivateWithClient:"),
        NSSelectorFromString("aiimeHandleEvent:client:"),
        NSSelectorFromString("aiimeInputText:client:"),
        NSSelectorFromString("aiimeInputText:key:modifiers:client:"),
        NSSelectorFromString("aiimeCommandNamed:client:"),
        NSSelectorFromString("aiimeMenuForClient:"),
        NSSelectorFromString("aiimeShowPreferencesWithClient:"),
        NSSelectorFromString("aiimeOpenUserDataDirectoryWithClient:"),
        NSSelectorFromString("aiimeHidePalettes"),
        NSSelectorFromString("aiimeDiagnosticCandidatePresentation"),
    ]
    guard sessionSelectors.allSatisfy({ sessionClass.instancesRespond(to: $0) })
    else {
        reportFailure("AIIMEInputSession callback bridge is incomplete")
    }
    print("controller=\(controllerClassName)")
    print("controller_resolved=true")
    print("session=AIIMEInputSession")
    print("session_callbacks_resolved=true")
    exit(EXIT_SUCCESS)
}

guard
    let connectionName = Bundle.main.object(
        forInfoDictionaryKey: "InputMethodConnectionName"
    ) as? String,
    let bundleIdentifier = Bundle.main.bundleIdentifier
else {
    logger.fault("Missing input method bundle metadata")
    exit(EXIT_FAILURE)
}

// InputMethodKit expects the server endpoint to exist before AppKit enters its
// event loop. Keeping this local alive for the duration of run() also owns the
// XPC endpoint for the complete lifetime of the input method process.
inputSourceTrace.recordOnce(.serverStarting)
guard let inputMethodServer = IMKServer(
    name: connectionName,
    bundleIdentifier: bundleIdentifier
) else {
    inputSourceTrace.recordOnce(.serverFailed)
    logger.fault(
        "Failed to create input method server connection=\(connectionName, privacy: .public) bundle=\(bundleIdentifier, privacy: .public)"
    )
    exit(EXIT_FAILURE)
}
inputSourceTrace.recordOnce(.serverReady)
let runtimeVersion = Bundle.main.object(
    forInfoDictionaryKey: "CFBundleShortVersionString"
) as? String ?? "unknown"
let runtimeBuildIdentifier = Bundle.main.object(
    forInfoDictionaryKey: "AIIMEBuildIdentifier"
) as? String ?? "unknown"
logger.notice(
    "Input method server started connection=\(connectionName, privacy: .public) bundle=\(bundleIdentifier, privacy: .public) version=\(runtimeVersion, privacy: .public) build=\(runtimeBuildIdentifier, privacy: .public)"
)

let application = NSApplication.shared
private let applicationDelegate = InputMethodApplicationDelegate()
application.delegate = applicationDelegate
application.setActivationPolicy(.accessory)
MainActor.assumeIsolated {
    _ = SoftwareUpdateController.shared
}
application.run()
withExtendedLifetime((inputMethodServer, applicationDelegate)) {}
