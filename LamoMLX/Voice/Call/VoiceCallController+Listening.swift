import Foundation

/// Turns what is heard into questions.
///
/// A short pause already starts the answer, silently. If the caller goes on,
/// it is thrown away; if the pause turns out to be the end, the answer is
/// ready. Speech over an answer only pauses it until it is clear what was
/// said: after "угу" the answer goes on from the same word.
extension VoiceCallController {
    /// Whether the model's own voice can be told from the caller's.
    var hearsOverPlayback: Bool {
        preferences.interruptsByVoice && audio.echoCancellationEnabled && speaker.notice == nil
    }

    func updateHearing() {
        listener.isOverPlayback = phase == .speaking
        listener.isDeaf = isMuted || (phase == .speaking && !hearsOverPlayback)
        // Nobody will report that the sound was a false alarm.
        if listener.isDeaf { audio.duckPlayback(false) }
    }

    func handle(_ event: VoiceListener.Event) {
        guard isCallActive else { return }
        switch event {
        case .sound:
            if phase == .speaking { audio.duckPlayback(true) }
        case .falseAlarm:
            audio.duckPlayback(false)
        case .started:
            voiceNotice = speaker.notice
            if canInterrupt { suspendAnswer() }
        case .partial(let text):
            guard phase == .listening else { return }
            partialUserText = wholePhrase(text)
        case .paused(let text):
            phrasePaused(text)
        case .resumed:
            dropDraft()
        case .ended(let text):
            phraseEnded(text)
        case .failed(let message):
            fail(VoiceCallError.speech(message))
        }
    }

    private func wholePhrase(_ text: String) -> String {
        VoiceTranscript.join([phrasePrefix, text])
    }

    private func phrasePaused(_ text: String) {
        guard phase == .listening, !text.isEmpty else { return }
        if isAnswerSuspended {
            // Not the business of the screen until it is a question.
            guard VoiceInterruption.classify(text) == .question else { return }
            dropSuspendedAnswer()
        }
        let phrase = wholePhrase(text)
        partialUserText = phrase
        writeDraft(for: phrase)
    }

    private func phraseEnded(_ text: String) {
        guard phase == .listening else { return }
        if isAnswerSuspended {
            partialUserText = ""
            switch VoiceInterruption.classify(text) {
            case .nod: resumeAnswer()
            case .stop: interrupt()
            case .question:
                dropSuspendedAnswer()
                ask(wholePhrase(text))
            }
            return
        }
        partialUserText = ""
        let phrase = wholePhrase(text)
        phrasePrefix = ""
        if text.isEmpty, phrase.isEmpty {
            dropDraft()
        } else {
            ask(phrase)
        }
    }

    // MARK: - Speech over an answer

    private func suspendAnswer() {
        isAnswerSuspended = true
        phaseBeforeSuspension = phase
        speaker.pause()
        partialUserText = ""
        phase = .listening
        updateHearing()
    }

    func resumeAnswer() {
        isAnswerSuspended = false
        phase = phaseBeforeSuspension
        audio.duckPlayback(false)
        speaker.resume()
        updateHearing()
        if let line = lineOnHold {
            lineOnHold = nil
            lineStarted(line)
        }
    }

    /// The caller asked something else. A phrase whose answer was not heard
    /// yet was not over: the new words continue it.
    private func dropSuspendedAnswer() {
        let last = turns.last
        cancelAnswer()
        guard let last, turns.last?.id == last.id else { return }
        if last.heardCount == 0 {
            phrasePrefix = last.user
            turns.removeLast()
        } else {
            turns[turns.count - 1].isInterrupted = !last.unheard.isEmpty
        }
    }

    /// Stops the model's answer; the caller has the word.
    func interrupt() {
        guard isCallActive, canInterrupt || isAnswerSuspended else { return }
        cancelAnswer()
        if let last = turns.last {
            if last.heardCount == 0, last.lines.isEmpty {
                turns.removeLast()
            } else {
                turns[turns.count - 1].isInterrupted = !last.unheard.isEmpty
            }
        }
        partialUserText = ""
        phase = .listening
        updateHearing()
    }
}
