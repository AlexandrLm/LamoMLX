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

/// The "+" menu of the composer: the newest photos, then where else to take an
/// attachment from, then the web switch. A bottom sheet on iOS, a popover on
/// macOS, where there is no photo grid.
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
    /// Nil when the agent is switched off for the whole app.
    var agent: AgentSwitch?
    let onAction: (AttachmentSheetAction) -> Void
    /// Bytes of the photos chosen in the grid, in selection order, and the
    /// number that could not be read.
    let onAttachPhotos: ([Data], Int) -> Void

    struct AgentSwitch {
        let isOn: Bool
        let isLocked: Bool
        let set: (Bool) -> Void
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    #if os(iOS)
        @State private var library = RecentPhotoLibrary()
        @State private var selection: [String] = []
        @State private var isAttaching = false
    #endif

    private let cardShape = RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: LAMSpace.cards) {
            header

            #if os(iOS)
                recentPhotos
            #endif

            sources
            if let agent {
                agentCard(agent)
            }
            bottomRow

            if let notice {
                Text(notice)
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .padding(LAMSpace.screen)
        #if os(iOS)
            .lamAnimation(LAMMotion.move, value: selection.isEmpty)
            .lamAnimation(LAMMotion.move, value: library.access)
            .task { library.refresh() }
            .onChange(of: canPickPhoto) { _, canPick in
                if !canPick { selection = [] }
            }
        #endif
    }

    // MARK: - Sections

    private var header: some View {
        HStack(spacing: 8) {
            DotMatrixHeading(text: String(localized: "Добавить"))
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            #if os(iOS)
                if !selection.isEmpty {
                    Text("\(selection.count) из \(photoSelectionLimit)")
                        .font(LAMFont.data)
                        .foregroundStyle(LAMColor.textSecondary)
                        .contentTransition(.numericText())
                        .transition(.opacity)
                }
            #endif
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
    }

    private var sources: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))

        return layout {
            #if os(iOS)
                if CameraCapture.isAvailable {
                    AttachmentSourceTile(
                        icon: .camera,
                        title: String(localized: "Камера"),
                        subtitle: String(localized: "Снять сейчас")
                    ) { choose(.camera) }
                    .disabled(!canPickPhoto)
                }
            #endif

            AttachmentSourceTile(
                icon: .photo,
                title: String(localized: "Фото"),
                subtitle: String(localized: "Вся галерея")
            ) { choose(.photos) }
            .disabled(!canPickPhoto)

            AttachmentSourceTile(
                icon: .file,
                title: String(localized: "Файлы"),
                subtitle: String(localized: "PDF, текст, код")
            ) { choose(.files) }
            .disabled(!canPickFile)
        }
        // Tiles of one row are as tall as the tallest of them.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Chosen photos put the button in place of the web switch. The sheet keeps
    /// its height, so the photos stay under the finger.
    @ViewBuilder
    private var bottomRow: some View {
        #if os(iOS)
            let isChoosing = !selection.isEmpty
            webCard
                .opacity(isChoosing ? 0 : 1)
                .allowsHitTesting(!isChoosing)
                .accessibilityHidden(isChoosing)
                .overlay {
                    if isChoosing {
                        attachSelectionButton
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }
                }
        #else
            webCard
        #endif
    }

    private var webCard: some View {
        switchCard(
            icon: .globe,
            title: canSearch
                ? String(localized: "Поиск в интернете")
                : String(localized: "Сетевые инструменты"),
            subtitle: canSearch
                ? String(localized: "Поиск, страницы и погода")
                : String(localized: "Страницы и погода"),
            isOn: networkToolsEnabled,
            set: onSetNetworkTools)
    }

    private func agentCard(_ agent: AgentSwitch) -> some View {
        switchCard(
            icon: .code,
            title: String(localized: "Агент"),
            subtitle: String(localized: "Создаёт и правит мини-приложения"),
            isOn: agent.isOn,
            set: agent.set)
            .disabled(agent.isLocked)
    }

    private func switchCard(
        icon: DotMatrixIcon.Name, title: String, subtitle: String, isOn: Bool,
        set: @escaping (Bool) -> Void
    ) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) {
            cardLabel(
                icon: icon,
                tint: isOn ? LAMColor.accent : LAMColor.textTertiary,
                title: title,
                subtitle: subtitle
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .tint(LAMColor.accent)
        .padding(14)
        .lamSurface(cardShape, fill: LAMColor.surface)
        .lamAnimation(LAMMotion.fade, value: isOn)
        .sensoryFeedback(.selection, trigger: isOn)
    }

    private func cardLabel(
        icon: DotMatrixIcon.Name,
        tint: Color = LAMColor.textPrimary,
        title: String,
        subtitle: String
    ) -> some View {
        HStack(spacing: 14) {
            DotMatrixIcon(name: icon, color: tint)
                .frame(width: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)
                Text(subtitle)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textSecondary)
            }
        }
    }

    private func choose(_ action: AttachmentSheetAction) {
        onAction(action)
        dismiss()
    }

    // MARK: - Recent photos

    #if os(iOS)
        /// Nothing at all when access is denied: the gallery tile below opens
        /// the system picker, which needs no permission.
        @ViewBuilder
        private var recentPhotos: some View {
            switch library.access {
            case .granted where !library.assets.isEmpty:
                RecentPhotosGrid(
                    assets: library.assets,
                    isEnabled: canPickPhoto && !isAttaching,
                    selection: $selection,
                    selectionLimit: photoSelectionLimit
                )
                // The grid runs from edge to edge of the sheet.
                .padding(.horizontal, -LAMSpace.screen)
                .transition(.opacity)
            case .notDetermined:
                Button {
                    Task { await library.requestAccess() }
                } label: {
                    HStack(spacing: 8) {
                        cardLabel(
                            icon: .photo,
                            title: String(localized: "Показать последние фото"),
                            subtitle: String(localized: "Выбирайте снимки прямо здесь")
                        )
                        Spacer(minLength: 0)
                        LAMDisclosureIndicator()
                    }
                    .padding(14)
                    .lamSurface(cardShape, fill: LAMColor.surface)
                    .contentShape(cardShape)
                }
                .buttonStyle(.lamCard)
                .disabled(!canPickPhoto)
                .opacity(canPickPhoto ? 1 : LAMOpacity.disabled)
            default:
                EmptyView()
            }
        }

        private var attachSelectionButton: some View {
            Button {
                attachSelection()
            } label: {
                HStack(spacing: 8) {
                    if isAttaching {
                        LAMActivityDots(
                            dotCount: 3, diameter: 2.5, spacing: 2.5, active: true,
                            tint: LAMColor.onSignal)
                    }
                    Text(String(localized: "Прикрепить: \(selection.count)"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(LAMPrimaryButtonStyle(size: .large))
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
