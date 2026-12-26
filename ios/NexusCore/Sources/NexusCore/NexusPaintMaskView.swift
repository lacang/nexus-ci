#if canImport(ImageIO)
import SwiftUI
import ImageIO

/// Purely local editor. Replacing an existing mask requires explicit confirmation.
struct NexusPaintMaskView:View {
    let reference:Data
    let replacing:Bool
    let apply:(Data)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var strokes:[NexusPaintMask.Stroke]=[]
    @State private var active:[CGPoint]=[]
    @State private var diameter:CGFloat=0.08
    @State private var image:CGImage?
    @State private var dims:CGSize = .zero
    @State private var error:String?
    @State private var confirm=false
    @State private var saving=false
    @State private var used=0
    var body:some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:12){
                Text("在图上涂出要修改的地方。红色覆盖区会变为透明，其余区域保留。只画遮罩，不发送图片。")
                    .font(.footnote)
                if let image {
                    GeometryReader{g in
                        let scale=min(g.size.width/dims.width,g.size.height/dims.height)
                        let size=CGSize(width:dims.width*scale,height:dims.height*scale)
                        ZStack{
                            Image(decorative:image,scale:1).resizable()
                            Canvas{ctx,area in
                                for s in strokes {draw(s.samples,diameter:s.diameter,area:area,context:ctx)}
                                draw(active,diameter:diameter,area:area,context:ctx)
                            }.allowsHitTesting(false)
                        }
                        .frame(width:size.width,height:size.height).clipped().contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:0).onChanged{v in
                            guard !saving,strokes.count<NexusPaintMask.maxStrokes,
                                  used+active.count<NexusPaintMask.maxSamples,size.width>0,size.height>0 else{return}
                            let point=CGPoint(x:min(1,max(0,v.location.x/size.width)),y:min(1,max(0,v.location.y/size.height)))
                            if let last=active.last,abs(last.x-point.x)*size.width+abs(last.y-point.y)*size.height<1 {return}
                            active.append(point)
                        }.onEnded{_ in
                            guard !active.isEmpty else{return}
                            strokes.append(.init(diameter:diameter,samples:active));used+=active.count;active=[]
                        })
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }else if error==nil{ProgressView("加载参考图…")}
                Text("笔刷直径：短边的 \(Int((diameter*100).rounded()))%").font(.footnote)
                Slider(value:$diameter,in:0.02...0.30,step:0.01).disabled(!active.isEmpty || saving)
                    .accessibilityLabel("笔刷直径")
                HStack{
                    Button("撤销一笔"){if let s=strokes.popLast(){used-=s.samples.count}}
                        .disabled(strokes.isEmpty || saving)
                    Button("清空草稿"){strokes=[];active=[];used=0}.disabled(strokes.isEmpty || saving)
                    Spacer();Text("\(strokes.count) 笔").font(.caption)
                }
                if used>=NexusPaintMask.maxSamples || strokes.count>=NexusPaintMask.maxStrokes {
                    Text("已达到本次笔画上限。可撤销或保存现有笔画。").font(.caption)
                }
                if let error {Text(error).font(.footnote).foregroundStyle(.red)}
            }
            .padding().navigationTitle("画局部遮罩")
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(saving)}
                ToolbarItem(placement:.confirmationAction){
                    Button(saving ? "制作中…":"使用遮罩"){
                        if replacing {confirm=true}else{Task{await save()}}
                    }.disabled(strokes.isEmpty || saving || image==nil)
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .confirmationDialog("用这次笔画替换原有遮罩？",isPresented:$confirm,titleVisibility:.visible){
            Button("替换遮罩"){Task{await save()}}
            Button("保留原遮罩",role:.cancel){}
        }
        .task {
            guard let size=NexusImageCanvas.sourceSize(reference),size.0<=4096,size.1<=4096,size.0*size.1<=8_000_000,
                  let src=NexusImageService.safeImageSource(reference),
                  let preview=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1024] as CFDictionary)
            else{error="无法安全读取参考图，原图和原遮罩均未修改。";return}
            dims=CGSize(width:CGFloat(size.0),height:CGFloat(size.1));image=preview
        }
    }
    private func draw(_ samples:[CGPoint],diameter:CGFloat,area:CGSize,context:GraphicsContext) {
        guard let origin=samples.first else{return}
        let w=diameter*min(area.width,area.height)
        func point(_ p:CGPoint)->CGPoint{CGPoint(x:p.x*area.width,y:p.y*area.height)}
        let first=point(origin),tint=GraphicsContext.Shading.color(.red.opacity(0.56))
        if samples.count==1 {context.fill(Path(ellipseIn:CGRect(x:first.x-w/2,y:first.y-w/2,width:w,height:w)),with:tint);return}
        var path=Path();path.move(to:first);for p in samples.dropFirst(){path.addLine(to:point(p))}
        context.stroke(path,with:tint,style:StrokeStyle(lineWidth:w,lineCap:.round,lineJoin:.round))
    }
    @MainActor private func save() async {
        guard !saving,!strokes.isEmpty else{return};saving=true;defer{saving=false}
        let width=Int(dims.width),height=Int(dims.height),selected=strokes,original=reference
        do {
            let mask=try await Task.detached(priority:.userInitiated){
                let mask=try NexusPaintMask.make(width:width,height:height,strokes:selected)
                guard NexusImageService.maskCompatible(mask,reference:original) else{throw NexusImageRequestError.invalidImage}
                return mask
            }.value
            if !Task.isCancelled {apply(mask);dismiss()}
        }catch{self.error="遮罩没有通过尺寸或透明度检查。请加粗一笔再试；原遮罩仍保留。"}
    }
}
#endif
