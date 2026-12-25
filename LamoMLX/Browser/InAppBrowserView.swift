import SwiftUI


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
