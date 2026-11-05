import SwiftUI

#if os(iOS)
    import UIKit
    import WebKit
#elseif os(macOS)
    import AppKit
    import WebKit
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

    var body: some View {
        VStack(spacing: 0) {
            header
            LAMDivider()
            MiniAppWebView(page: page, reloadToken: reloadToken)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(LAMColor.background.ignoresSafeArea())
        #if os(macOS)
            .frame(minWidth: 760, minHeight: 540)
        #endif
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LAMColor.signal.opacity(0.16))

                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(LAMColor.accent)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text(String(localized: "Мини-приложение"))
                    .font(LAMFont.label(12))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(verbatim: "HTML · CSS · JS")
                    .font(LAMFont.micro(8.5))
                    .foregroundStyle(LAMColor.textTertiary)
            }

            Spacer(minLength: 8)

            Button {
                reloadToken += 1
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(LAMColor.textSecondary)
            .help(String(localized: "Перезагрузить"))
            .accessibilityLabel(String(localized: "Перезагрузить"))

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(LAMColor.textSecondary)
            .keyboardShortcut(.cancelAction)
            .help(String(localized: "Закрыть"))
            .accessibilityLabel(String(localized: "Закрыть"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LAMColor.surface)
    }
}

/// Prompt shown above a set of separate HTML/CSS/JS fences. The whole card is
/// one tap target; code blocks below remain readable and copyable.
struct MiniAppLaunchCard: View {
    let bundle: MiniAppBundle
    let action: () -> Void

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LAMColor.signal)

                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(LAMColor.onSignal)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Мини-приложение"))
                        .font(LAMFont.label(13))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(verbatim: bundle.summary)
                        .font(LAMFont.micro(9))
                        .foregroundStyle(LAMColor.textSecondary)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(LAMColor.surface))
            .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Запустить мини-приложение"))
    }
}

// MARK: - Web view

#if os(iOS)
    private struct MiniAppWebView: UIViewRepresentable {
        let page: String
        let reloadToken: Int

        func makeUIView(context: Context) -> WKWebView {
            let webView = MiniAppWebViewFactory.make()
            webView.navigationDelegate = context.coordinator.navigationGuard
            webView.loadHTMLString(page, baseURL: nil)
            return webView
        }

        func updateUIView(_ webView: WKWebView, context: Context) {
            guard context.coordinator.reloadToken != reloadToken else { return }
            context.coordinator.reloadToken = reloadToken
            webView.loadHTMLString(page, baseURL: nil)
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(reloadToken: reloadToken)
        }

        final class Coordinator {
            let navigationGuard = MiniAppNavigationGuard()
            var reloadToken: Int

            init(reloadToken: Int) {
                self.reloadToken = reloadToken
            }
        }
    }
#elseif os(macOS)
    private struct MiniAppWebView: NSViewRepresentable {
        let page: String
        let reloadToken: Int

        func makeNSView(context: Context) -> WKWebView {
            let webView = MiniAppWebViewFactory.make()
            webView.navigationDelegate = context.coordinator.navigationGuard
            webView.loadHTMLString(page, baseURL: nil)
            return webView
        }

        func updateNSView(_ webView: WKWebView, context: Context) {
            guard context.coordinator.reloadToken != reloadToken else { return }
            context.coordinator.reloadToken = reloadToken
            webView.loadHTMLString(page, baseURL: nil)
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(reloadToken: reloadToken)
        }

        final class Coordinator {
            let navigationGuard = MiniAppNavigationGuard()
            var reloadToken: Int

            init(reloadToken: Int) {
                self.reloadToken = reloadToken
            }
        }
    }
#endif

private enum MiniAppWebViewFactory {
    static func make() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = false
        #if os(iOS)
            webView.allowsLinkPreview = false
            webView.scrollView.keyboardDismissMode = .interactive
        #elseif os(macOS)
            webView.allowsMagnification = true
        #endif
        return webView
    }
}

/// Keep the generated page inside its own document. The CSP already blocks
/// remote subresources; this also stops a link or meta refresh from replacing
/// the mini app with a network page.
private final class MiniAppNavigationGuard: NSObject, WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = navigationAction.request.url?.scheme?.lowercased()
        decisionHandler(scheme == nil || scheme == "about" ? .allow : .cancel)
    }
}
