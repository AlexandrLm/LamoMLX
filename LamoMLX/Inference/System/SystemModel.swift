import Foundation
import FoundationModels

/// The language model that is part of iOS and macOS. There is one per device,
/// the system downloads and updates it, and it runs outside this app: no
/// weights in the cache, no MLX, no memory of ours.
nonisolated enum SystemModel {
    nonisolated enum State: String, Equatable, Sendable {
        case available
        /// Apple Intelligence is switched off in the system settings.
        case turnedOff
        /// The system is still downloading or preparing the model.
        case preparing
        /// This device will never have it.
        case unsupportedDevice
    }

    /// Observable: a view that reads it follows the system by itself.
    static var state: State {
        #if DEBUG
            if let forcedState { return forcedState }
        #endif
        return switch SystemLanguageModel.default.availability {
        case .available: .available
        case .unavailable(.appleIntelligenceNotEnabled): .turnedOff
        case .unavailable(.deviceNotEligible): .unsupportedDevice
        case .unavailable(.modelNotReady): .preparing
        case .unavailable: .preparing
        }
    }

    static var isAvailable: Bool { state == .available }

    /// Worth showing at all: on a device without Apple Intelligence it would
    /// be a row that can never be used.
    static var isOffered: Bool { state != .unsupportedDevice }

    #if DEBUG
        /// `LAMOMLX_SYSTEM_MODEL=available|turnedOff|preparing|unsupportedDevice`
        /// shows the interface in a state this Mac or simulator is not in.
        private static let forcedState = ProcessInfo.processInfo
            .environment["LAMOMLX_SYSTEM_MODEL"].flatMap(State.init(rawValue:))
    #endif

    // MARK: - What the model can do

    /// The window differs between devices, and is zero until the model is
    /// ready.
    static var contextTokens: Int {
        contextTokens(reported: SystemLanguageModel.default.contextSize)
    }

    /// Settings only keep the windows they offer, so an unusual size becomes
    /// the closest smaller one.
    static func contextTokens(reported size: Int) -> Int {
        GenerationSettings.contextOptions.last { $0 <= size } ?? smallestContextTokens
    }

    /// The smallest window Apple documents.
    static let smallestContextTokens = 4_096

    /// "AFM 3 Core"; nil until the model is ready.
    static var versionName: String? {
        let name = SystemLanguageModel.default.variant.displayName
        return name.isEmpty ? nil : name
    }

    /// Languages Apple lists for the model, without regional variants.
    static var languageCodes: Set<String> {
        Set(SystemLanguageModel.default.supportedLanguages.compactMap {
            $0.languageCode?.identifier
        })
    }

    /// Whether the model speaks the language the app is shown in. A chat in
    /// another language ends with an error instead of an answer.
    static var speaksInterfaceLanguage: Bool { speaks(.interface) }

    static func speaks(_ locale: Locale) -> Bool {
        guard let code = locale.language.languageCode?.identifier else { return true }
        return languageCodes.contains(code)
    }
}
