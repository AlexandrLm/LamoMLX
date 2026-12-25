import Foundation
import os

/// Which files of a speech repository the app keeps. The packages publish
/// more than a call uses: the same weights twice, a build for chunks longer
/// than any sentence. Only the needed part is downloaded.
nonisolated enum VoiceAssetFiles {
    /// Whether a path from the listing of the repository belongs to `needed`:
    /// a file of it, something inside its folder or a folder on the way to it.
    static func contains(_ path: String, in needed: Set<String>) -> Bool {
        needed.contains { item in
            path == item || path.hasPrefix(item + "/") || item.hasPrefix(path + "/")
        }
    }

    /// A Core ML bundle that arrived whole. The folder appears with its first
    /// file, so its presence alone says nothing about an interrupted download.
    static func isCompleteBundle(_ bundle: URL, fileManager: FileManager = .default) -> Bool {
        ["model.mil", "coremldata.bin", "weights/weight.bin"].allSatisfy {
            fileManager.fileExists(atPath: bundle.appendingPathComponent($0).path)
        }
    }

    static func isComplete(_ files: Set<String>, in root: URL) -> Bool {
        files.allSatisfy { file in
            let url = root.appendingPathComponent(file)
            return url.pathExtension == "mlmodelc"
                ? isCompleteBundle(url) : FileManager.default.fileExists(atPath: url.path)
        }
    }

    /// Removes what an earlier version of the app downloaded for nothing.
    static func remove(_ files: some Sequence<String>, in root: URL) {
        let manager = FileManager.default
        for file in files {
            let url = root.appendingPathComponent(file)
            guard manager.fileExists(atPath: url.path) else { continue }
            do {
                try manager.removeItem(at: url)
            } catch {
                AppLog.voice.error("Extra voice file stays: \(error, privacy: .public)")
            }
        }
    }
}
