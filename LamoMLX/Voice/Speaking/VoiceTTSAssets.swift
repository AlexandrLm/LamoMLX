import FluidAudio
import Foundation

/// Where the Supertonic 3 voice model lives. Application Support rather than
/// Caches: the system may purge Caches, and the model is a ~169 MB download
/// that is kept between calls.
nonisolated enum VoiceTTSAssets {
    /// VectorEstimator build fetched from Hugging Face and run by the
    /// synthesizer. `ane-int6` runs on the Neural Engine and keeps clean
    /// output on 110-character chunks, unlike the smaller int4 build.
    static let vectorVariant = "ane-int6"

    /// Matches `vectorVariant`; the manager and the downloader must agree.
    static let vectorEstimator: Supertonic3VectorEstimator = .aneBucketed(.int6)

    /// FluidAudio has three builds of the estimator, for chunks up to 8.9,
    /// 17.8 and 35.7 seconds. A chunk is at most 110 characters, about nine
    /// seconds at the slowest speed, so the longest build is not downloaded.
    /// The package wants its folder to exist: an empty one takes its place, and
    /// `Supertonic3Manager.speak` splits a chunk that would need it.
    static let longBuild = ModelNames.Supertonic3.vectorEstimatorFile(
        precisionSuffix: "int6", bucket: 512)

    static var neededFiles: Set<String> {
        ModelNames.Supertonic3.requiredFiles(veVariant: vectorVariant).subtracting([longBuild])
    }

    static var repositoryID: String { Repo.supertonic3.rawValue }

    /// Root handed to FluidAudio. The package stores the repository under
    /// `<root>/supertonic-3`.
    static var modelsRoot: URL { VoiceASRAssets.modelsRoot }

    static var repoDirectory: URL {
        modelsRoot.appendingPathComponent(
            Repo.supertonic3.folderName, isDirectory: true)
    }

    /// Approximate download size of the int6 assets plus the F1 voice style.
    static let totalBytes: Int64 = 169_000_000

    static var hasAssets: Bool {
        VoiceAssetFiles.isComplete(
            neededFiles.union([VoicePersona.standard.style.fileName]), in: repoDirectory)
    }

    static func prepareDirectory() throws { try VoiceASRAssets.prepareDirectory() }

    /// Downloads what is missing and leaves the folder as the package wants it.
    static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        let needed = neededFiles
        if !VoiceAssetFiles.isComplete(needed, in: repoDirectory) {
            try await ModelHub.download(
                .supertonic3, subdirectory: "", to: repoDirectory,
                progressHandler: { progress($0.fractionCompleted) },
                shouldSkip: { !VoiceAssetFiles.contains($0, in: needed) })
        }
        try leaveOutLongBuild(in: repoDirectory)
    }

    /// Puts an empty folder where the build for long chunks would be; what an
    /// earlier version downloaded there goes away.
    static func leaveOutLongBuild(in root: URL) throws {
        let folder = root.appendingPathComponent(longBuild, isDirectory: true)
        let manager = FileManager.default
        if let contents = try? manager.contentsOfDirectory(atPath: folder.path), !contents.isEmpty {
            VoiceAssetFiles.remove([longBuild], in: root)
        }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    }
}

nonisolated extension Supertonic3Manager {
    /// Speaks a text with the builds the app keeps. A chunk longer than they
    /// can hold, such as a long row of initials, is spoken in shorter ones.
    func speak(
        _ text: String, language: String, style: Supertonic3VoiceStyle,
        speed: Float = Supertonic3Constants.defaultSpeed, maxChunkLength: Int? = nil
    ) async throws -> [Float] {
        do {
            return try await synthesize(
                text: text, language: language, style: style, speed: speed,
                maxChunkLength: maxChunkLength
            ).samples
        } catch Supertonic3Error.corruptedModel(VoiceTTSAssets.longBuild, _)
            where maxChunkLength == nil
        {
            return try await speak(
                text, language: language, style: style, speed: speed, maxChunkLength: 40)
        }
    }
}
