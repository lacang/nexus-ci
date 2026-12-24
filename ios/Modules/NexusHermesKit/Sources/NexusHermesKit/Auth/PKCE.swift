import Foundation

// MARK: - SHA-256（纯 Swift，Linux/macOS 通用，用于 PKCE S256）

public enum SHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    public static func hash(_ data: Data) -> [UInt8] {
        var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        ]
        var message = [UInt8](data)
        let bitLength = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0x00) }
        for shift in stride(from: 56, through: 0, by: -8) {
            message.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
        }
        for chunkStart in stride(from: 0, to: message.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 64)
            for i in 0..<16 {
                let j = chunkStart + i * 4
                w[i] = (UInt32(message[j]) << 24)
                    | (UInt32(message[j + 1]) << 16)
                    | (UInt32(message[j + 2]) << 8)
                    | UInt32(message[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3]
            var e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj
                hh = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }
            h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d
            h[4] &+= e; h[5] &+= f; h[6] &+= g; h[7] &+= hh
        }
        var output: [UInt8] = []
        output.reserveCapacity(32)
        for value in h {
            output.append(UInt8((value >> 24) & 0xff))
            output.append(UInt8((value >> 16) & 0xff))
            output.append(UInt8((value >> 8) & 0xff))
            output.append(UInt8(value & 0xff))
        }
        return output
    }

    public static func hexString(_ data: Data) -> String {
        hash(data).map { String(format: "%02x", $0) }.joined()
    }

    private static func rotr(_ value: UInt32, _ amount: UInt32) -> UInt32 {
        (value >> amount) | (value << (32 - amount))
    }
}

// MARK: - PKCE

public struct PKCEPair: Sendable, Equatable {
    public let verifier: String
    public let challenge: String

    public init(verifier: String, challenge: String) {
        self.verifier = verifier
        self.challenge = challenge
    }
}

public enum PKCE {
    public static let method = "S256"

    /// 生成 32 字节随机数的 base64url（43 字符，满足 RFC 7636 43–128 长度）。
    public static func generateCodeVerifier() -> String {
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: 32)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255, using: &rng)
        }
        return base64URL(Data(bytes))
    }

    /// 由指定字节生成 verifier（测试向量/确定性测试用）。
    public static func codeVerifier(from bytes: [UInt8]) -> String {
        base64URL(Data(bytes))
    }

    public static func generateState(byteCount: Int = 32) -> String {
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: max(1, byteCount))
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255, using: &rng)
        }
        return base64URL(Data(bytes))
    }

    /// RFC 7636：`code_challenge = BASE64URL-ENCODE(SHA256(ASCII(code_verifier)))`。
    public static func codeChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(Data(verifier.utf8))))
    }

    public static func generatePair() -> PKCEPair {
        let verifier = generateCodeVerifier()
        return PKCEPair(verifier: verifier, challenge: codeChallenge(for: verifier))
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Loopback 与授权 URL

public enum LoopbackHost: String, Sendable {
    case ipv4 = "127.0.0.1"
    case ipv6 = "[::1]"
}

public struct LoopbackRedirectURI: Sendable, Equatable {
    public let host: LoopbackHost
    public let port: Int
    public let path: String

    public init(host: LoopbackHost = .ipv4, port: Int, path: String = "/callback") throws {
        guard (1...65535).contains(port) else {
            throw NexusHermesError.auth("Loopback 端口无效")
        }
        guard path.hasPrefix("/"), !path.contains("?"), !path.contains("#") else {
            throw NexusHermesError.auth("Loopback redirect path 必须是无 query/fragment 的绝对路径")
        }
        self.host = host
        self.port = port
        self.path = path
    }

    public var url: URL {
        URL(string: "http://\(host.rawValue):\(port)\(path)")!
    }

    public var stringValue: String { url.absoluteString }
}

public struct NativeAuthorizationCallback: Sendable, Equatable {
    public let code: String?
    public let state: String?
    public let error: String?
    public let errorDescription: String?

    public init(code: String? = nil, state: String? = nil, error: String? = nil, errorDescription: String? = nil) {
        self.code = code
        self.state = state
        self.error = error
        self.errorDescription = errorDescription
    }
}

public struct PKCEAuthorizationRequest: Sendable, Equatable {
    public let authorizeURL: URL
    public let pair: PKCEPair
    public let state: String
    public let redirectURI: String
    public let provider: String?

    public init(authorizeURL: URL, pair: PKCEPair, state: String, redirectURI: String, provider: String?) {
        self.authorizeURL = authorizeURL
        self.pair = pair
        self.state = state
        self.redirectURI = redirectURI
        self.provider = provider
    }
}

public enum NativeOAuth {
    /// 构造 `GET /auth/native/authorize` 的 PKCE 请求。
    public static func makeAuthorizationRequest(
        baseURL: URL,
        provider: String? = nil,
        redirectURI: String,
        state: String? = nil
    ) throws -> PKCEAuthorizationRequest {
        guard let redirect = URL(string: redirectURI), isLoopbackURL(redirect) else {
            throw NexusHermesError.auth("redirect_uri 必须是 loopback redirect")
        }
        let pair = PKCE.generatePair()
        let resolvedState = state ?? PKCE.generateState()
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        var path = components?.path ?? ""
        while path.hasSuffix("/") { path.removeLast() }
        components?.path = path + "/auth/native/authorize"
        var query: [URLQueryItem] = []
        if let provider, !provider.isEmpty {
            query.append(URLQueryItem(name: "provider", value: provider))
        }
        query.append(URLQueryItem(name: "code_challenge", value: pair.challenge))
        query.append(URLQueryItem(name: "code_challenge_method", value: PKCE.method))
        query.append(URLQueryItem(name: "redirect_uri", value: redirectURI))
        query.append(URLQueryItem(name: "state", value: resolvedState))
        components?.queryItems = query
        guard let url = components?.url else {
            throw NexusHermesError.auth("无法构造授权 URL")
        }
        return PKCEAuthorizationRequest(
            authorizeURL: url,
            pair: pair,
            state: resolvedState,
            redirectURI: redirectURI,
            provider: provider
        )
    }

    /// 解析 loopback 回调，校验 state，并返回 code（或抛出服务端 error）。
    public static func parseCallback(url: URL, expectedState: String) throws -> NativeAuthorizationCallback {
        guard url.scheme?.lowercased() == "http", isLoopbackURL(url) else {
            throw NexusHermesError.auth("回调 URL 必须是 loopback http")
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw NexusHermesError.auth("无法解析回调 URL")
        }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        if let error = value("error"), !error.isEmpty {
            throw NexusHermesError.auth(value("error_description") ?? error)
        }
        guard let state = value("state"), state == expectedState else {
            throw NexusHermesError.auth("OAuth state 校验失败")
        }
        guard let code = value("code"), !code.isEmpty else {
            throw NexusHermesError.auth("OAuth 回调缺少 code")
        }
        return NativeAuthorizationCallback(
            code: code,
            state: state,
            error: nil,
            errorDescription: value("error_description")
        )
    }

    public static func isLoopbackURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), url.user == nil, url.password == nil else { return false }
        return host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }
}
