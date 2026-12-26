#if os(iOS)
import SwiftUI
import CryptoKit

struct LocalCallTranscript: Codable, Identifiable {
    let id: UUID
    let role: String
    let text: String
    let date: Date

    init(role: String, text: String) {
        id = UUID()
        self.role = role
        self.text = text.count > 12_000 ? String(text.prefix(12_000)) + "…（本地记录已截断）" : text
        date = Date()
    }
}

struct LocalVoiceCallRecord: Codable, Identifiable {
    let id: UUID
    let started: Date
    let ended: Date
    let scope: String?
    let sessionID: String?
    let modelLabel: String
    let endReason: String
    let completedTurns: Int
    let interruptions: Int
    let usage: VoiceSynthesisUsage
    let transcript: [LocalCallTranscript]?
}

/// Per-server local records; no raw audio, keys or provider tokens are stored.
/// Text is only retained when explicitly enabled for that call.
@MainActor
enum LocalVoiceCallHistory {
    private static func key(_ server: String) -> String {
        let canonical = server.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let digest = SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
        return "nexus.localVoiceCalls." + digest
    }

    static func load(server: String) -> [LocalVoiceCallRecord] {
        guard let data = UserDefaults.standard.data(forKey: key(server)),
              let items = try? JSONDecoder().decode([LocalVoiceCallRecord].self, from: data) else { return [] }
        return items
    }

    static func save(_ record: LocalVoiceCallRecord, server: String) {
        var records = load(server: server).filter { $0.id != record.id }
        records.insert(record, at: 0)
        if let data = try? JSONEncoder().encode(Array(records.prefix(30))) {
            UserDefaults.standard.set(data, forKey: key(server))
        }
    }

    static func delete(_ id: UUID, server: String) {
        let records = load(server: server).filter { $0.id != id }
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: key(server)) }
    }

    static func clear(server: String) { UserDefaults.standard.removeObject(forKey: key(server)) }
}

struct VoiceCallHistory: View {
    @ObservedObject var model: AppModel
    @State private var records: [LocalVoiceCallRecord] = []
    @State private var loadedServer: String?
    @State private var confirmClear = false
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    private func permitsRecord(_ record: LocalVoiceCallRecord) -> Bool {
        guard model.authenticated, !model.locked, loadedServer == model.serverURL, let scope = record.scope, let sid = record.sessionID else { return false }
        // Even a temporarily unlocked protected chat must not appear via the
        // unprotected local history route or reveal its metadata there.
        return !model.chatPrivacyProtected(scope, sid)
    }
    private var visibleRecords: [LocalVoiceCallRecord] { records.filter(permitsRecord) }
    var body: some View {
        List {
            Section {
                Text("本机保留最近 30 次通话的时长、结束状态和已观察到的豆包合成用量。只有在通话中主动选择文字留存，才保存文字；不保存原始音频。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("通话记录") {
                if visibleRecords.isEmpty { Text("暂无可展示的本机通话记录").foregroundStyle(.secondary) }
                if visibleRecords.count < records.count {
                    Text("受保护或无法关联的旧记录不在此展示。").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(visibleRecords) { record in
                    NavigationLink {
                        detail(record)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(record.modelLabel).font(.headline)
                            Text(record.started.formatted(date: .abbreviated, time: .shortened))
                            let seconds = max(0, Int(record.ended.timeIntervalSince(record.started)))
                            Text("\(seconds / 60)分\(seconds % 60)秒 · 完整回复 \(record.completedTurns) · \(record.endReason)")
                                .foregroundStyle(.secondary).font(.caption)
                        }
                    }
                }.onDelete { offsets in
                    let visible = visibleRecords
                    for index in offsets { LocalVoiceCallHistory.delete(visible[index].id, server: model.serverURL) }
                    refresh()
                }
            }
            if !records.isEmpty {
                Button("清除本机通话记录", role: .destructive) { confirmClear = true }
                    .confirmationDialog("清除本机通话记录？不删除服务器原会话。", isPresented: $confirmClear) {
                        Button("清除", role: .destructive) {
                            LocalVoiceCallHistory.clear(server: model.serverURL)
                            refresh()
                        }
                    }
            }
        }.navigationTitle("通话记录").onAppear { refresh() }
            .onChange(of: model.serverURL) { _, _ in refresh() }
            .onChange(of: model.cookie) { _, _ in refresh() }
            .onChange(of: model.locked) { _, _ in refresh() }
            .onReceive(privacy.objectWillChange) { _ in
                Task { @MainActor in refresh() }
            }
    }

    private func refresh() {
        guard model.authenticated, !model.locked else { records = []; loadedServer = nil; return }
        loadedServer = model.serverURL
        records = LocalVoiceCallHistory.load(server: model.serverURL)
    }

    @ViewBuilder private func detail(_ record: LocalVoiceCallRecord) -> some View {
        if permitsRecord(record),
           LocalVoiceCallHistory.load(server: model.serverURL).contains(where: { $0.id == record.id }) {
        List {
            Section("本机观察到的合成") {
                Text("请求：\(record.usage.attemptedRequests) 次 · \(record.usage.attemptedCharacters) 字符")
                Text("收到有效音频：\(record.usage.observedCompletedRequests) 次 · \(record.usage.observedCompletedCharacters) 字符")
                Text("字符数来自客户端实际尝试和收到的音频，不是官方账单。取消中的请求、文本模型费用及最终实付未知。").font(.caption).foregroundStyle(.secondary)
            }
            if let scope = record.scope, let sid = record.sessionID, let server = loadedServer,
               scope == "hermes" || scope.hasPrefix("provider:") {
                VoiceHistoryReceiptLookup(model: model, scope: scope, session: sid, call: record.id, server: server)
            }
            Section("文字回看") {
                if let transcript = record.transcript, !transcript.isEmpty {
                    ForEach(transcript) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.role == "user" ? "我" : "助手").foregroundStyle(.secondary).font(.caption)
                            Text(entry.text).textSelection(.enabled)
                        }
                    }
                } else {
                    Text("本次未选择文字留存；原会话仍可在相应对话历史中查看。").foregroundStyle(.secondary)
                }
            }
        }.navigationTitle(record.modelLabel)
        } else {
            Text("该记录已被保护或无法确认原会话，不展示文字或元数据。")
                .foregroundStyle(.secondary).navigationTitle("通话记录")
        }
    }
}
#endif
