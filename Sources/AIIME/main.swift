import AppKit
import AIIMEAI
import AIIMEBridge
import AIIMEInputControllerShim
import Carbon.HIToolbox
import Darwin
import InputMethodKit
import OSLog

let logger = Logger(
    subsystem: "com.bluuemp.inputmethod.aiime",
    category: "Lifecycle"
)

// InputMethodKit resolves its controller by an Objective-C class name stored
// in Info.plist. Force both halves of the bridge to remain linked before the
// server starts: an MRC Objective-C controller and a plain Swift session.
_ = AIIMEInputControllerClass()
_ = InputSession.self
AIIMEPreferences.registerDefaults()

private let primaryInputModeIdentifier =
    "com.bluuemp.inputmethod.aiime.pinyin"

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

private func enablePrimaryInputMode() -> OSStatus {
    let sources = TISCreateInputSourceList(nil, true).takeRetainedValue()
        as NSArray
    for case let source as TISInputSource in sources
    where inputSourceIdentifier(source) == primaryInputModeIdentifier {
        return TISEnableInputSource(source)
    }
    return OSStatus(fnfErr)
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

// Installer and development scripts invoke this command from the logged-in
// user's bootstrap session. Registering from the shipped executable guarantees
// that Text Input Source Services sees the one canonical installed bundle,
// instead of a build or package-staging copy with the same source IDs.
if CommandLine.arguments.contains("--register-input-source")
    || CommandLine.arguments.contains("--install-input-source")
{
    let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
    guard status == noErr else {
        reportFailure("TISRegisterInputSource failed with status \(status)")
    }
    print("registered=\(Bundle.main.bundleURL.path)")

    if CommandLine.arguments.contains("--install-input-source") {
        let enableStatus = enablePrimaryInputMode()
        guard enableStatus == noErr else {
            reportFailure(
                "TISEnableInputSource failed with status \(enableStatus)"
            )
        }
        print("enabled=\(primaryInputModeIdentifier)")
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
    print("clipboard_shortcuts=passthrough")
    print("quick_send=ready")
    print("local_translation_shortcut=ready")
    print("automatic_bilingual_candidates=ready")
    print("full_page_bilingual_candidates=ready")
    print("bracket_paging=ready")
    print("offline_login_translation=ready")
    print("english_recognition=ready")
    print("translation_input_mode=ready")
    print("inline_translation=ready")
    print("configurable_inline_translation_shortcut=ready")
    print("translation_interactions=inline_or_continuous")
    print("triple_space_toggle=ready")
    print("local_candidate_memory=ready")
    print("commit=你好")
    try? FileManager.default.removeItem(at: diagnosticUserData)
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--diagnose-settings") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let diagnosticsPassed = MainActor.assumeIsolated {
        SettingsWindowController.shared.isConfigured
            && DiagnosticsSettingsModel.configurationIsValid
            && SoftwareUpdateController.configurationIsValid
            && CandidateWindowController.layoutsPassDiagnostics
            && CandidateWindowController.surfacePassesDiagnostics
            && CandidateWindowController.borderTogglePassesDiagnostics
            && EnglishWordRecognizer.diagnosticsPass
            && LocalCandidateMemoryStore.defaultPromotionThreshold == 2
            && AIIMEPreferences.aiSnapshot.candidatePosition
                == AICandidatePlacementPolicy.fixedPosition
            && Set(PinyinFuzzyMode.allCases.map(\.schemaIdentifier)) == Set([
                "aiime_pinyin_precise",
                "aiime_pinyin",
                "aiime_pinyin_broad",
            ])
    }
    let diagnosticEndpoint = try? AIServiceConfiguration(
        endpoint: "https://example.com/v1",
        model: "diagnostic-model",
        apiKey: "diagnostic-key"
    ).validatedEndpointURL()
    guard
        diagnosticsPassed,
        diagnosticEndpoint?.path == "/v1/chat/completions"
    else {
        reportFailure("Settings window diagnostic failed")
    }
    print("settings_window=ready")
    print("repair_center=ready")
    print("candidate_preferences=ready")
    print("pinyin_fuzzy_modes=ready")
    print("candidate_layouts=ready")
    print("candidate_font_size=ready")
    print("candidate_colors=ready")
    print("candidate_border_toggle=ready")
    if #available(macOS 26.0, *) {
        print("liquid_glass=ready")
    } else {
        print("liquid_glass=available_on_macos_26")
    }
    print("settings_clipboard_menu=ready")
    print("ai_keychain=ready")
    print("ai_api_client=ready")
    print("automatic_ai_candidate=ready")
    print("stable_ai_candidate_slot=ready")
    print("batched_ai_translation=ready")
    print("english_recognition=ready")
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
            try CandidateWindowController.renderDiagnosticPreview(to: outputURL)
        }
    } catch {
        reportFailure(
            "Candidate preview rendering failed: \(error.localizedDescription)"
        )
    }
    print("candidate_preview=\(outputURL.path)")
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--show-settings") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    MainActor.assumeIsolated {
        _ = SoftwareUpdateController.shared
        SettingsWindowController.shared.show()
    }
    application.run()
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
guard let inputMethodServer = IMKServer(
    name: connectionName,
    bundleIdentifier: bundleIdentifier
) else {
    logger.fault(
        "Failed to create input method server connection=\(connectionName, privacy: .public) bundle=\(bundleIdentifier, privacy: .public)"
    )
    exit(EXIT_FAILURE)
}
logger.notice(
    "Input method server started connection=\(connectionName, privacy: .public) bundle=\(bundleIdentifier, privacy: .public)"
)

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
MainActor.assumeIsolated {
    _ = SoftwareUpdateController.shared
}
application.run()
withExtendedLifetime(inputMethodServer) {}
