#if os(iOS)
import SwiftUI
import Foundation

struct VoiceBackgroundCapability: Codable, Identifiable, Equatable {
    let id: String
    let label: String
}

struct VoiceBackgroundReceipt: Codable, Identifiable, Equatable {
    let id: String
    let request_id: String
    let capability_id: String
    let status: String
    let summary: String
    let created_at: Int
    var terminal: Bool { ["completed", "failed", "cancelled"].contains(status) }
    var label: String {
        switch status {
        case "completed": return "已完成"
        case "failed": return "已失败"
        case "cancelled": return "已确认取消"
        case "cancel_pending": return "等待取消回执"
        case "queued": return "已排队"
        case "running": return "执行中"
        default: return "状态未确认"
        }
    }
}

private struct VoiceBackgroundDiscovery: Decodable {
    let version: Int
    let available: Bool
    let supports_recovery: Bool?
    let capabilities: [VoiceBackgroundCapability]
}
private struct VoiceBackgroundList: Decodable { let jobs: [VoiceBackgroundReceipt] }

/// Presentation-only client for the opt-in adapter. A separate request and
/// receipt lane never holds the audio capture/turn lock or calls stopDot.
@MainActor
final class VoiceBackgroundClient: ObservableObject {
    @Published private(set) var capabilities: [VoiceBackgroundCapability] = []
    @Published private(set) var jobs: [VoiceBackgroundReceipt] = []
    @Published private(set) var message = "尚未核验后台任务能力"
    @Published private(set) var busy = false
    @Published private(set) var supportsRecovery = false
    @Published var announce = true { didSet { if !announce { notices.discard() } } }
    private var epoch = UUID()
    private var mutation = 0
    private var context: [String: String]?
    private var pollTask: Task<Void, Never>?
    private var model: AppModel?
    private var allowed: (() -> Bool)?
    private var willSubmit: (() -> Void)?
    private var pending: Pending?
    private var notices = VoiceBackgroundNoticeQueue()

    private struct Pending {
        let request: UUID
        let capability: String
        let prompt: String
    }
    var hasUnconfirmedSend: Bool { pending != nil }
    var hasBinding: Bool { context != nil }
    func resumePolling() { if enabled { startPolling() } }
    private var valid: Bool { allowed?() == true }
    private func withdraw(_ reason: String) {
        capabilities = []; jobs = []; supportsRecovery = false; notices.discard(); message = reason
    }
    var enabled: Bool { valid && !capabilities.isEmpty }

    func open(model: AppModel, scope: String, session: String, call: UUID, willSubmit: (() -> Void)? = nil, allowed: @escaping () -> Bool) async {
        guard allowed() else { close(); return }
        let binding = ["scope": scope, "session_id": session, "call_id": call.uuidString]
        if context != binding {
            close()
            context = binding
        }
        self.model = model
        self.allowed = allowed
        self.willSubmit = willSubmit
        mutation += 1
        let token = epoch
        busy = true
        defer { if epoch == token { busy = false } }
        do {
            let r: VoiceBackgroundDiscovery = try await model.decode(VoiceBackgroundDiscovery.self, path: "api/voice/background/capabilities", method: "POST", payload: binding)
            guard epoch == token, valid, !Task.isCancelled else { return }
            capabilities = r.version == 1 && r.available ? r.capabilities : []
            supportsRecovery = !capabilities.isEmpty && r.supports_recovery == true
            if capabilities.isEmpty { withdraw("服务器尚未提供本会话的授权后台能力") }
            else { message = "后台任务与通话独立；仅提交你明确确认的只读任务"; startPolling() }
        } catch {
            if epoch == token { withdraw("无法确认后台能力；不会派发任务") }
        }
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        let token = epoch
        pollTask = Task { [weak self] in
            while let self, self.epoch == token, self.valid, !Task.isCancelled {
                await self.refresh()
                do { try await Task.sleep(nanoseconds: 2_500_000_000) } catch { break }
            }
            if let self, self.epoch == token { self.pollTask = nil }
        }
    }

    func submit(capability: String, prompt: String) async {
        guard enabled, !busy, pending == nil, capabilities.contains(where: { $0.id == capability }) else { return }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000 else { return }
        pending = Pending(request: UUID(), capability: capability, prompt: text)
        // Announce the owner's confirmed intent, never claim remote execution
        // began. A network retry reuses pending and does not repeat this notice.
        message = "收到，正在提交这项后台任务；还没有服务器回执。"
        if announce { willSubmit?() }
        await retry()
    }

    func retry() async {
        guard enabled, !busy, let model, let base = context, let pending else { return }
        let token = epoch
        mutation += 1
        busy = true
        defer { if epoch == token { busy = false } }
        var payload: [String: Any] = base
        payload["capability_id"] = pending.capability
        payload["request_id"] = pending.request.uuidString.lowercased()
        payload["prompt"] = pending.prompt
        payload["confirmed"] = true
        do {
            let row: VoiceBackgroundReceipt = try await model.decode(VoiceBackgroundReceipt.self, path: "api/voice/background/jobs", method: "POST", payload: payload)
            guard epoch == token, valid, row.request_id.lowercased() == pending.request.uuidString.lowercased() else { return }
            update(row)
            if row.status != "unknown" { self.pending = nil }
            message = row.status == "unknown" ? "派发回执未确认；可用同一请求号核验，不会另发新任务" : "已收到真实后台任务回执"
        } catch let error as APIError where error.statusCode == 403 {
            if epoch == token { withdraw("权限已失效，已隐藏后台回执；保留原请求号，不自动重试") }
        } catch {
            if epoch == token { message = "派发回执未确认，已保留本次请求；不会自动重试" }
        }
    }

    func refresh() async {
        guard enabled, !busy, let model, let base = context else { return }
        let token = epoch
        let startedMutation = mutation
        do {
            let r: VoiceBackgroundList = try await model.decode(VoiceBackgroundList.self, path: "api/voice/background/receipts", method: "POST", payload: base)
            guard epoch == token, mutation == startedMutation, valid, !Task.isCancelled else { return }
            notices.keepAuthorized(Set(r.jobs.map { $0.id }))
            for row in r.jobs {
                update(row)
                if row.request_id.lowercased() == pending?.request.uuidString.lowercased(), row.status != "unknown" {
                    pending = nil
                }
            }
            // A revoked capability or removed receipt must not remain visible.
            jobs = jobs.filter { item in r.jobs.contains(where: { $0.id == item.id }) }
        } catch {
            if epoch == token, mutation == startedMutation { withdraw("后台回执暂时无法核验；请重新确认授权") }
        }
    }

    func recoverReceipts() async {
        guard enabled, supportsRecovery, !busy, let model, let base = context else { return }
        mutation += 1
        let token = epoch
        busy = true
        defer { if epoch == token { busy = false } }
        do {
            let list: VoiceBackgroundList = try await model.decode(VoiceBackgroundList.self, path: "api/voice/background/receipts/recover", method: "POST", payload: base)
            guard epoch == token, valid, !Task.isCancelled else { return }
            for row in list.jobs {
                update(row)
                if row.request_id.lowercased() == pending?.request.uuidString.lowercased(), row.status != "unknown" { pending = nil }
            }
            jobs = jobs.filter { item in list.jobs.contains { $0.id == item.id } }
            message = "已按原通话核对回执；没有重新派发任务"
        } catch {
            if epoch == token { withdraw("无法以当前权限核对旧回执；没有重新派发任务") }
        }
    }

    func cancel(_ id: String) async {
        guard enabled, !busy, let model, let base = context, let row = jobs.first(where: { $0.id == id }), !row.terminal else { return }
        let token = epoch
        mutation += 1
        busy = true
        defer { if epoch == token { busy = false } }
        do {
            let r: VoiceBackgroundReceipt = try await model.decode(VoiceBackgroundReceipt.self, path: "api/voice/background/jobs/" + id + "/cancel", method: "POST", payload: base)
            guard epoch == token, valid, r.id == id else { return }
            update(r)
            switch r.status {
            case "cancelled": message = "已收到取消回执"
            case "completed", "failed": message = "任务已经结束，未将它标记为取消"
            case "cancel_pending": message = "服务器已受理，仍等待实际取消回执"
            default: message = "尚未确认取消；请以这项任务的最新回执为准"
            }
        } catch let error as APIError where error.statusCode == 409 {
            if epoch == token { message = "本次未派发取消，先刷新该任务回执，再决定是否重试。" }
        } catch let error as APIError where error.statusCode == 403 {
            if epoch == token { withdraw("权限已失效，已隐藏后台回执；不代表任务已取消") }
        } catch {
            if epoch == token { message = "取消回执未确认，不代表已取消" }
        }
    }

    private func update(_ row: VoiceBackgroundReceipt) {
        if let i = jobs.firstIndex(where: { $0.id == row.id }) { jobs[i] = row }
        else { jobs.append(row) }
        // Never read remote summary, labels, arguments, or conversation.
        notices.observe(id: row.id, status: row.status, enabled: announce)
    }

    func displayNumber(_ id: String) -> Int? { notices.number(for: id) }

    func takeAnnouncement() -> String? {
        notices.next(enabled: enabled && announce)
    }

    func close() {
        epoch = UUID()
        pollTask?.cancel(); pollTask = nil
        capabilities.removeAll(); jobs.removeAll(); supportsRecovery = false; notices = VoiceBackgroundNoticeQueue()
        pending = nil
        context = nil; model = nil; allowed = nil; willSubmit = nil
        busy = false
        announce = true
        message = "后台任务能力尚未核验"
    }
}

struct VoiceBackgroundSheet: View {
    @ObservedObject var call: LiveCallController
    @ObservedObject var client: VoiceBackgroundClient
    @Environment(\.dismiss) private var dismiss
    @State private var capability = ""
    @State private var prompt = ""
    @State private var confirm = false
    var body: some View {
        NavigationStack {
            Form {
                Section("授权状态") {
                    Text(client.message)
                    Button("重新核验能力") { Task { await call.openBackgroundTasks() } }.disabled(client.busy)
                }
                if client.enabled {
                    Section("明确派发只读任务") {
                        Picker("能力", selection: $capability) {
                            Text("选择已授权能力").tag("")
                            ForEach(client.capabilities) { cap in Text(cap.label).tag(cap.id) }
                        }
                        TextField("后台任务内容", text: $prompt, axis: .vertical).lineLimit(3...6)
                        Button("确认派发") { confirm = true }
                            .disabled(client.busy || client.hasUnconfirmedSend || capability.isEmpty || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if client.hasUnconfirmedSend {
                            Button("使用同一请求号核验") { Task { await client.retry() } }.disabled(client.busy)
                        }
                        Text("挂断或停止这轮语音不会取消已经派发的后台任务。只有任务自己的取消回执才有效。").font(.footnote)
                    }
                    Section("本次通话回执") {
                        Toggle("通话空闲时播报派发和完成状态", isOn: $client.announce)
                        if client.supportsRecovery {
                            Button("只读恢复原任务回执") { Task { await client.recoverReceipts() } }.disabled(client.busy)
                        }
                        ForEach(client.jobs) { job in
                            VStack(alignment: .leading, spacing: 6) {
                                if let number = client.displayNumber(job.id) {
                                    Text("后台任务 " + String(number) + " 号 · " + job.label).font(.headline)
                                } else { Text(job.label).font(.headline) }
                                Text(job.id).font(.caption.monospaced()).textSelection(.enabled)
                                if job.terminal && !job.summary.isEmpty { Text(job.summary) }
                                if !job.terminal {
                                    Button("取消该后台任务", role: .destructive) { Task { await client.cancel(job.id) } }.disabled(client.busy)
                                }
                            }
                        }
                    }
                }
            }.navigationTitle("独立后台任务").toolbar { Button("关闭") { dismiss() } }
            .confirmationDialog("确认派发本次只读后台任务？", isPresented: $confirm, titleVisibility: .visible) {
                Button("确认派发") { Task { await client.submit(capability: capability, prompt: prompt); if !client.hasUnconfirmedSend { prompt = "" } } }
                Button("取消", role: .cancel) {}
            }
            .task { await call.openBackgroundTasks() }
            .onChange(of: call.active) { _, active in if !active { dismiss() } }
        }
    }
}
/// History lookup never instantiates the live scheduler, queues announcements,
/// submits prompts or exposes a cancel button. All data is fetched for exactly
/// the previous call under current server authorization, only on explicit tap.
struct VoiceHistoryReceiptLookup: View {
    @ObservedObject var model: AppModel
    let scope: String
    let session: String
    let call: UUID
    let server: String
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var rows: [VoiceBackgroundReceipt] = []
    @State private var note = "未查询；挂断不会自动取消后台任务。"
    @State private var lookup: UUID?
    @State private var owner: String?

    private var permitted: Bool {
        scenePhase == .active && model.authenticated && !model.locked && model.cookie != nil &&
        model.serverURL == server && !model.chatPrivacyProtected(scope, session) &&
        model.chatPrivacyPermits(scope, session) &&
        (scope == "hermes" || scope.hasPrefix("provider:")) &&
        LocalVoiceCallHistory.load(server: server).contains { $0.id == call && $0.scope == scope && $0.sessionID == session }
    }

    private func reset() { lookup = nil; rows = []; owner = nil; note = "请重新核对；没有重新派发任务。" }
    private func current(_ token: UUID, _ identity: String) -> Bool {
        !Task.isCancelled && lookup == token && owner == identity && model.cookie == identity && permitted
    }

    @MainActor private func refresh() async {
        guard permitted, lookup == nil, let identity = model.cookie else { return }
        let token = UUID()
        lookup = token; owner = identity; rows = []; note = "正在核对原通话授权…"
        defer { if lookup == token { lookup = nil } }
        let binding = ["scope": scope, "session_id": session, "call_id": call.uuidString]
        do {
            let discovery: VoiceBackgroundDiscovery = try await model.decode(VoiceBackgroundDiscovery.self, path: "api/voice/background/capabilities", method: "POST", payload: binding)
            guard current(token, identity) else { return }
            guard discovery.version == 1, discovery.available, !discovery.capabilities.isEmpty else {
                note = "当前登录没有可查询的原通话回执。"; return
            }
            let durable = discovery.supports_recovery == true
            let path = durable ? "api/voice/background/receipts/recover" : "api/voice/background/receipts"
            let result: VoiceBackgroundList = try await model.decode(VoiceBackgroundList.self, path: path, method: "POST", payload: binding)
            guard current(token, identity) else { return }
            rows = result.jobs
            note = durable ? "本次核对了服务端持久回执；没有重新派发。" : "仅核对当前服务进程内的回执。"
            if rows.isEmpty { note += " 未找到记录，不代表原任务没有执行。" }
        } catch {
            if current(token, identity) { rows = []; note = "服务未提供可核对的回执；没有重新派发。" }
        }
    }

    var body: some View {
        Section("原通话的后台任务") {
            if permitted {
                Button(lookup == nil ? "只读核对回执" : "正在核对…") { Task { await refresh() } }
                    .disabled(lookup != nil)
                Text(note).font(.caption).foregroundStyle(.secondary)
                if owner != nil && owner == model.cookie {
                    ForEach(rows) { row in
                        VStack(alignment: .leading) {
                            Text(row.label)
                            Text(row.id).font(.caption.monospaced())
                        }
                    }
                }
            }
        }
        .onChange(of: model.cookie) { _, _ in reset() }
        .onChange(of: model.serverURL) { _, _ in reset() }
        .onChange(of: model.locked) { _, _ in reset() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { reset() } }
        .onReceive(privacy.objectWillChange) { _ in reset() }
        .onDisappear { reset() }
    }
}
#endif
