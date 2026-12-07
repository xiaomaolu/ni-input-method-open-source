import Foundation

public enum PersonalCompletionToken {
    public static func isEmailDraft(_ text: String) -> Bool {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard text.count <= 254, parts.count == 2, !parts[0].isEmpty else { return false }
        let local = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.!#$%&'*+-/=?^_\u{0060}{|}~")
        let domain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        return parts[0].unicodeScalars.allSatisfy(local.contains)
            && parts[1].unicodeScalars.allSatisfy(domain.contains)
    }

    public static func isEmail(_ text: String) -> Bool {
        guard isEmailDraft(text) else { return false }
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard parts[0].count <= 64, !parts[0].hasPrefix("."), !parts[0].hasSuffix("."),
              !parts[0].contains("..") else { return false }
        let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy {
            !$0.isEmpty && $0.count <= 63 && !$0.hasPrefix("-") && !$0.hasSuffix("-")
        } && (labels.last?.count ?? 0) >= 2
    }

    public static func isLearnable(_ text: String) -> Bool {
        if text.contains("@") { return isEmail(text) }
        guard (3...48).contains(text.count), text.first?.isASCII == true,
              text.first?.isLetter == true else { return false }
        return text.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "'" || $0 == "-")
        }
    }
}
