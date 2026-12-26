import SwiftUI

/// The person's mini apps in the sidebar: tiles, not rows. A chat is read, an
/// app is started.
struct SidebarApps: View {
    let library: MiniAppLibrary
    /// The part of the names being searched for.
    let query: String
    let onOpen: (MiniApp.ID) -> Void
    let onEdit: (MiniApp.ID) -> Void
    let onNew: () -> Void

    @State private var showsAll = false
    @State private var editing: MiniApp?
    @State private var deleting: MiniApp?

    private static let columns = 4
    private static let collapsedCount = 8

    static func matches(_ query: String, in library: MiniAppLibrary) -> [MiniApp] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return library.apps }
        return library.apps.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let apps = Self.matches(query, in: library)
        let visible = showsAll || !query.isEmpty ? apps : Array(apps.prefix(Self.collapsedCount))

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CardSectionLabel(title: String(localized: "Приложения"))
                Spacer(minLength: 0)
                Button(action: onNew) {
                    Image(systemName: "plus")
                        .font(LAMFont.icon(.regular, .semibold))
                        .foregroundStyle(LAMColor.textSecondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle().inset(by: -8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Новое приложение"))
            }

            if !visible.isEmpty {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 6, alignment: .top),
                        count: Self.columns),
                    spacing: 14
                ) {
                    ForEach(visible) { app in tile(app) }
                }
            }

            if apps.count > visible.count || showsAll && apps.count > Self.collapsedCount {
                Button(showsAll ? String(localized: "Свернуть") : String(localized: "Показать все")) {
                    withLAMAnimation(LAMMotion.move) { showsAll.toggle() }
                }
                .font(LAMFont.label)
                .foregroundStyle(LAMColor.textSecondary)
                .buttonStyle(.lamText)
            }
        }
        .sheet(item: $editing) { MiniAppEditor(app: $0, library: library) }
        .confirmationDialog(
            String(localized: "Удалить приложение?"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { app in
            Button(String(localized: "Удалить"), role: .destructive) { library.delete(app.id) }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: { app in
            Text("«\(app.title)» и всё, что вы в нём записали, будет удалено с этого устройства.")
        }
    }

    private func tile(_ app: MiniApp) -> some View {
        Button {
            onOpen(app.id)
        } label: {
            VStack(spacing: 6) {
                MiniAppTile(app: app, size: 52)
                Text(verbatim: app.title)
                    .font(LAMFont.badge)
                    .foregroundStyle(LAMColor.textSecondary)
                    // One long word shrinks instead of breaking in the middle.
                    .lineLimit(app.title.contains { " -–—".contains($0) } ? 2 : 1)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.lamIcon)
        .contextMenu {
            Button {
                onEdit(app.id)
            } label: {
                Label("Изменить", systemImage: "wand.and.sparkles")
            }
            Button {
                editing = app
            } label: {
                Label("Название и значок", systemImage: "pencil")
            }
            ShareLink(
                item: MiniAppFileExport(title: app.title, page: app.project.page()),
                preview: SharePreview(app.title)
            ) {
                Label("Поделиться", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) {
                deleting = app
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
        .accessibilityLabel(app.title)
        .accessibilityHint(String(localized: "Запускает мини-приложение"))
    }
}
