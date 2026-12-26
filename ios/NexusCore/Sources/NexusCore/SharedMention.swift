import Foundation

/// Optional inline entry point. Never interprets the typed token as permission.
/// The composer opens a scoped picker only after an explicit tap.
struct SharedMention: Equatable {
    let token:String
    let kind:String
    let query:String
    var label:String { kind == "skill" ? "搜索技能"+(query.isEmpty ? "":" · "+query) : "引用资料/工具"+(query.isEmpty ? "":" · "+query) }
    static func parse(_ draft:String) -> Self? {
        guard !draft.isEmpty, let last=draft.last, !last.isWhitespace,
              let part=draft.split(whereSeparator:{ $0.isWhitespace }).last,
              let prefix=part.first, prefix=="/" || prefix=="@",part.count<=80 else { return nil }
        let token=String(part)
        // Don't treat a path/URL or email as a capability command.
        if token.dropFirst().contains("/") || token.dropFirst().contains("@") || token.contains("://") { return nil }
        return Self(token:token,kind:prefix=="/" ? "skill":"reference",query:String(part.dropFirst()))
    }
    func removing(from draft:String) -> String {
        guard Self.parse(draft)==self,draft.hasSuffix(token) else { return draft }
        return String(draft.dropLast(token.count))
    }
}
