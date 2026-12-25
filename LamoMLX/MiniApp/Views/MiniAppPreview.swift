import SwiftUI
import WebKit

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

extension View {
    @ViewBuilder
    func miniAppPreview(isPresented: Binding<Bool>, page: String) -> some View {
        #if os(iOS)
            fullScreenCover(isPresented: isPresented) {
                MiniAppPreview(page: page)
            }
        #elseif os(macOS)
            sheet(isPresented: isPresented) {
                MiniAppPreview(page: page)
            }
        #endif
    }
}

/// A self-contained HTML page from the model, running in an isolated web view.
/// The page gets a small native chrome and a reload action; everything inside
/// is the generated app.
struct MiniAppPreview: View {
    let page: String
    @Environment(\.dismiss) private var dismiss

    @State private var reloadToken = 0
    @State private var pageTitle: String?
    @State private var loadProgress: Double = 0
    @State private var isLoading = false
    @State private var loadError: String?

    private var displayTitle: String {
        if let title = pageTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        return String(localized: "Мини-приложение")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            LAMDivider()

            ZStack(alignment: .top) {
                MiniAppWebView(
                    page: page,
                    reloadToken: reloadToken,
                    onTitleChange: { pageTitle = $0 },
                    onProgressChange: { loadProgress = $0 },
                    onLoadingChange: { isLoading = $0 },
                    onError: { loadError = $0 }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let loadError {
                    errorOverlay(message: loadError)
                }

                if isLoading && loadProgress < 1 {
                    progressBar
                }
            }
        }
        .background(LAMColor.background.ignoresSafeArea())
        #if os(macOS)
            .frame(minWidth: 760, idealWidth: 920, minHeight: 540, idealHeight: 680)
        #endif
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                    .fill(LAMColor.signal.opacity(0.16))

                Image(systemName: "play.fill")
                    .font(LAMFont.icon(.small, .bold))
                    .foregroundStyle(LAMColor.accent)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(displayTitle)
                    .font(LAMFont.label)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)

                Text(verbatim: "HTML · CSS · JS")
                    .font(LAMFont.micro)
                    .foregroundStyle(LAMColor.textTertiary)
            }

            Spacer(minLength: 8)

            Button(action: reload) {
                Image(systemName: "arrow.clockwise")
                    .font(LAMFont.icon(.regular))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(LAMColor.textSecondary)
            .keyboardShortcut("r", modifiers: .command)
            .help(String(localized: "Перезагрузить"))
            .accessibilityLabel(String(localized: "Перезагрузить"))

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(LAMFont.icon(.regular, .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(LAMColor.textSecondary)
            .keyboardShortcut(.cancelAction)
            .help(String(localized: "Закрыть"))
            .accessibilityLabel(String(localized: "Закрыть"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(LAMColor.surface)
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            Rectangle()
                .fill(LAMColor.accent)
                .frame(width: proxy.size.width * max(0.06, min(loadProgress, 1)), height: 2)
                .lamAnimation(LAMMotion.fade, value: loadProgress)
        }
        .frame(height: 2)
        .allowsHitTesting(false)
    }

    private func errorOverlay(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(LAMFont.icon(.hero))
                .foregroundStyle(LAMColor.textSecondary)

            Text(message)
                .font(LAMFont.label)
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            Button(action: reload) {
                Label(String(localized: "Перезагрузить"), systemImage: "arrow.clockwise")
                    .font(LAMFont.label)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                            .fill(LAMColor.signal)
                    )
                    .foregroundStyle(LAMColor.onSignal)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LAMColor.background)
    }

    private func reload() {
        loadError = nil
        reloadToken += 1
    }
}
