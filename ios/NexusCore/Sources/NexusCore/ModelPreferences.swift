import Foundation

struct ModelIdentity: Codable, Hashable, Identifiable {
    var provider: String
    var model: String
    var id: String { provider + "\u{001f}" + model }
}
struct ModelRouteSelection: Codable, Equatable {
    var provider: String
    var model: String
    var effort: String
}
enum ModelSort: String, Codable, CaseIterable, Hashable {
    case original, name, recent, favorites
    var title: String {
        switch self {
        case .original: return "供应商顺序"
        case .name: return "名称"
        case .recent: return "最近使用"
        case .favorites: return "收藏优先"
        }
    }
}
struct ModelPreferences: Codable {
    var favorites: Set<String> = []
    var hidden: Set<String> = []
    var aliases: [String:String] = [:]
    var efforts: [String:String] = [:]
    var recent: [ModelIdentity] = []
    var quickChoice: ModelRouteSelection?
    var dotChoice: ModelRouteSelection?
    var sort: ModelSort = .original
    private static let storageKey = "nexus.model-preferences.v1"
    static func load(defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey:storageKey), let value = try? JSONDecoder().decode(Self.self,from:data) else { return Self() }
        return value
    }
    func save(defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data,forKey:Self.storageKey) }
    }
    static func scoped(_ provider: String, _ model: String) -> ModelIdentity { ModelIdentity(provider:provider,model:model) }
    func effort(_ provider: String, _ model: String) -> String { efforts[Self.scoped(provider,model).id] ?? "" }
    func alias(_ provider: String, _ model: String) -> String? { aliases[Self.scoped(provider,model).id] }
    func favorite(_ provider: String, _ model: String) -> Bool { favorites.contains(Self.scoped(provider,model).id) }
    func isHidden(_ provider: String, _ model: String) -> Bool { hidden.contains(Self.scoped(provider,model).id) }
    mutating func toggleFavorite(_ item: ModelIdentity) {
        if favorites.contains(item.id) { favorites.remove(item.id) } else { favorites.insert(item.id) }
    }
    mutating func toggleHidden(_ item: ModelIdentity) {
        if hidden.contains(item.id) { hidden.remove(item.id) } else { hidden.insert(item.id) }
    }
    mutating func setAlias(_ alias: String, _ item: ModelIdentity) {
        let clean = String(alias.trimmingCharacters(in:.whitespacesAndNewlines).prefix(80))
        if clean.isEmpty { aliases.removeValue(forKey:item.id) } else { aliases[item.id] = clean }
    }
    mutating func select(_ item: ModelIdentity, effort: String, dot: Bool) {
        guard !item.provider.isEmpty && !item.model.isEmpty else {
            if dot { dotChoice = nil }
            return
        }
        efforts[item.id] = effort
        recent.removeAll { $0 == item }
        recent.insert(item,at:0)
        if recent.count > 40 { recent.removeLast(recent.count-40) }
        let selection = ModelRouteSelection(provider:item.provider,model:item.model,effort:effort)
        if dot { dotChoice = selection } else { quickChoice = selection }
        hidden.remove(item.id)
    }
    func ordered(_ provider: String, _ models: [String], showHidden: Bool = false) -> [String] {
        let values = models.filter { showHidden || !isHidden(provider,$0) }
        return values.enumerated().sorted { lhs,rhs in
            let a = Self.scoped(provider,lhs.element), b = Self.scoped(provider,rhs.element)
            switch sort {
            case .original: return lhs.offset < rhs.offset
            case .name:
                let x = alias(provider,a.model) ?? a.model
                let y = alias(provider,b.model) ?? b.model
                let order = x.localizedCaseInsensitiveCompare(y)
                return order == .orderedSame ? lhs.offset < rhs.offset : order == .orderedAscending
            case .recent:
                let x = recent.firstIndex(of:a) ?? Int.max, y = recent.firstIndex(of:b) ?? Int.max
                return x == y ? lhs.offset < rhs.offset : x < y
            case .favorites:
                let x = favorites.contains(a.id), y = favorites.contains(b.id)
                return x == y ? lhs.offset < rhs.offset : x
            }
        }.map { $0.element }
    }
}

/// Route choices on the native picker are drafts until Apply. A provider with no visible model
/// must never produce the special blank pair used only by Dot's explicit "Follow Hermes" button.
enum NexusPickerPolicy {
    static func distinctNonempty(_ rows:[String]) -> [String] {
        var seen=Set<String>()
        return rows.filter { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && seen.insert($0).inserted }
    }
    static func chipModel(current:String?, preferred:String?, visible:[String]) -> String? {
        let names=distinctNonempty(visible)
        for candidate in [current, preferred].compactMap({ $0 }) where names.contains(candidate) { return candidate }
        return names.first
    }
    static func canApply(dot:Bool, provider:String, model:String, known:Bool, effort:String,
                         verified:Bool, supported:[String]) -> Bool {
        if model.isEmpty { return dot && provider.isEmpty && effort.isEmpty }
        guard !provider.isEmpty && known else { return false }
        // No override is safe even when the optional capability endpoint is unavailable.
        return effort.isEmpty || (verified && supported.contains(effort))
    }
}
