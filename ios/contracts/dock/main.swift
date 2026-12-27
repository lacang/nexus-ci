import Foundation

var checked = 0
func require(_ condition: @autoclosure () -> Bool, _ name: String) {
    guard condition() else { fatalError("dock contract: " + name) }
    checked += 1
}

require(NexusDockDestination.allCases.count == 4, "four fixed routes")
require(Set(NexusDockDestination.allCases.map(\.rawValue)).count == 4, "unique stable IDs")
for bits in 0..<16 {
    let feature = bits & 1 != 0, aux = bits & 2 != 0, quick = bits & 4 != 0, dsh = bits & 8 != 0
    let route = NexusDockDestination.resolve(featureHub: feature, auxiliaryTab: aux, quick: quick, dshChat: dsh)
    let expected: NexusDockDestination = feature || aux ? .features : (dsh ? .dsh : (quick ? .home : .agent))
    require(route == expected, "authoritative selection \(bits)")
    require(NexusDockDestination.allCases.filter { $0 == route }.count == 1, "one glass shape \(bits)")
}
for native in [false, true] {
    for intensity in 0...2 {
        for transparency in [false, true] {
            for systemMotion in [false, true] {
                for appMotion in [false, true] {
                    let policy = NexusDockGlassPolicy.resolve(nativeLiquidGlass: native, intensity: intensity,
                        reduceTransparency: transparency, systemReduceMotion: systemMotion, appReduceMotion: appMotion)
                    let want: NexusDockGlassPolicy.Surface = transparency || intensity == 0 ? .opaque : (native ? .liquid : .material)
                    require(policy.surface == want, "correct glass/fallback")
                    require(policy.animated == (!systemMotion && !appMotion), "reduced-motion priority")
                }
            }
        }
    }
}
let window=CGRect(x:0,y:0,width:390,height:844)
require(NexusDockKeyboardPolicy.occludesBottom(keyboard:CGRect(x:0,y:530,width:390,height:314),bounds:window,bottomInset:34),"attached keyboard hides dock")
require(!NexusDockKeyboardPolicy.occludesBottom(keyboard:CGRect(x:60,y:250,width:250,height:220),bounds:window,bottomInset:34),"floating keyboard leaves dock")
require(!NexusDockKeyboardPolicy.occludesBottom(keyboard:CGRect(x:0,y:844,width:390,height:314),bounds:window,bottomInset:34),"offscreen keyboard restores dock")
require(!NexusDockKeyboardPolicy.occludesBottom(keyboard:.zero,bounds:window,bottomInset:34),"empty frame leaves dock")
require(!NexusDockKeyboardPolicy.occludesBottom(keyboard:CGRect(x:400,y:500,width:200,height:344),bounds:window,bottomInset:34),"other window clipped")
print("Dock glass contracts: \(checked)/\(checked)")
