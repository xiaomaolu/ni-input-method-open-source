import Foundation

public enum TranslationInputDirection: Equatable, Sendable {
    case chineseToEnglish
    case englishToChinese

    public var label: String {
        switch self {
        case .chineseToEnglish:
            "中 → 英"
        case .englishToChinese:
            "英 → 中"
        }
    }

    public static func detect(in text: String) -> TranslationInputDirection {
        text.unicodeScalars.contains(where: Self.isHan)
            ? .chineseToEnglish
            : .englishToChinese
    }

    private static func isHan(_ scalar: UnicodeScalar) -> Bool {
        (0x3400...0x4DBF).contains(scalar.value)
            || (0x4E00...0x9FFF).contains(scalar.value)
            || (0xF900...0xFAFF).contains(scalar.value)
    }
}

public enum TranslationInputLatencyPolicy {
    /// Phrase commits and word boundaries can be translated almost
    /// immediately. A lone Latin key gets a slightly longer delay so normal
    /// typing does not create one network request per character.
    public static func debounceNanoseconds(
        appendedText: String?
    ) -> UInt64 {
        guard let appendedText, !appendedText.isEmpty else {
            return 55_000_000
        }
        if appendedText.count > 1
            || appendedText.unicodeScalars.contains(where: isHan)
            || appendedText.last?.isWhitespace == true
            || appendedText.last?.isPunctuation == true
        {
            return 20_000_000
        }
        return 75_000_000
    }

    private static func isHan(_ scalar: UnicodeScalar) -> Bool {
        (0x3400...0x4DBF).contains(scalar.value)
            || (0x4E00...0x9FFF).contains(scalar.value)
            || (0xF900...0xFAFF).contains(scalar.value)
    }
}

public struct InlineTranslationContext: Equatable, Sendable {
    public let source: String
    public let replacementRange: NSRange

    public init(source: String, replacementRange: NSRange) {
        self.source = source
        self.replacementRange = replacementRange
    }
}

/// Converts an Accessibility caret range into the source selection used by
/// one-shot translation. Accessibility ranges are local to the focused text
/// element, so this intentionally derives the target from its current caret
/// instead of reusing InputMethodKit's document-global offset.
public enum InlineTranslationAccessibilityRangeResolver {
    public static func targetRange(
        caretRange: NSRange,
        sourceUTF16Length: Int
    ) -> NSRange? {
        guard
            caretRange.location != NSNotFound,
            caretRange.length == 0,
            sourceUTF16Length > 0,
            caretRange.location >= sourceUTF16Length
        else {
            return nil
        }
        return NSRange(
            location: caretRange.location - sourceUTF16Length,
            length: sourceUTF16Length
        )
    }
}

/// Keyboard selection operates on extended grapheme clusters rather than
/// UTF-16 code units. This matches one Shift+Left movement in standard macOS
/// editors and avoids over-selecting emoji or composed characters.
public enum InlineTranslationKeyboardSelectionPlan {
    public static func backwardStepCount(source: String) -> Int {
        source.count
    }
}

/// Restricts the only unverified replacement path to a complete, exact
/// keyboard selection whose source was read back immediately before the
/// shortcut changed the selection. This policy is intentionally independent
/// from AppKit so release tests can prevent future compatibility changes from
/// weakening the safety boundary.
public enum InlineTranslationDeterministicSelectionPolicy {
    public static func isEligible(
        source: String,
        sourceWasVerifiedBeforeSelection: Bool,
        postedBackwardStepCount: Int,
        targetRemainedFrontmost: Bool
    ) -> Bool {
        !source.isEmpty
            && sourceWasVerifiedBeforeSelection
            && postedBackwardStepCount
                == InlineTranslationKeyboardSelectionPlan
                    .backwardStepCount(source: source)
            && targetRemainedFrontmost
    }
}

public struct InlineTranslationAnimationPlan: Equatable, Sendable {
    public let deletionCharactersPerFrame: Int
    public let insertionCharactersPerFrame: Int
    public let frameIntervalNanoseconds: UInt64
    public let transitionPauseNanoseconds: UInt64

    public init(
        deletionCharactersPerFrame: Int,
        insertionCharactersPerFrame: Int,
        frameIntervalNanoseconds: UInt64,
        transitionPauseNanoseconds: UInt64
    ) {
        self.deletionCharactersPerFrame = deletionCharactersPerFrame
        self.insertionCharactersPerFrame = insertionCharactersPerFrame
        self.frameIntervalNanoseconds = frameIntervalNanoseconds
        self.transitionPauseNanoseconds = transitionPauseNanoseconds
    }
}

/// Keeps the visible replacement animation brisk regardless of sentence
/// length. Short text advances one grapheme at a time; longer text removes or
/// inserts a few graphemes per frame so the whole interaction stays close to
/// one second instead of growing linearly without a bound.
public enum InlineTranslationAnimationPolicy {
    public static func plan(
        sourceCharacterCount: Int,
        translationCharacterCount: Int
    ) -> InlineTranslationAnimationPlan {
        let sourceCount = max(0, sourceCharacterCount)
        let translationCount = max(0, translationCharacterCount)
        let deletionStep = max(1, ceilingDivision(sourceCount, by: 48))
        let insertionStep = max(1, ceilingDivision(translationCount, by: 72))
        let deletionFrames = ceilingDivision(sourceCount, by: deletionStep)
        let insertionFrames = ceilingDivision(
            translationCount,
            by: insertionStep
        )
        let frameCount = max(1, deletionFrames + insertionFrames)
        let targetDuration: UInt64 = 900_000_000
        let interval = min(
            55_000_000,
            max(6_000_000, targetDuration / UInt64(frameCount))
        )
        return InlineTranslationAnimationPlan(
            deletionCharactersPerFrame: deletionStep,
            insertionCharactersPerFrame: insertionStep,
            frameIntervalNanoseconds: interval,
            transitionPauseNanoseconds: frameCount > 80
                ? 20_000_000
                : 45_000_000
        )
    }

    private static func ceilingDivision(_ value: Int, by divisor: Int) -> Int {
        guard value > 0 else { return 0 }
        return (value + divisor - 1) / divisor
    }
}

/// Resolves the smallest useful document range for a one-shot translation.
/// The input-method layer supplies either the selected text or a bounded slice
/// immediately before the caret; this pure policy keeps all UTF-16 range math
/// testable without launching InputMethodKit.
public enum InlineTranslationContextResolver {
    public static let maximumSourceCharacterCount = 240

    public static func selectedText(
        _ text: String,
        documentRange: NSRange
    ) -> InlineTranslationContext? {
        trimmedContext(
            in: text,
            documentOffset: documentRange.location,
            recentSentenceOnly: false
        )
    }

    public static func recentSentence(
        in contextBeforeCaret: String,
        documentOffset: Int
    ) -> InlineTranslationContext? {
        trimmedContext(
            in: contextBeforeCaret,
            documentOffset: documentOffset,
            recentSentenceOnly: true
        )
    }

    private static func trimmedContext(
        in text: String,
        documentOffset: Int,
        recentSentenceOnly: Bool
    ) -> InlineTranslationContext? {
        guard documentOffset >= 0, !text.isEmpty else { return nil }

        var start = text.startIndex
        var end = text.endIndex
        while start < end, text[start].isWhitespace {
            start = text.index(after: start)
        }
        while start < end {
            let previous = text.index(before: end)
            guard text[previous].isWhitespace else { break }
            end = previous
        }
        guard start < end else { return nil }

        if recentSentenceOnly {
            var boundarySearchEnd = end
            var terminalProbe = end
            while terminalProbe > start {
                let previous = text.index(before: terminalProbe)
                guard isClosingDelimiter(text[previous]) else { break }
                terminalProbe = previous
            }
            if terminalProbe > start {
                let previous = text.index(before: terminalProbe)
                if isSentenceBoundary(
                    text[previous],
                    nextCharacter: nil
                ) {
                    boundarySearchEnd = previous
                }
            }

            var cursor = start
            var latestStart = start
            while cursor < boundarySearchEnd {
                let next = text.index(after: cursor)
                let nextCharacter = next < text.endIndex ? text[next] : nil
                if isSentenceBoundary(
                    text[cursor],
                    nextCharacter: nextCharacter
                ) {
                    latestStart = next
                }
                cursor = next
            }
            start = latestStart
            while start < end,
                text[start].isWhitespace || isClosingDelimiter(text[start])
            {
                start = text.index(after: start)
            }
        }

        guard start < end else { return nil }
        let source = String(text[start..<end])
        guard
            source.count <= maximumSourceCharacterCount,
            containsTranslatableText(source)
        else {
            return nil
        }

        let localRange = NSRange(start..<end, in: text)
        guard
            localRange.location != NSNotFound,
            documentOffset <= Int.max - localRange.location
        else {
            return nil
        }
        return InlineTranslationContext(
            source: source,
            replacementRange: NSRange(
                location: documentOffset + localRange.location,
                length: localRange.length
            )
        )
    }

    private static func isSentenceBoundary(
        _ character: Character,
        nextCharacter: Character?
    ) -> Bool {
        if "。！？!?；;\n\r".contains(character) {
            return true
        }
        guard character == "." else { return false }
        return nextCharacter == nil || nextCharacter?.isWhitespace == true
    }

    private static func isClosingDelimiter(_ character: Character) -> Bool {
        "”’\"'）)]】》」』".contains(character)
    }

    private static func containsTranslatableText(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            isHan(scalar)
                || (scalar.isASCII
                    && CharacterSet.letters.contains(scalar))
        }
    }

    private static func isHan(_ scalar: UnicodeScalar) -> Bool {
        (0x3400...0x4DBF).contains(scalar.value)
            || (0x4E00...0x9FFF).contains(scalar.value)
            || (0xF900...0xFAFF).contains(scalar.value)
    }
}

public enum TripleSpaceGestureResult: Equatable, Sendable {
    case pending(Int)
    case triggered
}

/// Keeps the shortcut timing policy independent from InputMethodKit so it can
/// be regression-tested without launching an input-method process.
public struct TripleSpaceGesture: Equatable, Sendable {
    public let maximumInterval: TimeInterval
    public private(set) var pendingCount = 0
    private var lastSpaceTimestamp: TimeInterval?

    public init(maximumInterval: TimeInterval = 0.42) {
        self.maximumInterval = max(maximumInterval, 0.1)
    }

    public mutating func registerSpace(
        at timestamp: TimeInterval,
        requiredCount: Int = 3
    ) -> TripleSpaceGestureResult {
        let triggerCount = max(requiredCount, 2)
        if let lastSpaceTimestamp,
            timestamp >= lastSpaceTimestamp,
            timestamp - lastSpaceTimestamp <= maximumInterval
        {
            pendingCount += 1
        } else {
            pendingCount = 1
        }
        self.lastSpaceTimestamp = timestamp

        guard pendingCount >= triggerCount else {
            return .pending(pendingCount)
        }
        reset()
        return .triggered
    }

    @discardableResult
    public mutating func takePendingSpaces() -> Int {
        let count = pendingCount
        reset()
        return count
    }

    public mutating func reset() {
        pendingCount = 0
        lastSpaceTimestamp = nil
    }
}
