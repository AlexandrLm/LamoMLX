import Foundation

/// One language the voice call can use for listening, answers and speech.
/// Codes are ISO 639-1 tags shared by Supertonic 3 and by the locale passed
/// to Apple's on-device speech recognizer.
nonisolated struct VoiceLanguage: Identifiable, Hashable, Sendable {
    let code: String

    var id: String { code }

    /// Name in the app's UI language, for example "Русский".
    var title: String { Self.title(for: code) }

    /// English name (for example "Russian") used in the model instructions.
    var englishName: String { Self.englishName(for: code) }

    /// Recognition locale; `supportedLocale(equivalentTo:)` matches it to a
    /// regional variant the device supports.
    var locale: Locale { Locale(identifier: code) }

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

/// Persists the language picked on the voice settings screen. Stored as a
/// plain code so the setting survives launches; unknown values fall back to
/// following the system language.
nonisolated enum VoiceSettingsStore {
    static let languageKey = "voiceLanguage.v1"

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

    static var selectedLanguage: VoiceLanguage? {
        language(for: languageCode())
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
