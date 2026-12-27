import Foundation
import CryptoKit

/// Schema mirrors authenticated server ingest; no arbitrary string-valued logs,
/// user content, actual URL, credentials, health or audio data.
struct NexusDiagnosticEvent: Codable {
    let id: String
    let service = "ios"
    let feature: String
    let event: String
    let level: String
    let trace: String?
    let code: Int?
    let duration_ms: Int?

    init(feature:String,event:String,level:String="info",trace:String?=nil,code:Int?=nil,duration:Int?=nil) {
        self.id=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
        self.feature=feature; self.event=event; self.level=level; self.trace=trace
        self.code=code; self.duration_ms=duration.map { min(max($0,0),86_400_000) }
    }
}

func nexusDiagnosticsFeature(_ path:String)->String {
    let parts=path.split(separator:"?",maxSplits:1).first?.split(separator:"/").map(String.init) ?? []
    guard parts.first == "api", parts.count > 1 else {return "web"}
    switch parts[1] {
    case "login","logout","me","security": return "auth"
    case "voice","speech": return "voice"
    case "tasks","activity": return "tasks"
    case "projects","project-images","project-gifs":return "projects"
    case "devices":return "device"
    case "ops","aiops","attention","notifications":return "ops"
    case "agents","dot","quick":return "chat"
    case "providers","skills","connectors","memory","knowledge","health","search","documents":return parts[1]
    case "nexus":
        guard parts.count>2 else{return "other"}
        if ["speech","tts"].contains(parts[2]) {return "voice"}
        if ["schedules","schedule-inventory"].contains(parts[2]) {return "tasks"}
        return ["providers","skills","connectors","memory","knowledge","health","search","documents","config"].contains(parts[2]) ? parts[2] : "other"
    default:return "other"
    }
}

actor NexusRemoteDiagnostics {
    static let shared=NexusRemoteDiagnostics()
    private struct Batch:Encodable {let events:[NexusDiagnosticEvent]}
    private struct Receipt:Decodable {let ok:Bool;let accepted:[String]}
    private struct Scope {
        let key:String
        let url:URL
        let cookie:String
        let csrf:String
    }
    private var scope:Scope?
    private var queue:[NexusDiagnosticEvent]=[]
    private var flushing=false
    private var retry:Task<Void,Never>?
    private var generation=UUID()
    private let limit=500

    private func key(_ url:URL,_ cookie:String)->String {
        SHA256.hash(data:Data((url.absoluteString+"\u{0}"+cookie).utf8)).map{String(format:"%02x",$0)}.joined()
    }
    private func fileURL(_ key:String)->URL? {
        guard let dir=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first else{return nil}
        return dir.appendingPathComponent("nexus-diagnostics-"+key+".json")
    }
    private func persist() {
        guard let key=scope?.key,let url=fileURL(key),let data=try? JSONEncoder().encode(queue) else{return}
        #if os(iOS)
        try? data.write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to:url,options:.atomic)
        #endif
    }
    private func select(_ next:Scope) {
        if scope?.key == next.key {scope=next;return}
        generation=UUID();retry?.cancel();retry=nil;flushing=false
        if let old=scope,let file=fileURL(old.key){try? FileManager.default.removeItem(at:file)}
        scope=next
        if let file=fileURL(next.key),let data=try? Data(contentsOf:file),data.count<300_000,
           let saved=try? JSONDecoder().decode([NexusDiagnosticEvent].self,from:data) {
            queue=Array(saved.suffix(limit))
        } else {queue=[]}
    }
    func record(_ value:NexusDiagnosticEvent,using client:APIClient) {
        guard client.baseURL.scheme == "https",let cookie=client.cookie,!cookie.isEmpty,let csrf=client.csrf,!csrf.isEmpty else{return}
        let next=Scope(key:key(client.baseURL,cookie),url:client.url("api/diagnostics/events"),cookie:cookie,csrf:csrf)
        select(next)
        queue.append(value); queue=Array(queue.suffix(limit));persist()
        if retry == nil && !flushing {schedule(delay:1)}
    }
    func clearSession() {
        generation=UUID();retry?.cancel();retry=nil;flushing=false
        if let scope,let file=fileURL(scope.key){try? FileManager.default.removeItem(at:file)}
        scope=nil;queue=[]
    }
    private func schedule(delay:UInt64) {
        let current=generation
        retry=Task {
            try? await Task.sleep(nanoseconds:delay*1_000_000_000)
            guard !Task.isCancelled else{return}
            await self.flush(generation:current)
        }
    }
    private func flush(generation current:UUID) async {
        guard generation==current else{return}
        retry=nil
        guard !flushing,let scope,!queue.isEmpty else{return}
        flushing=true
        let batch=Array(queue.prefix(100))
        var request=URLRequest(url:scope.url)
        request.httpMethod="POST"
        request.timeoutInterval=12
        request.setValue(scope.cookie,forHTTPHeaderField:"Cookie")
        request.setValue(scope.csrf,forHTTPHeaderField:"X-Nexus-CSRF")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody=try? JSONEncoder().encode(Batch(events:batch))
        var success=false;var unauthorized=false
        do {
            let (data,response)=try await APIClient.plainSession.data(for:request)
            if let response=response as? HTTPURLResponse {
                unauthorized=response.statusCode==401 || response.statusCode==403
                if response.statusCode==200,let receipt=try? JSONDecoder().decode(Receipt.self,from:data),receipt.ok {
                    let ids=Set(batch.map(\.id));let accepted=Set(receipt.accepted).intersection(ids)
                    if generation==current {
                        queue.removeAll { accepted.contains($0.id) };persist()
                    }
                    success=accepted.count==batch.count
                }
            }
        }catch{}
        guard generation==current else{return}
        flushing=false
        if unauthorized {
            // No retry against a revoked login. Delete prior scope's buffer.
            if let file=fileURL(scope.key) {try? FileManager.default.removeItem(at:file)}
            queue=[];self.scope=nil;generation=UUID();return
        }
        if !queue.isEmpty {schedule(delay:success ? 1 : 30)}
    }
}

#if canImport(SwiftUI)
import SwiftUI
struct NexusDiagnosticsView:View {
    @ObservedObject var model:AppModel
    @State private var rows:[Entry]=[]
    @State private var cursor=0
    @State private var failure:String?
    @State private var unlock=false
    @State private var reading = false
    private struct Entry:Decodable,Identifiable {
        let seq:Int
        let id:String
        let service:String
        let feature:String
        let event:String
        let level:String
        let trace:String?
        let code:Int?
        let duration_ms:Int?
        let received_at:Int
    }
    private struct Response:Decodable {let events:[Entry];let cursor:Int}
    private var orderedRows: [Entry] { Array(rows.reversed()) }

    var body: some View {
        diagnosticList
            .navigationTitle("远程诊断")
            .sheet(isPresented: $unlock) { unlockSheet }
            .task { await poll() }
            .onChange(of: model.cookie) { _ in clearRows() }
            .onChange(of: model.serverURL) { _ in clearRows() }
            .onChange(of: model.locked) { locked in
                if locked { clearRows() }
            }
    }

    private var diagnosticList: some View {
        List {
            diagnosticHeader
            ForEach(orderedRows) { entry in
                DiagnosticRow(entry: entry)
            }
        }
    }

    private var diagnosticHeader: some View {
        Section {
            Text("诊断只记录功能、状态、耗时和关联编号，不含聊天正文、健康记录、密钥或音频。")
                .font(.caption)
                .foregroundStyle(Color.secondary)
            if let failure {
                Text(failure).foregroundStyle(Color.nexusWarning)
            }
            if model.elevatedRemaining <= 0 {
                Button("解锁诊断") { unlock = true }
            } else {
                Button("刷新日志") {
                    Task { await read() }
                }
            }
        }
    }

    private var unlockSheet: some View {
        UnlockSheet(model: model) {
            Task { await read() }
        }
    }

    private struct DiagnosticRow: View {
        let entry: Entry

        private var title: String { entry.service + " · " + entry.feature }

        private var summary: String {
            var parts: [String] = [entry.event]
            if let code = entry.code { parts.append(String(code)) }
            if let duration = entry.duration_ms { parts.append(String(duration) + "ms") }
            return parts.joined(separator: " · ")
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Text(entry.level).font(.caption)
                }
                Text(summary).font(.caption)
                DisclosureGroup("关联详情") {
                    Text(entry.trace ?? "无关联编号")
                        .font(.caption2)
                        .textSelection(.enabled)
                    Text(nexusClock(entry.received_at)).font(.caption2)
                }
            }
        }
    }

    @MainActor private func clearRows() {
        rows = []
        cursor = 0
        failure = nil
    }

    @MainActor private func poll() async {
        while !Task.isCancelled {
            if model.elevatedRemaining <= 0 || model.locked || !model.authenticated {
                clearRows()
            } else {
                await read()
            }
            do {
                try await Task.sleep(nanoseconds: 5_000_000_000)
            } catch {
                return
            }
        }
    }

    @MainActor private func read() async {
        guard model.authenticated, !model.locked, model.elevatedRemaining > 0, !reading else { return }
        reading = true
        defer { reading = false }
        let login=model.cookie,server=model.serverURL
        do {
            let reply:Response=try await model.client.decode(Response.self,path:"api/diagnostics/events?after=\(cursor)&limit=100")
            guard login == model.cookie, server == model.serverURL, model.authenticated,
                  !model.locked, model.elevatedRemaining > 0 else { return }
            rows=Array((rows+reply.events).suffix(300));cursor=reply.cursor;failure=nil
        } catch {
            guard login == model.cookie, server == model.serverURL, model.authenticated,
                  !model.locked, model.elevatedRemaining > 0 else { return }
            failure = "暂时无法读取远程诊断"
        }
    }
}
#endif
