#if canImport(SwiftUI)
import Foundation
import SwiftUI
import Combine
import NexusHermesKit

public struct HermesModelChoice: Identifiable, Equatable, Hashable {
    public let provider: String
    public let providerName: String
    public let model: String
    public let modelName: String
    public var id: String { "\(provider)::\(model)" }

    public init(provider: String, providerName: String, model: String, modelName: String) {
        self.provider = provider
        self.providerName = providerName
        self.model = model
        self.modelName = modelName
    }
}

public struct HermesPluginItem: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let label: String
    public let enabled: Bool
    public let version: String?
    public let source: String?
}

@MainActor
public final class HermesCapabilitiesModel: ObservableObject {
    private var http: HTTPClient?
    @Published public var isConfigured = false
    @Published public var errorMessage: String?

    // Models
    @Published public var modelInfo: ModelInfo?
    @Published public var modelChoices: [HermesModelChoice] = []
    @Published public var recommendedModel: RecommendedModel?
    @Published public var isLoadingModels = false
    @Published public var modelSaving = false
    @Published public var modelSaveMessage: String?
    @Published public var pendingModelAssignment: ModelAssignment?
    @Published public var pendingConfirmMessage: String?

    // Skills
    @Published public var skills: [SkillInfo] = []
    @Published public var isLoadingSkills = false
    @Published public var busySkills: Set<String> = []
    @Published public var skillContent: SkillContent?
    @Published public var isLoadingSkillContent = false
    @Published public var skillContentError: String?

    // MCP
    @Published public var mcpServers: [MCPServer] = []
    @Published public var isLoadingMCP = false
    @Published public var busyMCP: Set<String> = []
    @Published public var mcpTestResults: [String: MCPTestResult] = [:]

    // Plugins
    @Published public var dashboardPlugins: [HermesPluginItem] = []
    @Published public var agentPlugins: [HermesPluginItem] = []
    @Published public var isLoadingPlugins = false
    @Published public var busyPlugins: Set<String> = []

    // Automations
    @Published public var jobs: [CronJob] = []
    @Published public var deliveryTargets: [CronDeliveryTarget] = []
    @Published public var isLoadingJobs = false
    @Published public var busyJobs: Set<String> = []
    @Published public var isCreatingJob = false

    // Config / Env
    @Published public var config: JSONValue?
    @Published public var env: [String: EnvVarInfo] = [:]
    @Published public var isLoadingConfigEnv = false

    public init() {}

    public func configure(http: HTTPClient?) {
        self.http = http
        isConfigured = http != nil
        if http == nil { errorMessage = nil }
    }

    private func requireHTTP() -> HTTPClient? {
        if let http { return http }
        errorMessage = L10n.string("error.notConnected")
        return nil
    }

    private func mapError(_ error: Error) -> String {
        HermesErrorPresenter.message(for: error)
    }

    public func clearError() { errorMessage = nil }

    // MARK: - Models

    public func loadModels() async {
        guard let http = requireHTTP() else { return }
        isLoadingModels = true
        errorMessage = nil
        defer { isLoadingModels = false }
        let service = CapabilitiesService(http: http)
        do {
            modelInfo = try await service.modelInfo()
            let options = try await service.modelOptions(includeUnconfigured: true)
            modelChoices = Self.parseModelChoices(options)
            recommendedModel = try? await service.recommendedDefaultModel(provider: modelInfo?.provider ?? "")
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func setModel(scope: String, provider: String, model: String, task: String = "", reasoningEffort: String?, confirmExpensive: Bool = false) async {
        guard let http = requireHTTP() else { return }
        modelSaving = true
        modelSaveMessage = nil
        pendingConfirmMessage = nil
        defer { modelSaving = false }
        let assignment = ModelAssignment(
            scope: scope,
            provider: provider,
            model: model,
            task: task,
            reasoningEffort: reasoningEffort,
            confirmExpensiveModel: confirmExpensive
        )
        do {
            let result = try await CapabilitiesService(http: http).setModel(assignment)
            if result.confirmRequired == true, !confirmExpensive {
                pendingModelAssignment = assignment
                pendingConfirmMessage = result.confirmMessage
                return
            }
            pendingModelAssignment = nil
            if result.ok == false {
                errorMessage = result.confirmMessage ?? L10n.string("models.saveFailed")
                return
            }
            modelSaveMessage = L10n.string("models.saveNote")
            await loadModels()
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func confirmPendingModel() async {
        guard let assignment = pendingModelAssignment else { return }
        pendingModelAssignment = nil
        await setModel(
            scope: assignment.scope,
            provider: assignment.provider,
            model: assignment.model,
            task: assignment.task,
            reasoningEffort: assignment.reasoningEffort,
            confirmExpensive: true
        )
    }

    public func cancelPendingModel() {
        pendingModelAssignment = nil
        pendingConfirmMessage = nil
    }

    private static func parseModelChoices(_ value: JSONValue) -> [HermesModelChoice] {
        var result: [HermesModelChoice] = []
        var seen = Set<String>()
        if let providers = value["providers"]?.arrayValue {
            for provider in providers {
                let slug = provider["slug"]?.stringValue
                    ?? provider["id"]?.stringValue
                    ?? provider["provider"]?.stringValue
                    ?? ""
                let providerName = provider["name"]?.stringValue
                    ?? provider["label"]?.stringValue
                    ?? slug
                let models = provider["models"]?.arrayValue ?? []
                for model in models {
                    let identifier = model.stringValue
                        ?? model["id"]?.stringValue
                        ?? model["model"]?.stringValue
                        ?? model["value"]?.stringValue
                        ?? ""
                    guard !identifier.isEmpty else { continue }
                    let displayName = model["name"]?.stringValue ?? model["label"]?.stringValue ?? identifier
                    let providerForModel = model["provider"]?.stringValue ?? slug
                    let key = "\(providerForModel)::\(identifier)"
                    if seen.insert(key).inserted {
                        result.append(HermesModelChoice(provider: providerForModel, providerName: providerName, model: identifier, modelName: displayName))
                    }
                }
            }
        }
        if result.isEmpty, let models = value["models"]?.arrayValue {
            for model in models {
                let identifier = model.stringValue ?? model["id"]?.stringValue ?? model["model"]?.stringValue ?? ""
                guard !identifier.isEmpty else { continue }
                let provider = model["provider"]?.stringValue ?? ""
                let key = "\(provider)::\(identifier)"
                if seen.insert(key).inserted {
                    result.append(HermesModelChoice(provider: provider, providerName: model["provider_name"]?.stringValue ?? provider, model: identifier, modelName: model["name"]?.stringValue ?? identifier))
                }
            }
        }
        return result.sorted { ($0.providerName, $0.modelName) < ($1.providerName, $1.modelName) }
    }

    // MARK: - Skills

    public func loadSkills() async {
        guard let http = requireHTTP() else { return }
        isLoadingSkills = true
        errorMessage = nil
        defer { isLoadingSkills = false }
        do {
            skills = try await CapabilitiesService(http: http).skills()
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func setSkillEnabled(_ skill: SkillInfo, enabled: Bool) async {
        guard let http = requireHTTP() else { return }
        busySkills.insert(skill.name)
        defer { busySkills.remove(skill.name) }
        errorMessage = nil
        do {
            _ = try await CapabilitiesService(http: http).setSkillEnabled(name: skill.name, enabled: enabled, path: skill.path)
            await loadSkills()
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func setSkillLocked(_ skill: SkillInfo, locked: Bool) async {
        guard let http = requireHTTP() else { return }
        busySkills.insert(skill.name)
        defer { busySkills.remove(skill.name) }
        errorMessage = nil
        do {
            _ = try await CapabilitiesService(http: http).setSkillLock(name: skill.name, locked: locked, path: skill.path)
            await loadSkills()
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func loadSkillContent(_ skill: SkillInfo) async {
        guard let http = requireHTTP() else { return }
        skillContent = nil
        skillContentError = nil
        isLoadingSkillContent = true
        defer { isLoadingSkillContent = false }
        do {
            skillContent = try await CapabilitiesService(http: http).skillContent(name: skill.name, path: skill.path)
        } catch {
            skillContentError = mapError(error)
        }
    }

    // MARK: - MCP

    public func loadMCP() async {
        guard let http = requireHTTP() else { return }
        isLoadingMCP = true
        errorMessage = nil
        defer { isLoadingMCP = false }
        do {
            mcpServers = try await MCPCapabilitiesService(http: http).servers()
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func setMCPEnabled(_ server: MCPServer, enabled: Bool) async {
        guard let http = requireHTTP() else { return }
        busyMCP.insert(server.name)
        defer { busyMCP.remove(server.name) }
        errorMessage = nil
        do {
            _ = try await MCPCapabilitiesService(http: http).setEnabled(name: server.name, enabled: enabled)
            await loadMCP()
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func testMCP(_ server: MCPServer) async {
        guard let http = requireHTTP() else { return }
        busyMCP.insert(server.name)
        defer { busyMCP.remove(server.name) }
        errorMessage = nil
        do {
            let result = try await MCPCapabilitiesService(http: http).testServer(name: server.name, refresh: true)
            mcpTestResults[server.name] = result
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func deleteMCP(_ server: MCPServer) async {
        guard let http = requireHTTP() else { return }
        busyMCP.insert(server.name)
        defer { busyMCP.remove(server.name) }
        errorMessage = nil
        do {
            _ = try await MCPCapabilitiesService(http: http).removeServer(name: server.name)
            mcpTestResults.removeValue(forKey: server.name)
            await loadMCP()
        } catch {
            errorMessage = mapError(error)
        }
    }

    // MARK: - Plugins

    public func loadPlugins() async {
        guard let http = requireHTTP() else { return }
        isLoadingPlugins = true
        errorMessage = nil
        defer { isLoadingPlugins = false }
        let service = CapabilitiesService(http: http)
        do {
            let dashboard = try await service.dashboardPlugins()
            dashboardPlugins = Self.parsePluginItems(dashboard, defaultEnabled: true)
            let hub = try? await service.pluginsHub()
            agentPlugins = Self.parseHubPlugins(hub)
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func setPluginEnabled(_ plugin: HermesPluginItem, enabled: Bool) async {
        guard let http = requireHTTP() else { return }
        busyPlugins.insert(plugin.name)
        defer { busyPlugins.remove(plugin.name) }
        errorMessage = nil
        do {
            _ = try await CapabilitiesService(http: http).setAgentPluginEnabled(name: plugin.name, enabled: enabled, force: false)
            await loadPlugins()
        } catch {
            errorMessage = mapError(error)
        }
    }

    private static func parsePluginItems(_ values: [JSONValue], defaultEnabled: Bool) -> [HermesPluginItem] {
        values.compactMap { value in
            let name = value["name"]?.stringValue ?? value["id"]?.stringValue ?? ""
            guard !name.isEmpty else { return nil }
            let label = value["label"]?.stringValue ?? value["title"]?.stringValue ?? name
            return HermesPluginItem(
                id: name,
                name: name,
                label: label,
                enabled: value["enabled"]?.boolValue ?? defaultEnabled,
                version: value["version"]?.stringValue,
                source: value["source"]?.stringValue ?? value["provenance"]?.stringValue
            )
        }
    }

    private static func parseHubPlugins(_ hub: JSONValue?) -> [HermesPluginItem] {
        let plugins = hub?["plugins"]?.arrayValue ?? []
        return plugins.compactMap { value in
            let name = value["name"]?.stringValue ?? value["id"]?.stringValue ?? ""
            guard !name.isEmpty else { return nil }
            let label = value["label"]?.stringValue ?? value["title"]?.stringValue ?? name
            return HermesPluginItem(
                id: name,
                name: name,
                label: label,
                enabled: value["enabled"]?.boolValue ?? true,
                version: value["version"]?.stringValue,
                source: value["source"]?.stringValue ?? value["install_source"]?.stringValue
            )
        }
    }

    // MARK: - Automations

    public func loadAutomations() async {
        guard let http = requireHTTP() else { return }
        isLoadingJobs = true
        errorMessage = nil
        defer { isLoadingJobs = false }
        let service = AutomationsService(http: http)
        do {
            jobs = try await service.jobs(profile: "all")
            deliveryTargets = (try? await service.deliveryTargets()) ?? []
        } catch {
            errorMessage = mapError(error)
        }
    }

    public func createJob(_ draft: HermesAutomationDraft) async -> Bool {
        guard let http = requireHTTP() else { return false }
        let errors = HermesAutomationValidator.validate(draft)
        if let first = errors.first {
            errorMessage = first
            return false
        }
        isCreatingJob = true
        errorMessage = nil
        defer { isCreatingJob = false }
        do {
            let request = CronJobCreate(
                schedule: draft.schedule.trimmingCharacters(in: .whitespacesAndNewlines),
                prompt: draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines),
                name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                deliver: draft.deliver
            )
            _ = try await AutomationsService(http: http).createJob(request)
            await loadAutomations()
            return true
        } catch {
            errorMessage = mapError(error)
            return false
        }
    }

    public func pauseJob(_ job: CronJob) async {
        await mutateJob(job, action: { service in _ = try await service.pauseJob(id: job.id) })
    }

    public func resumeJob(_ job: CronJob) async {
        await mutateJob(job, action: { service in _ = try await service.resumeJob(id: job.id) })
    }

    public func triggerJob(_ job: CronJob) async {
        await mutateJob(job, action: { service in _ = try await service.triggerJob(id: job.id) })
    }

    public func cancelJob(_ job: CronJob) async {
        await mutateJob(job, action: { service in _ = try await service.cancelJob(id: job.id) })
    }

    public func deleteJob(_ job: CronJob) async {
        guard let http = requireHTTP() else { return }
        busyJobs.insert(job.id)
        defer { busyJobs.remove(job.id) }
        errorMessage = nil
        do {
            _ = try await AutomationsService(http: http).deleteJob(id: job.id)
            await loadAutomations()
        } catch {
            errorMessage = mapError(error)
        }
    }

    private func mutateJob(_ job: CronJob, action: (AutomationsService) async throws -> Void) async {
        guard let http = requireHTTP() else { return }
        busyJobs.insert(job.id)
        defer { busyJobs.remove(job.id) }
        errorMessage = nil
        do {
            try await action(AutomationsService(http: http))
            await loadAutomations()
        } catch {
            errorMessage = mapError(error)
        }
    }

    // MARK: - Config / Env

    public func loadConfigEnv() async {
        guard let http = requireHTTP() else { return }
        isLoadingConfigEnv = true
        errorMessage = nil
        defer { isLoadingConfigEnv = false }
        let service = ConfigEnvironmentCapabilitiesService(http: http)
        do {
            if modelInfo == nil {
                modelInfo = try? await CapabilitiesService(http: http).modelInfo()
            }
            config = try await service.config(includeDefaults: false)
            env = try await service.env()
        } catch {
            errorMessage = mapError(error)
        }
    }

    public var redactedConfigText: String {
        guard let config else { return "" }
        return HermesConfigRedactor.redactedText(config)
    }

    public var envRows: [(key: String, info: EnvVarInfo)] {
        env.map { ($0.key, $0.value) }.sorted { $0.key < $1.key }
    }
}
#endif
