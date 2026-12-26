import SwiftUI

// Nexus line glyphs share a 24-point grid, a consistent rounded stroke and
// optical inset. SF Symbols remain fallback for uncustomized system functions
// (for example Face ID, whose native symbol should stay recognizable).
struct NexusGlyph: View {
    let symbol: String
    var size: CGFloat = 20
    var selected: Bool = false
    var body: some View {
        Group {
            if NexusGlyphPath.filled.contains(symbol) {
                NexusGlyphPath(symbol: symbol).fill(.foreground)
                    .frame(width: size, height: size)
            } else if NexusGlyphPath.supported.contains(symbol) {
                NexusGlyphPath(symbol: symbol)
                    .stroke(style: StrokeStyle(lineWidth: selected ? 2.0 : 1.7, lineCap: .round, lineJoin: .round))
                    .frame(width: size, height: size)
            } else {
                Image(systemName: symbol).font(.system(size: size, weight: selected ? .semibold : .medium))
            }
        }.accessibilityHidden(true)
    }
}

private struct NexusGlyphPath: Shape {
    let symbol: String
    static let filled: Set<String> = ["ellipsis", "stop.fill"]
    static let supported: Set<String> = [
        "house", "person.2", "terminal", "circle.grid.2x2.fill", "line.3.horizontal",
        "xmark", "square.and.pencil", "plus", "mic", "waveform", "arrow.up", "arrow.down",
        "chevron.right", "chevron.down", "chevron.up", "magnifyingglass", "bell", "bell.badge",
        "folder", "arrow.clockwise", "slider.horizontal.3"
    ]
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        var p = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + (x - 12) * k, y: rect.midY + (y - 12) * k)
        }
        func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: point(x, y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: point(x, y)) }
        func curve(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) {
            p.addCurve(to: point(x,y), control1: point(a,b), control2: point(c,d))
        }
        func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) {
            p.addRoundedRect(in: CGRect(origin: point(x,y), size: CGSize(width:w*k,height:h*k)), cornerSize: CGSize(width:radius*k,height:radius*k))
        }
        func circle(_ cx: CGFloat, _ cy: CGFloat, _ radius: CGFloat) {
            p.addEllipse(in: CGRect(origin: point(cx-radius, cy-radius), size: CGSize(width:radius*2*k,height:radius*2*k)))
        }
        switch symbol {
        case "house":
            move(2.8,10.5); line(12,3); line(21.2,10.5)
            move(5.4,9.2); line(5.4,20.7); line(10,20.7); line(10,14.7); line(14,14.7); line(14,20.7); line(18.6,20.7); line(18.6,9.2)
        case "person.2":
            circle(8.2,7.2,3.1); circle(17.2,7.6,2.5)
            move(2.3,20.4); line(2.3,18.7); curve(14.2,18.7,2.3,13.1,14.2,13.1); line(14.2,20.4); p.closeSubpath()
            move(15.5,13.8); curve(21.7,18.1,19.8,13.4,21.7,15.6); line(21.7,20.4); line(16.8,20.4)
        case "terminal":
            rounded(2.4,4.6,19.2,14.8,2.1)
            move(6.2,9); line(9.8,12); line(6.2,15)
            move(12.7,15); line(17.3,15)
        case "circle.grid.2x2.fill":
            for x in [3.4,13.3] as [CGFloat] { for y in [3.4,13.3] as [CGFloat] { rounded(x,y,7.3,7.3,2.2) } }
        case "line.3.horizontal":
            move(4,6); line(20,6); move(4,12); line(20,12); move(4,18); line(15.5,18)
        case "xmark":
            move(5.5,5.5); line(18.5,18.5); move(18.5,5.5); line(5.5,18.5)
        case "ellipsis":
            for x in [5.5,12,18.5] as [CGFloat] { circle(x,12,1.45) }
        case "stop.fill":
            rounded(5.5,5.5,13,13,2.1)
        case "square.and.pencil":
            move(11.5,4.2); line(5.8,4.2); curve(3.7,6.3,4.6,4.2,3.7,5.1); line(3.7,18.2)
            curve(5.8,20.3,3.7,19.4,4.6,20.3); line(17.6,20.3); curve(19.7,18.2,18.8,20.3,19.7,19.4); line(19.7,12.4)
            move(9.4,14.8); line(10.1,11.2); line(18.8,2.5); line(21.4,5.1); line(12.7,13.8); line(9.4,14.8)
        case "plus":
            move(12,4.8); line(12,19.2); move(4.8,12); line(19.2,12)
        case "mic":
            rounded(8.4,3,7.2,12.8,3.6)
            move(5.2,11.3); line(5.2,12.1); curve(12,18.8,5.2,16.3,8,18.8); curve(18.8,12.1,16,18.8,18.8,16.3); line(18.8,11.3)
            move(12,18.8); line(12,21.2); move(8.7,21.2); line(15.3,21.2)
        case "waveform":
            for (x,height) in [(4.2,5.5),(8.1,12.2),(12.0,18.0),(15.9,10.6),(19.8,5.0)] as [(CGFloat, CGFloat)] {
                move(x,12-height/2); line(x,12+height/2)
            }
        case "arrow.up":
            move(12,20); line(12,4.1); move(5.8,10.3); line(12,4.1); line(18.2,10.3)
        case "arrow.down":
            move(12,4); line(12,19.9); move(5.8,13.7); line(12,19.9); line(18.2,13.7)
        case "chevron.right":
            move(8.5,5.5); line(15.5,12); line(8.5,18.5)
        case "chevron.down":
            move(5.5,8.5); line(12,15.5); line(18.5,8.5)
        case "chevron.up":
            move(5.5,15.5); line(12,8.5); line(18.5,15.5)
        case "magnifyingglass":
            circle(10.2,10.2,6.1); move(14.6,14.6); line(20.5,20.5)
        case "bell", "bell.badge":
            move(4.5,17.5); curve(7.1,13,5.9,16,7.1,15); line(7.1,9.5)
            curve(12,4.3,7.1,6.2,9.5,4.3); curve(16.9,9.5,14.5,4.3,16.9,6.2)
            line(16.9,13); curve(19.5,17.5,16.9,15,18.1,16); line(4.5,17.5)
            move(10,20.2); curve(14,20.2,10.7,21.5,13.3,21.5)
            if symbol == "bell.badge" { circle(19.8,4.4,1.5) }
        case "folder":
            move(3.2,6.8); curve(5.2,4.8,3.2,5.6,4,4.8); line(9.3,4.8); line(11.2,7.1); line(18.9,7.1)
            curve(20.9,9.1,20,7.1,20.9,8); line(20.9,17.6)
            curve(18.9,19.6,20.9,18.8,20,19.6); line(5.2,19.6); curve(3.2,17.6,4,19.6,3.2,18.8); line(3.2,6.8)
        case "arrow.clockwise":
            move(20,11.7); curve(15,4.5,20,8.3,18.2,5.4); curve(4.6,10.3,9.5,3,5.6,6.5)
            curve(12,20.2,3.2,15.2,7.7,20.2); curve(19,16.4,15.3,20.2,17.5,18.9)
            move(20.1,4.6); line(20.1,11.7); line(13.7,10.8)
        case "slider.horizontal.3":
            for y in [5.8,12,18.2] as [CGFloat] { move(3.8,y); line(20.2,y) }
            rounded(7.4,3.8,3.2,4,1); rounded(13.4,10,3.2,4,1); rounded(9.6,16.2,3.2,4,1)
        default: break
        }
        return p
    }
}
