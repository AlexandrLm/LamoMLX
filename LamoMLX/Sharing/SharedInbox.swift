import Foundation
import os

/// Where the share extension leaves things for the app. This folder is
/// compiled into both, so it depends on nothing else.
///
/// The extension only copies: it has neither the memory nor the time to read
/// a document. The app imports the inbox when it becomes active.
nonisolated struct SharedInbox: Sendable {
    /// One press of "Add" in the share sheet.
    struct Delivery: Codable, Sendable, Equatable {
        var id = UUID()
        var date = Date()
        /// Nil: a new notebook named after the first thing in it.
        var notebookID: UUID?
        var title: String
        /// File names inside the delivery's folder.
        var files: [String] = []
        var links: [String] = []
        var texts: [String] = []

        var isEmpty: Bool { files.isEmpty && links.isEmpty && texts.isEmpty }
    }

    /// What the share sheet offers to choose from.
    struct NotebookName: Codable, Sendable, Equatable, Identifiable {
        var id: UUID
        var title: String
    }

    private static let log = Logger(subsystem: "com.personalteam.LamoMLX", category: "sharing")
    static let groupID = "group.com.personalteam.LamoMLX"

    let root: URL

    init(root: URL) {
        self.root = root
    }

    /// Nil when the build has no app group.
    static var shared: SharedInbox? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
            .map { SharedInbox(root: $0.appendingPathComponent("Share", isDirectory: true)) }
    }

    private var inbox: URL { root.appendingPathComponent("Inbox", isDirectory: true) }
    private var notebooksFile: URL { root.appendingPathComponent("notebooks.json") }
    private static let manifest = "delivery.json"

    // MARK: - Extension

    func notebooks() -> [NotebookName] {
        (try? Data(contentsOf: notebooksFile))
            .flatMap { try? JSONDecoder().decode([NotebookName].self, from: $0) } ?? []
    }

    /// A folder to copy files into before `send`.
    func prepareFolder(for delivery: UUID) throws -> URL {
        let folder = folder(delivery)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The manifest is written last: a folder without it is unfinished.
    func send(_ delivery: Delivery) throws {
        let folder = try prepareFolder(for: delivery.id)
        try JSONEncoder().encode(delivery).write(
            to: folder.appendingPathComponent(Self.manifest), options: .atomic)
    }

    /// A name that is free in the folder: two photos are often "image.jpg".
    static func freeName(_ name: String, in folder: URL) -> String {
        let clean = (name as NSString).lastPathComponent
        let base = clean.isEmpty || clean == Self.manifest ? "file" : clean
        let stem = (base as NSString).deletingPathExtension
        let ext = (base as NSString).pathExtension
        var candidate = base
        var number = 2
        while FileManager.default.fileExists(
            atPath: folder.appendingPathComponent(candidate).path)
        {
            candidate = "\(stem) \(number)" + (ext.isEmpty ? "" : "." + ext)
            number += 1
        }
        return candidate
    }

    // MARK: - App

    func publish(_ notebooks: [NotebookName]) {
        guard notebooks != self.notebooks() else { return }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(notebooks).write(to: notebooksFile, options: .atomic)
        } catch {
            Self.log.error("Notebook list not shared: \(error, privacy: .public)")
        }
    }

    /// Finished deliveries, oldest first.
    func deliveries() -> [Delivery] {
        let folders =
            (try? FileManager.default.contentsOfDirectory(
                at: inbox, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            (try? Data(contentsOf: folder.appendingPathComponent(Self.manifest)))
                .flatMap { try? JSONDecoder().decode(Delivery.self, from: $0) }
        }
        .sorted { $0.date < $1.date }
    }

    /// Existing files of a delivery. Names come from another process, so
    /// only the last component counts.
    func files(of delivery: Delivery) -> [URL] {
        delivery.files.map {
            folder(delivery.id).appendingPathComponent(($0 as NSString).lastPathComponent)
        }
        .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func remove(_ delivery: Delivery) {
        try? FileManager.default.removeItem(at: folder(delivery.id))
    }

    /// Deletes folders whose sheet was closed halfway through copying.
    func removeAbandoned(olderThan age: TimeInterval = 24 * 3600) {
        let folders =
            (try? FileManager.default.contentsOfDirectory(
                at: inbox, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders
        where !FileManager.default.fileExists(
            atPath: folder.appendingPathComponent(Self.manifest).path)
        {
            let changed =
                (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(changed) > age {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    private func folder(_ id: UUID) -> URL {
        inbox.appendingPathComponent(id.uuidString, isDirectory: true)
    }
}
