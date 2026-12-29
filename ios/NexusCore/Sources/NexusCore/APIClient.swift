import Foundation
import Security
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - API 错误
public enum APIError: LocalizedError {
    case http(Int, String)
    case invalidResponse
    case decoding(String)
    case noCredential

    public var errorDescription: String? {
        switch self {
        case .http(let code, let msg): return msg.isEmpty ? "请求失败（\(code)）" : msg
        case .invalidResponse: return "服务端响应无效"
        case .decoding(let m): return "数据解析失败：\(m)"
        case .noCredential: return "尚未登录"
        }
    }
    public var statusCode: Int? { if case .http(let c, _) = self { return c }; return nil }
    public var isElevationRequired: Bool {
        if case .http(let code, let msg) = self {
            return code == 403 && (msg.contains("解锁") || msg.contains("elevation") || msg.contains("高风险"))
        }
        return false
    }
}

// MARK: - API 客户端
public struct APIClient {
    public var baseURL: URL
    public var cookie: String?
    public var csrf: String?

    public init(baseURL: URL, cookie: String? = nil, csrf: String? = nil) {
        self.baseURL = baseURL; self.cookie = cookie; self.csrf = csrf
    }

    public func url(_ path: String) -> URL {
        let base = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let p = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return URL(string: base + "/" + p) ?? baseURL
    }

    public func url(_ path: String, query: [String: String]) -> URL {
        guard var comps = URLComponents(url: url(path), resolvingAgainstBaseURL: false) else { return url(path) }
        comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return comps.url ?? url(path)
    }

    public func makeRequest(_ path: String, method: String = "GET", body: Data? = nil, lastEventID: String? = nil, timeout: TimeInterval = 30) -> URLRequest {
        var req = URLRequest(url: url(path))
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookie { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if method != "GET", let csrf { req.setValue(csrf, forHTTPHeaderField: "X-Nexus-CSRF") }
        if let lastEventID { req.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID") }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    public static let streamSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 3600
        cfg.timeoutIntervalForResource = 0
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        #if DEBUG && targetEnvironment(simulator)
        if NexusSimulatorFixtureProtocol.enabled { cfg.protocolClasses = [NexusSimulatorFixtureProtocol.self] }
        #endif
        return URLSession(configuration: cfg)
    }()

    public static let plainSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.timeoutIntervalForRequest = 20
        #if DEBUG && targetEnvironment(simulator)
        if NexusSimulatorFixtureProtocol.enabled { cfg.protocolClasses = [NexusSimulatorFixtureProtocol.self] }
        #endif
        return URLSession(configuration: cfg)
    }()

    public func raw(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 30) async throws -> (Data, HTTPURLResponse) {
        var req = makeRequest(path, method: method, body: body, timeout:timeout)
        let trace=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
        req.setValue(trace,forHTTPHeaderField:"X-Nexus-Trace")
        let started=ProcessInfo.processInfo.systemUptime
        let feature=nexusDiagnosticsFeature(path)
        let shouldRecord = !path.contains("api/diagnostics/") && feature != "auth"
        var code:Int?
        defer {
            if shouldRecord {
                let elapsed=Int(max(0,(ProcessInfo.processInfo.systemUptime-started)*1000))
                let severity=code.map {$0>=500 ? "error" : $0>=400 ? "warning" : "info"} ?? "error"
                let item=NexusDiagnosticEvent(feature:feature,event:"request",level:severity,trace:trace,code:code,duration:elapsed)
                Task { await NexusRemoteDiagnostics.shared.record(item,using:self) }
            }
        }
        do {
            let (data, resp) = try await APIClient.plainSession.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw APIError.invalidResponse }
            code=http.statusCode
            if http.statusCode >= 400 {
                let msg = APIClient.errorMessage(data, status: http.statusCode)
                throw APIError.http(http.statusCode, msg)
            }
            return (data, http)
        } catch let e as APIError { throw e }
    }

    public func decode<T: Decodable>(_ type: T.Type, path: String, method: String = "GET", body: Data? = nil) async throws -> T {
        let (data, _) = try await raw(path, method: method, body: body)
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch {
            if !path.contains("api/diagnostics/") {
                let item=NexusDiagnosticEvent(feature:nexusDiagnosticsFeature(path),event:"decode",level:"error")
                Task { await NexusRemoteDiagnostics.shared.record(item,using:self) }
            }
            throw APIError.decoding(String(describing: error))
        }
    }

    public static func errorMessage(_ data: Data, status: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let d = obj["detail"] as? String, !d.isEmpty { return d }
            if let e = obj["error"] as? String, !e.isEmpty {
                if e == "elevation_required" { return "需要先通过口令解锁敏感权限" }
                return e
            }
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.isEmpty ? "请求失败（\(status)）" : String(text.prefix(160))
    }

    public static func extractSessionCookie(_ response: HTTPURLResponse) -> String? {
        let candidates: [String] = [response.value(forHTTPHeaderField: "Set-Cookie") ?? ""] + response.allHeaderFields.compactMap { k, v in
            String(describing: k).lowercased() == "set-cookie" ? (v as? String) : nil
        }
        for sc in candidates {
            if let r = sc.range(of: "nexus_session=") {
                let rest = sc[r.lowerBound...]
                let end = rest.firstIndex(of: ";") ?? rest.endIndex
                return String(rest[..<end])
            }
        }
        return nil
    }

    /// 登录：返回 (cookie=nexus_session=...，csrf)。不自动保存，由 AppModel 写入 Keychain。
    public static func login(baseURL: URL, password: String) async throws -> (cookie: String, csrf: String, secure: Bool) {
        let client = APIClient(baseURL: baseURL)
        let body = try JSONSerialization.data(withJSONObject: ["password": password])
        let req = client.makeRequest("api/login", method: "POST", body: body)
        let (data, resp) = try await APIClient.plainSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode >= 400 { throw APIError.http(http.statusCode, APIClient.errorMessage(data, status: http.statusCode)) }
        let login = try JSONDecoder().decode(LoginResponse.self, from: data)
        guard let cookie = APIClient.extractSessionCookie(http), let csrf = login.csrf, !csrf.isEmpty else {
            throw APIError.invalidResponse
        }
        return (cookie, csrf, login.secure ?? false)
    }

    // MARK: 附件上传（multipart/form-data，复用 Cookie + CSRF）
    public func uploadAttachment(agent: String, sid: String, name: String, mimeType: String, data: Data) async throws -> AttachmentItem {
        let enc = { (v: String) -> String in v.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? v }
        let boundary = "----NexusBoundary\(UUID().uuidString)"
        let safeName = name.replacingOccurrences(of: "\"", with: "_")
            .replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let path = "api/agents/\(enc(agent))/sessions/\(enc(sid))/attachments"
        var req = URLRequest(url: url(path))
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let cookie { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if let csrf { req.setValue(csrf, forHTTPHeaderField: "X-Nexus-CSRF") }
        req.httpBody = body
        let (respData, resp) = try await APIClient.plainSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode >= 400 {
            throw APIError.http(http.statusCode, APIClient.errorMessage(respData, status: http.statusCode))
        }
        do {
            let decoded = try JSONDecoder().decode(AttachmentUploadResponse.self, from: respData)
            guard let item = decoded.attachment else { throw APIError.invalidResponse }
            return item
        } catch let e as APIError { throw e } catch { throw APIError.decoding(String(describing: error)) }
    }

    public func attachmentURL(agent: String, sid: String, attachmentId: String, inline: Bool = false) -> URL {
        let enc = { (v: String) -> String in v.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? v }
        let suffix = inline ? "?inline=1" : ""
        return url("api/agents/\(enc(agent))/sessions/\(enc(sid))/attachments/\(enc(attachmentId))/download\(suffix)")
    }

    public func logout() async {
        let req = makeRequest("api/logout", method: "POST", body: Data("{}".utf8))
        _ = try? await APIClient.plainSession.data(for: req)
    }
}

// MARK: - Keychain（凭据只存本机 Keychain，不存明文文件）
public enum KeychainStore {
    static let service = "com.tianshu.nexus"

    @discardableResult
    public static func save(_ value: String, key: String) -> Bool {
        delete(key: key)
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    public static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 外部跳转 / 剪贴板（跨平台）
public enum NexusPlatform {
    @MainActor
    public static func copy(_ text: String) {
        #if canImport(UIKit) && os(iOS)
        UIPasteboard.general.string = text
        Haptics.impact()
        NexusCopyToast.shared.present()
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    @MainActor
    public static func canOpenExternal(_ url: URL) -> Bool {
        #if canImport(UIKit) && os(iOS)
        return UIApplication.shared.canOpenURL(url)
        #else
        return false
        #endif
    }

    @MainActor
    public static func openExternal(_ url: URL) {
        #if canImport(UIKit) && os(iOS)
        UIApplication.shared.open(url)
        #elseif canImport(AppKit)
        NSWorkspace.shared.open(url)
        #endif
    }
}
