import Foundation
import MLXLMCommon
import Testing

@testable import LamoMLX

struct MemoryWriteToolTests {
    @Test func missingProviderAnswersThatMemoryIsUnavailable() async {
        let text = await MemoryWriteTool.text(
            for: .init(action: "remember", text: "Люблю чай", query: nil),
            provider: nil)
        #expect(text.contains("Память выключена"))
    }

    @Test func rememberProposalIsNotReportedAsSaved() async {
        let recorder = MemoryWriteRecorder(outcome: .proposalPending)
        let text = await MemoryWriteTool.text(
            for: .init(action: "remember", text: "Люблю чай", query: nil),
            provider: { request in await recorder.handle(request) })
        #expect(text.contains("Не утверждай"))
        #expect(await recorder.requests == [.remember(text: "Люблю чай")])
    }

    @Test func forgetProposalReportsTheCandidateCount() async {
        let recorder = MemoryWriteRecorder(outcome: .forgetPending(count: 2))
        let text = await MemoryWriteTool.text(
            for: .init(action: "forget", text: nil, query: "чай"),
            provider: { request in await recorder.handle(request) })
        #expect(text.contains("2"))
        #expect(text.contains("Не утверждай"))
        #expect(await recorder.requests == [.forget(query: "чай")])
    }

    @Test func missingArgumentsAndUnknownActionsAreRejected() async {
        let remember = await MemoryWriteTool.text(
            for: .init(action: "remember", text: " ", query: nil),
            provider: { _ in .proposalPending })
        #expect(remember.contains("нужен текст"))

        let forget = await MemoryWriteTool.text(
            for: .init(action: "forget", text: nil, query: ""),
            provider: { _ in .forgetPending(count: 1) })
        #expect(forget.contains("нужен запрос"))

        let unknown = await MemoryWriteTool.text(
            for: .init(action: "update", text: "x", query: nil),
            provider: { _ in .proposalPending })
        #expect(unknown.contains("remember или forget"))
    }

    @Test func dispatcherRoutesToTheMemoryProvider() async throws {
        let call = ToolCall(
            function: .init(
                name: AgentToolName.memoryWrite.rawValue,
                arguments: ["action": "remember", "text": "Люблю чай"]))
        let result = try await AgentTools.execute(
            call,
            configuration: .defaults,
            context: AgentToolContext(memoryWrite: { _ in .proposalPending }))
        #expect(result.text.contains("Не утверждай"))
    }
}

private actor MemoryWriteRecorder {
    private(set) var requests: [MemoryWriteRequest] = []
    private let outcome: MemoryWriteOutcome

    init(outcome: MemoryWriteOutcome) {
        self.outcome = outcome
    }

    func handle(_ request: MemoryWriteRequest) -> MemoryWriteOutcome {
        requests.append(request)
        return outcome
    }
}
