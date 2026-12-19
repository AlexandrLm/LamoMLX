import SwiftUI

/// One quantization in the family's variant list.
///
/// Two short lines on the leading edge (precision, then what it is for) and
/// one trailing slot that always says the next step in words: download,
/// choose, or that the variant is already active. Labels replace glyphs, so
/// the list needs no legend. Deleting lives behind the card's edit mode and
/// the long-press menu, keeping a destructive control out of the resting
/// layout.
struct ModelRow: View {
    let variant: ModelVariant
    let state: ModelLibrary.ModelState
    /// The variant the chat uses. Only shown as active once it is on device.
    let isSelected: Bool
    let isEditing: Bool
    let isSelectionEnabled: Bool
    let canDelete: Bool
    let canDownload: Bool
    let onSelect: () -> Void
    let onDownload: () -> Void
    let onDelete: () -> Void
    /// Cancels a queued or running download.
    var onCancel: () -> Void = {}
    /// Device fit, shown under the size when the variant is tight or too
    /// large for this device.
    var fitNote: ModelFitNote?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if isEditing {
                deleteToggle
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }

            details

            Spacer(minLength: 8)

            trailing
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .background(isActive ? LAMColor.wash(LAMColor.accent) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelectionEnabled, !isEditing {
                onSelect()
            }
        }
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
        .animation(.easeOut(duration: 0.18), value: isEditing)
        .animation(.easeOut(duration: 0.18), value: isActive)
    }

    // MARK: - Leading

    private var details: some View {
        detailsContent
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            .accessibilityAction {
                if isSelectionEnabled, !isEditing {
                    onSelect()
                }
            }
    }

    private var detailsContent: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(variant.shortTitle)
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)

                if variant.isRecommended {
                    LAMBadge(
                        text: String(localized: "Рекомендуем"),
                        tint: LAMColor.accent,
                        fill: .tinted(LAMColor.accent),
                        borderTint: .clear,
                        size: .compact,
                        tracking: 0.3
                    )
                }
            }

            // What it is for, then what it costs. Heavy checkpoints tint the
            // size instead of adding a warning glyph that needs a legend.
            HStack(spacing: 5) {
                Text(variant.note)
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(-1)

                Text(verbatim: "·")
                    .foregroundStyle(LAMColor.textTertiary)

                Text(variant.approximateSize)
                    .foregroundStyle(variant.isHeavy ? LAMColor.warning : LAMColor.textTertiary)
                    .monospacedDigit()
                    .fixedSize()
            }
            .font(.system(.caption))

            if let fitNote {
                Label(fitNote.text, systemImage: fitNote.isBlocking
                    ? "exclamationmark.triangle.fill" : "gauge.with.dots.needle.33percent")
                    .font(.system(.caption2))
                    .foregroundStyle(fitNote.isBlocking ? LAMColor.warning : LAMColor.textTertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// iOS edit-mode style: a red minus only where there is something to
    /// delete; other rows keep the same inset so titles stay aligned.
    @ViewBuilder
    private var deleteToggle: some View {
        if hasCachedFiles {
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 20))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, LAMColor.danger)
                    .frame(width: 22, height: 22)
                    .padding(8)
                    .contentShape(Rectangle())
                    .padding(-8)
            }
            .buttonStyle(LAMPressableStyle(scale: 0.9))
            .disabled(!canDelete)
            .opacity(canDelete ? 1 : 0.4)
            .accessibilityLabel(String(localized: "Удалить \(variant.title)"))
        } else {
            Color.clear
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Trailing

    @ViewBuilder
    private var trailing: some View {
        if case .downloading(let progress) = state {
            HStack(spacing: 6) {
                ProgressRing(value: progress)

                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
                    .monospacedDigit()

                cancelButton
            }
        } else if case .queued = state {
            HStack(spacing: 6) {
                Text(String(localized: "В очереди"))
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(LAMColor.textTertiary)

                cancelButton
            }
        } else if isActive {
            Label(String(localized: "Активна"), systemImage: "checkmark")
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(LAMColor.accent)
                .labelStyle(.titleAndIcon)
        } else if isEditing {
            // Edit mode is only about removing files; hide the other actions
            // the way iOS hides row accessories while editing.
            EmptyView()
        } else if isDownloaded {
            Button(String(localized: "Выбрать"), action: onSelect)
                .buttonStyle(RowActionStyle(prominent: true))
                .disabled(!isSelectionEnabled)
        } else {
            Button(downloadLabel, action: onDownload)
                .buttonStyle(RowActionStyle())
                .disabled(!canDownload)
        }
    }

    private var cancelButton: some View {
        Button(action: onCancel) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(LAMColor.textTertiary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Отменить скачивание \(variant.title)"))
    }

    /// Shared by the long-press menu; mirrors the visible controls.
    @ViewBuilder
    private var menuItems: some View {
        if isDownloaded && !isSelected {
            Button {
                onSelect()
            } label: {
                Label(String(localized: "Выбрать"), systemImage: "checkmark.circle")
            }
            .disabled(!isSelectionEnabled)
        }

        if isDownloadable {
            Button {
                onDownload()
            } label: {
                Label(downloadLabel, systemImage: "arrow.down.circle")
            }
            .disabled(!canDownload)
        }

        Link(destination: variant.hfURL) {
            Label(String(localized: "Открыть на Hugging Face"), systemImage: "arrow.up.right")
        }

        if hasCachedFiles {
            Divider()

            Button(role: .destructive) {
                onDelete()
            } label: {
                Label(String(localized: "Удалить"), systemImage: "trash")
            }
            .disabled(!canDelete)
        }
    }

    // MARK: - State

    /// Active means "the chat runs on this": selected and on device. A
    /// selected variant that is not downloaded yet just offers the download.
    private var isActive: Bool {
        isSelected && isDownloaded
    }

    private var isDownloaded: Bool {
        if case .downloaded = state {
            return true
        }
        return false
    }

    private var isDownloadable: Bool {
        switch state {
        case .notDownloaded, .partial:
            return true
        case .queued, .downloading, .downloaded:
            return false
        }
    }

    private var hasCachedFiles: Bool {
        switch state {
        case .downloaded, .partial:
            return true
        case .notDownloaded, .queued, .downloading:
            return false
        }
    }

    private var downloadLabel: String {
        if case .partial = state {
            return String(localized: "Докачать")
        }
        return String(localized: "Скачать")
    }

    private var accessibilityLabel: String {
        let status: String
        if isActive {
            status = String(localized: "активна")
        } else {
            switch state {
            case .notDownloaded:
                status = String(localized: "не скачано")
            case .queued:
                status = String(localized: "в очереди")
            case .downloading:
                status = String(localized: "скачивается")
            case .downloaded:
                status = String(localized: "скачано")
            case .partial:
                status = String(localized: "частично скачано")
            }
        }
        return String(
            localized: "\(variant.title), \(variant.note), \(variant.approximateSize), \(status)"
        )
    }
}

/// How a checkpoint fits this device, for the variant list.
struct ModelFitNote: Equatable {
    let text: String
    /// Even the smallest context does not fit: loading will likely fail.
    let isBlocking: Bool

    /// Nil when the variant comfortably runs the default context.
    static func make(
        for variant: ModelVariant,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> ModelFitNote? {
        let smallest = variant.contextOptions.first ?? ModelCatalog.defaultContextTokens
        guard variant.fitsInMemory(contextTokens: smallest, physicalMemory: physicalMemory)
        else {
            return ModelFitNote(
                text: String(localized: "Слишком большая для этого устройства"),
                isBlocking: true)
        }
        let safe = variant.maxSafeContextTokens(physicalMemory: physicalMemory)
        guard safe < ModelCatalog.defaultContextTokens else { return nil }
        return ModelFitNote(
            text: String(localized: "Поместится с контекстом до \(safe / 1024)K"),
            isBlocking: false)
    }
}

/// Small determinate ring for an inline download.
struct ProgressRing: View {
    let value: Double

    var body: some View {
        let fraction = min(max(value.isFinite ? value : 0, 0), 1)

        ZStack {
            Circle()
                .stroke(LAMColor.border, lineWidth: 2)

            Circle()
                .trim(from: 0, to: fraction)
                .stroke(LAMColor.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: fraction)
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

/// Small capsule for the one action a row offers. Lighter than the shared
/// secondary button so a column of them does not dominate the list;
/// `prominent` tints it for "choose", the action that changes the chat.
struct RowActionStyle: ButtonStyle {
    var prominent = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.footnote, weight: .semibold))
            .foregroundStyle(prominent ? LAMColor.accent : LAMColor.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(
                    prominent ? LAMColor.wash(LAMColor.accent) : LAMColor.surfaceMuted
                )
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

#if DEBUG
    #Preview("Состояния варианта") {
        let noop = {}
        ScrollView {
            CardSurface {
                VStack(spacing: 0) {
                    ModelRow(
                        variant: .fourBit, state: .downloaded, isSelected: true, isEditing: false,
                        isSelectionEnabled: false, canDelete: true, canDownload: true,
                        onSelect: noop, onDownload: noop, onDelete: noop)
                    LAMDivider().padding(.leading, 16)
                    ModelRow(
                        variant: .optiQ4Bit, state: .downloaded, isSelected: false, isEditing: false,
                        isSelectionEnabled: true, canDelete: true, canDownload: true,
                        onSelect: noop, onDownload: noop, onDelete: noop)
                    LAMDivider().padding(.leading, 16)
                    ModelRow(
                        variant: .fiveBit, state: .downloading(0.42), isSelected: false, isEditing: false,
                        isSelectionEnabled: false, canDelete: false, canDownload: false,
                        onSelect: noop, onDownload: noop, onDelete: noop)
                    LAMDivider().padding(.leading, 16)
                    ModelRow(
                        variant: .sixBit, state: .partial, isSelected: false, isEditing: false,
                        isSelectionEnabled: false, canDelete: true, canDownload: true,
                        onSelect: noop, onDownload: noop, onDelete: noop)
                    LAMDivider().padding(.leading, 16)
                    ModelRow(
                        variant: .textBF16, state: .notDownloaded, isSelected: false, isEditing: false,
                        isSelectionEnabled: false, canDelete: false, canDownload: true,
                        onSelect: noop, onDownload: noop, onDelete: noop)
                }
            }
            .padding(16)

            CardSurface {
                VStack(spacing: 0) {
                    ModelRow(
                        variant: .fourBit, state: .downloaded, isSelected: true, isEditing: true,
                        isSelectionEnabled: false, canDelete: true, canDownload: true,
                        onSelect: noop, onDownload: noop, onDelete: noop)
                    LAMDivider().padding(.leading, 16)
                    ModelRow(
                        variant: .eightBit, state: .notDownloaded, isSelected: false, isEditing: true,
                        isSelectionEnabled: false, canDelete: false, canDownload: true,
                        onSelect: noop, onDownload: noop, onDelete: noop)
                }
            }
            .padding(.horizontal, 16)
        }
        .background(Color.screenBackground)
    }
#endif
