import SwiftUI

// MARK: - Model alerts

/// Alerts about the model and the session: an unfinished download, a chat that
/// could not be restored, history that could not be written.
private struct ModelAlerts: ViewModifier {
    let model: ChatModel
    let notebooks: NotebookController

    func body(content: Content) -> some View {
        content
            .alert(String(localized: "Загрузка не завершена"), isPresented: downloadResumeBinding) {
                Button(String(localized: "Продолжить")) {
                    model.dismissDownloadResumeOffer()
                    model.retry()
                }
                Button(String(localized: "Позже"), role: .cancel) {
                    model.dismissDownloadResumeOffer()
                }
            } message: {
                Text(String(localized: "Можно продолжить с того же места: уже скачанные файлы останутся в кэше."))
            }
            .alert(String(localized: "Не удалось восстановить контекст"), isPresented: sessionErrorBinding) {
                Button("OK", role: .cancel) {
                    model.dismissSessionError()
                }
            } message: {
                Text(
                    model.sessionErrorMessage
                        ?? String(localized: "Чат остался прежним. Попробуйте открыть его ещё раз.")
                )
            }
            .alert(String(localized: "Чаты не сохраняются"), isPresented: historyErrorBinding) {
                Button("OK", role: .cancel) { model.historyErrorMessage = nil }
            } message: {
                Text(
                    String(
                        localized:
                            "Проверьте, есть ли на устройстве свободное место, и перезапустите приложение. Ошибка: \(model.historyErrorMessage ?? "—")"
                    ))
            }
            .alert(String(localized: "Блокноты не открылись"), isPresented: notebooksErrorBinding) {
                Button("OK", role: .cancel) { notebooks.storageError = nil }
            } message: {
                Text(
                    String(
                        localized:
                            "Чаты работают как обычно. Перезапустите приложение, чтобы попробовать ещё раз. Ошибка: \(notebooks.storageError ?? "—")"
                    ))
            }
    }

    private var notebooksErrorBinding: Binding<Bool> {
        Binding(
            get: { notebooks.storageError != nil },
            set: { if !$0 { notebooks.storageError = nil } })
    }

    private var historyErrorBinding: Binding<Bool> {
        Binding(
            get: { model.historyErrorMessage != nil },
            set: { if !$0 { model.historyErrorMessage = nil } })
    }

    private var sessionErrorBinding: Binding<Bool> {
        Binding(
            get: { model.sessionErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    model.dismissSessionError()
                }
            }
        )
    }

    private var downloadResumeBinding: Binding<Bool> {
        Binding(
            get: { model.offersDownloadResume },
            set: { isPresented in
                if !isPresented {
                    model.dismissDownloadResumeOffer()
                }
            }
        )
    }
}

// MARK: - Metered downloads

/// The question before gigabytes go over a cellular connection.
private struct DownloadConsentAlert: ViewModifier {
    let consent = DownloadConsent.shared
    @State private var id = UUID()

    /// Only the topmost screen shows the question.
    private var isAsking: Bool {
        consent.question != nil && consent.presenters.last == id
    }

    func body(content: Content) -> some View {
        content
            .onAppear { consent.presenterAppeared(id) }
            .onDisappear { consent.presenterDisappeared(id) }
            .alert(
            String(localized: "Скачать по мобильной сети?"),
            isPresented: Binding(
                get: { isAsking },
                set: { if !$0, isAsking { consent.reply(.cancel) } }),
            presenting: consent.question
        ) { question in
            Button(String(localized: "Скачать сейчас")) { consent.reply(.now) }
            if question.canWait {
                Button(String(localized: "Дождаться Wi‑Fi")) { consent.reply(.onWiFi) }
            }
            Button(String(localized: "Отмена"), role: .cancel) { consent.reply(.cancel) }
        } message: { question in
            Text(
                String(
                    localized:
                        "\(question.title) займёт ≈ \(ByteSizeFormatter.label(question.bytes)) трафика."))
        }
    }
}

// MARK: - Modifiers

extension View {
    func modelAlerts(_ model: ChatModel, notebooks: NotebookController) -> some View {
        modifier(ModelAlerts(model: model, notebooks: notebooks)).downloadConsent()
    }

    /// Needed on every screen that covers the others and can start a download: the
    /// settings sheet, the call, the notebook screens.
    func downloadConsent() -> some View {
        modifier(DownloadConsentAlert())
    }
}
