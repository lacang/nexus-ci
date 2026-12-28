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

struct NexusFeatureHub: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var arranging = false
    @State private var orderDraft: [Tool] = []
    @AppStorage("nexus.favoriteTools") private var favoritesRaw = ""
    @AppStorage("nexus.toolOrder") private var orderRaw = ""
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // One authoritative registry for discovery, search, favourites and ordering.
    // IDs remain stable when labels change; new tools append automatically.
    enum Tool: String, CaseIterable, Identifiable {
        case images, health, schedules, skills, projects, documents, search, devices, ops, providers, settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .images: return "图像工坊"
            case .health: return "健康"
            case .schedules: return "定时任务"
            case .skills: return "技能与连接"
            case .projects: return "工程"
            case .documents: return "资料空间"
            case .search: return "联网搜索"
            case .devices: return "设备"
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
            case .projects: return "folder"
            case .documents: return "doc.text"
            case .search: return "magnifyingglass"
            case .devices: return "desktopcomputer"
            case .ops: return "waveform.path.ecg"
            case .providers: return "point.3.connected.trianglepath.dotted"
            case .settings: return "gearshape"
            }
        }
        var detail: String {
            switch self {
            case .images: return "图像模板与创作"
            case .health: return "睡眠、心脏、活动与健康趋势"
            case .schedules: return "自动运行与计划"
            case .skills: return "本地技能与连接器"
            case .projects: return "GitHub 与跨端任务"
            case .documents: return "本机私有资料与回复收藏"
            case .search: return "仅批准搜索词与真实来源"
            case .devices: return "设备与在线状态"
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
            case .skills: return "插件 GPT 智能体 工具"
            case .projects: return "文件 仓库"
            case .documents: return "资料 收藏 回复 文档 搜索"
            case .search: return "搜索 网络 来源 引用"
            case .devices: return "服务器 Mac"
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
        return (saved + available).filter { available.contains($0) && seen.insert($0).inserted }
    }
    private var results: [Tool] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return ordered.filter {
            value.isEmpty || ($0.title + " " + $0.detail + " " + $0.keywords).localizedCaseInsensitiveContains(value)
        }
    }
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 280 : 145), spacing: NexusSpace.md)]
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NexusSpace.lg) {
                    if !results.isEmpty {
                        let pinned = results.filter { favorites.contains($0) }
                        if !pinned.isEmpty && query.isEmpty {
                            SectionTitle("收藏")
                            grid(pinned)
                            SectionTitle("全部工具")
                        } else if query.isEmpty {
                            SectionTitle("常用工具")
                        }
                        grid(query.isEmpty && !pinned.isEmpty ? results.filter { !favorites.contains($0) } : results)
                    } else {
                        EmptyStateView("没有匹配的工具", systemImage: "magnifyingglass", description: "换一个关键词重新搜索。")
                    }
                }.padding(NexusSpace.lg)
            }
            .navigationTitle("功能中心")
            .searchable(text: $query, prompt: "搜索工具")
            .scrollDismissesKeyboard(.interactively)
            #if os(iOS)
            .scrollBounceBehavior(.always, axes:.vertical)
            #endif
            .background(NexusSharedBackdrop())
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        orderDraft = ordered; arranging = true
                    } label: { NexusControlIcon(symbol: "slider.horizontal.3") }
                    .accessibilityLabel("排序与收藏").accessibilityIdentifier("hub.arrange")
                }
            }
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
    private func grid(_ items: [Tool]) -> some View {
        LazyVGrid(columns: columns, spacing: NexusSpace.md) {
            ForEach(items) { tool in
                entry(tool)
                    .contextMenu {
                        Button { toggleFavorite(tool) } label: {
                            Label(favorites.contains(tool) ? "取消收藏" : "收藏", systemImage: favorites.contains(tool) ? "star.slash" : "star")
                        }
                    }
            }
        }.buttonStyle(NexusPressStyle())
    }
    @ViewBuilder private func entry(_ tool: Tool) -> some View {
        switch tool {
        case .images:
            NavigationLink { NexusImagesView(model: model) } label: { tile(tool) }
        case .health:
            NavigationLink { NexusHealthDashboardView() } label: { tile(tool) }.accessibilityIdentifier("hub.health")
        case .schedules:
            NavigationLink { NexusSchedulesView(model: model) } label: { tile(tool) }
        case .skills:
            NavigationLink { NexusSkillsView(model: model) } label: { tile(tool) }
        case .projects:
            Button { model.showFeatureHub = false; model.selectedTab = .projects } label: { tile(tool) }.accessibilityIdentifier("hub.projects")
        case .documents:
            NavigationLink { NexusDocumentsView(model:model) } label:{tile(tool)}
        case .search:
            NavigationLink { NexusSearchView(model:model) } label:{tile(tool)}
        case .devices:
            Button { model.showFeatureHub = false; model.selectedTab = .devices } label: { tile(tool) }
        case .ops:
            Button { model.presentOps(.attention) } label: { tile(tool) }
        case .providers:
            NavigationLink { ProvidersView(model: model) } label: { tile(tool) }
        case .settings:
            Button { model.showSettings = true } label: { tile(tool) }.accessibilityIdentifier("hub.settings")
        }
    }
    private func tile(_ tool: Tool) -> some View {
        VStack(alignment: .leading, spacing: NexusSpace.sm) {
            HStack {
                Image(systemName: tool.icon).font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.nexusAccent)
                    .frame(width: 42, height: 42)
                    .background(Color.nexusAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                Image(systemName: favorites.contains(tool) ? "star.fill" : "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(favorites.contains(tool) ? Color.nexusAccent : Color.nexusTextTertiary)
                    .accessibilityHidden(true)
            }
            Text(tool.title).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
            if !query.isEmpty || dynamicTypeSize.isAccessibilitySize {
                Text(tool.detail).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    .fixedSize(horizontal:false, vertical:true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        .padding(NexusSpace.lg)
        .overlay(alignment:.bottom) {
            Rectangle().fill(Color.nexusSeparator.opacity(0.32)).frame(height:0.5)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(tool.detail)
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
    private var unknownCount: Int {
        (model.tasksV2?.scheduled ?? []).filter { $0.schedule_scope == nil || $0.schedule_scope == "unknown" }.count
    }
    private var results: [TaskV2] {
        let base = (model.tasksV2?.scheduled ?? []) + (model.tasksV2?.history ?? []).filter { ($0.kind ?? "").lowercased().contains("schedul") || ($0.kind ?? "").lowercased().contains("cron") }
        var seen = Set<String>()
        return base.filter {
            $0.schedule_scope == "personal" &&
            seen.insert(($0.agent ?? "") + ":" + $0.id).inserted &&
            (filter == "全部" || category($0.status) == filter) &&
            (query.isEmpty || [$0.title, $0.goal, $0.agent, $0.id].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
    }
    var body: some View {
        List {
            if model.tasksV2Error != nil { ErrorBanner("暂时无法读取定时任务。") { Task { await model.refreshTasksV2() } } }
            if let errors = model.tasksV2?.errors {
                if !errors.isEmpty { DisclosureGroup("部分来源读取不完整") {
                    ForEach(errors.keys.sorted(), id: \.self) { key in Text(key + ": " + (errors[key] ?? "")).font(.caption).foregroundStyle(.secondary) }
                } }

            }
            Picker("状态", selection: $filter) { ForEach(filters, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
            if model.tasksV2 == nil && model.tasksV2Error == nil {
                LoadingRow("正在读取定时任务…")
            } else if results.isEmpty && model.tasksV2Error == nil {
                Text("当前没有匹配的个人任务").foregroundStyle(.secondary)
            }
            if unknownCount > 0 {
                Label("有 \(unknownCount) 项计划用途待确认，保留在运维计划详情。", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(results.enumerated()), id: \.offset) { _, task in
                Group {
                    if let agent = task.agent, !agent.isEmpty {
                        NavigationLink { TaskDetailV2View(model: model, agent: agent, taskId: task.id) } label: { personalScheduleRow(task) }
                    } else { personalScheduleRow(task) }
                }
                .contextMenu {
                    if task.agent == "hermes" {
                        ForEach(["edit",category(task.status) == "已暂停" ? "resume" : "pause","run","delete"],id:\.self) { key in
                            let change = ScheduleChange(action:key,job:task.id,title:task.title ?? task.id)
                            Button(change.verb,role:key == "delete" ? .destructive : nil) { modifying = change }
                        }
                    }
                }
            }
            Section("管理") {
                Text("长按 Dot 任务可编辑、暂停、恢复、立即执行或删除。").font(.caption)
                NavigationLink { TasksView(model:model) } label: { Label("工程执行任务", systemImage: "list.bullet.rectangle") }
                NavigationLink { NexusTechnicalSchedulesView(model:model) } label: { Label("运维及待归类计划",systemImage:"gearshape") }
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
                Text("下次执行：" + (task.next_run_at.map { nexusClock($0) } ?? "时间待确认"))
                    .font(.caption).foregroundStyle(.secondary)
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
            ForEach(["operations", "unknown"], id: \.self) { scope in
                Section(scope == "operations" ? "系统运维计划" : "用途待确认") {
                    let rows = entries.filter { ($0.schedule_scope ?? "unknown") == scope }
                    if rows.isEmpty { Text("暂无返回记录").foregroundStyle(.secondary) }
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
    @State private var registry: Registry?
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
    var body: some View { mainList }
    private var mainList: some View {
        List {
            Section {
                Picker("技能中心",selection:$category) {
                    Text("技能").tag("技能")
                    Text("连接器/插件").tag("连接器")
                    Text("自定义助手").tag("助手")
                }.pickerStyle(.menu)
            }
            if category=="技能" {
                Section {NavigationLink{NexusSkillMarketView(model:model)}label:{Label("推荐技能与 GitHub 热榜",systemImage:"sparkles")}}
                serverSkillSection
                Section {DisclosureGroup("本机技能与高级导入"){localSkillSection}}
            }
            if category=="连接器" {connectionSection}
            if category=="助手" {Section {NavigationLink("创建、导入与搜索自定义助手"){NexusAssistantsView()}}}
        }
            .searchable(text:$query,prompt:"搜索技能")
             .scrollDismissesKeyboard(.interactively)
            .navigationTitle("技能与连接")
            .task { registry = try? await model.client.decode(Registry.self,path:"api/nexus/catalog") }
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
        Section("我的服务器技能") {
            if let registry {
                ForEach(registry.skills.filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)},id:\.self) { item in serverSkillRow(item) }
                if registry.skills.isEmpty { Text("服务端未发现可读取技能") }
            } else { Text("服务端目录不可用，仍可导入本机技能").font(.caption) }
            if let problem { Text(problem).foregroundStyle(.red) }
        }
    }
    private func serverSkillRow(_ item:String) -> some View {
        Button { Task { await importServer(item) } } label: { Label(item,systemImage:"checkmark.seal") }
    }
    @MainActor private func importServer(_ item:String) async {
        do {
            let result=try await model.client.decode([String:String].self,path:"api/nexus/catalog/skill?name="+nexusQueryEncode(item))
            if let value=result["text"] { edit(NexusSkillStore.candidate(value,fallback:item,source:"Hermes 服务器 · "+item),existing:false) }
        } catch { problem=error.localizedDescription }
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
        query.isEmpty || (skill.name+" "+(skill.description ?? "")).localizedCaseInsensitiveContains(query)
    }
    private func skillRow(_ skill:NexusLocalSkill) -> some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Button(skill.name) {
                    guard skill.isEnabled else { return }
                    model.dotDraft += (model.dotDraft.isEmpty ? "" : "\n\n") + skill.instruction
                    model.showFeatureHub=false;model.selectedTab = .dot
                }.disabled(!skill.isEnabled)
                Spacer()
                Toggle("启用",isOn:enabledBinding(skill)).labelsHidden().accessibilityLabel(skill.name+" 启用状态")
                skillMenu(skill)
            }
            Text((skill.source ?? "来源未记录")+" · "+(skill.version ?? "版本未声明"))
                .font(.caption).foregroundStyle(.secondary)
            if let text=skill.description { Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            let declarations=skill.declarations
            DisclosureGroup("适用场景、依赖和权限") {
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
            }.scrollDismissesKeyboard(.interactively).navigationTitle("GitHub 技能")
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
        let name:String;let sha256:String;let status:String;let source:String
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
                ForEach(items.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)}){ item in
                    VStack(alignment:.leading,spacing:4){
                        Text(item.name).font(.headline)
                        Text(item.source).font(.caption2)
                        Text(item.status=="approved_installed_text" ? "摘要一致，允许预览":"已变更或不可用").font(.caption)
                        Button("读取已批准文本并审核"){Task{await load(item)}}.disabled(busy || item.status != "approved_installed_text")
                    }
                }
            }.navigationTitle("可信技能目录").searchable(text:$query).scrollDismissesKeyboard(.interactively).task{await refresh()}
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
