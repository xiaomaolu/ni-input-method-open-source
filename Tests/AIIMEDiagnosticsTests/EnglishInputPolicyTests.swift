import Testing
@testable import AIIMEDiagnostics

@Test func englishTokenPreservesCaseAndProductSyntax() {
    #expect(
        EnglishInputPolicy.token(
            rawInput: "ChatGPT",
            rimePreedit: "chat gpt"
        ) == EnglishInputToken(
            displayText: "ChatGPT",
            lookupText: "chatgpt",
            hasExplicitEnglishSyntax: true
        )
    )
    #expect(
        EnglishInputPolicy.token(
            rawInput: "GPT-5",
            rimePreedit: "gpt"
        )?.displayText == "GPT-5"
    )
    #expect(
        EnglishInputPolicy.token(
            rawInput: "Nihao",
            rimePreedit: "ni hao"
        )?.hasExplicitEnglishSyntax == false
    )
}

@Test func englishTokenKeepsContractionsButRemovesPinyinSeparators() {
    #expect(
        EnglishInputPolicy.token(
            rawInput: "don't",
            rimePreedit: "don t"
        )?.displayText == "don't"
    )
    #expect(
        EnglishInputPolicy.token(
            rawInput: "ni'ce",
            rimePreedit: "ni ce"
        )?.displayText == "nice"
    )
    #expect(
        EnglishInputPolicy.token(
            rawInput: nil,
            rimePreedit: "in sur an ce"
        )?.displayText == "insurance"
    )
}

@Test func englishKeyPolicyPreservesShiftAndCapsLock() {
    #expect(
        EnglishInputPolicy.character(
            for: Int(Character("c").asciiValue!),
            shift: true,
            capsLock: false
        ) == "C"
    )
    #expect(
        EnglishInputPolicy.character(
            for: Int(Character("c").asciiValue!),
            shift: true,
            capsLock: true
        ) == "c"
    )
    #expect(EnglishInputPolicy.isInternalWordKey(Int(Character("-").asciiValue!)))
    #expect(EnglishInputPolicy.isCommitPunctuation(Int(Character(",").asciiValue!)))
    #expect(!EnglishInputPolicy.isCommitPunctuation(Int(Character("'").asciiValue!)))
    #expect(
        EnglishInputPolicy.internalCharacter(
            for: Int(Character("5").asciiValue!),
            shift: false,
            capsLock: false
        ) == "5"
    )
    #expect(
        EnglishInputPolicy.punctuationCharacter(
            for: Int(Character("1").asciiValue!),
            shift: true
        ) == "!"
    )
}

@Test func englishCorrectionUtilitiesAreDeterministic() {
    #expect(EnglishInputPolicy.editDistance("insurence", "insurance") == 1)
    #expect(
        EnglishInputPolicy.applyingCasePattern(
            of: "Insurence",
            to: "insurance"
        ) == "Insurance"
    )
    #expect(
        EnglishInputPolicy.applyingCasePattern(
            of: "API",
            to: "apis"
        ) == "APIS"
    )
}

@Test func englishIntentDoesNotStealAmbiguousPinyin() throws {
    let ordinaryWord = try #require(
        EnglishInputPolicy.token(
            rawInput: "can",
            rimePreedit: "can"
        )
    )
    #expect(
        EnglishInputPolicy.intentStrength(
            for: ordinaryWord,
            hasLocalCandidates: true,
            hasLocalMeaning: true,
            isSpelledEnglishWord: true,
            hasCorrection: false
        ) == .possible
    )
    #expect(
        EnglishInputPolicy.intentStrength(
            for: ordinaryWord,
            hasLocalCandidates: false,
            hasLocalMeaning: true,
            isSpelledEnglishWord: true,
            hasCorrection: false
        ) == .strong
    )

    let productName = try #require(
        EnglishInputPolicy.token(
            rawInput: "ChatGPT",
            rimePreedit: "chat gpt"
        )
    )
    #expect(
        EnglishInputPolicy.intentStrength(
            for: productName,
            hasLocalCandidates: true,
            hasLocalMeaning: false,
            isSpelledEnglishWord: false,
            hasCorrection: false
        ) == .strong
    )
}

@Test func emailPunctuationAcceptsBothPhysicalAndShiftedCallbacks() {
    #expect(EnglishInputPolicy.punctuationCharacter(for: 0x23, shift: true) == "#")
    #expect(EnglishInputPolicy.punctuationCharacter(for: 0x33, shift: true) == "#")
    #expect(EnglishInputPolicy.punctuationCharacter(for: 0x32, shift: true) == "@")
    #expect(EnglishInputPolicy.punctuationCharacter(for: 0x40, shift: true) == "@")
    #expect(EnglishInputPolicy.punctuationCharacter(for: 0x2d, shift: true) == "_")
    #expect(EnglishInputPolicy.punctuationCharacter(for: 0x5f, shift: true) == "_")
    #expect(EnglishInputPolicy.punctuationCharacter(for: 0x3d, shift: true) == "+")
    #expect(EnglishInputPolicy.punctuationCharacter(for: 0x2b, shift: true) == "+")
}
