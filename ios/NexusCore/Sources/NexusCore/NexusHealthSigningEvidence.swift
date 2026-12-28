import Foundation

/// Local diagnostic only. These are observations of our own installed bundle,
/// NOT checks of Apple's trust decision or a user's HealthKit read permissions.
/// Missing or unrecognized layouts remain unknown (e.g. DER-only signatures).
enum NexusHealthEntitlementEvidence: Equatable, Sendable {
    case present, absent, unknown
    var label: String {
        switch self {
        case .present: return "携带"
        case .absent: return "未携带"
        case .unknown: return "无法判定"
        }
    }
}

struct NexusHealthSigningEvidence: Equatable, Sendable {
    let signature: NexusHealthEntitlementEvidence
    let profile: NexusHealthEntitlementEvidence
    let profileIncluded: Bool

    var summary: String {
        "已安装签名（XML）：\(signature.label) · 描述文件：\(profileIncluded ? profile.label : "未附带")"
    }

    var explanation: String {
        if profile == .absent {
            return "当前安装的描述文件未列出 HealthKit 能力。请在 SideStore 开发者门户核对该 App ID 与描述文件，重新取得 Apple 允许 HealthKit 的正式签名；仅重新下载同一个安装包不会增加权限。"
        }
        if signature == .absent {
            return "当前安装包的签名 XML 未携带 HealthKit；可能在重签名时丢失。请核对 SideStore 的 App ID、描述文件及重签名配置。"
        }
        if signature == .present && profile == .present {
            return "本机可见的签名与描述文件都列出 HealthKit，但仍需 Apple 系统完成授权、并实际返回记录。"
        }
        return "无法仅从本机签名文件确认能力；以 Apple 授权请求及正式描述文件为准。"
    }

    static func inspect(bundle: Bundle = .main) -> Self {
        let profileURL = bundle.url(forResource: "embedded", withExtension: "mobileprovision")
        let profile = profileURL.flatMap { boundedData($0, max: 4 * 1024 * 1024) }
        let binary = bundle.executableURL.flatMap { boundedData($0, max: 128 * 1024 * 1024) }
        return .init(signature: binary.map(signatureEvidence) ?? .unknown,
                     profile: profile.map(profileEvidence) ?? .unknown,
                     profileIncluded: profileURL != nil)
    }

    private static func boundedData(_ url: URL, max: Int) -> Data? {
        guard let n = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              n >= 0, n <= max,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count <= max else { return nil }
        return data
    }

    private static func propertyList(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    private static func healthValue(_ entitlements: [String: Any]) -> NexusHealthEntitlementEvidence {
        guard let raw = entitlements["com.apple.developer.healthkit"] else { return .absent }
        guard let value = raw as? Bool else { return .unknown }
        return value ? .present : .absent
    }

    /// Apple's development profiles have a CMS envelope with a plist payload.
    /// This deliberately does not validate CMS or DER, or inspect identity/device
    /// lists; the extracted boolean is informational only.
    static func profileEvidence(_ data: Data) -> NexusHealthEntitlementEvidence {
        guard data.count <= 4 * 1024 * 1024,
              let start = data.range(of: Data("<plist".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let p = propertyList(Data(data[start.lowerBound..<end.upperBound])),
              let entitlements = p["Entitlements"] as? [String: Any] else { return .unknown }
        return healthValue(entitlements)
    }

    /// Decode just the bounded XML entitlements slot of a thin ARM64 Mach-O.
    /// Unknown/corrupt structures are not interpreted as absent permissions.
    static func signatureEvidence(_ data: Data) -> NexusHealthEntitlementEvidence {
        guard data.startIndex == 0, data.count >= 32,
              u32(data, 0, little: true) == 0xfeedfacf,
              u32(data, 4, little: true) == 0x0100000c,
              let n = u32(data, 16, little: true),
              let bytes = u32(data, 20, little: true),
              n <= 4096, bytes <= data.count - 32 else { return .unknown }
        let commandEnd = 32 + bytes
        var pos = 32
        for _ in 0..<n {
            guard pos <= commandEnd - 8,
                  let cmd = u32(data, pos, little: true),
                  let size = u32(data, pos + 4, little: true),
                  size >= 8, size <= commandEnd - pos else { return .unknown }
            if cmd == 0x1d {
                guard size >= 16, let offset = u32(data, pos + 8, little: true),
                      let length = u32(data, pos + 12, little: true),
                      offset >= commandEnd, length >= 12,
                      offset <= data.count, length <= data.count - offset else { return .unknown }
                return xmlSlot(data, offset: offset, length: length)
            }
            pos += size
        }
        return .unknown
    }

    private static func xmlSlot(_ data: Data, offset: Int, length: Int) -> NexusHealthEntitlementEvidence {
        guard u32(data, offset) == 0xfade0cc0,
              let total = u32(data, offset + 4), total >= 12, total <= length,
              let count = u32(data, offset + 8), count <= 1024,
              count <= (total - 12) / 8 else { return .unknown }
        let indexesEnd = 12 + count * 8
        var found: [String: Any]?
        for i in 0..<count {
            let index = offset + 12 + i * 8
            guard let kind = u32(data, index),
                  let relative = u32(data, index + 4),
                  relative >= indexesEnd, relative <= total - 8 else { return .unknown }
            if kind != 5 { continue }
            let start = offset + relative
            guard found == nil, u32(data, start) == 0xfade7171,
                  let size = u32(data, start + 4), size >= 8,
                  size <= total - relative, size <= 1024 * 1024,
                  let decoded = propertyList(Data(data[(start + 8)..<(start + size)])) else { return .unknown }
            found = decoded
        }
        return found.map(healthValue) ?? .unknown
    }

    private static func u32(_ data: Data, _ offset: Int, little: Bool = false) -> Int? {
        guard offset >= 0, offset <= data.count - 4 else { return nil }
        let b = [data[offset], data[offset + 1], data[offset + 2], data[offset + 3]].map(Int.init)
        return little ? b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24)
                      : (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3]
    }
}
