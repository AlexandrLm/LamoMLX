import Foundation

/// A spoken summary of a notebook: two voices, a host who asks and a narrator
/// who answers, recorded to a file together with its transcript.
nonisolated struct AudioOverview: Codable, Equatable, Sendable {
    nonisolated enum Speaker: String, Codable, Sendable {
        case host
        case narrator
    }

    nonisolated struct Line: Codable, Equatable, Identifiable, Sendable {
        var id: Int
        var speaker: Speaker
        var text: String
        /// Seconds from the beginning of the recording.
        var start: Double = 0
        var end: Double = 0
    }

    var language: String
    var modelID: String
    var createdAt = Date()
    var sourceIDs: [UUID]
    var lines: [Line]
    var duration: Double = 0
    /// Loudness for the picture of the recording; `nil` until it is measured.
    var levels: [Float]?

    /// The line being spoken at `time`; pauses belong to the line before them.
    func line(at time: Double) -> Line? {
        lines.last { $0.start <= time } ?? lines.first
    }
}

/// The recording and its transcript inside the notebook's folder, so deleting
/// the notebook removes them too.
nonisolated struct AudioOverviewStore: Sendable {
    let folder: URL

    init(folder: URL) {
        self.folder = folder
    }

    init(database: NotebookDatabase, notebookID: UUID) {
        folder = database.sourcesDirectory(for: notebookID)
            .deletingLastPathComponent()
            .appendingPathComponent("audio", isDirectory: true)
    }

    var audioURL: URL { folder.appendingPathComponent("overview.m4a") }
    private var transcriptURL: URL { folder.appendingPathComponent("overview.json") }

    func load() throws -> AudioOverview? {
        let manager = FileManager.default
        guard manager.fileExists(atPath: transcriptURL.path),
            manager.fileExists(atPath: audioURL.path)
        else { return nil }
        return try JSONDecoder().decode(AudioOverview.self, from: Data(contentsOf: transcriptURL))
    }

    /// Replaces the previous overview only when the new one is complete.
    func save(_ overview: AudioOverview, recording: URL) throws {
        let manager = FileManager.default
        let transcript = try JSONEncoder().encode(overview)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if manager.fileExists(atPath: audioURL.path) {
            _ = try manager.replaceItemAt(audioURL, withItemAt: recording)
        } else {
            try manager.moveItem(at: recording, to: audioURL)
        }
        try transcript.write(to: transcriptURL, options: .atomic)
    }

    /// Saves what was learned about the recording later.
    func update(_ overview: AudioOverview) throws {
        try JSONEncoder().encode(overview).write(to: transcriptURL, options: .atomic)
    }

    func delete() throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }
}
