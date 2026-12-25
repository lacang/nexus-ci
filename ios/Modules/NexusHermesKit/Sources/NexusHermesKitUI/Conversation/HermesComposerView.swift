#if canImport(SwiftUI)
import SwiftUI
import Foundation
import PhotosUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif
import NexusHermesKit

struct HermesComposerView: View {
    @ObservedObject var model: HermesWorkspaceModel
    let sessionID: String
    @FocusState private var focused: Bool
    @StateObject private var voice = HermesVoiceController()
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showCamera = false
    @State private var showRedirectConfirm = false
    @State private var showVoiceCall = false
    @AppStorage("hermes.autoRead") private var autoRead = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    // R2-F-15：大字号/常规宽度适配，触控与输入区随 Dynamic Type 放大。
    @ScaledMetric(relativeTo: .body) private var editorMinHeight: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var editorMaxHeight: CGFloat = 120
    @ScaledMetric(relativeTo: .body) private var composerControlSize: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var toolbarIconWidth: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var toolbarIconHeight: CGFloat = 30
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var draft: Binding<String> {
        Binding(
            get: { model.draft(for: sessionID) },
            set: { model.setDraft($0, for: sessionID) }
        )
    }

    private var turnState: TurnState { model.turnState(for: sessionID) }
    private var isSending: Bool { model.sendingBySession[sessionID] ?? false }
    private var pendingAttachments: [HermesPendingAttachment] {
        model.pendingAttachments(for: sessionID)
    }
    private var canSend: Bool {
        (!draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty)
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
            attachmentToolbar
            if !pendingAttachments.isEmpty {
                HermesPendingAttachmentStrip(model: model, sessionID: sessionID, attachments: pendingAttachments)
            }
            if voice.isRecording || voice.isTranscribing {
                HStack(spacing: HermesSpace.xs) {
                    if voice.isRecording {
                        Circle().fill(HermesPalette.danger).frame(width: 8, height: 8)
                        Text(L10n.string("voice.message.recording"))
                            .font(HermesFont.caption2)
                            .foregroundStyle(HermesPalette.danger)
                    } else {
                        ProgressView().controlSize(.small)
                        Text(L10n.string("voice.message.transcribing"))
                            .font(HermesFont.caption2)
                            .foregroundStyle(HermesPalette.textSecondary)
                    }
                    Spacer()
                }
            }
            if let error = voice.errorMessage {
                HStack(alignment: .top, spacing: HermesSpace.xs) {
                    HermesErrorBanner(error)
                    if voice.permissionDenied {
                        #if os(iOS) && canImport(UIKit)
                        Button(L10n.string("voice.call.openSettings")) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                        .font(HermesFont.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .accessibilityHint(Text(L10n.string("voice.call.openSettingsHint")))
                        #endif
                    }
                }
            }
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
                        .frame(minHeight: editorMinHeight, maxHeight: dynamicTypeSize.isAccessibilitySize ? editorMaxHeight * 1.6 : editorMaxHeight)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
                            .fill(HermesPalette.surface))
                        .overlay(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
                            .stroke(HermesPalette.separator, lineWidth: 1))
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
                            showRedirectConfirm = true
                        } label: {
                            Text(L10n.string("chat.redirect"))
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .frame(width: composerControlSize, height: composerControlSize)
                            .foregroundStyle(HermesPalette.textSecondary)
                    }
                    .disabled(!model.hasClient || draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        Task { await model.stop(sessionID: sessionID) }
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.title2)
                            .frame(width: composerControlSize, height: composerControlSize)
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
                            .frame(width: composerControlSize, height: composerControlSize)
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
                            .frame(width: composerControlSize, height: composerControlSize)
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
        .background {
            ZStack {
                Rectangle().fill(.regularMaterial)
                HermesPalette.background.opacity(0.30)
            }
        }
        .overlay(alignment: .top) {
            Rectangle().fill(HermesPalette.separator.opacity(0.6)).frame(height: 0.5)
        }
        .frame(maxWidth: horizontalSizeClass == .regular ? 760 : .infinity)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .alert(L10n.string("chat.redirect.confirm"), isPresented: $showRedirectConfirm) {
            Button(L10n.string("chat.redirect"), role: .destructive) {
                let text = model.draft(for: sessionID)
                Task { await model.redirect(sessionID: sessionID, text: text) }
            }
            Button(L10n.string("common.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.string("chat.redirect.confirmMessage"))
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $showVoiceCall) {
            VoiceCallView(model: model, sessionID: sessionID)
        }
        #endif
        .sheet(isPresented: $showCamera) {
            HermesCameraPicker(
                onImage: { data in
                    showCamera = false
                    model.addAttachment(
                        sessionID: sessionID,
                        data: data,
                        filename: "camera-\(UUID().uuidString.prefix(8)).jpg",
                        mimeType: "image/jpeg"
                    )
                },
                onCancel: { showCamera = false },
                onError: { message in
                    showCamera = false
                    model.transientNotice = HermesTransientNotice(message: message, tone: .danger)
                }
            )
        }
        .onChange(of: photoItems.count) { _ in
            guard !photoItems.isEmpty else { return }
            let items = photoItems
            photoItems = []
            Task { await importPhotos(items) }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                voice.refreshPermissionAfterReturn()
            }
        }
    }

    private var attachmentToolbar: some View {
        HStack(spacing: HermesSpace.sm) {
            PhotosPicker(selection: $photoItems, maxSelectionCount: 4, matching: .images) {
                Image(systemName: "photo.on.rectangle")
                    .font(.body)
                    .frame(width: toolbarIconWidth, height: toolbarIconHeight)
            }
            .disabled(!model.hasClient)
            .accessibilityLabel(Text(L10n.string("attachments.picker.photoLibrary")))

            #if os(iOS)
            Button {
                Task { await openCamera() }
            } label: {
                Image(systemName: "camera.fill")
                    .font(.body)
                    .frame(width: toolbarIconWidth, height: toolbarIconHeight)
            }
            .buttonStyle(.borderless)
            .disabled(!model.hasClient)
            .accessibilityLabel(Text(L10n.string("attachments.picker.camera")))
            #endif

            Button {
                showFileImporter = true
            } label: {
                Image(systemName: "paperclip")
                    .font(.body)
                    .frame(width: toolbarIconWidth, height: toolbarIconHeight)
            }
            .buttonStyle(.borderless)
            .disabled(!model.hasClient)
            .accessibilityLabel(Text(L10n.string("attachments.picker.files")))

            Button {
                autoRead.toggle()
            } label: {
                Image(systemName: autoRead ? "speaker.wave.2.fill" : "speaker.slash")
                    .font(.body)
                    .foregroundStyle(autoRead ? HermesPalette.accent : HermesPalette.textSecondary)
                    .frame(width: 32, height: 30)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(L10n.string("voice.settings.autoTTS")))
            .accessibilityValue(Text(autoRead ? L10n.string("common.on") : L10n.string("common.off")))

            #if os(iOS)
            Button {
                showVoiceCall = true
            } label: {
                Image(systemName: "phone.fill")
                    .font(.body)
                    .foregroundStyle(HermesPalette.accent)
                    .frame(width: 32, height: 30)
            }
            .buttonStyle(.borderless)
            .disabled(!model.hasClient)
            .accessibilityLabel(Text(L10n.string("voice.call.start")))
            #endif

            Button {
                Task { await toggleDictation() }
            } label: {
                Image(systemName: voice.isRecording ? "stop.circle.fill" : "mic.fill")
                    .font(.body)
                    .foregroundStyle(voice.isRecording ? HermesPalette.danger : HermesPalette.accent)
                    .frame(width: toolbarIconWidth, height: toolbarIconHeight)
            }
            .buttonStyle(.borderless)
            .disabled(!model.hasClient || voice.isTranscribing)
            .accessibilityLabel(Text(L10n.string(voice.isRecording ? "voice.message.stop" : "voice.message.record")))

            Spacer(minLength: 0)

            if let error = voice.errorMessage {
                Text(error)
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.danger)
                    .lineLimit(2)
            }
        }
    }

    private func openCamera() async {
        guard HermesCameraAccess.isAvailable else {
            model.transientNotice = HermesTransientNotice(message: L10n.string("attachments.camera.unavailable"), tone: .warning)
            return
        }
        let granted = await HermesCameraAccess.request()
        guard granted else {
            model.transientNotice = HermesTransientNotice(message: L10n.string("attachments.camera.permissionDenied"), tone: .warning)
            return
        }
        showCamera = true
    }

    private func toggleDictation() async {
        if voice.isRecording {
            if let text = await voice.stopAndTranscribe(http: model.currentHTTPClient) {
                model.appendDraft(text, for: sessionID)
            }
        } else {
            _ = await voice.startRecording()
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let name = "photo-\(UUID().uuidString.prefix(8)).jpg"
            model.addAttachment(sessionID: sessionID, data: data, filename: name, mimeType: "image/jpeg")
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            Task {
                let accessed = url.startAccessingSecurityScopedResource()
                do {
                    let data = try await Task.detached(priority: .userInitiated) {
                        try Data(contentsOf: url)
                    }.value
                    if accessed { url.stopAccessingSecurityScopedResource() }
                    let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                    model.addAttachment(sessionID: sessionID, data: data, filename: url.lastPathComponent, mimeType: mime)
                } catch {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                    model.transientNotice = HermesTransientNotice(message: HermesErrorPresenter.message(for: error), tone: .danger)
                }
            }
        case .failure(let error):
            model.transientNotice = HermesTransientNotice(message: HermesErrorPresenter.message(for: error), tone: .danger)
        }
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
            .fill(HermesPalette.stateTintAccent))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .stroke(HermesPalette.accent, lineWidth: 1))
    }
}
#endif
