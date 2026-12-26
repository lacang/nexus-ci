import Foundation

/// The local avatar archive is not a capability to disclose its contents. A grant is
/// bound to the authenticated server, current Dot session and an exact field snapshot.
/// It is intentionally process-local: no launch restore, no JSON export, no keychain.
@MainActor
enum NexusPersonaContract {
    nonisolated static let protocolID = "nexus.hermes.persona.v1"
    struct Capability: Decodable {
        let enabled: Bool
        let schema: String
        let delivery: String
        var usable: Bool {
            enabled && schema == NexusPersonaContract.protocolID && delivery == "ephemeral_user_context"
        }
    }
    struct Fields: Equatable {
        var name: String, address: String, temperament: String, style: String
        init(_ p: Persona) {
            func clean(_ s: String, _ limit: Int) -> String {
                let normalized = s.precomposedStringWithCanonicalMapping
                let scalars = normalized.unicodeScalars.filter {
                    !CharacterSet.controlCharacters.contains($0) && $0 != "\u{2028}" && $0 != "\u{2029}"
                }
                return String(String.UnicodeScalarView(Array(scalars.prefix(limit)))).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            name = clean(p.name,40); address = clean(p.address,40)
            temperament = clean(p.temperament,160); style = clean(p.speechStyle,160)
        }
        var wire: [String:String] {
            ["name":name,"address":address,"temperament":temperament,"style":style].filter { !$0.value.isEmpty }
        }
    }
    struct Grant {
        var server: String, sid: String
        let fields: Fields
    }
    private(set) static var current: Grant?
    static func revoke() { current = nil }
    static func grant(_ fields: Fields, server: String, sid: String, capability: Capability) -> Bool {
        guard capability.usable, valid(server,sid), !fields.wire.isEmpty else { revoke(); return false }
        current = Grant(server:server,sid:sid,fields:fields); return true
    }
    static func valid(_ server:String,_ sid:String) -> Bool {
        guard !sid.isEmpty, sid.utf8.count <= 256, let url=URLComponents(string:server),
              url.scheme?.lowercased()=="https", let host=url.host,!host.isEmpty,
              url.user==nil,url.password==nil,url.query==nil,url.fragment==nil else { return false }
        return true
    }
    static func payload(server:String,sessionID:String,agent:String,routed:Bool,profile:Persona) -> [String:Any]? {
        guard let g=current,agent=="hermes",!routed,g.server==server,g.sid==sessionID,
              valid(server,sessionID),g.fields==Fields(profile) else { return nil }
        return ["schema":protocolID, "consent":true,"target":"hermes","session_id":sessionID,"fields":g.fields.wire]
    }
}
