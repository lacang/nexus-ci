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
        "folder", "arrow.clockwise", "slider.horizontal.3", "gearshape", "bubble.left",
        "paperclip", "photo", "camera", "doc", "doc.on.doc", "square.and.arrow.up",
        "lock", "lock.fill", "lock.shield", "lock.open", "checkmark", "chevron.left",
        "desktopcomputer", "laptopcomputer", "server.rack", "network", "globe",
        "checklist", "cpu", "clock", "archivebox", "trash", "star", "book", "sparkles",
        "arrow.down.circle", "arrow.up.right.square", "point.3.connected.trianglepath.dotted"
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
        case "gearshape":
            let radius: [CGFloat] = [8.2,8.2,10.0,10.0]
            for i in 0..<32 {
                let angle = -Double.pi/2 + Double(i)*Double.pi/16
                let r = radius[i % 4]
                let x = 12 + r * CGFloat(cos(angle)), y = 12 + r * CGFloat(sin(angle))
                if i == 0 { move(x,y) } else { line(x,y) }
            }
            p.closeSubpath(); circle(12,12,3.2)
        case "bubble.left":
            move(5.1,4.5); line(18.9,4.5); curve(21,6.6,20.1,4.5,21,5.4); line(21,14.2)
            curve(18.9,16.3,21,15.4,20.1,16.3); line(9.2,16.3); line(4.7,20.2); line(5.5,16.3)
            curve(3,14.2,4.1,16.3,3,15.4); line(3,6.6); curve(5.1,4.5,3,5.4,3.9,4.5); p.closeSubpath()
        case "paperclip":
            move(8.2,14.7); line(15.4,7.5); curve(19.0,11.0,18.0,4.9,21.6,8.4)
            line(9.4,20.4); curve(3.1,14.1,5.2,24.5,-1.0,18.3); line(13.6,3.6)
            move(8.1,14.7); curve(11.0,17.6,6.1,16.7,9.0,19.5); line(17.2,11.4)
        case "photo":
            rounded(3,3.7,18,16.6,2.4); circle(8.6,9.0,1.7)
            move(4.5,17.3); line(9.4,12.5); line(12.3,15.3); line(15.9,11.8); line(20.4,16.3)
        case "camera":
            move(3.3,6.6); line(7.0,6.6); line(8.5,4.1); line(15.5,4.1); line(17,6.6); line(20.7,6.6)
            curve(22,7.9,21.4,6.6,22,7.2); line(22,18.5); curve(20.5,20,22,19.4,21.4,20)
            line(3.5,20); curve(2,18.5,2.6,20,2,19.4); line(2,7.9); curve(3.3,6.6,2,7.2,2.6,6.6)
            circle(12,13.3,4)
        case "doc":
            move(6,2.8); line(14.6,2.8); line(20,8.3); line(20,19.5); curve(18.2,21.3,20,20.6,19.3,21.3)
            line(6,21.3); curve(4.2,19.5,4.9,21.3,4.2,20.6); line(4.2,4.6); curve(6,2.8,4.2,3.5,4.9,2.8)
            move(14.3,3); line(14.3,8.7); line(19.8,8.7); move(7.5,12.4); line(16.6,12.4); move(7.5,15.7); line(16.6,15.7)
        case "doc.on.doc":
            rounded(8,7,11.7,14.3,2)
            move(5,17.1); line(4.2,17.1); curve(2.7,15.6,3.3,17.1,2.7,16.4); line(2.7,4.4)
            curve(4.2,2.9,2.7,3.6,3.3,2.9); line(14,2.9); curve(15.5,4.4,14.9,2.9,15.5,3.6)
        case "square.and.arrow.up":
            move(7.8,8.5); line(5.3,8.5); curve(3.2,10.6,4.1,8.5,3.2,9.4); line(3.2,18.9)
            curve(5.3,21,3.2,20.1,4.1,21); line(18.7,21); curve(20.8,18.9,19.9,21,20.8,20.1)
            line(20.8,10.6); curve(18.7,8.5,20.8,9.4,19.9,8.5); line(16.2,8.5)
            move(12,14.7); line(12,2.8); move(7.7,7.1); line(12,2.8); line(16.3,7.1)
        case "lock", "lock.fill", "lock.open":
            rounded(4.4,10,15.2,11.1,2.3); circle(12,14.9,1.2); move(12,16.1); line(12,17.8)
            if symbol == "lock.open" {
                move(8.2,10); line(8.2,6.8); curve(15.8,6.8,8.2,2.2,15.8,2.2)
            } else {
                move(8.2,10); line(8.2,6.8); curve(15.8,6.8,8.2,2.2,15.8,2.2); line(15.8,10)
            }
        case "lock.shield":
            move(12,2.6); line(20.2,6.0); line(20.2,11.9); curve(12,21.6,20.2,17.2,15.4,20.3)
            curve(3.8,11.9,8.6,20.3,3.8,17.2); line(3.8,6.0); line(12,2.6)
            rounded(8.4,10.1,7.2,6.3,1.2); move(10.1,10.1); line(10.1,8.7); curve(13.9,8.7,10.1,6.3,13.9,6.3); line(13.9,10.1)
        case "checkmark":
            move(4.5,12.3); line(9.6,17.4); line(19.5,6.8)
        case "chevron.left":
            move(15.5,5.5); line(8.5,12); line(15.5,18.5)
        case "desktopcomputer":
            rounded(2.6,3.9,18.8,12.6,1.6); move(12,16.5); line(12,20); move(7,20); line(17,20)
        case "laptopcomputer":
            rounded(4.6,3.5,14.8,13.2,1.6); move(4.6,16.7); line(2.2,20.3); line(21.8,20.3); line(19.4,16.7)
        case "server.rack":
            for y in [3.0,10,17] as [CGFloat] {
                rounded(3.2,y,17.6,4.1,1.3); circle(6,y+2.05,0.5); move(10,y+2.05); line(17.8,y+2.05)
            }
        case "network", "point.3.connected.trianglepath.dotted":
            circle(12,5.5,2.7); circle(5,18,2.7); circle(19,18,2.7)
            move(10.6,7.8); line(6.5,15.7); move(13.4,7.8); line(17.5,15.7); move(7.7,18); line(16.3,18)
        case "globe":
            circle(12,12,9.5)
            move(12,2.5); curve(12,21.5,6,6,6,18); move(12,2.5); curve(12,21.5,18,6,18,18)
            move(2.5,12); line(21.5,12); move(5.1,6.5); curve(18.9,6.5,8.7,8.7,15.3,8.7); move(5.1,17.5); curve(18.9,17.5,8.7,15.3,15.3,15.3)
        case "checklist":
            rounded(4,3.3,16,17.4,2)
            for y in [8.1,15.1] as [CGFloat] { move(7,y); line(8.6,y+1.6); line(11,y-1.3); move(13,y); line(17,y) }
        case "cpu":
            rounded(5.5,5.5,13,13,1.8); rounded(9.2,9.2,5.6,5.6,0.8)
            for t in [8.2,12,15.8] as [CGFloat] {
                move(t,2.5); line(t,5.5); move(t,18.5); line(t,21.5)
                move(2.5,t); line(5.5,t); move(18.5,t); line(21.5,t)
            }
        case "clock":
            circle(12,12,9); move(12,6.1); line(12,12); line(16.1,14.4)
        case "archivebox":
            rounded(3.2,3.5,17.6,5.4,1.5); move(5,8.9); line(5,19); curve(6.7,20.7,5,20,5.7,20.7); line(17.3,20.7); curve(19,19,18.3,20.7,19,20); line(19,8.9); move(9,13); line(15,13)
        case "trash":
            move(3.7,6.6); line(20.3,6.6); move(9,6.6); line(9,3.4); line(15,3.4); line(15,6.6)
            move(6,6.9); line(7,19.2); curve(8.6,20.8,7.1,20.1,7.8,20.8); line(15.4,20.8)
            curve(17,19.2,16.2,20.8,16.9,20.1); line(18,6.9); move(10,10); line(10.5,17.8); move(14,10); line(13.5,17.8)
        case "star":
            for i in 0..<10 {
                let angle = -Double.pi/2 + Double(i)*Double.pi/5
                let r: CGFloat = i % 2 == 0 ? 9.4 : 4.4
                let x = 12+r*CGFloat(cos(angle)), y = 12+r*CGFloat(sin(angle))
                if i == 0 { move(x,y) } else { line(x,y) }
            }
            p.closeSubpath()
        case "book":
            move(12,6); curve(3,4,9.5,4,5.8,3.6); line(3,18); curve(12,20,5.8,17.6,9.5,18)
            curve(21,18,14.5,18,18.2,17.6); line(21,4); curve(12,6,18.2,3.6,14.5,4); line(12,20)
        case "sparkles":
            move(10.4,3); curve(13.6,9.4,10.9,6.7,12.3,8.8); curve(20,12.6,15.4,11.1,17.1,12.1)
            curve(13.6,15.8,17.1,13.1,15.4,14.1); curve(10.4,22,12.3,17.2,10.9,18.6)
            curve(7.2,15.8,9.9,18.6,8.5,17.2); curve(1.4,12.6,5.4,14.1,4.2,13.1)
            curve(7.2,9.4,4.2,12.1,5.4,11.1); curve(10.4,3,8.5,8.8,9.9,6.7)
            move(19.3,2.9); line(19.3,7.3); move(17.1,5.1); line(21.5,5.1)
        case "arrow.down.circle":
            circle(12,12,9.2); move(12,6.3); line(12,17.4); move(7.7,13.1); line(12,17.4); line(16.3,13.1)
        case "arrow.up.right.square":
            move(11,4); line(5.8,4); curve(3.8,6,4.6,4,3.8,4.8); line(3.8,18.2); curve(5.8,20.2,3.8,19.4,4.6,20.2); line(18.2,20.2)
            curve(20.2,18.2,19.4,20.2,20.2,19.4); line(20.2,13); move(12,12); line(20.2,3.8); move(14,3.8); line(20.2,3.8); line(20.2,10)
        default: break
        }
        return p
    }
}
