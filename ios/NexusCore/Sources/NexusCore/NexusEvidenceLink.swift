import SwiftUI

/// Metadata may contain a filesystem path or a non-web app URL. Never label those as an external web link.
struct NexusEvidenceLink: View {
    let raw:String
    @Environment(\.openURL) private var openURL
    @State private var failed=false
    static func webURL(_ raw:String)->URL? {
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains("\\"), value.rangeOfCharacter(from:.controlCharacters)==nil,
              let c=URLComponents(string:value), let scheme=c.scheme?.lowercased(),
              ["https","http"].contains(scheme), let host=c.host, !host.isEmpty,
              c.user==nil,c.password==nil else {return nil}
        return c.url
    }
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            if let url=Self.webURL(raw), let host=url.host {
                Button {
                    failed=false
                    openURL(url) { accepted in if !accepted {failed=true} }
                } label: {Label("在浏览器打开 "+host,systemImage:"arrow.up.right.square")}
                    .buttonStyle(.borderless).font(NexusFont.caption)
                if failed {Text("系统未能打开此链接，可复制后自行检查。").font(NexusFont.caption).foregroundStyle(Color.nexusWarning)}
            } else {Text("这是路径或非网页地址，可复制；不能直接在浏览器打开。").font(NexusFont.caption).foregroundStyle(.secondary)}
        }.onChange(of:raw) { _ in failed=false }
    }
}
