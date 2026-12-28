import SwiftUI
struct RouteChoice {
    var provider = "", model = "", effort = ""
    var label:String { model.isEmpty ? "跟随 Hermes" : shortModel(model) + " · " + effortName(effort) }
}
func effortName(_ value:String) -> String {
    ["":"自动","low":"低","medium":"中","high":"高","xhigh":"极高","none":"关闭","max":"最高","minimal":"极低","no_think":"关闭"][value] ?? value
}
func shortModel(_ raw:String) -> String {
    let value = raw.replacingOccurrences(of:"-[0-9]{6}$",with:"",options:.regularExpression)
    let known = ["glm-5-4":"GLM 5.4","glm-5.4":"GLM 5.4","glm-5.3":"GLM 5.3","deepseek-flash":"DeepSeek Flash","deepseek-v4-pro":"DeepSeek V4 Pro","hy4-flash":"混元 4 Flash"]
    return known[value] ?? value.replacingOccurrences(of:"-",with:" ").capitalized
}
struct ModelPanel: View {
    @ObservedObject var model: AppModel
    let dot: Bool
    @State var choice: RouteChoice
    @State private var search = ""
    @State private var levels = [String:[String:[String]]]()
    @State private var details = [String:[String:ProviderModelDetail]]()
    @State private var loadingLevels = true
    @State private var levelsProblem: String?
    private struct Origin: Hashable { let server:String; let login:String; let conversation:String }
    @State private var catalogOrigin:Origin?
    @State private var openedOrigin:Origin?
    @State private var capabilityRequest = UUID()
    private var origin:Origin? {
        guard model.authenticated, !model.locked, let cookie=model.cookie, !cookie.isEmpty else { return nil }
        let session=dot ? model.dotSessionId:model.quickStore.current.id.uuidString
        guard model.chatPrivacyPermits(dot ? "hermes":"quick",session) else{return nil}
        return Origin(server:model.serverURL, login:cookie,conversation:session ?? "new:dot")
    }
    @State private var prefs = ModelPreferences.load()
    @State private var showHidden = false
    @State private var expanded = Set<String>()
    @State private var rename: ModelIdentity?
    @State private var aliasDraft = ""
    @State private var naming = false
    @Environment(\.dismiss) private var dismiss

    private var options: [String] { levels[choice.provider]?[choice.model] ?? [] }
    private var providers: [Provider] {
        guard let origin, catalogOrigin == origin, model.providersError == nil else { return [] }
        return model.providers.filter { $0.isConfigured && $0.isEnabled }
    }
    private var strengths: [String] { [""] + NexusPickerPolicy.distinctNonempty(options) }
    private var canApply: Bool {
        origin != nil && origin==openedOrigin && NexusPickerPolicy.canApply(dot:dot,provider:choice.provider,model:choice.model,
            known:known(ModelIdentity(provider:choice.provider,model:choice.model)),effort:choice.effort,
            verified:!loadingLevels && levelsProblem == nil, supported:options)
    }
    private var favoriteRows: [ModelIdentity] {
        var rows = [ModelIdentity]()
        for p in providers {
            for name in p.models ?? [] {
                if prefs.favorite(p.id,name) && (showHidden || !prefs.isHidden(p.id,name)) {
                    rows.append(ModelIdentity(provider:p.id,model:name))
                }
            }
        }
        return rows
    }
    private var recentRows: [ModelIdentity] {
        prefs.recent.filter { item in
            known(item) && !prefs.favorite(item.provider,item.model) && (showHidden || !prefs.isHidden(item.provider,item.model))
        }
    }

    var body: some View {
        NavigationStack { panelList }
            .onAppear {openedOrigin=origin}
            .onChange(of:origin) { value in
                if value != openedOrigin {dismiss()}
            }
    }

    private var panelList: some View {
        List {
            if search.isEmpty {
                currentSection
                if providers.count > 1 { providerSection }
                reasoningSection
                shortcutSections
            }
            if !search.isEmpty && !providers.contains(where: { !filteredNames($0).isEmpty }) {
                Label("没有匹配的模型", systemImage:"magnifyingglass").foregroundStyle(.secondary)
            }
            supplierSections
            if search.isEmpty {
                orderingSection
                NavigationLink("管理供应商与密钥") { ProvidersView(model:model) }
            }
            errorSection
        }
        .nexusGroupedList()
        .nexusNavigationSurface()
        .searchable(text:$search,prompt:"搜索全部模型")
        .navigationTitle(dot ? "Dot 使用的模型":"选择模型")
        .alert("自定义显示名称",isPresented:$naming) {
            TextField("留空恢复默认",text:$aliasDraft)
            Button("保存",action:saveAlias)
            Button("取消",role:.cancel) {}
        } message: { Text("只改变本机显示名，不改变服务端模型 ID。") }
        .toolbar { panelToolbar }
        .task(id: origin) { await preparePanel() }
        .onDisappear { capabilityRequest = UUID() }
    }

    @ToolbarContentBuilder private var panelToolbar: some ToolbarContent {
        ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
        ToolbarItem(placement:.confirmationAction) {
            Button("应用",action:applyChoice).disabled(!canApply)
        }
    }

    private var currentSection: some View {
        Section {
            VStack(alignment:.leading,spacing:NexusSpace.xs) {
                Text(choice.model.isEmpty ? (dot ? "跟随 Hermes":"请选择模型") : display(choice.provider,choice.model))
                    .font(NexusFont.headline).lineLimit(2)
                if !choice.model.isEmpty {
                    Text("请求模型 ID："+choice.model).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    Text(model.providerName(choice.provider)+" · "+effortName(choice.effort))
                        .font(NexusFont.callout).foregroundStyle(Color.nexusTextSecondary)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,3)
            if dot { followHermesButton }
        }
    }

    private var followHermesButton: some View {
        Button { choice = RouteChoice() } label: {
            HStack {
                Label("跟随 Hermes 会话",systemImage:"sparkles")
                Spacer()
                if choice.model.isEmpty { Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.nexusAccent) }
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(NexusPressStyle())
        .accessibilityAddTraits(choice.model.isEmpty ? .isSelected : [])
    }

    private var providerSection: some View {
        Section("供应商") {
            ScrollView(.horizontal,showsIndicators:false) {
                NexusGlassControlGroup(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(providers) { provider in providerChip(provider) }
                    }
                }
            }
        }
    }

    private func providerChip(_ provider: Provider) -> some View {
        let selected = provider.id == choice.provider
        let names = prefs.ordered(provider.id, provider.models ?? [], showHidden:showHidden)
        let target = NexusPickerPolicy.chipModel(current:selected ? choice.model : nil,
            preferred:provider.selected_model,visible:names)
        return Button {
            guard let target else { return }
            pick(provider.id,target)
        } label: {
            HStack(spacing:6) {
                if selected { Image(systemName:"checkmark").font(.caption.weight(.semibold)) }
                Text(provider.name).font(NexusFont.callout.weight(.medium)).lineLimit(1)
            }
            .padding(.horizontal,14).frame(minHeight:44)
            .nexusControlGlass(radius: 22, tint: selected ? Color.nexusAccent.opacity(0.18) : nil)
            .foregroundStyle(selected ? Color.nexusAccent:Color.nexusTextPrimary)
            .contentShape(Rectangle())
        }.buttonStyle(NexusPressStyle())
        .disabled(target == nil)
        .accessibilityHint(target == nil ? "没有可选模型" : "选择供应商")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var reasoningSection: some View {
        if !choice.model.isEmpty {
            Section("推理强度") {
                if loadingLevels {
                    LoadingRow("正在读取模型支持的档位…")
                } else if let problem = levelsProblem {
                    ErrorBanner("未能核实推理档位："+problem) { Task { await refreshLevels() } }
                } else if options.isEmpty {
                    Text(choice.effort.isEmpty ? "使用模型默认档位" : "原先选择的档位目前不可用，尚未切换。")
                        .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    if let pair=NexusBinaryReasoning(options) {
                        NexusBinaryReasoningControl(pair:pair,value:choice.effort) {choice.effort=$0}
                    } else {strengthGrid}
                    if let source=details[choice.provider]?[choice.model]?.reasoning_source, !source.isEmpty {
                        Text(source).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !choice.effort.isEmpty && !loadingLevels && (levelsProblem != nil || !options.contains(choice.effort)) {
                    Button("改用默认档位") { choice.effort = "" }
                        .accessibilityHint("清除无法核实的旧档位后，可以应用模型。")
                }
            }
        }
    }

    private var strengthGrid: some View {
        NexusGlassControlGroup(spacing: 8) {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:82),spacing:8)],spacing:8) {
                ForEach(strengths,id:\.self) { level in strengthChip(level) }
            }
        }
    }

    private func strengthChip(_ level: String) -> some View {
        let selected = level == choice.effort
        return Button { choice.effort=level } label: {
            HStack(spacing:4) {
                if selected { Image(systemName:"checkmark").font(.caption.weight(.semibold)) }
                Text(effortName(level)).font(NexusFont.callout.weight(.medium))
            }
            .frame(maxWidth:.infinity,minHeight:44)
            .foregroundStyle(selected ? Color.nexusAccent:Color.nexusTextPrimary)
            .nexusControlGlass(radius: 16, tint: selected ? Color.nexusAccent.opacity(0.18) : nil).contentShape(Rectangle())
        }
        .buttonStyle(NexusPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var orderingSection: some View {
        DisclosureGroup("显示与排序") {
            Picker("排序",selection:sortBinding) {
                ForEach(ModelSort.allCases,id:\.self) { sort in Text(sort.title).tag(sort) }
            }
            Toggle("查看已隐藏模型",isOn:$showHidden)
        }
    }

    private var sortBinding: Binding<ModelSort> {
        Binding<ModelSort>(get:{ prefs.sort },set:{ value in prefs.sort=value;prefs.save() })
    }

    @ViewBuilder private var shortcutSections: some View {
        if search.isEmpty {
            if !favoriteRows.isEmpty {
                Section("收藏") {
                    ForEach(favoriteRows) { item in shortcutRow(item) }
                }
            }
            if !recentRows.isEmpty {
                Section("最近使用") {
                    ForEach(recentRows) { item in shortcutRow(item) }
                }
            }
        }
    }

    @ViewBuilder private func shortcutRow(_ item: ModelIdentity) -> some View {
        if let provider = providers.first(where:{$0.id==item.provider}) { modelRow(provider,item.model) }
    }

    private var supplierSections: some View {
        ForEach(providers) { provider in supplierSection(provider) }
    }

    private func filteredNames(_ provider: Provider) -> [String] {
        let names=NexusPickerPolicy.distinctNonempty(prefs.ordered(provider.id,provider.models ?? [],showHidden:showHidden))
        return names.filter { name in
            search.isEmpty || (name+" "+display(provider.id,name)+" "+provider.name).localizedCaseInsensitiveContains(search)
        }
    }

    @ViewBuilder private func supplierSection(_ provider: Provider) -> some View {
        let names=filteredNames(provider)
        if !names.isEmpty {
            if !search.isEmpty {
                Section(provider.name) {
                    ForEach(names,id:\.self) { name in modelRow(provider,name) }
                }
            } else {
                Section {
                    DisclosureGroup(isExpanded:expandedBinding(provider.id)) {
                        ForEach(names,id:\.self) { name in modelRow(provider,name) }
                    } label: {
                        HStack {
                            Text(provider.name).font(NexusFont.headline)
                            Spacer()
                            Text("\(names.count) 个").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func expandedBinding(_ id:String) -> Binding<Bool> {
        Binding<Bool>(get:{ expanded.contains(id) },set:{ value in
            if value { expanded.insert(id) } else { expanded.remove(id) }
        })
    }

    private func modelRow(_ provider: Provider, _ name: String) -> some View {
        HStack(spacing:4) {
            modelSelectButton(provider,name)
            modelManagementButton(provider,name)
        }
    }

    private func modelSelectButton(_ provider:Provider,_ name:String) -> some View {
        let selected=choice.provider==provider.id && choice.model==name
        return Button { pick(provider.id,name) } label: {
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text(display(provider.id,name)).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                    Text(provider.name + (display(provider.id,name) == name ? "" : " · " + name))
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                    if selected { ModelMetadataLine(detail:details[provider.id]?[name]) }
                    if prefs.isHidden(provider.id,name) { Text("已隐藏").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if selected { Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.nexusAccent) }
            }.frame(minHeight:44).contentShape(Rectangle())
        }
        .buttonStyle(NexusPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func modelManagementButton(_ provider:Provider,_ name:String) -> some View {
        let item=ModelIdentity(provider:provider.id,model:name)
        let favorite=prefs.favorite(provider.id,name)
        let hidden=prefs.isHidden(provider.id,name)
        let selected=choice.provider==provider.id && choice.model==name
        return Menu {
            Text(provider.name+" · "+name)
            Button(favorite ? "取消收藏":"收藏") { prefs.toggleFavorite(item);prefs.save();Haptics.tick() }
            Button(hidden ? "取消隐藏":"隐藏模型") { prefs.toggleHidden(item);prefs.save() }
                .disabled(selected && !hidden)
            Button("设置显示名称") { rename=item;aliasDraft=prefs.alias(provider.id,name) ?? "";naming=true }
        } label: {
            Image(systemName:favorite ? "star.fill":"ellipsis.circle")
                .foregroundStyle(favorite ? Color.yellow:Color.nexusTextSecondary)
                .frame(width:44,height:44)
        }.buttonStyle(.plain).accessibilityLabel("管理模型 "+name)
    }

    @ViewBuilder private var errorSection:some View {
        if let error=model.providersError {
            ErrorBanner(error) { Task { await preparePanel() } }
        }
    }

    private func known(_ item:ModelIdentity) -> Bool {
        providers.contains { $0.id==item.provider && ($0.models ?? []).contains(item.model) }
    }
    private func display(_ provider:String,_ name:String) -> String {
        prefs.alias(provider,name) ?? shortModel(name)
    }
    private func pick(_ provider:String,_ name:String) {
        Haptics.tick()
        if name != choice.model || provider != choice.provider {
            choice=RouteChoice(provider:provider,model:name,effort:prefs.effort(provider,name))
        }
        search = ""
        expanded.insert(provider)
    }
    private func saveAlias() {
        if let rename { prefs.setAlias(aliasDraft,rename);prefs.save() }
    }
    private func applyChoice() {
        guard canApply else { return }
        Haptics.impact()
        prefs.select(ModelIdentity(provider:choice.provider,model:choice.model),effort:choice.effort,dot:dot)
        prefs.save()
        if dot { model.dotRoute=choice }
        else {
            let q=model.quickStore
            q.selectRoute(provider:choice.provider,model:choice.model,effort:choice.effort)
            if !loadingLevels && levelsProblem == nil { q.caps=levels }
        }
        dismiss()
    }
    @MainActor private func preparePanel() async {
        let ticket=UUID()
        capabilityRequest=ticket
        catalogOrigin=nil; levels=[:]; details=[:]; levelsProblem=nil; loadingLevels=true
        guard let start=origin else { loadingLevels=false;return }
        await model.refreshProviders()
        guard !Task.isCancelled, origin==start, capabilityRequest==ticket else {return}
        guard model.providersError == nil else { loadingLevels=false;return }
        catalogOrigin=start
        if !choice.provider.isEmpty { expanded.insert(choice.provider) }
        else if let first=providers.first { expanded.insert(first.id) }
        await refreshLevels()
    }
    @MainActor private func refreshLevels() async {
        guard let start=origin, catalogOrigin==start else { return }
        let ticket=UUID(), client=model.client
        capabilityRequest=ticket
        loadingLevels=true; levelsProblem=nil
        do {
            typealias Levels=[String:[String:[String]]]
            let verified=try await client.decode(Levels.self,path:"api/providers/capabilities")
            guard !Task.isCancelled, origin==start, capabilityRequest==ticket else {return}
            levels=verified
            // Prices/description are optional. A slow metadata endpoint must not block a verified switch.
            loadingLevels=false
            typealias Details=[String:[String:ProviderModelDetail]]
            let metadata=(try? await client.decode(Details.self,path:"api/providers/model-details")) ?? [:]
            guard !Task.isCancelled, origin==start, capabilityRequest==ticket else {return}
            details=metadata
        } catch {
            guard !Task.isCancelled, origin==start, capabilityRequest==ticket else {return}
            levelsProblem=error.localizedDescription; loadingLevels=false
        }
    }
}
