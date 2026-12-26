/// Idle activity identity is separate from animation. Reading a sound meter is
/// not a touch, and a thumbnail/background/offline avatar never starts an idle timer.
struct AvatarIdleWindow:Equatable {
    let idle:Bool
    let foreground:Bool
    let thumbnail:Bool
    let tap:Int
    let replay:Int
    let online:Bool?
    var eligible:Bool{idle && foreground && !thumbnail && online != false}
}

/// Nil is unknown, not a network transition. Require adjacent observations.
struct AvatarConnectivityEdges {
    private var previous:Bool?
    mutating func observe(_ current:Bool?)->Bool {
        defer {previous=current}
        return previous == false && current == true
    }
}
