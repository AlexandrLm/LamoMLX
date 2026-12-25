import SwiftUI

// MARK: - Text

extension View {
    /// A quiet label over or beside a value: a tile name, a live state.
    func lamCaption() -> some View {
        font(LAMFont.caption.weight(.medium))
    }
}

// MARK: - Disclosure

/// The arrow of a tappable row. Without a state it points to the next screen;
/// with one it points down and turns over when the row is open.
struct LAMDisclosureIndicator: View {
    var isExpanded: Bool?

    var body: some View {
        Image(systemName: isExpanded == nil ? "chevron.right" : "chevron.down")
            .font(LAMFont.icon(.small, .semibold))
            .foregroundStyle(LAMColor.textTertiary)
            .rotationEffect(.degrees(isExpanded == true ? 180 : 0))
            .accessibilityHidden(true)
    }
}

// MARK: - Layout

/// A row that turns into a column at the accessibility text sizes, where a
/// label and its value no longer fit side by side.
struct LAMAdaptiveStack<Content: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))

        layout { content }
    }
}

// MARK: - Fields

extension View {
    /// The box of a text field or an editor on a screen.
    func lamField(isFocused: Bool = false) -> some View {
        lamPanel(
            fill: LAMColor.surface,
            border: isFocused ? LAMColor.accent : LAMColor.border,
            borderWidth: isFocused ? LAMStroke.selected : LAMStroke.hairline
        )
        .lamAnimation(LAMMotion.fade, value: isFocused)
    }
}

/// A name and a long text: a note, a pasted source.
struct LAMTextForm<Footer: View>: View {
    @Binding var title: String
    @Binding var text: String
    let textPrompt: String
    @ViewBuilder let footer: Footer

    private enum Field { case title, text }
    @FocusState private var focus: Field?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LAMSpace.cards) {
                TextField(
                    String(localized: "Название"), text: $title,
                    prompt: Text("Название").foregroundStyle(LAMColor.textTertiary)
                )
                    .textFieldStyle(.plain)
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)
                    .focused($focus, equals: .title)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .lamField(isFocused: focus == .title)

                LAMTextEditor(text: $text, prompt: textPrompt, minHeight: 280)
                    .focused($focus, equals: .text)
                    .lamField(isFocused: focus == .text)

                footer
            }
            .padding(LAMSpace.screen)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(LAMColor.background)
    }
}

/// `TextEditor` with a prompt, on the same insets as a text field.
struct LAMTextEditor: View {
    @Binding var text: String
    let prompt: String
    let minHeight: CGFloat

    var body: some View {
        TextEditor(text: $text)
            .font(LAMFont.row)
            .foregroundStyle(LAMColor.textPrimary)
            .lineSpacing(3)
            .scrollContentBackground(.hidden)
            .frame(minHeight: minHeight)
            // The editor adds about 5 by 8 points of its own.
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .background(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt)
                        .font(LAMFont.row)
                        .foregroundStyle(LAMColor.textTertiary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .accessibilityHidden(true)
                }
            }
    }
}

// MARK: - Segments

/// One choice out of a few short ones, in a row: model precision, builds.
struct LAMSegments<Value: Hashable>: View {
    struct Item: Identifiable {
        let value: Value
        let title: String
        var tint: Color = LAMColor.textSecondary
        /// A dot in the corner, shown while the segment is not selected.
        var mark: Color?
        /// What VoiceOver and the tooltip say instead of a short title.
        var label: String?
        var state = ""

        var id: Value { value }
    }

    let items: [Item]
    let selection: Value
    let onSelect: (Value) -> Void

    private let outline = RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
    private let cell = RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Side by side, the largest text would leave two letters of a title.
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))

        layout {
            ForEach(items) { item in
                segment(item, isSelected: item.value == selection)
            }
        }
        .padding(4)
        .lamSurface(outline, fill: LAMColor.surfaceMuted)
    }

    private func segment(_ item: Item, isSelected: Bool) -> some View {
        Button {
            onSelect(item.value)
        } label: {
            Text(item.title)
                .font(LAMFont.data)
                .foregroundStyle(isSelected ? LAMColor.onSignal : item.tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(isSelected ? LAMColor.signal : .clear, in: cell)
                .overlay(alignment: .topTrailing) {
                    if !isSelected, let mark = item.mark {
                        Circle().fill(mark).frame(width: 4, height: 4)
                            .padding(.top, 4)
                            .padding(.trailing, 6)
                    }
                }
                .contentShape(cell)
        }
        .buttonStyle(.lamText)
        .help(item.label ?? item.title)
        .accessibilityLabel(item.label ?? item.title)
        .accessibilityValue(item.state)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The mark of the chosen row in a list of choices. It leads the row: a slot in
/// front is found faster than a checkmark at the end.
struct LAMRadioMark: View {
    let isSelected: Bool

    var body: some View {
        Circle()
            .fill(isSelected ? LAMColor.accent : .clear)
            .strokeBorder(isSelected ? .clear : LAMColor.borderStrong, lineWidth: 1)
            .overlay {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(LAMFont.icon(.small, .bold))
                        .foregroundStyle(LAMColor.onAccent)
                }
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
    }
}

/// The mark of a row that is on or off on its own. Larger than the radio mark
/// because it is pressed.
struct LAMCheckMark: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            .font(LAMFont.icon(.hero, .regular))
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                isOn ? LAMColor.onAccent : LAMColor.borderStrong,
                isOn ? LAMColor.accent : LAMColor.borderStrong)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}

// MARK: - Actions next to a wide button

/// Round secondary action as tall as the button it stands next to.
struct LAMCircleButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(LAMFont.icon(.regular, .semibold))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 36, height: 36)
                .lamSurface(Circle(), fill: LAMColor.surfaceMuted)
                // A 44 pt target around a 36 pt circle.
                .padding(4)
                .contentShape(Circle())
                .padding(-4)
        }
        .buttonStyle(.lamIcon)
        .opacity(isEnabled ? 1 : LAMOpacity.disabled)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Stands where the wide button would be while there is nothing to press:
/// a download or a queue.
struct LAMStateCapsule<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) { content }
            .font(LAMFont.label)
            .foregroundStyle(LAMColor.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .padding(.horizontal, 12)
            .lamSurface(Capsule(), fill: LAMColor.surfaceMuted)
    }
}

/// Says that the object is in use. Plain text, so it is not taken for a button.
struct LAMInUseLabel: View {
    let text: String
    /// Chosen, but something keeps it from working.
    var isBlocked = false

    var body: some View {
        Label {
            Text(text).foregroundStyle(LAMColor.textPrimary)
        } icon: {
            Image(systemName: isBlocked ? "exclamationmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(isBlocked ? LAMColor.warning : LAMColor.accent)
        }
        .labelStyle(.titleAndIcon)
        .font(LAMFont.rowTitle)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
    }
}

extension LAMStateCapsule where Content == LAMDownloadState {
    init(progress: Double?, label: String) {
        self.init { LAMDownloadState(progress: progress, label: label) }
    }
}

/// Progress of a download, or its place in the queue when there is none yet.
struct LAMDownloadState: View {
    let progress: Double?
    let label: String

    var body: some View {
        LAMActivityDots(dotCount: 4)
        if let progress {
            Text(progress, format: .percent.precision(.fractionLength(0)))
                .font(LAMFont.data)
                .monospacedDigit()
                .contentTransition(.numericText())
            LAMProgressBar(value: progress, label: label)
        } else {
            Text(String(localized: "В очереди"))
                .foregroundStyle(LAMColor.textSecondary)
        }
    }
}
