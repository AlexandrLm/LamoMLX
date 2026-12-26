import SwiftUI
import WebKit

#if os(iOS)
    import UIKit
#endif

/// One running page: what the screen around it shows and what it can do to it.
@MainActor
@Observable
final class MiniAppSession: NSObject {
    fileprivate(set) var isLoading = true
    fileprivate(set) var loadError: String?
    /// The first error of the page's scripts; later ones usually follow from it.
    var scriptError: String?
    /// Buttons to show under the page: it is played with a keyboard.
    fileprivate(set) var keys: [MiniAppKey] = []
    /// The background the page paints, for the bars around it.
    fileprivate(set) var background: Color?
    /// Fits that background; nil until the page has painted one.
    fileprivate(set) var colorScheme: ColorScheme?

    /// Where the page keeps its values; nil for a page that is only looked at.
    @ObservationIgnored private let app: UUID?
    @ObservationIgnored private let library: MiniAppLibrary?
    @ObservationIgnored private var page = ""
    @ObservationIgnored private weak var webView: WKWebView?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private let dialogs = MiniAppDialogs()
    @ObservationIgnored private var isOpeningPage = false

    init(app: UUID? = nil, library: MiniAppLibrary? = nil) {
        self.app = app
        self.library = library
    }

    // MARK: - The web view

    func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // What the page keeps lives in the library, not in WebKit.
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(
            WeakMessageHandler(self), name: MiniAppBridge.handler)
        #if os(iOS)
            configuration.allowsInlineMediaPlayback = true
        #endif

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        #if os(iOS)
            webView.allowsLinkPreview = false
            webView.scrollView.keyboardDismissMode = .interactive
            // The page already leaves room for the notch and the home indicator.
            webView.scrollView.contentInsetAdjustmentBehavior = .never
        #elseif os(macOS)
            webView.allowsMagnification = true
        #endif
        observations = [
            webView.observe(\.underPageBackgroundColor) { [weak self] webView, _ in
                Task { @MainActor [weak self, weak webView] in
                    webView.map { self?.readBackground(of: $0) }
                }
            }
        ]
        self.webView = webView
        return webView
    }

    func show(_ page: String) {
        guard page != self.page else { return }
        self.page = page
        open()
    }

    func reload() { open() }

    private func open() {
        guard let webView else { return }
        dialogs.cancel()
        let content = webView.configuration.userContentController
        content.removeAllUserScripts()
        let values = app.flatMap { library?.values(of: $0) } ?? [:]
        for source in [MiniAppBridge.seed(values), MiniAppBridge.script] {
            content.addUserScript(
                WKUserScript(
                    source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        isOpeningPage = true
        isLoading = true
        loadError = nil
        scriptError = nil
        keys = []
        ScreenAwake.set(false, for: .miniApp)
        webView.loadHTMLString(page, baseURL: MiniAppBridge.baseURL)
    }

    func close() {
        dialogs.cancel()
        observations = []
        ScreenAwake.set(false, for: .miniApp)
        library?.flush()
        guard let webView else { return }
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    // MARK: - Page and app

    func press(_ key: MiniAppKey, isDown: Bool) {
        webView?.evaluateJavaScript(MiniAppBridge.press(key, isDown: isDown))
    }

    fileprivate func receive(_ body: Any) {
        switch MiniAppBridge.message(from: body, page: page) {
        case .error(let error): if scriptError == nil { scriptError = error.description }
        case .store(let key, let value): app.map { library?.setValue(value, for: key, of: $0) }
        case .clearStore: app.map { library?.clearValues(of: $0) }
        case .keys(let keys): self.keys = keys
        case .ticking(let isOn): ScreenAwake.set(isOn, for: .miniApp)
        case .haptic:
            #if os(iOS)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            #endif
        case nil: break
        }
    }

    private func readBackground(of webView: WKWebView) {
        guard let color = webView.underPageBackgroundColor else { return }
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
        #if os(iOS)
            color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        #elseif os(macOS)
            guard let color = color.usingColorSpace(.sRGB) else { return }
            color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        #endif
        background = Color(red: red, green: green, blue: blue)
        colorScheme = 0.299 * red + 0.587 * green + 0.114 * blue < 0.45 ? .dark : .light
    }
}

// MARK: - Navigation

extension MiniAppSession: WKNavigationDelegate, WKUIDelegate {
    /// Keeps the page inside its own document. The content policy already
    /// blocks remote resources; this also stops a link or a refresh from
    /// replacing the app with a page from the network.
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard navigationAction.targetFrame != nil, let url = navigationAction.request.url,
            MiniAppBridge.isPage(url)
        else { return .cancel }
        // An anchor inside the page.
        if url.scheme == "about" || url.fragment() != nil { return .allow }
        guard !isOpeningPage else {
            isOpeningPage = false
            return .allow
        }
        // `location.reload()`, the usual "play again" button: there is no
        // address to load the page from, so it is opened once more.
        open()
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isLoading = false }

    func webView(
        _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error
    ) { fail(error) }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) { fail(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoading = false
        loadError = String(localized: "Мини-приложение неожиданно завершило работу")
    }

    private func fail(_ error: any Error) {
        guard (error as? URLError)?.code != .cancelled else { return }
        isLoading = false
        loadError = error.localizedDescription
    }

    /// The app may use the microphone; a page a model wrote may not.
    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        _ = await dialogs.show(.alert, message: message, over: webView)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        await dialogs.show(.confirm, message: message, over: webView) != nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?, initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        await dialogs.show(.prompt(text: defaultText ?? ""), message: prompt, over: webView)
    }
}

/// The content controller keeps its handler alive; the session must not be
/// kept alive by its own web view.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var session: MiniAppSession?

    init(_ session: MiniAppSession) {
        self.session = session
    }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        session?.receive(message.body)
    }
}

// MARK: - SwiftUI

/// The page of a mini app: a web view without access to the network.
struct MiniAppWebView {
    let session: MiniAppSession
    let page: String

    private func make() -> WKWebView {
        let webView = session.makeWebView()
        session.show(page)
        return webView
    }

    final class Coordinator {
        let session: MiniAppSession
        init(_ session: MiniAppSession) { self.session = session }
    }

    func makeCoordinator() -> Coordinator { Coordinator(session) }
}

#if os(iOS)
    extension MiniAppWebView: UIViewRepresentable {
        func makeUIView(context: Context) -> WKWebView { make() }
        func updateUIView(_ webView: WKWebView, context: Context) { session.show(page) }
        static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
            coordinator.session.close()
        }
    }
#elseif os(macOS)
    extension MiniAppWebView: NSViewRepresentable {
        func makeNSView(context: Context) -> WKWebView { make() }
        func updateNSView(_ webView: WKWebView, context: Context) { session.show(page) }
        static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
            coordinator.session.close()
        }
    }
#endif
