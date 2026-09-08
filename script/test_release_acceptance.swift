import CryptoKit
import Foundation

// Synthetic files only. Never reads a real package, keychain or acceptance log.
let project = URL(fileURLWithPath: CommandLine.arguments[1])
let root = FileManager.default.temporaryDirectory.appendingPathComponent("ni-release-gate-tests-\(UUID())")
let records = root.appendingPathComponent("records"), runtime = root.appendingPathComponent("runtime")
try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
let now = Int(Date().timeIntervalSince1970)
let info: [String: Any] = ["CFBundleVersion": "46", "CFBundleShortVersionString": "0.3.20", "AIIMEBuildIdentifier": "fixture-b46"]
func writePlist(_ value: [String: Any], _ name: String) throws {
    try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0).write(to: root.appendingPathComponent(name))
}
try writePlist(info, "packaged.plist")
try writePlist(info, "source.plist")
try Data("fake-package".utf8).write(to: root.appendingPathComponent("package"))
try Data("fake-binary".utf8).write(to: root.appendingPathComponent("binary"))
let runtimeText = """
check_scope=process_identity_and_candidate_panel_logs
version=0.3.20
bundle_build=46
build_id=fixture-b46
binary_sha256=\(hash("fake-binary"))
menu_switch_validation=not_performed
physical_keyboard_validation=not_performed
checked_epoch=\(now - 10)
result=PASS

"""
let base: [String: Any] = ["schemaVersion": 1, "tester": "SYNTHETIC TEST ONLY", "buildID": "fixture-b46",
    "version": "0.3.20", "build": "46", "packageSHA256": hash("fake-package"), "binarySHA256": hash("fake-binary"),
    "installedAt": now - 20, "checkedAt": now, "menuSwitchPassed": true, "typingPassed": true,
    "appIDs": ["com.apple.TextEdit", "test.editor"], "runtimeRecordFile": "fixture.log", "runtimeRecordSHA256": hash(runtimeText)]
func fixtures(_ changes: [String: Any] = [:], runtimeText text: String = runtimeText,
              scenarios: [String] = ["fresh", "upgrade"], reuseRuntime: Bool = false) throws {
    for file in try FileManager.default.contentsOfDirectory(at: records, includingPropertiesForKeys: nil) {
        try FileManager.default.removeItem(at: file)
    }
    for scenario in scenarios {
        let filename = reuseRuntime ? "fixture.log" : "fixture-\(scenario).log"
        let scenarioText = text + (reuseRuntime ? "" : "fixture_scenario=\(scenario)\n")
        try Data(scenarioText.utf8).write(to: runtime.appendingPathComponent(filename))
        var value = base
        value["installScenario"] = scenario
        value["runtimeRecordFile"] = filename
        value["runtimeRecordSHA256"] = hash(scenarioText)
        value.merge(changes) { _, new in new }
        try JSONSerialization.data(withJSONObject: value).write(to: records.appendingPathComponent(scenario + ".json"))
    }
}
func check(_ label: String, pass: Bool = false, extra: [String] = [], expected: String? = nil) throws {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    process.arguments = ["swift", project.appendingPathComponent("script/validate_release_acceptance.swift").path,
        root.appendingPathComponent("packaged.plist").path, root.appendingPathComponent("binary").path,
        root.appendingPathComponent("package").path, records.path, runtime.path, root.appendingPathComponent("source.plist").path] + extra
    process.standardOutput = pipe; process.standardError = pipe
    try process.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard (process.terminationStatus == 0) == pass else {
        fputs("FAIL \(label): \(String(decoding: output, as: UTF8.self))\n", stderr); exit(1)
    }
    if let expected, !String(decoding: output, as: UTF8.self).contains(expected) {
        fputs("FAIL \(label): missing expected status\n", stderr); exit(1)
    }
    print("PASS: \(label)")
}
try fixtures(); try check("exact package with fresh and upgrade acceptance", pass: true)
try fixtures(["menuSwitchPassed": false]); try check("reject unverified menu despite runtime PASS")
try fixtures(["typingPassed": false]); try check("reject unverified typing")
try fixtures(["packageSHA256": hash("other-package")]); try check("reject other package")
try fixtures(["buildID": "fixture-b46-extra"]); try check("reject build ID prefix match")
try fixtures(["appIDs": ["com.apple.TextEdit", "com.apple.TextEdit"]]); try check("reject duplicate editor IDs")
try fixtures(scenarios: ["upgrade"]); try check("require fresh-install acceptance")
try fixtures(["checkedAt": now - 8 * 86400, "installedAt": now - 9 * 86400]); try check("reject stale acceptance")
try fixtures(["installedAt": now - 5]); try check("reject runtime check before installation")
try fixtures(runtimeText: runtimeText.replacingOccurrences(of: "result=PASS", with: "result=FAIL")); try check("reject failed runtime")
try fixtures(runtimeText: runtimeText + "result=PASS\n"); try check("reject duplicate result fields")
try fixtures(["runtimeRecordSHA256": hash("other-log")]); try check("reject modified runtime record")
try fixtures(reuseRuntime: true); try check("reject reused runtime evidence across installation scenarios")
try fixtures()
try writePlist(["CFBundleVersion": "47", "CFBundleShortVersionString": "0.3.20"], "source.plist")
try check("reject source/package version mismatch")
try writePlist(info, "source.plist")
try fixtures(scenarios: [])
let exceptionURL = root.appendingPathComponent("exception.json")
let exceptionArgs = ["--authorized-exception", exceptionURL.path]
let exception: [String: Any] = ["schemaVersion": 1, "version": "0.3.20", "build": "46", "buildID": "fixture-b46",
    "packageSHA256": hash("fake-package"), "binarySHA256": hash("fake-binary"), "authorizedAt": now,
    "authorizedBy": "SYNTHETIC OWNER", "authorization": "SYNTHETIC AUTHORIZATION ONLY",
    "publishWithoutManualAcceptance": true,
    "unverifiedChecks": ["fresh_install", "upgrade", "native_menu", "cross_app_typing"]]
func writeException(_ changes: [String: Any] = [:]) throws {
    var value = exception; value.merge(changes) { _, new in new }
    try JSONSerialization.data(withJSONObject: value).write(to: exceptionURL)
}
try writeException(); try check("exception is never implicit")
try check("explicit exception reports WAIVED, not PASS", pass: true, extra: exceptionArgs, expected: "release_acceptance=WAIVED")
try writeException(["publishWithoutManualAcceptance": false]); try check("reject missing authorization", extra: exceptionArgs)
try writeException(["packageSHA256": hash("other")]); try check("reject exception for another package", extra: exceptionArgs)
try writeException(["authorizedAt": now - 2 * 86400]); try check("reject stale exception", extra: exceptionArgs)
try writeException(["authorization": " "]); try check("reject empty authorization", extra: exceptionArgs)
try writeException(["unverifiedChecks": []]); try check("reject undisclosed checks", extra: exceptionArgs)
try writeException()
try writePlist(["CFBundleVersion": "47", "CFBundleShortVersionString": "0.3.20"], "source.plist")
try check("exception cannot bypass version integrity", extra: exceptionArgs)
print("PASS: 22 synthetic release-gate cases; no actual acceptance generated")
