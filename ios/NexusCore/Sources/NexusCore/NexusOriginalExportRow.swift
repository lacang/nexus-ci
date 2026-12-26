import SwiftUI
import Foundation

struct NexusOriginalExportRow:View {
    let record:NexusGeneratedImage
    let saveToPhotos:@MainActor () async->Void
    @State private var ready:URL?
    @State private var status:String?
    nonisolated static func verify(_ record:NexusGeneratedImage) async -> URL? {
        await Task.detached(priority:.userInitiated){NexusImageHistory.verifiedOriginal(record)}.value
    }
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            if let receipt=record.original {
                Text("保留供应商原文件 · "+receipt.extensionName.uppercased()+" · "+ByteCountFormatter.string(fromByteCount:Int64(receipt.bytes),countStyle:.file))
                    .font(.caption2).foregroundStyle(.secondary)
                Text("原文件可能仍包含源元数据。普通分享使用本机清理后的图像；需要原始字节时再明确选择。").font(.caption2).foregroundStyle(.secondary)
                HStack {
                    if let ready {
                        ShareLink(item:ready){Label("导出供应商原文件",systemImage:"doc")}
                        #if os(iOS)
                        Button("原文件存相册"){Task{await saveToPhotos()}}
                        #endif
                    }else{Button("校验原文件"){Task{ready=await Self.verify(record);status=ready == nil ? "文件缺失或摘要不匹配，不能导出。":nil}}}
                }.font(.footnote)
                if let status {Text(status).font(.caption2).foregroundStyle(.red)}
            }
        }.id(record.id)
    }
}
