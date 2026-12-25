import FluidAudio
import Foundation

/// One of the ten Supertonic voices. The names are ours: "F3" says nothing.
nonisolated enum VoicePersona: String, CaseIterable, Identifiable, Sendable {
    case f1 = "F1"
    case f2 = "F2"
    case f3 = "F3"
    case f4 = "F4"
    case f5 = "F5"
    case m1 = "M1"
    case m2 = "M2"
    case m3 = "M3"
    case m4 = "M4"
    case m5 = "M5"

    static let standard = VoicePersona.f1

    var id: String { rawValue }

    var isFemale: Bool { rawValue.hasPrefix("F") }

    var title: String {
        switch self {
        case .f1: String(localized: "Анна")
        case .f2: String(localized: "Вера")
        case .f3: String(localized: "Лиза")
        case .f4: String(localized: "Мила")
        case .f5: String(localized: "Нина")
        case .m1: String(localized: "Глеб")
        case .m2: String(localized: "Денис")
        case .m3: String(localized: "Марк")
        case .m4: String(localized: "Павел")
        case .m5: String(localized: "Тимур")
        }
    }

    var style: Supertonic3Voice { Supertonic3Voice(name: rawValue) ?? .f1 }
}
