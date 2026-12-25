import Foundation
import os

/// Writes answers and speaks them sentence by sentence.
extension VoiceCallController {
    func request(for prompt: String, history: [ConversationTurn]) -> VoiceRequest {
        VoiceRequest(
            instructions: instructions,
            history: history,
            prompt: prompt,
            sampling: chat.variant.recommendedSampling,
            maxTokens: VoicePrompt.maxTokens,
            contextTokens: VoicePrompt.contextTokens,
            thinking: false,
            toolsEnabled: toolsEnabled)
    }

    /// Prepares the answer to a phrase that may not be over.
    func writeDraft(for phrase: String) {
        guard draft?.user != phrase else { return }
        cancelAnswer()
        speaker.begin(isHeld: true)
        fillerCount = 0
        let turn = VoiceTurn(user: phrase)
        draft = turn
        let token = callToken
        answerTask = Task { [weak self] in
            await self?.write(turn.id, token: token)
        }
    }

    func dropDraft() {
        guard draft != nil else { return }
        cancelAnswer()
    }

    /// The phrase is over: its answer may be seen and heard.
    func ask(_ phrase: String) {
        phrasePrefix = ""
        partialUserText = ""
        writeDraft(for: phrase)
        guard let turn = draft else { return }
        draft = nil
        turns.append(turn)
        phase = .thinking
        updateHearing()
        speaker.releaseAnswer()
    }

    func cancelAnswer() {
        draft = nil
        isAnswerSuspended = false
        lineOnHold = nil
        answerTask?.cancel()
        answerTask = nil
        speaker.stop()
    }

    func lineStarted(_ number: Int) {
        guard isCallActive, draft == nil, !turns.isEmpty, answerTask != nil else { return }
        // Speech was paused before the line began: nobody hears it yet.
        guard !isAnswerSuspended else {
            lineOnHold = number
            return
        }
        let index = turns.count - 1
        turns[index].heardCount = max(0, min(number + 1 - fillerCount, turns[index].lines.count))
        phase = .speaking
        updateHearing()
    }

    // MARK: - Writing

    private func edit(_ id: UUID, _ change: (inout VoiceTurn) -> Void) {
        if draft?.id == id {
            if var turn = draft {
                change(&turn)
                draft = turn
            }
        } else if let index = turns.lastIndex(where: { $0.id == id }) {
            change(&turns[index])
        }
    }

    private func turn(_ id: UUID) -> VoiceTurn? {
        draft?.id == id ? draft : turns.last { $0.id == id }
    }

    private func isWriting(_ token: UUID) -> Bool { isCurrent(token) && !Task.isCancelled }

    private func write(_ id: UUID, token: UUID) async {
        guard let prompt = turn(id)?.user else { return }
        historyStart = VoicePrompt.historyStart(from: historyStart, count: turns.count)
        let history = VoicePrompt.history(
            from: turns.dropFirst(historyStart).map { (user: $0.user, assistant: $0.answer) })

        var raw = ""
        var speech = SpokenAnswer()
        var isCutOff = false
        do {
            for try await event in chat.engine.stream(voice: request(for: prompt, history: history)) {
                guard isWriting(token) else { return }
                switch event {
                case .text(let chunk):
                    raw += chunk
                    if speech.add(chunk, answerSoFar: raw) { restartSpeech(id) }
                    say(speech.takeSentences(), in: id)
                    let tail = VoiceSpeechText.clean(speech.pending)
                    edit(id) { $0.tail = tail }
                case .tool(let activity):
                    show(activity, in: id)
                case .info(let info):
                    isCutOff = info.stopReason == .length
                default:
                    break
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard isWriting(token) else { return }
            writingFailed(error)
            return
        }
        guard isWriting(token), let written = turn(id) else { return }
        failuresInRow = 0

        speech.finish()
        // Reasoning that swallowed the whole answer is better than silence.
        var rest = speech.takeSentences()
        if rest.isEmpty, written.lines.isEmpty {
            let split = AnswerCleanup.splitReasoning(raw)
            rest = [VoiceSpeechText.clean(split.answer.isEmpty ? split.reasoning : split.answer)]
                .filter { !$0.isEmpty }
        }
        // Out of tokens in the middle of a sentence: end on the last whole one.
        if isCutOff, !written.lines.isEmpty { rest = [] }
        edit(id) { $0.tail = "" }
        say(rest, in: id)
        speaker.finish { [weak self] in self?.answerFinished(id, token: token) }
    }

    private func say(_ sentences: [String], in id: UUID) {
        for sentence in sentences {
            edit(id) { $0.lines.append(sentence) }
            speaker.enqueue(sentence, language: recognizer.languageTag)
        }
    }

    /// What was said so far turned out to be reasoning.
    private func restartSpeech(_ id: UUID) {
        fillerCount = 0
        edit(id) {
            $0.lines = []
            $0.heardCount = 0
        }
        speaker.begin(isHeld: draft?.id == id)
    }

    /// A search takes seconds: say so instead of falling silent.
    private func show(_ activity: ToolActivity, in id: UUID) {
        edit(id) { turn in
            if let index = turn.activities.firstIndex(where: { $0.id == activity.id }) {
                turn.activities[index] = activity
            } else {
                turn.activities.append(activity)
            }
        }
        guard activity.state == .running, fillerCount == 0, turn(id)?.lines.isEmpty == true,
            let filler = VoicePrompt.filler(for: activity.name, language: recognizer.languageTag)
        else { return }
        fillerCount = 1
        speaker.enqueue(filler, language: recognizer.languageTag)
    }

    /// One failed answer is not the end of a call; two in a row are.
    private func writingFailed(_ error: Error) {
        AppLog.voice.error("Answer failed: \(error, privacy: .public)")
        failuresInRow += 1
        let wasDraft = draft != nil
        cancelAnswer()
        if failuresInRow > 1 {
            fail(error)
            return
        }
        guard !wasDraft else { return }
        if turns.last?.lines.isEmpty == true { turns.removeLast() }
        voiceNotice = String(localized: "Не получилось ответить. Повторите, пожалуйста.")
        phase = .listening
        updateHearing()
    }

    private func answerFinished(_ id: UUID, token: UUID) {
        guard isCurrent(token), turns.last?.id == id else { return }
        answerTask = nil
        // Nothing to say: drop the empty exchange and keep listening.
        if turns.last?.lines.isEmpty == true { turns.removeLast() }
        if isAnswerSuspended {
            isAnswerSuspended = false
        } else {
            phase = .listening
        }
        updateHearing()
    }
}
