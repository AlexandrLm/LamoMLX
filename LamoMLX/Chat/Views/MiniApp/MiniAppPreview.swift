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
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LAMColor.signal.opacity(0.16))

                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(LAMColor.accent)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text(displayTitle)
                    .font(LAMFont.label(12))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)

                Text(verbatim: "HTML · CSS · JS")
                    .font(LAMFont.micro(8.5))
                    .foregroundStyle(LAMColor.textTertiary)
            }

            Spacer(minLength: 8)

            Button(action: reload) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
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

    private var progressBar: some View {
        GeometryReader { proxy in
            Rectangle()
                .fill(LAMColor.accent)
                .frame(width: proxy.size.width * max(0.06, min(loadProgress, 1)), height: 2)
                .animation(.easeOut(duration: 0.2), value: loadProgress)
        }
        .frame(height: 2)
        .allowsHitTesting(false)
    }

    private func errorOverlay(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)

            Text(message)
                .font(LAMFont.label(13))
                .foregroundStyle(LAMColor.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            Button(action: reload) {
                Label(String(localized: "Перезагрузить"), systemImage: "arrow.clockwise")
                    .font(LAMFont.label(12))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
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

/// Prompt shown above a set of separate HTML/CSS/JS fences. The whole card is
/// one tap target; code blocks below remain readable and copyable.
struct MiniAppLaunchCard: View {
    let bundle: MiniAppBundle
    let action: () -> Void

    @State private var isHovered = false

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

                    if !bundle.summary.isEmpty {
                        Text(verbatim: bundle.summary)
                            .font(LAMFont.micro(9))
                            .foregroundStyle(LAMColor.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovered ? LAMColor.textSecondary : LAMColor.textTertiary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(LAMColor.surface))
            .overlay(
                shape.strokeBorder(
                    isHovered ? LAMColor.accent.opacity(0.45) : LAMColor.border,
                    lineWidth: 0.75
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(MiniAppCardButtonStyle())
        .onHover { isHovered = $0 }
        .accessibilityLabel(String(localized: "Запустить мини-приложение"))
        .accessibilityValue(bundle.summary)
    }
}

private struct MiniAppCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Web view

private struct MiniAppWebView {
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
private final class MiniAppWebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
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
                let progress = webView.estimatedProgress
                Task { @MainActor [weak self] in
                    self?.onProgressChange?(progress)
                }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] webView, _ in
                let loading = webView.isLoading
                Task { @MainActor [weak self] in
                    self?.onLoadingChange?(loading)
                }
            },
            webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
                let title = webView.title
                Task { @MainActor [weak self] in
                    self?.onTitleChange?(title)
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