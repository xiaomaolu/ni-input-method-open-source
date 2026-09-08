import CryptoKit
import Foundation

// Read-only gate. Human acceptance is separate from automatic TIS diagnostics;
// this tool never fills in a passed check or signs/publishes an artifact.
struct Acceptance: Codable {
    let schemaVersion: Int
    let tester: String
    let buildID: String
    let version: String
    let build: String
    let packageSHA256: String
    let binarySHA256: String
    let installedAt: Int
    let checkedAt: Int
    let installScenario: String
    let menuSwitchPassed: Bool
    let typingPassed: Bool
    let appIDs: [String]
    let runtimeRecordFile: String
    let runtimeRecordSHA256: String
}
struct GateError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}
// An owner-authorized exception is NOT a successful manual acceptance.
// It must be explicitly supplied and bound to the final artifact.
struct ReleaseException: Decodable {
    let schemaVersion: Int
    let version: String
    let build: String
    let buildID: String
    let packageSHA256: String
    let binarySHA256: String
    let authorizedAt: Int
    let authorizedBy: String
    let authorization: String
    let unverifiedChecks: [String]
    let publishWithoutManualAcceptance: Bool
}
func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw GateError(message) }
}
func digest(_ url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hash = SHA256()
    while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty { hash.update(data: bytes) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}
func plist(_ url: URL) throws -> [String: Any] {
    guard let value = try PropertyListSerialization.propertyList(
        from: Data(contentsOf: url), format: nil) as? [String: Any] else { throw GateError("Invalid plist") }
    return value
}
func field(_ name: String, in lines: [String]) throws -> String {
    let values = lines.filter { $0.hasPrefix(name + "=") }
    try require(values.count == 1, "Missing/duplicate runtime field: \(name)")
    return String(values[0].dropFirst(name.count + 1))
}
do {
    let args = CommandLine.arguments
    try require(args.count == 7 || (args.count == 9 && args[7] == "--authorized-exception"),
        "usage: validate_release_acceptance.swift packaged.plist binary package acceptance-dir runtime-dir source.plist [--authorized-exception record.json]")
    let paths = args.dropFirst().map { URL(fileURLWithPath: $0) }
    let info = try plist(paths[0]), source = try plist(paths[5])
    let version = info["CFBundleShortVersionString"] as? String ?? ""
    let build = info["CFBundleVersion"] as? String ?? ""
    let buildID = info["AIIMEBuildIdentifier"] as? String ?? ""
    try require(!version.isEmpty && !build.isEmpty && !buildID.isEmpty && buildID != "source", "Missing release identity")
    try require(source["CFBundleShortVersionString"] as? String == version
        && source["CFBundleVersion"] as? String == build, "Source/package version mismatch; refusing to label an old package as a new release")
    let binaryHash = try digest(paths[1]), packageHash = try digest(paths[2])
    let now = Int(Date().timeIntervalSince1970)
    if args.count == 9 {
        let exception = try JSONDecoder().decode(ReleaseException.self,
            from: Data(contentsOf: URL(fileURLWithPath: args[8])))
        try require(exception.schemaVersion == 1 && exception.publishWithoutManualAcceptance,
                    "Exception does not explicitly authorize unverified publication")
        try require(exception.version == version && exception.build == build && exception.buildID == buildID
            && exception.binarySHA256 == binaryHash && exception.packageSHA256 == packageHash,
                    "Exception artifact identity mismatch")
        try require(exception.authorizedAt <= now + 300 && exception.authorizedAt >= now - 86400,
                    "Exception authorization is stale/invalid")
        try require(!exception.authorizedBy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !exception.authorization.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Exception must name its authorizer and actual authorization")
        try require(Set(exception.unverifiedChecks) == Set(["fresh_install", "upgrade", "native_menu", "cross_app_typing"]),
                    "Exception must disclose all unverified manual checks")
        print("release_acceptance=WAIVED")
        print("manual_validation=NOT_PERFORMED; explicit owner exception for this exact artifact")
        exit(0)
    }
    let records = (try? FileManager.default.contentsOfDirectory(at: paths[3], includingPropertiesForKeys: nil)) ?? []
    var scenarios = Set<String>()
    var runtimeScenario: [String: String] = [:]
    for file in records.filter({ $0.pathExtension == "json" }) {
        do {
            let record = try JSONDecoder().decode(Acceptance.self, from: Data(contentsOf: file))
            try require(record.schemaVersion == 1 && !record.tester.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        "Missing manual tester/schema")
            try require(record.buildID == buildID && record.version == version && record.build == build,
                        "Acceptance is for another build")
            try require(record.binarySHA256 == binaryHash && record.packageSHA256 == packageHash,
                        "Acceptance artifact digest mismatch")
            try require(record.menuSwitchPassed && record.typingPassed, "Menu/typing acceptance is incomplete")
            let apps = Set(record.appIDs.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            try require(apps.count >= 2 && apps.contains("com.apple.TextEdit"), "Need TextEdit and another real editor")
            try require(["fresh", "upgrade"].contains(record.installScenario), "Unknown install scenario")
            try require(record.installedAt > 0 && record.installedAt <= record.checkedAt
                && record.checkedAt <= now + 300 && record.checkedAt >= now - 7 * 86400,
                "Acceptance timestamp is invalid/stale")
            let filename = record.runtimeRecordFile
            try require(!filename.isEmpty && filename == URL(fileURLWithPath: filename).lastPathComponent
                && filename.hasSuffix(".log"), "Invalid runtime record filename")
            let runtimeURL = paths[4].appendingPathComponent(filename)
            try require(try digest(runtimeURL) == record.runtimeRecordSHA256, "Runtime record digest mismatch")
            let lines = try String(contentsOf: runtimeURL, encoding: .utf8).components(separatedBy: .newlines)
            try require(try field("result", in: lines) == "PASS", "Runtime diagnostic failed")
            for (name, expected) in [("version", version), ("bundle_build", build), ("build_id", buildID),
                                     ("binary_sha256", binaryHash), ("check_scope", "process_identity_and_candidate_panel_logs")] {
                try require(try field(name, in: lines) == expected, "Runtime identity mismatch: \(name)")
            }
            let runtimeTime = Int(try field("checked_epoch", in: lines)) ?? 0
            try require(runtimeTime >= record.installedAt && runtimeTime <= record.checkedAt,
                        "Runtime check must follow this installation and precede acceptance")
            try require(runtimeScenario[record.runtimeRecordSHA256].map { $0 == record.installScenario } ?? true,
                        "Fresh install and upgrade must not reuse the same runtime observation")
            runtimeScenario[record.runtimeRecordSHA256] = record.installScenario
            scenarios.insert(record.installScenario)
            print("acceptance_record=\(file.lastPathComponent)")
        } catch {
            print("rejected_record=\(file.lastPathComponent) reason=\(error)")
        }
    }
    try require(scenarios == Set(["fresh", "upgrade"]),
                "Release blocked: need fresh-install AND upgrade acceptance for this exact package, including menu switching and cross-app typing")
    print("release_acceptance=PASS")
} catch {
    fputs("\(error)\n", stderr)
    exit(1)
}
