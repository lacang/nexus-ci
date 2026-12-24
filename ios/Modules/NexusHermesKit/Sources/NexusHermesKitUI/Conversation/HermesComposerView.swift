#if canImport(SwiftUI)
import SwiftUI
import Foundation
import NexusHermesKit

struct HermesComposerView: View {
    @ObservedObject var model: HermesWorkspaceModel
    let sessionID: String
    @FocusState private var focused: Bool

    private var draft: Binding<String> {
        Binding(
            get: { model.draft(for: sessionID) },
            set: { model.setDraft($0, for: sessionID) }
        )
    }

    private var turnState: TurnState { model.turnState(for: sessionID) }
    private var isSending: Bool { model.sendingBySession[sessionID] ?? false }
    private var canSend: Bool {
        !draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isSending && model.hasClient
    }
    private var queuedMessages: [ChatMessage] {
        guard turnState == .queued || turnState == .steerQueued else { return [] }
        guard let lastUser = model.messages(for: sessionID).last(where: { $0.role == .user }),
              lastUser.admissionID != nil else { return [] }
        return [lastUser]
    }

    var body: some View {
        VStack(spacing: HermesSpace.xs) {
            if !queuedMessages.isEmpty {
                HermesQueuePanel(model: model, sessionID: sessionID, messages: queuedMessages)
            }
            HStack(alignment: .bottom, spacing: HermesSpace.sm) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: draft)
                        .focused($focused)
                        .font(HermesFont.body)
                        .foregroundStyle(HermesPalette.textPrimary)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 40, maxHeight: 120)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
                            .fill(HermesPalette.surface))
                        .overlay(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
                            .stroke(HermesPalette.separator.opacity(0.7), lineWidth: 1))
                        .accessibilityLabel(Text(L10n.string("chat.placeholder")))
                    if draft.wrappedValue.isEmpty {
                        Text(L10n.string("chat.placeholder"))
                            .font(HermesFont.body)
                            .foregroundStyle(HermesPalette.textTertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                }

                if turnState.isRunning {
                    Menu {
                        Button {
                            let text = model.draft(for: sessionID)
                            Task { await model.steer(sessionID: sessionID, text: text) }
                        } label: {
                            Text(L10n.string("chat.steer"))
                        }
                        Button(role: .destructive) {
                            let text = model.draft(for: sessionID)
                            Task { await model.redirect(sessionID: sessionID, text: text) }
                        } label: {
                            Text(L10n.string("chat.redirect"))
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .frame(width: 34, height: 34)
                            .foregroundStyle(HermesPalette.textSecondary)
                    }
                    .disabled(!model.hasClient || draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        Task { await model.stop(sessionID: sessionID) }
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.title2)
                            .foregroundStyle(turnState == .stopping ? HermesPalette.textTertiary : HermesPalette.danger)
                    }
                    .disabled(turnState == .stopping)
                    .accessibilityLabel(Text(L10n.string("chat.stop.a11y")))
                } else {
                    Button {
                        let text = model.draft(for: sessionID)
                        Task { await model.send(sessionID: sessionID, text: text) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(canSend ? HermesPalette.accent : HermesPalette.textTertiary)
                    }
                    .disabled(!canSend)
                    .accessibilityLabel(Text(L10n.string("chat.send.a11y")))
                }

                if turnState.isRunning {
                    Button {
                        let text = model.draft(for: sessionID)
                        Task { await model.send(sessionID: sessionID, text: text) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(canSend ? HermesPalette.accent : HermesPalette.textTertiary)
                    }
                    .disabled(!canSend)
                    .accessibilityLabel(Text(L10n.string("chat.send.a11y")))
                }
            }
            if turnState.isRunning {
                HStack {
                    Text(L10n.string("chat.stop.hint"))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                    Spacer()
                }
            }
            if let notice = model.transientNotice {
                HermesInlineMessage(notice.message, tone: notice.tone)
                    .onTapGesture { model.transientNotice = nil }
            }
        }
        .padding(.horizontal, HermesSpace.md)
        .padding(.top, HermesSpace.xs)
        .padding(.bottom, HermesSpace.sm)
        .background(.thinMaterial)
    }
}

struct HermesQueuePanel: View {
    @ObservedObject var model: HermesWorkspaceModel
    let sessionID: String
    let messages: [ChatMessage]

    var body: some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack {
                Text(L10n.string("chat.queue.title"))
                    .font(HermesFont.caption.weight(.semibold))
                    .foregroundStyle(HermesPalette.textSecondary)
                Spacer()
                Text(L10n.format("chat.queued.count", Int64(messages.count)))
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
            ForEach(messages) { message in
                HStack(alignment: .top, spacing: HermesSpace.sm) {
                    Image(systemName: "clock")
                        .font(.caption2)
                        .foregroundStyle(HermesPalette.accent)
                        .padding(.top, 2)
                    Text(message.text)
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    if let admissionID = message.admissionID {
                        Button {
                            Task { await model.cancelQueued(sessionID: sessionID, admissionID: admissionID) }
                        } label: {
                            Text(L10n.string("chat.queue.cancel"))
                                .font(HermesFont.caption2)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(HermesSpace.sm)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .fill(HermesPalette.accent.opacity(0.07)))
    }
}
#endif
