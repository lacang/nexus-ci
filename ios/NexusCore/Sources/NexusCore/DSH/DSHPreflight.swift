#if os(iOS)
import Foundation

struct DSHDiscoveryInfo: Codable, Equatable {
    let deviceName: String?
    let origin: String?
    let port: Int?
    let protocolVersion: Int?
    let instanceId: String?

    private enum CodingKeys: String, CodingKey {
        case deviceName, origin, port, instanceId
        case protocolVersion = "protocol"
    }
}

private struct DSHMetadataInfo: Codable {
    let version: Int?
    let pluginVersion: String?
    let discoveryProtocol: Int?
}

enum DSHPreflightError: LocalizedError {
    case unreachable(String)
    case notGateway
    case unsupported(String)
    case tls(String)

    var errorDescription: String? {
        switch self {
        case .unreachable(let detail):
            return "无法连接该地址：\(detail)。请确认电脑端 DSH 与 dsh-mobile 网关在线，且手机网络可达该地址。"
        case .notGateway:
            return "该地址不是 DSH Mobile 网关（/mobile-access/discovery 未返回有效信息）。请确认地址和端口，或改用电脑端「移动访问」生成的配对二维码/链接。"
        case .unsupported(let detail):
            return "网关协议版本不受支持（\(detail)）。请在电脑端升级 dsh-mobile 后重试。"
        case .tls(let detail):
            return "无法建立受信任的 HTTPS 连接：\(detail)。Nexus 不会跳过或绕过证书校验；请使用受信任的 HTTPS 入口，或安装并完全信任 CA 证书后重试。"
        }
    }
}

/// Preflight validation for a DSH Mobile gateway before adding an instance.
/// Uses an ephemeral URLSession with default TLS trust evaluation (never bypassed)
/// and checks the public, unauthenticated `/mobile-access/discovery` (and, when
/// available, `/mobile-access/metadata`) endpoints described by the A/B contract.
@MainActor
enum DSHPreflight {
    static func verify(origin: DSHOrigin) async throws -> DSHDiscoveryInfo {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        guard let discoveryURL = URL(string: "\(origin.serialized)/mobile-access/discovery") else {
            throw DSHPreflightError.notGateway
        }
        let discoveryData = try await fetchJSON(session: session, url: discoveryURL, allowNotFound: false)
        guard let info = try? JSONDecoder().decode(DSHDiscoveryInfo.self, from: discoveryData) else {
            throw DSHPreflightError.notGateway
        }
        guard let version = info.protocolVersion, version >= 1 else {
            throw DSHPreflightError.unsupported("discovery.protocol=\(info.protocolVersion.map(String.init) ?? "nil")")
        }
        if let rawOrigin = info.origin, !rawOrigin.isEmpty, let discovered = DSHOrigin(input: rawOrigin), discovered != origin {
            throw DSHPreflightError.notGateway
        }

        if let metadataURL = URL(string: "\(origin.serialized)/mobile-access/metadata"),
           let metadataData = try? await fetchJSON(session: session, url: metadataURL, allowNotFound: true),
           let metadata = try? JSONDecoder().decode(DSHMetadataInfo.self, from: metadataData),
           let metadataVersion = metadata.version, metadataVersion < 1 {
            throw DSHPreflightError.unsupported("metadata.version=\(metadataVersion)")
        }
        return info
    }

    private static func fetchJSON(session: URLSession, url: URL, allowNotFound: Bool) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && tlsCodes.contains(ns.code) {
                throw DSHPreflightError.tls(ns.localizedDescription)
            }
            throw DSHPreflightError.unreachable(ns.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw DSHPreflightError.notGateway }
        if allowNotFound && http.statusCode == 404 { return Data() }
        guard http.statusCode == 200 else { throw DSHPreflightError.notGateway }
        return data
    }

    private static let tlsCodes: Set<Int> = [
        NSURLErrorSecureConnectionFailed,
        NSURLErrorServerCertificateHasBadDate,
        NSURLErrorServerCertificateUntrusted,
        NSURLErrorServerCertificateHasUnknownRoot,
        NSURLErrorServerCertificateNotYetValid,
        NSURLErrorClientCertificateRejected,
        NSURLErrorClientCertificateRequired,
    ]
}
#endif
