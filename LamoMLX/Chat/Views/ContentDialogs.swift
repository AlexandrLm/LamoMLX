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

// MARK: - Memory dialogs

/// Подтверждения памяти: чувствительные данные, «забыть» и «очистить всё».
private struct MemoryDialogs: ViewModifier {
    let model: ChatModel

    private enum DestructivePrompt: Identifiable {
        case forget([MemoryItem])
        case clearAll

        var id: String {
            switch self {
            case .forget(let items): "forget-\(items.count)-\(items.first?.id.uuidString ?? "")"
            case .clearAll: "clear-all"
            }
        }
    }

    func body(content: Content) -> some View {
        content
            .alert(String(localized: "Чувствительные данные"), isPresented: confirmationBinding) {
                Button(String(localized: "Сохранить на устройстве")) {
                    Task { await model.memory.confirmPendingMemory() }
                }
                Button(String(localized: "Отмена"), role: .cancel) {
                    model.memory.cancelPendingMemory()
                }
            } message: {
                Text(
                    String(
                        localized: "В тексте есть пароль, платёжные, медицинские или другие чувствительные данные. Автоматическая память их не сохраняет — только после вашего подтверждения."
                    )
                )
            }
            .confirmationDialog(
                destructiveTitle,
                isPresented: destructiveBinding,
                titleVisibility: .visible,
                presenting: destructivePrompt
            ) { prompt in
                switch prompt {
                case .forget:
                    Button(String(localized: "Забыть"), role: .destructive) {
                        Task { await model.memory.confirmForget() }
                    }
                    Button(String(localized: "Отмена"), role: .cancel) {
                        model.memory.cancelForget()
                    }
                case .clearAll:
                    Button(String(localized: "Удалить всю память"), role: .destructive) {
                        Task { await model.memory.confirmClearAll() }
                    }
                    Button(String(localized: "Отмена"), role: .cancel) {
                        model.memory.cancelClearAll()
                    }
                }
            } message: { prompt in
                switch prompt {
                case .forget(let items):
                    Text(
                        String(
                            localized: "Будут удалены \(items.count) воспоминаний, включая «\(items.first?.text.prefix(80).description ?? "")»."
                        )
                    )
                case .clearAll:
                    Text(String(localized: "История чатов останется. Это действие нельзя отменить."))
                }
            }
    }

    private var confirmationBinding: Binding<Bool> {
        Binding(
            get: { model.memory.pendingConfirmation != nil },
            set: { isPresented in
                if !isPresented { model.memory.cancelPendingMemory() }
            }
        )
    }

    private var destructivePrompt: DestructivePrompt? {
        if !model.memory.pendingForget.isEmpty {
            return .forget(model.memory.pendingForget)
        }
        if model.memory.pendingClearAll {
            return .clearAll
        }
        return nil
    }

    private var destructiveBinding: Binding<Bool> {
        Binding(
            get: { destructivePrompt != nil },
            set: { isPresented in
                if !isPresented {
                    model.memory.cancelForget()
                    model.memory.cancelClearAll()
                }
            }
        )
    }

    private var destructiveTitle: String {
        if !model.memory.pendingForget.isEmpty {
            return String(localized: "Забыть воспоминания?")
        }
        return String(localized: "Очистить всю память?")
    }
}

// MARK: - Modifiers

extension View {
    func modelAlerts(_ model: ChatModel) -> some View {
        modifier(ModelAlerts(model: model))
    }

    func memoryDialogs(_ model: ChatModel) -> some View {
        modifier(MemoryDialogs(model: model))
    }
}
