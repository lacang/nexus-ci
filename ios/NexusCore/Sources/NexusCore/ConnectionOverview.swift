import SwiftUI
import NexusHermesKitUI
import NexusDesignTokens

public extension AppModel {
    /// Connectivity signal of the Nexus backend for the shared overview.
    var nexusConnectionSignal: ConnectionSignal {
        if authenticated { return eventConnected ? .online : .degraded }
        if bootstrapOffline { return .offline }
        if bootstrapError != nil { return .degraded }
        return .unauthorized
    }
}

public extension HermesWorkspaceModel {
    /// Connectivity signal of the Hermes Gateway for the shared overview.
    var nexusConnectionSignal: ConnectionSignal {
        if authExpired { return .unauthorized }
        switch connectionBanner {
        case .networkOffline: return .offline
        case .authExpired: return .unauthorized
        case .serverUnavailable: return .degraded
        case .reconnecting: return .reconnecting
        case .degraded: return .degraded
        case .none: break
        }
        if isConnected { return .online }
        if isConnecting { return .reconnecting }
        if servers.isEmpty && connectionError == nil { return .unconfigured }
        return connectionError == nil ? .unconfigured : .offline
    }
}

@MainActor
public enum NexusConnectionSnapshot {
    public static func current(model: AppModel) -> ConnectionOverview {
        let hermes = HermesWorkspaceModel.shared
        let dsh: ConnectionSignal
        #if os(iOS)
        dsh = DSHInstanceStore.shared.connectionSignal
        #else
        dsh = .unconfigured
        #endif
        return ConnectionOverview(nexus: model.nexusConnectionSignal, hermes: hermes.nexusConnectionSignal, dsh: dsh)
    }
}

extension ConnectionStatus {
    var tint: Color {
        switch self {
        case .online: return .nexusSuccess
        case .reconnecting, .degraded: return .nexusWarning
        case .offline, .unauthorized: return .nexusDanger
        case .unconfigured: return .nexusTextTertiary
        }
    }
}

/// 0.6.1-style status card used on Settings / Devices / DSH pages:
/// one glass container (radius 18) with a dominant Nexus status and two smaller pills.
struct ConnectionOverviewBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var hermes = HermesWorkspaceModel.shared
    #if os(iOS)
    @ObservedObject private var dshStore = DSHInstanceStore.shared
    #endif

    var body: some View {
        let overview = ConnectionOverview(
            nexus: model.nexusConnectionSignal,
            hermes: hermes.nexusConnectionSignal,
            dsh: dshSignal
        )
        VStack(alignment: .leading, spacing: NexusSpace.sm) {
            HStack(spacing: NexusSpace.sm) {
                NexusStatusDot(tone: tone(overview.nexus), size: 8)
                Text(CoreL10n.format("Nexus %@", overview.nexusLabel))
                    .font(NexusFont.body.weight(.semibold))
                    .foregroundStyle(Color.nexusTextPrimary)
                Spacer(minLength: 0)
                NexusStatusPill(overview.overall.label, tone: tone(overview.overall))
            }
            HStack(spacing: NexusSpace.sm) {
                NexusStatusPill(CoreL10n.format("Hermes %@", overview.hermesLabel), tone: tone(overview.hermes))
                NexusStatusPill(CoreL10n.format("DSH %@", overview.dshLabel), tone: tone(overview.dsh))
                Spacer(minLength: 0)
            }
        }
        .padding(NexusSpace.md)
        .nexusGlass(radius: 18)
    }

    private func tone(_ signal: ConnectionSignal) -> NexusStatusTone {
        switch signal {
        case .online: return .online
        case .unconfigured: return .unconfigured
        case .degraded, .reconnecting: return .warning
        case .offline, .unauthorized: return .danger
        }
    }

    private func tone(_ status: ConnectionStatus) -> NexusStatusTone {
        switch status {
        case .online: return .online
        case .unconfigured: return .unconfigured
        case .degraded, .reconnecting: return .warning
        case .offline, .unauthorized: return .danger
        }
    }

    private var dshSignal: ConnectionSignal {
        #if os(iOS)
        dshStore.connectionSignal
        #else
        .unconfigured
        #endif
    }
}
