import SwiftUI

/// Fast checkpoint switcher for the chat toolbar. Installed variants activate
/// in place; a missing one can be downloaded without a detour through Settings.
/// Switching keeps the current transcript; changing weights rebuilds the
/// session behind the chat.
struct ModelPickerView: View {
    let model: ChatModel
    let library: ModelLibrary

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(ModelCatalog.families) { family in
                        familySection(family)
                    }

                    Text(
                        String(
                            localized: "Переключение сохраняет диалог. Модели скачиваются с Hugging Face и работают офлайн."
                        )
                    )
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(LAMColor.background.ignoresSafeArea())
            .navigationTitle(String(localized: "Модель"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Готово")) {
                            dismiss()
                        }
                        .font(.system(.footnote, weight: .medium))
                        .tint(LAMColor.textPrimary)
                    }
                }
                .task {
                    library.refresh()
                }
                .alert(
                    String(localized: "Не получилось"),
                    isPresented: errorBinding
                ) {
                    Button("OK", role: .cancel) {
                        library.clearError()
                    }
                } message: {
                    Text(library.errorMessage ?? String(localized: "Неизвестная ошибка."))
                }
        }
        #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(LAMColor.background)
        #else
            .frame(width: 500, height: 640)
        #endif
    }

    // MARK: - Family

    private func familySection(_ family: ModelFamily) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                CardSectionLabel(title: family.title)

                Text(family.capability)
                    .font(LAMFont.micro(8.5))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)

                Spacer(minLength: 8)

                Text("\(downloadedCount(in: family)) / \(family.variants.count)")
                    .font(LAMFont.micro(9))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.horizontal, 4)

            CardSurface {
                VStack(spacing: 0) {
                    ForEach(Array(family.variants.enumerated()), id: \.element.id) {
                        index, variant in
                        if index > 0 {
                            LAMDivider()
                                .padding(.leading, 42)
                        }

                        variantRow(variant)
                    }
                }
            }
        }
    }

    // MARK: - Variant

    private func variantRow(_ variant: ModelVariant) -> some View {
        let state = library.status(for: variant)
        let isActive = variant.id == model.variant.id
        let isDownloaded = library.isDownloaded(variant)

        return VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    select(variant)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        indicator(isActive: isActive, isDownloaded: isDownloaded)
                            .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(variant.shortTitle)
                                .font(LAMFont.label(13))
                                .foregroundStyle(LAMColor.textPrimary)
                                .lineLimit(1)

                            Text(variant.note)
                                .font(LAMFont.body(11))
                                .foregroundStyle(LAMColor.textSecondary)
                                .lineLimit(1)

                            Text("\(variant.approximateSize) · \(variant.bits)-bit")
                                .font(LAMFont.micro(9))
                                .foregroundStyle(LAMColor.textTertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSelect(variant))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    "\(variant.title), \(variant.approximateSize), \(stateLabel(variant))"
                )
                .accessibilityHint(selectionHint(for: variant))

                action(for: variant, state: state, isActive: isActive)
                    .padding(.top, 1)
            }

            if case .downloading(let progress) = state {
                HStack(spacing: 8) {
                    LAMProgressBar(value: progress)

                    Text("\(Int(progress * 100))%")
                        .font(LAMFont.micro(9))
                        .foregroundStyle(LAMColor.textSecondary)
                        .monospacedDigit()
                }
                .padding(.leading, 26)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .animation(.easeOut(duration: 0.2), value: state)
    }

    @ViewBuilder
    private func indicator(isActive: Bool, isDownloaded: Bool) -> some View {
        if isActive {
            ZStack {
                Circle()
                    .fill(LAMColor.signal)

                Circle()
                    .fill(LAMColor.onSignal)
                    .frame(width: 5, height: 5)
            }
            .frame(width: 16, height: 16)
        } else if isDownloaded {
            Circle()
                .strokeBorder(LAMColor.borderStrong, lineWidth: 1)
                .frame(width: 16, height: 16)
        } else {
            Circle()
                .strokeBorder(
                    LAMColor.border,
                    style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5])
                )
                .frame(width: 16, height: 16)
        }
    }

    @ViewBuilder
    private func action(
        for variant: ModelVariant,
        state: ModelLibrary.ModelState,
        isActive: Bool
    ) -> some View {
        if case .downloading = state {
            EmptyView()
        } else if !library.isDownloaded(variant) {
            Button {
                library.download(variant)
            } label: {
                Text(downloadLabel(for: variant))
            }
            .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            .disabled(!canDownload)
            .accessibilityHint(String(localized: "Скачать чекпойнт с Hugging Face"))
        } else if isActive {
            Text(String(localized: "Активна"))
                .font(LAMFont.micro(8.5))
                .tracking(0.9)
                .textCase(.uppercase)
                .foregroundStyle(LAMColor.textTertiary)
                .padding(.top, 3)
                .fixedSize()
        }
    }

    // MARK: - State

    private var canDownload: Bool {
        library.activeDownloadID == nil && !model.isBusy
    }

    private func canSelect(_ variant: ModelVariant) -> Bool {
        library.isDownloaded(variant)
            && variant.id != model.variant.id
            && !model.isGenerating
            && !model.isBusy
    }

    private func downloadedCount(in family: ModelFamily) -> Int {
        family.variants.count { library.isDownloaded($0) }
    }

    private func downloadLabel(for variant: ModelVariant) -> String {
        if library.status(for: variant) == .partial {
            return String(localized: "Продолжить")
        }
        return String(localized: "Скачать")
    }

    private func stateLabel(_ variant: ModelVariant) -> String {
        if variant.id == model.variant.id {
            return library.isDownloaded(variant)
                ? String(localized: "активна")
                : String(localized: "выбрана, но не скачана")
        }
        switch library.status(for: variant) {
        case .downloaded:
            return String(localized: "скачана")
        case .downloading(let progress):
            return String(localized: "скачивается, \(Int(progress * 100))%")
        case .partial:
            return String(localized: "скачана частично")
        case .notDownloaded:
            return String(localized: "не скачана")
        }
    }

    private func selectionHint(for variant: ModelVariant) -> String {
        if !library.isDownloaded(variant) {
            return String(localized: "Сначала скачайте модель")
        }
        if variant.id == model.variant.id {
            return String(localized: "Уже выбрана")
        }
        return String(localized: "Выбрать эту модель")
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { library.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    library.clearError()
                }
            }
        )
    }

    // MARK: - Actions

    private func select(_ variant: ModelVariant) {
        guard canSelect(variant) else { return }
        dismiss()
        Task {
            await model.activateVariant(variant)
        }
    }
}

#Preview("Выбор модели") {
    ModelPickerView(model: .preview(), library: ModelLibrary())
        .frame(width: 500, height: 640)
}
