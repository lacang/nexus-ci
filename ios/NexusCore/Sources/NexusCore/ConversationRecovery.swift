import Foundation

// The server history, not transport status, is the authoritative answer.
func decodeChatEvent(_ data: Data, event: String?) -> StreamEvent? {
    if let decoded = try? JSONDecoder().decode(StreamEvent.self, from: data) { return decoded }
    guard let event, ["delta", "done", "status", "error", "tool", "deliverable"].contains(event),
          var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
    object["type"] = event
    guard let normalized = try? JSONSerialization.data(withJSONObject: object) else { return nil }
    return try? JSONDecoder().decode(StreamEvent.self, from: normalized)
}

extension MessageRow {
    var presentedMessage: ChatMessage? {
        guard let role, role == "user" || role == "assistant" else { return nil }
        guard role == "user" || !(text ?? "").isEmpty else { return nil }
        // scoped_id is a server hash of agent, session and native message ID. No unstable
        // timestamp/text fingerprint and no merging two distinct identical utterances.
        let raw = scoped_id.flatMap { v -> String? in
            guard v.hasPrefix("m_"),v.utf8.count==66,v.dropFirst(2).utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
            return String(v.dropFirst(2).prefix(32))
        }
        let id = raw.flatMap { h -> UUID? in
            let c = Array(h);return UUID(uuidString:[String(c[0..<8]),String(c[8..<12]),String(c[12..<16]),String(c[16..<20]),String(c[20..<32])].joined(separator:"-"))
        } ?? UUID()
        var m = ChatMessage(id:id,role:role,text:text ?? "",ts:ts ?? 0,attachments:attachments ?? [])
        m.unavailableImage = unavailable_image == true
        if let requestID = request_id, !requestID.isEmpty {
            m.delivery = NexusDeliveryEvidence(requestID:requestID, initiated:role == "user", accepted:role == "user", consumed:role == "assistant")
        }
        return m
    }
}
func nexusStreamTransportError(_ error: Error) -> String {
    if let network = error as? URLError {
        switch network.code {
        case .timedOut: return "回复等待超时。请刷新会话核对，不会重复发送。"
        case .networkConnectionLost,.notConnectedToInternet,.cannotConnectToHost,.cannotFindHost,.dnsLookupFailed:
            return "连接中断，尚未确认回复。请刷新会话核对，不会重复发送。"
        default: return "连接未完成。请刷新会话核对，不会重复发送。"
        }
    }
    return (error as? APIError)?.errorDescription ?? "未能确认回复，请刷新会话核对。"
}

func recoveredHistory(_ rows: [MessageRow], sent: String, baseline: Int, requestID:String? = nil) -> [ChatMessage]? {
    let visible=rows.filter { $0.presentedMessage != nil }
    let messages = visible.compactMap { $0.presentedMessage }
    if let requestID {
        // An equivalent prompt in another tab is not a receipt. If the upstream does
        // not echo a turn ID, manually refreshing history is safe; retrying POST is not.
        guard let i=visible.lastIndex(where:{ $0.role=="user" }), i >= baseline,
              visible[i].request_id==requestID,
              visible.dropFirst(i+1).contains(where:{ $0.role=="assistant" && !($0.text ?? "").isEmpty && $0.request_id==requestID }) else{return nil}
        return messages
    }
    guard let index = messages.lastIndex(where: { $0.role == "user" }),
          index >= baseline, messages[index].text.trimmingCharacters(in: .whitespacesAndNewlines) == sent.trimmingCharacters(in: .whitespacesAndNewlines),
          messages.dropFirst(index + 1).contains(where: { $0.role == "assistant" && !$0.text.isEmpty }) else { return nil }
    return messages
}

extension AppModel {
    func historyLoginMatches(_ bound:APIClient) -> Bool {
        authenticated && !locked && bound.cookie?.isEmpty == false && client.cookie==bound.cookie && client.baseURL==bound.baseURL
    }
    func recoverReply(agent: String, sid: String, sent: String, baseline: Int, requestID:String? = nil, stillCurrent: () -> Bool) async -> [ChatMessage]? {
        let encoded = sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid
        let bound=client
        for attempt in 0..<3 {
            guard historyLoginMatches(bound), !Task.isCancelled, stillCurrent() else { return nil }
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000) }
            guard historyLoginMatches(bound), !Task.isCancelled, stillCurrent() else { return nil }
            do {
                let (bytes,_) = try await bound.raw("api/agents/\(agent)/sessions/\(encoded)/messages",timeout:4)
                let result = try JSONDecoder().decode(MessagesResponse.self,from:bytes)
                if historyLoginMatches(bound),result.agent==agent,result.session_id==sid,stillCurrent(), let history = recoveredHistory(result.messages ?? [], sent: sent, baseline: baseline,requestID:requestID) { return history }
            } catch let e as APIError {
                if e.statusCode == 401 { if historyLoginMatches(bound){handleUnauthorized()};return nil }
            } catch {}
        }
        return nil
    }
}

// Preserve the empty line separating SSE events even when AsyncBytes.lines collapses it.
struct EventBytes {
    private var buffer = Data()
    private var parser = SSEParser()
    private var seenCR = false
    mutating func feed(_ byte:UInt8) throws -> SSEFrame? {
        if byte == 10 && seenCR { seenCR = false; return nil }
        seenCR = byte == 13
        if byte != 10 && byte != 13 {
            guard buffer.count < 8_388_608 else { throw URLError(.dataLengthExceedsMaximum) }
            buffer.append(byte)
            return nil
        }
        let line = String(decoding:buffer,as:UTF8.self)
        buffer.removeAll(keepingCapacity:true)
        return parser.feed(line:line)
    }
    mutating func finish() -> SSEFrame? {
        if !buffer.isEmpty { _ = parser.feed(line:String(decoding:buffer,as:UTF8.self)) }
        return parser.feed(line:"")
    }
}
