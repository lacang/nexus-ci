#if canImport(SwiftUI)
import SwiftUI
import Foundation
import NexusHermesKit
import NexusDesignTokens

private struct HermesBottomOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

public struct HermesConversationView: View {
    @ObservedObject var model: HermesWorkspaceModel
    let sessionID: String

    @State private var isNearBottom = true
    @State private var editTarget: ChatMessage?
    @State private var didOpen = false
    @State private var showVoiceCall = false
    @Environment(\.dismiss) private var dismiss
    @StateObject private var speech = HermesSpeechPlayer()
    @State private var speakingMessageID: String?
    @State private var lastSpokenMessageID: String?
    @AppStorage("hermes.autoRead") private var autoRead = false

    public init(model: HermesWorkspaceModel, sessionID: String) {
        self.model = model
        self.sessionID = sessionID
    }

    private var messages: [ChatMessage] { model.messages(for: sessionID) }
    private var pending: [PendingInteraction] { model.pending(for: sessionID) }
    private var background: [BackgroundCompletion] { model.backgroundCompletions(for: sessionID) }
    private var turnState: TurnState { model.turnState(for: sessionID) }
    private var isLoading: Bool { model.loadingBySession[sessionID] ?? false }
    private var hasOlder: Bool { model.hasOlderBySession[sessionID] ?? false }

    public var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            conversationHeader
            #endif
            if model.connectionBanner != .none {
                HermesConnectionBanner(
                    state: model.connectionBanner,
                    onRetry: { Task { await model.retryConnection() } },
                    onSignIn: { model.showConnectionSheet = true },
                    onDiagnostics: { model.showDiagnostics = true }
                )
                .padding(.horizontal, HermesSpace.md)
                .padding(.top, HermesSpace.xs)
            }
            if let error = model.errorMessage {
                HermesErrorBanner(error, retry: {
                    Task { await model.openSession(sessionID) }
                }, retryTitle: L10n.string("common.refresh"))
                .padding(.horizontal, HermesSpace.md)
                .padding(.top, HermesSpace.xs)
            }
            if let error = speech.errorMessage {
                HermesErrorBanner(error, retry: {
                    if let text = speech.lastText {
                        Task { await speech.speak(text: text, http: model.currentHTTPClient) }
                    } else {
                        speech.clearError()
                    }
                })
                .padding(.horizontal, HermesSpace.md)
                .padding(.top, HermesSpace.xs)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: HermesSpace.md) {
                        if hasOlder {
                            HStack {
                                Spacer()
                                if isLoading {
                                    HermesLoadingRow(L10n.string("chat.loadingOlder"))
                                } else {
                                    Button {
                                        Task { await model.loadOlder(sessionID: sessionID) }
                                    } label: {
                                        Text(L10n.string("chat.loadOlder"))
                                            .font(HermesFont.caption)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                Spacer()
                            }
                        }

                        if isLoading && messages.isEmpty {
                            HermesLoadingRow(L10n.string("loading.messages"))
                        } else if messages.isEmpty && pending.isEmpty && background.isEmpty {
                            HermesEmptyState(
                                L10n.string("chat.empty.title"),
                                systemImage: "bubble.left.and.bubble.right",
                                description: L10n.string(model.status.network == .offline ? "chat.empty.offline" : "chat.empty.description"),
                                actionTitle: model.hasClient ? nil : L10n.string("servers.connectionSettings"),
                                action: connectAction
                            )
                        } else {
                            ForEach(messages) { message in
                                HermesMessageRow(
                                    message: message,
                                    isQueued: isQueuedMessage(message),
                                    onRetry: retryAction(for: message),
                                    onEdit: editAction(for: message),
                                    onRetryTool: {
                                        Task { await model.send(sessionID: sessionID, text: L10n.string("tool.retry.prompt")) }
                                    },
                                    isSpeaking: speakingMessageID == message.id && speech.isSpeaking,
                                    previewForPath: { path in model.localAttachmentPreviews[path] },
                                    onSpeak: speakAction(for: message),
                                    onStopSpeaking: {
                                        speech.stop()
                                        speakingMessageID = nil
                                    }
                                )
                                .id(message.id)
                            }
                        }

                        ForEach(background) { completion in
                            HermesBackgroundCard(completion: completion)
                        }

                        ForEach(pending, id: \.id) { item in
                            if item.kind == .approval {
                                HermesApprovalCard(model: model, item: item)
                            } else {
                                HermesClarifyCard(model: model, item: item)
                            }
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("bottom")
                            .background(
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: HermesBottomOffsetKey.self,
                                        value: geometry.frame(in: .named("hermesScroll")).minY
                                    )
                                }
                            )
                    }
                    .padding(.horizontal, HermesSpace.md)
                    .padding(.vertical, HermesSpace.md)
                }
                .coordinateSpace(name: "hermesScroll")
                .scrollDismissesKeyboard(.interactively)
                .onPreferenceChange(HermesBottomOffsetKey.self) { value in
                    let near = value < 140
                    if near != isNearBottom { isNearBottom = near }
                }
                .onChange(of: messages.count) { _ in
                    if HermesScrollPolicy.shouldAutoScroll(isNearBottom: isNearBottom, isNewMessage: true, lastRoleIsUser: messages.last?.role == .user, isStreamingTextChange: false) {
                        scrollToBottom(proxy)
                    }
                    autoSpeakIfNeeded()
                }
                .onChange(of: turnState) { _ in
                    autoSpeakIfNeeded()
                }
                .onChange(of: messages.last?.text ?? "") { _ in
                    #if canImport(os) && (os(iOS) || os(macOS))
                    HermesSignposts.emit("hermes.first_frame")
                    #endif
                }
                .onChange(of: pending.count) { _ in
                    if isNearBottom { scrollToBottom(proxy) }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    HermesComposerView(model: model, sessionID: sessionID)
                }
                .overlay(alignment: .bottomTrailing) {
                    if !isNearBottom {
                        Button {
                            scrollToBottom(proxy)
                        } label: {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.title2)
                                .foregroundStyle(HermesPalette.accent)
                                .frame(width: 44, height: 44)
                                .nexusGlass(radius: 22)
                        }
                        .padding(.trailing, HermesSpace.md)
                        .padding(.bottom, 150)
                        .accessibilityLabel(Text(L10n.string("chat.scrollToBottom")))
                    }
                }
            }
        }
        .background(NexusBackdrop())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $showVoiceCall) {
            VoiceCallView(model: model, sessionID: sessionID)
        }
        #else
        .navigationTitle(Text(verbatim: model.title(for: sessionID)))
        #endif
        .sheet(item: $editTarget) { message in
            HermesEditResendSheet(model: model, sessionID: sessionID, message: message)
        }
        .task {
            guard !didOpen else { return }
            didOpen = true
            await model.openSession(sessionID)
        }
    }

    #if os(iOS)
    private var conversationHeader: some View {
        HStack(spacing: 4) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text(L10n.string("common.back")))
            Text(verbatim: model.title(for: sessionID))
                .font(.headline)
                .foregroundStyle(HermesPalette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                showVoiceCall = true
            } label: {
                Image(systemName: "phone")
                    .font(.body)
                    .foregroundStyle(HermesPalette.accent)
                    .frame(width: 44, height: 44)
            }
            .disabled(!model.hasClient)
            .accessibilityLabel(Text(L10n.string("voice.call.start")))
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 54)
        .nexusGlass(radius: 29)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }
    #endif

    private var connectAction: (() -> Void)? {
        model.hasClient ? nil : { model.showConnectionSheet = true }
    }

    private func isQueuedMessage(_ message: ChatMessage) -> Bool {
        guard turnState == .queued || turnState == .steerQueued else { return false }
        guard message.role == .user, message.admissionID != nil else { return false }
        return messages.last(where: { $0.role == .user })?.id == message.id
    }

    private func retryAction(for message: ChatMessage) -> (() -> Void)? {
        if message.role == .user, message.status == .failed, let clientID = message.clientMessageID {
            return {
                Task { await model.retrySend(sessionID: sessionID, clientMessageID: clientID) }
            }
        }
        if message.role == .assistant, let error = message.error, !error.isEmpty {
            return {
                // assistant 失败没有原客户端消息 ID：发送“继续”请求作为真实重试/继续。
                Task { await model.send(sessionID: sessionID, text: L10n.string("chat.retry.continuePrompt")) }
            }
        }
        return nil
    }

    private func autoSpeakIfNeeded() {
        guard autoRead, !turnState.isRunning else { return }
        guard let last = messages.last, last.role == .assistant, !last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard last.id != lastSpokenMessageID else { return }
        lastSpokenMessageID = last.id
        speakingMessageID = last.id
        let text = last.text
        let http = model.currentHTTPClient
        Task {
            await speech.speak(text: text, http: http)
            if !speech.isSpeaking, speakingMessageID == last.id { speakingMessageID = nil }
        }
    }

    private func editAction(for message: ChatMessage) -> (() -> Void)? {
        guard message.role == .user, message.serverMessageID != nil else { return nil }
        return { editTarget = message }
    }

    private func speakAction(for message: ChatMessage) -> (() -> Void)? {
        guard message.role == .assistant, !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return {
            speakingMessageID = message.id
            let text = message.text
            let http = model.currentHTTPClient
            Task {
                await speech.speak(text: text, http: http)
                if !speech.isSpeaking, speakingMessageID == message.id {
                    speakingMessageID = nil
                }
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.18)) {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }
}
#endif
