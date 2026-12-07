import Foundation

public enum EnglishIntentStrength: Int, Sendable, Equatable {
    case none
    case possible
    case strong
}

public struct EnglishInputToken: Sendable, Equatable {
    public let displayText: String
    public let lookupText: String
    public let hasExplicitEnglishSyntax: Bool

    public init(
        displayText: String,
        lookupText: String,
        hasExplicitEnglishSyntax: Bool
    ) {
        self.displayText = displayText
        self.lookupText = lookupText
        self.hasExplicitEnglishSyntax = hasExplicitEnglishSyntax
    }
}

/// Pure policy for English text typed while the pinyin input source is active.
/// AppKit spell checking stays in the host; normalization and key behavior live
/// here so they can be regression-tested without InputMethodKit.
public enum EnglishInputPolicy {
    private static let shiftedPunctuation: [UnicodeScalar: Character] = [
                "1": "!", "2": "@", "3": "#", "4": "$", "5": "%",
                "6": "^", "7": "&", "8": "*", "9": "(", "0": ")",
                "-": "_", "=": "+", "[": "{", "]": "}", "\\": "|",
                ";": ":", "'": "\"", ",": "<", ".": ">", "/": "?",
                "`": "~",
            ]

    public static let maximumCharacterCount = 48

    public static func intentStrength(
        for token: EnglishInputToken,
        hasLocalCandidates: Bool,
        hasLocalMeaning: Bool,
        isSpelledEnglishWord: Bool,
        hasCorrection: Bool,
        forceEnglishIntent: Bool = false
    ) -> EnglishIntentStrength {
        if forceEnglishIntent || token.hasExplicitEnglishSyntax {
            return .strong
        }
        guard hasLocalMeaning || isSpelledEnglishWord || hasCorrection else {
            return .none
        }
        return hasLocalCandidates ? .possible : .strong
    }

    public static func token(
        rawInput: String?,
        rimePreedit: String,
        allowsPartial: Bool = false
    ) -> EnglishInputToken? {
        let hasRawInput = rawInput?.isEmpty == false
        let source = hasRawInput ? rawInput! : rimePreedit
        guard !source.isEmpty else { return nil }

        var normalized = ""
        var hasDigitOrHyphen = false
        for scalar in source.unicodeScalars {
            if scalar.isASCII, CharacterSet.letters.contains(scalar) {
                normalized.unicodeScalars.append(scalar)
            } else if scalar.isASCII, CharacterSet.decimalDigits.contains(scalar) {
                guard hasRawInput else { return nil }
                normalized.unicodeScalars.append(scalar)
                hasDigitOrHyphen = true
            } else if "'’".unicodeScalars.contains(scalar) {
                normalized.append("'")
            } else if "-‐‑–".unicodeScalars.contains(scalar) {
                guard hasRawInput else { return nil }
                normalized.append("-")
                hasDigitOrHyphen = true
            } else if !hasRawInput, CharacterSet.whitespacesAndNewlines.contains(scalar) {
                continue
            } else {
                return nil
            }
        }

        normalized = normalizeApostrophes(in: normalized)
        let letterCount = normalized.unicodeScalars.filter {
            $0.isASCII && CharacterSet.letters.contains($0)
        }.count
        let letters = normalized.filter(\.isLetter)
        let hasInternalUppercase = letters.dropFirst().contains(where: \.isUppercase)
        let isUppercaseAbbreviation = letters.count >= 2
            && letters.allSatisfy(\.isUppercase)
        let hasExplicitSyntax = hasInternalUppercase
            || isUppercaseAbbreviation
            || hasDigitOrHyphen
            || normalized.contains("'")
        let minimumLetterCount = allowsPartial
            ? 1
            : (hasExplicitSyntax ? 2 : 3)
        guard
            letterCount >= minimumLetterCount,
            normalized.count <= maximumCharacterCount
        else {
            return nil
        }

        return EnglishInputToken(
            displayText: normalized,
            lookupText: normalized.lowercased(),
            hasExplicitEnglishSyntax: hasExplicitSyntax
        )
    }

    public static func character(
        for rimeKey: Int,
        shift: Bool,
        capsLock: Bool
    ) -> Character? {
        guard
            let scalar = UnicodeScalar(rimeKey),
            scalar.isASCII,
            CharacterSet.letters.contains(scalar)
        else {
            return nil
        }
        if CharacterSet.uppercaseLetters.contains(scalar),
            !shift,
            !capsLock
        {
            return Character(String(scalar))
        }
        let lowercase = String(scalar).lowercased()
        return Character(shift != capsLock ? lowercase.uppercased() : lowercase)
    }

    public static func isInternalWordKey(_ rimeKey: Int) -> Bool {
        guard let scalar = UnicodeScalar(rimeKey), scalar.isASCII else {
            return false
        }
        return CharacterSet.letters.contains(scalar)
            || CharacterSet.decimalDigits.contains(scalar)
            || scalar == "'"
            || scalar == "-"
    }

    public static func internalCharacter(
        for rimeKey: Int,
        shift: Bool,
        capsLock: Bool
    ) -> Character? {
        if let letter = character(
            for: rimeKey,
            shift: shift,
            capsLock: capsLock
        ) {
            return letter
        }
        guard !shift, let scalar = UnicodeScalar(rimeKey), scalar.isASCII else {
            return nil
        }
        if CharacterSet.decimalDigits.contains(scalar)
            || scalar == "'"
            || scalar == "-"
        {
            return Character(String(scalar))
        }
        return nil
    }

    public static func isCommitPunctuation(_ rimeKey: Int) -> Bool {
        guard let scalar = UnicodeScalar(rimeKey), scalar.isASCII else {
            return false
        }
        return CharacterSet.punctuationCharacters.contains(scalar)
            && scalar != "'"
            && scalar != "-"
    }

    public static func punctuationCharacter(
        for rimeKey: Int,
        shift: Bool
    ) -> Character? {
        guard let scalar = UnicodeScalar(rimeKey), scalar.isASCII else {
            return nil
        }
        let literal = Character(String(scalar))
        if shiftedPunctuation.values.contains(literal) { return literal }
        if shift { return shiftedPunctuation[scalar] }
        guard isCommitPunctuation(rimeKey) else { return nil }
        return Character(String(scalar))
    }

    public static func applyingCasePattern(
        of source: String,
        to suggestion: String
    ) -> String {
        guard !source.isEmpty else { return suggestion }
        let letters = source.filter(\.isLetter)
        if !letters.isEmpty, letters.allSatisfy(\.isUppercase) {
            return suggestion.uppercased()
        }
        if source.first?.isUppercase == true,
            source.dropFirst().allSatisfy({ !$0.isUppercase })
        {
            return suggestion.prefix(1).uppercased() + suggestion.dropFirst()
        }
        return suggestion
    }

    public static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs.lowercased())
        let right = Array(rhs.lowercased())
        if left.isEmpty { return right.count }
        if right.isEmpty { return left.count }

        var previous = Array(0...right.count)
        for (leftIndex, leftCharacter) in left.enumerated() {
            var current = [leftIndex + 1]
            current.reserveCapacity(right.count + 1)
            for (rightIndex, rightCharacter) in right.enumerated() {
                current.append(min(
                    current[rightIndex] + 1,
                    previous[rightIndex + 1] + 1,
                    previous[rightIndex]
                        + (leftCharacter == rightCharacter ? 0 : 1)
                ))
            }
            previous = current
        }
        return previous[right.count]
    }

    private static func normalizeApostrophes(in value: String) -> String {
        guard value.contains("'") else { return value }
        let lowercase = value.lowercased()
        let contractionSuffixes = [
            "'s", "'re", "'ve", "'ll", "'d", "'m", "'t",
        ]
        if contractionSuffixes.contains(where: lowercase.hasSuffix) {
            return value
        }
        return value.replacingOccurrences(of: "'", with: "")
    }
}
