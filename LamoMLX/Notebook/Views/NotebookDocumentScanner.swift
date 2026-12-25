#if os(iOS)
    import SwiftUI
    import UIKit
    import VisionKit
    import os

    /// The system document camera. The pages come back as one PDF, so a scan
    /// goes the way of every other document: recognition, search, citations
    /// with the place on the page.
    struct NotebookDocumentScanner: UIViewControllerRepresentable {
        let onScan: (Data) -> Void
        let onClose: () -> Void

        static var isAvailable: Bool { VNDocumentCameraViewController.isSupported }

        func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
            let controller = VNDocumentCameraViewController()
            controller.delegate = context.coordinator
            return controller
        }

        func updateUIViewController(
            _ controller: VNDocumentCameraViewController, context: Context
        ) {
            context.coordinator.parent = self
        }

        func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

        final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
            var parent: NotebookDocumentScanner

            init(parent: NotebookDocumentScanner) { self.parent = parent }

            func documentCameraViewController(
                _ controller: VNDocumentCameraViewController,
                didFinishWith scan: VNDocumentCameraScan
            ) {
                let pages = (0..<scan.pageCount).map(scan.imageOfPage(at:))
                let onScan = parent.onScan
                parent.onClose()
                guard !pages.isEmpty else { return }
                Task { onScan(await Self.pdf(pages)) }
            }

            func documentCameraViewControllerDidCancel(
                _ controller: VNDocumentCameraViewController
            ) {
                parent.onClose()
            }

            func documentCameraViewController(
                _ controller: VNDocumentCameraViewController, didFailWithError error: any Error
            ) {
                AppLog.notebook.error("Scanning failed: \(error, privacy: .public)")
                parent.onClose()
            }

            /// Pages keep the pixels of the camera at 200 dpi: enough for
            /// recognition, and a ten-page scan stays under the size limit.
            /// Compressing twenty photos takes seconds, so not on the main
            /// thread.
            @concurrent
            nonisolated static func pdf(_ pages: [UIImage]) async -> Data {
                let renderer = UIGraphicsPDFRenderer(bounds: .zero)
                return renderer.pdfData { context in
                    for page in pages {
                        let pixels = CGSize(
                            width: page.size.width * page.scale,
                            height: page.size.height * page.scale)
                        let scale = min(72.0 / 200, 842 / max(pixels.width, pixels.height, 1))
                        let bounds = CGRect(
                            x: 0, y: 0, width: pixels.width * scale, height: pixels.height * scale)
                        context.beginPage(withBounds: bounds, pageInfo: [:])
                        let compressed = page.jpegData(compressionQuality: 0.8)
                            .flatMap(UIImage.init(data:))
                        (compressed ?? page).draw(in: bounds)
                    }
                }
            }
        }
    }
#endif
