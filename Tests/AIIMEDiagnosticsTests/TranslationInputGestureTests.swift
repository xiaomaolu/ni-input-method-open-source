import Foundation
import Testing
@testable import AIIMEDiagnostics

@Test func tripleSpaceTriggersOnlyInsideTheTimingWindow() {
    var gesture = TripleSpaceGesture(maximumInterval: 0.4)

    #expect(gesture.registerSpace(at: 1.0) == .pending(1))
    #expect(gesture.registerSpace(at: 1.2) == .pending(2))
    #expect(gesture.registerSpace(at: 1.39) == .triggered)
    #expect(gesture.pendingCount == 0)
}

@Test func slowSpacesRestartTheGesture() {
    var gesture = TripleSpaceGesture(maximumInterval: 0.4)

    #expect(gesture.registerSpace(at: 1.0) == .pending(1))
    #expect(gesture.registerSpace(at: 1.5) == .pending(1))
    #expect(gesture.takePendingSpaces() == 1)
    #expect(gesture.pendingCount == 0)
}

@Test func repeatedSpaceGestureSupportsAConfigurableTriggerCount() {
    var gesture = TripleSpaceGesture(maximumInterval: 0.4)

    #expect(
        gesture.registerSpace(at: 1.0, requiredCount: 2) == .pending(1)
    )
    #expect(
        gesture.registerSpace(at: 1.2, requiredCount: 2) == .triggered
    )
    #expect(gesture.pendingCount == 0)
}

@Test func translationDirectionDetectsChineseAndEnglish() {
    #expect(
        TranslationInputDirection.detect(in: "你好 world")
            == .chineseToEnglish
    )
    #expect(
        TranslationInputDirection.detect(in: "hello world")
            == .englishToChinese
    )
}

@Test func translationDebounceFavorsCommittedWordsWithoutFloodingLatinKeys() {
    #expect(
        TranslationInputLatencyPolicy.debounceNanoseconds(
            appendedText: "你好"
        ) == 20_000_000
    )
    #expect(
        TranslationInputLatencyPolicy.debounceNanoseconds(
            appendedText: "h"
        ) == 75_000_000
    )
    #expect(
        TranslationInputLatencyPolicy.debounceNanoseconds(
            appendedText: nil
        ) == 55_000_000
    )
}

@Test func inlineTranslationUsesSelectedTextAndTrimsOnlyItsEdges() {
    let context = InlineTranslationContextResolver.selectedText(
        "  测试英文输入水平  ",
        documentRange: NSRange(location: 12, length: 12)
    )

    #expect(context?.source == "测试英文输入水平")
    #expect(context?.replacementRange == NSRange(location: 14, length: 8))
}

@Test func inlineTranslationFindsTheSentenceImmediatelyBeforeTheCaret() {
    let text = "前一句。  测试英文输入水平。"
    let context = InlineTranslationContextResolver.recentSentence(
        in: text,
        documentOffset: 30
    )

    #expect(context?.source == "测试英文输入水平。")
    #expect(context?.replacementRange == NSRange(location: 36, length: 9))
}

@Test func inlineTranslationPreservesTrailingWhitespaceOutsideReplacement() {
    let text = "Hello. Translate this please   "
    let context = InlineTranslationContextResolver.recentSentence(
        in: text,
        documentOffset: 0
    )

    #expect(context?.source == "Translate this please")
    #expect(context?.replacementRange == NSRange(location: 7, length: 21))
}

@Test func inlineTranslationRejectsPunctuationAndOversizedSelections() {
    #expect(
        InlineTranslationContextResolver.selectedText(
            "！？…",
            documentRange: NSRange(location: 0, length: 3)
        ) == nil
    )
    let oversized = String(repeating: "测", count: 241)
    #expect(
        InlineTranslationContextResolver.selectedText(
            oversized,
            documentRange: NSRange(location: 0, length: 241)
        ) == nil
    )
}

@Test func accessibilityFallbackSelectsOnlyTheSourceBeforeTheCaret() {
    #expect(
        InlineTranslationAccessibilityRangeResolver.targetRange(
            caretRange: NSRange(location: 12, length: 0),
            sourceUTF16Length: 4
        ) == NSRange(location: 8, length: 4)
    )
    #expect(
        InlineTranslationAccessibilityRangeResolver.targetRange(
            caretRange: NSRange(location: 2, length: 0),
            sourceUTF16Length: 4
        ) == nil
    )
    #expect(
        InlineTranslationAccessibilityRangeResolver.targetRange(
            caretRange: NSRange(location: 12, length: 3),
            sourceUTF16Length: 4
        ) == nil
    )
}

@Test func keyboardFallbackCountsComposedCharactersInsteadOfUTF16Units() {
    #expect(
        InlineTranslationKeyboardSelectionPlan.backwardStepCount(
            source: "测试🙂e\u{301}"
        ) == 4
    )
    #expect(
        InlineTranslationKeyboardSelectionPlan.backwardStepCount(source: "")
            == 0
    )
}

@Test func deterministicKeyboardSelectionRequiresExactStableInput() {
    #expect(
        InlineTranslationDeterministicSelectionPolicy.isEligible(
            source: "测试🙂e\u{301}",
            sourceWasVerifiedBeforeSelection: true,
            postedBackwardStepCount: 4,
            targetRemainedFrontmost: true
        )
    )
    #expect(
        !InlineTranslationDeterministicSelectionPolicy.isEligible(
            source: "测试",
            sourceWasVerifiedBeforeSelection: true,
            postedBackwardStepCount: 1,
            targetRemainedFrontmost: true
        )
    )
    #expect(
        !InlineTranslationDeterministicSelectionPolicy.isEligible(
            source: "测试",
            sourceWasVerifiedBeforeSelection: false,
            postedBackwardStepCount: 2,
            targetRemainedFrontmost: true
        )
    )
    #expect(
        !InlineTranslationDeterministicSelectionPolicy.isEligible(
            source: "测试",
            sourceWasVerifiedBeforeSelection: true,
            postedBackwardStepCount: 2,
            targetRemainedFrontmost: false
        )
    )
}

@Test func inlineTranslationAnimationIsReadableForShortText() {
    let plan = InlineTranslationAnimationPolicy.plan(
        sourceCharacterCount: 4,
        translationCharacterCount: 8
    )

    #expect(plan.deletionCharactersPerFrame == 1)
    #expect(plan.insertionCharactersPerFrame == 1)
    #expect(plan.frameIntervalNanoseconds == 55_000_000)
    #expect(plan.transitionPauseNanoseconds == 45_000_000)
}

@Test func inlineTranslationAnimationAcceleratesLongText() {
    let shortPlan = InlineTranslationAnimationPolicy.plan(
        sourceCharacterCount: 4,
        translationCharacterCount: 8
    )
    let longPlan = InlineTranslationAnimationPolicy.plan(
        sourceCharacterCount: 240,
        translationCharacterCount: 300
    )

    #expect(longPlan.deletionCharactersPerFrame == 5)
    #expect(longPlan.insertionCharactersPerFrame == 5)
    #expect(
        longPlan.frameIntervalNanoseconds
            < shortPlan.frameIntervalNanoseconds
    )
    #expect(longPlan.transitionPauseNanoseconds == 20_000_000)

    let deletionFrames = 240 / longPlan.deletionCharactersPerFrame
    let insertionFrames = 300 / longPlan.insertionCharactersPerFrame
    let estimatedDuration = UInt64(deletionFrames + insertionFrames)
        * longPlan.frameIntervalNanoseconds
        + longPlan.transitionPauseNanoseconds
    #expect(estimatedDuration <= 1_100_000_000)
}
