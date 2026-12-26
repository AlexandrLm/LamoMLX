import Foundation
import Observation

/// The person's mini apps. The chats fill it, the shelf and the running apps
/// read it.
@MainActor
@Observable
final class MiniAppLibrary {
    /// The one used last comes first.
    private(set) var apps: [MiniApp] = []

    @ObservationIgnored private let store: MiniAppStore
    @ObservationIgnored private let defaults: UserDefaults
    /// What the open apps keep, and the ones not written yet.
    @ObservationIgnored private var values: [UUID: [String: String]] = [:]
    @ObservationIgnored private var unsaved: Set<UUID> = []
    @ObservationIgnored private var saving: Task<Void, Never>?

    private static let importedKey = "miniAppLibrary.imported.v1"

    init(store: MiniAppStore = .standard, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        apps = Self.sorted(store.apps())
    }

    /// For previews, tests and diagnostics: they run inside the app of a person.
    static func temporary() -> MiniAppLibrary {
        let name = "LamoMLX-apps-\(UUID().uuidString)"
        return MiniAppLibrary(
            store: MiniAppStore(
                directory: FileManager.default.temporaryDirectory
                    .appendingPathComponent(name, isDirectory: true)),
            defaults: UserDefaults(suiteName: name) ?? .standard)
    }

    func app(_ id: UUID?) -> MiniApp? { apps.first { $0.id == id } }

    func app(ofChat id: UUID?) -> MiniApp? {
        id.flatMap { id in apps.first { $0.chatID == id } }
    }

    // MARK: - Changes from a chat

    /// The project of a chat changed. An app that does not run yet is not worth
    /// a place on the shelf, but one that is there already is kept up to date.
    ///
    /// - Parameter id: the app this chat was opened to change.
    func update(_ project: MiniAppProject?, chat: UUID, app id: UUID? = nil) {
        let index = apps.firstIndex { $0.chatID == chat } ?? apps.firstIndex { $0.id == id }
        guard let project else {
            // Creating the app was taken back.
            if let index { delete(apps[index].id) }
            return
        }
        if let index {
            guard apps[index].project != project || apps[index].chatID != chat else { return }
            apps[index].project = project
            apps[index].chatID = chat
            store.save(apps[index])
        } else if project.isRunnable {
            let app = MiniApp(project: project, chatID: chat)
            apps.insert(app, at: 0)
            store.save(app)
        }
    }

    /// Apps made before there was a shelf.
    func importOnce(from chats: [StoredConversation]) {
        guard !defaults.bool(forKey: Self.importedKey) else { return }
        for chat in chats {
            guard let project = chat.miniApp, project.isRunnable, app(ofChat: chat.id) == nil
            else { continue }
            let app = MiniApp(project: project, chatID: chat.id, createdAt: chat.updatedAt)
            apps.append(app)
            store.save(app)
        }
        apps = Self.sorted(apps)
        defaults.set(true, forKey: Self.importedKey)
    }

    // MARK: - Changes from the person

    func rename(_ id: UUID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        change(id) { $0.customTitle = title.isEmpty ? nil : String(title.prefix(80)) }
    }

    func setIcon(_ icon: MiniAppIcon, of id: UUID) {
        change(id) { $0.customIcon = icon.rawValue }
    }

    func delete(_ id: UUID) {
        apps.removeAll { $0.id == id }
        values[id] = nil
        unsaved.remove(id)
        store.delete(id)
    }

    /// Moves the app to the front of the shelf.
    func opened(_ id: UUID) {
        change(id) { $0.openedAt = Date() }
        apps = Self.sorted(apps)
    }

    private func change(_ id: UUID, _ edit: (inout MiniApp) -> Void) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        let old = apps[index]
        edit(&apps[index])
        if apps[index] != old { store.save(apps[index]) }
    }

    private static func sorted(_ apps: [MiniApp]) -> [MiniApp] {
        apps.sorted { ($0.openedAt ?? $0.createdAt) > ($1.openedAt ?? $1.createdAt) }
    }

    // MARK: - What an app keeps

    func values(of id: UUID) -> [String: String] {
        if let known = values[id] { return known }
        let stored = store.values(of: id)
        values[id] = stored
        return stored
    }

    func setValue(_ value: String?, for key: String, of id: UUID) {
        guard app(id) != nil else { return }
        var current = values(of: id)
        guard current[key] != value else { return }
        current[key] = value
        setValues(current, of: id)
    }

    func clearValues(of id: UUID) { setValues([:], of: id) }

    /// A page may write many times a second; the disk gets the last state.
    private func setValues(_ new: [String: String], of id: UUID) {
        values[id] = new
        unsaved.insert(id)
        guard saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.saveValues()
        }
    }

    private func saveValues() {
        saving?.cancel()
        saving = nil
        for id in unsaved { store.save(values[id] ?? [:], of: id) }
        unsaved = []
    }

    /// Before the app may be stopped: everything is on disk afterwards.
    func flush() {
        saveValues()
        store.flush()
    }
}
