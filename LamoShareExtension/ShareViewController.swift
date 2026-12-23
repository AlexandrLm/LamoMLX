import SwiftUI

#if os(iOS)
    import UIKit
    typealias PlatformViewController = UIViewController
#else
    import AppKit
    typealias PlatformViewController = NSViewController
#endif

/// The share sheet's entry point: copies what is shared into the app group.
/// The app reads it when it is opened next.
final class ShareViewController: PlatformViewController {
    private lazy var model = ShareModel(
        items: extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? [],
        finish: { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        },
        cancel: { [weak self] in
            self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        })

    #if os(iOS)
        override func viewDidLoad() {
            super.viewDidLoad()
            let host = UIHostingController(rootView: ShareView(model: model))
            addChild(host)
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }
    #else
        override func loadView() {
            let host = NSHostingView(rootView: ShareView(model: model).frame(width: 360, height: 400))
            host.frame = NSRect(x: 0, y: 0, width: 360, height: 400)
            view = host
        }
    #endif
}
