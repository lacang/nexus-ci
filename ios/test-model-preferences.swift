import Foundation

@main struct ModelPreferencesChecks {
    static func main() {
        let suite = "nexus.modelprefs.selfcheck." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let a = ModelIdentity(provider:"first",model:"m"), b = ModelIdentity(provider:"second",model:"m")
        precondition(a.id != b.id)
        var state = ModelPreferences.load(defaults:defaults)
        state.toggleFavorite(a);state.toggleHidden(b);state.setAlias("My model",a)
        state.select(a,effort:"high",dot:false)
        precondition(state.favorite("first","m") && !state.favorite("second","m"))
        precondition(state.isHidden("second","m") && !state.isHidden("first","m"))
        precondition(state.effort("first","m")=="high")
        state.sort = .favorites
        precondition(state.ordered("first",["z","m"]) == ["m","z"])
        state.save(defaults:defaults)
        let recovered = ModelPreferences.load(defaults:defaults)
        precondition(recovered.quickChoice == ModelRouteSelection(provider:"first",model:"m",effort:"high"))
        precondition(recovered.alias("first","m") == "My model")
        precondition(recovered.effort("second","m").isEmpty)
        precondition(recovered.ordered("second",["m","z"]) == ["z"])
        print("Model preference isolated-key persistence checks passed")
    }
}
