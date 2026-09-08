import Foundation

public enum InputSourceDiagnosticFormatting {
    public struct Registration: Codable, Equatable, Sendable {
        public let identifier: String
        public let location: String
        public let version: String
        public let launchDisabled: Bool
    }

    /// Read the full dump only in the standalone collector. Persist only Ni's
    /// allowlisted fields, not other installed apps, URLs, paths or metadata.
    public static func niRegistrations(in dump: String) -> [Registration] {
        dump.components(separatedBy: "--------------------------------------------------------------------------------").compactMap { block in
            func field(_ name: String) -> String {
                guard let line = block.split(separator: "\n").first(where: { $0.hasPrefix(name + ":") }) else { return "" }
                return line.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces)
            }
            let identifier = field("identifier")
            guard identifier == "com.bluuemp.inputmethod.aiime" else { return nil }
            let path = field("path").components(separatedBy: " (0x")[0]
            let rawVersion = field("versionString")
            let version = rawVersion.isEmpty || rawVersion.contains(where: { !$0.isNumber && $0 != "." })
                ? "unknown" : String(rawVersion.prefix(40))
            return Registration(
                identifier: identifier,
                location: path == "/Library/Input Methods/AIIME.app" ? "canonical" : "noncanonical",
                version: version,
                launchDisabled: field("bundle flags").split(whereSeparator: \.isWhitespace).contains("launch-disabled")
            )
        }
    }
}
