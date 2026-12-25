import FluidAudio
import Foundation

/// Where the Nemotron 3.5 ASR model lives and which files make it complete.
nonisolated enum VoiceASRAssets {
    /// Full-vocabulary multilingual tier. 2240 ms gives the best accuracy and
    /// speed for Russian and the other non-Latin languages.
    static let languageDirectory = "multilingual"
    static let chunkMs = 2_240

    static var repositoryID: String { Repo.nemotronMultilingual.rawValue }

    /// `decoder_joint` holds the weights of these two once more and is the one
    /// FluidAudio runs; it calls the separate pair optional.
    static let unusedFiles = ["decoder.mlmodelc", "joint.mlmodelc"]

    /// Root of both speech models.
    static var modelsRoot: URL {
        #if DEBUG
            // Smoke tests keep their own copy of the models elsewhere.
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
            Repo.nemotronMultilingual.folderName, isDirectory: true)
    }

    /// Silero VAD, removed together with the recognition model.
    static var activityDirectory: URL {
        repoDirectory.appendingPathComponent("vad", isDirectory: true)
    }

    static var variantDirectory: URL {
        repoDirectory
            .appendingPathComponent(languageDirectory, isDirectory: true)
            .appendingPathComponent("\(chunkMs)ms", isDirectory: true)
    }

    /// Approximate download size: `decoder_joint`, the preprocessor and the
    /// encoder-v2 bundle.
    static let totalBytes: Int64 = 617_000_000
    /// The encoder is almost all of it.
    private static let encoderShare = 0.92

    static var hasAssets: Bool {
        let root = variantDirectory
        let manager = FileManager.default
        func exists(_ name: String) -> Bool {
            manager.fileExists(atPath: root.appendingPathComponent(name).path)
        }
        func isComplete(_ bundle: String) -> Bool {
            VoiceAssetFiles.isCompleteBundle(root.appendingPathComponent(bundle))
        }
        return exists(ModelNames.NemotronMultilingualStreaming.metadata)
            && exists(ModelNames.NemotronMultilingualStreaming.tokenizer)
            && isComplete(ModelNames.NemotronMultilingualStreaming.preprocessorFile)
            && isComplete(decoderFile)
            && (isComplete(ModelNames.NemotronMultilingualStreaming.encoderV2File)
                || isComplete(ModelNames.NemotronMultilingualStreaming.encoderFile))
    }

    private static let decoderFile = "decoder_joint.mlmodelc"

    /// Downloads what is missing and returns the folder to load. Both steps
    /// continue where an interrupted download stopped.
    static func download(progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if !hasAssets {
            let tier = "\(languageDirectory)/\(chunkMs)ms"
            try await ModelHub.download(
                .nemotronMultilingual, subdirectory: tier, to: repoDirectory,
                progressHandler: { progress($0.fractionCompleted * (1 - encoderShare)) },
                shouldSkip: skips)
        }
        // The tier is there, so this fetches only its encoder.
        return try await StreamingNemotronMultilingualAsrManager.downloadVariant(
            languageCode: "auto", chunkMs: chunkMs, to: modelsRoot,
            progressHandler: { progress(1 - encoderShare + $0.fractionCompleted * encoderShare) })
    }

    /// Paths of the tier that a call does not need. Its encoder is replaced by
    /// encoder-v2, which `downloadVariant` puts in place.
    static func skips(_ path: String) -> Bool {
        let name = ModelNames.NemotronMultilingualStreaming.encoderFile
        return path.contains(".mlpackage")
            || path.split(separator: "/").contains { part in
                part == name || unusedFiles.contains(String(part))
            }
    }

    /// Frees the space of files an earlier version downloaded.
    static func removeUnusedFiles() {
        guard VoiceAssetFiles.isCompleteBundle(variantDirectory.appendingPathComponent(decoderFile))
        else { return }
        VoiceAssetFiles.remove(unusedFiles, in: variantDirectory)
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
