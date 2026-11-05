import SwiftUI

/// A compact folder strip for the open chat's virtual mini app. It stays above
/// the composer, so the app can be launched without scrolling back through a
/// long answer. File edits happen through the model; the strip only shows what
/// the folder currently contains.
struct MiniAppProjectBar: View {
    let project: MiniAppProject

    @State private var showsPreview = false
    @State private var previewPage = ""

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    private var page: String {
        previewPage
    }

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LAMColor.signal.opacity(0.14))

                Image(systemName: "folder.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LAMColor.signal)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text(String(localized: "Мини-приложение"))
                    .font(LAMFont.label(11.5))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(verbatim: project.fileList)
                    .font(LAMFont.mono(8.5))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Button {
                previewPage = project.page()
                showsPreview = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))

                    Text(String(localized: "Запустить"))
                        .font(LAMFont.micro(9.5))
                }
                .foregroundStyle(LAMColor.onSignal)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Capsule().fill(LAMColor.signal))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(shape.fill(LAMColor.surface))
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
        .accessibilityElement(children: .contain)
        .miniAppPreview(isPresented: $showsPreview, page: page)
    }
}
