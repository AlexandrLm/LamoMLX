import Foundation
import FoundationModels

/// Why the system model did not answer, in words for the person using it. The
/// framework's own texts are written for developers.
nonisolated enum SystemModelError: LocalizedError, Equatable {
    case turnedOff
    case preparing
    case unsupportedDevice
    case unsupportedLanguage(String?)
    case tooLong
    case declined
    case rateLimited
    case timeout
    case unsupportedContent

    var errorDescription: String? {
        switch self {
        case .turnedOff:
            String(
                localized:
                    "Apple Intelligence выключен. Включите его в системных настройках, в разделе «Apple Intelligence и Siri», или выберите другую модель."
            )
        case .preparing:
            String(
                localized:
                    "Система ещё готовит модель Apple. Обычно для этого нужны Wi‑Fi и зарядка. Повторите позже или выберите другую модель."
            )
        case .unsupportedDevice:
            String(
                localized:
                    "На этом устройстве нет Apple Intelligence, а модель Apple — его часть. Выберите другую модель."
            )
        case .unsupportedLanguage(let name?):
            String(
                localized:
                    "Модель Apple не поддерживает этот язык: \(name). Напишите на другом языке или выберите другую модель."
            )
        case .unsupportedLanguage(nil):
            String(
                localized:
                    "Модель Apple не поддерживает этот язык. Напишите на другом языке или выберите другую модель."
            )
        case .tooLong:
            String(
                localized:
                    "Запрос не помещается в окно модели Apple. Сократите его, уберите файлы или выберите модель с большим окном."
            )
        case .declined:
            String(
                localized:
                    "Модель Apple отказалась отвечать: сработали её правила безопасности. Измените запрос или выберите другую модель."
            )
        case .rateLimited:
            String(localized: "Система временно ограничила запросы к модели Apple. Повторите чуть позже.")
        case .timeout:
            String(localized: "Модель Apple не ответила вовремя. Повторите запрос.")
        case .unsupportedContent:
            String(
                localized:
                    "Модель Apple на этом устройстве не работает с таким содержимым. Уберите вложения или выберите другую модель."
            )
        }
    }

    /// The reason the model cannot be used right now, or nil when it can.
    init?(_ state: SystemModel.State) {
        switch state {
        case .available: return nil
        case .turnedOff: self = .turnedOff
        case .preparing: self = .preparing
        case .unsupportedDevice: self = .unsupportedDevice
        }
    }

    /// Any error of a session as something to show. What is not about the
    /// model, a cancellation above all, comes back unchanged.
    static func readable(_ error: any Error) -> any Error {
        switch error {
        case let error as LanguageModelSession.ToolCallError:
            return readable(error.underlyingError)
        case is SystemLanguageModel.Error:
            // The assets are gone: Apple Intelligence was just switched off
            // or the system is replacing the model.
            return SystemModelError(SystemModel.state) ?? .preparing
        case let error as LanguageModelError:
            return readable(error)
        default:
            return error
        }
    }

    private static func readable(_ error: LanguageModelError) -> any Error {
        switch error {
        case .contextSizeExceeded: return SystemModelError.tooLong
        case .guardrailViolation, .refusal: return SystemModelError.declined
        case .rateLimited: return SystemModelError.rateLimited
        case .timeout: return SystemModelError.timeout
        case .unsupportedCapability, .unsupportedTranscriptContent:
            return SystemModelError.unsupportedContent
        case .unsupportedLanguageOrLocale(let details):
            return SystemModelError.unsupportedLanguage(
                Locale.interface.localizedString(
                    forLanguageCode: details.languageCode.identifier))
        default: return error
        }
    }
}
