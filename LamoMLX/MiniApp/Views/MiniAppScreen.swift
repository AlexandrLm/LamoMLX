import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// A running mini app. The page takes the whole screen; the bar above it wears
/// the page's own color, so together they look like one app.
struct MiniAppScreen: View {
    /// What the menu can do besides restarting.
    struct Actions {
        /// Opens the chat the app is changed in.
        var edit: (() -> Void)?
        /// Hands an error of the page to the agent.
        var fix: ((String) -> Void)?
    }

    let title: String
    let page: String
    var actions = Actions()
    /// A window of the Mac has a title bar of its own.
    var showsBar = true

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemScheme
    @State private var session: MiniAppSession
    @State private var confirmsErasing = false
    /// The bar does not repeat a heading that stands right under it.
    private let hasHeading: Bool
    private let app: MiniApp.ID?
    private let library: MiniAppLibrary?

    /// An app of the person: it keeps what they enter.
    init(app: MiniApp, library: MiniAppLibrary, actions: Actions, showsBar: Bool = true) {
        self.init(
            title: app.title, page: app.project.page(), app: app.id, library: library,
            actions: actions, showsBar: showsBar)
    }

    /// A page out of an answer, only to look at.
    init(title: String? = nil, page: String, actions: Actions = Actions()) {
        self.init(
            title: title ?? String(localized: "Мини-приложение"), page: page, app: nil,
            library: nil, actions: actions, showsBar: true)
    }

    private init(
        title: String, page: String, app: MiniApp.ID?, library: MiniAppLibrary?, actions: Actions,
        showsBar: Bool
    ) {
        self.title = title
        self.page = page
        hasHeading = page.contains(#/<h1[\s>]/#)
        self.app = app
        self.library = library
        self.actions = actions
        self.showsBar = showsBar
        _session = State(initialValue: MiniAppSession(app: app, library: library))
    }

    /// A page with colors of its own does not follow the system.
    private var followsSystem: Bool { MiniAppKit.followsSystem(page) }

    /// The page reaches the lower edge and leaves room for the home indicator
    /// itself. One with a design of its own does not know about it.
    private var fillsBottom: Bool { MiniAppKit.fillsScreen(page) && session.keys.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if showsBar { bar }

            MiniAppWebView(session: session, page: page)
                // Without it an empty white sheet flashes before the page.
                .opacity(session.isLoading ? 0 : 1)
                .overlay {
                    if let error = session.loadError { failure(error) }
                }

            #if os(iOS)
                if !session.keys.isEmpty {
                    MiniAppKeyPad(keys: session.keys, onPress: session.press)
                        .environment(\.colorScheme, session.colorScheme ?? systemScheme)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            #endif
        }
        .ignoresSafeArea(.container, edges: fillsBottom ? .bottom : [])
        // The page scrolls to the field being filled in by itself.
        .ignoresSafeArea(.keyboard)
        .background((session.background ?? LAMColor.background).ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let error = session.scriptError {
                errorBar(error)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .lamAnimation(LAMMotion.move, value: session.scriptError)
        .lamAnimation(LAMMotion.move, value: session.keys)
        .preferredColorScheme(followsSystem ? nil : session.colorScheme)
        .confirmationDialog(
            String(localized: "Стереть данные приложения?"), isPresented: $confirmsErasing,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Стереть"), role: .destructive) {
                app.map { library?.clearValues(of: $0) }
                session.reload()
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text("Всё, что вы в нём записали, пропадёт. Само приложение останется.")
        }
        #if os(macOS)
            .toolbar { if !showsBar { ToolbarItem { menu } } }
        #endif
    }

    /// A window stays open next to the chat; a screen covers it.
    private func leave() {
        if showsBar { dismiss() }
    }

    // MARK: - Bar

    private var bar: some View {
        HStack(spacing: 8) {
            LAMIconButton(label: String(localized: "Закрыть")) {
                dismiss()
            } icon: {
                barIcon("xmark")
            }
            .keyboardShortcut(.cancelAction)

            Text(verbatim: title)
                .font(LAMFont.rowTitle)
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(1)
                .opacity(hasHeading ? 0 : 1)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)

            menu
        }
        .padding(.horizontal, 8)
        .frame(height: 48)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .environment(\.colorScheme, session.colorScheme ?? systemScheme)
    }

    private func barIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(LAMFont.icon(.regular, .semibold))
            .foregroundStyle(LAMColor.textPrimary)
            .frame(width: 32, height: 32)
            .background(LAMColor.textPrimary.opacity(0.08), in: Circle())
    }

    private var menu: some View {
        Menu {
            if let edit = actions.edit {
                Button {
                    leave()
                    edit()
                } label: {
                    Label("Изменить", systemImage: "wand.and.sparkles")
                }
            }
            Button {
                session.reload()
            } label: {
                Label("Перезапустить", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            ShareLink(
                item: MiniAppFileExport(title: title, page: page), preview: SharePreview(title)
            ) {
                Label("Поделиться", systemImage: "square.and.arrow.up")
            }
            if let app, let library, !library.values(of: app).isEmpty {
                Divider()
                Button(role: .destructive) {
                    confirmsErasing = true
                } label: {
                    Label("Стереть данные", systemImage: "eraser")
                }
            }
        } label: {
            if showsBar {
                barIcon("ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            } else {
                Image(systemName: "ellipsis")
            }
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Действия с приложением"))
    }

    // MARK: - Errors

    private func errorBar(_ message: String) -> some View {
        LAMBannerShell(role: .warning) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Ошибка в приложении"))
                        .font(LAMFont.label)
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(verbatim: message)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
                if let fix = actions.fix {
                    Button(String(localized: "Исправить")) {
                        leave()
                        fix(message)
                    }
                    .buttonStyle(LAMPrimaryButtonStyle(size: .compact))
                }
                LAMIconButton(label: String(localized: "Скрыть")) {
                    session.scriptError = nil
                } icon: {
                    Image(systemName: "xmark")
                        .font(LAMFont.icon(.small, .semibold))
                        .foregroundStyle(LAMColor.textSecondary)
                        .frame(width: 32, height: 32)
                }
            }
        }
        .padding(12)
        .background(LAMColor.background)
    }

    private func failure(_ message: String) -> some View {
        EmptyStateCard(
            icon: "exclamationmark.triangle", title: String(localized: "Приложение остановилось"),
            message: message
        ) {
            Button(String(localized: "Перезапустить")) { session.reload() }
                .buttonStyle(LAMPrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LAMColor.background)
    }
}

/// The app as one file that opens in any browser.
nonisolated struct MiniAppFileExport: Transferable {
    let title: String
    let page: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .html) { Data($0.page.utf8) }
            .suggestedFileName { export in
                let name = export.title.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|"))
                    .joined(separator: " ")
                return name + ".html"
            }
    }
}

extension View {
    /// Shows a page out of an answer.
    @ViewBuilder
    func miniAppPreview(
        isPresented: Binding<Bool>, page: String, onFix: ((String) -> Void)? = nil
    ) -> some View {
        #if os(iOS)
            fullScreenCover(isPresented: isPresented) {
                MiniAppScreen(page: page, actions: .init(fix: onFix))
            }
        #elseif os(macOS)
            sheet(isPresented: isPresented) {
                MiniAppScreen(page: page, actions: .init(fix: onFix))
                    .frame(width: 420, height: 720)
            }
        #endif
    }
}
