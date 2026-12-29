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

#if os(iOS)
/// A local dictation can return only to the field and authentication session
/// that opened it. No audio/vision or generation request is represented here.
private struct NexusImageDictationTarget:Identifiable {
    enum Field {case description,subject,prompt}
    let id=UUID()
    let field:Field
    private let server:String?
    private let cookie:String?
    private let authenticatedHost:Bool

    @MainActor init(_ field:Field,model:AppModel?) {
        self.field=field
        server=model?.serverURL;cookie=model?.cookie
        authenticatedHost=model != nil
    }
    @MainActor func accepts(_ model:AppModel?)->Bool {
        guard authenticatedHost else {return model==nil}
        guard let model else{return false}
        return model.authenticated && !model.locked && model.serverURL==server && model.cookie==cookie
    }
    static func append(_ transcript:String,to prior:String)->String {
        let words=transcript.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !words.isEmpty else{return prior}
        guard !prior.isEmpty else{return words}
        return prior+(prior.last?.isWhitespace==true ? "":"\n")+words
    }
}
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
    var limits:NexusImageFeatureLimits?=nil
    var keyName:String {id=="legacy" ? "nexus_image_key":"nexus_image_key."+id}
}
private struct NexusManagedImageScope:Equatable {
    let server:String,cookie:String,csrf:String
    @MainActor static func read(_ model:AppModel?)->Self? {
        guard let model,model.authenticated,!model.locked,
              let cookie=model.client.cookie,!cookie.isEmpty,let csrf=model.client.csrf,!csrf.isEmpty,
              model.client.baseURL.scheme?.lowercased()=="https",
              model.client.baseURL==URL(string:model.serverURL.trimmingCharacters(in:.whitespacesAndNewlines)) else{return nil}
        return .init(server:model.serverURL,cookie:cookie,csrf:csrf)
    }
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
    @State private var confirmProviderRemoval=false
    @State private var confirmKeyClear=false
    @State private var draftProviderName=""
    @State private var draftPrice=""
    @State private var draftCurrency="CNY"
    @State private var draftAsync=false
    @State private var draftLimitEnabled=false
    @State private var draftLimitSizes=Set(NexusImageOptions.sizes)
    @State private var draftLimitQualities=Set(NexusImageOptions.qualities)
    @State private var draftLimitCount=3
    @State private var draftJobStatus=""
    @State private var draftJobCancel=""
    @AppStorage("nexus.image.favorites") private var favoriteString=""
    @AppStorage("nexus.image.recent-templates.v2") private var recentString=""
    @State private var apiKey=""
    @State private var draftEndpoint=""
    @State private var draftEdits=""
    @State private var draftModel=""
    @State private var configError:String?
    @State private var query=""
    @State private var category="全部"
    @State private var filter="精选"
    @State private var selected:NexusImageTemplate?
    @State private var previous:NexusGeneratedImage?
    @State private var showConfig=false
    @State private var explicitLocalProvider=false
    @State private var managedRoute:NexusManagedImageRoute?
    @State private var managedScope:NexusManagedImageScope?
    @State private var managedLoading=false
    private var managedMode:Bool {model != nil && !explicitLocalProvider}
    private var confirmedManagedRoute:NexusManagedImageRoute? {
        guard managedScope != nil,managedScope==NexusManagedImageScope.read(model),let managedRoute,managedRoute.valid else{return nil}
        return managedRoute
    }
    @MainActor private func refreshManagedRoute() async {
        managedRoute=nil;managedScope=nil
        guard let model,let scope=NexusManagedImageScope.read(model) else{return}
        managedLoading=true;defer{if scope==NexusManagedImageScope.read(model){managedLoading=false}}
        do {
            let route=try await NexusImageService.managedMetadata(model.client.makeRequest("api/images/managed-route",timeout:15))
            guard !Task.isCancelled,scope==NexusManagedImageScope.read(model) else{return}
            managedRoute=route;managedScope=scope
        }catch { }
    }
    @State private var selectedLocalGIF:NexusImageLibrarySnapshot.GIF?
    @State private var descriptionText=""
    @State private var showInspiration=false
    #if os(iOS)
    @State private var descriptionDictation:NexusImageDictationTarget?
    #endif
    @State private var history=[NexusGeneratedImage]()
    @State private var localGIFs=[NexusImageLibrarySnapshot.GIF]()
    @State private var legacyIDs=Set<String>()
    @State private var libraryRefreshID=UUID()
    @State private var libraryLoaded=false
    private var providers:[NexusImageProviderProfile] {
        (try? JSONDecoder().decode([NexusImageProviderProfile].self,from:storedProfiles)).map{ $0.isEmpty ? [legacyProvider]:$0 } ?? [legacyProvider]
    }
    private var legacyProvider:NexusImageProviderProfile {NexusImageProviderProfile(id:"legacy",name:"原有配置",endpoint:endpoint,edits:editsEndpoint,model:imageModel,pricePerImage:nil,currency:"CNY")}
    private var activeProvider:NexusImageProviderProfile {providers.first(where:{$0.id==activeID}) ?? providers[0]}
    private func loadProvider(_ provider:NexusImageProviderProfile) {
        draftProviderID=provider.id;draftProviderName=provider.name;draftEndpoint=provider.endpoint;draftEdits=provider.edits;draftModel=provider.model
        draftPrice=provider.pricePerImage.map{String($0)} ?? "";draftCurrency=provider.currency
        draftAsync=provider.jobs != nil;draftJobStatus=provider.jobs?.statusEndpoint ?? "";draftJobCancel=provider.jobs?.cancelEndpoint ?? ""
        draftLimitEnabled=provider.limits != nil
        draftLimitSizes=Set(provider.limits?.sizes ?? NexusImageOptions.sizes)
        draftLimitQualities=Set(provider.limits?.qualities ?? NexusImageOptions.qualities)
        draftLimitCount=provider.limits?.maxCount ?? 3
        apiKey=KeychainStore.load(key:provider.keyName) ?? "";configError=nil
    }
    private func newProvider() {
        draftProviderID=UUID().uuidString;draftProviderName="";draftEndpoint="";draftEdits="";draftModel=""
        draftPrice="";draftCurrency="CNY";draftAsync=false;draftJobStatus="";draftJobCancel="";apiKey="";configError=nil
        draftLimitEnabled=false;draftLimitSizes=Set(NexusImageOptions.sizes);draftLimitQualities=Set(NexusImageOptions.qualities);draftLimitCount=3
    }
    private func unresolvedProvider(_ provider:NexusImageProviderProfile)->Bool {
        if NexusImageSubmissionJournal.read(provider.keyName) != .empty {return true}
        if pendingJobs.isEmpty{return false}
        guard let all=try? JSONDecoder().decode([String:NexusImagePendingJob].self,from:pendingJobs) else{return true}
        return all[provider.keyName] != nil
    }
    private var configuredDraft:NexusImageProviderProfile? {providers.first(where:{$0.id==draftProviderID})}
    private func activateSaved(_ provider:NexusImageProviderProfile) {
        guard providers.contains(where:{$0.id==provider.id}) else{return}
        activeID=provider.id;showConfig=false
    }
    private func removeDraftProvider() {
        guard let provider=configuredDraft,provider.id != "legacy",providers.count>1,!unresolvedProvider(provider) else{configError="仍有未核实请求，不能删除此配置。";return}
        let remaining=providers.filter{$0.id != provider.id}
        guard let first=remaining.first,let encoded=try? JSONEncoder().encode(remaining) else{return}
        guard NexusImageCredentialStore.remove(provider.keyName) else{configError="本机凭据未能删除，配置未改变。";return}
        storedProfiles=encoded
        if activeID==provider.id {activeID=first.id}
        loadProvider(providers.first(where:{$0.id==activeID}) ?? first)
    }
    private func clearDraftKey() {
        guard let provider=configuredDraft,!unresolvedProvider(provider) else{configError="请先核实未结束的请求，再清除凭据。";return}
        if NexusImageCredentialStore.remove(provider.keyName) {apiKey="";configError="此服务的本机凭据已清除，须重新填写才能生成。"}
        else{configError="清除凭据失败，未改变服务配置。"}
    }
    private var favorites:Set<String> { Set(favoriteString.split(separator:",").map(String.init)) }
    private var options:NexusImageOptions { NexusImageOptions(size:defaultSize,quality:defaultQuality,count:defaultCount).normalized }
    private var templates:[NexusImageTemplate] {
        let recent=NexusRecentImages.ordered(saved:recentString,history:history.map(\.templateID))
        let featured:Set<String>=["00-02","01-00","01-03","03-00","03-01","03-03","04-00","05-02","06-01","10-00","10-02","12-03","12-04"]
        let selected=NexusImageCatalog.all.filter {
            (category=="全部" || $0.category==category)
            && (filter != "收藏" || favorites.contains($0.id))
            && (filter != "最近" || recent.contains($0.id))
            && (filter != "精选" || featured.contains($0.id))
            && (query.isEmpty || ($0.name+$0.category+$0.prompt).localizedCaseInsensitiveContains(query))
        }
        guard filter=="最近" else{return selected}
        let rank=Dictionary(uniqueKeysWithValues:recent.enumerated().map{($0.element,$0.offset)})
        return selected.sorted{(rank[$0.id] ?? Int.max)<(rank[$1.id] ?? Int.max)}
    }
    private func rememberTemplate(_ id:String){recentString=NexusRecentImages.record(id,saved:recentString)}
    private var visibleHistory:[NexusGeneratedImage] {
        history.filter { query.isEmpty || ($0.templateName+$0.subject+$0.prompt).localizedCaseInsensitiveContains(query) }
    }
    private var legacy:[NexusImageTemplate] {
        let free=NexusImageTemplate(id:"free",category:"创作",name:"自由创作",symbol:"photo",prompt:"")
        return (NexusImageCatalog.all+[free]).filter {legacyIDs.contains($0.id) && (query.isEmpty || ($0.name+$0.category).localizedCaseInsensitiveContains(query)) }
    }
    @MainActor private func refreshLibrary() async {
        let token=UUID();libraryRefreshID=token
        let ids=NexusImageCatalog.all.map(\.id)+["free"]
        let loaded=await NexusImageLibrarySnapshot.load(legacyIDs:ids)
        guard !Task.isCancelled,libraryRefreshID==token else{return}
        history=loaded.history;localGIFs=loaded.gifs;legacyIDs=Set(loaded.legacyIDs);libraryLoaded=true
    }
    var body:some View {
        galleryScroll
            .safeAreaInset(edge:.bottom,spacing:0){ imageComposerInset }
        .navigationTitle("图像")
        .scrollDismissesKeyboard(.interactively)
        .background(Color.chatPaper.ignoresSafeArea())
        #if os(iOS)
        .searchable(text:$query,placement:.navigationBarDrawer(displayMode:.automatic),prompt:"搜索创作方案")
        #else
        .searchable(text:$query,prompt:"搜索创作方案")
        #endif
        .toolbar {
            ToolbarItem(placement:.primaryAction) {
                Button {
                    loadProvider(activeProvider);showConfig=true
                } label:{ Image(systemName:"slider.horizontal.3") }.accessibilityLabel("高级图像设置")
            }
        }
        #if os(macOS)
        .onChange(of:query) { value in if !value.isEmpty {showInspiration=true} }
        #else
        .onChange(of:query) { _,value in if !value.isEmpty {showInspiration=true} }
        #endif
        .task { await refreshLibrary() }
        .task(id:NexusManagedImageScope.read(model)) {await refreshManagedRoute()}
        .refreshable {await refreshLibrary();await refreshManagedRoute()}
        .sheet(item:$selected,onDismiss:{ previous=nil;Task {await refreshLibrary()} }) { item in
            imageEditor(item)
        }
        #if os(iOS)
        .sheet(item:$descriptionDictation) { target in
            NexusDictationSheet { words in
                guard descriptionDictation?.id==target.id,target.accepts(model) else{return}
                descriptionText=NexusImageDictationTarget.append(words,to:descriptionText)
                descriptionDictation=nil
            }
        }
        #endif
        .sheet(isPresented:$showConfig,onDismiss:{apiKey=""}) { configuration }
        .sheet(item:$selectedLocalGIF){gif in
            if let model{NexusImageProjectPicker(model:model,gifURL:gif.url)}
        }
    }

    private var galleryScroll:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                galleryHero
                inspirationContent
            }.padding(20)
        }
    }
    @ViewBuilder private var galleryHero:some View {
                Text("创作图像").font(.largeTitle.weight(.semibold))
                Text("从一个想法开始，或找一点灵感。").font(.subheadline).foregroundStyle(.secondary)
                if managedMode && confirmedManagedRoute==nil {
                    if managedLoading {ProgressView("正在连接图像服务")}
                    else {Label("图像服务尚未由服务器接通",systemImage:"info.circle").font(.footnote).foregroundStyle(.secondary)}
                } else if !managedMode && (NexusImageRequest.endpoint(activeProvider.endpoint)==nil || activeProvider.model.isEmpty || (KeychainStore.load(key:activeProvider.keyName) ?? "").isEmpty) {
                    Label("高级本机服务未连接",systemImage:"info.circle").font(.footnote).foregroundStyle(.secondary)
                }
                HStack {
                    Button {
                        previous=nil;selected=NexusImageTemplate(id:"free",category:"创作",name:"自由创作",symbol:"photo",prompt:"")
                    } label:{Label("开始创作",systemImage:"plus").font(.body.weight(.semibold)).frame(maxWidth:.infinity).frame(height:50)}
                        .buttonStyle(.plain).foregroundStyle(Color.chatPaper).background(Color.primary,in:Capsule())
                    Button {filter="历史";showInspiration=true} label:{Image(systemName:"clock").frame(width:50,height:50).background(Color.chatFill,in:Circle())}
                        .buttonStyle(.plain).accessibilityLabel("历史作品")
                }
                if (try? JSONDecoder().decode([String:NexusImagePendingJob].self,from:pendingJobs))?[activeProvider.keyName] != nil {
                    Label("此供应商有未结束或未取回的任务。打开创作方案可主动恢复查询，不会重新提交。",systemImage:"clock.arrow.circlepath").font(.caption).foregroundStyle(.secondary)
                }
                Button {withAnimation(.easeInOut(duration:0.2)){showInspiration.toggle()}} label:{
                    HStack {Text("灵感与作品").font(.headline);Spacer();Image(systemName:showInspiration ? "chevron.up":"chevron.down")}
                }.buttonStyle(.plain)
    }
    @ViewBuilder private var inspirationContent:some View {
                if showInspiration {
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
                }
    }
    private var imageComposerInset:some View {
            HStack {
                TextField("描述一幅图像",text:$descriptionText,prompt:Text("描述一幅图像").foregroundColor(Color.nexusTextSecondary),axis:.vertical)
                    .lineLimit(1...4).textFieldStyle(.plain).accessibilityIdentifier("image.composer.prompt")
                #if os(iOS)
                Button { descriptionDictation=NexusImageDictationTarget(.description,model:model) } label: { Image(systemName:"mic").frame(width:44,height:44) }
                    .accessibilityLabel("语音添加到图像描述").accessibilityIdentifier("image.composer.dictation")
                    .disabled(model.map{!$0.authenticated || $0.locked} ?? false)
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
    private func imageEditor(_ item:NexusImageTemplate)->NexusImageEditor {
        let provider=activeProvider
        let route=confirmedManagedRoute
        let managed=managedMode
        let endpoint=managed ? "" : provider.endpoint
        let edits=managed ? "" : provider.edits
        let modelName=managed ? (route?.model ?? "") : provider.model
        let key=managed ? "managed."+(route?.route_id ?? "unavailable") : provider.keyName
        return NexusImageEditor(template:item,endpoint:endpoint,editsEndpoint:edits,modelName:modelName,
            initial:descriptionText,defaults:options,previous:previous,model:model,credentialKey:key,
            estimatedUnitPrice:managed ? nil:provider.pricePerImage,currency:provider.currency,
            jobSettings:managed ? nil:provider.jobs,featureLimits:managed ? nil:provider.limits,
            managedMode:managed,managedRoute:route)
    }
    private var configuration: some View {
        NavigationStack {
            Form {
                if model != nil {
                    Section("创作渠道") {
                        Button("使用服务器默认服务"){explicitLocalProvider=false;showConfig=false}
                        Button("显式使用已保存的本机高级服务"){explicitLocalProvider=true;showConfig=false}
                        Text("正常创作自动使用服务器，无需填写凭据。以下只用于另行选择的高级服务。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("高级本机服务配置") {
                    Menu {
                        ForEach(providers) { provider in Button(provider.name){loadProvider(provider)} }
                        Button("添加新供应商") {newProvider()}.disabled(providers.count>=16)
                    }label:{Label(draftProviderName.isEmpty ? "新供应商":draftProviderName,systemImage:"server.rack")}
                    TextField("供应商名称",text:$draftProviderName)
                    Text("当前启用："+activeProvider.name).font(.caption).foregroundStyle(.secondary)
                    if let selected=configuredDraft {
                        Button("启用已保存配置"){activateSaved(selected)}
                            .disabled(activeID==selected.id)
                        if unresolvedProvider(selected) {Text("这个服务存在未核实提交；可以启用并恢复查询，但不能改动连接或删除凭据。").font(.caption).foregroundStyle(.orange)}
                    }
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
                Section("按服务商声明限制可选参数") {
                    Toggle("本机限制选项（可选）",isOn:$draftLimitEnabled)
                    if draftLimitEnabled {
                        ForEach(NexusImageOptions.sizes.filter{$0 != "auto"},id:\.self){value in
                            Toggle("支持尺寸 "+value,isOn:Binding(get:{draftLimitSizes.contains(value)},set:{if $0{draftLimitSizes.insert(value)}else{draftLimitSizes.remove(value)}}))
                        }
                        ForEach(NexusImageOptions.qualities.filter{$0 != "auto"},id:\.self){value in
                            Toggle("支持质量 "+value,isOn:Binding(get:{draftLimitQualities.contains(value)},set:{if $0{draftLimitQualities.insert(value)}else{draftLimitQualities.remove(value)}}))
                        }
                        Stepper("服务支持每次最多 \(draftLimitCount) 张",value:$draftLimitCount,in:1...3)
                    }
                    Text("按该模型文档填写；没有可靠信息时关闭。保留服务默认选项，不发付费请求来探测。").font(.caption2).foregroundStyle(.secondary)
                }
                Section("默认创作参数") {
                    Picker("尺寸",selection:$defaultSize) { ForEach(NexusImageOptions.sizes,id:\.self) { Text($0=="auto" ? "服务默认":$0).tag($0) } }
                    Picker("清晰度",selection:$defaultQuality) { ForEach(NexusImageOptions.qualities,id:\.self) { Text($0=="auto" ? "服务默认":$0).tag($0) } }
                    Stepper("每次 \(defaultCount) 张",value:$defaultCount,in:1...3)
                }
                Section {
                    Button("保存配置") {
                        guard configuredDraft.map({!unresolvedProvider($0)}) ?? true else{configError="先核实该服务的未完成提交，再修改配置。";return}
                        guard !apiKey.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,apiKey.utf8.count<=8192,apiKey.rangeOfCharacter(from:.newlines)==nil else{configError="请输入当前服务的有效 API Key。清除凭据需单独确认。";return}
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
                        let provider=NexusImageProviderProfile(id:draftProviderID,name:name,endpoint:clean,edits:edits,model:draftModel,pricePerImage:price,currency:draftCurrency,jobs:jobs,limits:draftLimitEnabled ? NexusImageFeatureLimits(sizes:Array(draftLimitSizes),qualities:Array(draftLimitQualities),maxCount:draftLimitCount).normalized:nil)
                        var items=providers.filter{$0.id != provider.id}
                        guard items.count < 16 else{configError="本机最多 16 个图像服务配置";return}
                        items.append(provider)
                        guard let encoded=try? JSONEncoder().encode(items) else{configError="配置未保存";return}
                        guard NexusImageCredentialStore.save(apiKey,account:provider.keyName),KeychainStore.load(key:provider.keyName)==apiKey else{configError="本机凭据未能保存，未启用新的服务配置。";return}
                        storedProfiles=encoded;activeID=provider.id
                        // Legacy fields are not rewritten for a different provider.
                        if provider.id=="legacy" {endpoint=clean;editsEndpoint=edits;imageModel=draftModel}
                        showConfig=false
                    }.disabled(configuredDraft.map{unresolvedProvider($0)} ?? false)
                    if let previous=configuredDraft {
                        Button("清除本机 API Key",role:.destructive){confirmKeyClear=true}.disabled(unresolvedProvider(previous))
                        if previous.id != "legacy" && providers.count>1 {
                            Button("删除该供应商配置",role:.destructive){confirmProviderRemoval=true}.disabled(unresolvedProvider(previous))
                        }
                    }
                }
            }.confirmationDialog("清除这项服务的本机 API Key？",isPresented:$confirmKeyClear,titleVisibility:.visible) {
                Button("清除",role:.destructive){clearDraftKey()}
            }message:{Text("不改变已归档作品；不会向供应商撤销账户密钥。")}
            .confirmationDialog("删除该图像服务的本机配置与凭据？",isPresented:$confirmProviderRemoval,titleVisibility:.visible) {
                Button("删除配置",role:.destructive){removeDraftProvider()}
            }message:{Text("保留所有本机历史作品；不向供应商发送任何请求。")}
            .navigationTitle("图像服务").toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { showConfig=false } } }
        }
    }
    private var historyContent: some View {
        VStack(alignment:.leading,spacing:12) {
            if !libraryLoaded {ProgressView("读取本机作品库")}
            else if visibleHistory.isEmpty && legacy.isEmpty && (localGIFs.isEmpty || !query.isEmpty) {
                Text(query.isEmpty ? "还没有生成作品。":"没有符合搜索条件的作品。").foregroundStyle(.secondary)
            }
            if !localGIFs.isEmpty && query.isEmpty {
                Text("本机 GIF").font(.headline)
                ForEach(localGIFs){gif in
                    HStack {
                        ShareLink(item:gif.url){Label("GIF · "+(gif.date?.formatted(date:.abbreviated,time:.shortened) ?? "本机作品"),systemImage:"photo.on.rectangle.angled")}
                        Spacer()
                        if model != nil {Button{selectedLocalGIF=gif}label:{Label("加入工程",systemImage:"folder.badge.plus")}.font(.footnote)}
                    }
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
                            Text(record.templateName+(record.providerGIFFrames.map{" · GIF \($0) 帧"} ?? "")).font(.footnote.weight(.semibold)).lineLimit(1)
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
                previous=nil;selected=item;rememberTemplate(item.id);Haptics.tick()
            } label: {
                Color.chatFill.aspectRatio(0.81,contentMode:.fit).overlay {
                    #if os(iOS)
                    NexusPreviewImage(request:.template(item.id),fit:false,empty:"示例图待补")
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

private struct ImageFilePreview:View {
    let url:URL
    var fit=false
    var body:some View {NexusPreviewImage(request:.file(url),fit:fit,empty:"图像未加载")}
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
    let featureLimits:NexusImageFeatureLimits?
    let managedMode:Bool
    let managedRoute:NexusManagedImageRoute?
    private let managedOrigin:NexusManagedImageScope?
    @State private var projectRecord:NexusGeneratedImage?
    @State private var inspected:NexusGeneratedImage?
    @State private var showTemplateExample=false
    @State private var localGIFProject=false
    @State private var subject=""
    @State private var prompt=""
    @State private var options=NexusImageOptions()
    @State private var busy=false
    @State private var results=[NexusGeneratedImage]()
    @State private var referenceImages=[Data]()
    @State private var mask:Data?
    @State private var showCanvas=false
    @State private var showPaintMask=false
    @State private var canvasSize="1024x1024"
    @State private var canvasPlacement=NexusImageCanvas.Placement.center
    @State private var canvasUndo:CanvasUndo?
    @State private var canvasExpansion:CanvasExpansion?
    @State private var savingPhotos=false
    @State private var gifURL:URL?
    @State private var makingGIF=false
    @State private var submissionSlot:NexusImageSubmissionJournal.Slot = .empty
    @State private var confirmUnlockSubmission=false
    @State private var confirmGIF=false
    @State private var showAdvanced=false
    @State private var confirmGeneration=false
    @State private var managedQuoteReceipt:NexusImageQuoteReceipt?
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
    @State private var draftDictation:NexusImageDictationTarget?
    #endif
    @Environment(\.dismiss) private var dismiss
    init(template:NexusImageTemplate,endpoint:String,editsEndpoint:String="",modelName:String,initial:String="",defaults:NexusImageOptions=NexusImageOptions(),previous:NexusGeneratedImage?=nil,model:AppModel?=nil,credentialKey:String="nexus_image_key",estimatedUnitPrice:Double?=nil,currency:String="CNY",jobSettings:NexusImageJobSettings?=nil,featureLimits:NexusImageFeatureLimits?=nil,managedMode:Bool=false,managedRoute:NexusManagedImageRoute?=nil) {
        self.template=template;self.endpoint=endpoint;self.editsEndpoint=editsEndpoint;self.modelName=modelName;self.model=model;self.credentialKey=credentialKey;self.estimatedUnitPrice=estimatedUnitPrice;self.currency=currency;self.jobSettings=jobSettings;self.featureLimits=featureLimits?.normalized
        self.managedMode=managedMode;self.managedRoute=managedRoute;self.managedOrigin=managedMode ? NexusManagedImageScope.read(model):nil
        _subject=State(initialValue:previous?.subject ?? "")
        _prompt=State(initialValue:previous?.prompt ?? [initial,template.prompt].filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.joined(separator:"\n"))
        _options=State(initialValue:(previous?.options ?? defaults).normalized);_results=State(initialValue:previous.map{[$0]} ?? [])
    }
    static func legacyFile(_ id:String)->URL {
        return NexusImageLibrarySnapshot.legacyURL(id)
    }

    var body:some View {
        NavigationStack { editorPresentation }
    }
    private var editorPresentation:some View {
        editorDialogs
            .sheet(item:$inspected) {record in
                if let url=NexusImageHistory.imageURL(record){NexusFullImageInspector(record:record,url:url)}
                else{Text("作品文件不存在。")}
            }
            .sheet(isPresented:$showTemplateExample){
                NavigationStack{
                    VStack(spacing:12){
                        NexusPreviewImage(request:.template(template.id),fit:true,empty:"示例图不可用")
                            .aspectRatio(1,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:20))
                        Text(template.id.hasPrefix("12-") ? "此模板为原创静态示意，非服务商成图。":"仅展示本机内置的模板示例；不是当前任务生成结果。").font(.caption).foregroundStyle(.secondary)
                    }.padding().navigationTitle(template.name)
                        .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){showTemplateExample=false}}}
                }
            }
            .sheet(isPresented:$localGIFProject){
                if let gifURL,let model{NexusImageProjectPicker(model:model,gifURL:gifURL)}
            }
            #if os(iOS)
            .sheet(item:$draftDictation) { target in
                NexusDictationSheet { words in
                    guard !busy,draftDictation?.id==target.id,target.accepts(model) else{return}
                    switch target.field {
                    case .subject:subject=NexusImageDictationTarget.append(words,to:subject)
                    case .prompt:prompt=NexusImageDictationTarget.append(words,to:prompt)
                    case .description:return
                    }
                    draftDictation=nil
                }
            }
            #endif
            .sheet(isPresented:$showCanvas){canvasEditor}
            .sheet(isPresented:$showPaintMask){
                if let ref=referenceImages.first,referenceImages.count==1 {
                    NexusPaintMaskView(reference:ref,replacing:mask != nil){value in
                        guard referenceImages.count==1,referenceImages[0]==ref,!busy,canvasExpansion==nil else{return}
                        referenceToken=UUID();mask=value;loadingMask=false
                        #if os(iOS)
                        maskItem=nil
                        #endif
                        status="已准备局部遮罩；只有点击生成才会提交。"
                    }
                }
            }
            .sheet(item:$projectRecord) { record in
                if let model { NexusImageProjectPicker(model:model,record:record) }
                else { Text("工程服务尚未连接，作品仍保存在本机。请从已登录的天枢入口打开图像工坊。").padding() }
            }
            .interactiveDismissDisabled(makingGIF)
            .onAppear {restoreRemote();reloadSubmission()}
            .task(id:managedQuoteDimensions) {await refreshManagedQuote()}
            .onChange(of:pendingJobData) { _ in
                // A prior editor may have received a verified job ID just after
                // this editor appeared. Recover its receipt without submitting.
                restoreRemote();reloadSubmission()
            }
            .onDisappear { if busy {stop()};referenceToken=UUID();loadingReferences=false;loadingMask=false }
    }
    private var editorDialogs:some View {
        editorNavigation
            .confirmationDialog("确认创作？",isPresented:$confirmGeneration,titleVisibility:.visible) {
                Button(referenceImages.isEmpty ? "确认生成":"确认编辑"){start()}
                Button("取消",role:.cancel){}
            } message:{Text(costEstimate+"\n仅确认后将描述和已选参考图发送至当前服务。")}
            .confirmationDialog("向服务端发送取消请求？",isPresented:$confirmRemoteCancel,titleVisibility:.visible) {
                Button("请求取消",role:.destructive){Task{await cancelRemote()}}
                Button("继续等待",role:.cancel){}
            }
            .alert("确认解除本机防重复提交？",isPresented:$confirmUnlockSubmission) {
                Button("我已核对，解除保护",role:.destructive){
                    if !NexusImageSubmissionJournal.acknowledge(credentialKey,expected:submissionSlot) {error="请求仍在本机运行或凭据已变化，未解除保护。"}
                    reloadSubmission()
                }
                Button("保留保护",role:.cancel){}
            } message:{Text("先到服务商核对执行与扣费记录。解除只允许你之后再次主动提交，不撤销或重发旧请求。")}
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
            .navigationTitle("创作图像")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("关闭"){if busy {stop()};dismiss()}.disabled(makingGIF)
                }
            }
    }
    private var editorScroll:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                if !results.isEmpty {resultsSection}
                promptSection
                referenceSection.disabled(busy)
                if !providerReady {
                    Label("图像服务尚未连接",systemImage:"info.circle").font(.subheadline.weight(.medium))
                    Text(managedMode ? "服务器尚未接通图像生成；已保留你的描述。":"高级本机图像服务未连接。").font(.footnote).foregroundStyle(.secondary)
                }
                if !referenceImages.isEmpty && !editReady {
                    Text("此服务未配置参考图编辑。可移除参考图后生成新图。").font(.footnote).foregroundStyle(.secondary)
                }
                if !supportsCurrent {
                    Text("当前创作设置不受此服务支持，请展开更多设置调整。").font(.footnote).foregroundStyle(.orange)
                }
                DisclosureGroup("更多设置",isExpanded:$showAdvanced) {
                    VStack(alignment:.leading,spacing:14) {
                        parameters.disabled(busy)
                        providerSection
                    }.padding(.top,10)
                }.font(.subheadline).foregroundStyle(.secondary)
                if NexusAtlasCell(template.id) != nil {
                    Button{showTemplateExample=true}label:{
                        Label("查看灵感示例",systemImage:"photo").font(.subheadline)
                    }.buttonStyle(.plain)
                }
                gifSection
                remoteSection
                if !busy && remoteContext==nil {pendingSubmissionSection}
                generationControls
            }.padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.chatPaper.ignoresSafeArea())
    }
    private var providerReady:Bool {
        if managedMode {return managedRoute?.valid==true && managedOrigin != nil && managedOrigin==NexusManagedImageScope.read(model)}
        return NexusImageRequest.endpoint(endpoint) != nil &&
        !modelName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        !(KeychainStore.load(key:credentialKey) ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
    private var editReady:Bool {
        providerReady && (managedMode ? managedRoute?.can_edit==true : (!editsEndpoint.isEmpty && NexusImageRequest.sameOrigin(endpoint,editsEndpoint)))
    }
    private var editablePrompt:Binding<String> {
        Binding(get:{[subject,prompt].filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.joined(separator:"\n")},
                set:{subject="";prompt=$0})
    }
    private var promptSection:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("想创作什么？").font(.title2.weight(.semibold))
            VStack(alignment:.trailing,spacing:4) {
                ZStack(alignment:.topLeading) {
                    if editablePrompt.wrappedValue.isEmpty {
                        Text("描述你想看到的图像").foregroundStyle(.secondary).padding(.leading,5).padding(.top,8)
                    }
                    TextEditor(text:editablePrompt)
                        .scrollContentBackground(.hidden).frame(minHeight:130)
                        .accessibilityLabel("图像描述").accessibilityIdentifier("image.composer.prompt")
                }
                #if os(iOS)
                Button {
                    let combined=editablePrompt.wrappedValue
                    subject="";prompt=combined
                    draftDictation=NexusImageDictationTarget(.prompt,model:model)
                } label:{Image(systemName:"mic").frame(width:44,height:44)}
                    .accessibilityLabel("语音添加到图像描述").accessibilityIdentifier("image.prompt.dictation")
                    .disabled(busy || (model.map{!$0.authenticated || $0.locked} ?? false))
                #endif
            }.padding(12).background(Color.chatFill.opacity(0.45),in:RoundedRectangle(cornerRadius:22))
              .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(Color.primary.opacity(0.08),lineWidth:1))
              .disabled(busy)
        }
    }
    @ViewBuilder private var resultsSection:some View {
        if !results.isEmpty {
            ForEach(results) { record in
                if let url=NexusImageHistory.imageURL(record) {
                    VStack(alignment:.leading,spacing:10) {
                        Button {inspected=record} label:{
                            ImageFilePreview(url:url,fit:true).frame(height:270).clipped().clipShape(RoundedRectangle(cornerRadius:18))
                                .overlay(alignment:.bottomTrailing){Label("查看原尺寸",systemImage:"arrow.up.left.and.arrow.down.right").font(.caption2.weight(.medium)).padding(8).background(.regularMaterial,in:Capsule()).padding(9)}
                        }.buttonStyle(.plain).accessibilityLabel("查看作品原尺寸")
                        resultActions(record,url:url)
                    }
                }
            }
        }
    }
    private func resultActions(_ record:NexusGeneratedImage,url:URL)->some View {
        VStack(alignment:.leading,spacing:8) {
            NexusImageRecipePanel(record:record,currentModel:modelName)
            if let frames=record.providerGIFFrames {
                Text("服务商返回的真实 GIF · \(frames) 帧（上方为首帧预览）").font(.footnote)
                if let anim=NexusImageHistory.animationURL(record){NexusProviderGIFPreviewButton(url:anim)}else{Text("动画文件缺失，只能导出首帧。").font(.caption)}
            }
            HStack {
                ShareLink(item:NexusImageHistory.animationURL(record) ?? url) { Label(NexusImageHistory.animationURL(record) != nil ? "分享 GIF" : (record.providerGIFFrames==nil ? "分享":"分享首帧"),systemImage:"square.and.arrow.up") }
                #if os(iOS)
                Button {Task {await saveToPhotos(NexusImageHistory.animationURL(record) ?? url)}} label:{Label("存相册",systemImage:"square.and.arrow.down")}.disabled(savingPhotos || busy)
                #endif
                Spacer()
                Button("以此图继续修改"){useReference(url)}.disabled(busy || !editReady || loadingReferences || loadingMask || canvasExpansion != nil)
            }.font(.footnote)
            if record.original != nil {
                if record.original?.extensionName=="gif",record.providerGIFFrames==nil {
                    Text("服务商返回静态 GIF（单帧）；不作为动画展示。").font(.caption2).foregroundStyle(.secondary)
                }
                NexusOriginalExportRow(record:record,saveToPhotos: {
                    #if os(iOS)
                    if let url=await NexusOriginalExportRow.verify(record) {await saveToPhotos(url)}
                    else {error="原文件校验不通过，未写入相册。"}
                    #endif
                })
            }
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
                if let gifURL {
                    ShareLink(item:gifURL){Label("分享 / 保存真实 GIF",systemImage:"square.and.arrow.up")}
                    if model != nil {Button("将此 GIF 加入工程资料"){localGIFProject=true}.disabled(busy || makingGIF)}
                }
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
            Text(remoteJob?.displayProgress ?? ("上次保存回执："+context.state.label+"（本次尚未查询）")).font(.footnote).foregroundStyle(.secondary)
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
        return makingGIF || loadingReferences || loadingMask || !providerReady || (!referenceImages.isEmpty && !editReady) || !supportsCurrent || (canvasExpansion==nil && empty)
    }
    private var generationTitle:String {
        if !results.isEmpty {return referenceImages.isEmpty ? "重新按当前参数生成":"以当前参考图继续编辑"}
        return referenceImages.isEmpty ? "生成图像":"编辑图像"
    }
    private func reloadSubmission(){submissionSlot=NexusImageSubmissionJournal.read(credentialKey)}
    @ViewBuilder private var pendingSubmissionSection:some View {
        if submissionSlot != .empty {
            VStack(alignment:.leading,spacing:8){
                Text("上一次图像提交尚未核实").font(.headline)
                if case let .pending(e)=submissionSlot {
                    Text("\(e.at.formatted(date:.abbreviated,time:.shortened)) · \(e.mode=="edit" ? "编辑":"生成") \(e.count) 张")
                    Text("本机请求号："+e.id.uuidString).font(.caption.monospaced()).textSelection(.enabled)
                }else{Text("上次提交的本机凭据无法读取。")}
                Text("服务端可能仍在运行或计费，已拦住重复提交。先查服务商的任务或账单；此编号不代表服务端已受理。")
                    .font(.footnote).foregroundStyle(.secondary)
                HStack{
                    Button("刷新本机凭据"){reloadSubmission()}
                    Button("已核对服务商状态…"){confirmUnlockSubmission=true}
                }
            }.padding(10).nexusGlass(radius:14)
        }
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
            if providerReady {Text(costEstimate).font(.caption).foregroundStyle(.secondary)}
            Button {confirmGeneration=true} label:{
                Text(generationTitle).font(.body.weight(.semibold)).frame(maxWidth:.infinity).frame(height:52)
                    .foregroundStyle(Color.chatPaper).background(Color.primary,in:Capsule())
            }.buttonStyle(.plain).opacity(generationDisabled || submissionSlot != .empty ? 0.35:1)
                .disabled(generationDisabled || submissionSlot != .empty)
        }
    }
    private var managedQuoteDimensions:NexusImageQuoteDimensions? {
        guard managedMode,providerReady,let routeID=managedRoute?.route_id else{return nil}
        return NexusImageQuoteDimensions(managedRouteID:routeID,model:modelName,options:options,references:referenceImages.count,mask:mask != nil)
    }
    @MainActor private func refreshManagedQuote() async {
        managedQuoteReceipt=nil
        guard let dims=managedQuoteDimensions,let model else{return}
        do {
            let body=try JSONEncoder().encode(dims)
            let receipt=try await NexusImageService.managedJSON(NexusImageQuoteReceipt.self,request:model.client.makeRequest("api/images/quote",method:"POST",body:body,timeout:15),limit:8192)
            guard !Task.isCancelled,managedOrigin==NexusManagedImageScope.read(model),dims==managedQuoteDimensions else{return}
            managedQuoteReceipt=receipt
        }catch{}
    }
    private var providerSection:some View {
        VStack(alignment:.leading,spacing:6) {
            if jobSettings != nil {
                Text("异步协议仅用于纯文本生成；参考图编辑仍走明确配置的同步编辑入口。").font(.caption2).foregroundStyle(.secondary)
            }
            Text(managedMode ? (modelName.isEmpty ? "服务器服务尚未接通":"服务器默认模型："+modelName):("目标模型："+modelName+" · "+(NexusImageRequest.endpoint(endpoint)?.host ?? "未配置"))).font(.caption2).foregroundStyle(.secondary)
            Text(costEstimate).font(.caption2).foregroundStyle(.secondary)
            if let model {
                NexusImageQuoteView(model:model,dimensions:managedMode ? managedQuoteDimensions : NexusImageQuoteDimensions(
                    endpoint:referenceImages.isEmpty ? endpoint:editsEndpoint,
                    profileID:credentialKey,model:modelName,options:options,references:referenceImages.count,mask:mask != nil))
            }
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
        if managedMode,let d=managedQuoteDimensions,let quote=managedQuoteReceipt?.display(for:d,at:Date()){return quote}
        if let price=estimatedUnitPrice,price.isFinite,price>=0,price<=1_000_000,["CNY","USD"].contains(currency) {
            let total=price*Double(n)
            if total==0 {return "手工参考单价为 0 "+currency+"；不代表服务免费或实际扣款为零。"}
            let amount=total<0.000001 ? "<0.000001":String(format:"%.6f",total)
            return "参考费用："+amount+" "+currency+"（手工单价 × \(n) 张，非实时报价）。"
        }
        return "预计费用：未配置服务商价格。将提交 \(n) 张，实际计费以服务商为准。"
    }
    private var availableSizes:[String]{featureLimits?.sizes ?? NexusImageOptions.sizes}
    private var availableQualities:[String]{featureLimits?.qualities ?? NexusImageOptions.qualities}
    private var supportsCurrent:Bool{featureLimits?.accepts(options) ?? true}
    private var canvasChoices:[String]{NexusImageCanvas.sizes.filter{availableSizes.contains($0)}}
    private var parameters: some View {
        VStack(alignment:.leading,spacing:8) {
            Picker("比例 / 分辨率",selection:$options.size) {
                ForEach(availableSizes,id:\.self) { Text($0=="auto" ? "服务默认":$0).tag($0) }
                if !availableSizes.contains(options.size){Text(options.size+"（该配置不支持）").tag(options.size)}
            }.disabled(canvasExpansion != nil)
            if canvasExpansion != nil {Text("扩展画布已固定与遮罩相同的尺寸。").font(.caption2).foregroundStyle(.secondary)}
            Picker("清晰度",selection:$options.quality) {
                ForEach(availableQualities,id:\.self) { Text(["auto":"自动","low":"标准","medium":"较高","high":"最高","standard":"标准","hd":"高清"][$0] ?? $0).tag($0) }
                if !availableQualities.contains(options.quality){Text(options.quality+"（该配置不支持）").tag(options.quality)}
            }
            Stepper("生成数量 \(options.count) 张",value:$options.count,in:1...3)
            if let featureLimits {
                Text("本机声明支持最多 \(featureLimits.maxCount) 张，不是供应商实时验证。").font(.caption2).foregroundStyle(.secondary)
                if !supportsCurrent {
                    Text("历史或当前参数与此服务的声明不一致，已禁止生成。请选择可用参数。").font(.caption).foregroundStyle(.orange)
                    if canvasExpansion==nil{Button("切换到该配置可用参数"){options=featureLimits.conform(options)}.font(.caption)}
                }
            }
        }.padding(10).nexusGlass(radius:15)
    }
    private var referenceSection: some View {
        VStack(alignment:.leading,spacing:9) {
            
            #if os(iOS)
            if editReady {
                PhotosPicker(selection:$photoItems,maxSelectionCount:max(1,4-referenceImages.count),selectionBehavior:.ordered,matching:.images) {
                    Label(referenceImages.isEmpty ? "添加参考图":"添加参考图 · \(referenceImages.count)/4",systemImage:"plus.circle")
                }.disabled(referenceImages.count>=4 || loadingReferences || loadingMask || canvasExpansion != nil)
                    .onChange(of:photoItems) { _,items in if !items.isEmpty {loadReferences(items)} }
                if referenceImages.count==1 && canvasExpansion==nil {
                    PhotosPicker(selection:$maskItem,matching:.images) { Label(mask==nil ? "选择透明 PNG 遮罩（可选）":"更换遮罩",systemImage:"square.dashed") }
                        .disabled(busy || loadingReferences || loadingMask)
                        .onChange(of:maskItem) { _,item in
                            guard let item else {loadingMask=false;return}
                            guard !busy,!loadingReferences,!loadingMask,referenceImages.count==1,canvasExpansion==nil else {
                                maskItem=nil
                                return
                            }
                            let token=UUID()
                            referenceToken=token
                            loadingMask=true
                            Task {
                                let bytes=try? await item.loadTransferable(type:Data.self)
                                guard referenceToken==token,maskItem==item else {return}
                                // Clear picker selection after this attempt so the same item
                                // can be selected again after a transient Photos read failure.
                                defer {loadingMask=false;maskItem=nil}
                                // Retain the existing mask until its replacement validates.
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
            
            if loadingReferences || loadingMask { ProgressView("读取所选图片") }
            if referenceImages.count==1 && editReady {
                if canvasExpansion==nil {
                    Button {showPaintMask=true} label:{Label("在参考图上画遮罩",systemImage:"paintbrush.pointed")}
                        .disabled(busy || loadingMask || loadingReferences)
                }
                HStack {
                    Button {guard let fallback=canvasChoices.first else{return};canvasSize=canvasChoices.contains(options.size) ? options.size:fallback;showCanvas=true } label:{Label("扩展画布",systemImage:"arrow.up.left.and.arrow.down.right")}
                        .disabled(loadingReferences || loadingMask || canvasChoices.isEmpty)
                    if canvasUndo != nil {Spacer();Button("恢复未扩展图"){restoreCanvas()}}
                }.font(.footnote)
                if let expansion=canvasExpansion {Text("已准备 \(expansion.placement.rawValue) · \(expansion.size)；透明外缘与8像素以内过渡遮罩待编辑。").font(.caption2).foregroundStyle(.secondary)}
            }
            if !referenceImages.isEmpty {
                
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(alignment:.top,spacing:10) {
                        ForEach(Array(referenceImages.enumerated()),id:\.offset) { index,data in
                            VStack(spacing:4) {
                                if let image=nexusImageFromData(data) {
                                    image.resizable().scaledToFill().frame(width:82,height:65).clipped().clipShape(RoundedRectangle(cornerRadius:10))
                                }
                                Text("\(index+1) · 参考").font(.caption2)
                                HStack(spacing:3) {
                                    Button{moveReference(index,-1)}label:{Image(systemName:"chevron.left").frame(width:26,height:24)}
                                        .disabled(index==0).accessibilityLabel("参考图\(index+1)前移")
                                    Button{moveReference(index,1)}label:{Image(systemName:"chevron.right").frame(width:26,height:24)}
                                        .disabled(index+1==referenceImages.count).accessibilityLabel("参考图\(index+1)后移")
                                    Button(role:.destructive){removeReference(index)}label:{Image(systemName:"xmark").frame(width:26,height:24)}
                                        .accessibilityLabel("移除参考图\(index+1)")
                                }.buttonStyle(.borderless).disabled(busy || loadingMask || loadingReferences || canvasExpansion != nil)
                            }
                        }
                    }
                }
                Button("清除参考图与遮罩") {applyReferences([])}.font(.caption).disabled(busy)
            }
        }
    }
    private func applyReferences(_ data:[Data]){
        referenceToken=UUID();loadingReferences=false;loadingMask=false
        referenceImages=data;mask=nil;canvasUndo=nil;canvasExpansion=nil
        #if os(iOS)
        photoItems=[];maskItem=nil
        #endif
    }
    private func moveReference(_ index:Int,_ delta:Int){
        guard !busy,!loadingMask,!loadingReferences,canvasExpansion==nil,let updated=NexusReferenceOrder.move(referenceImages,at:index,by:delta) else{return}
        applyReferences(updated)
    }
    private func removeReference(_ index:Int){
        guard !busy,!loadingMask,!loadingReferences,canvasExpansion==nil,let updated=NexusReferenceOrder.remove(referenceImages,at:index) else{return}
        applyReferences(updated)
    }
    #if os(iOS)
    private func loadReferences(_ items:[PhotosPickerItem]) {
        guard !busy,!loadingReferences,!loadingMask,canvasExpansion==nil,items.count<=4-referenceImages.count else{photoItems=[];return}
        let token=UUID(),prior=referenceImages;referenceToken=token;loadingReferences=true;photoItems=[]
        Task {
            var decoded=[Data]()
            for item in items {
                guard referenceToken==token else{return}
                guard let bytes=try? await item.loadTransferable(type:Data.self),
                      let png=await NexusReferenceOrder.normalize(bytes) else {continue}
                decoded.append(png)
            }
            guard referenceToken==token,!busy,prior==referenceImages else {return}
            loadingReferences=false
            guard decoded.count==items.count,let merged=NexusReferenceOrder.append(prior,decoded) else {
                error="有参考图未能读取，原来的参考图与遮罩没有改动，请重新选择。";return
            }
            applyReferences(merged)
        }
    }
    #endif
    private func useReference(_ url:URL) {
        guard !busy,!loadingReferences,!loadingMask,canvasExpansion==nil else{return}
        let token=UUID();referenceToken=token;loadingReferences=true
        Task {
            guard let png=await NexusReferenceOrder.loadLocal(url) else {
                if referenceToken==token {loadingReferences=false;error="无法读取上一张作品作为参考图；原参考图没有改动。"}
                return
            }
            guard referenceToken==token,!busy else{return}
            applyReferences([png]);status="已用此图替换参考图，只有再次点击生成才会发送。"
        }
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
                    ForEach(canvasChoices,id:\.self){Text($0).tag($0)}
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
            status=url.pathExtension=="gif" ? "动态 GIF 已保存到系统相册。":"\(url.pathExtension.uppercased()) 文件已提交系统相册。";Haptics.success()
        }catch{self.error="系统相册写入失败，可通过分享导出。"}
    }
    #endif
    @MainActor private func start() {
        guard !busy,!generationDisabled,remoteContext==nil else {return}
        reloadSubmission()
        guard submissionSlot == .empty else{error="上一次提交尚未核实，未发起新请求。";return}
        if savedJobs[credentialKey] != nil {restoreRemote();return}
        let token=UUID();runID=token;busy=true;error=nil;status=nil;gifURL=nil
        let subjectText=subject,promptText=prompt,settings=options.normalized,isEdit = !referenceImages.isEmpty
        let expansion=canvasExpansion
        let expansionHint=expansion == nil ? "":"对透明新增画布自然延伸背景与主体边缘，保持遮罩不透明区域的人物身份、颜色和结构。"
        let full=[subjectText,promptText,expansionHint].filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.joined(separator:"\n")
        let refs=referenceImages,selectedMask=mask
        generation=Task {
            defer {
                NexusImageSubmissionJournal.finishWaiting(token)
                if runID==token {busy=false;generation=nil}
                reloadSubmission()
            }
            do {
                let key=managedMode ? "":(KeychainStore.load(key:credentialKey) ?? "")
                var request:URLRequest
                if managedMode {
                    guard let model,let managedRoute,managedRoute.valid,let routeID=managedRoute.route_id,
                          managedOrigin != nil,managedOrigin==NexusManagedImageScope.read(model) else {throw NexusImageRequestError.configuration}
                    let body:[String:Any]=["route_id":routeID,"model":modelName,"request_id":token.uuidString,"prompt":full,"size":settings.size,"quality":settings.quality,"count":settings.count,"references":refs.map{$0.base64EncodedString()},"mask":selectedMask.map{$0.base64EncodedString() as Any} ?? NSNull()]
                    request=model.client.makeRequest("api/images/managed-generate",method:"POST",body:try JSONSerialization.data(withJSONObject:body),timeout:180)
                } else {
                    request=try NexusImageRequest.make(generations:endpoint,edits:editsEndpoint,model:modelName,key:key,prompt:full,options:settings,references:refs,mask:selectedMask)
                }
                if let jobs=jobSettings,!isEdit,!jobs.valid(for:endpoint){throw NexusImageRequestError.configuration}
                try Task.checkCancellation()
                do {_=try NexusImageSubmissionJournal.reserve(credentialKey,id:token,edit:isEdit,count:settings.count)}
                catch {reloadSubmission();self.error="无法安全记录本次提交，请核对已有请求或本机空间。未发送。";return}
                request.setValue(token.uuidString,forHTTPHeaderField:"Idempotency-Key")
                if let jobs=jobSettings,!isEdit {
                    let receipt=try await NexusImageService.job(request)
                    // A validated provider receipt is durable evidence even if the
                    // user just stopped waiting. Save it before checking view runID.
                    let context=NexusImagePendingJob(jobID:receipt.job_id,state:receipt.status,subject:subjectText,prompt:promptText,options:settings,templateID:template.id,templateName:template.name,endpoint:endpoint,modelName:modelName,credentialKey:credentialKey,settings:jobs)
                    let recorded=persistRemote(context)
                    if recorded { _=NexusImageSubmissionJournal.settle(credentialKey,id:token) }
                    guard runID==token else{return} // do not resurrect a closed editor or start polling
                    remoteContext=context;remoteJob=receipt
                    if !recorded {error="已收到任务编号，但本机回执保存失败。防重复提交保护保留，请勿重发。"}
                    try await watchRemote(context:context,initial:receipt,key:key,token:token)
                    return
                }
                let outputs=try await NexusImageService.generate(request,maximum:settings.count,base64Only:managedMode)
                try Task.checkCancellation()
                guard runID==token,(!managedMode || managedOrigin==NexusManagedImageScope.read(model)) else {return}
                var made=[NexusGeneratedImage]()
                for data in outputs {
                    try Task.checkCancellation()
                    guard !managedMode || managedOrigin==NexusManagedImageScope.read(model) else{return}
                    let record=NexusGeneratedImage(id:UUID(),created:Date(),templateID:template.id,templateName:template.name,subject:subjectText,prompt:promptText,modelName:modelName,options:settings,isEdit:isEdit,canvasPlacement:expansion?.placement.rawValue,canvasSize:expansion?.size,providerGIFFrames:data.animation?.frameCount,original:data.receipt,sentReferenceCount:refs.count,sentMask:selectedMask != nil)
                    try NexusImageHistory.save(data.poster,record:record,animation:data.animation?.bytes,original:data.original);made.append(record);results=made
                }
                guard runID==token,(!managedMode || managedOrigin==NexusManagedImageScope.read(model)) else {return}
                results=made
                _=NexusImageSubmissionJournal.settle(credentialKey,id:token)
                status=made.count==settings.count ? "已保存 \(made.count) 张作品。":"服务商返回 \(made.count) 张，已保存；请求数量 \(settings.count) 张。"
                Haptics.success()
            } catch is CancellationError {
                // Stop never reports a server-side cancellation receipt that we did not receive.
            } catch {
                guard runID==token else {return}
                self.error=managedMode ? "图像请求尚未确认，请勿重复提交。":((error as? NexusImageRequestError)?.errorDescription ?? "图像请求或本机保存未完成，请检查服务配置和网络。")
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
    @discardableResult @MainActor private func persistRemote(_ context:NexusImagePendingJob)->Bool {
        guard context.credentialKey==credentialKey else{return false}
        var all=savedJobs
        if let old=all[credentialKey], old.jobID != context.jobID || old.endpoint != context.endpoint ||
            old.credentialKey != context.credentialKey || old.modelName != context.modelName || old.settings != context.settings {return false}
        all[credentialKey]=context
        guard let data=try? JSONEncoder().encode(all) else{return false}
        pendingJobData=data
        guard let stored=savedJobs[credentialKey] else{return false}
        return stored.jobID==context.jobID && stored.endpoint==context.endpoint &&
            stored.credentialKey==context.credentialKey && stored.modelName==context.modelName &&
            stored.settings==context.settings && stored.state==context.state
    }
    @MainActor private func clearRemote() {
        var all=savedJobs
        if let active=remoteContext,let stored=all[credentialKey],stored.jobID==active.jobID,stored.endpoint==active.endpoint {
            all.removeValue(forKey:credentialKey)
            if let data=try? JSONEncoder().encode(all){pendingJobData=data}
        }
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
                let frames=try await NexusImageService.jobOutputs(current,maximum:context.options.count,source:URL(string:context.endpoint))
                try Task.checkCancellation()
                guard runID==token else{return}
                let history=await NexusImageLibrarySnapshot.loadHistory()
                var made:[NexusGeneratedImage]=[]
                for (index,frame) in frames.enumerated() {
                    try Task.checkCancellation()
                    guard runID==token else{return}
                    if let existing=history.first(where:{$0.sourceJobID==context.jobID && $0.sourceJobEndpoint==context.endpoint && $0.sourceJobProvider==context.credentialKey && $0.sourceJobIndex==index}) {
                        guard let url=NexusImageHistory.imageURL(existing),(try? Data(contentsOf:url))==frame.poster,existing.providerGIFFrames==frame.animation?.frameCount else{throw NexusImageRequestError.malformed}
                        if let anim=frame.animation {guard let stored=NexusImageHistory.animationURL(existing),(try? Data(contentsOf:stored))==anim.bytes else{throw NexusImageRequestError.malformed}}
                        made.append(existing)
                    }else{
                        let record=NexusGeneratedImage(id:UUID(),created:Date(),templateID:context.templateID,templateName:context.templateName,subject:context.subject,prompt:context.prompt,modelName:context.modelName,options:context.options,isEdit:false,sourceJobID:context.jobID,sourceJobEndpoint:context.endpoint,sourceJobProvider:context.credentialKey,sourceJobIndex:index,providerGIFFrames:frame.animation?.frameCount,original:frame.receipt,sentReferenceCount:0,sentMask:false)
                        try NexusImageHistory.save(frame.poster,record:record,animation:frame.animation?.bytes,original:frame.original);made.append(record)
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



private struct NexusImageProjectReceipt:Codable,Equatable {
    let project_id:String;let asset_id:String;let sha256:String;let name:String
    let size_bytes:Int;let stored_at:Int64
    let frames:Int?;let mime:String?
}

private struct NexusImageProjectPicker:View {
    private struct Scope:Hashable {let server:String,cookie:String}
    private struct CatalogueRequest:Hashable {let scope:Scope?,refresh:UUID}
    @ObservedObject var model:AppModel
    let record:NexusGeneratedImage?
    let localGIF:URL?
    @Environment(\.dismiss) private var dismiss
    @State private var projects:[ProjectV2]=[]
    @State private var selected:String=""
    @State private var loading=true
    @State private var sending=false
    @State private var confirm=false
    @State private var error:String?
    @State private var receipt:NexusImageProjectReceipt?
    @State private var sendGIF=false
    @State private var localFrames:Int?
    @State private var catalogueScope:Scope?
    @State private var catalogueToken=UUID()
    @State private var refresh=UUID()
    @State private var confirmedScope:Scope?
    @State private var confirmedProject:String?
    @State private var sendingScope:Scope?
    private var currentScope:Scope? {
        let client=model.client
        guard model.authenticated,!model.locked,let cookie=model.cookie,!cookie.isEmpty,
              client.csrf?.isEmpty==false,client.baseURL.scheme?.lowercased()=="https",
              URL(string:model.serverURL.trimmingCharacters(in:.whitespacesAndNewlines))==client.baseURL else{return nil}
        return Scope(server:model.serverURL,cookie:cookie)
    }
    private var catalogueCurrent:Bool {catalogueScope != nil && catalogueScope==currentScope}
    init(model:AppModel,record:NexusGeneratedImage){self.model=model;self.record=record;localGIF=nil}
    init(model:AppModel,gifURL:URL){self.model=model;record=nil;localGIF=gifURL;_sendGIF=State(initialValue:true)}
    private var expectedFrames:Int? {record?.providerGIFFrames ?? localFrames}
    var body:some View {
        NavigationStack {
            Form {
                Section("要加入的作品") {
                    if let record {
                        if let url=NexusImageHistory.imageURL(record) {
                            ImageFilePreview(url:url,fit:true).frame(height:150)
                        }
                        Text(record.templateName)
                        if let frames=record.providerGIFFrames,NexusImageHistory.animationURL(record) != nil {
                            Picker("上传格式",selection:$sendGIF) {
                                Text("首帧 PNG").tag(false);Text("真实动态 GIF · \(frames) 帧").tag(true)
                            }.disabled(sending || receipt != nil)
                        }else if record.providerGIFFrames != nil{Text("本机动画文件缺失，只能上传首帧。").font(.caption)}
                    }else if let localGIF {
                        Text(localFrames.map{"本机真实 GIF · \($0) 帧"} ?? "正在核实本机 GIF")
                        NexusProviderGIFPreviewButton(url:localGIF)
                    }
                    Text("仅在确认后将选定文件上传到已登录的 Nexus 服务器工程资料，不提交给生成模型。失败不会移除本机作品。").font(.footnote).foregroundStyle(.secondary)
                }
                Section("选择工程") {
                    if currentScope==nil {Text("请先解锁并登录 HTTPS Nexus 服务器。")}
                    else if loading { ProgressView("读取真实工程列表") }
                    else if !catalogueCurrent || projects.isEmpty { Text("没有已确认的可用工程，请检查服务器连接") }
                    else {
                        Picker("工程",selection:$selected) {
                            Text("请选择").tag("")
                            ForEach(projects) { Text($0.displayName).tag($0.id) }
                        }.disabled(sending || receipt != nil || !catalogueCurrent)
                    }
                    Button("刷新工程目录"){refresh=UUID()}.disabled(sending || loading || currentScope==nil)
                }
                if sending,let sendingScope,sendingScope != currentScope {
                    Text("原会话的已确认操作尚未返回；不会向新会话重复发送。").font(.caption).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
                if let receipt,catalogueCurrent {
                    Section("服务器保存回执") {
                        Text("已存入 \(receipt.project_id)")
                        Text("\(receipt.size_bytes) 字节"+(receipt.frames.map{" · GIF \($0) 帧"} ?? ""))
                        Text("SHA256: \(receipt.sha256)").font(.caption2).textSelection(.enabled)
                        Text("服务器保存时间："+NexusProjectAssetHistory.displayDate(receipt.stored_at)).font(.caption)
                        Text("服务器已返回与提交文件一致的保存回执；可在工程资产目录独立领取复核。").font(.caption2).foregroundStyle(.secondary)
                    }
                } else {
                    Button(sending ? "正在保存…":"确认加入工程") {
                        guard catalogueCurrent else{return}
                        confirmedScope=catalogueScope;confirmedProject=selected;confirm=true
                    }
                        .disabled(loading || sending || !catalogueCurrent || selected.isEmpty || !projects.contains(where:{$0.id==selected}) || (sendGIF && expectedFrames==nil))
                }
            }
            .navigationTitle("加入工程资料")
            .toolbar { ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(sending)} }
            .task(id:CatalogueRequest(scope:currentScope,refresh:refresh)) { await reloadCatalogue() }
            .confirmationDialog("将\(sendGIF ? "实际动画 GIF":"首帧/静态 PNG")上传到 \(projects.first(where:{$0.id==selected})?.displayName ?? selected)？",isPresented:$confirm,titleVisibility:.visible) {
                Button("上传到此工程") { Task { await upload() } }
                Button("取消",role:.cancel){confirmedScope=nil;confirmedProject=nil}
            }
            .interactiveDismissDisabled(sending)
        }
    }
    @MainActor private func reloadCatalogue() async {
        let token=UUID();catalogueToken=token
        catalogueScope=nil;projects=[];selected="";receipt=nil
        confirm=false;confirmedScope=nil;confirmedProject=nil
        error=nil;loading=true
        defer {if catalogueToken==token{loading=false}}
        guard let scope=currentScope else{return}
        if let localGIF {
            let frames=await Self.validateLocalGIF(localGIF)
            guard catalogueToken==token,!Task.isCancelled,currentScope==scope else{return}
            localFrames=frames
        }
        let response=await model.fetchProjectsV2()
        guard catalogueToken==token,!Task.isCancelled,currentScope==scope else{return}
        error=response.error
        if response.error==nil {
            guard response.value.allSatisfy({!$0.id.isEmpty && $0.id.count<=200}),
                  Set(response.value.map(\.id)).count==response.value.count else{
                error="工程目录身份字段无效，未显示或提交。";return
            }
            projects=response.value;catalogueScope=scope
        }
        if localGIF != nil,localFrames==nil {error="本机动画未通过完整性校验，不能上传。"}
    }

    nonisolated private static func readUploadFile(_ url:URL,cap:Int)async->Data? {
        await Task.detached(priority:.utility){
            guard url.isFileURL,let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]),
                  info.isRegularFile==true,info.isSymbolicLink != true,let size=info.fileSize,(1...cap).contains(size),
                  let handle=try? FileHandle(forReadingFrom:url) else{return nil}
            defer {try? handle.close()}
            var data=Data()
            do {
                while data.count<=cap {
                    let block=try handle.read(upToCount:min(65536,cap+1-data.count)) ?? Data()
                    if block.isEmpty {break}
                    data.append(block)
                }
            }catch{return nil}
            return data.count==size && data.count<=cap ? data:nil
        }.value
    }

    nonisolated private static func validateLocalGIF(_ url:URL)async->Int?{
        guard let data=await readUploadFile(url,cap:8*1024*1024) else{return nil}
        return NexusProviderGIF.validated(data)?.frameCount
    }
    @MainActor private func upload() async {
        guard !sending,receipt==nil,let scope=confirmedScope,let id=confirmedProject,
              scope==catalogueScope,scope==currentScope,id==selected,!id.isEmpty,
              projects.contains(where:{$0.id==id}) else{return}
        confirmedScope=nil;confirmedProject=nil
        let client=model.client,isGIF=sendGIF,frames=expectedFrames
        sending=true;sendingScope=scope;error=nil;defer{sending=false;sendingScope=nil}
        let cap=(isGIF ? 8:12)*1024*1024
        let url=localGIF ?? record.flatMap{isGIF ? NexusImageHistory.animationURL($0):NexusImageHistory.imageURL($0)}
        guard let url,let data=await Self.readUploadFile(url,cap:cap) else {
            if scope==currentScope {error="文件不可读或超过服务器允许的大小；本机作品保留。"}
            return
        }
        guard !Task.isCancelled,scope==currentScope,scope==catalogueScope,id==selected else{return}
        var uploadData=data
        if isGIF {
            guard let asset=NexusProviderGIF.validated(data),asset.frameCount==frames else{
                error="动画完整性校验不通过；本机作品保留。";return
            }
            uploadData=asset.bytes
        }
        let digest=SHA256.hash(data:uploadData).map{String(format:"%02x",$0)}.joined()
        do {
            let format=isGIF ? "gif":"png"
            let payload=try JSONSerialization.data(withJSONObject:["project_id":id,"name":"Nexus-"+(record?.id.uuidString ?? url.deletingPathExtension().lastPathComponent)+"."+format,"sha256":digest,format+"_base64":uploadData.base64EncodedString()])
            guard scope==currentScope,scope==catalogueScope,id==selected else{return}
            // Use the same client that was confirmed, never a replacement login.
            let saved=try await client.decode(NexusImageProjectReceipt.self,path:isGIF ? "api/project-gifs/v1":"api/project-images/v1",method:"POST",body:payload)
            guard !Task.isCancelled,scope==currentScope,scope==catalogueScope,id==selected else{return}
            guard saved.project_id==id,saved.asset_id==digest,saved.sha256==digest,saved.size_bytes==uploadData.count,saved.stored_at>0,
                  isGIF ? (saved.frames==frames && saved.mime=="image/gif") : (saved.frames==nil && (saved.mime==nil || saved.mime=="image/png")) else {throw APIError.invalidResponse}
            receipt=saved
            Haptics.success()
        } catch let e as APIError {
            guard !Task.isCancelled,scope==currentScope,scope==catalogueScope,id==selected else{return}
            if e.statusCode==401 { model.handleUnauthorized() }
            error=e.statusCode==404 ? "工程不存在或所选格式的附件接口尚未接通；作品仍在本机。":"服务器未确认保存；作品仍在本机，可核对工程目录后重试。"
        } catch {
            guard !Task.isCancelled,scope==currentScope,scope==catalogueScope,id==selected else{return}
            self.error="服务器未确认保存；作品仍在本机，可核对工程目录后重试。"
        }
    }
}
