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
    @Published var announce = true { didSet { if !announce { notices.discard() } } }
    private var epoch = UUID()
    private var mutation = 0
    private var context: [String: String]?
    private var pollTask: Task<Void, Never>?
    private var model: AppModel?
    private var allowed: (() -> Bool)?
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
        capabilities = []; jobs = []; notices.discard(); message = reason
    }
    var enabled: Bool { valid && !capabilities.isEmpty }

    func open(model: AppModel, scope: String, session: String, call: UUID, allowed: @escaping () -> Bool) async {
        guard allowed() else { close(); return }
        let binding = ["scope": scope, "session_id": session, "call_id": call.uuidString]
        if context != binding {
            close()
            context = binding
        }
        self.model = model
        self.allowed = allowed
        mutation += 1
        let token = epoch
        busy = true
        defer { if epoch == token { busy = false } }
        do {
            let r: VoiceBackgroundDiscovery = try await model.decode(VoiceBackgroundDiscovery.self, path: "api/voice/background/capabilities", method: "POST", payload: binding)
            guard epoch == token, valid, !Task.isCancelled else { return }
            capabilities = r.version == 1 && r.available ? r.capabilities : []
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
            message = r.status == "cancelled" ? "已收到取消回执" : "仍等待服务器实际取消回执"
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

    func takeAnnouncement() -> String? {
        notices.next(enabled: enabled && announce)
    }

    func close() {
        epoch = UUID()
        pollTask?.cancel(); pollTask = nil
        capabilities.removeAll(); jobs.removeAll(); notices = VoiceBackgroundNoticeQueue()
        pending = nil
        context = nil; model = nil; allowed = nil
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
                        Toggle("通话空闲时播报完成状态", isOn: $client.announce)
                        ForEach(client.jobs) { job in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(job.label).font(.headline)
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
#endif
