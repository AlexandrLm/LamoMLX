import WebKit

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

/// `alert`, `confirm` and `prompt` of a page as dialogs of the system.
@MainActor
final class MiniAppDialogs {
    enum Kind {
        case alert
        case confirm
        case prompt(text: String)

        fileprivate var hasCancel: Bool {
            if case .alert = self { false } else { true }
        }
    }

    /// Closes the open dialog. WebKit insists on an answer for every one.
    private var close: (() -> Void)?

    func cancel() {
        close?()
        close = nil
    }

    /// The text of the field, an empty one for a dialog without a field, or
    /// nil when the person cancelled.
    func show(_ kind: Kind, message: String, over webView: WKWebView) async -> String? {
        cancel()
        #if os(iOS)
            var presenter = webView.window?.rootViewController
            while let next = presenter?.presentedViewController, !next.isBeingDismissed {
                presenter = next
            }
            guard let presenter else { return nil }
            return await answer { finish in
                let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
                if case .prompt(let text) = kind { alert.addTextField { $0.text = text } }
                if kind.hasCancel {
                    alert.addAction(
                        UIAlertAction(title: String(localized: "Отмена"), style: .cancel) { _ in
                            finish(nil)
                        })
                }
                alert.addAction(
                    UIAlertAction(title: String(localized: "ОК"), style: .default) { [weak alert] _ in
                        finish(alert?.textFields?.first?.text ?? "")
                    })
                presenter.present(alert, animated: true)
                return { [weak alert] in alert?.dismiss(animated: false) }
            }
        #elseif os(macOS)
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: String(localized: "ОК"))
            if kind.hasCancel { alert.addButton(withTitle: String(localized: "Отмена")) }
            var field: NSTextField?
            if case .prompt(let text) = kind {
                let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
                input.stringValue = text
                alert.accessoryView = input
                alert.window.initialFirstResponder = input
                field = input
            }
            let result = { (response: NSApplication.ModalResponse) in
                response == .alertFirstButtonReturn ? field?.stringValue ?? "" : nil
            }
            guard let window = webView.window else { return result(alert.runModal()) }
            return await answer { finish in
                alert.beginSheetModal(for: window) { finish(result($0)) }
                return { [weak window] in
                    guard alert.window.isVisible else { return }
                    window?.endSheet(alert.window, returnCode: .cancel)
                }
            }
        #endif
    }

    /// - Parameter present: shows the dialog and returns the way to close it.
    private func answer(
        _ present: (@escaping (String?) -> Void) -> () -> Void
    ) async -> String? {
        await withCheckedContinuation { continuation in
            var isAnswered = false
            let finish: (String?) -> Void = { [weak self] result in
                guard !isAnswered else { return }
                isAnswered = true
                self?.close = nil
                continuation.resume(returning: result)
            }
            let dismiss = present(finish)
            guard !isAnswered else { return }
            close = {
                dismiss()
                finish(nil)
            }
        }
    }
}
