import SwiftUI

#if os(iOS)
    import UIKit
    typealias PlatformImage = UIImage
#elseif os(macOS)
    import AppKit
    typealias PlatformImage = NSImage
#endif

/// Decodes an attachment for display. The data is already an upright,
/// downscaled JPEG, so no orientation or size fix-up is needed here.
struct ChatImageView: View {
    let image: ChatImage

    var body: some View {
        if let platformImage = image.platformImage {
            platformImageView(platformImage)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                LAMColor.surfaceMuted
                Image(systemName: "photo")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
    }

    @ViewBuilder
    private func platformImageView(_ image: PlatformImage) -> Image {
        #if os(iOS)
            Image(uiImage: image)
        #else
            Image(nsImage: image)
        #endif
    }
}

extension ChatImage {
    @MainActor
    var platformImage: PlatformImage? {
        PlatformImage(data: data)
    }
}
