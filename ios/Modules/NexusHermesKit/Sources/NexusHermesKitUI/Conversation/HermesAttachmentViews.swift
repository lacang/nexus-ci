#if canImport(SwiftUI)
import SwiftUI
import Foundation
import NexusHermesKit

#if canImport(UIKit) && os(iOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct HermesAttachmentThumbnail: View {
    let data: Data?
    let systemImage: String
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let data, let image = Self.image(from: data) {
                image
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.38))
                    .foregroundStyle(HermesPalette.textSecondary)
                    .frame(width: size, height: size)
                    .background(HermesPalette.groupedFill.opacity(0.6))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous))
    }

    private static func image(from data: Data) -> Image? {
        #if canImport(UIKit) && os(iOS)
        if let ui = UIImage(data: data) { return Image(uiImage: ui) }
        #elseif canImport(AppKit)
        if let ns = NSImage(data: data) { return Image(nsImage: ns) }
        #endif
        return nil
    }
}

struct HermesPendingAttachmentStrip: View {
    @ObservedObject var model: HermesWorkspaceModel
    let sessionID: String
    let attachments: [HermesPendingAttachment]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: HermesSpace.sm) {
                ForEach(attachments) { attachment in
                    chip(attachment)
                }
            }
            .padding(.vertical, HermesSpace.xxs)
        }
    }

    private func chip(_ attachment: HermesPendingAttachment) -> some View {
        HStack(spacing: HermesSpace.xs) {
            HermesAttachmentThumbnail(
                data: attachment.kind == .image ? attachment.data : nil,
                systemImage: attachment.kind == .media ? "waveform" : "doc",
                size: 36
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: attachment.filename)
                    .font(HermesFont.caption)
                    .foregroundStyle(HermesPalette.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(attachment.data.count), countStyle: .file))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                    switch attachment.state {
                    case .pending, .uploading:
                        ProgressView().controlSize(.small)
                    case .uploaded:
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(HermesPalette.success)
                    case .failed:
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(HermesPalette.danger)
                    }
                }
            }
            .frame(maxWidth: 150, alignment: .leading)
            if attachment.state == .failed {
                Button {
                    Task { await model.retryAttachment(sessionID: sessionID, id: attachment.id) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(L10n.string("attachments.retry")))
            }
            if attachment.state != .uploading {
                Button(role: .destructive) {
                    model.removeAttachment(sessionID: sessionID, id: attachment.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(L10n.string("attachments.remove")))
            }
        }
        .padding(.horizontal, HermesSpace.sm)
        .padding(.vertical, HermesSpace.xs)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous).fill(HermesPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous).stroke(
            attachment.state == .failed ? HermesPalette.danger.opacity(0.5) : HermesPalette.separator.opacity(0.5),
            lineWidth: 1
        ))
    }
}
#endif
