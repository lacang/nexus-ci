import SwiftUI
import Foundation
import UniformTypeIdentifiers

extension View {
    func nexusGlass(radius: CGFloat = 24) -> some View {
        modifier(NexusGlassSurface(radius: radius))
    }
}

// Treat glass as a purely visual background. Do not put an interactive glass
// container or any tap/drag gesture over nested Button/Menu controls.
private struct NexusGlassSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("nexus.glassIntensity") private var intensity = 1

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
    func body(content: Content) -> some View {
        content
            .background {
                decorativeSurface
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors:[
                    reduceTransparency || intensity == 0 ? Color.nexusSeparator : Color.white.opacity(scheme == .dark ? 0.20 : 0.68),
                    Color.nexusSeparator.opacity(scheme == .dark ? 0.52 : 0.32)
                ],startPoint:.topLeading,endPoint:.bottomTrailing), lineWidth:0.7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
    @ViewBuilder private var decorativeSurface: some View {
        if reduceTransparency || intensity == 0 {
            shape.fill(Color.nexusSurface)
        } else {
            #if compiler(>=6.2) && os(iOS)
            if #available(iOS 26.0, *) {
                if intensity == 2 {
                    Color.clear.glassEffect(.clear, in: shape)
                        .background(shape.fill(Color.nexusSurface.opacity(0.40)))
                }
                else { Color.clear.glassEffect(.regular, in: shape) }
            } else {
                shape.fill(.regularMaterial)
            }
            #else
            shape.fill(.regularMaterial)
            #endif
        }
    }
}

/// Measured from the user's 943×2048 reference screenshot, in reference
/// pixels. The conversion follows the actual content width (430pt on a
/// matching Pro Max), not the exported screenshot's pixel density.
struct NexusFeatureHubGeometry {
    let availableWidth: CGFloat
    let accessibility: Bool
    var canvasWidth: CGFloat { max(1,min(560,availableWidth.isFinite ? availableWidth:393)) }
    func points(_ referencePixels:CGFloat)->CGFloat { referencePixels*canvasWidth/943 }
    var columnCount:Int { accessibility || canvasWidth < 300 ? 1:2 }
    var cardMargin:CGFloat {points(52)}
    var columnGap:CGFloat {points(36)}
    var rowGap:CGFloat {points(36)}
    var cardHeight:CGFloat {points(251)}
    var cardRadius:CGFloat {points(42)}
    var cardTitleInset:CGFloat {points(45)}
    // A 34px glyph has a few pixels of typographic ascent before visible ink.
    var titleTop:CGFloat {points(47)}
    var titleSize:CGFloat {points(35)}
    var iconSize:CGFloat {points(54)}
    var iconBottomInset:CGFloat {points(47)}
    var navMargin:CGFloat {points(41)}
    var navDiameter:CGFloat {points(97)}
    var navHitDiameter:CGFloat {max(44,navDiameter)}
    var navToCardsGap:CGFloat {points(38)}
    var searchMargin:CGFloat {points(50)}
    var searchHeight:CGFloat {max(44,points(99))}
    var searchBottomInset:CGFloat {points(10)}
}

struct NexusFeatureHub: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @ScaledMetric(relativeTo:.headline) private var titleScale:CGFloat=1
    @State private var arranging = false
    @State private var orderDraft: [Tool] = []
    @AppStorage("nexus.favoriteTools") private var favoritesRaw = ""
    @AppStorage("nexus.toolOrder") private var orderRaw = ""
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // One authoritative registry for discovery, search, favourites and ordering.
    // IDs remain stable when labels change; new tools append automatically.
    enum Tool: String, CaseIterable, Identifiable {
        case images, health, schedules, skills, connectors, projects, documents, devices, ops, providers, settings, experts, recorder
        var id: String { rawValue }
        var title: String {
            switch self {
            case .images: return "图像工坊"
            case .health: return "健康"
            case .schedules: return "定时任务"
            case .skills: return "技能商店"
            case .experts: return "召唤专家"
            case .connectors: return "连接器商店"
            case .projects: return "工程"
            case .documents: return "资料空间"
            case .devices: return "设备"
            case .recorder: return "录音笔"
            case .ops: return "运维中心"
            case .providers: return "模型连接"
            case .settings: return "设置"
            }
        }
        var icon: String {
            switch self {
            case .images: return "photo.on.rectangle.angled"
            case .health: return "heart.text.square"
            case .schedules: return "clock.badge.checkmark"
            case .skills: return "puzzlepiece.extension"
            case .experts: return "person.3.fill"
            case .connectors: return "link.circle.fill"
            case .projects: return "folder"
            case .documents: return "doc.text"
            case .devices: return "desktopcomputer"
            case .recorder: return "mic.fill"
            case .ops: return "waveform.path.ecg"
            case .providers: return "point.3.connected.trianglepath.dotted"
            case .settings: return "gearshape"
            }
        }
        // Distinct semantic colors follow the reference's small colored
        // symbols rather than painting an identical accent tile behind each.
        var accent:Color {
            switch self {
            case .documents:return .nexusDynamic(light:0xF8D65B,dark:0xFFE17A)
            case .projects,.images:return .nexusDynamic(light:0x6CC5EC,dark:0x8CD9F7)
            case .schedules:return .nexusDynamic(light:0x728EEC,dark:0x98AEF9)
            case .skills:return .nexusDynamic(light:0x6ED68E,dark:0x92E6AA)
            case .experts:return .nexusDynamic(light:0xA18BE9,dark:0xC3ADFF)
            case .connectors:return .nexusDynamic(light:0x50BDB2,dark:0x85E4D9)
            case .providers:return .nexusDynamic(light:0x60CDB0,dark:0x81E8CC)
            case .health:return .nexusDynamic(light:0xEB718D,dark:0xFF8EA4)
            case .devices:return .nexusDynamic(light:0xA18BE9,dark:0xC3ADFF)
            case .recorder:return .nexusDynamic(light:0xE86E76,dark:0xFF939A)
            case .ops:return .nexusDynamic(light:0xEAA369,dark:0xFFC28B)
            case .settings:return .nexusDynamic(light:0x9FA2AA,dark:0xBFC3CC)
            }
        }
        var detail: String {
            switch self {
            case .images: return "图像模板与创作"
            case .health: return "睡眠、心脏、活动与健康趋势"
            case .schedules: return "自动运行与计划"
            case .skills: return "查找、安装和管理全局技能"
            case .experts:return "专业角色与多路协作"
            case .connectors: return "连接和管理已授权的服务"
            case .projects: return "GitHub 与跨端任务"
            case .documents: return "本机私有资料与回复收藏"
            case .devices: return "设备与在线状态"
            case .recorder: return "外接麦克风与本机录音"
            case .ops: return "太医与待办消息"
            case .providers: return "供应商与模型"
            case .settings: return "账户、外观与安全"
            }
        }
        var keywords: String {
            switch self {
            case .images: return "创作 模板 生成"
            case .health: return "Apple 健康 HealthKit 睡眠 心率 HRV 血氧 步数 体重 腕温 呼吸 运动"
            case .schedules: return "日程 自动化"
            case .skills: return "技能 SkillHub 智能体 工具"
            case .experts:return "专家团 角色 协作 顾问"
            case .connectors: return "连接器 插件 MCP 服务 授权"
            case .projects: return "文件 仓库"
            case .documents: return "资料 收藏 回复 文档 搜索"
            case .devices: return "服务器 Mac"
            case .recorder: return "录音 转写 WAV DJI 大疆 麦克风 USB 蓝牙"
            case .ops: return "通知 消息 监控"
            case .providers: return "API Key 供应商"
            case .settings: return "主题 账户 安全"
            }
        }
    }

    private var available: [Tool] { Tool.allCases }
    private var favorites: Set<Tool> {
        Set(favoritesRaw.split(separator: ",").compactMap { Tool(rawValue: String($0)) })
    }
    private var ordered: [Tool] {
        let saved = orderRaw.split(separator: ",").compactMap { Tool(rawValue: String($0)) }
        var seen = Set<Tool>()
        // Existing user-set order always wins; new installs start with the
        // document/project/image/schedule sequence in the reference.
        let initial:[Tool]=[.documents,.projects,.images,.schedules,.skills,.connectors,.experts,.health,.providers,.devices,.recorder,.ops,.settings]
        return (saved + initial + available).filter { available.contains($0) && seen.insert($0).inserted }
    }
    private var results: [Tool] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return ordered.filter {
            value.isEmpty || ($0.title + " " + $0.detail + " " + $0.keywords).localizedCaseInsensitiveContains(value)
        }
    }
    private var visibleTools:[Tool] {
        guard query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return results}
        // Favorites stay first without inserting disruptive section headings.
        return results.filter{favorites.contains($0)}+results.filter{!favorites.contains($0)}
    }
    private let paper=Color.nexusDynamic(light:0xFBFBFB,dark:0x151517)
    private let cardBorder=Color.nexusDynamic(light:0xE5E5E5,dark:0x37373B)

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let g=NexusFeatureHubGeometry(availableWidth:proxy.size.width,accessibility:dynamicTypeSize.isAccessibilitySize)
                VStack(spacing:0) {
                    header(g)
                        .padding(.bottom,g.navToCardsGap)
                    ScrollView {
                        if visibleTools.isEmpty {
                            EmptyStateView("没有匹配的工具", systemImage:"magnifyingglass",description:"换一个关键词重新搜索。")
                                .padding(g.cardMargin)
                        } else {
                            grid(visibleTools,geometry:g)
                                .padding(.horizontal,g.cardMargin)
                                .padding(.bottom,g.rowGap)
                        }
                    }
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .scrollDismissesKeyboard(.interactively)
                    .accessibilityIdentifier("hub.root")
                    #if os(iOS)
                    .scrollBounceBehavior(.always,axes:.vertical)
                    #endif
                    searchField(g)
                        .padding(.horizontal,g.searchMargin)
                        .padding(.bottom,g.searchBottomInset)
                }
                .frame(width:g.canvasWidth)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            }
            .background(paper.ignoresSafeArea())
            #if os(iOS)
            // Only the hub's root replaces its navigation bar. Pushed tools
            // explicitly restore native navigation so Back continues to work.
            .toolbar(.hidden,for:.navigationBar)
            #endif
            .sheet(isPresented: $arranging) {
                NavigationStack {
                    List {
                        ForEach(orderDraft) { tool in
                            HStack {
                                Label(tool.title, systemImage: tool.icon)
                                Spacer(minLength: 0)
                                Button { moveTool(tool, by: -1) } label: { NexusControlIcon(symbol: "chevron.up", size: 16) }
                                    .buttonStyle(.borderless).disabled(orderDraft.first == tool)
                                    .accessibilityLabel("上移 " + tool.title)
                                Button { moveTool(tool, by: 1) } label: { NexusControlIcon(symbol: "chevron.down", size: 16) }
                                    .buttonStyle(.borderless).disabled(orderDraft.last == tool)
                                    .accessibilityLabel("下移 " + tool.title)
                                Button { toggleFavorite(tool) } label: {
                                    NexusControlIcon(symbol: favorites.contains(tool) ? "star.fill" : "star", size: 17)
                                        .foregroundStyle(favorites.contains(tool) ? Color.nexusAccent : Color.nexusTextSecondary)
                                }.buttonStyle(.borderless)
                                .accessibilityLabel(favorites.contains(tool) ? "取消收藏" : "收藏")
                            }
                        }.onMove { from, to in
                            orderDraft.move(fromOffsets: from, toOffset: to)
                            orderRaw = orderDraft.map(\.rawValue).joined(separator: ",")
                            Haptics.tick()
                        }
                    }.navigationTitle("排列工具")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("完成") { arranging = false } }
                        #if os(iOS)
                        ToolbarItem(placement: .primaryAction) { EditButton() }
                        #endif
                    }
                }
            }
        }
    }
    private func moveTool(_ tool: Tool, by offset: Int) {
        guard let index = orderDraft.firstIndex(of: tool), orderDraft.indices.contains(index + offset) else { return }
        orderDraft.swapAt(index, index + offset)
        orderRaw = orderDraft.map(\.rawValue).joined(separator: ",")
        Haptics.tick()
    }
    private func toggleFavorite(_ tool: Tool) {
        var value = favorites
        if value.contains(tool) { value.remove(tool) } else { value.insert(tool) }
        favoritesRaw = value.map(\.rawValue).sorted().joined(separator: ",")
        Haptics.success()
    }
    private func arrangeTools() {
        searchFocused=false
        orderDraft=ordered;arranging=true
    }
    private func header(_ g:NexusFeatureHubGeometry)->some View {
        HStack(spacing:0) {
            Button {
                searchFocused=false
                model.drawerOpen=true
            } label:{
                Image(systemName:"line.3.horizontal").font(.system(size:g.points(43),weight:.medium))
                    .foregroundStyle(Color.nexusTextPrimary)
                    .frame(width:g.navDiameter,height:g.navDiameter)
                    .nexusControlGlass(radius:g.navDiameter/2)
                    .frame(width:g.navHitDiameter,height:g.navHitDiameter).contentShape(Rectangle())
            }.accessibilityLabel("打开侧栏").accessibilityIdentifier("hub.drawer")
            Spacer(minLength:0)
            Button {
                searchFocused=false
                model.showSettings=true
            } label:{
                Image(systemName:"gearshape").font(.system(size:g.points(43),weight:.medium))
                    .foregroundStyle(Color.nexusTextPrimary)
                    .frame(width:g.navDiameter,height:g.navDiameter)
                    .nexusControlGlass(radius:g.navDiameter/2)
                    .frame(width:g.navHitDiameter,height:g.navHitDiameter).contentShape(Rectangle())
            }.accessibilityLabel("设置").accessibilityIdentifier("hub.headerSettings")
                .contextMenu { Button("排序与收藏",systemImage:"slider.horizontal.3",action:arrangeTools) }
                .accessibilityAction(named:Text("排序与收藏"), arrangeTools)
        }
        .padding(.horizontal,g.navMargin)
        .frame(height:g.navHitDiameter)
        .buttonStyle(NexusPressStyle())
    }
    private func searchField(_ g:NexusFeatureHubGeometry)->some View {
        HStack(spacing:0) {
            Image(systemName:"magnifyingglass").font(.system(size:g.points(40),weight:.medium))
                .foregroundStyle(Color.nexusTextPrimary)
                .frame(width:max(44,g.points(100)),height:g.searchHeight)
                .accessibilityHidden(true)
            TextField("搜索",text:$query,prompt:Text("搜索").foregroundColor(Color.nexusTextSecondary))
                .textFieldStyle(.plain).font(.system(size:g.points(38)))
                .multilineTextAlignment(query.isEmpty ? .center:.leading)
                .focused($searchFocused).submitLabel(.search)
                .onSubmit {searchFocused=false}
                .accessibilityLabel("搜索工具").accessibilityIdentifier("hub.search")
            if query.isEmpty {
                Color.clear.frame(width:max(44,g.points(100)),height:g.searchHeight)
                    .allowsHitTesting(false).accessibilityHidden(true)
            } else {
                Button {query="";searchFocused=false} label:{Image(systemName:"xmark.circle.fill")
                    .foregroundStyle(Color.nexusTextSecondary)
                    .frame(width:max(44,g.points(100)),height:g.searchHeight).contentShape(Rectangle())
                }.accessibilityLabel("清空搜索").buttonStyle(NexusPressStyle())
            }
        }
        .frame(height:g.searchHeight)
        .nexusControlGlass(radius:g.searchHeight/2,interactive:false)
    }
    private func grid(_ items: [Tool],geometry g:NexusFeatureHubGeometry) -> some View {
        let columns=Array(repeating:GridItem(.flexible(minimum:0),spacing:g.columnGap),count:g.columnCount)
        return LazyVGrid(columns:columns,spacing:g.rowGap) {
            ForEach(items) { tool in
                entry(tool,geometry:g)
                    .contextMenu {
                        Button { toggleFavorite(tool) } label: {
                            Label(favorites.contains(tool) ? "取消收藏" : "收藏", systemImage: favorites.contains(tool) ? "star.slash" : "star")
                        }
                        Button("排序与收藏",systemImage:"slider.horizontal.3",action:arrangeTools)
                    }
                    .accessibilityAction(named:Text(favorites.contains(tool) ? "取消收藏":"收藏")){toggleFavorite(tool)}
            }
        }.buttonStyle(NexusPressStyle())
    }
    @ViewBuilder private func entry(_ tool: Tool,geometry g:NexusFeatureHubGeometry) -> some View {
        switch tool {
        case .images:
            NavigationLink { NexusImagesView(model: model).nexusVisibleNavigationBar() } label: { tile(tool,geometry:g) }
        case .health:
            NavigationLink { NexusHealthDashboardView().nexusVisibleNavigationBar() } label: { tile(tool,geometry:g) }.accessibilityIdentifier("hub.health")
        case .schedules:
            NavigationLink { NexusSchedulesView(model: model).nexusVisibleNavigationBar() } label: { tile(tool,geometry:g) }
        case .skills:
            NavigationLink { NexusSkillsView(model: model).nexusVisibleNavigationBar() } label: { tile(tool,geometry:g) }
        case .experts:
            NavigationLink { NexusExpertCatalogView(model:model,route:"hub"){model.activateExpertInQuick($0)}.nexusVisibleNavigationBar() } label: {tile(tool,geometry:g)}.accessibilityIdentifier("hub.experts")
        case .connectors:
            NavigationLink { ConnectorManagementView(model:model).nexusVisibleNavigationBar() } label: { tile(tool,geometry:g) }
        case .projects:
            Button { model.showFeatureHub = false; model.selectedTab = .projects } label: { tile(tool,geometry:g) }.accessibilityIdentifier("hub.projects")
        case .documents:
            NavigationLink { NexusDocumentsView(model:model).nexusVisibleNavigationBar() } label:{tile(tool,geometry:g)}
        case .recorder:
            NavigationLink { NexusSmartRecorderView().nexusVisibleNavigationBar() } label: { tile(tool,geometry:g) }.accessibilityIdentifier("hub.recorder")
        case .devices:
            Button { model.showFeatureHub = false; model.selectedTab = .devices } label: { tile(tool,geometry:g) }
        case .ops:
            Button { model.presentOps(.attention) } label: { tile(tool,geometry:g) }
        case .providers:
            NavigationLink { ProvidersView(model: model).nexusVisibleNavigationBar() } label: { tile(tool,geometry:g) }
        case .settings:
            Button { model.showSettings = true } label: { tile(tool,geometry:g) }.accessibilityIdentifier("hub.settings")
        }
    }
    private func tile(_ tool: Tool,geometry g:NexusFeatureHubGeometry) -> some View {
        let shape=RoundedRectangle(cornerRadius:g.cardRadius,style:.continuous)
        return VStack(alignment:.leading,spacing:g.points(8)) {
            Text(tool.title)
                .font(.system(size:min(g.titleSize*titleScale,g.accessibility ? 42:28),weight:.semibold))
                .foregroundStyle(Color.nexusTextPrimary)
                .lineLimit(g.accessibility ? nil:1).minimumScaleFactor(0.75)
            if g.accessibility {
                Text(tool.detail).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
            Spacer(minLength:g.points(14))
            Image(systemName:tool.icon)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size:g.iconSize,weight:.medium))
                .foregroundStyle(tool.accent)
                .frame(width:g.iconSize,height:g.iconSize,alignment:.center)
                .accessibilityHidden(true)
        }
        .padding(.top,g.titleTop)
        .padding(.horizontal,g.cardTitleInset)
        .padding(.bottom,g.iconBottomInset)
        .frame(maxWidth:.infinity,minHeight:g.cardHeight,maxHeight:g.accessibility ? nil:g.cardHeight,alignment:.topLeading)
        .background {
            shape.fill(Color.nexusSurface)
                .shadow(color:Color.black.opacity(0.035),radius:g.points(8),x:0,y:g.points(3))
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay {
            shape.strokeBorder(cardBorder,lineWidth:0.6)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children:.combine)
        .accessibilityHint(tool.detail)
        .accessibilityAddTraits(favorites.contains(tool) ? .isSelected:[])
        .accessibilityIdentifier("hub.tool."+tool.rawValue)
    }
}

struct NexusSchedulesView: View {
    @ObservedObject var model: AppModel
    @State private var filter = "全部"
    @State private var modifying:ScheduleChange?
    @State private var query = ""
    private let filters = ["全部", "已开启", "已暂停", "已完成", "未知"]
    private func category(_ status: String?) -> String {
        switch (status ?? "").lowercased() {
        case "enabled", "active", "scheduled", "pending", "ready", "running", "queued", "on": return "已开启"
        case "paused", "disabled", "off", "suspended": return "已暂停"
        case "completed", "done", "success", "finished": return "已完成"
        default: return "未知"
        }
    }
    private struct ScheduleKey:Hashable {let agent:String;let id:String}
    private struct ScheduleRow:Identifiable {let id:ScheduleKey;let task:TaskV2}
    private var hasSourceErrors:Bool {!(model.tasksV2?.errors ?? [:]).isEmpty}
    private var completeSnapshot:Bool {model.tasksV2 != nil && model.tasksV2Error == nil && !hasSourceErrors}
    private func canManage(_ task:TaskV2)->Bool {
        guard task.agent == "hermes",model.tasksV2Error == nil,category(task.status) != "已完成",category(task.status) != "未知" else{return false}
        guard !(model.tasksV2?.errors ?? [:]).keys.contains(where:{$0.lowercased().contains("hermes") || $0.lowercased().contains("schedule")}) else{return false}
        return (model.tasksV2?.scheduled ?? []).contains{ $0.agent==task.agent && $0.id==task.id && $0.schedule_scope=="personal" }
    }
    private var results: [ScheduleRow] {
        // Current plans supersede old run records for the same source/job.
        // Only explicitly personal schedules are shown; never infer from a title.
        let base = (model.tasksV2?.scheduled ?? []) + (model.tasksV2?.history ?? []).filter {
            let kind=($0.kind ?? "").lowercased()
            return kind.contains("schedul") || kind.contains("cron") || kind == "job"
        }
        var seen=Set<ScheduleKey>()
        return base.filter {
            $0.schedule_scope == "personal" &&
            seen.insert(ScheduleKey(agent:$0.agent ?? "",id:$0.id)).inserted &&
            (filter == "全部" || category($0.status) == filter) &&
            (query.isEmpty || [$0.title, $0.goal, $0.agent, $0.id].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(query.trimmingCharacters(in:.whitespacesAndNewlines)))
        }.map{ScheduleRow(id:ScheduleKey(agent:$0.agent ?? "",id:$0.id),task:$0)}
    }
    var body: some View {
        List {
            if model.tasksV2Error != nil { ErrorBanner("暂时无法刷新定时任务。现有记录可能已过期。") { Task { await model.refreshTasksV2() } } }
            if let errors = model.tasksV2?.errors {
                if !errors.isEmpty { DisclosureGroup("部分来源读取不完整") {
                    ForEach(errors.keys.sorted(), id: \.self) { key in Text(key + ": " + (errors[key] ?? "")).font(.caption).foregroundStyle(.secondary) }
                } }

            }
            Picker("状态", selection: $filter) { ForEach(filters, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
            if model.tasksV2 == nil && model.tasksV2Error == nil {
                LoadingRow("正在读取定时任务…")
            } else if results.isEmpty {
                if completeSnapshot {
                    Text(query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && filter == "全部" ? "暂无个人定时任务":"没有匹配的个人任务").foregroundStyle(.secondary)
                } else {
                    Text("尚未取得完整任务列表。").foregroundStyle(.secondary)
                }
            }
            ForEach(results) { row in
                let task=row.task
                Group {
                    if let agent = task.agent, !agent.isEmpty {
                        NavigationLink { TaskDetailV2View(model: model, agent: agent, taskId: task.id) } label: { personalScheduleRow(task) }
                    } else { personalScheduleRow(task) }
                }
                .contextMenu {
                    if canManage(task) {
                        ForEach(["edit",category(task.status) == "已暂停" ? "resume" : "pause","run","delete"],id:\.self) { key in
                            let change = ScheduleChange(action:key,job:task.id,title:task.title ?? task.id)
                            Button(change.verb,role:key == "delete" ? .destructive : nil) { modifying = change }
                        }
                    }
                }
            }
            Section {
                NavigationLink { TasksView(model:model) } label: { Label("工程任务",systemImage:"list.bullet.rectangle") }
                NavigationLink { NexusTechnicalSchedulesView(model:model) } label: { Label("运维计划",systemImage:"gearshape") }
            } footer:{
                Text("个人计划与系统维护独立。长按可管理已确认的 Dot 计划。")
            }
        }
        .toolbar { Button { modifying = ScheduleChange(action:"create",job:"",title:"Dot") } label: { Image(systemName:"plus") }.accessibilityLabel("新增定时任务") }
        .sheet(item:$modifying) { change in ScheduleAction(model:model,change:change) }
        .scrollContentBackground(.hidden).background(NexusBackdrop())
        .navigationTitle("定时任务").searchable(text: $query, prompt: "搜索任务")
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.refreshTasksV2() }.task { await model.refreshTasksV2() }
    }
    private func personalScheduleRow(_ task: TaskV2) -> some View {
        HStack(spacing:12) {
            Image(systemName:"calendar.badge.clock").font(.title2).foregroundStyle(Color.nexusAccent)
            VStack(alignment:.leading, spacing:4) {
                Text(task.title ?? "未命名任务").font(.headline)
                if category(task.status) == "已开启" {
                    Text(task.next_run_at.map{"下次 "+nexusClock($0)} ?? "下次时间待确认")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let last=task.last_run_at ?? task.finished_at {
                    Text("最近执行 "+nexusClock(last)).font(.caption).foregroundStyle(.secondary)
                }
                if !(task.timestamp_warnings ?? []).isEmpty {
                    Text("部分时间待核实").font(.caption2).foregroundStyle(Color.nexusWarning)
                }
            }
            Spacer()
            StatusPill(category(task.status),tone:category(task.status) == "已开启" ? .success : .neutral)
        }
        .padding(.vertical,6)
    }

}

struct NexusTechnicalSchedulesView: View {
    @ObservedObject var model: AppModel
    private var entries: [TaskV2] {
        (model.tasksV2?.scheduled ?? []).filter { $0.schedule_scope == "operations" || $0.schedule_scope == "unknown" || $0.schedule_scope == nil }
    }
    var body: some View {
        List {
            if model.tasksV2Error != nil {
                ErrorBanner("暂时无法刷新运维计划。现有记录可能已过期。"){Task{await model.refreshTasksV2()}}
            } else if model.tasksV2 == nil {
                LoadingRow("正在读取运维计划…")
            } else if !(model.tasksV2?.errors ?? [:]).isEmpty {
                Text("部分计划来源未接通。").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(["operations", "unknown"], id: \.self) { scope in
                Section(scope == "operations" ? "系统运维计划" : "用途待确认") {
                    let rows = entries.filter { ($0.schedule_scope ?? "unknown") == scope }
                    if rows.isEmpty,model.tasksV2 != nil,model.tasksV2Error == nil,(model.tasksV2?.errors ?? [:]).isEmpty {
                        Text("暂无记录").foregroundStyle(.secondary)
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, task in
                        if let agent = task.agent, !agent.isEmpty {
                            NavigationLink { TaskDetailV2View(model:model,agent:agent,taskId:task.id) } label: {
                                TaskV2Row(model:model,task:task)
                            }
                        } else { TaskV2Row(model:model,task:task) }
                    }
                }
            }
        }
        .navigationTitle("运维计划")
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.refreshTasksV2() }
        .task { await model.refreshTasksV2() }
    }
}

extension NexusLocalSkill {
    var declarations:NexusSkillDeclarations { NexusSkillDeclarations.parse(instruction) }
}

/// Only bounded declared metadata, not actual runtime grants or dependency health.
struct NexusSkillDeclarations {
    var fields:[String:String] = [:]
    static func parse(_ text:String) -> Self {
        var result=Self()
        let lines=text.components(separatedBy:.newlines)
        guard lines.first?.trimmingCharacters(in:.whitespaces)=="---" else {return result}
        var active:String?
        let allowed:Set<String>=["scenarios","dependencies","permissions"]
        for line in lines.dropFirst().prefix(100) {
            if line.trimmingCharacters(in:.whitespaces)=="---" {break}
            let trimmed=line.trimmingCharacters(in:.whitespaces)
            if let key=active,trimmed.hasPrefix("- ") {
                let prior=result.fields[key] ?? ""
                result.fields[key]=String((prior+(prior.isEmpty ? "":" · ")+String(trimmed.dropFirst(2))).prefix(500));continue
            }
            active=nil
            guard !line.hasPrefix(" "),let colon=line.firstIndex(of:":") else {continue}
            let key=String(line[..<colon]);guard allowed.contains(key) else {continue}
            let value=String(line[line.index(after:colon)...]).trimmingCharacters(in:.whitespaces)
            if value.hasPrefix("&") || value.hasPrefix("*") || value.hasPrefix("!") {continue}
            active=key
            if !value.isEmpty {result.fields[key]=String(value.prefix(500))}
        }
        return result
    }
    var scenarios:String {fields["scenarios"] ?? "未声明"}
    var dependencies:String {fields["dependencies"] ?? "未声明"}
    var permissions:String {fields["permissions"] ?? "未声明"}
    func references(_ key:String)->[String] {
        guard let value=fields[key] else {return []}
        let trim=CharacterSet(charactersIn:"[]\"' ").union(.whitespacesAndNewlines)
        return value.replacingOccurrences(of:" · ",with:",").split(separator:",").map{String($0).trimmingCharacters(in:trim)}.filter{!$0.isEmpty}.prefix(20).map{String($0.prefix(200))}
    }
}
enum NexusSkillStore {
    static func read() -> [NexusLocalSkill] {
        guard let data = UserDefaults.standard.data(forKey: "nexus.localSkills") else {
            let list = [
                NexusLocalSkill(name:"代码审查",instruction:"按严重程度列出实际缺陷，给出文件位置、复现步骤、最小修复和回归测试。缺少代码时明确告知。",source:"本机内置"),
                NexusLocalSkill(name:"工程交接",instruction:"汇总提供的工程资料，区分已验证成果、待核实、阻塞和下一步，保留来源与提交号。",source:"本机内置"),
                NexusLocalSkill(name:"直播复盘",instruction:"依据用户提供的数据核算成交、转化和投入产出，列出影响最大的三项问题与下一场可对照的测试。",source:"本机内置"),
                NexusLocalSkill(name:"资料核对",instruction:"逐条区分事实、推断、来源和待验证项。无法访问的资料请标记，不编造链接。",source:"本机内置")]
            save(list); return list
        }
        return (try? JSONDecoder().decode([NexusLocalSkill].self, from: data)) ?? []
    }
    static func save(_ skills: [NexusLocalSkill]) {
        if let data = try? JSONEncoder().encode(skills) { UserDefaults.standard.set(data, forKey: "nexus.localSkills") }
    }
    // Parse only plain scalar front matter for display; no code execution or guessed dependencies.
    static func candidate(_ text: String, fallback:String, source:String, version:String?=nil) -> NexusLocalSkill {
        let lines=text.components(separatedBy:.newlines)
        var fields=[String:String]()
        if lines.first?.trimmingCharacters(in:.whitespacesAndNewlines) == "---" {
            for line in lines.dropFirst() {
                if line.trimmingCharacters(in:.whitespacesAndNewlines) == "---" { break }
                guard let split=line.firstIndex(of:":") else { continue }
                let key=String(line[..<split]).trimmingCharacters(in:.whitespaces)
                let value=String(line[line.index(after:split)...]).trimmingCharacters(in:.whitespacesAndNewlines)
                if ["name","description","version"].contains(key),!value.isEmpty, value != "|" && value != ">" {
                    fields[key]=String(value.trimmingCharacters(in:CharacterSet(charactersIn:"\"'")).prefix(500))
                }
            }
        }
        return NexusLocalSkill(name:fields["name"] ?? fallback,instruction:text,source:source,version:version ?? fields["version"],description:fields["description"],enabled:true)
    }
    static func importFiles(_ urls:[URL]) throws -> [NexusLocalSkill] {
        var result=[NexusLocalSkill](), total=0
        func add(_ file: URL, source:String) throws {
            let values=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard values.isRegularFile == true,values.isSymbolicLink != true, result.count<50,
                  let size=values.fileSize,size<=256000,total+size<=5_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            let text=try readNexusText(file);total+=size
            result.append(candidate(text,fallback:file.deletingPathExtension().lastPathComponent,source:source))
        }
        for url in urls {
            let access=url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let value=try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            guard value.isSymbolicLink != true else { continue }
            if value.isDirectory == true {
                guard let enumerator=FileManager.default.enumerator(at:url,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles,.skipsPackageDescendants]) else { throw URLError(.cannotOpenFile) }
                let root=url.resolvingSymlinksInPath().standardizedFileURL.path+"/"
                for case let file as URL in enumerator {
                    let attrs=try file.resourceValues(forKeys:[.isSymbolicLinkKey])
                    if attrs.isSymbolicLink == true { enumerator.skipDescendants();continue }
                    guard file.lastPathComponent=="SKILL.md" else { continue }
                    let resolved=file.resolvingSymlinksInPath().standardizedFileURL.path
                    guard resolved.hasPrefix(root) else { continue }
                    try add(file,source:"本机文件 · "+url.lastPathComponent+"/"+String(resolved.dropFirst(root.count)))
                }
            } else { try add(url,source:"本机文件 · "+url.lastPathComponent) }
        }
        guard !result.isEmpty else { throw URLError(.fileDoesNotExist) }
        return result
    }
}

struct NexusSkillsView: View {
    @ObservedObject var model: AppModel
    var managementOnly=false
    @State private var skills = NexusSkillStore.read()
    @State private var query = ""
    @State private var category = "技能"
    @State private var name = ""
    @State private var instruction = ""
    @State private var source = ""
    @State private var version = ""
    @State private var description = ""
    @State private var enabled = true
    @State private var editID: UUID?
    @State private var historyID: UUID?
    @State private var editor = false
    @State private var importing = false
    @State private var zipImport = false
    @State private var zipApproval = false
    @State private var zipPending: Data?
    @State private var zipName = ""
    @State private var zipBusy = false
    @State private var gitImport = false
    @State private var trustedImport = false
    @State private var dshSnapshotImport=false
    @State private var batchReview = false
    @State private var candidates = [NexusLocalSkill]()
    @State private var chosen = Set<UUID>()
    @State private var problem: String?
    @State private var registry: NexusSkillCatalogResponse?
    @State private var legacyRegistry:Registry?
    @State private var showArchived=false
    @State private var catalogBusy=false
    @State private var catalogError:String?
    @State private var activeToggle:String?
    @State private var selectedServer:NexusSkillCatalogResponse.Item?
    @State private var serverText:String?
    @State private var serverPreviewError:String?
    @State private var pendingServerImport:NexusLocalSkill?
    private var catalogOrigin:String{SharedScope.fence(model,nonce:"installed-skills")}
    private struct CatalogReadKey:Hashable {let origin:String;let archive:Bool;let query:String}
    private var catalogReadKey:CatalogReadKey{.init(origin:catalogOrigin,archive:showArchived,query:query)}
    private struct ToggleReceipt:Decodable {let id:String;let enabled:Bool;let authorization_revision:Int}
    @State private var checkedSkills = [UUID:SkillCheckResult]()
    private struct SkillCheckResult:Decodable {
        struct Check:Decodable {let declaration:String;let status:String}
        let dependencies:[Check];let permissions:[Check];let scope:String
    }
    struct Registry:Decodable { var skills:[String]; var connectors:[String] }
    private func edit(_ skill: NexusLocalSkill, existing: Bool) {
        name=skill.name;instruction=skill.instruction;source=skill.source ?? "本机手写";version=skill.version ?? ""
        description=skill.description ?? "";enabled=skill.isEnabled
        editID=existing ? skill.id : skills.first(where:{$0.source != nil && $0.source != "本机手写" && $0.source != "本机内置" && $0.source == skill.source})?.id
        // Importing a replacement does not grant permission to re-enable it.
        if !existing, let editID, let old=skills.first(where:{$0.id==editID}) { enabled=old.isEnabled }
        editor=true
    }
    private func save(_ skill:NexusLocalSkill, preserveEnabled:Bool=false) {
        if let index=(skills.firstIndex(where:{$0.id == skill.id}) ?? skills.firstIndex(where:{skill.source != nil && skill.source != "本机手写" && skill.source != "本机内置" && $0.source==skill.source})) {
            let old=skills[index]
            skills[index]=NexusSkillHistory.replacing(old, with:skill, preserveEnabled:preserveEnabled)
            checkedSkills.removeValue(forKey:old.id)
        } else { skills.append(skill) }
        NexusSkillStore.save(skills)
    }
    var body: some View {
        Group {
            if managementOnly{mainList}
            else{NexusSkillMarketView(model:model)}
        }
    }
    private var mainList: some View {
        List {
            Section {
                if let registry {
                    Text("全局启用 \(registry.global_enabled_count ?? registry.items.filter{$0.global_enabled}.count) · 已发现 \(registry.observed_count-registry.archived_count)")
                        .font(.subheadline.weight(.medium))
                    if registry.global_scope=="installed_hermes_readonly_text"{Text("所有合规已安装 Hermes 技能全局按需读取 · 无需逐一授权").font(.caption).foregroundStyle(.secondary)}
                    if let matched=registry.matched_count{Text("已显示 \(registry.items.count) / \(matched)").font(.caption).foregroundStyle(.secondary)}
                    else if registry.bounded{Text("旧服务目录有上限，待服务更新").font(.caption).foregroundStyle(.secondary)}
                }
                Toggle("显示归档技能",isOn:$showArchived)
                if catalogBusy{ProgressView("读取真实技能目录")}
                if let catalogError{Text(catalogError).font(.caption).foregroundStyle(Color.nexusWarning)}
                if let problem{Text(problem).font(.caption).foregroundStyle(Color.nexusWarning)}
            }
            serverSkillSection
            Section {DisclosureGroup("本机文本与高级导入"){localSkillSection}}
        }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Color.nexusBackground)
            .searchable(text:$query,prompt:"搜索中文名称或技能标识")
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("我的技能")
            .task(id:catalogReadKey) {
                registry=nil;legacyRegistry=nil;selectedServer=nil;serverText=nil;pendingServerImport=nil
                try? await Task.sleep(nanoseconds:250_000_000)
                guard !Task.isCancelled else{return}
                await refreshCatalog()
            }
            .refreshable {await refreshCatalog()}
            .sheet(item:$selectedServer,onDismiss:{
                if let skill=pendingServerImport{pendingServerImport=nil;edit(skill,existing:false)}
            }){ item in serverDetail(item) }
            .fileImporter(isPresented:$importing,allowedContentTypes:[.text,.data,.folder],
                          allowsMultipleSelection:true,onCompletion:handleImport)
            .fileImporter(isPresented:$zipImport,allowedContentTypes:[.zip],onCompletion:pickZip)
            .confirmationDialog("在已登录天枢服务器预览 ZIP？",isPresented:$zipApproval,titleVisibility:.visible) {
                Button("发送 ZIP 并安全预览") { Task { await previewZip() } }
                Button("取消",role:.cancel) { zipPending=nil }
            } message: {
                Text(zipName+" 将发送给当前登录的私有 Nexus 服务器解析，不发送给模型，不安装、不执行、不保留压缩包。")
            }
            .sheet(isPresented:$dshSnapshotImport,onDismiss:finishGitImport) {
                NexusDSHSkillSnapshotsView(model:model) {skill in candidates=[skill];chosen=[skill.id];dshSnapshotImport=false}
            }
            .sheet(isPresented:$trustedImport,onDismiss:finishGitImport) {
                TrustedSkillDirectoryView(model:model) {skill in candidates=[skill];chosen=[skill.id];trustedImport=false}
            }
            .sheet(isPresented:$gitImport,onDismiss:finishGitImport) {
                GitHubSkillImportView(model:model) { skill in candidates=[skill];chosen=[skill.id];gitImport=false }
            }
            .sheet(isPresented:$batchReview) { batchSheet }
            .sheet(isPresented:$editor) { editorSheet }
            .sheet(isPresented:Binding(get:{historyID != nil},set:{if !$0 {historyID=nil}})) {
                if let id=historyID, let skill=skills.first(where:{$0.id==id}) {
                    NexusSkillHistoryView(skill:skill) { revision in
                        guard let idx=skills.firstIndex(where:{$0.id==id}), let restored=NexusSkillHistory.restoring(revision.id,in:skills[idx]) else {return}
                        skills[idx]=restored;checkedSkills.removeValue(forKey:id);NexusSkillStore.save(skills)
                        historyID=nil
                    }
                }
            }
    }
    private var connectionSection: some View {
        Section("连接") {
            NavigationLink{ConnectorManagementView(model:model)}label:{Label("连接器目录",systemImage:"link.circle")}
            DisclosureGroup("高级管理"){
                NavigationLink("自定义助手"){NexusAssistantsView()}
                NavigationLink("GitHub 工程"){RepositoryHub(model:model)}
                NavigationLink("服务器工具与技能"){ToolDirectory(model:model)}
                NavigationLink("Hermes 已有插件"){NexusPluginInventoryView(model:model)}
                NavigationLink("模型供应商"){ProvidersView(model:model)}
            }
            if let problem { Text(problem).foregroundStyle(.red) }
        }
    }
    @ViewBuilder private var serverSkillSection: some View {
        if let registry {
            let matches=registry.items.filter{$0.matches(query) && (showArchived || !$0.archived)}
            let groups=Array(Set(matches.map{$0.archived ? "归档":$0.category})).sorted{$0=="归档" ? false : $1=="归档" ? true : $0<$1}
            ForEach(groups,id:\.self){group in
                Section(group){
                    ForEach(matches.filter{($0.archived ? "归档":$0.category)==group}){item in
                        serverSkillRow(item)
                    }
                }
            }
            if matches.isEmpty{Section{Text("本次没有匹配的技能").foregroundStyle(.secondary)}}
            if registry.next_offset != nil {Section{Button("加载更多技能"){Task{await refreshCatalog(append:true)}}.disabled(catalogBusy)}}
        }else if let legacyRegistry {
            Section {
                Text("当前服务只返回旧目录，无法核实中文元数据及全局授权。").font(.subheadline).foregroundStyle(.secondary)
                DisclosureGroup("查看旧目录与本机导入"){
                    ForEach(Array(legacyRegistry.skills.filter{
                        (showArchived || !NexusSkillDisplay.archived($0)) &&
                        (query.isEmpty || (NexusSkillDisplay.label($0)+" "+$0).localizedCaseInsensitiveContains(query))
                    }.prefix(200)),id:\.self){id in
                        Button{Task{await importServer(id)}}label:{
                            VStack(alignment:.leading,spacing:3){
                                Text(NexusSkillDisplay.label(id)).foregroundStyle(.primary)
                                Text("旧目录 · 仅预览/本机导入").font(.caption).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }else if !catalogBusy {
            Section{Text("服务器目录尚未取得").font(.caption).foregroundStyle(.secondary)}
        }
    }
    private func serverSkillRow(_ item:NexusSkillCatalogResponse.Item) -> some View {
        HStack(alignment:.center,spacing:10){
            Button{serverText=nil;serverPreviewError=nil;selectedServer=item}label:{
                HStack(alignment:.top,spacing:10){
                    Image(systemName:NexusSkillDisplay.glyph(item.icon)).font(.title3)
                        .foregroundStyle(Color.nexusAccent).frame(width:42,height:42)
                        .background(Color.nexusAccent.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
                    VStack(alignment:.leading,spacing:3){
                        Text(item.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                        Text(item.purpose).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        Text(item.statusLabel).font(.caption2)
                            .foregroundStyle(item.global_enabled ? Color.nexusSuccess:Color.nexusTextSecondary)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if item.can_toggle{
                Button{
                    Task{await toggleServer(item)}
                }label:{
                    Text(item.global_enabled ? "停用":"启用").font(.caption.weight(.medium))
                        .frame(minWidth:44,minHeight:44)
                        .background(Color.nexusGroupedFill.opacity(0.55),in:RoundedRectangle(cornerRadius:10))
                }.buttonStyle(.plain).disabled(activeToggle != nil || catalogBusy)
                    .accessibilityLabel(item.title+(item.global_enabled ? " 停止全局共享":" 启用全局共享"))
            }else{
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical,4)
    }
    private func serverDetail(_ item:NexusSkillCatalogResponse.Item)->some View{
        NavigationStack{
            List{
                Section {
                    Label(item.title,systemImage:NexusSkillDisplay.glyph(item.icon)).font(.headline)
                    Text(item.purpose)
                    LabeledContent("可读取",value:item.available ? "是":"未确认")
                    LabeledContent("全局只读授权",value:item.global_enabled ? "已批准":"未启用")
                    LabeledContent("实际调用",value:item.call_verified ? "已核实":"尚未验证")
                    if item.archived{Text("该技能是归档项，不进入全局自动目录。").font(.caption)}
                    if !item.original_description.isEmpty{Text(item.original_description).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)}
                }
                Section("来源") {
                    DisclosureGroup("查看原始标识"){
                        Text(item.identifier).textSelection(.enabled)
                        Text(item.id).font(.caption).textSelection(.enabled)
                        if let sha=item.sha256{Text("SHA-256 "+sha).font(.caption.monospaced()).textSelection(.enabled)}
                    }
                    if let serverPreviewError{Text(serverPreviewError).font(.caption).foregroundStyle(Color.nexusWarning)}
                    if let serverText{
                        DisclosureGroup("实际技能文本"){Text(serverText).font(.caption.monospaced()).textSelection(.enabled)}
                        Button("导入本机文本副本"){
                            pendingServerImport=NexusSkillStore.candidate(serverText,fallback:item.identifier,source:"Hermes 服务器 · "+item.id,version:item.sha256)
                            selectedServer=nil
                        }
                        Text("本机副本仅供明确选择，不改变服务器权限。").font(.caption).foregroundStyle(.secondary)
                    }else if item.available{
                        Button("读取原文"){Task{await readServerText(item)}}
                    }
                }
            }.listStyle(.plain).scrollDismissesKeyboard(.interactively).navigationTitle("技能详情")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){selectedServer=nil}}}
        }
    }
    @MainActor private func refreshCatalog(append:Bool=false) async {
        let key=catalogReadKey
        guard !key.origin.isEmpty else{return}
        let previous=append ? registry:nil
        if append && previous?.next_offset == nil{return}
        let offset=previous?.next_offset ?? 0
        catalogBusy=true;catalogError=nil
        defer{if catalogReadKey==key{catalogBusy=false}}
        do{
            let path="api/nexus/skills-catalog/v2?include_archived="+(key.archive ? "true":"false")+"&query="+nexusQueryEncode(String(key.query.prefix(240)))+"&offset="+String(offset)+"&limit=100"
            var value=try await model.client.decode(NexusSkillCatalogResponse.self,path:path)
            guard catalogReadKey==key,!Task.isCancelled else{return}
            if let previous {let seen=Set(previous.items.map{$0.id});value.items=previous.items+value.items.filter{!seen.contains($0.id)}}
            registry=value;legacyRegistry=nil
        }catch{
            guard catalogReadKey==key,!Task.isCancelled else{return}
            if append{catalogError="下一页暂不可读取，请重试。";return}
            registry=nil
            catalogError="新目录尚不可用，可通过旧目录预览本机文本。"
            do{
                let value=try await model.client.decode(Registry.self,path:"api/nexus/catalog")
                if catalogReadKey==key,!Task.isCancelled{legacyRegistry=value}
            }catch{if catalogReadKey==key{legacyRegistry=nil;catalogError="服务器技能目录暂不可读取。"}}
        }
    }
    @MainActor private func toggleServer(_ item:NexusSkillCatalogResponse.Item) async {
        let scope=catalogOrigin
        guard !scope.isEmpty,activeToggle==nil,item.can_toggle,let sha=item.sha256,let revision=item.market_revision else{return}
        activeToggle=item.id;problem=nil
        defer{if scope==catalogOrigin{activeToggle=nil}}
        do{
            let result=try await model.decode(ToggleReceipt.self,path:"api/nexus/skills-catalog/toggle",method:"POST",payload:[
                "id":item.id,"sha256":sha,"expected_revision":revision,"enabled":!item.global_enabled
            ])
            guard scope==catalogOrigin,result.id==item.id else{return}
            await refreshCatalog()
        }catch{if scope==catalogOrigin{problem="全局状态未确认："+error.localizedDescription}}
    }
    @MainActor private func readServerText(_ item:NexusSkillCatalogResponse.Item) async {
        let scope=catalogOrigin
        guard !scope.isEmpty,let digest=item.sha256 else{return}
        do {
            let value=try await model.client.decode([String:String].self,path:"api/nexus/catalog/skill?name="+nexusQueryEncode(item.id))
            guard scope==catalogOrigin,selectedServer?.id==item.id else{return}
            guard value["sha256"]==digest,let text=value["text"] else{serverPreviewError="技能内容已变化，请刷新目录。";return}
            serverText=text;serverPreviewError=nil
        }catch{if scope==catalogOrigin,selectedServer?.id==item.id{serverPreviewError="未读取原始技能文本。"}}
    }
    @MainActor private func importServer(_ item:String) async {
        let scope=catalogOrigin
        guard !scope.isEmpty else{return}
        do {
            let result=try await model.client.decode([String:String].self,path:"api/nexus/catalog/skill?name="+nexusQueryEncode(item))
            guard scope==catalogOrigin else{return}
            if let value=result["text"] { edit(NexusSkillStore.candidate(value,fallback:NexusSkillDisplay.label(item),source:"Hermes 服务器 · "+item),existing:false) }
        } catch { if scope==catalogOrigin{problem=error.localizedDescription} }
    }
    private var localSkillSection:some View {
        Section("本机技能 · 明确选择才加载") {
            Button { importing=true } label: { Label("导入 SKILL.md、多个文件或文件夹",systemImage:"square.and.arrow.down") }
            Button { zipImport=true } label: { Label(zipBusy ? "正在安全预览 ZIP" : "导入 ZIP 文本技能",systemImage:"doc.zipper") }.disabled(zipBusy)
            Button { gitImport=true } label: { Label("从已授权 GitHub 仓库导入",systemImage:"arrow.down.doc") }
            Button {dshSnapshotImport=true} label:{Label("从 DSH Server / Mac 导入已审核技能",systemImage:"tray.and.arrow.down")}
            Button {trustedImport=true} label:{Label("可信已安装技能目录",systemImage:"checkmark.shield")}
            ForEach(skills.filter(matches)) { skill in skillRow(skill) }
            Button { edit(NexusLocalSkill(name:"",instruction:"",source:"本机手写"),existing:false);editID=nil } label: {
                Label("新增技能",systemImage:"plus")
            }
        }
    }
    private func matches(_ skill:NexusLocalSkill) -> Bool {
        query.isEmpty || (NexusSkillDisplay.label(skill.name)+" "+skill.name+" "+(skill.description ?? "")).localizedCaseInsensitiveContains(query)
    }
    private func skillRow(_ skill:NexusLocalSkill) -> some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Button(NexusSkillDisplay.label(skill.name)) {
                    guard skill.isEnabled else { return }
                    model.dotDraft += (model.dotDraft.isEmpty ? "" : "\n\n") + skill.instruction
                    model.showFeatureHub=false;model.selectedTab = .dot
                }.disabled(!skill.isEnabled)
                Spacer()
                Toggle("启用",isOn:enabledBinding(skill)).labelsHidden().accessibilityLabel(skill.name+" 启用状态")
                skillMenu(skill)
            }
            Text("本机文本副本").font(.caption).foregroundStyle(.secondary)
            if let text=skill.description,text.unicodeScalars.contains(where:{$0.value >= 0x4e00 && $0.value <= 0x9fff}) {
                Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            let declarations=skill.declarations
            DisclosureGroup("原文、来源、依赖和权限") {
                Text(skill.source ?? "来源未记录").font(.caption)
                if let version=skill.version{Text("版本："+version).font(.caption)}
                if let text=skill.description{Text(text).font(.caption).textSelection(.enabled)}
                Text("场景："+declarations.scenarios).font(.caption)
                Text("依赖："+declarations.dependencies).font(.caption)
                Text("权限声明："+declarations.permissions).font(.caption)
                Text("声明不代表已经授权或依赖已安装；本机只提供文本。").font(.caption2).foregroundStyle(.secondary)
                Button("核对现有连接器/技能状态") {Task{await checkSkill(skill)}}
                if let result=checkedSkills[skill.id] {
                    ForEach(Array((result.dependencies+result.permissions).enumerated()),id:\.offset) {_,row in
                        Text(row.declaration+" · "+skillCheckLabel(row.status)).font(.caption2)
                    }
                    Text(result.scope).font(.caption2).foregroundStyle(.secondary)
                }
            }.font(.caption)
            Text(skill.isEnabled ? "文本可显式选择；可执行能力未核验":"已停用").font(.caption2).foregroundStyle(.secondary)
        }
    }
    private func skillCheckLabel(_ value:String)->String {
        ["unavailable":"不可用","approved_read":"已批准只读（非本轮授权）","last_test_passed":"上次只读测试通过","configured_unverified":"已配置未验证","installed_text":"已安装文本","unknown":"未知，未检查"][value] ?? "未知"
    }
    @MainActor private func checkSkill(_ skill:NexusLocalSkill) async {
        let d=skill.declarations
        checkedSkills[skill.id]=nil
        do {
            let result=try await model.decode(SkillCheckResult.self,path:"api/nexus/skill-check",method:"POST",payload:["dependencies":d.references("dependencies"),"permissions":d.references("permissions")])
            guard skills.contains(where:{$0.id==skill.id && $0.instruction==skill.instruction}) else {return}
            checkedSkills[skill.id]=result
        } catch {problem="实际依赖信息不可用："+error.localizedDescription}
    }
    private func skillMenu(_ skill:NexusLocalSkill) -> some View {
        Menu {
            Button("查看与编辑/更新") { edit(skill,existing:true) }
            Button("版本历史（\(skill.revisions?.count ?? 0)）") { historyID=skill.id }
            Button("删除",role:.destructive) { skills.removeAll{$0.id==skill.id};checkedSkills.removeValue(forKey:skill.id);NexusSkillStore.save(skills) }
        } label: { Image(systemName:"ellipsis.circle").frame(width:44,height:44) }
    }
    private func enabledBinding(_ skill:NexusLocalSkill) -> Binding<Bool> {
        Binding<Bool>(get:{ skills.first(where:{$0.id==skill.id})?.isEnabled ?? false },set:{ flag in
            if let idx=skills.firstIndex(where:{$0.id==skill.id}) { skills[idx].enabled=flag;NexusSkillStore.save(skills) }
        })
    }
    private func handleImport(_ result: Result<[URL],Error>) {
        do {
            let imported=try NexusSkillStore.importFiles(result.get())
            if imported.count==1 { edit(imported[0],existing:false) }
            else { candidates=imported;chosen=Set(imported.map(\.id));batchReview=true }
        } catch { problem="导入失败（仅文本、最多50项、总量5MB，不执行导入内容）："+error.localizedDescription }
    }
    private func pickZip(_ result:Result<URL,Error>) {
        do {
            let url=try result.get()
            let access=url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let attrs=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard attrs.isRegularFile==true,attrs.isSymbolicLink != true,let size=attrs.fileSize,size>0,size<=5_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            let data=try Data(contentsOf:url)
            guard data.count<=5_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            zipPending=data;zipName=url.lastPathComponent;zipApproval=true
        } catch { problem="ZIP 读取失败："+error.localizedDescription }
    }
    private struct ZipPreview:Decodable {
        struct Skill:Decodable { let path:String;let text:String }
        let skills:[Skill]
    }
    @MainActor private func previewZip() async {
        guard let data=zipPending,model.authenticated else { zipPending=nil;problem="请先登录私有 Nexus 服务器";return }
        zipPending=nil;zipBusy=true;defer {zipBusy=false}
        do {
            var request=model.client.makeRequest("api/nexus/skill-zip-preview",method:"POST",body:data)
            request.setValue("application/zip",forHTTPHeaderField:"Content-Type")
            let (body,response)=try await APIClient.plainSession.data(for:request)
            guard let http=response as? HTTPURLResponse else {throw APIError.invalidResponse}
            guard (200..<300).contains(http.statusCode) else {throw APIError.http(http.statusCode,APIClient.errorMessage(body,status:http.statusCode))}
            let preview=try JSONDecoder().decode(ZipPreview.self,from:body)
            candidates=preview.skills.map { row in
                NexusSkillStore.candidate(row.text,fallback:row.path,source:"ZIP · "+zipName+"/"+row.path)
            }
            chosen=Set(candidates.map(\.id));batchReview=true
        } catch {problem="ZIP 预览失败："+error.localizedDescription}
    }
    private func finishGitImport() {
        if candidates.count==1 { let skill=candidates.removeFirst();edit(skill,existing:false) }
    }
    private var batchSheet: some View {
        NavigationStack {
            List {
                Section { Text("确认保存选定的文本技能；同一来源会更新现有技能。不会自动执行或安装依赖。").font(.footnote) }
                ForEach(candidates) { skill in batchRow(skill) }
            }
            .navigationTitle("审核 \(chosen.count) 项技能")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { batchReview=false;candidates=[] } }
                ToolbarItem(placement:.confirmationAction) { Button("确认导入/更新",action:saveBatch).disabled(chosen.isEmpty) }
            }
        }
    }
    private func batchRow(_ skill:NexusLocalSkill) -> some View {
        DisclosureGroup {
            Text(skill.instruction).font(.caption).textSelection(.enabled)
        } label: {
            Button { if chosen.contains(skill.id) { chosen.remove(skill.id) } else { chosen.insert(skill.id) } } label: {
                Label(skill.name,systemImage:chosen.contains(skill.id) ? "checkmark.circle.fill":"circle")
            }.buttonStyle(.plain)
        }
    }
    private func saveBatch() {
        for skill in candidates where chosen.contains(skill.id) { save(skill,preserveEnabled:true) }
        batchReview=false;candidates=[]
    }
    private var editorSheet: some View {
        NavigationStack {
            Form {
                TextField("名称",text:$name)
                TextField("简介",text:$description)
                TextField("版本（可选）",text:$version)
                Text(source).font(.caption).foregroundStyle(.secondary)
                Toggle("启用供显式选择",isOn:$enabled)
                TextEditor(text:$instruction).frame(minHeight:150)
                Text("当前仅加载文本，技能运行依赖和权限未核验。导入不会执行内容。").font(.footnote).foregroundStyle(.secondary)
                Button("保存",action:saveEditor).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || instruction.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            .scrollDismissesKeyboard(.interactively)
             .navigationTitle(editID==nil ? "技能审核":"更新技能")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("取消") { editor=false } } }
        }
    }
    private func saveEditor() {
        let candidate=NexusLocalSkill(id:editID ?? UUID(),name:name,instruction:instruction,source:source,
                         version:version.isEmpty ? nil:version,description:description.isEmpty ? nil:description,enabled:enabled)
        save(candidate);editor=false
    }

}

struct GitHubSkillImportView: View {
    @ObservedObject var model: AppModel
    let imported: (NexusLocalSkill)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var repo = ""
    @State private var path = "SKILL.md"
    @State private var error: String?
    @State private var loading = false
    struct Content: Decodable {
        let type: String
        let encoding: String?
        let content: String?
        let sha: String
        let size: Int
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("从已授权仓库读取指定文件") {
                    Picker("仓库",selection:$repo) {
                        Text("请选择").tag("")
                        ForEach(model.repos) { Text($0.full_name).tag($0.full_name) }
                    }
                    TextField("仓库内相对路径",text:$path).autocorrectionDisabled()
                    if model.repos.isEmpty { NavigationLink("配置/读取 GitHub 仓库") { RepositoryHub(model:model) } }
                    Text("仅读取你选择的仓库内文本文件；不使用任意 URL，不执行内容。读取后审核再保存。").font(.footnote).foregroundStyle(.secondary)
                    if let error { Text(error).foregroundStyle(.red) }
                    Button("读取并审核") { Task { await read() } }.disabled(loading || repo.isEmpty)
                }
            }.scrollDismissesKeyboard(.interactively).navigationTitle("GitHub 文本导入")
            .toolbar { Button("关闭") { dismiss() } }
        }
    }
    @MainActor private func read() async {
        let parts=path.components(separatedBy:"/")
        guard model.repos.contains(where:{$0.full_name==repo}),parts.allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".."}),
              parts.last?.lowercased().hasSuffix(".md") == true else { error="请选择仓库及有效 Markdown 相对路径。";return }
        let allowed=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-_.~"))
        let encoded=parts.compactMap{$0.addingPercentEncoding(withAllowedCharacters:allowed)}
        guard encoded.count==parts.count else { error="路径无效";return }
        loading=true;defer { loading=false }
        do {
            let value=try await GitSource.read("repos/"+repo+"/contents/"+encoded.joined(separator:"/"),as:Content.self)
            guard value.type=="file", value.encoding=="base64", value.size<=256000,
                  let raw=value.content,let data=Data(base64Encoded:raw,options:.ignoreUnknownCharacters),
                  data.count<=256000,let text=String(data:data,encoding:.utf8) else { throw URLError(.cannotDecodeContentData) }
            imported(NexusSkillStore.candidate(text,fallback:parts.last ?? "SKILL.md",source:"GitHub · "+repo+"/"+path,version:value.sha))
        } catch { self.error="读取未成功："+error.localizedDescription }
    }
}

struct TrustedSkillDirectoryView:View {
    @ObservedObject var model:AppModel
    let imported:(NexusLocalSkill)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var items:[Item]=[]
    @State private var query=""
    @State private var error:String?
    @State private var busy=false
    struct Item:Identifiable,Decodable {
        let name:String;let sha256:String;let status:String;let source:String;let display_name:String?
        var id:String{name+sha256}
    }
    struct Directory:Decodable {let items:[Item];let scope:String}
    var body:some View{
        NavigationStack{
            List{
                Section{
                    Text("仅显示服务器管理员明确确认内容摘要的已安装文本技能。未配置时为空，不伪造市场，不安装或执行外部代码。").font(.caption).foregroundStyle(.secondary)
                    if busy{ProgressView()}
                    if let error{Text(error).foregroundStyle(.red)}
                    if items.isEmpty{Text("无获批的可信技能").foregroundStyle(.secondary)}
                }
                ForEach(items.filter{!NexusSkillDisplay.archived($0.name) && (query.isEmpty || ($0.name+" "+($0.display_name ?? NexusSkillDisplay.label($0.name))).localizedCaseInsensitiveContains(query))}){ item in
                    VStack(alignment:.leading,spacing:4){
                        Text(item.display_name ?? NexusSkillDisplay.label(item.name)).font(.headline)
                        Text(item.source).font(.caption2)
                        Text(item.status=="approved_installed_text" ? "摘要一致，允许预览":"已变更或不可用").font(.caption)
                        Button("读取已批准文本并审核"){Task{await load(item)}}.disabled(busy || item.status != "approved_installed_text")
                    }
                }
            }.listStyle(.plain).navigationTitle("可信技能目录").searchable(text:$query).scrollDismissesKeyboard(.interactively).task{await refresh()}
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
        }
    }
    @MainActor private func refresh() async{
        busy=true;defer{busy=false}
        do{let directory=try await model.client.decode(Directory.self,path:"api/nexus/trusted-skill-catalog");items=directory.items}
        catch{items=[];self.error="服务器目录不可用："+error.localizedDescription}
    }
    @MainActor private func load(_ item:Item) async{
        busy=true;defer{busy=false}
        do{
            let path="api/nexus/trusted-skill-preview?name="+nexusQueryEncode(item.name)+"&sha256="+item.sha256
            let response=try await model.client.decode([String:String].self,path:path)
            guard let text=response["text"],response["sha256"]==item.sha256 else {throw URLError(.badServerResponse)}
            imported(NexusSkillStore.candidate(text,fallback:item.name,source:"已批准服务器技能 · "+item.name,version:item.sha256))
        }catch{self.error="预览失败："+error.localizedDescription}
    }
}
