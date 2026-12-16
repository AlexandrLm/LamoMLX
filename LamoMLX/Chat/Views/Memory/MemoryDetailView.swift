import SwiftUI

@MainActor
struct MemoryDetailView: View {
    let model: ChatModel
    @Environment(\.dismiss) private var dismiss

    private enum Field: Hashable {
        case text
        case tags
    }

    @State private var draft: MemoryItem
    @State private var tagsText: String
    @State private var sources: [MemorySource] = []
    @State private var showsDelete = false
    @State private var isSaving = false
    @FocusState private var focusedField: Field?

    init(model: ChatModel, item: MemoryItem) {
        self.model = model
        _draft = State(initialValue: item)
        _tagsText = State(initialValue: item.tags.joined(separator: ", "))
    }

    var body: some View {
        SettingsScreen(title: String(localized: "Воспоминание")) {
            VStack(spacing: 10) {
                editorCard
                metadataCard
                sourcesCard
                actionsCard
            }
        }
        .keyboardDoneToolbar {
            focusedField = nil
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

    // MARK: - Editor

    private var editorCard: some View {
        SettingsCard(
            title: String(localized: "Текст"),
            icon: "text.alignleft",
            subtitle: draft.status == .active ? nil : draft.status.title
        ) {
            TextEditor(text: $draft.text)
                .font(LAMFont.body(14))
                .foregroundStyle(LAMColor.textPrimary)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .focused($focusedField, equals: .text)
                .frame(minHeight: 130)
                .padding(10)
                .lamSurface(
                    RoundedRectangle(cornerRadius: 10, style: .continuous),
                    fill: LAMColor.surfaceMuted,
                    border: focusedField == .text
                        ? LAMColor.borderStrong : LAMColor.border,
                    borderWidth: focusedField == .text ? 1 : 0.75
                )

            HStack(spacing: 6) {
                kindChip(String(localized: "Факт"), value: .semantic)
                kindChip(String(localized: "Событие"), value: .episodic)
                Spacer(minLength: 0)
            }

            HStack(spacing: 7) {
                Image(systemName: "number")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(LAMColor.textTertiary)

                TextField(String(localized: "Теги через запятую"), text: $tagsText)
                    .textFieldStyle(.plain)
                    .font(LAMFont.body(13))
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .tags)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .lamSurface(
                RoundedRectangle(cornerRadius: 10, style: .continuous),
                fill: LAMColor.surfaceMuted,
                border: focusedField == .tags
                    ? LAMColor.borderStrong : LAMColor.border,
                borderWidth: focusedField == .tags ? 1 : 0.75
            )
        }
    }

    private func kindChip(_ title: String, value: MemoryKind) -> some View {
        let isSelected = draft.kind == value

        return Button {
            draft.kind = value
        } label: {
            LAMChoiceChip(title: title, isSelected: isSelected)
        }
        .buttonStyle(LAMPressableStyle(scale: 0.97))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Metadata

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

            LAMDivider()

            SettingsToggleRow(
                title: String(localized: "Закрепить"),
                isOn: $draft.userPinned
            )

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
                    .buttonStyle(LAMPressableStyle(scale: 0.98))
                }
            }
        }
    }

    // MARK: - Sources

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

    // MARK: - Actions

    private var actionsCard: some View {
        SettingsCard(title: String(localized: "Действия"), icon: "ellipsis.circle", subtitle: nil) {
            Button {
                Task { await save() }
            } label: {
                HStack(spacing: 6) {
                    Text(isSaving ? String(localized: "Сохраняю…") : String(localized: "Сохранить изменения"))
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(LAMPrimaryButtonStyle())
            .disabled(!canSave)
            .lamAnimation(.easeOut(duration: 0.12), value: canSave)

            Button(role: .destructive) {
                showsDelete = true
            } label: {
                Label(String(localized: "Удалить воспоминание"), systemImage: "trash")
            }
            .buttonStyle(LAMDangerButtonStyle())
            .disabled(isSaving)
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
                Text(LAMFormat.decimal(value.wrappedValue))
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
