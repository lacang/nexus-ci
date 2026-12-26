import Foundation

/// Validate the bounded GIF block layout before giving a provider animation to ImageIO.
/// Keeps original image data, frame disposal/delay, transparency, and recognized loop
/// instructions; skips comments and unrelated application data. No arbitrary metadata,
/// trailing data, external image or audio/video is attached to a saved display asset.
enum NexusProviderGIF {
    struct Asset { let bytes:Data; let frameCount:Int }
    static func validated(_ data:Data,allowStill:Bool=false) -> Asset? {
        guard (14...8*1024*1024).contains(data.count) else{return nil}
        let b=[UInt8](data)
        guard ["GIF89a","GIF87a"].contains(String(decoding:b[0..<6],as:UTF8.self)) else{return nil}
        func word(_ i:Int)->Int{Int(b[i]) | Int(b[i+1])<<8}
        let w=word(6),h=word(8)
        guard w>0,h>0,w<=1024,h<=1024 else{return nil}
        func palette(_ flags:UInt8)->Int {flags & 0x80 == 0 ? 0:3*(1 << (Int(flags & 7)+1))}
        var i=13+palette(b[10])
        guard i<b.count else{return nil}
        var out=Data(b[0..<i]), frames=0, blocks=0, pendingControl=false
        func skipSubblocks(_ off:inout Int)->Bool {
            while off<b.count {let n=Int(b[off]);off+=1;if n==0{return true};guard n<=b.count-off else{return false};off+=n}
            return false
        }
        while i<b.count {
            blocks+=1;guard blocks<=4096 else{return nil}
            let start=i,tag=b[i];i+=1
            switch tag {
            case 0x3b:
                guard i==b.count,frames >= (allowStill ? 1:2),!pendingControl else{return nil}
                out.append(tag);return Asset(bytes:out,frameCount:frames)
            case 0x2c:
                guard i+9<=b.count else{return nil}
                let x=word(i),y=word(i+2),sw=word(i+4),sh=word(i+6),flags=b[i+8]
                guard sw>0,sh>0,x+sw<=w,y+sh<=h else{return nil}
                i+=9+palette(flags)
                guard i<b.count, (2...8).contains(b[i]) else{return nil}
                i+=1
                guard i<b.count,b[i]>0,skipSubblocks(&i) else{return nil}
                frames+=1;guard frames<=48,w*h*frames<=12_000_000 else{return nil}
                out.append(contentsOf:b[start..<i]);pendingControl=false
            case 0x21:
                guard i<b.count else{return nil};let kind=b[i];i+=1
                switch kind {
                case 0xf9:
                    guard !pendingControl,i+6<=b.count,b[i]==4,b[i+5]==0 else{return nil}
                    i+=6;out.append(contentsOf:b[start..<i]);pendingControl=true
                case 0xff:
                    guard i+12<=b.count,b[i]==11 else{return nil}
                    let name=String(decoding:b[(i+1)..<(i+12)],as:UTF8.self)
                    i+=12
                    if ["NETSCAPE2.0","ANIMEXTS1.0"].contains(name) {
                        guard i+5<=b.count,b[i]==3,b[i+1]==1,b[i+4]==0 else{return nil}
                        i+=5;out.append(contentsOf:b[start..<i])
                    }else{guard skipSubblocks(&i) else{return nil}}
                case 0xfe:
                    guard skipSubblocks(&i) else{return nil}
                default:return nil // plain-text rendering and unknown extensions are unsupported
                }
            default:return nil
            }
        }
        return nil
    }
}
