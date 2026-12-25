import Foundation

// MARK: - Bridge errors / protocol

public struct DSHBridgeError: Error, Equatable, Sendable {
    public let code: String
    public let message: String
    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

public struct DSHBridgeRequest {
    public let requestId: String
    public let action: String
    public let input: [String: Any]
    public init(requestId: String, action: String, input: [String: Any]) {
        self.requestId = requestId
        self.action = action
        self.input = input
    }
}

public enum DSHBridgeParseResult {
    case request(DSHBridgeRequest)
    case event(name: String, requestId: String?, action: String?)
    case invalid(DSHBridgeError)
}

/// dsh-mobile-nexus v0.1.0 原生桥契约的纯逻辑部分；可在 Linux/macOS 单测。
public enum DSHBridge {
    public static let handlerName = "nexusDsh"
    public static let legacyHandlerName = "dshNative"
    public static let nativeCapabilities: [String] = ["files.save"]
    public static let viewportWidth = 1280
    public static let userAgentSuffix = "NexusDSH/1"
    public static let maxMessageBytes = 2 * 1024 * 1024
    public static let maxPendingRequests = 32
    public static let maxSaveBytes = 160 * 1024 * 1024
    public static let maxChunkBytes = 256 * 1024
    public static let maxActiveSaves = 4
    public static let maxRequestIdLength = 128
    public static let maxActionLength = 128

    public static var preludeScript: String {
        let list = nativeCapabilities.map { "\"\($0)\"" }.joined(separator: ",")
        return "window.__NEXUS_DSH_NATIVE_CAPABILITIES__ = [\(list)]; window.__NEXUS_DSH_VIEWPORT__ = \(viewportWidth);"
    }

    public static func userAgent(base: String) -> String {
        base + " " + userAgentSuffix
    }

    /// 与插件 client.js 的 UA 门禁一致：大小写敏感，前后必须是非 ASCII 字母或边界。
    public static func userAgentHasToken(_ ua: String) -> Bool {
        let token = "NexusDSH"
        var searchRange = ua.startIndex..<ua.endIndex
        while let range = ua.range(of: token, range: searchRange) {
            let before = range.lowerBound > ua.startIndex ? ua[ua.index(before: range.lowerBound)] : nil
            let after = range.upperBound < ua.endIndex ? ua[range.upperBound] : nil
            func boundary(_ c: Character?) -> Bool {
                guard let c else { return true }
                return !(c.isASCII && c.isLetter)
            }
            if boundary(before) && boundary(after) { return true }
            searchRange = range.upperBound..<ua.endIndex
        }
        return false
    }

    public static func messageByteSize(_ body: Any) -> Int {
        if let data = try? JSONSerialization.data(withJSONObject: body, options: [.fragmentsAllowed]) {
            return data.count
        }
        return Int.max
    }

    public static func parse(_ body: Any) -> DSHBridgeParseResult {
        guard let dict = body as? [String: Any] else {
            return .invalid(DSHBridgeError("bad_message", "消息体必须是对象"))
        }
        let version = (dict["version"] as? NSNumber)?.intValue
        guard version == 1 else {
            return .invalid(DSHBridgeError("bad_message", "version 必须为 1"))
        }
        if let event = dict["event"] as? String, !event.isEmpty {
            let requestId = dict["requestId"] as? String
            let action = dict["action"] as? String
            return .event(name: event, requestId: requestId, action: action)
        }
        guard let requestId = dict["requestId"] as? String,
              !requestId.isEmpty, requestId.count <= maxRequestIdLength else {
            return .invalid(DSHBridgeError("bad_message", "缺少或非法 requestId"))
        }
        guard let action = dict["action"] as? String,
              !action.isEmpty, action.count <= maxActionLength else {
            return .invalid(DSHBridgeError("bad_message", "缺少或非法 action"))
        }
        var input: [String: Any] = [:]
        if let raw = dict["input"], !(raw is NSNull) {
            guard let dictInput = raw as? [String: Any] else {
                return .invalid(DSHBridgeError("bad_message", "input 必须是对象"))
            }
            input = dictInput
        }
        return .request(DSHBridgeRequest(requestId: requestId, action: action, input: input))
    }

    public static func encodeReplyJSON(
        requestId: String,
        ok: Bool,
        value: Any? = nil,
        code: String? = nil,
        message: String? = nil
    ) -> String? {
        var payload: [String: Any] = ["version": 1, "requestId": requestId, "ok": ok]
        if ok {
            if let value { payload["value"] = value }
        } else {
            payload["code"] = code ?? "failed"
            payload["message"] = message ?? "native request failed"
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func receiveScript(
        requestId: String,
        ok: Bool,
        value: Any? = nil,
        code: String? = nil,
        message: String? = nil
    ) -> String? {
        guard let json = encodeReplyJSON(requestId: requestId, ok: ok, value: value, code: code, message: message),
              let quoted = jsStringLiteral(json) else { return nil }
        return "window.__nexusDshReceive && window.__nexusDshReceive(\(quoted));"
    }

    public static func jsStringLiteral(_ value: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              let array = String(data: data, encoding: .utf8),
              array.count >= 2 else { return nil }
        let inner = String(array.dropFirst().dropLast())
        return "\"" + inner
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029") + "\""
    }

    public static func eventScript(_ payload: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
              let json = String(data: data, encoding: .utf8),
              let quoted = jsStringLiteral(json) else { return nil }
        return "window.__nexusDshReceive && window.__nexusDshReceive(\(quoted));"
    }
}

// MARK: - Input parsing

public struct DSHSaveBeginInput: Equatable, Sendable {
    public let name: String
    public let mime: String
    public let bytes: Int
}

public struct DSHSaveAppendInput: Equatable, Sendable {
    public let id: String
    public let offset: Int
    public let data: Data
}

public enum DSHBridgeInput {
    public static func saveBegin(_ input: [String: Any]) -> Result<DSHSaveBeginInput, DSHBridgeError> {
        let rawName = input["name"] as? String
        let rawMime = input["mime"] as? String
        guard let number = input["bytes"] as? NSNumber else {
            return .failure(DSHBridgeError("bad_message", "bytes 必须是整数"))
        }
        let double = number.doubleValue
        guard double.isFinite, double >= 0, double == floor(double) else {
            return .failure(DSHBridgeError("bad_message", "bytes 必须是非负整数"))
        }
        guard double <= Double(DSHBridge.maxSaveBytes) else {
            return .failure(DSHBridgeError("too_large", "文件超过 160 MiB 上限"))
        }
        return .success(DSHSaveBeginInput(
            name: DSHSanitize.filename(rawName, fallback: "download"),
            mime: DSHSanitize.mime(rawMime),
            bytes: Int(double)
        ))
    }

    public static func saveAppend(_ input: [String: Any]) -> Result<DSHSaveAppendInput, DSHBridgeError> {
        guard let id = input["id"] as? String, !id.isEmpty, id.count <= 128 else {
            return .failure(DSHBridgeError("bad_message", "缺少或非法 id"))
        }
        guard let number = input["offset"] as? NSNumber else {
            return .failure(DSHBridgeError("bad_message", "offset 必须是整数"))
        }
        let offsetDouble = number.doubleValue
        guard offsetDouble.isFinite, offsetDouble >= 0, offsetDouble == floor(offsetDouble),
              offsetDouble <= Double(DSHBridge.maxSaveBytes) else {
            return .failure(DSHBridgeError("invalid_offset", "offset 非法"))
        }
        guard let base64 = input["data"] as? String, !base64.isEmpty else {
            return .failure(DSHBridgeError("invalid_base64", "data 必须是非空 base64"))
        }
        guard base64.count <= ((DSHBridge.maxChunkBytes + 2) / 3) * 4 + 4,
              let data = Data(base64Encoded: base64), !data.isEmpty,
              data.count <= DSHBridge.maxChunkBytes else {
            return .failure(DSHBridgeError("invalid_base64", "data 分片非法或过大"))
        }
        return .success(DSHSaveAppendInput(id: id, offset: Int(offsetDouble), data: data))
    }

    public static func saveID(_ input: [String: Any]) -> Result<String, DSHBridgeError> {
        guard let id = input["id"] as? String, !id.isEmpty, id.count <= 128 else {
            return .failure(DSHBridgeError("bad_message", "缺少或非法 id"))
        }
        return .success(id)
    }
}

// MARK: - files.save manager (pure Foundation, temp dir injectable)

public final class DSHSaveManager {
    private final class Session {
        let id: String
        let name: String
        let mime: String
        let expected: Int
        var received: Int
        let dir: URL
        let fileURL: URL
        let handle: FileHandle

        init(id: String, name: String, mime: String, expected: Int, received: Int, dir: URL, fileURL: URL, handle: FileHandle) {
            self.id = id
            self.name = name
            self.mime = mime
            self.expected = expected
            self.received = received
            self.dir = dir
            self.fileURL = fileURL
            self.handle = handle
        }
    }

    private let root: URL
    private var sessions: [String: Session] = [:]

    public init(rootDirectory: URL? = nil) {
        self.root = rootDirectory ?? FileManager.default.temporaryDirectory.appendingPathComponent("nexus-dsh", isDirectory: true)
    }

    public var activeCount: Int { sessions.count }

    public func begin(name: String, mime: String, bytes: Int) -> Result<String, DSHBridgeError> {
        guard bytes >= 0, bytes <= DSHBridge.maxSaveBytes else {
            return .failure(DSHBridgeError("too_large", "文件超过 160 MiB 上限"))
        }
        guard sessions.count < DSHBridge.maxActiveSaves else {
            return .failure(DSHBridgeError("busy", "保存任务过多"))
        }
        let id = "save-\(UUID().uuidString)"
        let dir = root.appendingPathComponent("saves", isDirectory: true).appendingPathComponent(id, isDirectory: true)
        let fileURL = dir.appendingPathComponent("payload.tmp")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: fileURL)
            sessions[id] = Session(id: id, name: DSHSanitize.filename(name, fallback: "download"), mime: DSHSanitize.mime(mime), expected: bytes, received: 0, dir: dir, fileURL: fileURL, handle: handle)
            return .success(id)
        } catch {
            try? FileManager.default.removeItem(at: dir)
            return .failure(DSHBridgeError("write_failed", "无法创建临时文件"))
        }
    }

    public func append(id: String, offset: Int, data: Data) -> Result<Int, DSHBridgeError> {
        guard let session = sessions[id] else {
            return .failure(DSHBridgeError("unknown_save", "保存任务不存在"))
        }
        guard offset == session.received else {
            return .failure(DSHBridgeError("invalid_offset", "offset 与已收字节不一致"))
        }
        guard !data.isEmpty, data.count <= DSHBridge.maxChunkBytes else {
            return .failure(DSHBridgeError("invalid_base64", "分片为空或超过 256 KiB"))
        }
        guard session.received + data.count <= session.expected, session.received + data.count <= DSHBridge.maxSaveBytes else {
            return .failure(DSHBridgeError("too_large", "写入超过声明大小"))
        }
        do {
            try session.handle.seekToEnd()
            try session.handle.write(contentsOf: data)
            session.received += data.count
            return .success(session.received)
        } catch {
            cancel(id: id)
            return .failure(DSHBridgeError("write_failed", "写入临时文件失败"))
        }
    }

    public func finish(id: String) -> Result<URL, DSHBridgeError> {
        guard let session = sessions[id] else {
            return .failure(DSHBridgeError("unknown_save", "保存任务不存在"))
        }
        guard session.received == session.expected else {
            return .failure(DSHBridgeError("incomplete", "已收字节与声明大小不一致"))
        }
        do {
            try session.handle.close()
        } catch {
            try? session.handle.close()
        }
        let exportDir = root.appendingPathComponent("export", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
            let dest = try uniqueExportURL(name: session.name, in: exportDir)
            try FileManager.default.moveItem(at: session.fileURL, to: dest)
            try? FileManager.default.removeItem(at: session.dir)
            sessions[id] = nil
            return .success(dest)
        } catch {
            cancel(id: id)
            return .failure(DSHBridgeError("write_failed", "无法落盘导出文件"))
        }
    }

    /// 取消并删除临时目录；幂等（未知 id 也成功）。
    public func cancel(id: String) {
        guard let session = sessions[id] else { return }
        try? session.handle.close()
        try? FileManager.default.removeItem(at: session.dir)
        sessions[id] = nil
    }

    public func removeExport(at url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    public func cleanupAll() {
        for id in Array(sessions.keys) { cancel(id: id) }
    }

    private func uniqueExportURL(name: String, in dir: URL) throws -> URL {
        let safe = DSHSanitize.filename(name, fallback: "download")
        let base = (safe as NSString).deletingPathExtension
        let ext = (safe as NSString).pathExtension
        var candidate = dir.appendingPathComponent(safe)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = dir.appendingPathComponent(next)
            index += 1
        }
        return candidate
    }
}

// MARK: - Plugin metadata (same-origin fetch result)

public struct DSHPluginMetadata: Equatable, Sendable {
    public let pluginVersion: String?
    public let instanceID: String?
    public let displayName: String?
    public let remoteProvider: String?
    public let messageHandler: String?

    public init(pluginVersion: String?, instanceID: String?, displayName: String?, remoteProvider: String?, messageHandler: String?) {
        self.pluginVersion = pluginVersion
        self.instanceID = instanceID
        self.displayName = displayName
        self.remoteProvider = remoteProvider
        self.messageHandler = messageHandler
    }

    public static func parse(capabilities: Any?, instance: Any?) -> DSHPluginMetadata? {
        let cap = capabilities as? [String: Any]
        let inst = instance as? [String: Any]
        guard cap != nil || inst != nil else { return nil }
        let bridge = cap?["bridge"] as? [String: Any]
        let remote = inst?["remote"] as? [String: Any]
        return DSHPluginMetadata(
            pluginVersion: (inst?["pluginVersion"] as? String) ?? (cap?["pluginVersion"] as? String),
            instanceID: inst?["instanceId"] as? String,
            displayName: inst?["displayName"] as? String,
            remoteProvider: remote?["provider"] as? String,
            messageHandler: bridge?["messageHandler"] as? String
        )
    }
}
