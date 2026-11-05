import SwiftUI

#if os(iOS)
    import SafariServices
    import UIKit
#elseif os(macOS)
    import AppKit
    import WebKit
#endif

/// A URL kept inside the app. Safari's own reader is the best iOS experience;
/// macOS has no SFSafariViewController, so it gets a small WKWebView sheet.
struct BrowserDestination: Identifiable {
    let id = UUID()
    let url: URL
}

extension View {
    @ViewBuilder
    func inAppBrowser(_ destination: Binding<BrowserDestination?>) -> some View {
        #if os(iOS)
            fullScreenCover(item: destination) { target in
                InAppBrowserView(url: target.url)
            }
        #elseif os(macOS)
            sheet(item: destination) { target in
                InAppBrowserView(url: target.url)
            }
        #endif
    }
}

#if os(iOS)
    struct InAppBrowserView: View {
        let url: URL
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            SafariBrowserView(url: url) {
                dismiss()
            }
            .ignoresSafeArea()
        }
    }

    private struct SafariBrowserView: UIViewControllerRepresentable {
        let url: URL
        let onFinish: () -> Void

        func makeUIViewController(context: Context) -> SFSafariViewController {
            let configuration = SFSafariViewController.Configuration()
            configuration.entersReaderIfAvailable = false

            let controller = SFSafariViewController(
                url: url,
                configuration: configuration)
            controller.delegate = context.coordinator
            controller.dismissButtonStyle = .close
            controller.preferredControlTintColor = UIColor(LAMColor.accent)
            return controller
        }

        func updateUIViewController(
            _ controller: SFSafariViewController,
            context: Context
        ) {
            context.coordinator.parent = self
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(parent: self)
        }

        final class Coordinator: NSObject, SFSafariViewControllerDelegate {
            var parent: SafariBrowserView

            init(parent: SafariBrowserView) {
                self.parent = parent
            }

            func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
                parent.onFinish()
            }
        }
    }
#elseif os(macOS)
    struct InAppBrowserView: View {
        let url: URL
        @Environment(\.dismiss) private var dismiss

        private var host: String {
            let host = url.host?.lowercased() ?? url.absoluteString
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "globe")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LAMColor.textSecondary)

                    Text(host)
                        .font(LAMFont.mono(10.5))
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(1)

                    Spacer(minLength: 12)

                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "safari")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(LAMColor.textSecondary)
                    .help(String(localized: "Открыть в Safari"))
                    .accessibilityLabel(String(localized: "Открыть в Safari"))

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 30, height: 30)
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

                LAMDivider()

                MacWebView(url: url)
            }
            .frame(minWidth: 760, minHeight: 540)
            .background(LAMColor.background)
        }
    }

    private struct MacWebView: NSViewRepresentable {
        let url: URL

        func makeNSView(context: Context) -> WKWebView {
            let webView = WKWebView(frame: .zero)
            webView.allowsBackForwardNavigationGestures = true
            webView.load(URLRequest(url: url))
            return webView
        }

        func updateNSView(_ webView: WKWebView, context: Context) {}
    }
#endif
