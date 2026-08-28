import Testing
@testable import AIIMEDiagnostics

@Test func emptyTextIsDescribedSafely() {
    #expect(KeyEventDescription.printable(nil) == "<none>")
    #expect(KeyEventDescription.printable("") == "<none>")
}

@Test func printableTextIsPreserved() {
    #expect(KeyEventDescription.printable("ni好") == "ni好")
}

@Test func controlCharactersAreMadeVisible() {
    #expect(KeyEventDescription.printable("\n") == "U+000A")
}

