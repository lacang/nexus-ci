import Foundation

/// newline-delimited JSON-RPC 分帧器。
///
/// 处理 WebSocket 帧与 JSON-RPC 行不对齐的情况：一帧多行、一行跨多帧、CRLF、
/// 空行、以及大帧（不设任意上限）。以 UTF-8 字节流缓存，避免跨帧多字节字符被切断。
public struct LineFramer: Sendable {
    private var buffer = Data()

    public init() {}

    /// 追加文本块，返回本次完整产出的行（不含行尾换行）。
    public mutating func append(_ chunk: String) -> [String] {
        append(data: Data(chunk.utf8))
    }

    /// 追加原始字节块，返回本次完整产出的行。
    public mutating func append(data: Data) -> [String] {
        buffer.append(data)
        var lines: [String] = []
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            var lineData = buffer.subdata(in: buffer.startIndex..<newlineIndex)
            if lineData.last == 0x0D {
                lineData.removeLast()
            }
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            if let line = String(data: lineData, encoding: .utf8), !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append(line)
            }
        }
        return lines
    }

    /// WebSocket 帧入口：实测 Hermes WS 服务端每个 text frame 是完整 JSON 但不一定带换行；
    /// 同时兼容 newline-delimited 多行/跨帧。若缓冲区是完整 JSON 则立即产出。
    public mutating func appendFrame(_ text: String) -> [String] {
        appendFrame(data: Data(text.utf8))
    }

    public mutating func appendFrame(data: Data) -> [String] {
        var lines = append(data: data)
        if let complete = flushIfCompleteJSON() {
            lines.append(complete)
        }
        return lines
    }

    private mutating func flushIfCompleteJSON() -> String? {
        guard !buffer.isEmpty, let text = String(data: buffer, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, JSONValue(jsonString: trimmed) != nil else { return nil }
        buffer.removeAll(keepingCapacity: false)
        return trimmed
    }

    /// 连接结束/流结束时提取剩余未换行的尾行。若缓冲区为空或仅空白返回 nil。
    public mutating func finish() -> String? {
        defer { buffer.removeAll(keepingCapacity: false) }
        guard !buffer.isEmpty else { return nil }
        var lineData = buffer
        if lineData.last == 0x0D {
            lineData.removeLast()
        }
        guard let line = String(data: lineData, encoding: .utf8),
              !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return line
    }

    /// 当前未完成的缓冲字节数（测试/诊断用）。
    public var bufferedByteCount: Int { buffer.count }
}
