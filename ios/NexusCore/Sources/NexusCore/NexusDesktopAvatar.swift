#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers
import Foundation

/// A desktop host can show the same native rig without constructing AppModel, logging in,
/// opening network sockets, or inventing a remote agent status.
public struct NexusDesktopAvatar:View {
    @AppStorage("dot.face") private var appearance=Data()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var studio=false
    @State private var preview:DotMood?
    @State private var replay=0
    @State private var importingStatus=false
    @State private var statusURL:URL?
    @State private var status:NexusDesktopPresence?
    @State private var statusReadError:String?
    private var observedMood:DotMood? {status.flatMap{DotMood(rawValue:$0.state)}}
    public init(){}
    public var body:some View {
        VStack(spacing:6){
            let p=Persona.read(appearance)
            DotFace(preview:p,mood:preview ?? observedMood ?? .idle,connectionOnline:preview==nil ? status?.online:nil,replayToken:replay)
                .frame(minWidth:140,maxWidth:320,minHeight:140,maxHeight:320)
                .accessibilityHidden(true)
            Text(p.name).font(.headline).lineLimit(1)
            Text(preview.map{"本机动作预览 · "+$0.previewTitle} ?? observedMood.map{"本机状态文件 · "+$0.previewTitle} ?? (statusURL==nil ? "本机桌面角色 · 未连接智能体状态":"本机状态文件未更新或不可用"))
                .font(.caption).foregroundStyle(.secondary)
            HStack{
                Button("编辑形象"){studio=true}
                Menu("状态来源") {
                    Button("选择本机状态 JSON"){importingStatus=true}
                    if statusURL != nil {Button("断开文件"){statusURL=nil;status=nil;statusReadError=nil}}
                }
                Menu("预览动作"){
                    Button("结束预览"){preview=nil}
                    Divider()
                    ForEach(DotMood.allCases,id:\.self){m in
                        Button(m.previewTitle){preview=m;replay+=1}
                    }
                }
            }
            if let statusURL {Text("已选择："+statusURL.lastPathComponent+"（文件活动由本机生产者负责）").font(.caption2).foregroundStyle(.secondary)
                if let statusReadError {Text(statusReadError).font(.caption2).foregroundStyle(.secondary)}
            }
            if reduced {Text("已跟随系统减少动态效果").font(.caption2).foregroundStyle(.secondary)}
        }
        .padding(12)
        .fileImporter(isPresented:$importingStatus,allowedContentTypes:[.json],allowsMultipleSelection:false){result in
            switch result {
            case .success(let urls):status=nil;statusReadError=nil;statusURL=urls.first
            case .failure:statusReadError="未能选择状态文件。"
            }
        }
        .task(id:statusURL) {
            guard let selected=statusURL else{return}
            let access=selected.startAccessingSecurityScopedResource()
            defer{if access{selected.stopAccessingSecurityScopedResource()}}
            var last:NexusDesktopPresence?
            while !Task.isCancelled {
                let observed=await NexusDesktopPresence.read(selected)
                guard !Task.isCancelled else{return}
                if let observed,let valid=observed.accept(after:last) {
                    last=valid;status=valid;statusReadError=nil
                }else{status=nil;statusReadError="仅在文件有新鲜有效记录时更新角色。"}
                do {try await Task.sleep(nanoseconds:1_000_000_000)}catch{return}
            }
        }
        .sheet(isPresented:$studio){
            NavigationStack {FaceStudio(model:nil)}.frame(minWidth:460,minHeight:620)
        }
    }
}
#endif
