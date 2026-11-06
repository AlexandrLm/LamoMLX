#if os(iOS)
import SwiftUI
import SafariServices
import UIKit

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
#endif
