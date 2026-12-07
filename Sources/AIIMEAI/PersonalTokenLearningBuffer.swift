import Foundation

/// Collect only text delivered through this input session, never editor contents.
/// Cursor movement, deletion and focus changes invalidate an unfinished token.
public struct PersonalTokenLearningBuffer {
    private var pending = ""
    private var invalidated = false
    public init() {}
    public var hasPending: Bool { !pending.isEmpty }

    public mutating func append(_ text: String) -> [String] {
        var completed: [String] = []
        for scalar in text.unicodeScalars {
            let allowed = scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar)
                || ".!#$%&'*+-/=?^_`{|}~@".unicodeScalars.contains(scalar))
            if allowed {
                if !invalidated {
                    pending.unicodeScalars.append(scalar)
                    if pending.count > 254 { invalidate() }
                }
            } else {
                if let token = finish() { completed.append(token) }
            }
        }
        return completed
    }

    public mutating func finish() -> String? {
        defer { reset() }
        var token = pending
        while token.hasSuffix(".") { token.removeLast() }
        return !invalidated && PersonalCompletionToken.isLearnable(token) ? token : nil
    }

    public mutating func invalidate() {
        pending = ""
        invalidated = true
    }

    public mutating func reset() {
        pending = ""
        invalidated = false
    }
}
