import Testing
@testable import MoorCat

@Suite struct HostNameTextTests {
    @Test func breaksAfterDotsAndKeepsHyphensOnTheLine() {
        #expect(HostNameText.wrappable("dev-meerkat.example.org")
            == "dev\u{2011}meerkat.\u{200B}example.\u{200B}org")
    }

    @Test func leavesANameWithoutDotsOrHyphensAlone() {
        #expect(HostNameText.wrappable("localhost") == "localhost")
    }
}
