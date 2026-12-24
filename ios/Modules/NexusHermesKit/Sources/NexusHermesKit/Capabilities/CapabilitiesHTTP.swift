import Foundation

/// Capabilities / Automations 共用的 HTTP 小工具；不修改共享 `HTTPClient`。
enum CapabilitiesHTTP {
    /// `HTTPClient.makeURL` 使用 `URLComponents.path`，会自行对路径中的空格/保留字符编码；
    /// 这里不能预先编码 `%`，否则会被二次编码（`%20` → `%2520`）。
    /// 含 `/` 的名称由服务端 `{name:path}` 路由接收。
    static func pathComponent(_ value: String) -> String {
        value
    }

    static func query(profile: String?, extra: [String: String] = [:]) -> [String: String] {
        var result = extra
        if let profile, !profile.isEmpty { result["profile"] = profile }
        return result
    }

    static func jsonValue(
        _ http: HTTPClient,
        path: String,
        method: String = "GET",
        query: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> JSONValue {
        let response = try await http.send(
            path: path, method: method, query: query, body: body, timeout: timeout
        )
        guard let value = JSONValue(data: response.body) else {
            throw NexusHermesError.decoding("response is not valid JSON (HTTP \(response.statusCode))")
        }
        return value
    }

    static func postEmpty(
        _ http: HTTPClient,
        path: String,
        query: [String: String] = [:]
    ) async throws -> JSONValue {
        try await jsonValue(http, path: path, method: "POST", query: query, body: nil)
    }

    static func deleteJSON(
        _ http: HTTPClient,
        path: String,
        query: [String: String] = [:],
        body: Data? = nil
    ) async throws -> JSONValue {
        try await jsonValue(http, path: path, method: "DELETE", query: query, body: body)
    }


    static func postJSON<T: Decodable, Body: Encodable>(
        _ http: HTTPClient,
        _ type: T.Type,
        path: String,
        body: Body,
        query: [String: String] = [:],
        auth: HTTPAuth? = nil
    ) async throws -> T {
        try await http.json(
            type, path: path, method: "POST", query: query,
            body: try http.encodeJSON(body), auth: auth
        )
    }

    static func putJSON<T: Decodable, Body: Encodable>(
        _ http: HTTPClient,
        _ type: T.Type,
        path: String,
        body: Body,
        query: [String: String] = [:],
        auth: HTTPAuth? = nil
    ) async throws -> T {
        try await http.json(
            type, path: path, method: "PUT", query: query,
            body: try http.encodeJSON(body), auth: auth
        )
    }

    static func sendRaw(
        _ http: HTTPClient,
        path: String,
        method: String = "GET",
        query: [String: String] = [:],
        body: Data? = nil
    ) async throws -> HTTPResponse {
        try await http.send(path: path, method: method, query: query, body: body)
    }
}
