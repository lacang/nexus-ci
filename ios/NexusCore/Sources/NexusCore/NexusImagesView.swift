import SwiftUI
import Foundation

#if os(iOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
private final class ImageNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct NexusImagesView: View {
    @AppStorage("nexus.image.endpoint") private var endpoint = ""
    @AppStorage("nexus.image.model") private var imageModel = ""
    @AppStorage("nexus.image.favorites") private var favoriteString = ""
    @State private var apiKey = ""
    @State private var draftEndpoint = ""
    @State private var draftModel = ""
    @State private var configError: String?
    @State private var query = ""
    @State private var category = "全部"
    @State private var selected: NexusImageTemplate?
    @State private var showConfig = false
    @State private var onlyFavorites = false
    @State private var descriptionText = ""
    @State private var dictating = false
    private var favorites: Set<String> { Set(favoriteString.split(separator: ",").map(String.init)) }
    private var templates: [NexusImageTemplate] {
        NexusImageCatalog.all.filter {
            (category == "全部" || $0.category == category) && (!onlyFavorites || favorites.contains($0.id)) &&
            (query.isEmpty || ($0.name + $0.category + $0.prompt).localizedCaseInsensitiveContains(query))
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(["全部"] + Array(Set(NexusImageCatalog.all.map(\.category))).sorted(), id: \.self) { value in
                            Button { category = value } label: {
                                Text(value).font(.subheadline).padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(category == value ? Color.nexusAccent.opacity(0.19) : Color.chatFill, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Toggle("只看收藏", isOn: $onlyFavorites).font(.subheadline)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(templates) { item in
                        card(item).onTapGesture { selected = item }.accessibilityAction { selected = item }
                    }
                }
            }.padding(16)
        }
        .safeAreaInset(edge:.bottom) {
            HStack {
                TextField("描述一幅图像",text:$descriptionText,axis:.vertical).lineLimit(1...4).textFieldStyle(.plain)
                #if os(iOS)
                Button { dictating = true } label: { Image(systemName:"mic").frame(width:35,height:44) }
                    .sheet(isPresented:$dictating) { NexusDictationSheet { descriptionText += $0 } }
                #endif
                Button { selected = NexusImageTemplate(id:"free",category:"创作",name:"自由创作",symbol:"photo",prompt:"") } label: { Image(systemName:"arrow.up.circle.fill").font(.title) }.disabled(descriptionText.isEmpty)
            }.padding(.horizontal,16).padding(.vertical,3).nexusGlass(radius:26).padding(.horizontal,15)
        }
        .navigationTitle("图像工坊")
        #if os(iOS)
        .searchable(text:$query,placement:.navigationBarDrawer(displayMode:.automatic),prompt:"搜索创作方案")
        #else
        .searchable(text:$query,prompt:"搜索创作方案")
        #endif
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { draftEndpoint = endpoint; draftModel = imageModel; apiKey = KeychainStore.load(key: "nexus_image_key") ?? ""; configError = nil; showConfig = true } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("配置图像服务") } }
        .sheet(item: $selected) { item in
            NexusImageEditor(template: item, endpoint: endpoint, modelName: imageModel,initial:descriptionText)
        }
        .sheet(isPresented: $showConfig, onDismiss: { apiKey = "" }) {
            NavigationStack {
                Form {
                    Section("自有图像服务") {
                        TextField("HTTPS 完整 images/generations 地址", text: $draftEndpoint).autocorrectionDisabled().onChange(of: draftEndpoint) { new in if new != endpoint { apiKey = "" } }
                        TextField("模型 ID", text: $draftModel)
                        SecureField("API Key", text: $apiKey)
                        if let configError { Text(configError).foregroundStyle(.red) }
                        Button("保存配置") {
                            let clean = draftEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard let url = URL(string: clean), url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else {
                                configError = "请输入有效的 HTTPS 接口地址。"; return
                            }
                            endpoint = clean; imageModel = draftModel
                            if apiKey.isEmpty { KeychainStore.delete(key: "nexus_image_key") }
                            else { KeychainStore.save(apiKey, key: "nexus_image_key") }
                            showConfig = false
                        }
                        Text("仅在你按下生成时，将提示词发送至指定 HTTPS 服务。可能产生费用。卡片为风格示例，生成后展示你的作品。").font(.caption)
                    }
                }.navigationTitle("图像服务").toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showConfig = false } } }
            }
        }
    }
    private func card(_ item: NexusImageTemplate) -> some View {
        Color.clear.aspectRatio(0.81,contentMode:.fit)
            .overlay {
                if let data = try? Data(contentsOf:NexusImageEditor.imageFile(item.id)),let image = nexusImageFromData(data) {
                    image.resizable().scaledToFill()
                } else {
                    #if os(iOS)
                    if let sample = SampleAtlas.get(item.id) { Image(uiImage:sample).resizable().scaledToFill() }
                    #else
                    Text(item.category)
                    #endif
                }
            }.clipped()
            .overlay(LinearGradient(colors:[.clear,.clear,.black.opacity(0.63)],startPoint:.top,endPoint:.bottom))
            .overlay(alignment:.bottomLeading) { Text(item.name).font(.subheadline.bold()).foregroundStyle(.white).padding(13) }
            .clipShape(RoundedRectangle(cornerRadius:22))
            .overlay(alignment:.topTrailing) {
                Button {
                    var next = favorites
                    if next.contains(item.id) { next.remove(item.id) } else { next.insert(item.id) }
                    favoriteString = next.sorted().joined(separator:",")
                } label: { Image(systemName:favorites.contains(item.id) ? "heart.fill" : "heart").foregroundStyle(.white).frame(width:40,height:40).background(.black.opacity(0.24),in:Circle()) }.buttonStyle(.plain).padding(7).accessibilityLabel("收藏")
            }
    }
}

struct NexusImageEditor: View {
    let template: NexusImageTemplate
    let endpoint: String
    let modelName: String
    var initial = ""
    @State private var subject = ""
    @State private var prompt = ""
    @State private var busy = false
    @State private var imageData: Data?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    static func imageFile(_ id: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("NexusGeneratedImages", isDirectory: true)
        return dir.appendingPathComponent(id + ".png")
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("描述你的主体", text: $subject, axis: .vertical).textFieldStyle(.roundedBorder)
                    Text("方案提示词").font(.headline)
                    TextEditor(text: $prompt).frame(height: 170).padding(8).nexusGlass(radius: 14)
                    if let data = imageData, let image = nexusImageFromData(data) {
                        image.resizable().scaledToFit()
                        ShareLink(item: Self.imageFile(template.id)) { Label("保存或分享", systemImage: "square.and.arrow.up") }
                    }
                    if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                    Button {
                        Task { await generate() }
                    } label: {
                        HStack { if busy { ProgressView() }; Text(busy ? "生成中" : "生成图像") }.frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).disabled(busy || subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding(18)
            }.navigationTitle(template.name)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
                .task { subject = initial; prompt = template.prompt; imageData = try? Data(contentsOf: Self.imageFile(template.id)) }
        }
    }
    @MainActor private func generate() async {
        guard let url = URL(string: endpoint), url.scheme?.lowercased() == "https", url.host != nil, url.user == nil, url.password == nil,
              !modelName.isEmpty, let key = KeychainStore.load(key: "nexus_image_key"), !key.isEmpty else {
            error = "请先在图像工坊配置 HTTPS 服务、模型和 API Key。"; return
        }
        busy = true; error = nil
        defer { busy = false }
        let session = URLSession(configuration: .ephemeral, delegate: ImageNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            var request = URLRequest(url: url, timeoutInterval: 180)
            request.httpMethod = "POST"
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["model": modelName, "prompt": subject + "\n" + prompt, "n": 1])
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                error = "图像服务请求失败（HTTP " + String((response as? HTTPURLResponse)?.statusCode ?? 0) + "）。"; return
            }
            let decoded = try JSONDecoder().decode(ImageResponse.self, from: data)
            guard let item = decoded.data.first else { error = "服务未返回图像。"; return }
            var result: Data?
            if let b64 = item.b64_json { result = Data(base64Encoded: b64) }
            else if let address = item.url, let remote = URL(string: address), remote.scheme == "https", remote.user == nil, remote.password == nil {
                let (download, response) = try await session.data(from: remote)
                if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) { result = download }
            }
            guard let result, result.count <= 24 * 1024 * 1024, nexusImageFromData(result) != nil else { error = "未取得可读图像（上限 24 MB）。"; return }
            let file = Self.imageFile(template.id)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Normalize to PNG so the exported extension matches actual image bytes.
            #if os(iOS)
            guard let normalized = UIImage(data: result)?.pngData() else { error = "无法转换图像。"; return }
            #elseif canImport(AppKit)
            guard let image = NSImage(data: result), let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff), let normalized = bitmap.representation(using: .png, properties: [:]) else { error = "无法转换图像。"; return }
            #endif
            try normalized.write(to: file, options: .atomic)
            imageData = normalized
        } catch { self.error = "图像服务未完成，请检查网络、模型与接口配置。" }
    }
    private struct ImageResponse: Decodable { let data: [Item]; struct Item: Decodable { let b64_json: String?; let url: String? } }
}

#if os(iOS)
private enum SampleAtlas {
    static let cache = NSCache<NSString,UIImage>()
    static func get(_ id:String) -> UIImage? {
        if let hit = cache.object(forKey:id as NSString) { return hit }
        guard let i = NexusImageCatalog.all.firstIndex(where:{$0.id == id}),
              let url = Bundle.main.url(forResource:"atlas"+String(i/20),withExtension:"jpg"),
              let cg = UIImage(contentsOfFile:url.path)?.cgImage,
              let tile = cg.cropping(to:CGRect(x:i%4*240+7,y:i%20/4*240+8,width:226,height:224)) else { return nil }
        let result = UIImage(cgImage:tile)
        cache.countLimit = 60
        cache.setObject(result,forKey:id as NSString)
        return result
    }
}
#endif
