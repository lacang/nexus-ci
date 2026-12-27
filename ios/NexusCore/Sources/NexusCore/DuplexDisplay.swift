import Foundation

/// Each packet is a complete snapshot of one speaker's current utterance.
/// No transcript is written to defaults, history or the clipboard.
struct DuplexDisplay: Equatable {
    private(set) var user = ""
    private(set) var assistant = ""
    private(set) var turn = -1
    private(set) var retired = -1
    private(set) var userTurn = -1
    private(set) var finalUserTurn = -1
    private(set) var finalUserText = ""
    mutating func interrupt() {
        retired = max(turn,retired)
        assistant = ""
    }
    private struct Frame: Decodable {
        let speaker: String
        let turn: Int
        let text: String
        let final: Bool?
    }
    mutating func apply(_ packet: String, blocked: Bool = false) {
        guard packet.utf8.count <= 8192,
              let value = try? JSONDecoder().decode(Frame.self,from:Data(packet.utf8)),
              value.turn >= 0, value.turn < 1_000_000 else { return }
        let line = String(value.text.trimmingCharacters(in:.whitespacesAndNewlines).suffix(360))
        switch value.speaker {
        case "user" where value.turn >= userTurn && value.turn > finalUserTurn:
            userTurn = value.turn; user = line
            if value.final == true, value.turn > finalUserTurn, !line.isEmpty {
                finalUserTurn=value.turn;finalUserText=line
            }
        case "assistant" where !blocked && value.turn >= turn && value.turn > retired:
            turn = value.turn; assistant = line
        default: break
        }
    }
}

enum DuplexProbe: Equatable {
    case checking, available, disabled, authentication, certificate, offline, unavailable
    var title: String {
        switch self {
        case .checking: return "检查语音服务…"
        case .available: return "服务器已配置"
        case .disabled: return "服务器尚未开启全双工"
        case .authentication: return "登录已失效或请求被拒绝"
        case .certificate: return "服务器证书校验失败"
        case .offline: return "网络连接不可用"
        case .unavailable: return "未连上服务器的语音接口"
        }
    }
    static func failure(_ code: Int, http: Int?) -> Self {
        switch code {
        case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateNotYetValid, NSURLErrorServerCertificateHasUnknownRoot:
            return .certificate
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost: return .offline
        default: return http == 401 || http == 403 ? .authentication : .unavailable
        }
    }
    static func address(_ base: URL, probe: Bool) -> URL? {
        guard var parts = URLComponents(url:base,resolvingAgainstBaseURL:false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        parts.scheme = "wss"
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        parts.path += probe ? "/api/voice/duplex/probe" : "/api/voice/duplex"
        return parts.url
    }
}
