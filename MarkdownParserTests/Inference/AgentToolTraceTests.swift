import Foundation
import Testing

@testable import LamoMLX

struct AgentToolTraceTests {
    @Test func argumentsAreFlattenedToASingleLine() {
        let values = AgentToolTrace.sanitizedArguments([
            "query": "  Новости \n дня ",
            "freshness": "week",
        ])
        #expect(values["query"] == "Новости дня")
        #expect(values["freshness"] == "week")
    }

    @Test func credentialsAreRedacted() {
        let values = AgentToolTrace.sanitizedArguments([
            "access_token": "abc123",
            "password": "hunter2",
            "query": "секрет",
        ])
        #expect(values["access_token"] == "<redacted>")
        #expect(values["password"] == "<redacted>")
        #expect(values["query"] == "секрет")
    }

    @Test func urlCredentialsAreRemoved() {
        let sanitized = AgentToolTrace.sanitizedURL(
            "https://user:pass@example.com/page?id=7&token=secret")
        #expect(!sanitized.contains("secret"))
        #expect(!sanitized.contains("pass"))
        #expect(sanitized.contains("id=7"))
    }

    @Test func lineCarriesStatusDurationAndResultSize() {
        let line = AgentToolTrace.format(
            name: "web_search",
            arguments: ["query": "новости"],
            outcome: .ok,
            duration: .milliseconds(812),
            resultBytes: 2_048,
            error: nil
        )
        #expect(line.contains("[tool] web_search"))
        #expect(line.contains("query=\"новости\""))
        #expect(line.contains("status=ok"))
        #expect(line.contains("duration=812ms"))
        #expect(line.contains("result=2.0KB"))
    }

    @Test func errorsAreIncludedAndLongValuesClipped() {
        let long = String(repeating: "а", count: 300)
        let line = AgentToolTrace.format(
            name: "open_link",
            arguments: AgentToolTrace.sanitizedArguments([
                "url": "https://example.com/\(long)"
            ]),
            outcome: .error,
            duration: .milliseconds(1_400),
            resultBytes: nil,
            error: "Сервер ответил кодом 403."
        )
        #expect(line.contains("status=error"))
        #expect(line.contains("duration=1.4s"))
        #expect(line.contains("error=\"Сервер ответил кодом 403.\""))
        #expect(line.contains("…"))
        #expect(!line.contains(long))
    }
}
