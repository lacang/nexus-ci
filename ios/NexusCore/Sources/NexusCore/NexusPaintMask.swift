#if canImport(ImageIO)
import Foundation
import ImageIO
import CoreGraphics

/// Coordinates are fractions of the displayed image, (0,0) top-left; width is a
/// fraction of the shorter edge, so rotating or resizing the editor changes no saved stroke.
enum NexusPaintMask {
    struct Stroke {
        let diameter:CGFloat
        var samples:[CGPoint]
    }
    static let maxStrokes=128, maxSamples=8192
    static func valid(_ stroke:Stroke)->Bool {
        stroke.diameter.isFinite && (0.012...0.35).contains(stroke.diameter) &&
        !stroke.samples.isEmpty && stroke.samples.allSatisfy{
            $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y)
        }
    }
    static func make(width:Int,height:Int,strokes:[Stroke]) throws -> Data {
        guard width>0,height>0,width<=4096,height<=4096,width*height<=8_000_000,
              (1...maxStrokes).contains(strokes.count),
              strokes.allSatisfy({$0.samples.count<=maxSamples && valid($0)}),
              strokes.reduce(0,{$0+$1.samples.count})<=maxSamples,
              let c=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                  space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue)
        else {throw NexusImageRequestError.invalidImage}
        let w=CGFloat(width),h=CGFloat(height)
        c.setFillColor(red:1,green:1,blue:1,alpha:1)
        c.fill(CGRect(x:0,y:0,width:w,height:h))
        c.setBlendMode(.clear);c.setLineCap(.round);c.setLineJoin(.round);c.setShouldAntialias(true)
        for s in strokes {
            let diameter=max(1,s.diameter*min(w,h))
            let points=s.samples.map{CGPoint(x:$0.x*w,y:(1-$0.y)*h)}
            let first=points[0]
            c.fillEllipse(in:CGRect(x:first.x-diameter/2,y:first.y-diameter/2,width:diameter,height:diameter))
            if points.count>1 {
                c.setLineWidth(diameter);c.beginPath();c.move(to:first)
                for point in points.dropFirst(){c.addLine(to:point)}
                c.strokePath()
            }
        }
        guard let cg=c.makeImage(),let bytes=NexusImageService.encodePNG(cg),bytes.count<=8*1024*1024 else{throw NexusImageRequestError.invalidImage}
        return bytes
    }
}
#endif
