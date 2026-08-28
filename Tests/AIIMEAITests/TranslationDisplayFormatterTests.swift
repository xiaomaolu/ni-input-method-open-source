import Testing
@testable import AIIMEAI

@Test func translationDisplayUsesOneMeaningByDefault() {
    #expect(
        TranslationDisplayFormatter.summary("to survey · to measure")
            == "to survey"
    )
}

@Test func translationDisplayPrefersMeaningOverNameMetadata() {
    #expect(
        TranslationDisplayFormatter.summary("surname Che · car") == "car"
    )
}

@Test func translationDisplayCanShowTwoMeanings() {
    #expect(
        TranslationDisplayFormatter.summary(
            "cooked rice · meal · food",
            maximumMeanings: 2
        ) == "cooked rice · meal"
    )
}

@Test func translationDisplayTruncatesOneLongMeaning() {
    let value = TranslationDisplayFormatter.summary(
        "an unnecessarily long explanatory translation",
        maximumCharacters: 18
    )
    #expect(value == "an unnecessarily…")
}
