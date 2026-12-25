#if canImport(SwiftUI)
import SwiftUI
import Foundation
import NexusHermesKit

struct HermesMessageRow: View {
    let message: ChatMessage
    var isQueued: Bool = false
    var onRetry: (() -> Void)?
    var onEdit: (() -> Void)?
    var onRetryTool: (() -> Void)?
    var isSpeaking: Bool = false
    var previewForPath: ((String) -> Data?)?
    var onSpeak: (() -> Void)?
    var onStopSpeaking: (() -> Void)?

    @State private var reasoningExpanded = false
    // R2-F-15：大字号下图标与气泡留白随 Dynamic Type 放大。
    @ScaledMetric(relativeTo: .body) private var rowIconTopPadding: CGFloat = 3
    @ScaledMetric(relativeTo: .body) private var bubbleInset: CGFloat = 48
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        switch message.role {
        case .user:
            userRow
        case .assistant, .tool:
            assistantRow
        case .system:
            HermesInlineMessage(message.text, tone: .info)
                .padding(.horizontal, HermesSpace.xs)
        }
    }

    private var userRow: some View {
        HStack(alignment: .bottom, spacing: HermesSpace.xs) {
            Spacer(minLength: bubbleInset)
            VStack(alignment: .trailing, spacing: HermesSpace.xs) {
                if !message.attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: HermesSpace.xs) {
                            ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, item in
                                HermesAttachmentChip(item: item, previewData: item["path"]?.stringValue.flatMap { previewForPath?($0) })
                            }
                        }
                    }
                }
                if !message.text.isEmpty {
                    Text(message.text)
                        .font(HermesFont.body)
                        .foregroundStyle(HermesPalette.textPrimary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, HermesSpace.md)
                        .padding(.vertical, HermesSpace.sm)
                        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
                            .fill(HermesPalette.stateTintAccent))
                        .overlay(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
                            .stroke(HermesPalette.separator, lineWidth: 1))
                }
                HStack(spacing: HermesSpace.xs) {
                    if let status = userStatusText {
                        HermesStatusPill(status, tone: userStatusTone)
                    }
                    if message.status == .failed, let onRetry {
                        Button(action: onRetry) {
                            Text(L10n.string("chat.retrySend"))
                                .font(HermesFont.caption2.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                    }
                    if message.serverMessageID != nil, let onEdit {
                        Button(action: onEdit) {
                            Text(L10n.string("chat.edit"))
                                .font(HermesFont.caption2.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                    }
                    if !message.text.isEmpty {
                        HermesCopyButton(message.text)
                    }
                }
            }
        }
    }

    private var assistantRow: some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HStack(alignment: .top, spacing: HermesSpace.sm) {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(HermesPalette.hermes)
                    .padding(.top, rowIconTopPadding)
                VStack(alignment: .leading, spacing: HermesSpace.sm) {
                    if message.isBackground {
                        HermesStatusPill(L10n.string("chat.background"), tone: .info)
                    }
                    if message.isInterim {
                        HermesStatusPill(L10n.string("chat.interim"), tone: .neutral)
                    }
                    if let reasoning = reasoningText {
                        VStack(alignment: .leading, spacing: HermesSpace.xs) {
                            Button {
                                reasoningExpanded.toggle()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: reasoningExpanded ? "chevron.down" : "chevron.right")
                                    Text(L10n.string("chat.reasoning"))
                                    Text(L10n.string(reasoningExpanded ? "chat.reasoning.hide" : "chat.reasoning.show"))
                                        .foregroundStyle(HermesPalette.accent)
                                }
                                .font(HermesFont.caption)
                                .foregroundStyle(HermesPalette.textSecondary)
                            }
                            .buttonStyle(.borderless)
                            if reasoningExpanded {
                                Text(reasoning)
                                    .font(HermesFont.footnote)
                                    .foregroundStyle(HermesPalette.textSecondary)
                                    .textSelection(.enabled)
                                    .padding(HermesSpace.sm)
                                    .background(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous)
                                        .fill(HermesPalette.groupedFill))
                            }
                        }
                    }
                    if !message.text.isEmpty {
                        HermesMarkdownText(message.text)
                    } else if message.toolCalls.isEmpty && message.status != .streaming {
                        Text(L10n.string("chat.empty.message"))
                            .font(HermesFont.footnote)
                            .foregroundStyle(HermesPalette.textTertiary)
                    }
                    if !message.toolCalls.isEmpty {
                        HermesToolTimelineView(
                            toolCalls: message.toolCalls,
                            awaitingApproval: false,
                            onRetry: onRetryTool
                        )
                    }
                    if let error = message.error, !error.isEmpty {
                        HermesErrorBanner(error, retry: onRetry)
                    }
                    HStack(spacing: HermesSpace.xs) {
                        if let status = assistantStatusText {
                            HermesStatusPill(status, tone: assistantStatusTone)
                        }
                        if let model = message.model, !model.isEmpty {
                            Text(L10n.string("chat.model"))
                                .font(HermesFont.caption2)
                                .foregroundStyle(HermesPalette.textTertiary)
                            Text(verbatim: model)
                                .font(HermesFont.caption2)
                                .foregroundStyle(HermesPalette.textTertiary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        }
                        Spacer(minLength: 0)
                        if let onSpeak, !message.text.isEmpty {
                            Button {
                                if isSpeaking, let onStopSpeaking {
                                    onStopSpeaking()
                                } else {
                                    onSpeak()
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: isSpeaking ? "stop.circle" : "speaker.wave.2")
                                    Text(L10n.string(isSpeaking ? "chat.stopSpeaking" : "chat.speak"))
                                }
                                .font(HermesFont.caption2)
                            }
                            .buttonStyle(.borderless)
                        }
                        if !message.text.isEmpty {
                            HermesCopyButton(message.text)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, HermesSpace.xs)
        .padding(.vertical, HermesSpace.xxs)
    }

    private var reasoningText: String? {
        let value = [message.reasoning, message.thinking]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
        return value.isEmpty ? nil : value
    }

    private var userStatusText: String? {
        if isQueued { return L10n.string("chat.queued") }
        switch message.status {
        case .pending: return L10n.string("chat.sending")
        case .sent, .completed: return nil
        case .streaming: return L10n.string("message.status.streaming")
        case .failed: return L10n.string("chat.notDelivered")
        case .interrupted: return L10n.string("chat.interrupted")
        }
    }

    private var userStatusTone: HermesTone {
        if isQueued { return .accent }
        switch message.status {
        case .failed: return .danger
        case .interrupted: return .warning
        case .pending, .streaming: return .accent
        case .sent, .completed: return .neutral
        }
    }

    private var assistantStatusText: String? {
        if message.interrupted || message.status == .interrupted { return L10n.string("chat.interrupted") }
        switch message.status {
        case .pending: return L10n.string("chat.sending")
        case .streaming: return L10n.string("message.status.streaming")
        case .failed: return L10n.string("message.status.failed")
        case .sent, .completed, .interrupted: return nil
        }
    }

    private var assistantStatusTone: HermesTone {
        switch message.status {
        case .failed: return .danger
        case .pending, .streaming: return .accent
        case .interrupted: return .warning
        case .sent, .completed: return .neutral
        }
    }

}

private struct HermesAttachmentChip: View {
    let item: JSONValue
    var previewData: Data?

    var body: some View {
        HStack(spacing: 6) {
            HermesAttachmentThumbnail(data: previewData, systemImage: "paperclip", size: 28)
            Text(name)
                .lineLimit(1)
        }
        .font(HermesFont.caption2)
        .foregroundStyle(HermesPalette.textSecondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Capsule().fill(HermesPalette.groupedFill))
    }

    private var name: String {
        if let value = item["name"]?.stringValue, !value.isEmpty { return value }
        if let value = item["filename"]?.stringValue, !value.isEmpty { return value }
        if let value = item["path"]?.stringValue, !value.isEmpty {
            return URL(fileURLWithPath: value).lastPathComponent
        }
        return L10n.string("chat.attachments")
    }
}

struct HermesBackgroundCard: View {
    let completion: BackgroundCompletion

    var body: some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack {
                HermesStatusPill(L10n.string("chat.background"), tone: .info)
                Spacer()
                Text(verbatim: completion.taskID)
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
            Text(completion.text)
                .font(HermesFont.footnote)
                .foregroundStyle(HermesPalette.textPrimary)
                .textSelection(.enabled)
            if let question = completion.question, !question.isEmpty {
                Text(question)
                    .font(HermesFont.caption)
                    .foregroundStyle(HermesPalette.textSecondary)
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .fill(HermesPalette.stateTintInfo))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .stroke(HermesPalette.info, lineWidth: 1))
        .padding(.horizontal, HermesSpace.xs)
    }
}

struct HermesToolTimelineView: View {
    let toolCalls: [ToolCallState]
    var awaitingApproval: Bool = false
    var onRetry: (() -> Void)?
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(spacing: HermesSpace.sm) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.caption)
                    .foregroundStyle(HermesPalette.textSecondary)
                Text(L10n.string("tool.timeline.title"))
                    .font(HermesFont.caption.weight(.semibold))
                    .foregroundStyle(HermesPalette.textSecondary)
                Text(L10n.format("tool.count", Int64(toolCalls.count)))
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
                Spacer(minLength: 0)
            }
            ForEach(toolCalls) { tool in
                HermesToolRow(
                    tool: tool,
                    isExpanded: expanded.contains(tool.toolID),
                    awaitingApproval: awaitingApproval,
                    onToggle: {
                        if expanded.contains(tool.toolID) {
                            expanded.remove(tool.toolID)
                        } else {
                            expanded.insert(tool.toolID)
                        }
                    },
                    onRetry: onRetry
                )
            }
        }
        .padding(HermesSpace.sm)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .fill(HermesPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .stroke(HermesPalette.separator, lineWidth: 1))
    }
}

private struct HermesToolRow: View {
    let tool: ToolCallState
    let isExpanded: Bool
    let awaitingApproval: Bool
    let onToggle: () -> Void
    let onRetry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .top, spacing: HermesSpace.sm) {
                Image(systemName: iconName)
                    .font(.footnote)
                    .foregroundStyle(phaseTone.color)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: HermesSpace.xs) {
                        Text(verbatim: tool.name)
                            .font(HermesFont.footnote.weight(.medium))
                            .foregroundStyle(HermesPalette.textPrimary)
                            .lineLimit(1)
                        HermesStatusPill(phaseText, tone: phaseTone)
                        if let duration = tool.durationS {
                            Text(L10n.format("tool.duration.seconds", duration))
                                .font(HermesFont.caption2)
                                .foregroundStyle(HermesPalette.textTertiary)
                        }
                    }
                    if let summary = tool.summary, !summary.isEmpty {
                        Text(summary)
                            .font(HermesFont.caption)
                            .foregroundStyle(HermesPalette.textSecondary)
                            .lineLimit(2)
                    } else if let preview = tool.preview, !preview.isEmpty {
                        Text(preview)
                            .font(HermesFont.caption)
                            .foregroundStyle(HermesPalette.textSecondary)
                            .lineLimit(2)
                    } else if tool.phase == .generating {
                        Text(L10n.string("tool.generating"))
                            .font(HermesFont.caption)
                            .foregroundStyle(HermesPalette.textTertiary)
                    }
                    if let fraction = tool.fraction {
                        HStack(spacing: HermesSpace.xs) {
                            ProgressView(value: min(max(fraction, 0), 1))
                                .controlSize(.small)
                            Text(L10n.format("tool.progress.percent", Int64(min(max(fraction, 0), 1) * 100)))
                                .font(HermesFont.caption2)
                                .foregroundStyle(HermesPalette.textTertiary)
                        }
                    } else if let message = tool.progressMessage, !message.isEmpty {
                        Text(message)
                            .font(HermesFont.caption)
                            .foregroundStyle(HermesPalette.textTertiary)
                    }
                }
                Spacer(minLength: 0)
                if tool.phase == .failed, let onRetry {
                    Button(action: onRetry) {
                        Text(L10n.string("tool.retry"))
                            .font(HermesFont.caption2.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                }
                Button(action: onToggle) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(L10n.string(isExpanded ? "tool.hideDetails" : "tool.showDetails")))
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: HermesSpace.sm) {
                    if let args = detailText(tool.argsText, tool.args) {
                        detailSection(L10n.string("tool.args"), value: args, copyKey: "tool.copyArgs")
                    }
                    if let result = detailText(tool.resultText, tool.result) {
                        detailSection(L10n.string("tool.result"), value: result, copyKey: "tool.copyResult")
                    }
                    if let error = tool.error, !error.isEmpty {
                        VStack(alignment: .leading, spacing: HermesSpace.xs) {
                            HStack {
                                Text(L10n.string("tool.error"))
                                    .font(HermesFont.caption.weight(.semibold))
                                    .foregroundStyle(HermesPalette.danger)
                                Spacer()
                                HermesCopyButton(error, label: L10n.string("tool.copyError"))
                            }
                            Text(error)
                                .font(HermesFont.monoSmall)
                                .foregroundStyle(HermesPalette.danger)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(HermesSpace.sm)
                                .background(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous)
                                    .fill(HermesPalette.stateTintDanger))
                                .overlay(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous)
                                    .stroke(HermesPalette.danger, lineWidth: 1))
                        }
                    }
                    if tool.phase == .failed {
                        Text(L10n.string("tool.failed.note"))
                            .font(HermesFont.caption)
                            .foregroundStyle(HermesPalette.textSecondary)
                        if onRetry != nil {
                            Text(L10n.string("tool.retry.hint"))
                                .font(HermesFont.caption2)
                                .foregroundStyle(HermesPalette.textTertiary)
                        }
                    }
                }
            }
        }
        .padding(HermesSpace.sm)
        .background(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous)
            .fill(HermesPalette.groupedFill))
    }

    private var iconName: String {
        switch tool.phase {
        case .generating: return "ellipsis.circle"
        case .running: return "gearshape.2"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        }
    }

    private var phaseText: String {
        switch tool.phase {
        case .generating: return L10n.string("tool.generating")
        case .running:
            return awaitingApproval ? L10n.string("tool.awaitingApproval") : L10n.string("tool.running")
        case .completed: return L10n.string("tool.completed")
        case .failed: return L10n.string("tool.failed")
        }
    }

    private var phaseTone: HermesTone {
        switch tool.phase {
        case .generating: return .neutral
        case .running: return awaitingApproval ? .warning : .accent
        case .completed: return .success
        case .failed: return .danger
        }
    }

    private func detailText(_ text: String?, _ value: JSONValue?) -> String? {
        if let text, !text.isEmpty { return text }
        if let value, !value.isNull { return value.displayText }
        return nil
    }

    private func detailSection(_ title: String, value: String, copyKey: String) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack {
                Text(title)
                    .font(HermesFont.caption.weight(.semibold))
                    .foregroundStyle(HermesPalette.textSecondary)
                Spacer()
                HermesCopyButton(value, label: L10n.string(copyKey))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: value)
                    .font(HermesFont.monoSmall)
                    .foregroundStyle(HermesPalette.textPrimary)
                    .textSelection(.enabled)
                    .padding(HermesSpace.sm)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous)
                .fill(HermesPalette.codeBackground))
        }
    }
}
#endif
