import SwiftUI
import WebKit

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

/// The page of a mini app: a web view without access to the network.
struct MiniAppWebView {
    let page: String
    let reloadToken: Int
    let onTitleChange: (String?) -> Void
    let onProgressChange: (Double) -> Void
    let onLoadingChange: (Bool) -> Void
    let onError: (String?) -> Void

    func makeCoordinator() -> MiniAppWebViewCoordinator {
        MiniAppWebViewCoordinator()
    }

    @MainActor
    func makeWebView(context: Context) -> WKWebView {
        let webView = MiniAppWebViewFactory.make()
        let coordinator = context.coordinator
        coordinator.syncCallbacks(from: self)
        coordinator.attach(to: webView)
        coordinator.loadIfNeeded(in: webView, page: page, reloadToken: reloadToken)
        return webView
    }

    @MainActor
    func updateWebView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.syncCallbacks(from: self)
        coordinator.loadIfNeeded(in: webView, page: page, reloadToken: reloadToken)
    }

    @MainActor
    static func dismantle(_ webView: WKWebView, coordinator: MiniAppWebViewCoordinator) {
        coordinator.tearDown(webView)
    }
}

#if os(iOS)
    extension MiniAppWebView: UIViewRepresentable {
        func makeUIView(context: Context) -> WKWebView {
            makeWebView(context: context)
        }

        func updateUIView(_ uiView: WKWebView, context: Context) {
            updateWebView(uiView, context: context)
        }

        static func dismantleUIView(_ uiView: WKWebView, coordinator: MiniAppWebViewCoordinator) {
            dismantle(uiView, coordinator: coordinator)
        }
    }
#elseif os(macOS)
    extension MiniAppWebView: NSViewRepresentable {
        func makeNSView(context: Context) -> WKWebView {
            makeWebView(context: context)
        }

        func updateNSView(_ nsView: WKWebView, context: Context) {
            updateWebView(nsView, context: context)
        }

        static func dismantleNSView(_ nsView: WKWebView, coordinator: MiniAppWebViewCoordinator) {
            dismantle(nsView, coordinator: coordinator)
        }
    }
#endif

private enum MiniAppWebViewFactory {
    @MainActor
    static func make() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        #if os(iOS)
            configuration.allowsInlineMediaPlayback = true
        #endif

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

// MARK: - Coordinator (Navigation Guard, KVO & JS Dialogs)

@MainActor
final class MiniAppWebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    private var loadedPage: String?
    private var reloadToken: Int?
    private var observations: [NSKeyValueObservation] = []
    private var pendingDialogCancel: (() -> Void)?

    private var onTitleChange: ((String?) -> Void)?
    private var onProgressChange: ((Double) -> Void)?
    private var onLoadingChange: ((Bool) -> Void)?
    private var onError: ((String?) -> Void)?

    func syncCallbacks(from view: MiniAppWebView) {
        onTitleChange = view.onTitleChange
        onProgressChange = view.onProgressChange
        onLoadingChange = view.onLoadingChange
        onError = view.onError
    }

    func attach(to webView: WKWebView) {
        webView.navigationDelegate = self
        webView.uiDelegate = self

        observations = [
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor [weak self, weak webView] in
                    guard let self, let webView else { return }
                    self.onProgressChange?(webView.estimatedProgress)
                }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor [weak self, weak webView] in
                    guard let self, let webView else { return }
                    self.onLoadingChange?(webView.isLoading)
                }
            },
            webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor [weak self, weak webView] in
                    guard let self, let webView else { return }
                    self.onTitleChange?(webView.title)
                }
            }
        ]
    }

    func loadIfNeeded(in webView: WKWebView, page: String, reloadToken: Int) {
        guard loadedPage != page || self.reloadToken != reloadToken else { return }
        loadedPage = page
        self.reloadToken = reloadToken
        pendingDialogCancel?()

        Task { @MainActor [weak self] in
            self?.onError?(nil)
        }
        webView.loadHTMLString(page, baseURL: nil)
    }

    func tearDown(_ webView: WKWebView) {
        pendingDialogCancel?()
        pendingDialogCancel = nil
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    // MARK: WKNavigationDelegate

    /// Keep the generated page inside its own document. The CSP already blocks
    /// remote subresources; this also stops a link or meta refresh from replacing
    /// the mini app with a network page.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard navigationAction.targetFrame != nil else { return .cancel }
        let scheme = navigationAction.request.url?.scheme?.lowercased()
        return scheme == nil || scheme == "about" ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            self?.onError?(nil)
        }
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        handleLoadError(error)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        handleLoadError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let message = String(localized: "Мини-приложение неожиданно завершило работу")
        Task { @MainActor [weak self] in
            self?.onLoadingChange?(false)
            self?.onError?(message)
        }
    }

    private func handleLoadError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        Task { @MainActor [weak self] in
            self?.onLoadingChange?(false)
            self?.onError?(error.localizedDescription)
        }
    }

    // MARK: WKUIDelegate (alert / confirm / prompt)

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        pendingDialogCancel?()
        #if os(iOS)
            guard let presenter = topViewController(from: webView.window?.rootViewController) else {
                return
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                var resumed = false
                let finish = { [weak self] in
                    guard !resumed else { return }
                    resumed = true
                    self?.pendingDialogCancel = nil
                    continuation.resume()
                }
                let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "ОК"), style: .default) { _ in
                    finish()
                })
                pendingDialogCancel = { [weak alert] in
                    alert?.dismiss(animated: false)
                    finish()
                }
                presenter.present(alert, animated: true)
            }
        #elseif os(macOS)
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: String(localized: "ОК"))
            await presentMacAlert(alert, in: webView.window)
        #endif
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        pendingDialogCancel?()
        #if os(iOS)
            guard let presenter = topViewController(from: webView.window?.rootViewController) else {
                return false
            }
            return await withCheckedContinuation { continuation in
                var resumed = false
                let finish: (Bool) -> Void = { [weak self] result in
                    guard !resumed else { return }
                    resumed = true
                    self?.pendingDialogCancel = nil
                    continuation.resume(returning: result)
                }
                let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "Отмена"), style: .cancel) { _ in
                    finish(false)
                })
                alert.addAction(UIAlertAction(title: String(localized: "ОК"), style: .default) { _ in
                    finish(true)
                })
                pendingDialogCancel = { [weak alert] in
                    alert?.dismiss(animated: false)
                    finish(false)
                }
                presenter.present(alert, animated: true)
            }
        #elseif os(macOS)
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: String(localized: "ОК"))
            alert.addButton(withTitle: String(localized: "Отмена"))
            return await presentMacAlert(alert, in: webView.window) == .alertFirstButtonReturn
        #endif
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        pendingDialogCancel?()
        #if os(iOS)
            guard let presenter = topViewController(from: webView.window?.rootViewController) else {
                return nil
            }
            return await withCheckedContinuation { continuation in
                var resumed = false
                let finish: (String?) -> Void = { [weak self] result in
                    guard !resumed else { return }
                    resumed = true
                    self?.pendingDialogCancel = nil
                    continuation.resume(returning: result)
                }
                let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
                alert.addTextField { $0.text = defaultText }
                alert.addAction(UIAlertAction(title: String(localized: "Отмена"), style: .cancel) { _ in
                    finish(nil)
                })
                alert.addAction(UIAlertAction(title: String(localized: "ОК"), style: .default) { [weak alert] _ in
                    finish(alert?.textFields?.first?.text ?? "")
                })
                pendingDialogCancel = { [weak alert] in
                    alert?.dismiss(animated: false)
                    finish(nil)
                }
                presenter.present(alert, animated: true)
            }
        #elseif os(macOS)
            let alert = NSAlert()
            alert.messageText = prompt
            alert.addButton(withTitle: String(localized: "ОК"))
            alert.addButton(withTitle: String(localized: "Отмена"))

            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            input.stringValue = defaultText ?? ""
            alert.accessoryView = input
            alert.window.initialFirstResponder = input

            let response = await presentMacAlert(alert, in: webView.window)
            return response == .alertFirstButtonReturn ? input.stringValue : nil
        #endif
    }

    #if os(iOS)
        private func topViewController(from root: UIViewController?) -> UIViewController? {
            var current = root
            while let presented = current?.presentedViewController, !presented.isBeingDismissed {
                current = presented
            }
            return current
        }
    #elseif os(macOS)
        @discardableResult
        private func presentMacAlert(_ alert: NSAlert, in window: NSWindow?) async -> NSApplication.ModalResponse {
            guard let window else {
                return alert.runModal()
            }
            return await withCheckedContinuation { continuation in
                var resumed = false
                let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                    guard !resumed else { return }
                    resumed = true
                    self?.pendingDialogCancel = nil
                    continuation.resume(returning: response)
                }
                pendingDialogCancel = { [weak window, weak alert] in
                    if let window, let sheetWindow = alert?.window, sheetWindow.isVisible {
                        window.endSheet(sheetWindow, returnCode: .cancel)
                    }
                    finish(.cancel)
                }
                alert.beginSheetModal(for: window) { response in
                    finish(response)
                }
            }
        }
    #endif
}
