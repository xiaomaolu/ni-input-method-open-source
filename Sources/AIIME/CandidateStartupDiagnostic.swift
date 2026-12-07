import AppKit

/// Runs only via --diagnose-candidate-startup in an isolated .app bundle.
/// Unlike static panel checks, this exercises LaunchServices' hidden launch
/// state and the real AppKit event loop without starting IMK, AI or Settings.
@MainActor
final class CandidateStartupDiagnostic: NSObject, NSApplicationDelegate {
    private let controller = CandidateWindowController()
    private var initialWindow = 0
    private var initialGeneration = 0
    private var frontmostPID: pid_t?
    private var launchHidden = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        CandidateWindowController.prepareSharedPanel()
        let state = CandidateWindowController.startupDiagnosticState
        initialWindow = state.window
        initialGeneration = state.generation
        frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        launchHidden = NSApp.isHidden
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        let index = arguments.firstIndex(of: "--diagnostic-run-id")
        let runID = index.flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } ?? "manual"
        print("run_id=\(runID)")
        print("build_id=\(Bundle.main.object(forInfoDictionaryKey: "AIIMEBuildIdentifier") as? String ?? "missing")")
        DispatchQueue.main.async { [self] in
            // LaunchServices can release -j between willFinishLaunching and
            // this event-loop turn. Restore the legacy-hidden fixture when
            // needed, and compare state immediately around the operation.
            let restoredHiddenFixture = launchHidden && !NSApp.isHidden
            if restoredHiddenFixture { NSApp.hide(nil) }
            let hiddenBeforeEmpty = NSApp.isHidden
            print("hidden_fixture_restored=\(restoredHiddenFixture)")
            print("hidden_before_empty=\(hiddenBeforeEmpty)")
            // An idle / empty composition must not unhide the application.
            controller.show(preedit: "", candidates: [], highlightedIndex: 0, caretRect: .zero)
            let idlePreserved = NSApp.isHidden == hiddenBeforeEmpty
            let presentationFrontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let started = ProcessInfo.processInfo.systemUptime
            present()
            let first = CandidateWindowController.startupDiagnosticState
            let firstSucceeded = first.visible && first.window == initialWindow
                && first.generation == initialGeneration && !NSApp.isHidden
            let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1_000
            print("launch_hidden=\(launchHidden)")
            print("idle_preserved=\(idlePreserved)")
            print("first_presentation=\(firstSucceeded)")
            print("first_presentation_ms=\(Int(elapsed))")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
                present()
                // A stale session must still be unable to hide this owner.
                CandidateWindowController().hide()
                let state = CandidateWindowController.startupDiagnosticState
                let stable = state.visible && state.window == initialWindow
                    && state.generation == initialGeneration
                let focusPreserved = !NSApp.isActive && !state.key
                    && NSWorkspace.shared.frontmostApplication?.processIdentifier == frontmostPID
                controller.hide()
                let dismissed = !CandidateWindowController.startupDiagnosticState.visible
                let passed = hiddenBeforeEmpty == launchHidden && idlePreserved
                    && firstSucceeded && stable && focusPreserved && dismissed
                print("stable_surface=\(stable)")
                print("focus_launch_pid=\(frontmostPID ?? -1)")
                print("focus_presentation_pid=\(presentationFrontmostPID ?? -1)")
                print("focus_final_pid=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)")
                print("application_active=\(NSApp.isActive)")
                print("candidate_panel_key=\(state.key)")
                print("focus_preserved=\(focusPreserved)")
                print("dismissed=\(dismissed)")
                print("result=\(passed ? "PASS" : "FAIL")")
                fflush(stdout)
                if !passed { exit(EXIT_FAILURE) }
                NSApp.terminate(nil)
            }
        }
    }

    private func present() {
        controller.show(
            preedit: "ni hao", candidates: ["你好", "你号"], highlightedIndex: 0,
            caretRect: NSRect(x: 200, y: 200, width: 1, height: 20)
        )
    }
}
