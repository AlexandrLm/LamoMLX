import SwiftUI

/// Scrollable canvas shared by every settings detail screen: same width,
/// insets and background as the index.
struct SettingsScreen<Content: View>: View {
    let title: String
    private let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, LAMSpace.screen)
                .padding(.top, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.screenBackground.ignoresSafeArea())
        .navigationTitle(title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// Short explanation of a control. The question mark keeps long copy out of
/// the layout and shows it on demand.
struct SettingsHelp {
    let title: String
    let text: String
}

/// The small `?` next to a label: a quiet circle, not a second button.
struct SettingsInfoButton: View {
    let help: SettingsHelp

    @State private var showsHelp = false
    private let side: CGFloat = 16

    var body: some View {
        Button {
            showsHelp.toggle()
        } label: {
            Image(systemName: "questionmark")
                .font(LAMFont.icon(.tiny, .bold))
                .foregroundStyle(LAMColor.textTertiary)
                .frame(width: side, height: side)
                .lamSurface(Circle(), fill: LAMColor.surfaceMuted)
                // Easier to hit than it looks; the layout does not change.
                .padding(12)
                .contentShape(Rectangle())
                .padding(-12)
        }
        .buttonStyle(.plain)
        .help(help.title)
        .accessibilityLabel(String(localized: "Пояснение к настройке"))
        .accessibilityHint(help.title)
        .popover(isPresented: $showsHelp, arrowEdge: .bottom) { popover }
    }

    private var popover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(help.title)
                .font(LAMFont.rowTitle)
                .foregroundStyle(LAMColor.textPrimary)

            Text(help.text)
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 288, alignment: .leading)
        #if os(iOS)
            .presentationCompactAdaptation(.popover)
        #endif
    }
}
