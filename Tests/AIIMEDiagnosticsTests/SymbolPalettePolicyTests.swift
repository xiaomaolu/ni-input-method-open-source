import Testing
@testable import AIIMEDiagnostics

@Test func symbolPaletteShortcutRejectsTextKeys() {
    #expect(SymbolPalettePolicy.isAllowedTrigger("#"))
    #expect(SymbolPalettePolicy.isAllowedTrigger("|"))
    #expect(!SymbolPalettePolicy.isAllowedTrigger("a"))
    #expect(!SymbolPalettePolicy.isAllowedTrigger("1"))
    #expect(!SymbolPalettePolicy.isAllowedTrigger("中文"))
    #expect(!SymbolPalettePolicy.isAllowedTrigger(""))
}

@Test func symbolPaletteMatchesBothProducedAndPhysicalShiftedKeys() {
    #expect(
        SymbolPalettePolicy.matchesTrigger(
            "#",
            rimeKey: Int(Character("#").asciiValue!),
            shift: true
        )
    )
    #expect(
        SymbolPalettePolicy.matchesTrigger(
            "#",
            rimeKey: Int(Character("3").asciiValue!),
            shift: true
        )
    )
    #expect(
        !SymbolPalettePolicy.matchesTrigger(
            "#",
            rimeKey: Int(Character("3").asciiValue!),
            shift: false
        )
    )
}

@Test func symbolPalettePagesWithoutDroppingEntries() {
    let pageSize = 9
    let count = SymbolPalettePolicy.pageCount(pageSize: pageSize)
    let flattened = (0..<count).flatMap {
        SymbolPalettePolicy.entries(pageIndex: $0, pageSize: pageSize)
    }
    #expect(flattened == SymbolPalettePolicy.entries)
    #expect(
        SymbolPalettePolicy.entries(pageIndex: 999, pageSize: pageSize)
            == SymbolPalettePolicy.entries(
                pageIndex: count - 1,
                pageSize: pageSize
            )
    )
}
