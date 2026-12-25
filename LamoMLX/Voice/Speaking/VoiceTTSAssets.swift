import FluidAudio
import Foundation

/// Where the Supertonic 3 voice model lives. Application Support rather than
/// Caches: the system may purge Caches, and the model is a ~217 MB download
/// that is kept between calls.
nonisolated enum VoiceTTSAssets {
    /// VectorEstimator build fetched from Hugging Face and run by the
    /// synthesizer. `ane-int6` runs on the Neural Engine and keeps clean
    /// output on 110-character chunks, unlike the smaller int4 build.
    static let vectorVariant = "ane-int6"

    /// Matches `vectorVariant`; the manager and the downloader must agree.
    static let vectorEstimator: Supertonic3VectorEstimator = .aneBucketed(.int6)

    static var repositoryID: String { Repo.supertonic3.rawValue }

    /// Root handed to FluidAudio. The package stores the repository under
    /// `<root>/supertonic-3`.
    static var modelsRoot: URL {
        #if DEBUG
            // Smoke tests of a copy without the sandbox keep it elsewhere.
            if let path = ProcessInfo.processInfo.environment["LAMOMLX_VOICE_DIR"] {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        #endif
        let base =
            FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LamoMLX/Voice", isDirectory: true)
    }

    static var repoDirectory: URL {
        modelsRoot.appendingPathComponent(
            Repo.supertonic3.folderName, isDirectory: true)
    }

    /// Approximate download size of the int6 assets plus the F1 voice style.
    static let totalBytes: Int64 = 217_000_000

    static var hasAssets: Bool {
        var files = ModelNames.Supertonic3.requiredFiles(veVariant: vectorVariant)
        files.insert(VoicePersona.standard.style.fileName)
        let root = repoDirectory
        return files.allSatisfy { file in
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(file).path)
        }
    }

    /// Creates the folder and excludes the weights from iCloud backups: the
    /// files can be downloaded again.
    static func prepareDirectory() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: modelsRoot, withIntermediateDirectories: true)
        var url = modelsRoot
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
