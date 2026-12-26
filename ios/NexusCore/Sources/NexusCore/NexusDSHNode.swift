import Foundation

struct NexusDSHNode: Decodable, Identifiable {
    let id: String
    let name: String
    let web_url: String
    let enabled: Bool
    var home: URL? {
        guard id.range(of: #"^[a-z][a-z0-9_-]{0,39}$"#, options: .regularExpression) != nil,
              !["mac", "server", "hermes", "dot", "nexus"].contains(id),
              web_url.count <= 500, !web_url.contains(where: { $0.isWhitespace }),
              !web_url.contains("\\"), !web_url.contains("%"), !web_url.contains("?"), !web_url.contains("#"),
              let c = URLComponents(string: web_url), c.scheme == "https", c.host?.isEmpty == false,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.port.map({ (1...65535).contains($0) }) ?? true,
              !c.path.lowercased().contains("/m/api"), !c.path.lowercased().contains("/mobile-access/pair"),
              !c.path.contains("..") else { return nil }
        return c.url
    }
}
