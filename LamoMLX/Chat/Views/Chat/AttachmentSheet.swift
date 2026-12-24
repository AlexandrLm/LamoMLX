import SwiftUI

#if os(iOS)
    import Photos
#endif

/// What the composer opens once the attachment sheet has closed. System
/// pickers cannot be presented over the sheet, so the sheet only records
/// the choice and dismisses itself.
enum AttachmentSheetAction: Equatable {
    case camera
    case photos
    case files
}

/// The "+" menu of the composer: on iOS a bottom sheet with the camera and
/// the newest photos in one row, then sources and tool toggles; on macOS the
/// same rows in a popover.
struct AttachmentSheet: View {
    let canPickPhoto: Bool
    let canPickFile: Bool
    let photoSelectionLimit: Int
    /// Why some sources are off right now (a running answer, limits).
    let notice: String?
    let networkToolsEnabled: Bool
    /// Whether a search service is set up; links and weather work without it.
    let canSearch: Bool
    let onSetNetworkTools: (Bool) -> Void
    let onAction: (AttachmentSheetAction) -> Void
    /// Bytes of the photos chosen in the strip, in selection order, and the
    /// number that could not be read.
    let onAttachPhotos: ([Data], Int) -> Void

    @Environment(\.dismiss) private var dismiss

    #if os(iOS)
        @State private var library = RecentPhotoLibrary()
        @State private var selection: [String] = []
        @State private var isAttaching = false
    #endif

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            #if os(iOS)
                if showsStrip {
                    RecentPhotosStrip(
                        library: library,
                        showsCamera: CameraCapture.isAvailable,
                        isEnabled: canPickPhoto && !isAttaching,
                        selection: $selection,
                        selectionLimit: photoSelectionLimit,
                        onCamera: { choose(.camera) },
                        onAllPhotos: { choose(.photos) }
                    )
                    .padding(.horizontal, -16)
                }
            #endif

            sourcesCard
            toolsCard

            if let notice {
                Text(notice)
                    .font(LAMFont.label(12))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            #if os(iOS)
                if !selection.isEmpty {
                    attachSelectionButton
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            #endif
        }
        .padding(16)
        #if os(iOS)
            .lamAnimation(.snappy(duration: 0.25), value: selection.isEmpty)
            .task { library.refresh() }
            .onChange(of: canPickPhoto) { _, canPick in
                if !canPick { selection = [] }
            }
        #endif
    }

    // MARK: - Sections

    private var sourcesCard: some View {
        VStack(spacing: 0) {
            #if os(iOS)
                // Without the strip the camera keeps its own row.
                if !showsStrip, CameraCapture.isAvailable {
                    optionRow(
                        title: String(localized: "Камера"),
                        subtitle: nil,
                        systemImage: "camera",
                        isEnabled: canPickPhoto
                    ) { choose(.camera) }
                    LAMDivider().padding(.leading, 52)
                }
            #endif

            optionRow(
                title: String(localized: "Фото"),
                subtitle: String(localized: "Выбрать из галереи"),
                systemImage: "photo.on.rectangle",
                isEnabled: canPickPhoto
            ) { choose(.photos) }

            LAMDivider().padding(.leading, 52)

            optionRow(
                title: String(localized: "Файлы"),
                subtitle: String(localized: "PDF, текст и код"),
                systemImage: "doc",
                isEnabled: canPickFile
            ) { choose(.files) }
        }
        .lamSurface(cardShape, fill: LAMColor.surface)
        .clipShape(cardShape)
    }

    private var toolsCard: some View {
        Toggle(
            isOn: Binding(
                get: { networkToolsEnabled },
                set: { onSetNetworkTools($0) }
            )
        ) {
            rowLabel(
                title: canSearch
                    ? String(localized: "Поиск в интернете")
                    : String(localized: "Сетевые инструменты"),
                subtitle: canSearch
                    ? String(localized: "Поиск, страницы и погода")
                    : String(localized: "Страницы и погода"),
                systemImage: "globe"
            )
        }
        .tint(LAMColor.accent)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .lamSurface(cardShape, fill: LAMColor.surface)
    }

    // MARK: - Rows

    private func optionRow(
        title: String,
        subtitle: String?,
        systemImage: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            rowLabel(title: title, subtitle: subtitle, systemImage: systemImage)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(
            LAMPressableStyle(highlight: LAMColor.wash(LAMColor.textPrimary, 0.06))
        )
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }

    private func rowLabel(
        title: String,
        subtitle: String?,
        systemImage: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(LAMColor.textPrimary)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LAMFont.body(16))
                    .foregroundStyle(LAMColor.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(LAMFont.label(12))
                        .foregroundStyle(LAMColor.textTertiary)
                }
            }
        }
    }

    private func choose(_ action: AttachmentSheetAction) {
        onAction(action)
        dismiss()
    }

    // MARK: - Recent photos

    #if os(iOS)
        /// The strip is worth a row only when it has something besides a tile
        /// that leads nowhere: the camera, or photos (or the way to them).
        private var showsStrip: Bool {
            CameraCapture.isAvailable
                || library.access == .granted
                || library.access == .notDetermined
        }

        private var attachSelectionButton: some View {
            Button {
                attachSelection()
            } label: {
                HStack(spacing: 8) {
                    if isAttaching {
                        ProgressView()
                            .controlSize(.small)
                            .tint(LAMColor.onSignal)
                    }
                    Text(String(localized: "Прикрепить: \(selection.count)"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(LAMPrimaryButtonStyle())
            .disabled(isAttaching)
        }

        private func attachSelection() {
            let byID = Dictionary(
                library.assets.map { ($0.localIdentifier, $0) },
                uniquingKeysWith: { first, _ in first })
            let chosen = selection.compactMap { byID[$0] }
            isAttaching = true
            Task {
                var images: [Data] = []
                for asset in chosen {
                    if let data = await RecentPhotoLibrary.imageData(for: asset) {
                        images.append(data)
                    }
                }
                isAttaching = false
                onAttachPhotos(images, chosen.count - images.count)
                dismiss()
            }
        }
    #endif
}
