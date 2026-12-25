import Foundation
import os

// MARK: - Asking

extension NotebookController {
    func send() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAnswering, let notebook = current else { return }
        guard !readySelectedSources.isEmpty else {
            showNotice(String(localized: "Отметьте хотя бы один готовый источник."))
            return
        }
        draft = ""
        ask(question, in: notebook)
    }

    func ask(_ question: String) {
        guard !isAnswering, let notebook = current else { return }
        ask(question, in: notebook)
    }

    private func ask(_ question: String, in notebook: Notebook) {
        let history = messages
        let user = NotebookMessage(notebookID: notebook.id, role: .user, text: question)
        let assistant = NotebookMessage(
            notebookID: notebook.id, role: .assistant, text: "", modelID: chat.variant.id)
        messages.append(user)
        messages.append(assistant)
        save { try $0.upsert(user) }
        touch()
        start(question: question, notebook: notebook, history: history, assistantID: assistant.id)
    }

    /// Asks the previous question again, replacing its answer.
    func regenerate(_ messageID: UUID) {
        guard !isAnswering, let notebook = current,
            let index = messages.firstIndex(where: { $0.id == messageID }),
            messages[index].role == .assistant,
            let userIndex = messages[..<index].lastIndex(where: { $0.role == .user })
        else { return }
        let question = messages[userIndex].text
        let history = Array(messages[..<userIndex])
        replacedAnswer = messages[index].errorMessage == nil ? messages[index] : nil
        messages[index] = NotebookMessage(
            id: messageID, notebookID: notebook.id, role: .assistant, text: "",
            modelID: chat.variant.id, createdAt: messages[index].createdAt)
        start(question: question, notebook: notebook, history: history, assistantID: messageID)
    }

    func stop() {
        guard answerTask != nil else { return }
        isStopping = true
        answerTask?.cancel()
    }

    func clearConversation() {
        guard let notebookID = currentID, !isAnswering else { return }
        save { try $0.deleteMessages(notebookID: notebookID) }
        messages = []
        Task { await chat.engine.resetGroundedSession() }
    }

    private func start(
        question: String, notebook: Notebook, history: [NotebookMessage], assistantID: UUID
    ) {
        let runID = UUID()
        currentRunID = runID
        isAnswering = true
        isStopping = false
        status = nil
        let sources = sources
        answerTask = Task { [weak self] in
            await self?.answer(
                question: question, notebook: notebook, sources: sources, history: history,
                assistantID: assistantID)
            self?.finish(runID: runID, assistantID: assistantID)
        }
    }

    private func answer(
        question: String, notebook: Notebook, sources: [NotebookSource],
        history: [NotebookMessage], assistantID: UUID
    ) async {
        guard let database, let vectorIndex else { return }

        if !chat.isReady {
            status = String(localized: "Загружаю модель…")
            await chat.load()
            guard chat.isReady, !Task.isCancelled else {
                setError(
                    chat.phase.failureMessage ?? String(localized: "Модель не загружена."),
                    for: assistantID)
                return
            }
        }
        // The chat may still be finishing its own answer.
        while chat.isGenerating, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
        }
        guard !Task.isCancelled else { return }

        let variant = chat.variant
        let engine = chat.engine
        let reranker: (any PassageReranking)? =
            rerankerEnabled && RerankerService.isDownloaded() ? RerankerService.shared : nil
        let answerer = NotebookAnswerer(
            database: database,
            retriever: HybridRetriever(
                database: database, vectorIndex: vectorIndex, embedder: .shared,
                reranker: reranker),
            engine: engine)
        let resident = await Self.extraResidentBytes()

        status = String(localized: "Ищу в источниках…")
        let plan = await answerer.plan(
            question: question, notebook: notebook, sources: sources, messages: history,
            variant: variant, extraResidentBytes: resident
        ) { [weak self] text in
            Task { @MainActor [weak self] in self?.status = text }
        }
        guard !Task.isCancelled else { return }
        update(assistantID) { $0.mode = plan.mode }

        guard let request = plan.request else {
            // Nothing relevant: answer without the model and show the nearest
            // places instead.
            update(assistantID) { message in
                message.text = String(
                    localized: "В выбранных источниках ответа на этот вопрос не нашлось.")
                message.fallbackPassages = CitationVerifier.fallback(from: plan.nearest)
            }
            status = nil
            persist(assistantID)
            return
        }

        status = plan.note ?? statusText(for: plan)
        if plan.note != nil {
            update(assistantID) { $0.reasoning = "" }
        }

        var text = ""
        var reasoning = ""
        var pendingText = ""
        var pendingReasoning = ""
        var lastFlush = ContinuousClock.now
        var info: InferenceInfo?

        func flush() {
            if !pendingText.isEmpty {
                text += pendingText
                pendingText = ""
            }
            if !pendingReasoning.isEmpty {
                reasoning += pendingReasoning
                pendingReasoning = ""
            }
            let split = AnswerCleanup.splitReasoning(text)
            let currentText = split.answer
            let currentReasoning =
                split.reasoning.isEmpty ? reasoning : reasoning + split.reasoning
            update(assistantID) { message in
                message.text = currentText
                message.reasoning = currentReasoning
            }
        }

        do {
            for try await event in engine.stream(grounded: request) {
                if Task.isCancelled { break }
                switch event {
                case .text(let chunk):
                    if status != nil, !chunk.isEmpty { status = nil }
                    pendingText += chunk
                case .reasoning(let chunk):
                    if status != nil { status = String(localized: "Думает…") }
                    pendingReasoning += chunk
                case .info(let value):
                    info = value
                case .tool, .restartText:
                    break
                }
                let interval: Duration =
                    text.count > 4_000 ? .milliseconds(80) : .milliseconds(40)
                if lastFlush.duration(to: .now) >= interval {
                    flush()
                    lastFlush = .now
                }
            }
        } catch is CancellationError {
        } catch {
            setError(error.localizedDescription, for: assistantID)
        }
        flush()
        status = nil

        if let info {
            PrefillSpeedStore.record(info, variantID: variant.id)
            update(assistantID) { $0.tokensPerSecond = info.tokensPerSecond }
        }

        // Verification: markers fixed, missing ones added, weak answers get
        // the passages that actually exist in the sources.
        let answer = AnswerCleanup.splitReasoning(text).answer
        let verified = await Self.verify(answer: answer, plan: plan, answerer: answerer)
        let wasStopped = Task.isCancelled
        // Stopped before the first word: `finish` puts things back, and the
        // stored answer must not be overwritten with an empty one.
        if wasStopped, verified.text.isEmpty { return }
        update(assistantID) { message in
            message.text = verified.text
            message.citations = verified.citations
            // A model that answers with nothing (Spark-1.7B on an absent
            // fact) still gets an honest reply and the nearest passages.
            if verified.text.isEmpty, !wasStopped, message.errorMessage == nil {
                message.text = String(
                    localized: "В выбранных источниках ответа на этот вопрос не нашлось.")
                message.fallbackPassages = CitationVerifier.fallback(from: plan.passages)
                return
            }
            // In full mode every chunk was in the prompt, so "nearest
            // passages" would be arbitrary; elsewhere they are the retrieved ones.
            if verified.needsFallback, plan.mode != .full {
                message.fallbackPassages = CitationVerifier.fallback(from: plan.passages)
            }
        }
        persist(assistantID)
    }

    /// Verification uses Gemma vectors when the encoder is already loaded;
    /// otherwise the lexical check alone.
    @concurrent
    nonisolated private static func verify(
        answer: String, plan: NotebookAnswerPlan, answerer: NotebookAnswerer
    ) async -> VerifiedAnswer {
        let passages = plan.passages
        let sentences = CitationVerifier.split(
            CitationVerifier.cleaned(answer, passages: passages)
        ).map {
            CitationParser.strippingMarkers($0.text)
        }
        var sentenceVectors: [[Float]]?
        var passageVectors: [Int: [Float]] = [:]
        if !sentences.isEmpty, passages.count <= 24,
            let vectors = await NotebookEmbedder.shared.embedForVerification(
                sentences + passages.map(\.text))
        {
            sentenceVectors = Array(vectors.prefix(sentences.count))
            for (passage, vector) in zip(passages, vectors.dropFirst(sentences.count)) {
                passageVectors[passage.number] = vector
            }
        }
        var verified = CitationVerifier.verify(
            answer: answer, passages: passages, sentenceVectors: sentenceVectors,
            passageVectors: passageVectors)
        if plan.readsSummaries {
            verified.citations = answerer.locatingSummaries(verified.citations, in: passages)
        }
        return verified
    }

    private func statusText(for plan: NotebookAnswerPlan) -> String {
        switch plan.mode {
        case .full:
            String(localized: "Читаю источники целиком…")
        case .global:
            String(localized: "Составляю обзор…")
        case .navigation:
            String(localized: "Открываю нужное место…")
        case .retrieval:
            String(localized: "Читаю \(plan.passages.count) фрагм.…")
        case .notFound:
            String(localized: "Ищу в источниках…")
        }
    }

    /// Removes a question that got no answer and puts it back into the field.
    private func takeBack(_ answer: NotebookMessage) {
        save { try $0.deleteMessage(answer.id) }
        guard let question = messages.last, question.role == .user,
            question.notebookID == currentID
        else { return }
        messages.removeLast()
        save { try $0.deleteMessage(question.id) }
        if draft.isEmpty { draft = question.text }
    }

    /// The app was closed while it answered: the question is there and its
    /// answer is not. An empty answer with an error offers to ask again.
    static func withRetry(_ messages: [NotebookMessage]) -> [NotebookMessage] {
        guard let last = messages.last, last.role == .user else { return messages }
        return messages + [
            NotebookMessage(
                notebookID: last.notebookID, role: .assistant, text: "",
                errorMessage: String(localized: "Приложение закрылось раньше, чем пришёл ответ."),
                createdAt: last.createdAt.addingTimeInterval(0.001))
        ]
    }

    private func finish(runID: UUID, assistantID: UUID) {
        guard currentRunID == runID else { return }
        // A stopped answer keeps what was written. Before its first word there
        // is nothing to keep: the old answer comes back, or the question
        // returns to the field. A retry that failed does not cost the old
        // answer either.
        if let index = messages.lastIndex(where: { $0.id == assistantID }),
            messages[index].text.isEmpty, messages[index].fallbackPassages.isEmpty
        {
            let error = messages[index].errorMessage
            if let replacedAnswer, replacedAnswer.id == assistantID {
                messages[index] = replacedAnswer
                persist(assistantID)
                if let error { showNotice(error) }
            } else if error == nil {
                takeBack(messages.remove(at: index))
            }
        }
        replacedAnswer = nil
        isAnswering = false
        isStopping = false
        status = nil
        answerTask = nil
        currentRunID = nil
        refreshEnrichment()
    }

    private func update(_ id: UUID, _ change: (inout NotebookMessage) -> Void) {
        guard let index = messages.lastIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    private func setError(_ message: String, for id: UUID) {
        update(id) { $0.errorMessage = message }
        persist(id)
    }

    private func persist(_ id: UUID) {
        guard let message = messages.last(where: { $0.id == id }) else { return }
        save { try $0.upsert(message) }
    }

    func touch() {
        guard let index = notebooks.firstIndex(where: { $0.id == currentID }) else { return }
        notebooks[index].updatedAt = Date()
        save { try $0.touchNotebook(notebooks[index].id) }
        let notebook = notebooks.remove(at: index)
        notebooks.insert(notebook, at: 0)
    }

    nonisolated private static func extraResidentBytes() async -> Int {
        var bytes = 0
        if await TextEmbeddingService.shared.isLoaded { bytes += 350_000_000 }
        if await RerankerService.shared.isLoaded { bytes += 650_000_000 }
        return bytes
    }
}
