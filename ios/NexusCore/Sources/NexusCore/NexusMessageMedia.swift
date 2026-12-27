import SwiftUI

/// Message controls are never hollow: authorised attachments use their source
/// resolver; an attachment without one has an explicit, read-only info action.
struct NexusMessageMedia: View {
    let message: ChatMessage
    var onAttachment: ((AttachmentItem) -> Void)?
    @State private var selection: Selection?

    private struct Selection: Identifiable {
        enum Content { case image(Int); case info(String) }
        let id = UUID()
        let messageID: UUID
        let content: Content
    }
    @ViewBuilder var body: some View {
        if !message.localImages.isEmpty || !message.attachments.isEmpty || message.unavailableImage {
            VStack(alignment:.leading, spacing:4) {
                ForEach(Array(message.localImages.enumerated()),id:\.offset) { index, data in
                    if let image = nexusImageFromData(data) {
                        Button { selection = Selection(messageID:message.id,content:.image(index)) } label: {
                            image.resizable().scaledToFit().frame(maxWidth:180,maxHeight:180)
                                .clipShape(RoundedRectangle(cornerRadius:NexusRadius.md,style:.continuous))
                                .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("查看图片 " + String(index+1))
                            .accessibilityHint("打开后可放大")
                    } else {
                        Label("本机图片无法读取",systemImage:"photo").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if message.unavailableImage && message.localImages.isEmpty {
                    Label("图片暂不可预览，未取得原图",systemImage:"photo").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(message.attachments) { file in
                    Button {
                        if let onAttachment { onAttachment(file) }
                        else { selection = Selection(messageID:message.id,content:.info(file.id)) }
                    } label: {
                        Group {
                            if file.kind == "image" && onAttachment != nil {
                                NexusHistoryThumbnail(file:file)
                            } else { Label(Self.name(file),systemImage:onAttachment == nil ? "info.circle" : "paperclip") }
                        }
                            .font(NexusFont.caption2).foregroundStyle(Color.nexusAccent).lineLimit(2)
                            .padding(.horizontal,NexusSpace.sm).padding(.vertical,NexusSpace.xs)
                            .frame(minHeight:NexusRadius.control).contentShape(Rectangle())
                            .background(RoundedRectangle(cornerRadius:NexusRadius.sm,style:.continuous).fill(Color.nexusGroupedFill))
                    }.buttonStyle(.plain)
                        .accessibilityHint(onAttachment == nil ? "查看文件信息，本机未提供原文件" : "打开附件")
                }
            }
            .sheet(item:$selection) { item in
                if message.id == item.messageID {
                    switch item.content {
                    case .image(let i):
                        if message.localImages.indices.contains(i), let image = nexusImageFromData(message.localImages[i]) {
                            NexusZoomImage(image:image)
                        } else { Text("图片已不在当前消息中。") }
                    case .info(let id):
                        if let file = message.attachments.first(where:{ $0.id == id }) {
                            NavigationStack {
                                List {
                                    KeyValueRow("文件名",Self.name(file))
                                    KeyValueRow("格式",file.media_type ?? file.kind)
                                    KeyValueRow("大小",file.size.flatMap { $0 >= 0 ? ByteCountFormatter.string(fromByteCount:Int64($0), countStyle:.file) : nil })
                                    Text("这条消息只提供了附件信息，不能预览或下载原文件。").font(.caption).foregroundStyle(.secondary)
                                }.nexusNavigationSurface().navigationTitle("附件信息")
                                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { selection=nil } } }
                            }
                        } else { Text("附件已不在当前消息中。") }
                    }
                }
            }
            .onChange(of:message.id) { _ in selection = nil }
        }
    }
    private static func name(_ file:AttachmentItem) -> String {
        guard let value = file.name, !value.isEmpty else { return "附件" }
        let path = value.prefix { $0 != "?" && $0 != "#" }
        let name = (String(path) as NSString).lastPathComponent
        return name.isEmpty ? "附件" : name
    }
}
