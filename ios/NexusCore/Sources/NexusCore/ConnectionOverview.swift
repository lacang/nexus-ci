import SwiftUI
import NexusHermesKitUI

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

/// Compact shared status strip used on Settings / Devices / DSH pages.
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
        HStack(spacing: NexusSpace.sm) {
            Circle().fill(overview.overall.tint).frame(width: 8, height: 8)
            Text(overview.overall.label)
                .font(NexusFont.footnote.weight(.semibold))
                .foregroundStyle(Color.nexusTextPrimary)
            Spacer(minLength: 0)
            Text(CoreL10n.format("Nexus %@ · Hermes %@ · DSH %@", overview.nexusLabel, overview.hermesLabel, overview.dshLabel))
                .font(NexusFont.caption2)
                .foregroundStyle(Color.nexusTextSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, NexusSpace.md)
        .padding(.vertical, NexusSpace.sm)
        .background(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).fill(Color.nexusSurface))
        .overlay(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).stroke(Color.nexusSeparator.opacity(0.6), lineWidth: 1))
    }

    private var dshSignal: ConnectionSignal {
        #if os(iOS)
        dshStore.connectionSignal
        #else
        .unconfigured
        #endif
    }
}
