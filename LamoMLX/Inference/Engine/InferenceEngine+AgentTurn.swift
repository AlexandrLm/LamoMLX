import Foundation
import MLXLMCommon

/// Why the dispatcher ended the library's own tool loop. That loop has no
/// limit of its own: it goes on for as long as the model calls tools.
nonisolated private enum AgentTurnSignal: Error {
    case finish
    /// The work is complete, although the model goes on.
    case answered
    case restart(wasStuck: Bool)
}

extension InferenceEngine {
    /// Characters of an answer after the last edit; one sentence is asked for.
    nonisolated private static let longestClosing = 800

    /// One code turn: the model works with file tools until it answers.
    ///
    /// The staged files live in `runtime.context`, outside the session, so
    /// everything that would end an ordinary answer is survivable here: an
    /// unreadable call is asked for again, a full window is replaced by a
    /// fresh one that knows what is done, and an app that does not work goes
    /// back to the model with the list of problems.
    func runAgentTurn(
        _ runtime: AgentRuntimeSession,
        turn: PromptComposition.Turn,
        images: [Data],
        work: GPUWorkGate.Work,
        into continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) async throws {
        let context = runtime.context
        let policy = runtime.profile.policy
        let toolSet = runtime.profile.toolSet
        let schemaTokens = PromptComposition.estimatedTokens(
            PromptComposition.schemaText(toolSet.schemas(for: .patching)))

        var prompt = turn.prompt()
        var promptImages = images
        var recoveries = 0
        var windows = 1
        var fixRounds = 0
        var reminders = 0
        var printsPage = false
        context.beginWindow(tokens: PromptComposition.estimatedTokens(prompt) + schemaTokens)
        // The limit in the settings is about the length of an answer. A step
        // has to hold a whole file, or the call is cut off and lost.
        let answerLimit = session?.generateParameters.maxTokens
        let stepLimit = max(answerLimit ?? 0, min(4_096, contextTokens / 2))
        defer { self.session?.generateParameters.maxTokens = answerLimit }

        while true {
            guard let session else { throw InferenceError.notLoaded }
            session.generateParameters.maxTokens = min(stepLimit, context.rewriteLimit)
            session.tools = printsPage ? [] : toolSet.schemas(for: context.editing)
            session.toolDispatch = Self.agentToolDispatch(
                runtime: runtime, continuation: continuation)
            let answeredBefore = context.answeredCalls
            var filter = AgentAnswerFilter()
            var loopGuard = AgentLoopGuard()
            var answer = ""
            var closingLength = 0
            var seenCalls = answeredBefore
            var mayGoOn = true

            do {
                do {
                    try await session.streamUntilSettled(
                        to: prompt, images: PromptComposition.images(from: promptImages)
                    ) { generation in
                        try work.check()
                        if case .chunk(let chunk) = generation {
                            answer += chunk
                            if context.answeredCalls != seenCalls {
                                seenCalls = context.answeredCalls
                                closingLength = 0
                            }
                            closingLength += chunk.count
                        }
                        if let text = generation.chunk ?? generation.reasoning,
                            loopGuard.isLooping(after: text)
                        {
                            throw AgentTurnSignal.restart(wasStuck: true)
                        }
                        try forward(
                            generation, context: context, filter: &filter, into: continuation)
                        // The work is done; what follows is the model talking to itself.
                        if context.hasChanges, closingLength > Self.longestClosing,
                            generation.chunk?.contains(where: { ".!?\n".contains($0) }) == true
                        {
                            throw AgentTurnSignal.answered
                        }
                    }
                    let rest = filter.finish()
                    if !rest.isEmpty { continuation.yield(.text(rest)) }
                } catch AgentTurnSignal.answered {
                    // The rest would only repeat what is there.
                } catch AgentTurnSignal.finish {
                    mayGoOn = false
                }

                guard !Task.isCancelled else { return }
                if !context.hasChanges, await context.adopt(printedIn: answer) {
                    // The whole file stood in the answer: it is saved as if
                    // the model had called the tool, and checked like any other.
                    continuation.yield(.restartText)
                    let words = answer.prefix { $0 != "`" && $0 != "{" }
                    if !words.isEmpty { continuation.yield(.text(String(words))) }
                } else if !context.hasChanges {
                    // The sample may look so much like the request that the
                    // model takes it for finished work.
                    let isUnsaved =
                        context.baselineProject.files.isEmpty
                        && AppRequestDetector.ordersWork(turn.text)
                    // The second time a page is asked for as text: a model
                    // that talks instead of calling the tool can still print.
                    guard mayGoOn, reminders < (context.editing == .rewritingPage ? 2 : 1),
                        isUnsaved || AgentRunResult.claimsChange(in: answer)
                            || AgentRunResult.printsNewCode(in: answer, for: context.stagedProject)
                    else { return }
                    reminders += 1
                    printsPage = reminders > 1
                    // In a clean window: the chat replays earlier answers
                    // without their calls, and the model imitates them.
                    guard
                        let next = openWindow(
                            runtime, turn: turn,
                            note: isUnsaved
                                ? AgentPromptBuilder.nothingSavedNote
                                : AgentPromptBuilder.printedCodeNote,
                            schemaTokens: schemaTokens, printsPage: printsPage)
                    else { return }
                    continuation.yield(.restartText)
                    prompt = next
                    promptImages = images
                    continue
                }
                printsPage = false
                // Matching words is a guess, so it does not get the last round:
                // that one is for what is certainly broken.
                let problems = await check(
                    runtime, request: fixRounds < 2 ? turn.text : nil, into: continuation)
                guard !problems.isEmpty, !Task.isCancelled else { return }
                guard mayGoOn, fixRounds < policy.maxFixRounds,
                    let next = openWindow(
                        runtime, turn: turn, note: AgentPromptBuilder.repairNote(for: problems),
                        schemaTokens: schemaTokens)
                else {
                    if problems.contains(where: \.isBlocking),
                        await works(context.baselineProject, runtime: runtime)
                    {
                        context.markAppAsBroken()
                    }
                    return
                }
                fixRounds += 1
                continuation.yield(.restartText)
                prompt = next
                promptImages = images
            } catch let error as RejectedToolCallError {
                recoveries += 1
                let rejection = Self.rejection(error)
                continuation.yield(
                    .tool(
                        ToolActivity(
                            id: UUID(), name: ToolActivity.rejectedCallName,
                            detail: rejection.toolName ?? "",
                            state: .failed, note: rejection.reason)))
                guard recoveries <= policy.maxRecoveries else {
                    // The finished edits are worth more than the lost call.
                    guard context.result().isEmpty else { return }
                    throw InferenceError.unreadableToolCalls
                }
                let note = AgentPromptBuilder.recoveryPrompt(
                    for: rejection,
                    tools: toolSet.names(for: context.editing))
                // Told once and wrong again: only a clean window helps.
                if recoveries.isMultiple(of: 2),
                    let next = openWindow(
                        runtime, turn: turn, note: note, schemaTokens: schemaTokens)
                {
                    if !answer.isEmpty { continuation.yield(.restartText) }
                    prompt = next
                    promptImages = images
                    continue
                }
                // The session forgets a step that failed. If that was the
                // first one, the request went with it.
                if context.answeredCalls == answeredBefore {
                    prompt = prompt.hasSuffix(note) ? prompt : prompt + "\n\n" + note
                } else {
                    prompt = note
                    promptImages = []
                }
            } catch AgentTurnSignal.restart(let wasStuck) {
                windows += 1
                guard windows <= policy.maxWindows, !Task.isCancelled,
                    let next = openWindow(
                        runtime, turn: turn,
                        note: wasStuck ? AgentPromptBuilder.stuckNote : nil,
                        schemaTokens: schemaTokens)
                else { return }
                if !answer.isEmpty { continuation.yield(.restartText) }
                prompt = next
                promptImages = images
            }
        }
    }

    /// An empty session and the prompt that brings the model up to date: the
    /// request, the files as they are now and what is already done. A model
    /// that sees its own mistakes in the window tends to repeat them.
    private func openWindow(
        _ runtime: AgentRuntimeSession, turn: PromptComposition.Turn, note: String?,
        schemaTokens: Int, printsPage: Bool = false
    ) -> String? {
        guard let container, let settings = sessionSettings else { return nil }
        self.session = makeSession(
            container: container, settings: settings, history: [], variant: loadedVariant,
            additionalContext: loadedVariant?.chatTemplateContext(
                thinking: settings.thinkingEnabled))
        let context = runtime.context
        let prompt = PromptComposition.Turn(
            text: turn.text, attachments: turn.attachments,
            projectContext: runtime.profile.promptBuilder.context(
                for: context.workspace, journal: context.journal,
                earlier: runtime.earlierRequests, request: turn.text,
                note: printsPage ? nil : note, contextTokens: context.contextTokens,
                sampleWords: runtime.sampleWords, printsPage: printsPage)
        ).prompt()
        context.beginWindow(tokens: PromptComposition.estimatedTokens(prompt) + schemaTokens)
        return prompt
    }

    private func forward(
        _ generation: Generation, context: AgentRunContext, filter: inout AgentAnswerFilter,
        into continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) throws {
        switch generation {
        case .reasoning(let chunk):
            continuation.yield(.reasoning(chunk))
        case .chunk(let chunk):
            guard context.hasChanges else {
                continuation.yield(.text(filter.finish() + chunk))
                return
            }
            let (text, isListing) = filter.pass(chunk)
            if !text.isEmpty { continuation.yield(.text(text)) }
            if isListing { throw AgentTurnSignal.answered }
        case .info(let info):
            let report = Self.inferenceInfo(from: info)
                .counting(restored: draft?.checkpoint.restoredTokenCount ?? 0)
            context.recordUsage(
                tokens: report.cachedPromptTokens + report.promptTokens
                    + report.generatedTokens)
            continuation.yield(.info(report))
        default:
            break
        }
    }

    /// The check of the finished work, as a step of its own in the chat. The
    /// app is started only when its code has no mistakes to begin with.
    private func check(
        _ runtime: AgentRuntimeSession, request: String?,
        into continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) async -> [AgentProblem] {
        let step = ToolActivity(
            id: UUID(), name: ToolActivity.projectCheckName, detail: "", state: .running)
        continuation.yield(.tool(step))

        var problems = runtime.context.newProblems()
        if problems.isEmpty, let pageCheck = runtime.profile.pageCheck {
            problems = await pageCheck(runtime.context.stagedProject)
        }
        if problems.isEmpty, let request {
            problems = AgentRequestCheck.problems(
                request: request, project: runtime.context.stagedProject,
                baseline: runtime.context.baselineProject)
        }
        continuation.yield(
            .tool(
                ToolActivity(
                    id: step.id, name: step.name,
                    detail: Set(problems.map(\.path)).sorted().joined(separator: ", "),
                    state: problems.isEmpty ? .finished : .failed,
                    note: problems.isEmpty
                        ? nil : String(localized: "нашлись ошибки: \(problems.count)"))))
        return problems
    }

    /// Whether the project had no problems of its own.
    private func works(_ project: MiniAppProject, runtime: AgentRuntimeSession) async -> Bool {
        guard project.isRunnable,
            AgentCodeCheck.problems(
                in: Dictionary(uniqueKeysWithValues: project.files.map { ($0.path, $0.content) })
            ).isEmpty
        else { return false }
        return await runtime.profile.pageCheck?(project).isEmpty ?? true
    }

    nonisolated private static func rejection(_ error: RejectedToolCallError) -> AgentCallRejection {
        switch error.rejection.reason {
        case .incompleteOutput, .resourceLimitExceeded: .cutOff
        case .undeclaredTool, .missingToolName:
            .unknownTool(error.rejection.toolName.map { ToolSupport.shortened($0, limit: 40) })
        default: .unreadable
        }
    }

    /// Dispatches file tools for a code turn. There is no network loop guard
    /// here: `AgentRunContext` enforces the per-turn budget, and every call is
    /// executed against the staging copy.
    nonisolated private static func agentToolDispatch(
        runtime: AgentRuntimeSession,
        continuation: AsyncThrowingStream<InferenceEvent, Error>.Continuation
    ) -> @concurrent @Sendable (ToolCall) async throws -> String {
        { call in
            let activity = ToolActivity(
                id: UUID(), name: call.function.name,
                detail: AgentFileToolSet.detail(for: call), state: .running)
            let trace = AgentToolTrace.begin(
                name: call.function.name,
                arguments: AgentFileToolSet.traceArguments(for: call))
            continuation.yield(.tool(activity))

            let outcome = await runtime.profile.toolSet.execute(
                call, context: runtime.context)

            continuation.yield(
                .tool(
                    ToolActivity(
                        id: activity.id,
                        name: activity.name,
                        detail: outcome.detailSuffix ?? activity.detail,
                        state: outcome.isError ? .failed : .finished,
                        sources: outcome.sources.isEmpty ? nil : outcome.sources,
                        note: outcome.failure)))
            AgentToolTrace.finish(
                trace, outcome: outcome.isError ? .error : .ok,
                result: outcome.isError ? nil : outcome.text,
                error: outcome.isError ? outcome.text : nil)

            switch runtime.context.finishCall(outcome) {
            case .proceed: break
            case .done: throw AgentTurnSignal.answered
            case .finish: throw AgentTurnSignal.finish
            case .retry: throw AgentTurnSignal.restart(wasStuck: true)
            case .restart: throw AgentTurnSignal.restart(wasStuck: false)
            }

            // A model that knows the end is near wraps up by itself.
            let left = runtime.context.remainingCalls
            return left > 0 && left <= 3
                ? outcome.text + "\n[\(left) tool calls left in this turn]" : outcome.text
        }
    }
}
