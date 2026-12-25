#if os(iOS)
    import Photos
    import SwiftUI
    import UIKit

    // MARK: - Library

    /// The newest photos of the library for the attachment sheet.
    ///
    /// Access is never requested on its own: the sheet shows a card and asks
    /// only when the user taps it. Limited access shows the photos the user
    /// shared; the full system picker stays right below for everything else.
    @Observable
    final class RecentPhotoLibrary {
        enum Access: Equatable {
            case unknown
            case notDetermined
            case granted
            case denied
        }

        private(set) var access: Access = .unknown
        private(set) var assets: [PHAsset] = []

        private static let fetchLimit = 30

        func refresh() {
            apply(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        }

        func requestAccess() async {
            apply(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
        }

        private func apply(_ status: PHAuthorizationStatus) {
            switch status {
            case .authorized, .limited:
                access = .granted
                loadAssets()
            case .notDetermined:
                access = .notDetermined
            default:
                access = .denied
                assets = []
            }
        }

        private func loadAssets() {
            let options = PHFetchOptions()
            options.sortDescriptors = [
                NSSortDescriptor(key: "creationDate", ascending: false)
            ]
            options.fetchLimit = Self.fetchLimit
            let result = PHAsset.fetchAssets(with: .image, options: options)
            var list: [PHAsset] = []
            list.reserveCapacity(result.count)
            result.enumerateObjects { asset, _, _ in list.append(asset) }
            assets = list
        }

        // The handlers below may run off the main thread, so the wrappers
        // stay nonisolated: a main-actor closure would trap there.

        /// A square thumbnail. `highQualityFormat` calls the handler once,
        /// which the continuation requires.
        nonisolated static func thumbnail(
            for asset: PHAsset,
            pixelSide: CGFloat
        ) async -> UIImage? {
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            return await withCheckedContinuation { continuation in
                PHImageManager.default().requestImage(
                    for: asset,
                    targetSize: CGSize(width: pixelSide, height: pixelSide),
                    contentMode: .aspectFill,
                    options: options
                ) { image, _ in
                    continuation.resume(returning: image)
                }
            }
        }

        /// The original bytes (HEIC or JPEG), fetched from iCloud if needed.
        /// `ChatImage.prepare` and OCR read them through ImageIO.
        nonisolated static func imageData(for asset: PHAsset) async -> Data? {
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.version = .current
            options.isNetworkAccessAllowed = true
            return await withCheckedContinuation { continuation in
                PHImageManager.default().requestImageDataAndOrientation(
                    for: asset,
                    options: options
                ) { data, _, _, _ in
                    continuation.resume(returning: data)
                }
            }
        }
    }

    // MARK: - Grid

    /// The newest photos in two rows that scroll sideways. The last one is large:
    /// most often it is the photo just taken. Tapping selects photos in order;
    /// the sheet attaches the selection.
    struct RecentPhotosGrid: View {
        let assets: [PHAsset]
        let isEnabled: Bool
        @Binding var selection: [String]
        let selectionLimit: Int

        private static let side: CGFloat = 92
        private static let gap: CGFloat = 6
        private static let largeSide = side * 2 + gap

        var body: some View {
            ScrollView(.horizontal) {
                HStack(spacing: Self.gap) {
                    if let newest = assets.first {
                        tile(newest, side: Self.largeSide)
                    }
                    LazyHGrid(
                        rows: Array(
                            repeating: GridItem(.fixed(Self.side), spacing: Self.gap), count: 2),
                        spacing: Self.gap
                    ) {
                        ForEach(assets.dropFirst(), id: \.localIdentifier) { asset in
                            tile(asset, side: Self.side)
                        }
                    }
                }
                .padding(.horizontal, LAMSpace.screen)
            }
            .scrollIndicators(.hidden)
            .frame(height: Self.largeSide)
            .scrollBounceBehavior(.basedOnSize)
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : LAMOpacity.disabled)
            .sensoryFeedback(.selection, trigger: selection)
        }

        private func tile(_ asset: PHAsset, side: CGFloat) -> some View {
            RecentPhotoTile(
                asset: asset,
                side: side,
                order: selection.firstIndex(of: asset.localIdentifier).map { $0 + 1 },
                action: { toggle(asset.localIdentifier) }
            )
        }

        /// With a limit of one (text models read photos through OCR one at a
        /// time) a tap replaces the choice instead of refusing it.
        private func toggle(_ id: String) {
            if let index = selection.firstIndex(of: id) {
                selection.remove(at: index)
            } else if selection.count < selectionLimit {
                selection.append(id)
            } else if selectionLimit == 1 {
                selection = [id]
            }
        }
    }

    // MARK: - Tile

    private struct RecentPhotoTile: View {
        let asset: PHAsset
        let side: CGFloat
        /// 1-based position in the selection, `nil` when not selected.
        let order: Int?
        let action: () -> Void

        @Environment(\.displayScale) private var displayScale
        @State private var image: UIImage?

        private var shape: RoundedRectangle {
            RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
        }

        var body: some View {
            Button(action: action) {
                ZStack {
                    LAMColor.surfaceMuted
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .transition(.opacity)
                    }
                }
                .frame(width: side, height: side)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline)
                }
                // A chosen photo steps back into a signal frame.
                .scaleEffect(order == nil ? 1 : 1 - 12 / side)
                .background {
                    shape.fill(order == nil ? .clear : LAMColor.signal)
                }
                .overlay(alignment: .topTrailing) { badge.padding(8) }
                .contentShape(shape)
            }
            .buttonStyle(.lamIcon)
            .lamAnimation(LAMMotion.move, value: order)
            .task(id: asset.localIdentifier) {
                let loaded = await RecentPhotoLibrary.thumbnail(
                    for: asset,
                    pixelSide: side * displayScale)
                withLAMAnimation(LAMMotion.fade) { image = loaded }
            }
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(order == nil ? [] : .isSelected)
        }

        @ViewBuilder
        private var badge: some View {
            if let order {
                Text("\(order)")
                    .font(LAMFont.label.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(LAMColor.onSignal)
                    .frame(width: 24, height: 24)
                    .background(LAMColor.signal, in: Circle())
                    .transition(.scale.combined(with: .opacity))
            } else {
                Circle()
                    .strokeBorder(.white, lineWidth: 1.5)
                    .background(.black.opacity(0.2), in: Circle())
                    .frame(width: 22, height: 22)
                    .transition(.opacity)
            }
        }

        private var accessibilityLabel: String {
            guard let date = asset.creationDate else {
                return String(localized: "Фото")
            }
            let formatted = date.formatted(date: .abbreviated, time: .shortened)
            return String(localized: "Фото, \(formatted)")
        }
    }
#endif
