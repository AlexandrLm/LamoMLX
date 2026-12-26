import Foundation

/// An app the person keeps. It outlives the chat it was made in: the chat is
/// only the place where it is changed.
nonisolated struct MiniApp: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    /// Set by the person. Otherwise the app is called what its page says.
    var customTitle: String?
    /// Set by the person. Otherwise it is guessed from the name.
    var customIcon: String?
    var project: MiniAppProject
    /// The chat it is changed in; nil or gone when that chat was deleted.
    var chatID: UUID?
    let createdAt: Date
    var openedAt: Date?

    init(
        id: UUID = UUID(), project: MiniAppProject, chatID: UUID? = nil, createdAt: Date = Date()
    ) {
        self.id = id
        self.project = project
        self.chatID = chatID
        self.createdAt = createdAt
    }

    var title: String {
        customTitle ?? project.title ?? String(localized: "Мини-приложение")
    }

    var icon: MiniAppIcon {
        customIcon.flatMap(MiniAppIcon.init(rawValue:)) ?? .suggested(for: title)
    }
}
