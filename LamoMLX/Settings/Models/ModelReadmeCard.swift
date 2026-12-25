import SwiftUI

/// Compact README teaser for the model family screen. The full model card
/// stays one tap away in a sheet and is never fetched until the screen opens.
struct ModelReadmeCard: View {
    let family: ModelFamily

    @State private var state: LoadState = .loading
    @State private var showsReader = false

    private enum LoadState: Equatable {
        case loading
        case loaded(HFReadmeDocument)
        case missing
        case failed
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 10) {
                header

                switch state {
                case .loading:
                    loadingRow
                case .loaded(let document):
                    loadedContent(document)
                case .missing:
                    message(String(localized: "У модели нет README на Hugging Face."))
                case .failed:
                    failedRow
                }
            }
            .padding(16)
        }
        .task(id: family.hfURL) {
            await load(refresh: false)
        }
        .sheet(isPresented: $showsReader) {
            if case .loaded(let document) = state {
                ModelReadmeSheet(
                    title: family.title,
                    document: document,
                    hfURL: family.hfURL
                )
            }
        }
        .lamAnimation(LAMMotion.fade, value: state)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "doc.richtext")
                .font(LAMFont.icon(.regular))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "README модели"))
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)

                Text(String(localized: "С карточки Hugging Face"))
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
            }

            Spacer(minLength: 8)

            if case .loaded(let document) = state, !document.markdown.isEmpty {
                Button {
                    showsReader = true
                } label: {
                    Text(String(localized: "Читать"))
                }
                .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                .accessibilityHint(String(localized: "Открыть README модели"))
            }
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 8) {
            LAMActivityDots(dotCount: 4, diameter: 3.2, spacing: 2.5, active: true)

            Text(String(localized: "Загружаю README…"))
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textTertiary)

            Spacer(minLength: 0)
        }
        .frame(minHeight: 22)
    }

    @ViewBuilder
    private func loadedContent(_ document: HFReadmeDocument) -> some View {
        if document.preview.isEmpty {
            message(String(localized: "У модели нет README на Hugging Face."))
        } else {
            Text(document.preview)
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textSecondary)
                .lineSpacing(2)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(
                    String(localized: "Превью README: \(document.preview)")
                )
        }
    }

    private var failedRow: some View {
        HStack(alignment: .center, spacing: 8) {
            message(String(localized: "Не удалось загрузить README."))

            Button(String(localized: "Повторить")) {
                Task {
                    await load(refresh: true)
                }
            }
            .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(LAMFont.note)
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load(refresh: Bool) async {
        if case .loaded = state, !refresh { return }
        state = .loading
        let result = await HFReadmeStore.shared.document(for: family.hfURL, refresh: refresh)
        guard !Task.isCancelled else { return }
        switch result {
        case .available(let document):
            state = document.markdown.isEmpty ? .missing : .loaded(document)
        case .missing:
            state = .missing
        case .failed:
            state = .failed
        }
    }
}

/// Full README on a roomy sheet. The model card is rendered with the app's
/// own Markdown renderer; the mini-app probe is off so code samples in the
/// README never turn into launchable mini apps.
private struct ModelReadmeSheet: View {
    let title: String
    let document: HFReadmeDocument
    let hfURL: URL

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FormattedText(
                        text: document.markdown,
                        compact: true,
                        suppressesMiniApp: true
                    )

                    if document.isTruncated {
                        LAMBanner(
                            role: .info,
                            message: String(
                                localized:
                                    "README показан не полностью — продолжение на Hugging Face."
                            ))
                    }

                    Link(destination: hfURL) {
                        HStack(spacing: 6) {
                            Text(String(localized: "Открыть на Hugging Face"))
                                .font(LAMFont.label)
                            Image(systemName: "arrow.up.right")
                                .font(LAMFont.icon(.small, .bold))
                        }
                        .foregroundStyle(LAMColor.link)
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(Color.screenBackground.ignoresSafeArea())
            .navigationTitle(title)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheetCloseToolbar()
        }
        .largeSheetChrome()
    }
}

#if DEBUG
    #Preview("README модели") {
        ScrollView {
            ModelReadmeCard(family: ModelCatalog.families[0])
                .padding(16)
        }
        .background(Color.screenBackground)
    }
#endif
