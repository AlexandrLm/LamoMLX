import CoreImage
import Foundation
import FoundationModels
import MLXLMCommon
import os

/// A conversation with the system model and the tools it was made with.
nonisolated struct SystemModelSession: Sendable {
    let session: LanguageModelSession
    let relay: SystemToolRelay
    private let tools: [SystemModelTool]

    /// Instructions carry only what the app and its user wrote. The model
    /// trusts them more than prompts, so pages, files and passages always come
    /// in a prompt.
    init(
        instructions: String?, history: [ConversationTurn] = [], tools specs: [ToolSpec] = []
    ) {
        let relay = SystemToolRelay()
        let tools = specs.compactMap { spec -> SystemModelTool? in
            do {
                return try SystemModelTool(spec, relay: relay)
            } catch {
                AppLog.model.error("System model tool: \(error, privacy: .public)")
                return nil
            }
        }
        self.init(
            entries: Self.entries(instructions: instructions, history: history, tools: tools),
            tools: tools, relay: relay)
    }

    /// The conversation of `other` with new instructions and tools.
    init(continuing other: SystemModelSession, instructions: String?, tools specs: [ToolSpec]) {
        let fresh = SystemModelSession(instructions: instructions, tools: specs)
        self.init(
            entries: Array(fresh.session.transcript)
                + other.session.transcript.filter {
                    if case .instructions = $0 { false } else { true }
                },
            tools: fresh.tools, relay: fresh.relay)
    }

    private init(
        entries: [Transcript.Entry], tools: [SystemModelTool], relay: SystemToolRelay
    ) {
        self.tools = tools
        self.relay = relay
        session = LanguageModelSession(tools: tools, transcript: Transcript(entries: entries))
    }

    /// The same conversation without its oldest turns, or nil when there is
    /// nothing left to leave out.
    func shortened() -> SystemModelSession? {
        guard let entries = Self.shortened(Array(session.transcript)) else { return nil }
        return SystemModelSession(entries: entries, tools: tools, relay: relay)
    }

    /// The same conversation with one more exchange, for an answer the
    /// framework took back: it does that with every turn that ends in an error.
    func appending(question: String, answer: String) -> SystemModelSession {
        SystemModelSession(
            entries: Array(session.transcript) + Self.entries(
                instructions: nil,
                history: [
                    ConversationTurn(role: .user, text: question),
                    ConversationTurn(role: .assistant, text: answer),
                ], tools: []),
            tools: tools, relay: relay)
    }

    // MARK: - Transcript

    static func entries(
        instructions: String?, history: [ConversationTurn], tools: [SystemModelTool]
    ) -> [Transcript.Entry] {
        var entries: [Transcript.Entry] = []
        let instructions = instructions ?? ""
        if !instructions.isEmpty || !tools.isEmpty {
            entries.append(
                .instructions(
                    Transcript.Instructions(
                        segments: instructions.isEmpty ? [] : [text(instructions)],
                        toolDefinitions: tools.map { Transcript.ToolDefinition(tool: $0) })))
        }
        for turn in history {
            let content = PromptComposition.historyContent(for: turn)
            switch turn.role {
            case .user:
                let segments =
                    (content.isEmpty ? [] : [text(content)])
                    + images(from: turn.images).map { image in
                        .attachment(
                            Transcript.AttachmentSegment(
                                content: .image(Transcript.ImageAttachment(image))))
                    }
                guard !segments.isEmpty else { continue }
                entries.append(.prompt(Transcript.Prompt(segments: segments)))
            case .assistant:
                guard !content.isEmpty else { continue }
                entries.append(
                    .response(Transcript.Response(segments: [text(content)])))
            }
        }
        return entries
    }

    /// Drops about half of the conversation, always up to a question: an
    /// answer without one means nothing to the model.
    static func shortened(_ entries: [Transcript.Entry]) -> [Transcript.Entry]? {
        var instructions: [Transcript.Entry] = []
        var turns = entries[...]
        if case .instructions? = turns.first { instructions = [turns.removeFirst()] }
        guard !turns.isEmpty else { return nil }
        let isQuestion: (Transcript.Entry) -> Bool = {
            if case .prompt = $0 { true } else { false }
        }
        let kept = turns.dropFirst(max(1, turns.count / 2)).drop { !isQuestion($0) }
        return instructions + kept
    }

    static func prompt(_ content: String, images data: [Data]) -> Prompt {
        let images = images(from: data)
        return Prompt {
            content
            for image in images { Attachment(image) }
        }
    }

    private static func text(_ content: String) -> Transcript.Segment {
        .text(Transcript.TextSegment(content: content))
    }

    /// Already downscaled and turned upright by `ChatImage`.
    private static func images(from data: [Data]) -> [CIImage] {
        data.compactMap { CIImage(data: $0, options: [.applyOrientationProperty: true]) }
    }
}
