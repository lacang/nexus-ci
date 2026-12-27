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
        let names = NexusPickerPolicy.distinctNonempty(["", " ", "a", "a", "b"])
        precondition(names == ["a","b"])
        precondition(NexusPickerPolicy.chipModel(current:"b", preferred:"a", visible:names) == "b")
        precondition(NexusPickerPolicy.chipModel(current:nil, preferred:"hidden", visible:names) == "a")
        precondition(NexusPickerPolicy.chipModel(current:"old", preferred:"hidden", visible:[]) == nil)
        func ok(_ dot:Bool, _ p:String, _ m:String, _ known:Bool, _ e:String, _ verified:Bool) -> Bool {
            NexusPickerPolicy.canApply(dot:dot,provider:p,model:m,known:known,effort:e,verified:verified,supported:["high"])
        }
        precondition(ok(true,"","",false,"",false))
        precondition(!ok(false,"","",false,"",true) && !ok(true,"p","",false,"",true))
        precondition(!ok(true,"p","gone",false,"",true))
        precondition(ok(false,"p","m",true,"",false))
        precondition(!ok(false,"p","m",true,"high",false))
        precondition(!ok(false,"p","m",true,"max",true))
        precondition(ok(false,"p","m",true,"high",true))
        print("Model preference isolated-key persistence checks passed")
    }
}
