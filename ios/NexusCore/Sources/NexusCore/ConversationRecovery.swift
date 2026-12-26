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

func recoveredHistory(_ rows: [MessageRow], sent: String, baseline: Int) -> [ChatMessage]? {
    let messages = rows.compactMap { row -> ChatMessage? in
        guard let role = row.role else { return nil }
        let text = row.text ?? ""
        guard !text.isEmpty || role == "user" else { return nil }
        return ChatMessage(role: role, text: text, ts: row.ts ?? 0)
    }
    guard let index = messages.lastIndex(where: { $0.role == "user" }),
          index >= baseline, messages[index].text.trimmingCharacters(in: .whitespacesAndNewlines) == sent.trimmingCharacters(in: .whitespacesAndNewlines),
          messages.dropFirst(index + 1).contains(where: { $0.role == "assistant" && !$0.text.isEmpty }) else { return nil }
    return messages
}

extension AppModel {
    func recoverReply(agent: String, sid: String, sent: String, baseline: Int, stillCurrent: () -> Bool) async -> [ChatMessage]? {
        let encoded = sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid
        for attempt in 0..<3 {
            guard !Task.isCancelled, stillCurrent() else { return nil }
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000) }
            guard !Task.isCancelled, stillCurrent() else { return nil }
            do {
                let (bytes,_) = try await client.raw("api/agents/\(agent)/sessions/\(encoded)/messages",timeout:4)
                let result = try JSONDecoder().decode(MessagesResponse.self,from:bytes)
                if stillCurrent(), let history = recoveredHistory(result.messages ?? [], sent: sent, baseline: baseline) { return history }
            } catch let e as APIError {
                if e.statusCode == 401 { handleUnauthorized(); return nil }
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
