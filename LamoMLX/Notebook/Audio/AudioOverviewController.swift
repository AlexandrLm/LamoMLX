import Foundation
import Observation
import os

/// The audio overview of the open notebook: writing, recording, playing.
/// One overview is made at a time; it goes on when another notebook opens.
@MainActor
@Observable
final class AudioOverviewController {
    enum Stage: Equatable {
        case voice(Double?)
        case model
        case writing(done: Int, total: Int)
        case recording(Double)
    }

    struct Failure: Equatable {
        var notebookID: UUID
        var message: String
    }

    /// Of the open notebook.
    private(set) var overview: AudioOverview?
    private(set) var stage: Stage?
    private(set) var workingNotebookID: UUID?
    private(set) var failure: Failure?
    let player = AudioOverviewPlayer()

    /// A call uses the same model, voice and speaker.
    @ObservationIgnored var isCallActive: () -> Bool = { false }

    @ObservationIgnored private let chat: ChatModel
    @ObservationIgnored private let database: NotebookDatabase?
    @ObservationIgnored private var notebook: Notebook?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var levelsTask: Task<Void, Never>?

    init(chat: ChatModel, database: NotebookDatabase?) {
        self.chat = chat
        self.database = database
    }

    var isWorking: Bool { workingNotebookID != nil }

    var audioURL: URL? {
        guard overview != nil, let database, let notebook else { return nil }
        return AudioOverviewStore(database: database, notebookID: notebook.id).audioURL
    }

    // MARK: - Notebook

    func open(_ notebook: Notebook?) {
        guard notebook?.id != self.notebook?.id else { return }
        player.close()
        levelsTask?.cancel()
        self.notebook = notebook
        overview = nil
        reload()
    }

    private func reload() {
        guard let database, let notebook else { return }
        let store = AudioOverviewStore(database: database, notebookID: notebook.id)
        do {
            guard let saved = try store.load() else { return }
            try player.open(store.audioURL, title: notebook.title)
            overview = saved
            if saved.levels == nil { measureLevels(of: saved, in: store) }
        } catch {
            AppLog.notebook.error("Audio overview was not opened: \(error, privacy: .public)")
            failure = Failure(notebookID: notebook.id, message: error.localizedDescription)
        }
    }

    /// Once per recording: the picture is kept with the transcript.
    private func measureLevels(of overview: AudioOverview, in store: AudioOverviewStore) {
        levelsTask?.cancel()
        levelsTask = Task { [weak self] in
            do {
                let levels = try await AudioLevels.read(store.audioURL)
                guard let self, !Task.isCancelled, self.overview == overview else { return }
                var measured = overview
                measured.levels = levels
                self.overview = measured
                try store.update(measured)
            } catch is CancellationError {
            } catch {
                AppLog.notebook.error("Audio levels: \(error, privacy: .public)")
            }
        }
    }

    func delete() {
        guard let database, let notebook else { return }
        levelsTask?.cancel()
        player.close()
        overview = nil
        do {
            try AudioOverviewStore(database: database, notebookID: notebook.id).delete()
        } catch {
            failure = Failure(notebookID: notebook.id, message: error.localizedDescription)
        }
    }

    /// The notebook is being deleted together with its folder.
    func forget(_ notebookID: UUID) {
        if workingNotebookID == notebookID { cancel() }
        if notebook?.id == notebookID { open(nil) }
    }

    // MARK: - Making

    func make(from sources: [NotebookSource]) {
        guard let notebook, task == nil else { return }
        failure = nil
        player.pause()
        workingNotebookID = notebook.id
        keepScreenOn(true)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.run(notebook: notebook, sources: sources)
                if self.notebook?.id == notebook.id { self.reload() }
            } catch {
                if !Task.isCancelled {
                    AppLog.notebook.error("Audio overview failed: \(error, privacy: .public)")
                    self.failure = Failure(
                        notebookID: notebook.id, message: error.localizedDescription)
                }
            }
            self.stage = nil
            self.workingNotebookID = nil
            self.task = nil
            self.keepScreenOn(false)
        }
    }

    func cancel() { task?.cancel() }

    /// The call takes the model and the speaker.
    func callStarted() {
        cancel()
        player.pause()
    }

    private func run(notebook: Notebook, sources: [NotebookSource]) async throws {
        guard let database else { return }
        if isCallActive() { throw AudioOverviewError.callActive }

        let materials = try await Self.materials(sources, database: database)
        let chapters = AudioOverviewWriter.chapters(materials)
        guard !chapters.isEmpty else { throw AudioOverviewError.noText }
        let language = AudioOverviewWriter.language(of: materials)

        // The voice first: without it the script would be written for nothing.
        stage = .voice(nil)
        if !VoiceTTSAssets.hasAssets {
            let decision = await DownloadConsent.shared.ask(
                title: VoiceModel.synthesis.title, bytes: VoiceModel.synthesis.approximateBytes,
                canWait: false)
            try Task.checkCancellation()
            guard decision == .now else { throw AudioOverviewError.downloadDeclined }
        }
        let narrator = try await SupertonicNarrator(language: language) { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, case .voice = self.stage else { return }
                self.stage = .voice(fraction)
            }
        }

        if !chat.isReady {
            stage = .model
            await chat.load()
            try Task.checkCancellation()
            guard chat.isReady else {
                throw AudioOverviewError.modelNotReady(chat.phase.failureMessage)
            }
        }

        stage = .writing(done: 0, total: chapters.count)
        let modelID = chat.variant.id
        let lines = try await AudioOverviewWriter(engine: chat.engine).script(
            title: notebook.title, chapters: chapters, language: language
        ) { [weak self] done in
            await self?.advance(to: .writing(done: done, total: chapters.count))
        }

        stage = .recording(0)
        let recording = FileManager.default.temporaryDirectory
            .appendingPathComponent("overview-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: recording) }
        let result = try await AudioOverviewRecorder(narrator: narrator).record(
            lines, to: recording
        ) { [weak self] fraction in
            await self?.advance(to: .recording(fraction))
        }
        try Task.checkCancellation()

        // The old recording is open in the player until now.
        if self.notebook?.id == notebook.id {
            player.close()
            overview = nil
        }
        try AudioOverviewStore(database: database, notebookID: notebook.id).save(
            AudioOverview(
                language: language, modelID: modelID, sourceIDs: chapters.map(\.sourceID).uniqued(),
                lines: result.lines, duration: result.duration),
            recording: recording)
    }

    private func advance(to stage: Stage) {
        guard isWorking, !(task?.isCancelled ?? true) else { return }
        self.stage = stage
    }

    @concurrent
    nonisolated static func materials(
        _ sources: [NotebookSource], database: NotebookDatabase
    ) async throws -> [AudioOverviewWriter.Material] {
        try sources.map { source in
            AudioOverviewWriter.Material(
                source: source, sections: try database.fetchSections(sourceID: source.id),
                blocks: try database.fetchBlocks(sourceID: source.id))
        }
    }

    private func keepScreenOn(_ value: Bool) {
        ScreenAwake.set(value, for: .audioOverview)
    }
}

extension Array where Element: Hashable {
    nonisolated fileprivate func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
