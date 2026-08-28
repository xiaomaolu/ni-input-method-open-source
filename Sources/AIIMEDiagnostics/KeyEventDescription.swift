import Foundation

public enum KeyEventDescription {
    public static func printable(_ text: String?) -> String {
        guard let text, !text.isEmpty else {
            return "<none>"
        }

        return text.unicodeScalars.map { scalar in
            if CharacterSet.controlCharacters.contains(scalar) {
                return String(format: "U+%04X", scalar.value)
            }
            return String(scalar)
        }.joined()
    }
}

