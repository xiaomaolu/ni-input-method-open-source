import Foundation
import Testing
@testable import AIIMEDiagnostics

private final class TraceLines: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    func append(_ line: String) { lock.withLock { storage.append(line) } }
    var values: [String] { lock.withLock { storage } }
}

@Test func inputSourceTraceIsBoundedAndHasNoInputPayload() throws {
    let lines = TraceLines()
    let trace = InputSourceTrace(build: "test-build", diagnostic: true, canonicalInstallation: false, emit: lines.append)
    for _ in 0..<100 {
        for event in InputSourceTrace.Event.allCases { trace.recordOnce(event) }
    }
    #expect(lines.values.count == InputSourceTrace.Event.allCases.count)
    for line in lines.values {
        let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(Set(object.keys) == Set(["schema", "event", "run_id", "pid", "build", "diagnostic", "canonical_installation", "elapsed_ms", "scope"]))
        #expect(object["run_id"] as? String == trace.runID)
        #expect(object["diagnostic"] as? Bool == true)
        #expect(object["scope"] as? String == "runtime_callbacks_not_native_menu_verification")
    }
}

@Test func inputSourceTraceSuppressesConcurrentDuplicateEvents() {
    let lines = TraceLines()
    let trace = InputSourceTrace(build: "concurrent", diagnostic: true, canonicalInstallation: false, emit: lines.append)
    DispatchQueue.concurrentPerform(iterations: 100) { _ in trace.recordOnce(.firstActivation) }
    #expect(lines.values.count == 1)
}

@Test func inputSourceTraceSeparatesProcessRunsAndEscapesMetadata() throws {
    let lines = TraceLines()
    let first = InputSourceTrace(build: "test\nmetadata", diagnostic: true, canonicalInstallation: false, emit: lines.append)
    let second = InputSourceTrace(build: "other", diagnostic: true, canonicalInstallation: false, emit: lines.append)
    #expect(first.runID != second.runID)
    first.recordOnce(.serverReady)
    let line = try #require(lines.values.first)
    #expect(!line.contains("\n"))
    #expect((try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["build"] as? String == "test\nmetadata")
}

@Test func inputSourceTraceEmitsUnifiedLogSmokeEvent() {
    let trace = InputSourceTrace(build: "input-source-trace-test", diagnostic: true, canonicalInstallation: false)
    trace.recordOnce(.applicationReady)
}

@Test func diagnosticFormattingKeepsOnlyNiRegistrationFacts() throws {
    let dump = """
    bundle id: Ni
    path: /Library/Input Methods/AIIME.app (0x123)
    identifier: com.bluuemp.inputmethod.aiime
    versionString: 46
    bundle flags: has-display-name ui-element launch-disabled (0000086)
    --------------------------------------------------------------------------------
    path: /Users/private/secret-folder/AIIME.app (0x456)
    identifier: com.bluuemp.inputmethod.aiime
    versionString: 45
    bundle flags: ui-element
    --------------------------------------------------------------------------------
    path: /Applications/PrivateApp.app
    identifier: unrelated.private.app
    unrelatedKey: sensitive-value
    --------------------------------------------------------------------------------
    path: /Caches/com.bluuemp.inputmethod.aiime/Updater.app
    identifier: org.sparkle-project.Sparkle.Updater
    """
    let records = InputSourceDiagnosticFormatting.niRegistrations(in: dump)
    #expect(records.count == 2)
    #expect(records[0].location == "canonical")
    #expect(records[0].launchDisabled)
    #expect(records[1].location == "noncanonical")
    #expect(!records[1].launchDisabled)
    let encoded = String(decoding: try JSONEncoder().encode(records), as: UTF8.self)
    #expect(!encoded.contains("sensitive-value"))
    #expect(!encoded.contains("secret-folder"))
    #expect(!encoded.contains("PrivateApp"))
}

@Test func diagnosticFormattingHandlesMissingOrUntrustedVersion() {
    #expect(InputSourceDiagnosticFormatting.niRegistrations(in: "").isEmpty)
    let records = InputSourceDiagnosticFormatting.niRegistrations(in: "identifier: com.bluuemp.inputmethod.aiime\nversionString: unexpected-url-or-secret")
    #expect(records.first?.version == "unknown")
    #expect(records.first?.location == "noncanonical")
}
