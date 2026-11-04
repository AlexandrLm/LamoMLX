import Foundation
import Testing

@testable import LamoMLX

struct ToolSupportTests {
    @Test func canonicalKeyStripsNoiseAndSortsQuery() throws {
        let url = try #require(
            URL(
                string:
                    "https://www.Example.com/a/?utm_source=x&b=2&a=1#section"
            )
        )
        #expect(
            ToolSupport.canonicalKey(for: url)
                == "https://example.com/a?a=1&b=2"
        )
    }

    @Test func canonicalKeyKeepsRootAndContentQuery() throws {
        let root = try #require(URL(string: "https://example.com/?utm_source=x"))
        let page = try #require(URL(string: "https://example.com/page?id=42&fbclid=x"))
        #expect(ToolSupport.canonicalKey(for: root) == "https://example.com")
        #expect(
            ToolSupport.canonicalKey(for: page)
                == "https://example.com/page?id=42"
        )
    }

    @Test func schemeAndHostAreLowercased() throws {
        let url = try #require(URL(string: "HTTPS://EXAMPLE.COM/Path"))
        #expect(ToolSupport.canonicalKey(for: url) == "https://example.com/Path")
    }

    @Test func trackingParametersAreClassified() {
        #expect(ToolSupport.isTrackingParameter("UTM_Source"))
        #expect(ToolSupport.isTrackingParameter("fbclid"))
        #expect(!ToolSupport.isTrackingParameter("id"))
        #expect(!ToolSupport.isTrackingParameter("q"))
    }
}
