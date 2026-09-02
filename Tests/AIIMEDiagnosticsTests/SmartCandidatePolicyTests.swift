import Testing
@testable import AIIMEDiagnostics

@Test func recognizesAddressPinyinWithoutNetwork() {
    #expect(
        SmartCandidateRecognizer.action(
            preedit: "di zhi",
            rawInput: "dizhi"
        ) == .currentLocation
    )
    #expect(
        SmartCandidateRecognizer.action(
            preedit: "dang qian wei zhi",
            rawInput: "dangqianweizhi"
        ) == .currentLocation
    )
}

@Test func recognizesSupportedMarketSymbolsCaseInsensitively() {
    let stock = SmartCandidateRecognizer.action(
        preedit: "nvda",
        rawInput: "NVDA"
    )
    let crypto = SmartCandidateRecognizer.action(
        preedit: "btc",
        rawInput: "btc"
    )

    #expect(
        stock == .market(.init(
            symbol: "NVDA",
            localizedName: "英伟达",
            kind: .usEquity
        ))
    )
    #expect(
        crypto == .market(.init(
            symbol: "BTC",
            localizedName: "比特币",
            kind: .cryptocurrency,
            providerIdentifier: "bitcoin"
        ))
    )
}

@Test func ignoresPartialAndUnknownMarketSymbols() {
    #expect(
        SmartCandidateRecognizer.action(preedit: "nv", rawInput: "NV") == nil
    )
    #expect(
        SmartCandidateRecognizer.action(preedit: "abcd", rawInput: "ABCD")
            == nil
    )
}

@Test func smartCandidateKeepsThirdSlotWithOrWithoutAI() {
    #expect(
        SmartCandidatePlacementPolicy.insertionIndex(
            candidateCount: 6,
            hasAICandidate: true
        ) == 2
    )
    #expect(
        SmartCandidatePlacementPolicy.insertionIndex(
            candidateCount: 6,
            hasAICandidate: false
        ) == 2
    )
    #expect(
        SmartCandidatePlacementPolicy.insertionIndex(
            candidateCount: 1,
            hasAICandidate: true
        ) == 1
    )
}
