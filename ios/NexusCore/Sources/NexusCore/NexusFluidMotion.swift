import Foundation

/// A time-integrated, renderer-independent control signal. The microphone
/// and speaker meters provide a target, never an animation frame or clock.
struct NexusFluidDrive {
    struct Sample { let phase: Double; let energy: Double }
    private var time: Double?
    private var phase = 0.37
    private var energy = 0.0
    private var target = 0.0
    private var running = false

    func sample(at now: Double) -> Sample {
        guard running, let time, now.isFinite, now >= time else {
            return Sample(phase: phase, energy: energy)
        }
        let dt = now-time
        // Analytical solution of first-order smoothing. Integrate the
        // envelope as well as sampling it, so switching meters does not
        // restart time, jump the flow field or turn its speed into a step.
        let tau = target > energy ? 0.16 : 0.48
        let decay = exp(-dt/tau)
        let e = target + (energy-target)*decay
        let integral = target*dt + (energy-target)*tau*(1-decay)
        return Sample(phase: phase+0.23*dt+0.64*integral, energy: min(1,max(0,e)))
    }

    mutating func update(target requested: Double, running enabled: Bool, at now: Double) {
        guard now.isFinite else {return}
        if let time,now < time {return}
        let current = sample(at: now)
        phase = current.phase; energy = current.energy
        target = requested.isFinite ? min(1,max(0,requested)) : 0
        time = now; running = enabled
    }
}

/// Continuous analytic flow field, not CFD or a sound spectrum. Two softened
/// moving vortices advect a scalar field; a bounded curl displacement deforms
/// interior mesh points. Fixed boundary vertices keep the circular mask full.
enum NexusFluidField {
    struct Vertex {
        let x: Double
        let y: Double
        let pigment: Double
    }
    static let side = 7
    private static func vortex(_ x: Double, _ y: Double, _ cx: Double, _ cy: Double, _ spin: Double) -> (Double,Double) {
        let dx=x-cx, dy=y-cy
        let angle=spin*exp(-(dx*dx+dy*dy)/0.21)
        return (cx+dx*cos(angle)-dy*sin(angle),cy+dx*sin(angle)+dy*cos(angle))
    }

    static func vertex(x: Double, y: Double, sample: NexusFluidDrive.Sample) -> Vertex {
        let t = sample.phase, e=sample.energy
        let edge=sin(.pi*x)*sin(.pi*y)
        let curlA=sin(5.1*y+1.7*x-0.71*t)
        let curlB=cos(4.8*x-2.1*y+0.53*t)
        let shear=0.047+0.019*e
        let px=x+shear*edge*curlA
        let py=y+shear*edge*curlB
        let cx1=0.27+0.09*sin(0.37*t)
        let cy1=0.44+0.08*cos(0.49*t)
        let cx2=0.76+0.08*cos(0.29*t)
        let cy2=0.70+0.09*sin(0.43*t)
        let p1=vortex(x,y,cx1,cy1,0.80+0.27*sin(0.62*t)+0.19*e)
        let p2=vortex(p1.0,p1.1,cx2,cy2,-0.69+0.31*cos(0.41*t))
        // Different non-harmonic rates and warped domains stop the image
        // looking like parallel rotating ellipses or replayed keyframes.
        let wave=sin(8.7*(p2.1+0.29*p2.0)-0.48*t+0.65*sin(5.5*p2.0+0.31*t))
        let billow=sin(4.4*p2.0-5.1*p2.1+0.27*t)
        let fold=cos(11.0*p2.1+3.2*p2.0+0.17*t)
        let value=0.48+0.25*wave+0.13*billow+0.06*fold
        // Bounded pigment; use smoothstep rather than hard-edged thresholds.
        let v=min(1,max(0,value))
        let pigment=0.11+0.81*v*v*(3-2*v)
        return Vertex(x:px,y:py,pigment:pigment)
    }

    static func mesh(_ sample: NexusFluidDrive.Sample) -> [Vertex] {
        (0..<side*side).map { index in
            vertex(x:Double(index%side)/Double(side-1), y:Double(index/side)/Double(side-1),sample:sample)
        }
    }
}
