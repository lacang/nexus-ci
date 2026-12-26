import SwiftUI
import Foundation
import ImageIO
import CryptoKit
#if os(iOS)
import UIKit
import PhotosUI
import Photos
#elseif canImport(AppKit)
import AppKit
#endif

private struct NexusImageProviderProfile:Codable,Identifiable {
    let id:String
    var name:String
    var endpoint:String
    var edits:String
    var model:String
    var pricePerImage:Double?
    var currency:String
    var jobs:NexusImageJobSettings?=nil
    var keyName:String {id=="legacy" ? "nexus_image_key":"nexus_image_key."+id}
}
struct NexusImagesView: View {
    var model:AppModel?=nil
    @AppStorage("nexus.image.endpoint") private var endpoint=""
    @AppStorage("nexus.image.editsEndpoint") private var editsEndpoint=""
    @AppStorage("nexus.image.model") private var imageModel=""
    @AppStorage("nexus.image.size") private var defaultSize="auto"
    @AppStorage("nexus.image.quality") private var defaultQuality="auto"
    @AppStorage("nexus.image.count") private var defaultCount=1
    @AppStorage("nexus.image.pending-jobs.v1") private var pendingJobs=Data()
    @AppStorage("nexus.image.providerProfiles.v1") private var storedProfiles=Data()
    @AppStorage("nexus.image.providerActive.v1") private var activeID="legacy"
    @State private var draftProviderID="legacy"
    @State private var draftProviderName=""
    @State private var draftPrice=""
    @State private var draftCurrency="CNY"
    @State private var draftAsync=false
    @State private var draftJobStatus=""
    @State private var draftJobCancel=""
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
    private var providers:[NexusImageProviderProfile] {
        (try? JSONDecoder().decode([NexusImageProviderProfile].self,from:storedProfiles)).map{ $0.isEmpty ? [legacyProvider]:$0 } ?? [legacyProvider]
    }
    private var legacyProvider:NexusImageProviderProfile {NexusImageProviderProfile(id:"legacy",name:"原有配置",endpoint:endpoint,edits:editsEndpoint,model:imageModel,pricePerImage:nil,currency:"CNY")}
    private var activeProvider:NexusImageProviderProfile {providers.first(where:{$0.id==activeID}) ?? providers[0]}
    private func loadProvider(_ provider:NexusImageProviderProfile) {
        draftProviderID=provider.id;draftProviderName=provider.name;draftEndpoint=provider.endpoint;draftEdits=provider.edits;draftModel=provider.model
        draftPrice=provider.pricePerImage.map{String($0)} ?? "";draftCurrency=provider.currency
        draftAsync=provider.jobs != nil;draftJobStatus=provider.jobs?.statusEndpoint ?? "";draftJobCancel=provider.jobs?.cancelEndpoint ?? ""
        apiKey=KeychainStore.load(key:provider.keyName) ?? "";configError=nil
    }
    private func newProvider() {
        draftProviderID=UUID().uuidString;draftProviderName="";draftEndpoint="";draftEdits="";draftModel=""
        draftPrice="";draftCurrency="CNY";draftAsync=false;draftJobStatus="";draftJobCancel="";apiKey="";configError=nil
    }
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
                if (try? JSONDecoder().decode([String:NexusImagePendingJob].self,from:pendingJobs))?[activeProvider.keyName] != nil {
                    Label("此供应商有未结束或未取回的任务。打开创作方案可主动恢复查询，不会重新提交。",systemImage:"clock.arrow.circlepath").font(.caption).foregroundStyle(.secondary)
                }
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
        .safeAreaInset(edge:.bottom,spacing:0) {
            HStack {
                TextField("描述一幅图像",text:$descriptionText,prompt:Text("描述一幅图像").foregroundColor(Color.nexusTextSecondary),axis:.vertical)
                    .lineLimit(1...4).textFieldStyle(.plain).accessibilityIdentifier("image.composer.prompt")
                #if os(iOS)
                Button { dictating=true } label: { Image(systemName:"mic").frame(width:44,height:44) }
                    .sheet(isPresented:$dictating) { NexusDictationSheet { descriptionText += $0 } }
                #endif
                Button { previous=nil;selected=NexusImageTemplate(id:"free",category:"创作",name:"自由创作",symbol:"photo",prompt:"") } label: {
                    Image(systemName:"arrow.up.circle.fill").font(.title).frame(width:44,height:44)
                }.disabled(descriptionText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(.horizontal,16).padding(.vertical,3).nexusGlass(radius:26)
                .padding(.horizontal,15).padding(.vertical,8)
                // The inset reserves scrolling space; opaque backing prevents
                // a photographic card showing through the input and reduces contrast loss.
                .background { Color.chatPaper.ignoresSafeArea(edges:.bottom) }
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
                    loadProvider(activeProvider);showConfig=true
                } label:{ Image(systemName:"slider.horizontal.3") }.accessibilityLabel("配置图像服务")
            }
        }
        .onAppear { history=NexusImageHistory.list() }
        .sheet(item:$selected,onDismiss:{ previous=nil;history=NexusImageHistory.list() }) { item in
            NexusImageEditor(template:item,endpoint:activeProvider.endpoint,editsEndpoint:activeProvider.edits,modelName:activeProvider.model,initial:descriptionText,defaults:options,previous:previous,model:model,credentialKey:activeProvider.keyName,estimatedUnitPrice:activeProvider.pricePerImage,currency:activeProvider.currency,jobSettings:activeProvider.jobs)
        }
        .sheet(isPresented:$showConfig,onDismiss:{apiKey=""}) { configuration }
    }
    private var configuration: some View {
        NavigationStack {
            Form {
                Section("图像服务配置") {
                    Menu {
                        ForEach(providers) { provider in Button(provider.name){loadProvider(provider)} }
                        Button("添加新供应商") {newProvider()}.disabled(providers.count>=16)
                    }label:{Label(draftProviderName.isEmpty ? "新供应商":draftProviderName,systemImage:"server.rack")}
                    TextField("供应商名称",text:$draftProviderName)
                    Text("当前启用："+activeProvider.name).font(.caption).foregroundStyle(.secondary)
                }
                Section("OpenAI 兼容图像服务") {
                    TextField("HTTPS images/generations 地址",text:Binding(get:{draftEndpoint},set:{draftEndpoint=$0;apiKey=""})).autocorrectionDisabled()
                    TextField("HTTPS images/edits 地址（可选）",text:Binding(get:{draftEdits},set:{draftEdits=$0;apiKey=""})).autocorrectionDisabled()
                    TextField("模型 ID",text:$draftModel)
                    SecureField("API Key",text:$apiKey)
                    if let configError { Text(configError).foregroundStyle(.red) }
                    Text("仅在你明确按下生成时访问该服务。参考图只会发送给你填写的编辑接口。可能产生费用；未提供定价时不猜测价格。").font(.caption)
                }
                Section("可选异步任务协议") {
                    Toggle("使用支持真实 job_id 的服务",isOn:$draftAsync)
                    if draftAsync {
                        TextField("HTTPS 状态接口",text:Binding(get:{draftJobStatus},set:{draftJobStatus=$0;apiKey=""})).autocorrectionDisabled()
                        TextField("HTTPS 取消接口（可选）",text:Binding(get:{draftJobCancel},set:{draftJobCancel=$0;apiKey=""})).autocorrectionDisabled()
                        Text("仅适用于实现该协议的供应商或 Nexus 中转：生成 POST 返回 job_id/status，状态 GET?job_id=...，取消 POST {job_id}。必须使用同源 HTTPS，关闭时仍走普通同步生成。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("可选参考价格（由你填写）") {
                    TextField("每张价格，留空表示未知",text:$draftPrice)
                    Picker("币种",selection:$draftCurrency){Text("人民币").tag("CNY");Text("美元").tag("USD")}
                    Text("参考价不是服务商实时报价，不含可能的参考图、质量或额外费用。").font(.caption).foregroundStyle(.secondary)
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
                        let name=String(draftProviderName.trimmingCharacters(in:.whitespacesAndNewlines).prefix(60))
                        guard !name.isEmpty else {configError="请输入供应商名称";return}
                        let priceText=draftPrice.trimmingCharacters(in:.whitespacesAndNewlines)
                        let price=Double(priceText)
                        guard priceText.isEmpty || (price.map{$0.isFinite && $0>=0 && $0<=1_000_000} ?? false) else {configError="请输入有效的非负参考价格";return}
                        let jobStatus=draftJobStatus.trimmingCharacters(in:.whitespacesAndNewlines)
                        let jobCancel=draftJobCancel.trimmingCharacters(in:.whitespacesAndNewlines)
                        let jobs=draftAsync ? NexusImageJobSettings(statusEndpoint:jobStatus,cancelEndpoint:jobCancel.isEmpty ? nil:jobCancel):nil
                        guard jobs?.valid(for:clean) ?? true else {configError="异步状态与取消接口须和生成接口同源 HTTPS。";return}
                        let provider=NexusImageProviderProfile(id:draftProviderID,name:name,endpoint:clean,edits:edits,model:draftModel,pricePerImage:price,currency:draftCurrency,jobs:jobs)
                        var items=providers.filter{$0.id != provider.id}
                        guard items.count < 16 else{configError="本机最多 16 个图像服务配置";return}
                        items.append(provider)
                        guard let encoded=try? JSONEncoder().encode(items) else{configError="配置未保存";return}
                        if apiKey.isEmpty {KeychainStore.delete(key:provider.keyName)}
                        else {KeychainStore.save(apiKey,key:provider.keyName)}
                        storedProfiles=encoded;activeID=provider.id
                        // Legacy fields are not rewritten for a different provider.
                        if provider.id=="legacy" {endpoint=clean;editsEndpoint=edits;imageModel=draftModel}
                        showConfig=false
                    }
                }
            }.navigationTitle("图像服务").toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { showConfig=false } } }
        }
    }
    private var historyContent: some View {
        VStack(alignment:.leading,spacing:12) {
            let gifs=NexusImageGIF.list()
            if visibleHistory.isEmpty && legacy.isEmpty && gifs.isEmpty { Text("还没有生成作品。").foregroundStyle(.secondary) }
            if !gifs.isEmpty && query.isEmpty {
                Text("本机 GIF").font(.headline)
                ForEach(gifs,id:\.self){url in
                    ShareLink(item:url){Label("GIF · "+((try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate)?.formatted(date:.abbreviated,time:.shortened) ?? "本机作品"),systemImage:"photo.on.rectangle.angled")}
                }
            }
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
            }.buttonStyle(.plain).accessibilityLabel(item.name).accessibilityIdentifier("image.template." + item.id)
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
    let model:AppModel?
    let credentialKey:String
    let estimatedUnitPrice:Double?
    let currency:String
    let jobSettings:NexusImageJobSettings?
    @State private var projectRecord:NexusGeneratedImage?
    @State private var subject=""
    @State private var prompt=""
    @State private var options=NexusImageOptions()
    @State private var busy=false
    @State private var results=[NexusGeneratedImage]()
    @State private var referenceImages=[Data]()
    @State private var mask:Data?
    @State private var showCanvas=false
    @State private var canvasSize="1024x1024"
    @State private var canvasPlacement=NexusImageCanvas.Placement.center
    @State private var canvasUndo:CanvasUndo?
    @State private var canvasExpansion:CanvasExpansion?
    @State private var savingPhotos=false
    @State private var gifURL:URL?
    @State private var makingGIF=false
    @State private var confirmGIF=false
    @State private var gifDelay=0.38
    private struct CanvasUndo { let original:Data;let mask:Data?;let size:String }
    private struct CanvasExpansion {let placement:NexusImageCanvas.Placement;let size:String}
    @State private var error:String?
    @State private var status:String?
    @State private var generation:Task<Void,Never>?
    @State private var runID=UUID()
    @State private var remoteJob:NexusImageJobReceipt?
    @State private var remoteContext:NexusImagePendingJob?
    @AppStorage("nexus.image.pending-jobs.v1") private var pendingJobData=Data()
    @State private var cancellingJob=false
    @State private var confirmRemoteCancel=false
    @State private var confirmForgetJob=false
    @State private var loadingReferences=false
    @State private var loadingMask=false
    @State private var referenceToken=UUID()
    #if os(iOS)
    @State private var photoItems=[PhotosPickerItem]()
    @State private var maskItem:PhotosPickerItem?
    #endif
    @Environment(\.dismiss) private var dismiss
    init(template:NexusImageTemplate,endpoint:String,editsEndpoint:String="",modelName:String,initial:String="",defaults:NexusImageOptions=NexusImageOptions(),previous:NexusGeneratedImage?=nil,model:AppModel?=nil,credentialKey:String="nexus_image_key",estimatedUnitPrice:Double?=nil,currency:String="CNY",jobSettings:NexusImageJobSettings?=nil) {
        self.template=template;self.endpoint=endpoint;self.editsEndpoint=editsEndpoint;self.modelName=modelName;self.model=model;self.credentialKey=credentialKey;self.estimatedUnitPrice=estimatedUnitPrice;self.currency=currency;self.jobSettings=jobSettings
        _subject=State(initialValue:previous?.subject ?? initial);_prompt=State(initialValue:previous?.prompt ?? template.prompt)
        _options=State(initialValue:(previous?.options ?? defaults).normalized);_results=State(initialValue:previous.map{[$0]} ?? [])
    }
    static func legacyFile(_ id:String)->URL {
        let dir=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!
            .appendingPathComponent("NexusGeneratedImages",isDirectory:true)
        return dir.appendingPathComponent(id+".png")
    }

    var body:some View {
        NavigationStack { editorPresentation }
    }
    private var editorPresentation:some View {
        editorDialogs
            .sheet(isPresented:$showCanvas){canvasEditor}
            .sheet(item:$projectRecord) { record in
                if let model { NexusImageProjectPicker(model:model,record:record) }
                else { Text("工程服务尚未连接，作品仍保存在本机。请从已登录的天枢入口打开图像工坊。").padding() }
            }
            .interactiveDismissDisabled(makingGIF)
            .onAppear {restoreRemote()}
            .onDisappear { if busy {stop()};referenceToken=UUID() }
    }
    private var editorDialogs:some View {
        editorNavigation
            .confirmationDialog("向服务端发送取消请求？",isPresented:$confirmRemoteCancel,titleVisibility:.visible) {
                Button("请求取消",role:.destructive){Task{await cancelRemote()}}
                Button("继续等待",role:.cancel){}
            }
            .alert("移除本机任务回执？",isPresented:$confirmForgetJob) {
                Button("移除",role:.destructive){forgetRemote()}
                Button("保留",role:.cancel){}
            } message:{Text("服务端仍可能继续处理或计费。此操作不发送取消请求。")}
            .confirmationDialog("将当前作品按顺序合成为本机 GIF？",isPresented:$confirmGIF,titleVisibility:.visible) {
                Button("制作 GIF"){Task{await makeGIF()}}
                Button("取消",role:.cancel){}
            }
    }
    private var editorNavigation:some View {
        editorScroll
            .navigationTitle(template.name)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("关闭"){if busy {stop()};dismiss()}.disabled(makingGIF)
                }
            }
    }
    private var editorScroll:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                promptSection
                parameters.disabled(busy)
                referenceSection.disabled(busy)
                resultsSection
                gifSection
                remoteSection
                generationControls
                providerSection
            }.padding(18)
        }
    }
    private var promptSection:some View {
        VStack(alignment:.leading,spacing:10) {
            TextField("描述你的主体",text:$subject,axis:.vertical).textFieldStyle(.roundedBorder).disabled(busy)
            Text("方案提示词").font(.headline)
            TextEditor(text:$prompt).frame(height:145).padding(8).nexusGlass(radius:14).disabled(busy)
        }
    }
    @ViewBuilder private var resultsSection:some View {
        if !results.isEmpty {
            ForEach(results) { record in
                if let url=NexusImageHistory.imageURL(record) {
                    VStack(alignment:.leading,spacing:10) {
                        ImageFilePreview(url:url,fit:true).frame(height:270).clipped().clipShape(RoundedRectangle(cornerRadius:18))
                        resultActions(record,url:url)
                    }
                }
            }
        }
    }
    private func resultActions(_ record:NexusGeneratedImage,url:URL)->some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                ShareLink(item:url) { Label("分享",systemImage:"square.and.arrow.up") }
                #if os(iOS)
                Button {Task {await saveToPhotos(url)}} label:{Label("存相册",systemImage:"square.and.arrow.down")}.disabled(savingPhotos || busy)
                #endif
                Spacer()
                Button("以此图继续修改"){useReference(url)}.disabled(busy || editsEndpoint.isEmpty)
            }.font(.footnote)
            Button {projectRecord=record} label:{Label("加入工程资料",systemImage:"folder.badge.plus")}.font(.footnote).disabled(busy)
        }
    }
    @ViewBuilder private var gifSection:some View {
        if results.count>=2 {
            VStack(alignment:.leading,spacing:7) {
                Text("本机 GIF 分镜").font(.headline)
                Text("按当前作品顺序合成 384×384 GIF；不做 AI 插帧，不会请求模型。").font(.caption).foregroundStyle(.secondary)
                Picker("每帧时长",selection:$gifDelay) {
                    Text("快速 0.25秒").tag(0.25)
                    Text("标准 0.38秒").tag(0.38)
                    Text("慢速 0.7秒").tag(0.7)
                }
                Button(makingGIF ? "正在制作 GIF…":"将当前作品制作 GIF"){confirmGIF=true}.disabled(busy || makingGIF)
                if let gifURL {ShareLink(item:gifURL){Label("分享 / 保存真实 GIF",systemImage:"square.and.arrow.up")}}
            }.padding(10).nexusGlass(radius:14)
        }
    }
    @ViewBuilder private var remoteSection:some View {
        if let context=remoteContext {
            remoteCard(context)
        }
    }
    private func remoteCard(_ context:NexusImagePendingJob)->some View {
        let matching=matches(context)
        return VStack(alignment:.leading,spacing:8) {
            Text("服务端任务 · "+context.templateName).font(.headline)
            Text("job_id: "+context.jobID).font(.caption2).textSelection(.enabled)
            Text(remoteJob?.displayProgress ?? "尚未读取服务器状态").font(.footnote).foregroundStyle(.secondary)
            if remoteJob==nil || !busy {
                Button("恢复查询此任务"){resumeRemote()}.disabled(busy || cancellingJob || !matching)
            }
            if context.settings.cancelEndpoint != nil {
                Button(cancellingJob ? "等待取消回执…":"请求服务端取消",role:.destructive){confirmRemoteCancel=true}.disabled(cancellingJob || !matching)
            }
            if !matching {
                Text("任务的原服务配置已更改；不会把当前密钥发送到旧接口。请恢复原配置，或复制任务编号后移除本机回执。").font(.caption).foregroundStyle(.secondary)
            }
            if !busy {Button("移除本机回执（不取消服务端）"){confirmForgetJob=true}.font(.caption)}
        }.padding(10).nexusGlass(radius:14)
    }
    private var generationDisabled:Bool {
        let empty=(subject+prompt).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        return makingGIF || loadingReferences || loadingMask || (canvasExpansion==nil && empty)
    }
    private var generationTitle:String {
        if !results.isEmpty {return "再次生成"}
        return referenceImages.isEmpty ? "生成图像":"编辑图像"
    }
    @ViewBuilder private var generationControls:some View {
        if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
        if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        if busy {
            HStack {
                ProgressView()
                Text("等待服务商返回，本机不会虚构进度")
                Spacer()
                Button("停止等待",role:.cancel){stop()}
            }.font(.footnote)
        } else if remoteContext==nil {
            Button {start()} label:{Text(generationTitle).frame(maxWidth:.infinity)}
                .buttonStyle(.borderedProminent).disabled(generationDisabled)
        }
    }
    private var providerSection:some View {
        VStack(alignment:.leading,spacing:6) {
            if jobSettings != nil {
                Text("异步协议仅用于纯文本生成；参考图编辑仍走明确配置的同步编辑入口。").font(.caption2).foregroundStyle(.secondary)
            }
            Text("目标模型："+modelName+" · "+(NexusImageRequest.endpoint(endpoint)?.host ?? "未配置")).font(.caption2).foregroundStyle(.secondary)
            Text(costEstimate).font(.caption2).foregroundStyle(.secondary)
        }
    }
    @MainActor private func makeGIF() async {
        guard !makingGIF,!busy,(2...3).contains(results.count) else {return}
        makingGIF=true;error=nil;defer{makingGIF=false}
        let urls=results.compactMap{NexusImageHistory.imageURL($0)},delay=gifDelay
        do {
            guard urls.count==results.count else {throw NexusImageRequestError.invalidImage}
            let output=try await Task.detached(priority:.userInitiated){
                let frames=try urls.map{url -> Data in
                    let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
                    guard let size=attrs[.size] as? NSNumber,size.intValue<=24*1024*1024 else {throw NexusImageRequestError.tooLarge}
                    return try Data(contentsOf:url)
                }
                return try NexusImageGIF.save(NexusImageGIF.build(frames,delay:delay))
            }.value
            gifURL=output;status="本机 GIF 已生成；可分享文件。";Haptics.success()
        }catch {self.error="GIF 未能生成，原始作品仍保留。"}
    }
    private var costEstimate:String {
        let n=options.normalized.count
        if let price=estimatedUnitPrice {return "参考费用："+String(format:"%.2f",price*Double(n))+" "+currency+"（手工单价 × \(n) 张，非实时报价）。"}
        return "预计费用：未配置服务商价格。将提交 \(n) 张，实际计费以服务商为准。"
    }
    private var parameters: some View {
        VStack(alignment:.leading,spacing:8) {
            Picker("比例 / 分辨率",selection:$options.size) {
                ForEach(NexusImageOptions.sizes,id:\.self) { Text($0=="auto" ? "服务默认":$0).tag($0) }
            }.disabled(canvasExpansion != nil)
            if canvasExpansion != nil {Text("扩展画布已固定与遮罩相同的尺寸。").font(.caption2).foregroundStyle(.secondary)}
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
                if referenceImages.count==1 && canvasExpansion==nil {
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
            if referenceImages.count==1 && !editsEndpoint.isEmpty {
                HStack {
                    Button { canvasSize=NexusImageCanvas.sizes.contains(options.size) ? options.size:"1024x1024";showCanvas=true } label:{Label("扩展画布",systemImage:"arrow.up.left.and.arrow.down.right")}
                        .disabled(loadingReferences || loadingMask)
                    if canvasUndo != nil {Spacer();Button("恢复未扩展图"){restoreCanvas()}}
                }.font(.footnote)
                if let expansion=canvasExpansion {Text("已准备 \(expansion.placement.rawValue) · \(expansion.size)；透明外缘与8像素以内过渡遮罩待编辑。").font(.caption2).foregroundStyle(.secondary)}
            }
            if !referenceImages.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack { ForEach(Array(referenceImages.enumerated()),id:\.offset) { _,data in
                        if let image=nexusImageFromData(data) { image.resizable().scaledToFill().frame(width:65,height:65).clipped().clipShape(RoundedRectangle(cornerRadius:10)) }
                    } }
                }
                Button("清除参考图与遮罩") { referenceToken=UUID();loadingReferences=false;loadingMask=false;referenceImages=[];mask=nil;canvasUndo=nil;canvasExpansion=nil
                    #if os(iOS)
                    photoItems=[];maskItem=nil
                    #endif
                }.font(.caption)
            }
        }.padding(10).nexusGlass(radius:15)
    }
    #if os(iOS)
    private func loadReferences(_ items:[PhotosPickerItem]) {
        let token=UUID();referenceToken=token;loadingReferences=true;loadingMask=false;mask=nil;maskItem=nil;canvasUndo=nil;canvasExpansion=nil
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
        referenceToken=UUID();loadingReferences=false;loadingMask=false;referenceImages=[png];mask=nil;canvasUndo=nil;canvasExpansion=nil
        #if os(iOS)
        maskItem=nil
        #endif
        status="已加入参考图，只有再次点击生成才会发送。"
    }
    private var canvasEditor:some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:16) {
                if let source=canvasUndo?.original ?? referenceImages.first,
                   let dims=NexusImageCanvas.sourceSize(source),let target=NexusImageCanvas.dimensions(canvasSize),
                   let rect=NexusImageCanvas.contentRect(sourceWidth:dims.0,sourceHeight:dims.1,size:canvasSize,placement:canvasPlacement),
                   let image=nexusImageFromData(source) {
                    GeometryReader { geo in
                        let scale=min(geo.size.width/CGFloat(target.0),geo.size.height/CGFloat(target.1))
                        let width=CGFloat(target.0)*scale,height=CGFloat(target.1)*scale
                        ZStack(alignment:.topLeading) {
                            Canvas { context,size in
                                for row in 0..<Int(ceil(size.height/14)) {
                                    for col in 0..<Int(ceil(size.width/14)) {
                                        let r=CGRect(x:CGFloat(col)*14,y:CGFloat(row)*14,width:14,height:14)
                                        context.fill(Path(r),with:.color((row+col)%2==0 ? Color.gray.opacity(0.12):Color.gray.opacity(0.26)))
                                    }
                                }
                            }.frame(width:width,height:height)
                            image.resizable().scaledToFit().frame(width:rect.width*scale,height:rect.height*scale)
                                .offset(x:rect.minX*scale,y:(CGFloat(target.1)-rect.maxY)*scale)
                        }.frame(width:width,height:height).clipped()
                            .position(x:geo.size.width/2,y:geo.size.height/2)
                    }.frame(height:230)
                }
                Picker("目标画布",selection:$canvasSize) {
                    ForEach(NexusImageCanvas.sizes,id:\.self){Text($0).tag($0)}
                }
                Picker("扩展方向",selection:$canvasPlacement) {
                    ForEach(NexusImageCanvas.Placement.allCases){Text($0.rawValue).tag($0)}
                }
                Text("棋盘格是新增透明区域。保留原图比例，并生成同尺寸的透明边缘遮罩，留少量过渡区域。准备画布不会调用服务；只有接下来明确点击编辑才会上传。具体保真度由你配置的编辑模型决定。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button {prepareCanvas()} label:{Text("准备画布与遮罩").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent)
                Spacer()
            }.padding(18).navigationTitle("扩展画布").toolbar {ToolbarItem(placement:.cancellationAction){Button("取消"){showCanvas=false}}}
        }
    }
    private func prepareCanvas(){
        guard !busy,!loadingReferences,!loadingMask,referenceImages.count==1,
              let original=canvasUndo?.original ?? referenceImages.first else{return}
        do {
            let prepared=try NexusImageCanvas.prepare(original,size:canvasSize,placement:canvasPlacement)
            if canvasUndo==nil {canvasUndo=CanvasUndo(original:original,mask:mask,size:options.size)}
            referenceToken=UUID();referenceImages=[prepared.canvas];mask=prepared.mask
            options.size=prepared.size;canvasExpansion=CanvasExpansion(placement:canvasPlacement,size:prepared.size)
            #if os(iOS)
            maskItem=nil
            #endif
            error=nil;status="扩展画布与遮罩已在本机准备好。填写说明后点击编辑；尚未发送请求。"
            showCanvas=false;Haptics.success()
        }catch{self.error=(error as? NexusImageRequestError)?.errorDescription ?? "无法准备扩展画布。";showCanvas=false}
    }
    private func restoreCanvas(){
        guard let undo=canvasUndo,!busy else{return}
        referenceToken=UUID();referenceImages=[undo.original];mask=undo.mask;options.size=undo.size
        canvasUndo=nil;canvasExpansion=nil;status="已恢复未扩展的参考图。"
        #if os(iOS)
        maskItem=nil
        #endif
        Haptics.tick()
    }
    #if os(iOS)
    @MainActor private func saveToPhotos(_ url:URL) async {
        guard !savingPhotos,!busy else{return}
        guard let description=Bundle.main.object(forInfoDictionaryKey:"NSPhotoLibraryAddUsageDescription") as? String,!description.isEmpty else {
            error="当前安装包未配置相册写入授权，请先使用系统分享。";return
        }
        savingPhotos=true;defer{savingPhotos=false}
        let current=PHPhotoLibrary.authorizationStatus(for:.addOnly)
        let auth:PHAuthorizationStatus
        if current == .notDetermined {auth=await PHPhotoLibrary.requestAuthorization(for:.addOnly)}
        else {auth=current}
        guard auth == .authorized || auth == .limited else {error="没有相册添加权限，可在设置中授权或使用分享。";return}
        guard FileManager.default.fileExists(atPath:url.path) else {error="作品原文件不存在。";return}
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with:.photo,fileURL:url,options:nil)
            }
            status="原始 PNG 已保存到系统相册。";Haptics.success()
        }catch{self.error="系统相册写入失败，可通过分享导出。"}
    }
    #endif
    @MainActor private func start() {
        guard !busy,!makingGIF,!loadingReferences,!loadingMask,remoteContext==nil else {return}
        let token=UUID();runID=token;busy=true;error=nil;status=nil;gifURL=nil
        let subjectText=subject,promptText=prompt,settings=options.normalized,isEdit = !referenceImages.isEmpty
        let expansion=canvasExpansion
        let expansionHint=expansion == nil ? "":"对透明新增画布自然延伸背景与主体边缘，保持遮罩不透明区域的人物身份、颜色和结构。"
        let full=[subjectText,promptText,expansionHint].filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.joined(separator:"\n")
        let refs=referenceImages,selectedMask=mask
        generation=Task {
            defer { if runID==token {busy=false;generation=nil} }
            do {
                let key=KeychainStore.load(key:credentialKey) ?? ""
                let request=try NexusImageRequest.make(generations:endpoint,edits:editsEndpoint,model:modelName,key:key,prompt:full,options:settings,references:refs,mask:selectedMask)
                if let jobs=jobSettings,!isEdit {
                    guard jobs.valid(for:endpoint) else {throw NexusImageRequestError.configuration}
                    let receipt=try await NexusImageService.job(request)
                    guard runID==token else{return}
                    let context=NexusImagePendingJob(jobID:receipt.job_id,state:receipt.status,subject:subjectText,prompt:promptText,options:settings,templateID:template.id,templateName:template.name,endpoint:endpoint,modelName:modelName,credentialKey:credentialKey,settings:jobs)
                    remoteContext=context;remoteJob=receipt;persistRemote(context)
                    try await watchRemote(context:context,initial:receipt,key:key,token:token)
                    return
                }
                let outputs=try await NexusImageService.generate(request,maximum:settings.count)
                try Task.checkCancellation()
                guard runID==token else {return}
                var made=[NexusGeneratedImage]()
                for data in outputs {
                    try Task.checkCancellation()
                    let record=NexusGeneratedImage(id:UUID(),created:Date(),templateID:template.id,templateName:template.name,subject:subjectText,prompt:promptText,modelName:modelName,options:settings,isEdit:isEdit,canvasPlacement:expansion?.placement.rawValue,canvasSize:expansion?.size)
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
                if remoteContext != nil {status="保留已确认的任务编号，可恢复查询；未再次提交。"}
                else if jobSettings != nil && !isEdit {status="提交未收到任务编号；服务端可能仍处理或计费，请勿盲目重试。"}
            }
        }
    }

    private var savedJobs:[String:NexusImagePendingJob] {
        (try? JSONDecoder().decode([String:NexusImagePendingJob].self,from:pendingJobData)) ?? [:]
    }
    @MainActor private func restoreRemote() {
        guard remoteContext==nil,let pending=savedJobs[credentialKey],NexusImageJobSettings.validID(pending.jobID) else{return}
        remoteContext=pending
        status="已恢复本机任务编号；需主动查询，不会重新生成。"
    }
    private func matches(_ context:NexusImagePendingJob)->Bool {
        context.credentialKey==credentialKey && context.endpoint==endpoint && context.modelName==modelName && jobSettings==context.settings
    }
    @MainActor private func persistRemote(_ context:NexusImagePendingJob) {
        var all=savedJobs;all[credentialKey]=context
        if let data=try? JSONEncoder().encode(all){pendingJobData=data}
    }
    @MainActor private func clearRemote() {
        var all=savedJobs;all.removeValue(forKey:credentialKey)
        if let data=try? JSONEncoder().encode(all){pendingJobData=data}
        remoteContext=nil;remoteJob=nil
    }
    @MainActor private func forgetRemote() {
        guard !busy,!cancellingJob else{return}
        clearRemote();status="已移除本机任务回执；没有向服务端发送取消请求。"
    }
    @MainActor private func resumeRemote() {
        guard !busy,!cancellingJob,let context=remoteContext,matches(context) else{return}
        let token=UUID();runID=token;busy=true;error=nil;status=nil
        generation=Task {
            defer{if runID==token {busy=false;generation=nil}}
            do {
                let key=KeychainStore.load(key:credentialKey) ?? ""
                try await watchRemote(context:context,initial:nil,key:key,token:token)
            }catch is CancellationError {} catch {
                guard runID==token else{return}
                self.error="服务端任务状态未确认，本机任务编号保留，可重试查询；未再次提交。"
            }
        }
    }
    @MainActor private func watchRemote(context:NexusImagePendingJob,initial:NexusImageJobReceipt?,key:String,token:UUID)async throws {
        guard matches(context) else{throw NexusImageRequestError.configuration}
        var receipt=initial
        var updated=context
        for _ in 0..<90 {
            try Task.checkCancellation()
            guard runID==token,remoteContext?.jobID==context.jobID else{return}
            if receipt==nil {
                let request=try context.settings.request(submit:context.endpoint,key:key,jobID:context.jobID,cancel:false)
                receipt=try await NexusImageService.job(request,expectedID:context.jobID)
            }
            guard runID==token,remoteContext?.jobID==context.jobID,let current=receipt,current.job_id==context.jobID else{return}
            remoteJob=current
            if updated.state != current.status {updated.state=current.status;remoteContext=updated;persistRemote(updated)}
            switch current.status {
            case .succeeded:
                let frames=try await NexusImageService.jobOutputs(current,maximum:context.options.count)
                try Task.checkCancellation()
                guard runID==token else{return}
                let history=NexusImageHistory.list()
                var made:[NexusGeneratedImage]=[]
                for (index,frame) in frames.enumerated() {
                    try Task.checkCancellation()
                    guard runID==token else{return}
                    if let existing=history.first(where:{$0.sourceJobID==context.jobID && $0.sourceJobEndpoint==context.endpoint && $0.sourceJobProvider==context.credentialKey && $0.sourceJobIndex==index}) {
                        guard let url=NexusImageHistory.imageURL(existing),(try? Data(contentsOf:url))==frame else{throw NexusImageRequestError.malformed}
                        made.append(existing)
                    }else{
                        let record=NexusGeneratedImage(id:UUID(),created:Date(),templateID:context.templateID,templateName:context.templateName,subject:context.subject,prompt:context.prompt,modelName:context.modelName,options:context.options,isEdit:false,sourceJobID:context.jobID,sourceJobEndpoint:context.endpoint,sourceJobProvider:context.credentialKey,sourceJobIndex:index)
                        try NexusImageHistory.save(frame,record:record);made.append(record)
                    }
                    results=made
                }
                clearRemote();status="任务 "+context.jobID+" 已实际返回并保存 "+String(made.count)+" 张作品。";Haptics.success();return
            case .failed:
                clearRemote();status="服务端确认任务 "+context.jobID+" 失败；实际费用以服务端为准。";return
            case .cancelled:
                clearRemote();status="服务端确认已取消任务 "+context.jobID+"；不代表已停止或退回计费。";return
            case .queued,.running,.cancelling:
                receipt=nil
                try await Task.sleep(nanoseconds:2_500_000_000)
            }
        }
        status="本机查询达到本轮上限；任务编号保留，可主动恢复。服务端未确认完成或取消。"
    }
    @MainActor private func cancelRemote()async {
        guard !cancellingJob,let context=remoteContext,matches(context),context.settings.cancelEndpoint != nil else{return}
        cancellingJob=true;error=nil;defer{cancellingJob=false}
        do {
            let key=KeychainStore.load(key:credentialKey) ?? ""
            let request=try context.settings.request(submit:context.endpoint,key:key,jobID:context.jobID,cancel:true)
            let receipt=try await NexusImageService.job(request,expectedID:context.jobID)
            guard remoteContext?.jobID==context.jobID else{return}
            if receipt.status == .cancelled {
                runID=UUID();generation?.cancel();generation=nil;busy=false
                clearRemote();status="服务端确认已取消任务 "+context.jobID+"；不保证退费或停止计费。";Haptics.tick()
            }else if receipt.status == .cancelling {
                remoteJob=receipt
                var updated=context;updated.state = .cancelling;remoteContext=updated;persistRemote(updated)
                status="服务端返回正在取消；尚未确认完成。可继续查询。"
            }else {
                error="服务器未返回取消确认；任务编号保留，可继续查询。"
            }
        }catch {self.error="未收到服务端取消回执；任务可能仍运行或计费。"}
    }
    @MainActor private func stop() {
        runID=UUID();generation?.cancel();generation=nil;busy=false
        status=remoteContext != nil ? "已暂停本机查询，任务回执已保留，可恢复查询或主动取消。":"已停止本机等待。服务商未确认取消，可能仍继续处理或计费。";Haptics.tick()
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

private struct NexusImageProjectReceipt:Codable,Equatable {
    let project_id:String;let asset_id:String;let sha256:String;let name:String
    let size_bytes:Int;let stored_at:Int64
}

private struct NexusImageProjectPicker:View {
    @ObservedObject var model:AppModel
    let record:NexusGeneratedImage
    @Environment(\.dismiss) private var dismiss
    @State private var projects:[ProjectV2]=[]
    @State private var selected:String=""
    @State private var loading=true
    @State private var sending=false
    @State private var confirm=false
    @State private var error:String?
    @State private var receipt:NexusImageProjectReceipt?
    var body:some View {
        NavigationStack {
            Form {
                Section("要加入的作品") {
                    if let url=NexusImageHistory.imageURL(record) {
                        ImageFilePreview(url:url,fit:true).frame(height:150)
                    }
                    Text(record.templateName)
                    Text("仅在确认后将此 PNG 上传到已登录的 Nexus 服务器工程资料，不提交给生成模型。失败不会移除本机作品。").font(.footnote).foregroundStyle(.secondary)
                }
                Section("选择工程") {
                    if loading { ProgressView("读取真实工程列表") }
                    else if projects.isEmpty { Text("没有可用工程，请检查服务器连接") }
                    else {
                        Picker("工程",selection:$selected) {
                            Text("请选择").tag("")
                            ForEach(projects) { Text($0.displayName).tag($0.id) }
                        }.disabled(sending || receipt != nil)
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
                if let receipt {
                    Section("服务器保存回执") {
                        Text("已存入 \(receipt.project_id)")
                        Text("\(receipt.size_bytes) 字节")
                        Text("SHA256: \(receipt.sha256)").font(.caption2).textSelection(.enabled)
                    }
                } else {
                    Button(sending ? "正在保存…":"确认加入工程") { confirm=true }
                        .disabled(loading || sending || selected.isEmpty || !projects.contains(where:{$0.id==selected}))
                }
            }
            .navigationTitle("加入工程资料")
            .toolbar { ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(sending)} }
            .task { let response=await model.fetchProjectsV2();error=response.error;projects=response.error==nil ? response.value:[];loading=false }
            .confirmationDialog("将选定作品上传到 \(projects.first(where:{$0.id==selected})?.displayName ?? selected)？",isPresented:$confirm,titleVisibility:.visible) {
                Button("上传到此工程") { Task { await upload() } }
                Button("取消",role:.cancel){}
            }
            .interactiveDismissDisabled(sending)
        }
    }
    @MainActor private func upload() async {
        guard !sending,receipt==nil,!selected.isEmpty,projects.contains(where:{$0.id==selected}) else{return}
        sending=true;error=nil;defer{sending=false}
        guard let url=NexusImageHistory.imageURL(record),
              let attributes=try? FileManager.default.attributesOfItem(atPath:url.path),let size=attributes[.size] as? NSNumber,size.intValue<=12*1024*1024,
              let data=try? Data(contentsOf:url),!data.isEmpty,data.count<=12*1024*1024 else { error="原始图像不存在或超过 12 MiB；本机作品保留。";return }
        guard model.client.baseURL.scheme?.lowercased()=="https",model.client.cookie != nil,model.client.csrf != nil else {error="请先连接并登录 HTTPS Nexus 服务器。";return}
        let id=selected
        let digest=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        do {
            let payload=try JSONSerialization.data(withJSONObject:["project_id":id,"name":"Nexus-"+record.id.uuidString+".png","sha256":digest,"png_base64":data.base64EncodedString()])
            let saved=try await model.client.decode(NexusImageProjectReceipt.self,path:"api/project-images/v1",method:"POST",body:payload)
            guard saved.project_id==id,saved.asset_id==digest,saved.sha256==digest,saved.size_bytes==data.count,saved.stored_at>0 else {throw APIError.invalidResponse}
            receipt=saved
            Haptics.success()
        } catch let e as APIError {
            if e.statusCode==401 { model.handleUnauthorized() }
            error=e.statusCode==404 ? "工程不存在或附件接口尚未接通；作品仍在本机。":"服务器未确认保存；作品仍在本机，可安全重试。"
        } catch { self.error="服务器未确认保存；作品仍在本机，可安全重试。" }
    }
}
