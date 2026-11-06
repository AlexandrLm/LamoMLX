import Foundation

/// Three starting points for the sampling controls. A profile only touches
/// temperature, top-p and top-k; output and context limits are left alone.
enum GenerationCharacter: String, CaseIterable, Identifiable {
    case precise
    case balanced
    case creative

    var id: String { rawValue }

    var title: String {
        switch self {
        case .precise:
            return String(localized: "Точно")
        case .balanced:
            return String(localized: "Баланс")
        case .creative:
            return String(localized: "Свободно")
        }
    }

    var detail: String {
        switch self {
        case .precise:
            return String(localized: "факты · код")
        case .balanced:
            return String(localized: "диалог")
        case .creative:
            return String(localized: "идеи · тексты")
        }
    }

    var icon: String {
        switch self {
        case .precise:
            return "scope"
        case .balanced:
            return "dial.medium"
        case .creative:
            return "sparkles"
        }
    }

    var temperature: Float {
        switch self {
        case .precise:
            return 0.1
        case .balanced:
            return 0.5
        case .creative:
            return 1.0
        }
    }

    var topP: Float {
        switch self {
        case .precise:
            return 1.0
        case .balanced:
            return 0.95
        case .creative:
            return 0.95
        }
    }

    var topK: Int {
        switch self {
        case .precise:
            return 50
        case .balanced:
            return 50
        case .creative:
            return 80
        }
    }

    func matches(_ settings: GenerationSettings) -> Bool {
        abs(settings.temperature - temperature) < 0.0001
            && abs(settings.topP - topP) < 0.0001
            && settings.topK == topK
    }
}
