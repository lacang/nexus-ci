import SwiftUI
#if os(iOS)
import UIKit
#endif

struct ConversationFiles: View {
    @ObservedObject var model: AppModel
    let sid: String
    @State private var selected: SelectedAttachment?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            let items = model.attachments[model.attachmentsKey("hermes", sid)] ?? []
            if items.isEmpty { Text("暂无附件，或服务器尚未返回数据").foregroundStyle(.secondary) }
            ForEach(items) { item in
                Button { selected = SelectedAttachment(item: item, agent: "hermes", sid: sid) } label: {
                    Label(item.name ?? item.id, systemImage: "doc")
                }
            }
        }
        .navigationTitle("已上传文件")
        .task { if !sid.isEmpty { await model.loadAttachments("hermes", sid) } }
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        .sheet(item: $selected) { AttachmentPreviewSheet(model: model, selection: $0) }
    }
}

#if os(iOS)
struct NexusCameraPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) var dismiss
    var received: (UIImage) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: NexusCameraPicker
        init(parent: NexusCameraPicker) { self.parent = parent }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.received(image) }
            parent.dismiss()
        }
    }
}
#endif
