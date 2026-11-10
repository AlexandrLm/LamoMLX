#if os(iOS)
    import AVFoundation
    import SwiftUI
    import UIKit

    /// Camera access and the system photo-camera sheet. Kept iOS-only: the
    /// macOS build hides the menu item because AppKit needs a custom
    /// AVCaptureSession preview.
    enum CameraCapture {
        static var isAvailable: Bool {
            UIImagePickerController.isSourceTypeAvailable(.camera)
        }

        static var deniedMessage: String {
            String(
                localized:
                    "Доступ к камере запрещён. Разрешите его в Настройках.")
        }

        static func requestAccess() async -> Bool {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                return true
            case .notDetermined:
                return await withCheckedContinuation { continuation in
                    AVCaptureDevice.requestAccess(for: .video) { granted in
                        continuation.resume(returning: granted)
                    }
                }
            default:
                return false
            }
        }
    }

    struct CameraPicker: UIViewControllerRepresentable {
        let onCapture: (Data) -> Void
        let onCancel: () -> Void

        func makeUIViewController(context: Context) -> UIImagePickerController {
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.cameraCaptureMode = .photo
            if UIImagePickerController.isCameraDeviceAvailable(.rear) {
                picker.cameraDevice = .rear
            }
            picker.allowsEditing = false
            picker.delegate = context.coordinator
            return picker
        }

        func updateUIViewController(
            _ uiViewController: UIImagePickerController,
            context: Context
        ) {
            context.coordinator.parent = self
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(parent: self)
        }

        final class Coordinator: NSObject, UIImagePickerControllerDelegate,
            UINavigationControllerDelegate
        {
            var parent: CameraPicker

            init(parent: CameraPicker) {
                self.parent = parent
            }

            func imagePickerController(
                _ picker: UIImagePickerController,
                didFinishPickingMediaWithInfo info: [
                    UIImagePickerController.InfoKey: Any
                ]
            ) {
                guard
                    let image = info[.originalImage] as? UIImage,
                    let data = image.jpegData(compressionQuality: 0.92)
                else {
                    parent.onCancel()
                    return
                }
                parent.onCapture(data)
            }

            func imagePickerControllerDidCancel(
                _ picker: UIImagePickerController
            ) {
                parent.onCancel()
            }
        }
    }
#endif
