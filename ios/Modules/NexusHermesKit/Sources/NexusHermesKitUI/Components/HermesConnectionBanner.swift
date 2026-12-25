#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

public struct HermesConnectionBanner: View {
    public let state: HermesConnectionBannerState
    public var onRetry: (() -> Void)?
    public var onSignIn: (() -> Void)?
    public var onDiagnostics: (() -> Void)?

    public init(
        state: HermesConnectionBannerState,
        onRetry: (() -> Void)? = nil,
        onSignIn: (() -> Void)? = nil,
        onDiagnostics: (() -> Void)? = nil
    ) {
        self.state = state
        self.onRetry = onRetry
        self.onSignIn = onSignIn
        self.onDiagnostics = onDiagnostics
    }

    public var body: some View {
        if let text = message {
            HStack(alignment: .top, spacing: HermesSpace.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.footnote)
                Text(text)
                    .font(HermesFont.footnote)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if state == .authExpired, let onSignIn {
                    Button(action: onSignIn) {
                        Text(L10n.string("account.signIn"))
                            .font(HermesFont.footnote.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                } else if let onRetry {
                    Button(action: onRetry) {
                        Text(L10n.string("common.retry"))
                            .font(HermesFont.footnote.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                }
                if let onDiagnostics {
                    Button(action: onDiagnostics) {
                        Image(systemName: "stethoscope")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text(L10n.string("a11y.diagnostics")))
                }
            }
            .foregroundStyle(state.tone.color)
            .padding(HermesSpace.md)
            .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
                .fill(state.tone.tint))
            .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
                .stroke(state.tone.color, lineWidth: 1))
            .accessibilityElement(children: .combine)
        }
    }

    private var message: String? {
        switch state {
        case .none:
            return nil
        case .reconnecting(let attempt, let delayMs):
            return L10n.format("status.connection.reconnectingAttempt", Int64(attempt), Int64(max(0, delayMs) / 1000))
        default:
            guard let key = state.messageKey else { return nil }
            return L10n.string(key)
        }
    }
}
#endif
