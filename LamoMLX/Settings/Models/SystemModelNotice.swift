import SwiftUI

/// What stands between a person and the system model: it is switched off or
/// still being prepared, or it does not speak the language of the app. Nothing
/// when it is ready to talk.
struct SystemModelNotice: View {
    var body: some View {
        VStack(spacing: 8) {
            if let problem = SystemModelError(SystemModel.state) {
                LAMBanner(
                    role: problem == .preparing ? .info : .warning,
                    message: problem.localizedDescription)
            }

            if !SystemModel.speaksInterfaceLanguage {
                LAMBanner(
                    role: .warning,
                    message: String(
                        localized:
                            "Модель Apple не поддерживает язык интерфейса (\(Self.interfaceLanguage)): она может ответить на другом языке или отказаться. Для него лучше выбрать LFM3 или Qwen3.5."
                    ),
                    icon: "character.bubble")
            }
        }
    }

    private static var interfaceLanguage: String {
        let locale = Locale.interface
        let code = locale.language.languageCode?.identifier ?? ""
        return locale.localizedString(forLanguageCode: code) ?? code
    }
}

extension SystemModel.State {
    /// One word for lists.
    var label: String {
        switch self {
        case .available: String(localized: "Готова")
        case .turnedOff: String(localized: "Выключена")
        case .preparing: String(localized: "Готовится")
        case .unsupportedDevice: String(localized: "Недоступна")
        }
    }
}
