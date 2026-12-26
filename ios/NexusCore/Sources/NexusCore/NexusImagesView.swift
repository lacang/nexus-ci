import SwiftUI
import Foundation
import ImageIO
#if os(iOS)
import UIKit
import PhotosUI
#elseif canImport(AppKit)
import AppKit
#endif

struct NexusImagesView: View {
    @AppStorage("nexus.image.endpoint") private var endpoint=""
    @AppStorage("nexus.image.editsEndpoint") private var editsEndpoint=""
    @AppStorage("nexus.image.model") private var imageModel=""
    @AppStorage("nexus.image.size") private var defaultSize="auto"
    @AppStorage("nexus.image.quality") private var defaultQuality="auto"
    @AppStorage("nexus.image.count") private var defaultCount=1
    @AppStorage("nexus.image.favorites") private var favoriteString=""
    @State private var apiKey=""
    @State private var draftEndpoint=""
    @State private var draftEdits=""
    @State private var draftModel=""
    @State private var configError:String?
    @State private var query=""
    @State private var category="全部"
    @State private var filter="全部"
    @State private var selected:NexusImageTemplate?
    @State private var previous:NexusGeneratedImage?
    @State private var showConfig=false
    @State private var descriptionText=""
    @State private var dictating=false
    @State private var history=[NexusGeneratedImage]()
    private var favorites:Set<String> { Set(favoriteString.split(separator:",").map(String.init)) }
    private var options:NexusImageOptions { NexusImageOptions(size:defaultSize,quality:defaultQuality,count:defaultCount).normalized }
    private var templates:[NexusImageTemplate] {
        let recent=Set(history.prefix(30).map(\.templateID))
        let featured:Set<String>=["00-02","01-00","01-03","03-00","03-01","03-03","04-00","05-02","06-01","10-00","10-02","12-03","12-04"]
        return NexusImageCatalog.all.filter {
            (category=="全部" || $0.category==category)
            && (filter != "收藏" || favorites.contains($0.id))
            && (filter != "最近" || recent.contains($0.id))
            && (filter != "精选" || featured.contains($0.id))
            && (query.isEmpty || ($0.name+$0.category+$0.prompt).localizedCaseInsensitiveContains(query))
        }
    }
    private var visibleHistory:[NexusGeneratedImage] {
        history.filter { query.isEmpty || ($0.templateName+$0.subject+$0.prompt).localizedCaseInsensitiveContains(query) }
    }
    private var legacy:[NexusImageTemplate] {
        let free=NexusImageTemplate(id:"free",category:"创作",name:"自由创作",symbol:"photo",prompt:"")
        return (NexusImageCatalog.all+[free]).filter { FileManager.default.fileExists(atPath:NexusImageEditor.legacyFile($0.id).path) }
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack {
                        ForEach(["全部","精选","收藏","最近","历史"],id:\.self) { value in
                            Button { filter=value;Haptics.tick() } label: {
                                Text(value).font(.subheadline.weight(filter==value ? .semibold:.regular)).padding(.horizontal,15).padding(.vertical,9)
                                    .background(filter==value ? Color.nexusAccent.opacity(0.16):Color.chatFill,in:Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(filter==value ? [.isSelected]:[])
                        }
                    }
                }
                if filter=="历史" {
                    historyContent
                } else {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack {
                            ForEach(["全部"]+Array(Set(NexusImageCatalog.all.map(\.category))).sorted(),id:\.self) { value in
                                Button { category=value } label: {
                                    Text(value).font(.footnote).padding(.horizontal,12).padding(.vertical,7)
                                        .background(category==value ? Color.nexusAccent.opacity(0.14):Color.chatFill,in:Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if templates.isEmpty { Text("没有符合条件的创作方案。").font(.footnote).foregroundStyle(.secondary) }
                    LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12) {
                        ForEach(templates) { item in card(item) }
                    }
                }
            }.padding(16)
        }
        .safeAreaInset(edge:.bottom) {
            HStack {
                TextField("描述一幅图像",text:$descriptionText,axis:.vertical).lineLimit(1...4).textFieldStyle(.plain)
                #if os(iOS)
                Button { dictating=true } label: { Image(systemName:"mic").frame(width:35,height:44) }
                    .sheet(isPresented:$dictating) { NexusDictationSheet { descriptionText += $0 } }
                #endif
                Button { previous=nil;selected=NexusImageTemplate(id:"free",category:"创作",name:"自由创作",symbol:"photo",prompt:"") } label: {
                    Image(systemName:"arrow.up.circle.fill").font(.title)
                }.disabled(descriptionText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(.horizontal,16).padding(.vertical,3).nexusGlass(radius:26).padding(.horizontal,15)
        }
        .navigationTitle("图像工坊")
        #if os(iOS)
        .searchable(text:$query,placement:.navigationBarDrawer(displayMode:.automatic),prompt:"搜索创作方案")
        #else
        .searchable(text:$query,prompt:"搜索创作方案")
        #endif
        .toolbar {
            ToolbarItem(placement:.primaryAction) {
                Button {
                    draftEndpoint=endpoint;draftEdits=editsEndpoint;draftModel=imageModel
                    apiKey=KeychainStore.load(key:"nexus_image_key") ?? "";configError=nil;showConfig=true
                } label:{ Image(systemName:"slider.horizontal.3") }.accessibilityLabel("配置图像服务")
            }
        }
        .onAppear { history=NexusImageHistory.list() }
        .sheet(item:$selected,onDismiss:{ previous=nil;history=NexusImageHistory.list() }) { item in
            NexusImageEditor(template:item,endpoint:endpoint,editsEndpoint:editsEndpoint,modelName:imageModel,initial:descriptionText,defaults:options,previous:previous)
        }
        .sheet(isPresented:$showConfig,onDismiss:{apiKey=""}) { configuration }
    }
    private var configuration: some View {
        NavigationStack {
            Form {
                Section("OpenAI 兼容图像服务") {
                    TextField("HTTPS images/generations 地址",text:$draftEndpoint).autocorrectionDisabled().onChange(of:draftEndpoint) { _ in apiKey="" }
                    TextField("HTTPS images/edits 地址（可选）",text:$draftEdits).autocorrectionDisabled().onChange(of:draftEdits) { _ in apiKey="" }
                    TextField("模型 ID",text:$draftModel)
                    SecureField("API Key",text:$apiKey)
                    if let configError { Text(configError).foregroundStyle(.red) }
                    Text("仅在你明确按下生成时访问该服务。参考图只会发送给你填写的编辑接口。可能产生费用；未提供定价时不猜测价格。").font(.caption)
                }
                Section("默认创作参数") {
                    Picker("尺寸",selection:$defaultSize) { ForEach(NexusImageOptions.sizes,id:\.self) { Text($0=="auto" ? "服务默认":$0).tag($0) } }
                    Picker("清晰度",selection:$defaultQuality) { ForEach(NexusImageOptions.qualities,id:\.self) { Text($0=="auto" ? "服务默认":$0).tag($0) } }
                    Stepper("每次 \(defaultCount) 张",value:$defaultCount,in:1...3)
                }
                Section {
                    Button("保存配置") {
                        let clean=draftEndpoint.trimmingCharacters(in:.whitespacesAndNewlines)
                        let edits=draftEdits.trimmingCharacters(in:.whitespacesAndNewlines)
                        guard NexusImageRequest.endpoint(clean) != nil,edits.isEmpty || NexusImageRequest.sameOrigin(clean,edits),!draftModel.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                            configError="请输入有效 HTTPS 地址、模型 ID；编辑端点须同源，避免 API Key 被发送到不同服务。";return
                        }
                        endpoint=clean;editsEndpoint=edits;imageModel=draftModel
                        if apiKey.isEmpty { KeychainStore.delete(key:"nexus_image_key") }
                        else { KeychainStore.save(apiKey,key:"nexus_image_key") }
                        showConfig=false
                    }
                }
            }.navigationTitle("图像服务").toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { showConfig=false } } }
        }
    }
    private var historyContent: some View {
        VStack(alignment:.leading,spacing:12) {
            if visibleHistory.isEmpty && legacy.isEmpty { Text("还没有生成作品。").foregroundStyle(.secondary) }
            LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12) {
                ForEach(visibleHistory) { record in
                    Button {
                        previous=record
                        selected=NexusImageCatalog.all.first(where:{$0.id==record.templateID}) ?? NexusImageTemplate(id:record.templateID,category:"创作",name:record.templateName,symbol:"photo",prompt:record.prompt)
                    } label:{
                        VStack(alignment:.leading,spacing:6) {
                            if let url=NexusImageHistory.imageURL(record) { ImageFilePreview(url:url).frame(height:155).clipped().clipShape(RoundedRectangle(cornerRadius:18)) }
                            Text(record.templateName).font(.footnote.weight(.semibold)).lineLimit(1)
                            Text(record.created.formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.buttonStyle(.plain)
                }
            }
            if !legacy.isEmpty {
                Text("旧版作品").font(.headline)
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12) {
                    ForEach(legacy) { item in
                        VStack(alignment:.leading) {
                            ImageFilePreview(url:NexusImageEditor.legacyFile(item.id)).frame(height:145).clipped().clipShape(RoundedRectangle(cornerRadius:18))
                            ShareLink(item:NexusImageEditor.legacyFile(item.id)) { Label(item.name,systemImage:"square.and.arrow.up").font(.caption) }
                        }
                    }
                }
            }
        }
    }
    private func card(_ item:NexusImageTemplate) -> some View {
        ZStack(alignment:.topTrailing) {
            Button {
                previous=nil;selected=item;Haptics.tick()
            } label: {
                Color.chatFill.aspectRatio(0.81,contentMode:.fit).overlay {
                    #if os(iOS)
                    if let sample=SampleAtlas.get(item.id) { Image(uiImage:sample).resizable().scaledToFill() }
                    else { Text("示例图待补").font(.caption).foregroundStyle(.secondary) }
                    #else
                    Text("示例图仅移动端资源").font(.caption).foregroundStyle(.secondary)
                    #endif
                }.clipped()
                .overlay(LinearGradient(colors:[.clear,.clear,.black.opacity(0.62)],startPoint:.top,endPoint:.bottom))
                .overlay(alignment:.bottomLeading) { Text(item.name).font(.subheadline.bold()).foregroundStyle(.white).padding(13) }
                .overlay(alignment:.topLeading) {
                    if item.id.hasPrefix("12-") { Text("静态示意").font(.caption2.weight(.medium)).padding(6).foregroundStyle(.white).background(.black.opacity(0.36),in:Capsule()).padding(6) }
                }
                .clipShape(RoundedRectangle(cornerRadius:22))
            }.buttonStyle(.plain).accessibilityLabel(item.name)
            Button {
                var f=favorites
                if f.contains(item.id) {f.remove(item.id)} else {f.insert(item.id)}
                favoriteString=f.sorted().joined(separator:",");Haptics.tick()
            } label:{Image(systemName:favorites.contains(item.id) ? "heart.fill":"heart").foregroundStyle(.white).frame(width:40,height:40).background(.black.opacity(0.24),in:Circle())}
                .buttonStyle(.plain).padding(7).accessibilityLabel(favorites.contains(item.id) ? "取消收藏":"收藏")
        }
    }
}

private final class ImageThumb: NSObject { let value:CGImage;init(_ image:CGImage){value=image} }
private enum ImageThumbCache { static let cache=NSCache<NSString,ImageThumb>() }
private struct ImageFilePreview:View {
    let url:URL
    var fit=false
    @State private var image:Image?
    init(url:URL,fit:Bool=false){self.url=url;self.fit=fit}
    var body:some View {
        Color.chatFill.overlay {
            if let image {
                if fit {image.resizable().scaledToFit()}
                else {image.resizable().scaledToFill()}
            } else { Text("图像未加载").font(.caption).foregroundStyle(.secondary) }
        }.clipped().task(id:url) {
            let stamp=(try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            let key=(url.path+"#"+String(stamp)) as NSString
            let cg:CGImage
            if let hit=ImageThumbCache.cache.object(forKey:key){cg=hit.value}
            else {
                guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),
                      let decoded=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:540] as CFDictionary) else { return }
                cg=decoded; ImageThumbCache.cache.totalCostLimit=24*1024*1024
                ImageThumbCache.cache.setObject(ImageThumb(cg),forKey:key,cost:cg.bytesPerRow*cg.height)
            }
            #if os(iOS)
            image=Image(uiImage:UIImage(cgImage:cg))
            #elseif canImport(AppKit)
            image=Image(nsImage:NSImage(cgImage:cg,size:.zero))
            #endif
        }
    }
}

struct NexusImageEditor:View {
    let template:NexusImageTemplate
    let endpoint:String
    let editsEndpoint:String
    let modelName:String
    @State private var subject=""
    @State private var prompt=""
    @State private var options=NexusImageOptions()
    @State private var busy=false
    @State private var results=[NexusGeneratedImage]()
    @State private var referenceImages=[Data]()
    @State private var mask:Data?
    @State private var error:String?
    @State private var status:String?
    @State private var generation:Task<Void,Never>?
    @State private var runID=UUID()
    @State private var loadingReferences=false
    @State private var loadingMask=false
    @State private var referenceToken=UUID()
    #if os(iOS)
    @State private var photoItems=[PhotosPickerItem]()
    @State private var maskItem:PhotosPickerItem?
    #endif
    @Environment(\.dismiss) private var dismiss
    init(template:NexusImageTemplate,endpoint:String,editsEndpoint:String="",modelName:String,initial:String="",defaults:NexusImageOptions=NexusImageOptions(),previous:NexusGeneratedImage?=nil) {
        self.template=template;self.endpoint=endpoint;self.editsEndpoint=editsEndpoint;self.modelName=modelName
        _subject=State(initialValue:previous?.subject ?? initial);_prompt=State(initialValue:previous?.prompt ?? template.prompt)
        _options=State(initialValue:(previous?.options ?? defaults).normalized);_results=State(initialValue:previous.map{[$0]} ?? [])
    }
    static func legacyFile(_ id:String)->URL {
        let dir=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!
            .appendingPathComponent("NexusGeneratedImages",isDirectory:true)
        return dir.appendingPathComponent(id+".png")
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    TextField("描述你的主体",text:$subject,axis:.vertical).textFieldStyle(.roundedBorder).disabled(busy)
                    Text("方案提示词").font(.headline)
                    TextEditor(text:$prompt).frame(height:145).padding(8).nexusGlass(radius:14).disabled(busy)
                    parameters.disabled(busy)
                    referenceSection.disabled(busy)
                    if !results.isEmpty {
                        ForEach(results) { record in
                            if let url=NexusImageHistory.imageURL(record) {
                                ImageFilePreview(url:url,fit:true).frame(height:270).clipped().clipShape(RoundedRectangle(cornerRadius:18))
                                HStack {
                                    ShareLink(item:url) { Label("保存或分享",systemImage:"square.and.arrow.up") }
                                    Spacer()
                                    Button("以此图继续修改") { useReference(url) }.disabled(busy || editsEndpoint.isEmpty)
                                }.font(.footnote)
                            }
                        }
                    }
                    if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    if busy {
                        HStack { ProgressView();Text("等待服务商返回，本机不会虚构进度");Spacer();Button("停止等待",role:.cancel){stop()} }
                            .font(.footnote)
                    } else {
                        Button { start() } label: {
                            Text(results.isEmpty ? (referenceImages.isEmpty ? "生成图像":"编辑图像"):"再次生成").frame(maxWidth:.infinity)
                        }.buttonStyle(.borderedProminent)
                            .disabled(loadingReferences || loadingMask || (subject+prompt).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                    Text("预计费用：未配置服务商价格。将提交 \(options.normalized.count) 张，实际返回和计费以服务商为准。").font(.caption2).foregroundStyle(.secondary)
                }.padding(18)
            }.navigationTitle(template.name).toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { if busy { stop() };dismiss() } } }
            .onDisappear { if busy { stop() };referenceToken=UUID() }
        }
    }
    private var parameters: some View {
        VStack(alignment:.leading,spacing:8) {
            Picker("比例 / 分辨率",selection:$options.size) {
                ForEach(NexusImageOptions.sizes,id:\.self) { Text($0=="auto" ? "服务默认":$0).tag($0) }
            }
            Picker("清晰度",selection:$options.quality) {
                ForEach(NexusImageOptions.qualities,id:\.self) { Text($0=="auto" ? "服务默认":$0).tag($0) }
            }
            Stepper("生成数量 \(options.count) 张",value:$options.count,in:1...3)
        }.padding(10).nexusGlass(radius:15)
    }
    private var referenceSection: some View {
        VStack(alignment:.leading,spacing:9) {
            Text("参考图 / 局部修改").font(.headline)
            #if os(iOS)
            if !editsEndpoint.isEmpty {
                PhotosPicker(selection:$photoItems,maxSelectionCount:4,matching:.images) {
                    Label("选择参考图（最多 4 张）",systemImage:"photo.on.rectangle")
                }.onChange(of:photoItems) { _,items in loadReferences(items) }
                if referenceImages.count==1 {
                    PhotosPicker(selection:$maskItem,matching:.images) { Label(mask==nil ? "选择透明 PNG 遮罩（可选）":"更换遮罩",systemImage:"square.dashed") }
                        .onChange(of:maskItem) { _,item in
                            guard let item else {loadingMask=false;return}
                            let token=referenceToken
                            loadingMask=true
                            Task {
                                let bytes=try? await item.loadTransferable(type:Data.self)
                                guard referenceToken==token,maskItem==item else {return}
                                loadingMask=false;mask=nil
                                guard referenceImages.count==1,!busy,let bytes,
                                      let png=NexusImageService.png(bytes,thumbnailLimit:1536),png.count<=8*1024*1024 else {
                                    error="无法读取这张遮罩。";return
                                }
                                guard NexusImageService.maskCompatible(png,reference:referenceImages[0]) else {
                                    error="遮罩需要与参考图尺寸相同，且具有透明通道。";return
                                }
                                mask=png
                            }
                        }
                    if mask != nil {Button("移除遮罩"){mask=nil;maskItem=nil}}
                }
            }
            #endif
            if editsEndpoint.isEmpty { Text("尚未配置兼容的 images/edits 接口，文生图仍可使用。").font(.caption).foregroundStyle(.secondary) }
            if loadingReferences || loadingMask { ProgressView("读取所选图片") }
            if !referenceImages.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack { ForEach(Array(referenceImages.enumerated()),id:\.offset) { _,data in
                        if let image=nexusImageFromData(data) { image.resizable().scaledToFill().frame(width:65,height:65).clipped().clipShape(RoundedRectangle(cornerRadius:10)) }
                    } }
                }
                Button("清除参考图与遮罩") { referenceToken=UUID();loadingReferences=false;loadingMask=false;referenceImages=[];mask=nil
                    #if os(iOS)
                    photoItems=[];maskItem=nil
                    #endif
                }.font(.caption)
            }
        }.padding(10).nexusGlass(radius:15)
    }
    #if os(iOS)
    private func loadReferences(_ items:[PhotosPickerItem]) {
        let token=UUID();referenceToken=token;loadingReferences=true;loadingMask=false;mask=nil;maskItem=nil
        Task {
            var decoded=[Data]()
            for item in items.prefix(4) {
                guard let bytes=try? await item.loadTransferable(type:Data.self),
                      let png=NexusImageService.png(bytes,thumbnailLimit:1536),png.count<=8*1024*1024 else {continue}
                decoded.append(png)
            }
            guard referenceToken==token,!busy else {return}
            loadingReferences=false;mask=nil;maskItem=nil
            if decoded.count != items.count {
                referenceImages=[];error="有参考图未能读取，已清空本次选择。请重新选择。"
            } else {referenceImages=decoded}
        }
    }
    #endif
    private func useReference(_ url:URL) {
        guard let data=try? Data(contentsOf:url),let png=NexusImageService.png(data,thumbnailLimit:1536),png.count<=8*1024*1024 else {
            error="无法读取上一张作品作为参考图。";return
        }
        referenceToken=UUID();loadingReferences=false;loadingMask=false;referenceImages=[png];mask=nil
        #if os(iOS)
        maskItem=nil
        #endif
        status="已加入参考图，只有再次点击生成才会发送。"
    }
    @MainActor private func start() {
        guard !busy,!loadingReferences,!loadingMask else {return}
        let token=UUID();runID=token;busy=true;error=nil;status=nil
        let subjectText=subject,promptText=prompt,settings=options.normalized,isEdit = !referenceImages.isEmpty
        let full=[subjectText,promptText].filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.joined(separator:"\n")
        let refs=referenceImages,selectedMask=mask
        generation=Task {
            defer { if runID==token {busy=false;generation=nil} }
            do {
                let key=KeychainStore.load(key:"nexus_image_key") ?? ""
                let request=try NexusImageRequest.make(generations:endpoint,edits:editsEndpoint,model:modelName,key:key,prompt:full,options:settings,references:refs,mask:selectedMask)
                let outputs=try await NexusImageService.generate(request,maximum:settings.count)
                try Task.checkCancellation()
                guard runID==token else {return}
                var made=[NexusGeneratedImage]()
                for data in outputs {
                    try Task.checkCancellation()
                    let record=NexusGeneratedImage(id:UUID(),created:Date(),templateID:template.id,templateName:template.name,subject:subjectText,prompt:promptText,modelName:modelName,options:settings,isEdit:isEdit)
                    try NexusImageHistory.save(data,record:record);made.append(record);results=made
                }
                guard runID==token else {return}
                results=made
                status=made.count==settings.count ? "已保存 \(made.count) 张作品。":"服务商返回 \(made.count) 张，已保存；请求数量 \(settings.count) 张。"
                Haptics.success()
            } catch is CancellationError {
                // Stop never reports a server-side cancellation receipt that we did not receive.
            } catch {
                guard runID==token else {return}
                self.error=(error as? NexusImageRequestError)?.errorDescription ?? "图像请求或本机保存未完成，请检查服务配置和网络。"
            }
        }
    }
    @MainActor private func stop() {
        runID=UUID();generation?.cancel();generation=nil;busy=false
        status="已停止本机等待。服务商未确认取消，可能仍继续处理或计费。";Haptics.tick()
    }
}

#if os(iOS)
private enum SampleAtlas {
    static let atlases=NSCache<NSString,UIImage>()
    static let tiles=NSCache<NSString,UIImage>()
    static func get(_ id:String)->UIImage? {
        if let hit=tiles.object(forKey:id as NSString){return hit}
        guard let i=NexusImageCatalog.all.firstIndex(where:{$0.id==id}),i<128 else{return nil}
        let name="atlas"+String(i/20)
        let atlas:UIImage?
        if let cached=atlases.object(forKey:name as NSString){atlas=cached}
        else if let url=Bundle.main.url(forResource:name,withExtension:"jpg"),let value=UIImage(contentsOfFile:url.path){
            atlas=value;atlases.countLimit=6;atlases.setObject(value,forKey:name as NSString)
        }else{atlas=nil}
        guard let cg=atlas?.cgImage,let tile=cg.cropping(to:CGRect(x:i%4*240+7,y:i%20/4*240+8,width:226,height:224))else{return nil}
        let result=UIImage(cgImage:tile);tiles.countLimit=60;tiles.setObject(result,forKey:id as NSString);return result
    }
}
#endif
