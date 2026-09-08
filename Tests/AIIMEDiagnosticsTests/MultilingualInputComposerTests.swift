import AIIMEDiagnostics
import Testing

@Test func japaneseRomajiProvidesKanaAndCommonKanji() {
    let nihon = MultilingualInputComposer.candidates(
        for: "nihon",
        language: .japanese
    )
    #expect(nihon.map(\.text).prefix(3) == ["日本", "にほん", "ニホン"])

    let greeting = MultilingualInputComposer.candidates(
        for: "konnichiwa",
        language: .japanese
    )
    #expect(greeting.map(\.text).contains("こんにちは"))
}

@Test func japaneseRomajiHandlesSmallTsuAndContractedSounds() {
    let candidates = MultilingualInputComposer.candidates(
        for: "gakkou",
        language: .japanese
    )
    #expect(candidates.map(\.text).contains("学校"))
    #expect(candidates.map(\.text).contains("がっこう"))
    #expect(
        MultilingualInputComposer.candidates(
            for: "ryokou",
            language: .japanese
        ).map(\.text).contains("りょこう")
    )
}

@Test func koreanTwoSetComposesSyllablesAndMovesFinalConsonants() {
    #expect(
        MultilingualInputComposer.candidates(
            for: "dkssudgktpdy",
            language: .korean
        ).first?.text == "안녕하세요"
    )
    #expect(
        MultilingualInputComposer.candidates(
            for: "gksrmf",
            language: .korean
        ).first?.text == "한글"
    )
}

@Test func vietnameseTelexAppliesShapesAndTones() {
    let examples = [
        "tieengs": "tiếng",
        "Vieejt": "Việt",
        "ddi": "đi",
        "nguowfi": "người",
        "hoaf": "hòa",
    ]
    for (input, expected) in examples {
        #expect(
            MultilingualInputComposer.candidates(
                for: input,
                language: .vietnamese
            ).first?.text == expected
        )
    }
}

@Test func multilingualCandidatesKeepRawFallback() {
    for language in [NiInputLanguage.korean, .vietnamese, .japanese] {
        let candidates = MultilingualInputComposer.candidates(
            for: "abc",
            language: language
        )
        #expect(candidates.map(\.text).contains("abc"))
    }
}
