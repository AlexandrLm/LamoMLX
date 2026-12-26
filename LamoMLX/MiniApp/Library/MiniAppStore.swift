import Foundation
import os

/// Mini apps on disk: a folder per app with the app itself and, apart from it,
/// what the person entered. A new version of the app never touches the data.
nonisolated final class MiniAppStore: Sendable {
    private let directory: URL
    /// Writes keep their order, and nobody waits for them.
    private let queue = DispatchQueue(label: "mini-app-store", qos: .utility)

    init(directory: URL) {
        self.directory = directory
    }

    static var standard: MiniAppStore {
        MiniAppStore(
            directory: URL.applicationSupportDirectory
                .appending(path: "LamoMLX/MiniApps", directoryHint: .isDirectory))
    }

    // MARK: - Reading

    func apps() -> [MiniApp] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return [] }
        do {
            return try manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
            ).compactMap { folder in
                do {
                    let data = try Data(contentsOf: folder.appending(path: "app.json"))
                    return try JSONDecoder().decode(MiniApp.self, from: data)
                } catch {
                    // The folder stays: the data in it may still be of use.
                    AppLog.history.error(
                        "A mini app cannot be read: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
        } catch {
            AppLog.history.error(
                "Mini apps cannot be listed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// What the app has kept in its `localStorage`.
    func values(of id: UUID) -> [String: String] {
        queue.sync {
            let file = folder(id).appending(path: "data.json")
            guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
            do {
                return try JSONDecoder().decode(
                    [String: String].self, from: Data(contentsOf: file))
            } catch {
                AppLog.history.error(
                    "Data of a mini app cannot be read: \(error.localizedDescription, privacy: .public)")
                return [:]
            }
        }
    }

    // MARK: - Writing

    func save(_ app: MiniApp) { write(app, to: "app.json", of: app.id) }

    func save(_ values: [String: String], of id: UUID) { write(values, to: "data.json", of: id) }

    func delete(_ id: UUID) {
        let folder = folder(id)
        queue.async {
            do {
                guard FileManager.default.fileExists(atPath: folder.path) else { return }
                try FileManager.default.removeItem(at: folder)
            } catch {
                AppLog.history.error(
                    "A mini app was not deleted: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Returns when everything asked for so far is on disk.
    func flush() { queue.sync {} }

    private func write(_ value: some Encodable & Sendable, to name: String, of id: UUID) {
        let folder = folder(id)
        queue.async {
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try JSONEncoder().encode(value)
                    .write(to: folder.appending(path: name), options: .atomic)
            } catch {
                AppLog.history.error(
                    "A mini app was not saved: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func folder(_ id: UUID) -> URL {
        directory.appending(path: id.uuidString, directoryHint: .isDirectory)
    }
}
