#if os(iOS)
    import Photos
    import SwiftUI
    import UIKit

    // MARK: - Library

    /// The newest photos of the library for the attachment sheet.
    ///
    /// Access is never requested on its own: the strip shows a tile and asks
    /// only when the user taps it. Limited access shows the photos the user
    /// shared; the full system picker stays one row below for everything else.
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

    // MARK: - Strip

    /// Camera, the newest photos and a "more" tile in one horizontal row.
    /// Tapping photos selects them in order; the sheet attaches the selection.
    struct RecentPhotosStrip: View {
        let library: RecentPhotoLibrary
        let showsCamera: Bool
        let isEnabled: Bool
        @Binding var selection: [String]
        let selectionLimit: Int
        let onCamera: () -> Void
        let onAllPhotos: () -> Void

        static let side: CGFloat = 84

        var body: some View {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    if showsCamera {
                        iconTile(
                            systemImage: "camera",
                            title: String(localized: "Камера"),
                            action: onCamera
                        )
                    }

                    switch library.access {
                    case .notDetermined:
                        iconTile(
                            systemImage: "photo.stack",
                            title: String(localized: "Показать фото"),
                            action: { Task { await library.requestAccess() } }
                        )
                    case .granted:
                        ForEach(library.assets, id: \.localIdentifier) { asset in
                            RecentPhotoTile(
                                asset: asset,
                                order: selection.firstIndex(of: asset.localIdentifier)
                                    .map { $0 + 1 },
                                action: { toggle(asset.localIdentifier) }
                            )
                        }
                        iconTile(
                            systemImage: "ellipsis",
                            title: String(localized: "Все фото"),
                            action: onAllPhotos
                        )
                    case .unknown, .denied:
                        EmptyView()
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .frame(height: Self.side)
            .scrollBounceBehavior(.basedOnSize)
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.4)
            .sensoryFeedback(.selection, trigger: selection)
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

        private func iconTile(
            systemImage: String,
            title: String,
            action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                VStack(spacing: 6) {
                    Image(systemName: systemImage)
                        .font(.system(size: 20, weight: .regular))
                    Text(title)
                        .font(LAMFont.label(11))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(LAMColor.textPrimary)
                .padding(6)
                .frame(width: Self.side, height: Self.side)
                .lamSurface(
                    RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous),
                    fill: LAMColor.surface
                )
                .contentShape(
                    RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous))
            }
            .buttonStyle(LAMPressableStyle(scale: 0.95, pressedOpacity: 0.85))
            .accessibilityLabel(title)
        }
    }

    // MARK: - Tile

    private struct RecentPhotoTile: View {
        let asset: PHAsset
        /// 1-based position in the selection, `nil` when not selected.
        let order: Int?
        let action: () -> Void

        @Environment(\.displayScale) private var displayScale
        @State private var image: UIImage?

        private var shape: RoundedRectangle {
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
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
                .frame(width: RecentPhotosStrip.side, height: RecentPhotosStrip.side)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        order == nil ? LAMColor.border : LAMColor.accent,
                        lineWidth: order == nil ? 0.75 : 3)
                }
                .overlay(alignment: .topTrailing) { badge.padding(6) }
                .contentShape(shape)
            }
            .buttonStyle(LAMPressableStyle(scale: 0.95))
            .lamAnimation(.snappy(duration: 0.18), value: order)
            .task(id: asset.localIdentifier) {
                let loaded = await RecentPhotoLibrary.thumbnail(
                    for: asset,
                    pixelSide: RecentPhotosStrip.side * displayScale)
                withAnimation(.easeOut(duration: 0.15)) { image = loaded }
            }
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(order == nil ? [] : .isSelected)
        }

        @ViewBuilder
        private var badge: some View {
            if let order {
                Text("\(order)")
                    .font(LAMFont.label(12).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(LAMColor.onSignal)
                    .frame(width: 22, height: 22)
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
