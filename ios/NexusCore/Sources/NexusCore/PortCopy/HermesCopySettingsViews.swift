import SwiftUI
import Foundation
import NexusHermesKit
import NexusHermesKitUI

// MARK: - Settings root

struct HermesCopySettingsView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    @StateObject private var caps = HermesCapabilitiesModel()
    @State private var showAllSettings = false
    @State private var showConnection = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                settingsLink("Connections", systemImage: "link", subtitle: nil) {
                    HermesCopyConnectionsView(workspace: workspace)
                }
                settingsLink("Providers", systemImage: "key.horizontal", subtitle: nil) {
                    HermesCopyProvidersView(workspace: workspace)
                }
                settingsLink("Machines", systemImage: "server.rack", subtitle: workspace.currentServerName) {
                    HermesCopyMachinesView(workspace: workspace)
                }
                settingsLink("Nous Portal", systemImage: "person.crop.circle", subtitle: HermesCopyPreviewData.portalPlan.isEmpty ? nil : "Plus") {
                    HermesCopyPortalView(workspace: workspace)
                }
                settingsLink("Models", systemImage: "cpu", subtitle: workspace.sessions.first(where: { $0.id == workspace.activeSessionID })?.model) {
                    HermesCopyModelsView(workspace: workspace, caps: caps, sessionID: workspace.activeSessionID)
                }
                settingsLink("Automations", systemImage: "clock.arrow.circlepath", subtitle: "\(caps.jobs.count) jobs") {
                    HermesCopyAutomationsView(workspace: workspace, caps: caps)
                }
                Button {
                    showAllSettings = true
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 8).fill(HermesCopyTheme.fieldFill))
                        Text("All settings")
                            .font(.system(size: 16))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HermesCopyTheme.textTertiary)
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 54)
                }
                .buttonStyle(.plain)
                Button {
                    showConnection = true
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 8).fill(HermesCopyTheme.fieldFill))
                        Text("Server connection")
                            .font(.system(size: 16))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                        Spacer()
                        Text(workspace.currentServerName)
                            .font(.system(size: 13))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HermesCopyTheme.textTertiary)
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 54)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 12)
        }
        .background(HermesCopyTheme.navy.ignoresSafeArea())
        .portCopyNav(title: "Settings")
        .preferredColorScheme(.dark)
        .task {
            caps.configure(http: workspace.currentHTTPClient)
            if caps.isConfigured { await caps.loadAutomations() }
            if workspace.hasClient { await workspace.refreshSessions() }
        }
        .sheet(isPresented: $showAllSettings) {
            HermesSettingsView(workspace: workspace)
        }
        .sheet(isPresented: $showConnection) {
            HermesConnectionSheet(model: workspace)
        }
    }

    private func settingsLink<Destination: View>(_ title: String, systemImage: String, subtitle: String?, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8).fill(HermesCopyTheme.fieldFill))
                Text(title)
                    .font(.system(size: 16))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                Spacer()
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textTertiary)
            }
            .padding(.horizontal, 20)
            .frame(height: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Connections

struct HermesCopyConnector: Identifiable, Equatable {
    let id: String
    let name: String
    let description: String
    let category: String
    let systemImage: String
    let tint: Color
}

enum HermesCopyConnectorCatalog {
    static let all: [HermesCopyConnector] = [
        HermesCopyConnector(id: "shopify", name: "Shopify", description: "Manage products, orders, and customers", category: "Commerce", systemImage: "bag.fill", tint: Color(red: 0.37, green: 0.80, blue: 0.45)),
        HermesCopyConnector(id: "discord", name: "Discord Bot", description: "Post and moderate in a server as a bot", category: "Communication", systemImage: "bubble.left.and.bubble.right.fill", tint: Color(red: 0.35, green: 0.40, blue: 0.95)),
        HermesCopyConnector(id: "sendgrid", name: "SendGrid", description: "Send email and manage lists and templates", category: "Communication", systemImage: "envelope.fill", tint: Color(red: 0.20, green: 0.70, blue: 0.55)),
        HermesCopyConnector(id: "slack", name: "Slack", description: "Read and post messages, and search channels", category: "Communication", systemImage: "number", tint: Color(red: 0.85, green: 0.35, blue: 0.55)),
        HermesCopyConnector(id: "betterstack", name: "Better Stack", description: "Monitor incidents, uptime, and on-call alerts", category: "Data and monitoring", systemImage: "shield.checkered", tint: Color(red: 0.55, green: 0.60, blue: 0.95))
    ]
    static let categories = ["All", "Commerce", "Communication", "Data and monitoring"]
}

struct HermesCopyConnectionsView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    var initialConnected: Set<String> = []
    @State private var query = ""
    @State private var selectedCategory = "All"
    @State private var connected: Set<String> = []
    @State private var connectTarget: HermesCopyConnector?
    @State private var showDeviceAccess = false
    @State private var didSeed = false

    init(workspace: HermesWorkspaceModel, initialConnected: Set<String> = []) {
        self.workspace = workspace
        self.initialConnected = initialConnected
    }

    private var filtered: [HermesCopyConnector] {
        HermesCopyConnectorCatalog.all.filter { item in
            let matchesCategory = selectedCategory == "All" || item.category == selectedCategory
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesQuery = q.isEmpty || item.name.localizedCaseInsensitiveContains(q) || item.description.localizedCaseInsensitiveContains(q)
            return matchesCategory && matchesQuery
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                searchField
                    .padding(.horizontal, 15)
                    .padding(.top, 10)
                categoryChips
                    .padding(.top, 38)
                sectionHeader("This Device")
                    .padding(.top, 26)
                Button {
                    showDeviceAccess = true
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        iconTile("iphone", tint: HermesCopyTheme.iconBlue)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Device Access")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(HermesCopyTheme.textPrimary)
                            Text("Let the agent use this phone's health, calendar, reminders, contacts and location.")
                                .font(.system(size: 12))
                                .foregroundStyle(HermesCopyTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 14)
                }
                .buttonStyle(.plain)
                ForEach(HermesCopyConnectorCatalog.categories.dropFirst(), id: \.self) { category in
                    let items = filtered.filter { $0.category == category }
                    if !items.isEmpty {
                        sectionHeader(category)
                            .padding(.top, 26)
                        VStack(alignment: .leading, spacing: 22) {
                            ForEach(items) { item in
                                connectorRow(item)
                            }
                        }
                        .padding(.top, 14)
                    }
                }
                if filtered.isEmpty {
                    Text("No services found")
                        .font(.system(size: 14))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
            }
            .padding(.bottom, 30)
        }
        .background(HermesCopyTheme.navy.ignoresSafeArea())
        .portCopyNav(title: "")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Connections")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Text("\(connected.count) connected")
                    .font(.system(size: 13))
                    .foregroundStyle(HermesCopyTheme.textSecondary)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if !didSeed {
                connected = initialConnected
                didSeed = true
            }
        }
        .sheet(item: $connectTarget) { item in
            HermesCopyConnectSheet(item: item, connected: connected.contains(item.id)) {
                connected.insert(item.id)
            }
        }
        .sheet(isPresented: $showDeviceAccess) {
            HermesCopyInfoSheet(title: "Device Access", message: "Device Access permissions are managed by Hermes on the phone. Calendar, Reminders, Health, Contacts and Location are not enabled in this build of the Nexus client.")
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(HermesCopyTheme.textSecondary)
            TextField("", text: $query, prompt: Text("Search services").foregroundStyle(HermesCopyTheme.textSecondary))
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(HermesCopyTheme.textPrimary)
                .tint(.white)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(HermesCopyTheme.fieldFill))
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(HermesCopyConnectorCatalog.categories, id: \.self) { category in
                    Button {
                        selectedCategory = category
                    } label: {
                        Text(category)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                            .padding(.horizontal, 14)
                            .frame(height: 29)
                            .background(Capsule().fill(selectedCategory == category ? HermesCopyTheme.chipSelected : HermesCopyTheme.chipNormal))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 15)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(HermesCopyTheme.textPrimary)
            .padding(.horizontal, 26)
    }

    private func iconTile(_ systemImage: String, tint: Color) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(HermesCopyTheme.fieldFill)
            .frame(width: 40, height: 40)
            .overlay(
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint)
            )
    }

    private func connectorRow(_ item: HermesCopyConnector) -> some View {
        HStack(alignment: .top, spacing: 12) {
            iconTile(item.systemImage, tint: item.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                Text(item.description)
                    .font(.system(size: 12))
                    .foregroundStyle(HermesCopyTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                connectTarget = item
            } label: {
                Text(connected.contains(item.id) ? "Connected" : "Connect")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().fill(HermesCopyTheme.chipSelected))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 26)
    }
}

struct HermesCopyConnectSheet: View {
    let item: HermesCopyConnector
    let connected: Bool
    var onConnect: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(HermesCopyTheme.fieldFill)
                        .frame(width: 48, height: 48)
                        .overlay(Image(systemName: item.systemImage).font(.system(size: 21, weight: .semibold)).foregroundStyle(item.tint))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                        Text(item.category)
                            .font(.system(size: 13))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                    }
                }
                Text(item.description)
                    .font(.system(size: 15))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                if connected {
                    Text("Connected to this Hermes server.")
                        .font(.system(size: 13))
                        .foregroundStyle(HermesCopyTheme.greenBright)
                } else {
                    Text("Connect opens the provider authorization for your Hermes gateway. The gateway must expose this connector.")
                        .font(.system(size: 13))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                }
                Spacer(minLength: 0)
                Button {
                    if !connected { onConnect() }
                    dismiss()
                } label: {
                    Text(connected ? "Done" : "Connect")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(RoundedRectangle(cornerRadius: 14).fill(HermesCopyTheme.chipSelected))
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .background(HermesCopyTheme.navy.ignoresSafeArea())
            .portCopyNav(title: item.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}

struct HermesCopyInfoSheet: View {
    let title: String
    let message: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(message)
                    .font(.system(size: 15))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(RoundedRectangle(cornerRadius: 14).fill(HermesCopyTheme.chipSelected))
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .background(HermesCopyTheme.navy.ignoresSafeArea())
            .portCopyNav(title: title)
            .preferredColorScheme(.dark)
        }
    }
}

// MARK: - Providers

struct HermesCopyProvider: Identifiable, Equatable {
    let id: String
    let name: String
    let subtitle: String
    let other: Bool
    let systemImage: String
    let tint: Color
}

enum HermesCopyProviderCatalog {
    static let connected: [HermesCopyProvider] = [
        HermesCopyProvider(id: "nous", name: "Nous Portal", subtitle: "portal.nousresearch.com", other: false, systemImage: "sparkles", tint: HermesCopyTheme.greenBright),
        HermesCopyProvider(id: "openai", name: "ChatGPT or Codex Subscription", subtitle: "OpenAI", other: false, systemImage: "circle.hexagongrid.fill", tint: HermesCopyTheme.greenBright),
        HermesCopyProvider(id: "xai", name: "XAI", subtitle: "Grok • SuperGrok", other: false, systemImage: "xmark.circle.fill", tint: HermesCopyTheme.greenBright),
        HermesCopyProvider(id: "anthropic", name: "Anthropic Account", subtitle: "Claude", other: false, systemImage: "a.circle.fill", tint: HermesCopyTheme.greenBright),
        HermesCopyProvider(id: "openrouter", name: "OpenRouter", subtitle: "sk-or-..9f4a", other: false, systemImage: "arrow.triangle.branch", tint: HermesCopyTheme.greenBright)
    ]
    static let other: [HermesCopyProvider] = [
        HermesCopyProvider(id: "minimax", name: "MiniMax", subtitle: "Sign in with your browser", other: true, systemImage: "m.circle.fill", tint: HermesCopyTheme.iconBlue),
        HermesCopyProvider(id: "google", name: "Google AI Studio", subtitle: "Sign in with your browser", other: true, systemImage: "g.circle.fill", tint: HermesCopyTheme.iconBlue),
        HermesCopyProvider(id: "fireworks", name: "Fireworks AI", subtitle: "FIREWORKS_API_KEY", other: true, systemImage: "flame.fill", tint: HermesCopyTheme.iconBlue)
    ]
}

struct HermesCopyProvidersView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    var initialConnected: Set<String> = []
    @State private var query = ""
    @State private var selected: HermesCopyProvider?
    @StateObject private var caps = HermesCapabilitiesModel()
    @State private var connectedIDs: Set<String> = []
    @State private var didSeed = false

    init(workspace: HermesWorkspaceModel, initialConnected: Set<String> = []) {
        self.workspace = workspace
        self.initialConnected = initialConnected
    }

    private var dynamicProviders: [HermesCopyProvider] {
        var seen = Set<String>()
        var out: [HermesCopyProvider] = []
        for choice in caps.modelChoices {
            let key = choice.provider
            if seen.insert(key).inserted {
                out.append(HermesCopyProvider(id: "dynamic-\(key)", name: choice.providerName.isEmpty ? key : choice.providerName, subtitle: "Available models", other: false, systemImage: "cpu", tint: HermesCopyTheme.greenBright))
            }
        }
        return out
    }

    private var connectedList: [HermesCopyProvider] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = HermesCopyProviderCatalog.connected + dynamicProviders
        return list.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q) }
    }

    private var otherList: [HermesCopyProvider] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return HermesCopyProviderCatalog.other.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                searchField
                    .padding(.horizontal, 15)
                    .padding(.top, 10)
                sectionHeader("Connected")
                    .padding(.top, 30)
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(connectedList) { item in
                        providerRow(item, connected: connectedIDs.contains(item.id) || connectedIDs.isEmpty && initialConnected.contains(item.id))
                    }
                }
                .padding(.top, 18)
                sectionHeader("Other Providers")
                    .padding(.top, 30)
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(otherList) { item in
                        providerRow(item, connected: false)
                    }
                }
                .padding(.top, 18)
            }
            .padding(.bottom, 30)
        }
        .background(HermesCopyTheme.navy.ignoresSafeArea())
        .portCopyNav(title: "")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Providers")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            caps.configure(http: workspace.currentHTTPClient)
            if caps.isConfigured { await caps.loadModels() }
        }
        .onAppear {
            if !didSeed {
                connectedIDs = initialConnected
                didSeed = true
            }
        }
        .sheet(item: $selected) { item in
            NavigationStack {
                VStack(alignment: .leading, spacing: 14) {
                    Text(item.subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                    let models = caps.modelChoices.filter { $0.providerName == item.name || $0.provider == item.id }
                    if models.isEmpty {
                        Text("Open the Hermes web console to sign in and manage API keys for this provider.")
                            .font(.system(size: 15))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                    } else {
                        ForEach(models) { choice in
                            Text(choice.modelName)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(HermesCopyTheme.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 8)
                        }
                    }
                    Spacer()
                }
                .padding(20)
                .background(HermesCopyTheme.navy.ignoresSafeArea())
                .portCopyNav(title: item.name)
                .preferredColorScheme(.dark)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(HermesCopyTheme.textSecondary)
            TextField("", text: $query, prompt: Text("Search providers").foregroundStyle(HermesCopyTheme.textSecondary))
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(HermesCopyTheme.textPrimary)
                .tint(.white)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(HermesCopyTheme.fieldFill))
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(HermesCopyTheme.textPrimary)
            .padding(.horizontal, 25)
    }

    private func providerRow(_ item: HermesCopyProvider, connected: Bool) -> some View {
        Button {
            selected = item
        } label: {
            HStack(alignment: .top, spacing: 8) {
                if connected {
                    Circle()
                        .fill(HermesCopyTheme.greenBright)
                        .frame(width: 7, height: 7)
                        .padding(.top, 6)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                    Text(item.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 23)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Machines

struct HermesCopyMachine: Identifiable, Equatable {
    let id: String
    let name: String
    let status: String
    let isOn: Bool
}

struct HermesCopyMachinesView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    @State private var didAppear = false
    @State private var toggles: [String: Bool] = [:]

    private var machines: [HermesCopyMachine] {
        if !HermesCopyPreviewData.machines.isEmpty { return HermesCopyPreviewData.machines }
        return workspace.servers.enumerated().map { index, server in
            let on = server.id == workspace.activeServerID || (workspace.activeServerID == nil && index == 0)
            return HermesCopyMachine(id: server.id, name: server.name, status: on ? "Signed in" : "Off", isOn: on)
        }
    }

    private var cloudAgents: [String] {
        HermesCopyPreviewData.cloudAgents
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionHeader("Self-Hosted", leading: 28)
                    .padding(.top, 26)
                if machines.isEmpty {
                    Text("No self-hosted machines yet.")
                        .font(.system(size: 14))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                        .padding(.horizontal, 28)
                        .padding(.top, 14)
                } else {
                    VStack(spacing: 0) {
                        ForEach(machines) { machine in
                            machineRow(machine)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HermesCopyTheme.cognac))
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
                sectionHeader("Hermes Cloud Agents", leading: 28)
                    .padding(.top, 26)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(cloudAgents, id: \.self) { agent in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(HermesCopyTheme.greenBright)
                                .frame(width: 7, height: 7)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(agent)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(HermesCopyTheme.textPrimary)
                                Text("Connected")
                                    .font(.system(size: 12))
                                    .foregroundStyle(HermesCopyTheme.textSecondary)
                            }
                        }
                    }
                    if cloudAgents.isEmpty {
                        Text("No Hermes Cloud agents on this account.")
                            .font(.system(size: 13))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                    }
                    Text("Nous Portal runs these agents. Removing one only removes it from this device.")
                        .font(.system(size: 12))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HermesCopyTheme.portalCard))
                .padding(.horizontal, 16)
                .padding(.top, 12)
                Button {
                    workspace.showConnectionSheet = true
                } label: {
                    Text("+ Connect Agents")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(HermesCopyTheme.buttonBlue))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }
            .padding(.bottom, 30)
        }
        .background(HermesCopyTheme.navy.ignoresSafeArea())
        .portCopyNav(title: "")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Your Machines")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if !didAppear {
                var dict: [String: Bool] = [:]
                for m in machines { dict[m.id] = m.isOn }
                toggles = dict
                didAppear = true
            }
        }
    }

    private func sectionHeader(_ title: String, leading: CGFloat) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(HermesCopyTheme.textPrimary)
            .padding(.horizontal, leading)
    }

    private func machineRow(_ machine: HermesCopyMachine) -> some View {
        let binding = Binding<Bool>(
            get: { toggles[machine.id] ?? machine.isOn },
            set: { newValue in
                toggles[machine.id] = newValue
                if let server = workspace.servers.first(where: { $0.id == machine.id }), newValue {
                    Task { _ = await workspace.switchServer(server.id) }
                }
            }
        )
        return HStack(spacing: 8) {
            Circle()
                .fill(binding.wrappedValue ? HermesCopyTheme.greenBright : HermesCopyTheme.textSecondary)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(machine.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                Text(binding.wrappedValue ? "Signed in" : "Off")
                    .font(.system(size: 12))
                    .foregroundStyle(HermesCopyTheme.textSecondary)
            }
            Spacer(minLength: 0)
            Toggle("", isOn: binding)
                .labelsHidden()
                .tint(HermesCopyTheme.iconBlue)
                .scaleEffect(0.92)
        }
        .padding(.horizontal, 12)
        .frame(height: 53)
    }
}

// MARK: - Nous Portal

struct HermesCopyPortalView: View {
    @ObservedObject var workspace: HermesWorkspaceModel

    private var plan: String { HermesCopyPreviewData.portalPlan.isEmpty ? "—" : HermesCopyPreviewData.portalPlan }
    private var credits: String { HermesCopyPreviewData.portalCredits.isEmpty ? "—" : HermesCopyPreviewData.portalCredits }
    private var member: String { HermesCopyPreviewData.portalMember }
    private var renews: String { HermesCopyPreviewData.portalRenews }
    private var cloudAgents: [String] { HermesCopyPreviewData.cloudAgents }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                portalCard
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                planCard
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                Text("Hermes Cloud Agents")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .padding(.horizontal, 28)
                    .padding(.top, 26)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(cloudAgents, id: \.self) { agent in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(HermesCopyTheme.greenBright)
                                .frame(width: 7, height: 7)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(agent)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(HermesCopyTheme.textPrimary)
                                Text("Connected")
                                    .font(.system(size: 12))
                                    .foregroundStyle(HermesCopyTheme.textSecondary)
                            }
                        }
                    }
                    if cloudAgents.isEmpty {
                        Text("No Hermes Cloud agents on this account.")
                            .font(.system(size: 13))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                    }
                    Text("Nous Portal runs these agents. Removing one only removes it from this device.")
                        .font(.system(size: 12))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HermesCopyTheme.cognac))
                .padding(.horizontal, 16)
                .padding(.top, 12)
                Button {
                    workspace.showConnectionSheet = true
                } label: {
                    Text("+ Connect Agents")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(HermesCopyTheme.buttonBlue))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }
            .padding(.bottom, 30)
        }
        .background(HermesCopyTheme.navy.ignoresSafeArea())
        .portCopyNav(title: "")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Nous Portal")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var portalCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    )
                Text("NOUS PORTAL PLUS")
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(HermesCopyTheme.textPrimary)
            }
            .padding(.leading, 30)
            .padding(.top, 28)
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MEMBER")
                        .font(.system(size: 11, weight: .medium))
                        .tracking(1.2)
                        .foregroundStyle(Color.white.opacity(0.78))
                    Text(member.isEmpty ? "STUDIO RIVERA" : member)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("RENEWS")
                        .font(.system(size: 10, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(Color.white.opacity(0.78))
                    Text(renews.isEmpty ? "20 DEC" : renews)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 26)
        }
        .frame(height: 197)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(HermesCopyTheme.portalGradient)
        )
        .overlay(alignment: .bottomLeading) {
            // 柔和的蓝色光斑，贴近母本左侧高光
            Circle()
                .fill(Color(red: 0.4, green: 0.85, blue: 1.0).opacity(0.22))
                .frame(width: 120, height: 120)
                .blur(radius: 28)
                .offset(x: 18, y: 42)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var planCard: some View {
        VStack(spacing: 0) {
            planRow(icon: "list.bullet.rectangle", title: "Plan", value: plan)
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, 58)
            planRow(icon: "creditcard.fill", title: "Credits", value: credits)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HermesCopyTheme.cognac))
    }

    private func planRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .frame(width: 34, height: 34)
                .overlay(Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(HermesCopyTheme.textSecondary))
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(HermesCopyTheme.textPrimary)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(HermesCopyTheme.textPrimary)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(HermesCopyTheme.textSecondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
    }
}

// MARK: - Models

struct HermesCopyModelsView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    @ObservedObject var caps: HermesCapabilitiesModel
    let sessionID: String?
    @State private var savingID: String?

    private var choices: [HermesModelChoice] { caps.modelChoices }
    private var currentModel: String {
        if let sessionID, let session = workspace.sessions.first(where: { $0.id == sessionID }), let model = session.model, !model.isEmpty { return model }
        return caps.modelInfo?.model ?? ""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let info = caps.modelInfo {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Current model")
                            .font(.system(size: 12))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                        Text(info.model.isEmpty ? "—" : info.model)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                        Text(info.provider)
                            .font(.system(size: 13))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 14).fill(HermesCopyTheme.cognac))
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                }
                if let error = caps.errorMessage {
                    HermesErrorBanner(error, retry: { Task { await caps.loadModels() } })
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                }
                HStack {
                    Text("AVAILABLE MODELS")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                    Spacer()
                    if caps.isLoadingModels { ProgressView().controlSize(.small).tint(.white) }
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)
                if choices.isEmpty && !caps.isLoadingModels {
                    Text("No model catalog available.\nConnect a Hermes server and refresh.")
                        .font(.system(size: 14))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                        .padding(.horizontal, 20)
                        .padding(.top, 14)
                } else {
                    VStack(spacing: 0) {
                        ForEach(choices) { choice in
                            Button {
                                select(choice)
                            } label: {
                                HStack(alignment: .center, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(choice.modelName.isEmpty ? choice.model : choice.modelName)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(HermesCopyTheme.textPrimary)
                                        Text(choice.model)
                                            .font(.system(size: 12))
                                            .foregroundStyle(HermesCopyTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(choice.providerName.isEmpty ? choice.provider : choice.providerName)
                                        .font(.system(size: 12))
                                        .foregroundStyle(HermesCopyTheme.textSecondary)
                                    if currentModel == choice.model {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(HermesCopyTheme.greenBright)
                                    } else if savingID == choice.id {
                                        ProgressView().controlSize(.small).tint(.white)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .frame(height: 58)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Rectangle().fill(HermesCopyTheme.divider).frame(height: 1).padding(.leading, 16)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 14).fill(HermesCopyTheme.cognac))
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
            }
            .padding(.bottom, 30)
        }
        .background(HermesCopyTheme.navy.ignoresSafeArea())
        .portCopyNav(title: "Models")
        .preferredColorScheme(.dark)
        .task {
            caps.configure(http: workspace.currentHTTPClient)
            if caps.isConfigured { await caps.loadModels() }
        }
    }

    private func select(_ choice: HermesModelChoice) {
        savingID = choice.id
        Task {
            if let sessionID, !sessionID.isEmpty {
                _ = await workspace.setSessionModel(sessionID: sessionID, model: choice.model, provider: choice.provider, reasoning: nil)
            } else {
                await caps.setModel(scope: "main", provider: choice.provider, model: choice.model, reasoningEffort: nil)
            }
            savingID = nil
        }
    }
}

// MARK: - Automations (Routines)

struct HermesCopyAutomationsView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    @ObservedObject var caps: HermesCapabilitiesModel
    @State private var showCreate = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let error = caps.errorMessage {
                    HermesErrorBanner(error, retry: { Task { await caps.loadAutomations() } })
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                }
                HStack {
                    Text("Scheduled routines")
                        .font(.system(size: 13))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                    Spacer()
                    Button {
                        showCreate = true
                    } label: {
                        Label("New", systemImage: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Capsule().fill(HermesCopyTheme.chipSelected))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                if caps.jobs.isEmpty {
                    if caps.isLoadingJobs {
                        ProgressView().tint(.white).padding(.top, 40)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 30))
                                .foregroundStyle(HermesCopyTheme.textSecondary)
                            Text("No routines yet")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(HermesCopyTheme.textPrimary)
                            Text("Create a routine to run Hermes on a schedule.")
                                .font(.system(size: 13))
                                .foregroundStyle(HermesCopyTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                } else {
                    VStack(spacing: 12) {
                        ForEach(caps.jobs) { job in
                            jobCard(job)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                }
            }
            .padding(.bottom, 30)
        }
        .background(HermesCopyTheme.navy.ignoresSafeArea())
        .portCopyNav(title: "Routines")
        .preferredColorScheme(.dark)
        .task {
            caps.configure(http: workspace.currentHTTPClient)
            if caps.isConfigured { await caps.loadAutomations() }
        }
        .sheet(isPresented: $showCreate) {
            HermesCopyCreateAutomationSheet(caps: caps)
        }
    }

    private func jobCard(_ job: CronJob) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(job.enabled ? HermesCopyTheme.greenBright : HermesCopyTheme.textSecondary)
                    .frame(width: 7, height: 7)
                    .padding(.top, 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.name?.isEmpty == false ? job.name! : "Routine")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                    if let prompt = job.prompt, !prompt.isEmpty {
                        Text(prompt)
                            .font(.system(size: 13))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                            .lineLimit(2)
                    }
                    Text(job.scheduleDisplay?.isEmpty == false ? job.scheduleDisplay! : (job.state ?? (job.enabled ? "Active" : "Paused")))
                        .font(.system(size: 12))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                }
                Spacer(minLength: 0)
                if caps.busyJobs.contains(job.id) {
                    ProgressView().controlSize(.small).tint(.white)
                }
            }
            HStack(spacing: 10) {
                Button {
                    Task { await caps.triggerJob(job) }
                } label: {
                    Text("Run now")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Capsule().fill(HermesCopyTheme.fieldFill))
                }
                .buttonStyle(.plain)
                Button {
                    Task { if job.enabled { await caps.pauseJob(job) } else { await caps.resumeJob(job) } }
                } label: {
                    Text(job.enabled ? "Pause" : "Resume")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Capsule().fill(HermesCopyTheme.fieldFill))
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    Task { await caps.deleteJob(job) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HermesCopyTheme.cognac))
    }
}

struct HermesCopyCreateAutomationSheet: View {
    @ObservedObject var caps: HermesCapabilitiesModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var schedule = "0 7 * * 1-5"
    @State private var prompt = ""
    @State private var deliver = "local"
    @State private var submitError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("Cron schedule", text: $schedule)
                        .autocorrectionDisabled()
                    TextField("Prompt", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                    TextField("Deliver", text: $deliver)
                        .autocorrectionDisabled()
                } footer: {
                    if let submitError { Text(submitError).foregroundStyle(.red) }
                }
            }
            .portCopyNav(title: "New Routine")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        Task {
                            let ok = await caps.createJob(HermesAutomationDraft(name: name, schedule: schedule, prompt: prompt, deliver: deliver))
                            if ok { dismiss() } else { submitError = caps.errorMessage }
                        }
                    }
                    .disabled(caps.isCreatingJob)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
