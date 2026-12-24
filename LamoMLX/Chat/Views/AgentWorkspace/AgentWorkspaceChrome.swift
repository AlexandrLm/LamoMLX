import SwiftUI

/// The quiet caption row that opens a workspace pane. It reuses the
/// `CardSectionLabel` vocabulary from settings and metrics, so the workspace
/// reads as another part of the app rather than its own screen.
struct AgentSectionHeader<Accessory: View>: View {
    let title: String
    let count: Int?
    private let accessory: Accessory

    init(
        title: String,
        count: Int? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.count = count
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 8) {
            CardSectionLabel(title: title)

            if let count {
                LAMBadge.count("\(count)")
                    .accessibilityHidden(true)
            }

            Spacer(minLength: 8)

            accessory
        }
    }
}

extension AgentSectionHeader where Accessory == EmptyView {
    init(title: String, count: Int? = nil) {
        self.init(title: title, count: count) { EmptyView() }
    }
}
