import Foundation

/// SSE 帧：`id:` / `event:` / `data:`（多行 data 以换行拼接）。
public struct SSEEvent: Sendable, Equatable {
    public var id: String?
    public var event: String?
    public var data: String

    public init(id: String? = nil, event: String? = nil, data: String) {
        self.id = id
        self.event = event
        self.data = data
    }
}

/// 行级 SSE 解析器；支持注释、空行派发、多行 data、CRLF。
public struct SSEParser: Sendable {
    private var id: String?
    private var event: String?
    private var dataLines: [String] = []

    public init() {}

    public mutating func feed(line: String) -> SSEEvent? {
        var raw = line
        if raw.hasSuffix("\r") { raw.removeLast() }
        if raw.isEmpty {
            return dispatch()
        }
        if raw.hasPrefix(":") { return nil }
        let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let field = String(parts[0])
        var value = parts.count > 1 ? String(parts[1]) : ""
        if value.hasPrefix(" ") { value.removeFirst() }
        switch field {
        case "id": id = value
        case "event": event = value
        case "data": dataLines.append(value)
        default: break
        }
        return nil
    }

    /// 流结束时若有未派发 data，补发一帧。
    public mutating func finish() -> SSEEvent? {
        dispatch()
    }

    private mutating func dispatch() -> SSEEvent? {
        guard !dataLines.isEmpty else {
            id = nil
            event = nil
            return nil
        }
        let frame = SSEEvent(id: id, event: event, data: dataLines.joined(separator: "\n"))
        id = nil
        event = nil
        dataLines = []
        return frame
    }
}
