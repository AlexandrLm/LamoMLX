import SwiftUI

// MARK: - Model alerts

/// Алерты о состоянии модели и сессии: докачка и ошибка восстановления чата.
private struct ModelAlerts: ViewModifier {
    let model: ChatModel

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

// MARK: - Modifiers

extension View {
    func modelAlerts(_ model: ChatModel) -> some View {
        modifier(ModelAlerts(model: model))
    }
}
