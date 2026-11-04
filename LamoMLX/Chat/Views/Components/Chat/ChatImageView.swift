import SwiftUI

#if os(iOS)
    import UIKit
    typealias PlatformImage = UIImage
#elseif os(macOS)
    import AppKit
    typealias PlatformImage = NSImage
#endif

/// Shows an attachment.
///
/// The data is already an upright, downscaled JPEG, so no orientation or size
/// fix-up is needed. What this view adds is that decoding never blocks the main
/// thread and never repeats: the decoded image is cached by attachment ID,
/// loaded off the main actor, and faded in over a quiet placeholder.
struct ChatImageView: View {
    let image: ChatImage

    @State private var loaded: PlatformImage?
    @State private var failed = false

    init(image: ChatImage) {
        self.image = image
        // A cached image appears immediately, with no placeholder flash when
        // LazyVStack recycles the row.
        _loaded = State(initialValue: ImageDecodeCache.image(for: image.id))
    }

    var body: some View {
        ZStack {
            if let loaded {
                platformImageView(loaded)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else if failed {
                FailedPlaceholder()
                    .transition(.opacity)
            } else {
                LoadingPlaceholder()
                    .transition(.opacity)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.22), value: loaded != nil)
        .animation(.easeOut(duration: 0.22), value: failed)
        .task(id: image.id) { await load() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Изображение")
        .accessibilityAddTraits(.isImage)
    }

    // MARK: - Loading

    private func load() async {
        let id = image.id

        if let cached = ImageDecodeCache.image(for: id) {
            loaded = cached
            failed = false
            return
        }

        loaded = nil
        failed = false

        let data = image.data
        let decoded = await Task.detached(priority: .userInitiated) { () -> UncheckedBox<PlatformImage>? in
            guard let platformImage = PlatformImage(data: data) else { return nil }
            #if os(iOS)
                // Force the JPEG decode here instead of on the first draw.
                return UncheckedBox(platformImage.preparingForDisplay() ?? platformImage)
            #else
                return UncheckedBox(platformImage)
            #endif
        }.value

        guard !Task.isCancelled else { return }

        if let decoded {
            ImageDecodeCache.store(decoded.value, for: id)
            loaded = decoded.value
        } else {
            failed = true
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

// MARK: - Placeholders

/// Тихая заглушка с медленным бликом, пока изображение декодируется.
private struct LoadingPlaceholder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            LAMColor.surfaceMuted

            if !reduceMotion {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let p = (t.truncatingRemainder(dividingBy: 1.6) / 1.6) * 2.0 - 0.5

                    LinearGradient(
                        colors: [.clear, LAMColor.textPrimary.opacity(0.07), .clear],
                        startPoint: UnitPoint(x: p - 0.4, y: 0.3),
                        endPoint: UnitPoint(x: p + 0.4, y: 0.7)
                    )
                }
            }

            Image(systemName: "photo")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(LAMColor.textTertiary)
        }
    }
}

/// Данные не удалось прочитать как изображение.
private struct FailedPlaceholder: View {
    var body: some View {
        ZStack {
            LAMColor.surfaceMuted

            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(LAMColor.textTertiary)
        }
    }
}

// MARK: - Cache

/// Декодированные изображения по ID вложения. `NSCache` сам освобождает
/// память при нехватке, поэтому лимиты нужны только как разумный потолок.
private enum ImageDecodeCache {
    private static let cache: NSCache<NSUUID, PlatformImage> = {
        let cache = NSCache<NSUUID, PlatformImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    static func image(for id: UUID) -> PlatformImage? {
        cache.object(forKey: id as NSUUID)
    }

    static func store(_ image: PlatformImage, for id: UUID) {
        cache.setObject(image, forKey: id as NSUUID, cost: cost(of: image))
    }

    /// Размер в памяти после декодирования: пиксели × 4 байта.
    private static func cost(of image: PlatformImage) -> Int {
        #if os(iOS)
            let width = image.size.width * image.scale
            let height = image.size.height * image.scale
        #else
            let width = image.size.width
            let height = image.size.height
        #endif
        return Int(width * height * 4)
    }
}

/// `UIImage`/`NSImage` неизменяемы после создания; коробка нужна только затем,
/// чтобы вернуть декодированную картинку из фоновой задачи.
private nonisolated struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

// MARK: - ChatImage

extension ChatImage {
    /// Синхронный доступ для остальных экранов; использует тот же кэш,
    /// так что повторное декодирование не происходит.
    @MainActor
    var platformImage: PlatformImage? {
        if let cached = ImageDecodeCache.image(for: id) {
            return cached
        }
        guard let decoded = PlatformImage(data: data) else { return nil }
        ImageDecodeCache.store(decoded, for: id)
        return decoded
    }
}