import FluidAudio
import Foundation

/// Where the Nemotron 3.5 ASR model lives and which files make it complete.
nonisolated enum VoiceASRAssets {
    /// Full-vocabulary multilingual tier. 2240 ms gives the best accuracy and
    /// speed for Russian and the other non-Latin languages.
    static let languageDirectory = "multilingual"
    static let chunkMs = 2_240

    static var repositoryID: String { Repo.nemotronMultilingual.rawValue }

    static var modelsRoot: URL {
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

    /// Approximate download size: the tier without its encoder plus the
    /// encoder-v2 bundle that replaces it (≈ 634 MiB).
    static let totalBytes: Int64 = 665_000_000

    static var hasAssets: Bool {
        let root = variantDirectory
        let manager = FileManager.default
        func exists(_ name: String) -> Bool {
            manager.fileExists(atPath: root.appendingPathComponent(name).path)
        }
        let hasEncoder =
            exists(ModelNames.NemotronMultilingualStreaming.encoderV2File)
            || exists(ModelNames.NemotronMultilingualStreaming.encoderFile)
        let hasDecoder =
            exists("decoder_joint.mlmodelc") || exists("decoder_joint.mlpackage")
            || (exists(ModelNames.NemotronMultilingualStreaming.decoderFile)
                && exists(ModelNames.NemotronMultilingualStreaming.jointFile))
        return exists(ModelNames.NemotronMultilingualStreaming.metadata)
            && exists(ModelNames.NemotronMultilingualStreaming.tokenizer)
            && hasEncoder && hasDecoder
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
