#if os(macOS)
    import SwiftUI

    /// A mini app in a window of its own, next to the chat it is changed in:
    /// every finished edit appears in it at once.
    struct MiniAppWindow: View {
        static let id = "mini-app"

        let services: AppServices
        let id: MiniApp.ID?

        @Environment(\.dismissWindow) private var dismissWindow
        @Environment(\.openWindow) private var openWindow

        var body: some View {
            Group {
                if let app = services.miniApps.app(id) {
                    MiniAppScreen(
                        app: app, library: services.miniApps, actions: actions(for: app),
                        showsBar: false
                    )
                    .navigationTitle(app.title)
                } else {
                    Color.clear.onAppear { dismissWindow() }
                }
            }
            .frame(minWidth: 320, minHeight: 420)
            .tint(LAMColor.textPrimary)
        }

        /// The window stays open while the app is being changed.
        private func actions(for app: MiniApp) -> MiniAppScreen.Actions {
            var actions = services.actions(for: app)
            let edit = actions.edit
            actions.edit = {
                openWindow(id: "main")
                edit?()
            }
            return actions
        }
    }
#endif
