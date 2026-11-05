import SwiftUI

@MainActor
struct MemoryDetailView: View {
    let model: ChatModel
    @Environment(\.dismiss) private var dismiss

    @State private var draft: MemoryItem
    @State private var tagsText: String
    @State private var sources: [MemorySource] = []
    @State private var showsDelete = false
    @State private var isSaving = false

    init(model: ChatModel, item: MemoryItem) {
        self.model = model
        _draft = State(initialValue: item)
        _tagsText = State(initialValue: item.tags.joined(separator: ", "))
    }

    var body: some View {
        SettingsScreen(title: String(localized: "Воспоминание")) {
            VStack(spacing: 12) {
                editorCard
                metadataCard
                sourcesCard
                actionsCard
            }
        }
        .task {
            sources = await model.memory.sources(for: draft.id)
        }
        .confirmationDialog(
            String(localized: "Удалить воспоминание?"),
            isPresented: $showsDelete,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Удалить"), role: .destructive) {
                Task {
                    await model.memory.delete(id: draft.id)
                    dismiss()
                }
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text(String(localized: "Его нельзя восстановить. История чатов останется."))
        }
    }

    private var editorCard: some View {
        SettingsCard(
            title: String(localized: "Текст"),
            icon: "text.alignleft",
            subtitle: draft.status == .active ? nil : draft.status.title
        ) {
            TextEditor(text: $draft.text)
                .font(LAMFont.body(14))
                .frame(minHeight: 130)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(LAMColor.surfaceMuted, in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(LAMColor.border, lineWidth: 0.75)
                )

            Picker(String(localized: "Вид"), selection: $draft.kind) {
                Text(String(localized: "Факт")).tag(MemoryKind.semantic)
                Text(String(localized: "Событие")).tag(MemoryKind.episodic)
            }
            .pickerStyle(.segmented)

            TextField(String(localized: "Теги через запятую"), text: $tagsText)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
        }
    }

    private var metadataCard: some View {
        SettingsCard(title: String(localized: "Оценка"), icon: "slider.horizontal.3", subtitle: nil) {
            sliderRow(
                title: String(localized: "Важность"),
                value: $draft.importance,
                tint: LAMColor.accent)
            sliderRow(
                title: String(localized: "Уверенность"),
                value: $draft.confidence,
                tint: LAMColor.textSecondary)

            Toggle(String(localized: "Закрепить"), isOn: $draft.userPinned)
                .font(LAMFont.body(14))
                .tint(LAMColor.accent)

            if draft.needsReview {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        String(localized: "Спорное воспоминание. Проверьте текст перед использованием."),
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.warning)

                    Button {
                        Task {
                            await model.memory.markReviewed(id: draft.id)
                            draft.needsReview = false
                        }
                    } label: {
                        Label(
                            String(localized: "Отметить проверенным"),
                            systemImage: "checkmark.circle")
                            .font(LAMFont.label(12))
                            .foregroundStyle(LAMColor.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(LAMColor.accent.opacity(0.10), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(
                                    LAMColor.accent.opacity(0.28), lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var sourcesCard: some View {
        SettingsCard(
            title: String(localized: "Источники"),
            icon: "link",
            subtitle: "\(sources.count.formatted())"
        ) {
            if sources.isEmpty {
                Text(String(localized: "Источник не записан."))
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textTertiary)
            } else {
                ForEach(sources) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("«\(source.quote)»")
                            .font(LAMFont.body(13))
                            .foregroundStyle(LAMColor.textSecondary)
                            .lineLimit(3)
                        Text(source.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(LAMFont.micro(9))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    if source.id != sources.last?.id { LAMDivider() }
                }
            }
        }
    }

    private var actionsCard: some View {
        SettingsCard(title: String(localized: "Действия"), icon: "ellipsis.circle", subtitle: nil) {
            Button {
                Task { await save() }
            } label: {
                HStack {
                    Text(isSaving ? String(localized: "Сохраняю…") : String(localized: "Сохранить изменения"))
                    Spacer()
                    Image(systemName: "checkmark")
                }
                .font(LAMFont.label(14))
                .foregroundStyle(LAMColor.onSignal)
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(LAMColor.signal, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .opacity(canSave ? 1 : 0.45)
            .animation(.easeOut(duration: 0.12), value: canSave)

            Button(role: .destructive) {
                showsDelete = true
            } label: {
                Label(String(localized: "Удалить воспоминание"), systemImage: "trash")
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .opacity(isSaving ? 0.45 : 1)
        }
    }

    private func sliderRow(
        title: String, value: Binding<Double>, tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(LAMFont.body(14))
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(1))))
                    .font(LAMFont.data(11))
                    .foregroundStyle(LAMColor.textSecondary)
            }
            Slider(value: value, in: 0...1)
                .tint(tint)
        }
    }

    private var canSave: Bool {
        !isSaving
            && !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        draft.tags = tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        await model.memory.update(draft)
        sources = await model.memory.sources(for: draft.id)
    }
}
