import SwiftUI
import WebKit

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

extension View {
    /// - Parameter onFix: hands an error of the running page to the agent.
    @ViewBuilder
    func miniAppPreview(
        isPresented: Binding<Bool>, page: String, onFix: ((String) -> Void)? = nil
    ) -> some View {
        #if os(iOS)
            fullScreenCover(isPresented: isPresented) {
                MiniAppPreview(page: page, onFix: onFix)
            }
        #elseif os(macOS)
            sheet(isPresented: isPresented) {
                MiniAppPreview(page: page, onFix: onFix)
            }
        #endif
    }
}

/// A self-contained HTML page from the model, running in an isolated web view.
/// The page gets a small native chrome and a reload action; everything inside
/// is the generated app.
struct MiniAppPreview: View {
    let page: String
    var onFix: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var reloadToken = 0
    @State private var pageTitle: String?
    @State private var loadProgress: Double = 0
    @State private var isLoading = false
    @State private var loadError: String?
    /// The first error of the page's scripts; later ones usually follow from it.
    @State private var scriptError: String?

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
                    onError: { loadError = $0 },
                    onScriptError: { if scriptError == nil { scriptError = $0 } }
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let scriptError {
                scriptErrorBar(scriptError)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .lamAnimation(LAMMotion.move, value: scriptError)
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
                    .font(LAMFont.badge)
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

    private func scriptErrorBar(_ message: String) -> some View {
        LAMBannerShell(role: .warning) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Ошибка в приложении"))
                        .font(LAMFont.label)
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(verbatim: message)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
                if let onFix {
                    Button(String(localized: "Исправить")) {
                        dismiss()
                        onFix(message)
                    }
                    .buttonStyle(LAMPrimaryButtonStyle(size: .compact))
                }
                LAMIconButton(label: String(localized: "Скрыть")) {
                    scriptError = nil
                } icon: {
                    Image(systemName: "xmark")
                        .font(LAMFont.icon(.small, .semibold))
                        .foregroundStyle(LAMColor.textSecondary)
                        .frame(width: 32, height: 32)
                }
            }
        }
        .padding(12)
        .background(LAMColor.background)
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
        scriptError = nil
        reloadToken += 1
    }
}
