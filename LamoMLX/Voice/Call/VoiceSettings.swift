import Foundation

/// One language the voice call can use for listening, answers and speech.
/// Codes are ISO 639-1 tags shared by Supertonic 3 and mapped to Nemotron
/// 3.5 ASR prompt tags by `VoiceRecognizer`.
nonisolated struct VoiceLanguage: Identifiable, Hashable, Sendable {
    let code: String

    var id: String { code }

    /// Name in the app's UI language, for example "Русский".
    var title: String { Self.title(for: code) }

    /// English name (for example "Russian") used in the model instructions.
    var englishName: String { Self.englishName(for: code) }

    /// The 31 languages Supertonic 3 speaks, Russian and English first
    /// because the app ships in those languages.
    static let all: [VoiceLanguage] = [
        "ru", "en", "ar", "bg", "hr", "cs", "da", "nl", "et", "fi", "fr", "de",
        "el", "hi", "hu", "id", "it", "ja", "ko", "lv", "lt", "pl", "pt", "ro",
        "sk", "sl", "es", "sv", "tr", "uk", "vi",
    ].map(VoiceLanguage.init(code:))

    /// Locale of the app interface, so language names match the UI language
    /// rather than the device region.
    static let uiLocale: Locale = {
        let code = Bundle.main.preferredLocalizations.first ?? "ru"
        return Locale(identifier: code)
    }()

    private static func title(for code: String) -> String {
        let name = uiLocale.localizedString(forLanguageCode: code) ?? code
        guard let first = name.first else { return name }
        return first.uppercased() + name.dropFirst()
    }

    private static func englishName(for code: String) -> String {
        let name =
            Locale(identifier: "en_US").localizedString(forLanguageCode: code) ?? code
        guard let first = name.first else { return name }
        return first.uppercased() + name.dropFirst()
    }
}

/// What the caller chose on the voice settings screen, read when a call starts.
nonisolated struct VoicePreferences: Equatable, Sendable {
    /// Nil follows the system language.
    var language: VoiceLanguage?
    var persona = VoicePersona.standard
    /// 1 is the natural speed.
    var speed = 1.0
    var patience = VoiceEndpoint.Patience.normal
    /// Speaking over the answer stops it.
    var interruptsByVoice = true
    /// A finished call becomes a chat.
    var savesCalls = true

    static let speedRange = 0.8...1.4
}

/// Keeps the voice settings in UserDefaults. Unknown values fall back to the
/// standard ones.
nonisolated enum VoiceSettingsStore {
    static let languageKey = "voiceLanguage.v1"
    static let personaKey = "voicePersona.v1"
    static let speedKey = "voiceSpeed.v1"
    static let patienceKey = "voicePatience.v1"
    static let interruptsKey = "voiceInterrupts.v1"
    static let savesCallsKey = "voiceSavesCalls.v1"

    static func load(defaults: UserDefaults = .standard) -> VoicePreferences {
        var result = VoicePreferences()
        result.language = language(for: languageCode(defaults: defaults))
        if let value = defaults.string(forKey: personaKey).flatMap(VoicePersona.init) {
            result.persona = value
        }
        if let value = defaults.object(forKey: speedKey) as? Double {
            result.speed = min(
                max(value, VoicePreferences.speedRange.lowerBound),
                VoicePreferences.speedRange.upperBound)
        }
        if let value = defaults.string(forKey: patienceKey)
            .flatMap(VoiceEndpoint.Patience.init)
        {
            result.patience = value
        }
        if let value = defaults.object(forKey: interruptsKey) as? Bool {
            result.interruptsByVoice = value
        }
        if let value = defaults.object(forKey: savesCallsKey) as? Bool { result.savesCalls = value }
        return result
    }

    static func save(_ preferences: VoicePreferences, defaults: UserDefaults = .standard) {
        setLanguageCode(preferences.language?.code, defaults: defaults)
        defaults.set(preferences.persona.rawValue, forKey: personaKey)
        defaults.set(preferences.speed, forKey: speedKey)
        defaults.set(preferences.patience.rawValue, forKey: patienceKey)
        defaults.set(preferences.interruptsByVoice, forKey: interruptsKey)
        defaults.set(preferences.savesCalls, forKey: savesCallsKey)
    }

    /// nil means "same as the system language".
    static func languageCode(defaults: UserDefaults = .standard) -> String? {
        guard let stored = defaults.string(forKey: languageKey),
            VoiceLanguage.all.contains(where: { $0.code == stored })
        else { return nil }
        return stored
    }

    static func setLanguageCode(_ code: String?, defaults: UserDefaults = .standard) {
        if let code, VoiceLanguage.all.contains(where: { $0.code == code }) {
            defaults.set(code, forKey: languageKey)
        } else {
            defaults.removeObject(forKey: languageKey)
        }
    }

    static func language(for code: String?) -> VoiceLanguage? {
        guard let code else { return nil }
        return VoiceLanguage.all.first { $0.code == code }
    }

    /// Short label for the settings index: the chosen language or a note
    /// that the call follows the system language.
    static func selectionTitle(for code: String?) -> String {
        if let language = language(for: code) {
            return language.title
        }
        return String(localized: "Как в системе")
    }
}
