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

    /// Only web pages open in the reader. `SFSafariViewController` raises an
    /// exception for any other scheme, so a bad link must not get this far.
    init?(url: URL) {
        guard let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            url.host != nil
        else { return nil }
        self.url = url
    }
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
            // The bars follow the app's palette, so the page opens as part of
            // the app instead of as a foreign system screen.
            controller.preferredBarTintColor = UIColor(LAMColor.background)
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
    // MARK: - macOS browser

    /// A small reader window: back and forward, reload, the page title and
    /// address, a progress line, sharing and "open in Safari". It runs in a
    /// private session, follows only web links and shows a readable message
    /// when a page does not load.
    @MainActor
    struct InAppBrowserView: View {
        let url: URL
        @StateObject private var browser: MacBrowserModel
        @Environment(\.dismiss) private var dismiss

        init(url: URL) {
            self.url = url
            _browser = StateObject(wrappedValue: MacBrowserModel(url: url))
        }

        private var shownURL: URL { browser.currentURL ?? url }

        private var host: String {
            let host = shownURL.host?.lowercased() ?? shownURL.absoluteString
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }

        var body: some View {
            VStack(spacing: 0) {
                toolbar
                progressLine

                ZStack {
                    MacWebView(webView: browser.webView)

                    if let failure = browser.failure {
                        failureView(failure)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: browser.failure)
            }
            .frame(minWidth: 760, minHeight: 540)
            .background(LAMColor.background)
            .onDisappear { browser.stop() }
        }

        // MARK: Toolbar

        private var toolbar: some View {
            HStack(spacing: 2) {
                toolbarButton(
                    "chevron.left",
                    title: String(localized: "Назад"),
                    isEnabled: browser.canGoBack
                ) { browser.goBack() }
                .keyboardShortcut("[", modifiers: .command)

                toolbarButton(
                    "chevron.right",
                    title: String(localized: "Вперёд"),
                    isEnabled: browser.canGoForward
                ) { browser.goForward() }
                .keyboardShortcut("]", modifiers: .command)

                toolbarButton(
                    browser.isLoading ? "xmark" : "arrow.clockwise",
                    title: browser.isLoading
                        ? String(localized: "Остановить") : String(localized: "Обновить")
                ) {
                    browser.isLoading ? browser.stop() : browser.reload()
                }
                .keyboardShortcut("r", modifiers: .command)

                titleBlock
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)

                ShareLink(item: shownURL) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LAMColor.textSecondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "Поделиться"))

                toolbarButton("safari", title: String(localized: "Открыть в Safari")) {
                    browser.openInSafari()
                }

                toolbarButton("xmark.circle.fill", title: String(localized: "Закрыть")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(LAMColor.surface)
        }

        /// Название страницы и адрес; для обычного http рядом предупреждение.
        private var titleBlock: some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(browser.title.isEmpty ? host : browser.title)
                    .font(LAMFont.label(12))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 4) {
                    if shownURL.scheme?.lowercased() == "https" {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(LAMColor.warning)
                    }

                    Text(host)
                        .font(LAMFont.mono(10))
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
        }

        private func toolbarButton(
            _ systemImage: String,
            title: String,
            isEnabled: Bool = true,
            action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(
                        isEnabled ? LAMColor.textSecondary : LAMColor.textTertiary.opacity(0.5)
                    )
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .help(title)
            .accessibilityLabel(title)
        }

        /// Тонкая линия загрузки поверх разделителя.
        private var progressLine: some View {
            ZStack(alignment: .leading) {
                LAMDivider()

                if browser.isLoading {
                    GeometryReader { proxy in
                        Rectangle()
                            .fill(LAMColor.accent)
                            .frame(width: proxy.size.width * max(browser.progress, 0.04))
                            .animation(.easeOut(duration: 0.25), value: browser.progress)
                    }
                    .transition(.opacity)
                }
            }
            .frame(height: 2)
            .animation(.easeOut(duration: 0.2), value: browser.isLoading)
        }

        // MARK: Failure

        private func failureView(_ message: String) -> some View {
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(LAMColor.textTertiary)

                VStack(spacing: 5) {
                    Text(String(localized: "Не удалось загрузить страницу"))
                        .font(LAMFont.label(14))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(message)
                        .font(LAMFont.mono(10.5))
                        .foregroundStyle(LAMColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }

                HStack(spacing: 8) {
                    Button(String(localized: "Повторить")) {
                        browser.retry()
                    }
                    .buttonStyle(LAMPrimaryButtonStyle(compact: true))

                    Button(String(localized: "Открыть в Safari")) {
                        browser.openInSafari()
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LAMColor.background)
        }
    }

    // MARK: - Model

    /// Владеет `WKWebView` и пересказывает его состояние интерфейсу.
    @MainActor
    final class MacBrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
        let webView: WKWebView

        @Published private(set) var title = ""
        @Published private(set) var currentURL: URL?
        @Published private(set) var progress = 0.0
        @Published private(set) var isLoading = false
        @Published private(set) var canGoBack = false
        @Published private(set) var canGoForward = false
        @Published private(set) var failure: String?

        private let initialURL: URL
        private var observations: [NSKeyValueObservation] = []

        init(url: URL) {
            let configuration = WKWebViewConfiguration()
            // A private session: cookies and site data do not outlive the
            // window, and links from an answer are not tied to a profile.
            configuration.websiteDataStore = .nonPersistent()

            webView = WKWebView(frame: .zero, configuration: configuration)
            initialURL = url
            currentURL = url
            super.init()

            webView.navigationDelegate = self
            webView.uiDelegate = self
            webView.allowsBackForwardNavigationGestures = true
            webView.allowsMagnification = true

            observations = [
                watch(\.title), watch(\.url), watch(\.estimatedProgress),
                watch(\.isLoading), watch(\.canGoBack), watch(\.canGoForward),
            ]

            webView.load(URLRequest(url: url))
        }

        private func watch<Value>(_ keyPath: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
            webView.observe(keyPath, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.sync() }
            }
        }

        private func sync() {
            title = webView.title ?? ""
            currentURL = webView.url ?? currentURL
            progress = webView.estimatedProgress
            isLoading = webView.isLoading
            canGoBack = webView.canGoBack
            canGoForward = webView.canGoForward
        }

        // MARK: Actions

        func goBack() { webView.goBack() }
        func goForward() { webView.goForward() }
        func reload() { webView.reload() }
        func stop() { webView.stopLoading() }

        func retry() {
            failure = nil
            webView.load(URLRequest(url: currentURL ?? initialURL))
        }

        func openInSafari() {
            NSWorkspace.shared.open(currentURL ?? initialURL)
        }

        // MARK: Navigation policy

        /// Only web pages are followed. A page that tries to open another
        /// scheme (a custom app link, `file:`, `javascript:`) is refused;
        /// `mailto:` and `tel:` go to the system.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else { return .cancel }

            switch url.scheme?.lowercased() {
            case "http", "https", "about":
                return .allow
            case "mailto", "tel":
                NSWorkspace.shared.open(url)
                return .cancel
            default:
                return .cancel
            }
        }

        /// Content the page view cannot show (an archive, an installer) is
        /// handed to the system instead of leaving a blank window.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            if navigationResponse.isForMainFrame, !navigationResponse.canShowMIMEType,
                let url = navigationResponse.response.url
            {
                NSWorkspace.shared.open(url)
                return .cancel
            }
            return .allow
        }

        // MARK: Loading state

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            failure = nil
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            handle(error)
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation!,
            withError error: Error
        ) {
            handle(error)
        }

        private func handle(_ error: Error) {
            let nsError = error as NSError
            // A cancelled load is the user pressing stop or a redirect.
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
                return
            }
            failure = nsError.localizedDescription
        }

        // MARK: Windows

        /// `target="_blank"` and `window.open` load in the same window; there
        /// is only one.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil,
                let url = navigationAction.request.url,
                ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }

    private struct MacWebView: NSViewRepresentable {
        let webView: WKWebView

        func makeNSView(context: Context) -> WKWebView { webView }

        func updateNSView(_ nsView: WKWebView, context: Context) {}
    }
#endif