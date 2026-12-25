#if os(iOS)
import Foundation
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

/// Native file chooser for `<input type=file>` (iOS 18.4+ `runOpenPanelWith`).
/// Offers Photos (PHPicker), Camera (photo + video), and Files (copy into a staging
/// directory). Everything else about file upload still runs inside the web page.
@MainActor
final class DSHFilePanel: NSObject {
    private var completion: (([URL]?) -> Void)?
    private var allowsMultiple = false
    private var allowsDirectories = false
    private weak var activePicker: UIViewController?
    private var stagingDir: URL?
    private let maxFiles = 32
    private let maxTotalBytes: Int64 = 200 * 1024 * 1024

    func present(allowsMultipleSelection: Bool, allowsDirectories: Bool, completion: @escaping ([URL]?) -> Void) {
        self.completion = completion
        self.allowsMultiple = allowsMultipleSelection
        self.allowsDirectories = allowsDirectories
        guard let top = DSHUI.topViewController(), !(top is UIAlertController) else {
            finish(nil)
            return
        }
        let sheet = UIAlertController(title: CoreL10n.string("添加文件"), message: allowsDirectories ? CoreL10n.string("可选择照片、相机或文件夹") : CoreL10n.string("可选择照片、相机或文件"), preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: CoreL10n.string("照片与视频"), style: .default) { [weak self] _ in self?.pickPhotos() })
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            sheet.addAction(UIAlertAction(title: CoreL10n.string("拍照或录像"), style: .default) { [weak self] _ in self?.pickCamera() })
        }
        sheet.addAction(UIAlertAction(title: allowsDirectories ? CoreL10n.string("选择文件夹") : CoreL10n.string("选择文件"), style: .default) { [weak self] _ in self?.pickDocuments() })
        sheet.addAction(UIAlertAction(title: CoreL10n.string("取消"), style: .cancel) { [weak self] _ in self?.finish(nil) })
        activePicker = sheet
        top.present(sheet, animated: true)
    }

    func cancel() {
        let picker = activePicker
        activePicker = nil
        let done: () -> Void = { [weak self] in self?.finish(nil) }
        if let picker, picker.presentingViewController != nil {
            picker.dismiss(animated: false, completion: done)
        } else {
            done()
        }
    }

    // MARK: Staging

    private func stagingDirectory() -> URL {
        if let stagingDir { return stagingDir }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-dsh/uploads", isDirectory: true)
        let dir = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        stagingDir = dir
        // Uploaded copies are temporary; remove them after the page has had time to read them.
        let dirToRemove = dir
        DispatchQueue.main.asyncAfter(deadline: .now() + 30 * 60) {
            try? FileManager.default.removeItem(at: dirToRemove)
        }
        return dir
    }

    private func finish(_ urls: [URL]?) {
        guard let completion else { return }
        self.completion = nil
        activePicker = nil
        var accepted = urls ?? []
        let dir = stagingDir
        stagingDir = nil

        if accepted.count > maxFiles {
            accepted = []
            showLimitAlert(CoreL10n.format("一次最多添加 %@ 个文件。", String(describing: maxFiles)))
        } else {
            let total = accepted.reduce(Int64(0)) { partial, url in
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
                return partial + Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            }
            if total > maxTotalBytes {
                accepted = []
                showLimitAlert(CoreL10n.string("一次最多上传 200 MiB。"))
            }
        }
        if accepted.isEmpty, let dir { try? FileManager.default.removeItem(at: dir) }
        completion(accepted.isEmpty ? nil : accepted)
    }

    private func showLimitAlert(_ message: String) {
        let alert = UIAlertController(title: CoreL10n.string("文件过多或过大"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CoreL10n.string("好"), style: .default))
        DSHUI.present(alert)
    }

    // MARK: Photos

    private func pickPhotos() {
        var config = PHPickerConfiguration()
        config.filter = .any(of: [.images, .videos])
        config.selectionLimit = allowsMultiple ? 0 : 1
        config.preferredAssetRepresentationMode = .compatible
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        activePicker = picker
        guard let top = DSHUI.topViewController() else {
            finish(nil)
            return
        }
        top.dismiss(animated: true) { [weak self] in
            guard let presenter = DSHUI.topViewController() else { self?.finish(nil); return }
            presenter.present(picker, animated: true)
        }
    }

    private func processPickerResults(_ results: [PHPickerResult]) {
        guard !results.isEmpty else {
            finish(nil)
            return
        }
        let dir = stagingDirectory()
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for (index, result) in results.enumerated() {
            let provider = result.itemProvider
            let preferred: String
            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                preferred = UTType.movie.identifier
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                preferred = UTType.image.identifier
            } else {
                preferred = provider.registeredTypeIdentifiers.first ?? UTType.data.identifier
            }
            group.enter()
            provider.loadFileRepresentation(forTypeIdentifier: preferred) { source, _ in
                defer { group.leave() }
                guard let source else { return }
                let fallbackExtension = UTType(preferred)?.preferredFilenameExtension ?? source.pathExtension
                let rawName = provider.suggestedName ?? source.lastPathComponent
                let candidate = rawName.contains(".") ? rawName : "\(rawName).\(fallbackExtension)"
                let name = DSHSanitize.filename(candidate, fallback: "file-\(index + 1)")
                let dest = dir.appendingPathComponent(String(format: "%02d-%@", index, name))
                do {
                    try FileManager.default.copyItem(at: source, to: dest)
                    lock.lock(); urls.append(dest); lock.unlock()
                } catch {}
            }
        }
        group.notify(queue: .main) { [weak self] in
            lock.lock(); let picked = urls; lock.unlock()
            self?.finish(picked.sorted { $0.lastPathComponent < $1.lastPathComponent })
        }
    }

    // MARK: Camera

    private func pickCamera() {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.videoQuality = .typeHigh
        picker.delegate = self
        activePicker = picker
        guard let presenter = DSHUI.topViewController() else {
            finish(nil)
            return
        }
        presenter.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            if let top = DSHUI.topViewController() {
                top.present(picker, animated: true)
            } else {
                self.finish(nil)
            }
        }
    }

    // MARK: Documents

    private func pickDocuments() {
        let types: [UTType] = allowsDirectories ? [.folder] : [.item]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = allowsMultiple && !allowsDirectories
        picker.delegate = self
        activePicker = picker
        guard let presenter = DSHUI.topViewController() else {
            finish(nil)
            return
        }
        presenter.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            if let top = DSHUI.topViewController() {
                top.present(picker, animated: true)
            } else {
                self.finish(nil)
            }
        }
    }
}

// MARK: - PHPickerViewControllerDelegate

extension DSHFilePanel: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        activePicker = nil
        picker.dismiss(animated: true) { [weak self] in
            self?.processPickerResults(results)
        }
    }
}

// MARK: - UIImagePickerControllerDelegate

extension DSHFilePanel: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        activePicker = nil
        let dir = stagingDirectory()
        picker.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            if let videoURL = info[.mediaURL] as? URL {
                let ext = videoURL.pathExtension.isEmpty ? "mov" : videoURL.pathExtension
                let dest = dir.appendingPathComponent("camera-\(UUID().uuidString.prefix(8)).\(ext)")
                do {
                    try FileManager.default.copyItem(at: videoURL, to: dest)
                    self.finish([dest])
                } catch {
                    self.finish(nil)
                }
                return
            }
            if let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage) {
                guard let data = image.jpegData(compressionQuality: 0.9) else {
                    self.finish(nil)
                    return
                }
                let dest = dir.appendingPathComponent("camera-\(UUID().uuidString.prefix(8)).jpg")
                do {
                    try data.write(to: dest, options: .atomic)
                    self.finish([dest])
                } catch {
                    self.finish(nil)
                }
                return
            }
            self.finish(nil)
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        activePicker = nil
        picker.dismiss(animated: true) { [weak self] in self?.finish(nil) }
    }
}

// MARK: - UIDocumentPickerDelegate

extension DSHFilePanel: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        activePicker = nil
        let dir = stagingDirectory()
        controller.dismiss(animated: true) { [weak self] in
            var staged: [URL] = []
            for (index, url) in urls.enumerated() {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let name = DSHSanitize.filename(url.lastPathComponent, fallback: "file-\(index + 1)")
                let dest = dir.appendingPathComponent(String(format: "%02d-%@", index, name))
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    staged.append(dest)
                } catch {}
            }
            self?.finish(staged)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        activePicker = nil
        controller.dismiss(animated: true) { [weak self] in self?.finish(nil) }
    }
}
#endif
