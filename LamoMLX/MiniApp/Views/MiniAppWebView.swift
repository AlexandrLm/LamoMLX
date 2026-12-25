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
    /// An error of the page's own scripts; the page keeps running.
    var onScriptError: (String) -> Void = { _ in }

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

/// An error of the page's own scripts.
struct MiniAppPageError: Hashable, Sendable, CustomStringConvertible {
    let text: String
    /// The file it comes from; nil for a script inside the page.
    let path: String?
    let line: Int?
    /// The line of code itself.
    let source: String?

    var description: String {
        guard let path, let line else { return text }
        return "\(text) (\(path):\(line))"
    }
}

enum MiniAppPageSupport {
    static let errorHandler = "lamoError"
    /// Gives the page an origin of its own. Without one WebKit hides the text
    /// of every script error and refuses `localStorage`. The name is reserved
    /// and never resolves; a custom scheme does not finish loading at all.
    static let baseURL = URL(string: "https://mini-app.invalid/")!

    /// Runs before the page and reports script errors to the app.
    static let script = """
        (() => {
          // What a browser refuses without a real touch is not a mistake.
          const refusals = ['NotAllowedError', 'AbortError'];
          const report = (text, line) => {
            window.webkit.messageHandlers.\(errorHandler).postMessage({
              text: String(text).slice(0, 300), line: line || 0
            });
          };
          window.addEventListener('error', (event) => {
            if (event.message) report(event.message, event.lineno);
          });
          window.addEventListener('unhandledrejection', (event) => {
            const reason = event.reason;
            if (reason && refusals.includes(reason.name)) return;
            report((reason && reason.message) || reason, reason && reason.line);
          });
        })();
        """

    /// A message of the script above, with the file and line it is about.
    static func error(from body: Any, page: String) -> MiniAppPageError? {
        guard let body = body as? [String: Any], let text = body["text"] as? String else {
            return nil
        }
        let line = body["line"] as? Int ?? 0
        let file = MiniAppDocument.source(ofLine: line, in: page)
        let lines = page.components(separatedBy: "\n")
        return MiniAppPageError(
            text: text, path: file?.path, line: file?.line,
            source: lines.indices.contains(line - 1) ? lines[line - 1] : nil)
    }

    /// Whether the address is the page itself and not somewhere else.
    static func isPage(_ url: URL) -> Bool {
        url.scheme == "about"
            || (url.scheme == baseURL.scheme && url.host() == baseURL.host() && url.path() == "/")
    }
}

/// The content controller keeps its handler alive; the coordinator must not be
/// kept alive by its own web view.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: MiniAppWebViewCoordinator?

    init(_ target: MiniAppWebViewCoordinator) {
        self.target = target
    }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        target?.reportScriptError(message.body)
    }
}

private enum MiniAppWebViewFactory {
    @MainActor
    static func make() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: MiniAppPageSupport.script, injectionTime: .atDocumentStart,
                forMainFrameOnly: true))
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
    private var isOpeningPage = false

    private var onTitleChange: ((String?) -> Void)?
    private var onProgressChange: ((Double) -> Void)?
    private var onLoadingChange: ((Bool) -> Void)?
    private var onError: ((String?) -> Void)?
    private var onScriptError: ((String) -> Void)?

    func syncCallbacks(from view: MiniAppWebView) {
        onTitleChange = view.onTitleChange
        onProgressChange = view.onProgressChange
        onLoadingChange = view.onLoadingChange
        onError = view.onError
        onScriptError = view.onScriptError
    }

    func reportScriptError(_ body: Any) {
        MiniAppPageSupport.error(from: body, page: loadedPage ?? "")
            .map { onScriptError?($0.description) }
    }

    func attach(to webView: WKWebView) {
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.configuration.userContentController.add(
            WeakScriptMessageHandler(self), name: MiniAppPageSupport.errorHandler)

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
        open(page, in: webView)
    }

    private func open(_ page: String, in webView: WKWebView) {
        isOpeningPage = true
        webView.loadHTMLString(page, baseURL: MiniAppPageSupport.baseURL)
    }

    func tearDown(_ webView: WKWebView) {
        pendingDialogCancel?()
        pendingDialogCancel = nil
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: MiniAppPageSupport.errorHandler)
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
        guard navigationAction.targetFrame != nil, let url = navigationAction.request.url,
            MiniAppPageSupport.isPage(url)
        else { return .cancel }
        // An anchor inside the page.
        if url.scheme == "about" || url.fragment() != nil { return .allow }
        guard !isOpeningPage else {
            isOpeningPage = false
            return .allow
        }
        // `location.reload()`, the usual "play again" button: there is no
        // address to load the page from, so it is opened once more.
        if let loadedPage { open(loadedPage, in: webView) }
        return .cancel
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

    // MARK: WKUIDelegate

    /// The app may use the microphone; a page a model wrote may not.
    func webView(
        _ webView: WKWebView,
        decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo,
        type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }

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
