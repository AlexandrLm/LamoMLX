import Foundation
import os

/// Where the Hugging Face cache lives inside the app's container.
///
/// The library default is `Library/Caches`, which the system empties when the
/// device runs low on space: a downloaded model would disappear on its own.
/// Models live in Application Support instead, outside of backups.
nonisolated enum ModelCacheLocation {
    private static let variable = "HF_HUB_CACHE"

    /// Must run before the first use of `HubCache.default`, which reads the
    /// environment once. `migrates` is false for tests and diagnostics: they
    /// may use the user's models but not move them.
    static func prepare(migrates: Bool) {
        let environment = ProcessInfo.processInfo.environment
        guard environment[variable] == nil, environment["HF_HOME"] == nil, isContained else {
            return
        }
        let manager = FileManager.default
        guard
            let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
            let caches = manager.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return }
        let old = caches.appendingPathComponent("huggingface/hub", isDirectory: true)
        let new = support.appendingPathComponent("LamoMLX/Models/hub", isDirectory: true)

        if !manager.fileExists(atPath: new.path) {
            guard migrates else { return }
            do {
                try move(from: old, to: new)
            } catch {
                // The old place still works; try again on the next launch.
                AppLog.downloads.error("Models were not moved: \(error, privacy: .public)")
                return
            }
        }
        setenv(variable, new.path, 1)
    }

    /// Moves the cache in one rename, so a crash leaves it in one place or
    /// the other. Snapshot links are relative and survive the move.
    static func move(from old: URL, to new: URL) throws {
        let manager = FileManager.default
        let parent = new.deletingLastPathComponent()
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = parent
        try folder.setResourceValues(values)

        if manager.fileExists(atPath: old.path) {
            try manager.moveItem(at: old, to: new)
        } else {
            try manager.createDirectory(at: new, withIntermediateDirectories: true)
        }
    }

    /// False for a macOS build without the sandbox, which shares the cache of
    /// the Python tools in the home folder.
    private static var isContained: Bool {
        #if os(iOS)
            true
        #else
            ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
        #endif
    }
}
