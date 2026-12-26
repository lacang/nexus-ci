/// The eight choices in Face Studio are also eight different 3D eye geometries
/// for the human mode, not just different labels around the same default mesh.
struct NexusHumanEyeSpec:Equatable {
    let width:Float,height:Float
    var closed=false,star=false,highlight=true,ring=false,lashes=false
    static let styles=[
        Self(width:0.115,height:0.145),                                // water drop
        Self(width:0.086,height:0.079,highlight:false),                // bean
        Self(width:0.119,height:0.119),                                // round
        Self(width:0.116,height:0.133,star:true),                       // star
        Self(width:0.119,height:0.136,lashes:true),                     // eyelashes
        Self(width:0.070,height:0.146),                                // vertical
        Self(width:0.123,height:0.119,ring:true),                       // iris
        Self(width:0.114,height:0.034,closed:true,highlight:false)       // sleepy
    ]
}
