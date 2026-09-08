// Fake TIS surface for the adapter extracted by verify_installer_enable.sh.
// Deliberately does not import Carbon or invoke any macOS registration API.
import Foundation

private typealias OSStatus = Int32
private let noErr: OSStatus = 0
private let fnfErr: OSStatus = -43
private let inputMethodIdentifier = "test.parent"
private let primaryInputModeIdentifier = "test.mode"
private struct FakeSource { let identifier: String }
private struct FakeStatus { let enabled: Bool }
private var records: [String: Bool] = [:]
private var results: [String: OSStatus] = [:]
private var calls: [String] = []
private var logs: [String] = []

private func inputSource(withIdentifier identifier: String) -> FakeSource? {
    records[identifier] == nil ? nil : FakeSource(identifier: identifier)
}
private func inputSourceStatus(_ identifier: String) -> FakeStatus {
    FakeStatus(enabled: records[identifier] ?? false)
}
private func TISEnableInputSource(_ source: FakeSource) -> OSStatus {
    calls.append(source.identifier)
    return results[source.identifier] ?? noErr
}
private func appendInputSourceRegistrationLog(_ message: String) {
    logs.append(message)
}

private func check(
    _ name: String, records state: [String: Bool], errors: [String: OSStatus] = [:],
    expectedCalls: [String], expectedStatus: OSStatus
) {
    records = state
    results = errors
    calls = []
    logs = []
    let status = enablePrimaryInputMode()
    guard status == expectedStatus, calls == expectedCalls else {
        FileHandle.standardError.write(Data("FAIL: \(name): status=\(status), calls=\(calls)\n".utf8))
        exit(1)
    }
    print("PASS: \(name)")
}

private let parent = inputMethodIdentifier
private let mode = primaryInputModeIdentifier
check("already-enabled records still submit parent then mode",
      records: [parent: true, mode: true], expectedCalls: [parent, mode], expectedStatus: noErr)
check("explicit enable submits inactive records",
      records: [parent: false, mode: false], expectedCalls: [parent, mode], expectedStatus: noErr)
check("enabled parent is resubmitted before inactive mode",
      records: [parent: true, mode: false], expectedCalls: [parent, mode], expectedStatus: noErr)
check("parent failure stops before mode even if old flags are true",
      records: [parent: true, mode: true], errors: [parent: -50],
      expectedCalls: [parent], expectedStatus: -50)
check("mode failure is not hidden by old enabled flags",
      records: [parent: true, mode: true], errors: [mode: -50],
      expectedCalls: [parent, mode], expectedStatus: -50)
check("missing parent never enables child",
      records: [mode: true], expectedCalls: [], expectedStatus: fnfErr)
check("missing child reports failure",
      records: [parent: true], expectedCalls: [parent], expectedStatus: fnfErr)
print("PASS: 7 production enable-adapter cases (mock TIS only; no menu verification)")
