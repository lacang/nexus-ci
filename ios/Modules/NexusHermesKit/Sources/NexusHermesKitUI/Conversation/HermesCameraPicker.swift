#if canImport(SwiftUI)
import SwiftUI
import Foundation
import NexusHermesKit

#if os(iOS) && canImport(UIKit)
import UIKit
import AVFoundation

enum HermesCameraAccess {
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    static func request() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    continuation.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}

struct HermesCameraPicker: UIViewControllerRepresentable {
    let onImage: (Data) -> Void
    let onCancel: () -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = ["public.image"]
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: HermesCameraPicker

        init(parent: HermesCameraPicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let image = info[.originalImage] as? UIImage,
                  let data = image.jpegData(compressionQuality: 0.82),
                  !data.isEmpty else {
                parent.onError(L10n.string("attachments.camera.failed"))
                return
            }
            parent.onImage(data)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }
    }
}
#else
enum HermesCameraAccess {
    static var isAvailable: Bool { false }
    static func request() async -> Bool { false }
}

/// macOS/预览回退：不提供相机；调用方在 iOS 才显示入口。
struct HermesCameraPicker: View {
    let onImage: (Data) -> Void
    let onCancel: () -> Void
    let onError: (String) -> Void

    var body: some View {
        VStack(spacing: HermesSpace.md) {
            Image(systemName: "camera")
                .font(.largeTitle)
                .foregroundStyle(HermesPalette.textTertiary)
            Text(L10n.string("attachments.camera.unavailable"))
                .font(HermesFont.footnote)
                .foregroundStyle(HermesPalette.textSecondary)
            Button {
                onCancel()
            } label: {
                Text(L10n.string("common.close"))
            }
        }
        .padding(HermesSpace.xl)
    }
}
#endif
#endif
