#if os(macOS)
    import SwiftUI

    /// Main menu. The window handles the requests, so a command works whatever
    /// is focused.
    struct AppCommands: Commands {
        let services: AppServices

        var body: some Commands {
            CommandGroup(replacing: .newItem) {
                Button("Новый чат") { services.request = .newChat(prompt: nil) }
                    .keyboardShortcut("n")
                    .disabled(services.model.isBusy)
                Button("Новый блокнот") { services.request = .newNotebook }
                    .keyboardShortcut("n", modifiers: [.command, .option])
            }
            CommandGroup(replacing: .appSettings) {
                Button("Настройки…") { services.request = .openSettings }
                    .keyboardShortcut(",")
            }
            CommandMenu("Чат") {
                Button("Остановить ответ") { services.model.stop() }
                    .keyboardShortcut(".")
                    .disabled(!services.model.isGenerating)
                Button("Голосовой режим") { services.request = .openVoice }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
            }
        }
    }
#endif
