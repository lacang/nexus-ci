#if os(iOS) && canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit
import NexusHermesKit

/// 全双工语音通话界面（路径 A：客户端 AVAudioEngine + Hermes transcribe/speak + 当前会话）。
public struct VoiceCallView: View {
    @ObservedObject private var model: HermesWorkspaceModel
    @StateObject private var controller: VoiceCallController
    private let sessionID: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    public init(model: HermesWorkspaceModel, sessionID: String) {
        self._model = ObservedObject(wrappedValue: model)
        self.sessionID = sessionID
        self._controller = StateObject(wrappedValue: VoiceCallController(model: model, sessionID: sessionID))
    }

    public var body: some View {
        ZStack {
            HermesPalette.background.ignoresSafeArea()
            VStack(spacing: HermesSpace.md) {
                header
                if let error = controller.errorMessage {
                    errorBanner(error)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: HermesSpace.md) {
                        if !controller.transcript.isEmpty {
                            bubble(title: L10n.string("voice.call.you"), text: controller.transcript, tone: HermesPalette.accent)
                        }
                        if !controller.replyText.isEmpty {
                            bubble(title: L10n.string("voice.call.assistant"), text: controller.replyText, tone: HermesPalette.textPrimary)
                        }
                        if controller.transcript.isEmpty && controller.replyText.isEmpty {
                            VStack(spacing: HermesSpace.sm) {
                                Image(systemName: "waveform.circle.fill")
                                    .font(.system(size: 44))
                                    .foregroundStyle(HermesPalette.accent)
                                Text(L10n.string("voice.call.hint"))
                                    .font(HermesFont.footnote)
                                    .foregroundStyle(HermesPalette.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, HermesSpace.xl)
                        }
                        aecDisclosure
                        historySection
                    }
                    .padding(.horizontal, HermesSpace.md)
                    .padding(.bottom, HermesSpace.xl)
                }
                controls
            }
        }
        .onAppear { Task { await controller.start() } }
        .onDisappear { controller.hangUp() }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                controller.handleScenePhase(active: true)
                if controller.permissionDenied {
                    Task { await controller.retryAfterPermissionReturn() }
                }
            case .background, .inactive:
                controller.handleScenePhase(active: false)
            @unknown default:
                break
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: HermesSpace.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string("voice.call.title"))
                    .font(HermesFont.headline)
                    .foregroundStyle(HermesPalette.textPrimary)
                Text(phaseTitle)
                    .font(HermesFont.caption)
                    .foregroundStyle(HermesPalette.textSecondary)
            }
            Spacer()
            Text(timeString)
                .font(HermesFont.mono)
                .foregroundStyle(HermesPalette.textSecondary)
                .monospacedDigit()
            Button {
                controller.hangUp()
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(HermesPalette.textSecondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text(L10n.string("voice.call.hangup")))
        }
        .padding(.horizontal, HermesSpace.md)
        .padding(.top, HermesSpace.sm)
    }

    private var phaseTitle: String {
        switch controller.phase {
        case .idle, .connecting: return L10n.string("voice.live.connecting")
        case .listening: return L10n.string("voice.live.listening")
        case .thinking: return L10n.string("voice.live.thinking")
        case .speaking: return L10n.string("voice.live.speaking")
        case .ended: return L10n.string("voice.call.ended")
        case .failed: return L10n.string("voice.live.unavailable")
        }
    }

    private var timeString: String {
        let total = max(0, Int(controller.elapsedSeconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func bubble(title: String, text: String, tone: Color) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            Text(title)
                .font(HermesFont.caption2.weight(.semibold))
                .foregroundStyle(tone)
            Text(text)
                .font(HermesFont.body)
                .foregroundStyle(HermesPalette.textPrimary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).stroke(HermesPalette.separator.opacity(0.6), lineWidth: 1))
    }

    private var aecDisclosure: some View {
        HStack(alignment: .top, spacing: HermesSpace.xs) {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundStyle(HermesPalette.textTertiary)
            Text(L10n.string("voice.call.aec"))
                .font(HermesFont.caption2)
                .foregroundStyle(HermesPalette.textTertiary)
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            if !controller.records.isEmpty {
                Text(L10n.string("voice.call.history"))
                    .font(HermesFont.caption.weight(.semibold))
                    .foregroundStyle(HermesPalette.textSecondary)
                ForEach(controller.records.suffix(3).reversed()) { record in
                    HStack {
                        Text(sessionID == record.sessionID ? L10n.string("voice.call.currentSession") : record.sessionID)
                            .font(HermesFont.caption2)
                            .foregroundStyle(HermesPalette.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "%02d:%02d", Int(record.duration) / 60, Int(record.duration) % 60))
                            .font(HermesFont.caption2)
                            .foregroundStyle(HermesPalette.textTertiary)
                    }
                }
            }
        }
    }

    private func errorBanner(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .top, spacing: HermesSpace.xs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(HermesPalette.danger)
                Text(error)
                    .font(HermesFont.caption)
                    .foregroundStyle(HermesPalette.danger)
                Spacer(minLength: 0)
                if controller.permissionDenied {
                    Button(L10n.string("voice.call.openSettings")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .font(HermesFont.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .accessibilityHint(Text(L10n.string("voice.call.openSettingsHint")))
                }
            }
        }
        .padding(HermesSpace.sm)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous).fill(HermesPalette.danger.opacity(0.10)))
        .padding(.horizontal, HermesSpace.md)
    }

    private var controls: some View {
        HStack(spacing: HermesSpace.xl) {
            Button {
                controller.toggleMute()
            } label: {
                VStack(spacing: HermesSpace.xxs) {
                    Image(systemName: controller.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(HermesPalette.surface))
                    Text(controller.isMuted ? L10n.string("voice.live.unmute") : L10n.string("voice.live.mute"))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(controller.isMuted ? L10n.string("voice.live.unmute") : L10n.string("voice.live.mute")))

            Button {
                controller.hangUp()
                dismiss()
            } label: {
                VStack(spacing: HermesSpace.xxs) {
                    Image(systemName: "phone.down.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .frame(width: 68, height: 68)
                        .background(Circle().fill(HermesPalette.danger))
                    Text(L10n.string("voice.call.hangup"))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L10n.string("voice.call.hangup")))
        }
        .padding(.bottom, HermesSpace.lg)
        .padding(.top, HermesSpace.sm)
    }
}
#endif
