import Foundation
import Testing

@testable import LamoMLX

struct LinkReaderToolTests {
    @Test func firstURLTrimsSentencePunctuation() {
        let url = LinkReaderTool.firstURL(
            in: "Смотри https://example.com/page). И потом ещё."
        )
        #expect(url?.absoluteString == "https://example.com/page")
    }

    @Test func firstURLCanBeBareDomain() {
        let url = LinkReaderTool.firstURL(in: "example.com без схемы не считается")
        #expect(url == nil)
    }

    @Test func firstURLRejectsLocalHosts() {
        #expect(LinkReaderTool.firstURL(in: "http://localhost:8080/") == nil)
        #expect(LinkReaderTool.firstURL(in: "http://127.0.0.1/") == nil)
    }

    @Test func pageFormattingAddsTitleAndTruncates() {
        let page = LinkReaderTool.LinkPage(
            title: "Заголовок",
            url: "https://example.com",
            text: String(repeating: "а", count: 30)
        )
        let formatted = page.formatted(maxCharacters: 10)
        #expect(formatted.contains("Заголовок"))
        #expect(formatted.contains("https://example.com"))
        #expect(formatted.contains("…"))
        #expect(!formatted.contains(String(repeating: "а", count: 30)))
    }
}
