import Foundation

/// Models that power the voice call. Unlike chat checkpoints and notebook
/// helpers they live in Application Support (`LamoMLX/Voice`), download when a
/// call first needs them, and are listed together in Storage.
nonisolated enum VoiceModel: String, CaseIterable, Identifiable, Sendable {
    case speechRecognition
    case synthesis

    var id: String { rawValue }

    var title: String {
        switch self {
        case .speechRecognition: "Nemotron 3.5 ASR"
        case .synthesis: "Supertonic 3"
        }
    }

    var role: String {
        switch self {
        case .speechRecognition: String(localized: "Распознавание речи")
        case .synthesis: String(localized: "Синтез речи")
        }
    }

    /// The longer explanation behind the info button.
    var explanation: String {
        switch self {
        case .speechRecognition:
            String(
                localized:
                    "NVIDIA Nemotron 3.5 ASR Streaming Multilingual 0.6B. Запуск — FluidAudio (Apache 2.0)."
            )
        case .synthesis:
            String(
                localized:
                    "Supertonic 3 от Supertone. Веса под лицензией OpenRAIL-M, синтез — FluidAudio (Apache 2.0)."
            )
        }
    }

    /// Repository on Hugging Face that FluidAudio downloads the model from.
    var repositoryID: String {
        switch self {
        case .speechRecognition: VoiceASRAssets.repositoryID
        case .synthesis: VoiceTTSAssets.repositoryID
        }
    }

    /// Original publisher for the avatar, so mirrors hosted by FluidAudio
    /// still show NVIDIA and Supertone instead of identical generic badges.
    var publisher: String {
        switch self {
        case .speechRecognition: "nvidia"
        case .synthesis: "Supertone"
        }
    }

    var hfURL: URL {
        URL(string: "https://huggingface.co/\(repositoryID)")
            ?? URL(string: "https://huggingface.co")!
    }

    var approximateBytes: Int {
        switch self {
        case .speechRecognition: Int(VoiceASRAssets.totalBytes)
        case .synthesis: Int(VoiceTTSAssets.totalBytes)
        }
    }

    /// Repository folder holding this model's files. The two voice models
    /// share a root but keep separate folders.
    var directory: URL {
        switch self {
        case .speechRecognition: VoiceASRAssets.repoDirectory
        case .synthesis: VoiceTTSAssets.repoDirectory
        }
    }

    var isDownloaded: Bool {
        switch self {
        case .speechRecognition: VoiceASRAssets.hasAssets
        case .synthesis: VoiceTTSAssets.hasAssets
        }
    }

    enum State: Equatable, Sendable {
        case notDownloaded
        /// A folder from an interrupted download remains.
        case partial
        case downloaded
    }

    var state: State {
        if isDownloaded { return .downloaded }
        return FileManager.default.fileExists(atPath: directory.path) ? .partial : .notDownloaded
    }

    /// Removes this model's files, leaving the other voice model untouched.
    func removeFiles(fileManager: FileManager = .default) throws {
        guard fileManager.fileExists(atPath: directory.path) else { return }
        try fileManager.removeItem(at: directory)
    }
}
