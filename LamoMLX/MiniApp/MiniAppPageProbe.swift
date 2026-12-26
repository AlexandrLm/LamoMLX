import WebKit

/// Opens a page the way the preview does, but without a window and without
/// sound, and collects what goes wrong in its scripts.
@MainActor
final class MiniAppPageProbe: NSObject {
    private(set) var errors: [MiniAppPageError] = []
    /// The page tried to reload itself or to go somewhere else.
    private(set) var leftThePage = false
    /// Keys the page wants under it: it is played with a keyboard.
    private(set) var keys: [MiniAppKey] = []
    private let webView: WKWebView
    private var page = ""
    private var isOpeningPage = false
    private var isClosed = false
    /// Everything that waits for the page. A script that never ends would
    /// otherwise hold its caller forever.
    private var waiting: [UUID: CheckedContinuation<String?, Never>] = [:]
    private var loading: UUID?

    /// The page must not be heard, and a sound must not count as an error.
    private static let silence = """
        (() => {
          HTMLMediaElement.prototype.play = () => Promise.resolve();
          if (window.speechSynthesis) window.speechSynthesis.speak = () => {};
          const Context = window.AudioContext;
          if (!Context) return;
          window.AudioContext = window.webkitAudioContext = class extends Context {
            constructor(...options) { super(...options); super.suspend(); }
            resume() { return Promise.resolve(); }
          };
        })();
        """

    /// - Parameter script: runs before the scripts of the page.
    init(script: String = "") {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        for source in [MiniAppBridge.script, Self.silence, script] {
            configuration.userContentController.addUserScript(
                WKUserScript(
                    source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        configuration.userContentController.add(self, name: MiniAppBridge.handler)
    }

    func open(_ page: String) async {
        guard !isClosed else { return }
        self.page = page
        isOpeningPage = true
        let id = UUID()
        loading = id
        _ = await withCheckedContinuation { continuation in
            waiting[id] = continuation
            webView.loadHTMLString(page, baseURL: MiniAppBridge.baseURL)
        }
        // A round trip through the page: its messages arrive before it.
        _ = await run("1")
    }

    /// The value of the expression as text; nil when it fails.
    func run(_ expression: String) async -> String? {
        guard !isClosed else { return nil }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            waiting[id] = continuation
            webView.evaluateJavaScript("String(\(expression))") { [weak self] value, _ in
                self?.finish(id, with: value as? String)
            }
        }
    }

    /// Ends every wait and breaks the loop the content controller makes with
    /// its handler. The page is gone with the last reference to the probe.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        for continuation in waiting.values { continuation.resume(returning: nil) }
        waiting = [:]
    }

    private func finish(_ id: UUID?, with value: String? = nil) {
        guard let id else { return }
        waiting.removeValue(forKey: id)?.resume(returning: value)
    }
}

extension MiniAppPageProbe: WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    /// Only the page itself: a link must not reach the network.
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        defer { isOpeningPage = false }
        if isOpeningPage { return .allow }
        leftThePage = true
        let url = navigationAction.request.url
        return url.map(MiniAppBridge.isPage) == true && url?.fragment() != nil ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(loading) }

    func webView(
        _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error
    ) { finish(loading) }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) { finish(loading) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { close() }

    /// Nobody asked for the microphone: the app is being checked.
    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        switch MiniAppBridge.message(from: message.body, page: page) {
        case .error(let error): errors.append(error)
        case .keys(let keys): self.keys = keys
        default: break
        }
    }
}
