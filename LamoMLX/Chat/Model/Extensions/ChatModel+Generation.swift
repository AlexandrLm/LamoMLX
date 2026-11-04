import Foundation

extension ChatModel {
    func send() {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let images = pendingImages
        guard !prompt.isEmpty || !images.isEmpty,
            !isGenerating, !isBusy, pendingPrompt == nil
        else { return }

        switch phase {
        case .ready:
            draft = ""
            pendingImages = []
            messages.append(ChatMessage(role: .user, text: prompt, images: images))
            persistConversation()
            startGeneration(prompt: prompt, images: images.map(\.data))

        case .idle, .failed:
            // The model starts loading from this message. Keep the prompt in
            // memory and start the answer as soon as the session is ready.
            draft = ""
            pendingPrompt = prompt
            pendingPromptImages = images
            pendingImages = []
            isPreparingModel = true
            Task { await loadAndSendPending() }

        case .downloading, .loading:
            break
        }
    }

    /// Loads (and if necessary downloads) the checkpoint for the first prompt,
    /// then starts generation with that exact message. A failure keeps the
    /// prompt queued so `retry()` can continue where this left off.
    func loadAndSendPending() async {
        await load()
        isPreparingModel = false

        guard isReady, let prompt = pendingPrompt else { return }
        let images = pendingPromptImages
        pendingPrompt = nil
        pendingPromptImages = []
        messages.append(ChatMessage(role: .user, text: prompt, images: images))
        persistConversation()
        startGeneration(prompt: prompt, images: images.map(\.data))
    }

    /// Re-runs the prompt that produced `id` after the model stopped before
    /// writing an answer. The failed assistant bubble is replaced by a fresh one.
    func retry(_ id: UUID) {
        guard isReady, !isGenerating, !isBusy,
            let index = messages.firstIndex(where: { $0.id == id }),
            !messages[index].isStreaming,
            let userIndex = messages[..<index].lastIndex(where: { $0.role == .user })
        else { return }

        let prompt = messages[userIndex].text
        let images = messages[userIndex].images.map(\.data)
        messages.remove(at: index)
        expandedReasoningIDs.remove(id)
        startGeneration(prompt: prompt, images: images)
    }

    func startGeneration(prompt: String, images: [Data]) {
        let runID = UUID()
        currentRunID = runID
        isStopping = false
        lastTurnEnergy = nil
        let energyStart = EnergyProbe.snapshot()

        let assistantID = UUID()
        messages.append(
            ChatMessage(id: assistantID, role: .assistant, text: "", isStreaming: true))
        isGenerating = true

        let engine = self.engine

        generationTask = Task { [weak self] in
            guard let self else { return }

            var tokensPerSecond: Double?
            var wasCancelled = false

            // Coalesce streamed chunks so the observable transcript, and every
            // Markdown view reading it, updates at most every 40 ms.
            let clock = ContinuousClock()
            var pendingReasoning = ""
            var pendingText = ""
            var lastFlush = clock.now

            @MainActor func flush() {
                if !pendingReasoning.isEmpty {
                    self.appendReasoning(pendingReasoning, to: assistantID)
                    pendingReasoning = ""
                }
                if !pendingText.isEmpty {
                    self.append(pendingText, to: assistantID)
                    pendingText = ""
                }
            }

            @MainActor func flushIfNeeded() {
                let now = clock.now
                guard lastFlush.duration(to: now) >= .milliseconds(40) else { return }
                flush()
                lastFlush = now
            }

            do {
                for try await event in engine.stream(prompt: prompt, images: images) {
                    if Task.isCancelled {
                        wasCancelled = true
                        break
                    }
                    switch event {
                    case .reasoning(let chunk):
                        pendingReasoning += chunk
                        flushIfNeeded()
                    case .text(let chunk):
                        pendingText += chunk
                        flushIfNeeded()
                    case .info(let speed):
                        tokensPerSecond = speed
                    case .tool(let activity):
                        self.updateToolActivity(activity, in: assistantID)
                    }
                }
            } catch is CancellationError {
                // The user pressed stop; the partial answer stays in the transcript.
                wasCancelled = true
            } catch {
                // Keep the failure out of the answer text: it must not be
                // persisted or replayed as part of the model's reply.
                self.setErrorMessage(error.localizedDescription, for: assistantID)
            }

            if Task.isCancelled { wasCancelled = true }

            // Publish whatever is buffered, including a cancelled or failed turn.
            flush()

            self.finishStreaming(
                runID: runID,
                assistantID: assistantID,
                cancelled: wasCancelled,
                tokensPerSecond: tokensPerSecond,
                energyStart: energyStart
            )
        }
    }

    /// Asks the running task to stop. State is reset by the task itself once it
    /// has unwound, so the UI never offers Send while the stream is still alive.
    func stop() {
        guard generationTask != nil else { return }
        isStopping = true
        generationTask?.cancel()
    }

    func append(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text += chunk
        scrollTick += 1
    }

    func setErrorMessage(_ message: String, for id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].errorMessage = message
        scrollTick += 1
    }

    func appendReasoning(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].reasoning += chunk
        scrollTick += 1
    }

    func updateToolActivity(_ activity: ToolActivity, in id: UUID) {
        guard let messageIndex = messages.firstIndex(where: { $0.id == id }) else { return }
        if let activityIndex = messages[messageIndex].toolActivities.firstIndex(
            where: { $0.id == activity.id }
        ) {
            messages[messageIndex].toolActivities[activityIndex] = activity
        } else {
            messages[messageIndex].toolActivities.append(activity)
        }
        scrollTick += 1
    }

    func finishStreaming(
        runID: UUID,
        assistantID: UUID,
        cancelled: Bool,
        tokensPerSecond: Double?,
        energyStart: EnergySnapshot
    ) {
        // A stale task must not touch state owned by a newer generation.
        guard currentRunID == runID else { return }

        lastTurnEnergy = EnergyProbe.turnEnergy(since: energyStart)

        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            messages[index].isStreaming = false
            messages[index].tokensPerSecond = tokensPerSecond
            // A turn that produced no visible text (for example, it was stopped
            // immediately) would otherwise leave an empty bubble behind. A turn
            // that only reasoned or ran tools still has something to show.
            if cancelled {
                for activityIndex in messages[index].toolActivities.indices
                where messages[index].toolActivities[activityIndex].state == .running {
                    messages[index].toolActivities[activityIndex] =
                        messages[index].toolActivities[activityIndex].replacing(state: .failed)
                }
            }

            if messages[index].text.isEmpty, messages[index].reasoning.isEmpty,
                messages[index].toolActivities.isEmpty,
                messages[index].errorMessage == nil
            {
                expandedReasoningIDs.remove(assistantID)
                messages.remove(at: index)
            } else if !cancelled, messages[index].errorMessage == nil,
                messages[index].text.isEmpty
            {
                // The stream ended on its own while still thinking: either the
                // max-token budget ran out or the model stopped without answering.
                messages[index].endedWithoutAnswer = true
            }
        }
        persistConversation()

        isGenerating = false
        isStopping = false
        generationTask = nil
        currentRunID = nil
        applySettingsIfNeeded()
    }
}
