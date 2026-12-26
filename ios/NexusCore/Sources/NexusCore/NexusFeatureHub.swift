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
                shape.strokeBorder(Color.nexusSeparator.opacity(scheme == .dark ? 0.55 : 0.35), lineWidth: 0.7)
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
    private enum Tool: String, CaseIterable, Identifiable {
        case images, schedules, skills, hermes, projects, devices, ops, providers, settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .images: return "图像工坊"
            case .schedules: return "定时任务"
            case .skills: return "技能与连接"
            case .hermes: return "Hermes 手机版"
            case .projects: return "工程"
            case .devices: return "设备"
            case .ops: return "运维中心"
            case .providers: return "模型连接"
            case .settings: return "设置"
            }
        }
        var icon: String {
            switch self {
            case .images: return "photo.on.rectangle.angled"
            case .schedules: return "clock.badge.checkmark"
            case .skills: return "puzzlepiece.extension"
            case .hermes: return "globe"
            case .projects: return "folder"
            case .devices: return "desktopcomputer"
            case .ops: return "waveform.path.ecg"
            case .providers: return "point.3.connected.trianglepath.dotted"
            case .settings: return "gearshape"
            }
        }
        var detail: String {
            switch self {
            case .images: return "图像模板与创作"
            case .schedules: return "自动运行与计划"
            case .skills: return "本地技能与连接器"
            case .hermes: return "原版网页入口"
            case .projects: return "GitHub 与跨端任务"
            case .devices: return "设备与在线状态"
            case .ops: return "太医与待办消息"
            case .providers: return "供应商与模型"
            case .settings: return "账户、外观与安全"
            }
        }
        var keywords: String {
            switch self {
            case .images: return "创作 模板 生成"
            case .schedules: return "日程 自动化"
            case .skills: return "插件 GPT 智能体 工具"
            case .hermes: return "网页 智能体"
            case .projects: return "资料空间 文件 仓库"
            case .devices: return "服务器 Mac"
            case .ops: return "通知 消息 监控"
            case .providers: return "API Key 供应商"
            case .settings: return "主题 账户 安全"
            }
        }
    }

    private var available: [Tool] {
        #if os(iOS)
        Tool.allCases
        #else
        Tool.allCases.filter { $0 != .hermes }
        #endif
    }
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
            .background(NexusBackdrop())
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
            NavigationLink { NexusImagesView() } label: { tile(tool) }
        case .schedules:
            NavigationLink { NexusSchedulesView(model: model) } label: { tile(tool) }
        case .skills:
            NavigationLink { NexusSkillsView(model: model) } label: { tile(tool) }
        case .hermes:
            #if os(iOS)
            Button { model.openWeb(.hermes) } label: { tile(tool) }.accessibilityIdentifier("web.hermes")
            #else
            EmptyView()
            #endif
        case .projects:
            Button { model.showFeatureHub = false; model.selectedTab = .projects } label: { tile(tool) }.accessibilityIdentifier("hub.projects")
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
            Text(tool.detail).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .padding(NexusSpace.lg)
        .nexusGlass(radius: 22)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
    private var results: [TaskV2] {
        let base = (model.tasksV2?.scheduled ?? []) + (model.tasksV2?.history ?? []).filter { ($0.kind ?? "").lowercased().contains("schedul") || ($0.kind ?? "").lowercased().contains("cron") }
        var seen = Set<String>()
        return base.filter {
            seen.insert(($0.agent ?? "") + ":" + $0.id).inserted &&
            (filter == "全部" || category($0.status) == filter) &&
            (query.isEmpty || [$0.title, $0.goal, $0.agent, $0.id].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
    }
    var body: some View {
        List {
            if let error = model.tasksV2Error { Text(error).foregroundStyle(.red) }
            if let errors = model.tasksV2?.errors {
                ForEach(errors.keys.sorted(), id: \.self) { key in Text(key + ": " + (errors[key] ?? "")).font(.caption).foregroundStyle(.secondary) }
            }
            Picker("状态", selection: $filter) { ForEach(filters, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
            if results.isEmpty { Text("当前筛选无任务").foregroundStyle(.secondary) }
            ForEach(results) { task in
                NavigationLink { TaskDetailV2View(model: model, agent: task.agent ?? "hermes", taskId: task.id) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        TaskV2Row(model: model, task: task)
                        Text(category(task.status)).font(.caption).foregroundStyle(.secondary)
                    }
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
                Button { model.showFeatureHub = false; model.selectedTab = .tasks } label: { Label("完整任务中心", systemImage: "list.bullet.rectangle") }
                Text("仅展示服务端返回的真实状态；未接入的来源不生成任务。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .toolbar { Button { modifying = ScheduleChange(action:"create",job:"",title:"Dot") } label: { Image(systemName:"plus") }.accessibilityLabel("新增定时任务") }
        .sheet(item:$modifying) { change in ScheduleAction(model:model,change:change) }
        .scrollContentBackground(.hidden).background(NexusBackdrop())
        .navigationTitle("定时任务").searchable(text: $query, prompt: "搜索任务")
        .refreshable { await model.refreshTasksV2() }.task { await model.refreshTasksV2() }
    }
}

struct NexusLocalSkill: Identifiable, Codable {
    var id = UUID()
    var name: String
    var instruction: String
}

enum NexusSkillStore {
    static func read() -> [NexusLocalSkill] {
        guard let data = UserDefaults.standard.data(forKey: "nexus.localSkills") else {
            let list = [
                NexusLocalSkill(name:"代码审查",instruction:"按严重程度列出实际缺陷，给出文件位置、复现步骤、最小修复和回归测试。缺少代码时明确告知。"),
                NexusLocalSkill(name:"工程交接",instruction:"汇总提供的工程资料，区分已验证成果、待核实、阻塞和下一步，保留来源与提交号。"),
                NexusLocalSkill(name:"直播复盘",instruction:"依据用户提供的数据核算成交、转化和投入产出，列出影响最大的三项问题与下一场可对照的测试。"),
                NexusLocalSkill(name:"资料核对",instruction:"逐条区分事实、推断、来源和待验证项。无法访问的资料请标记，不编造链接。")]
            save(list); return list
        }
        return (try? JSONDecoder().decode([NexusLocalSkill].self, from: data)) ?? []
    }
    static func save(_ skills: [NexusLocalSkill]) {
        if let data = try? JSONEncoder().encode(skills) { UserDefaults.standard.set(data, forKey: "nexus.localSkills") }
    }
}

struct NexusSkillsView: View {
    @ObservedObject var model: AppModel
    @State private var skills = NexusSkillStore.read()
    @State private var query = ""
    @State private var name = ""
    @State private var instruction = ""
    @State private var editID: UUID?
    @State private var editor = false
    @State private var importing = false
    @State private var problem: String?
    @State private var registry: Registry?
    struct Registry:Decodable { var skills:[String]; var connectors:[String] }
    var body: some View {
        List {
            Section("连接") {
                NavigationLink("GitHub · 仓库与最近提交") { RepositoryHub(model:model) }
                NavigationLink("浏览服务器工具和技能") { ToolDirectory(model:model) }
                NavigationLink("模型/API 供应商") { ProvidersView(model: model) }
                #if os(iOS)
                Button("DSH 工作区") { model.openDSHWebHub() }
                #endif
                if let registry {
                    ForEach(registry.connectors,id:\.self) { item in
                        Button { model.dotDraft += "请使用连接器 " + item + "，"; model.showFeatureHub = false; model.selectedTab = .dot } label: { Label(item,systemImage:"cable.connector") }
                    }
                    ForEach(registry.skills,id:\.self) { item in
                        Button {
                            Task {
                                do {
                                    let result = try await model.client.decode([String:String].self,path:"api/nexus/catalog/skill?name="+nexusQueryEncode(item))
                                    if let value = result["text"] { name = item; instruction = value; editID = nil; editor = true }
                                } catch { problem = error.localizedDescription }
                            }
                        } label: { Label("导入 "+item,systemImage:"arrow.down.circle") }
                    }
                    if registry.skills.isEmpty && registry.connectors.isEmpty { Text("服务端未发现可用配置") }
                } else { Text("服务端目录不可用，仍可导入本机技能").font(.caption) }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            Section("本机技能 · 可附加指令") {
                Button { importing = true } label: { Label("从文件导入 SKILL.md 或文本",systemImage:"square.and.arrow.down") }
                ForEach(skills.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { skill in
                    HStack {
                        Button(skill.name) {
                            model.dotDraft += (model.dotDraft.isEmpty ? "" : "\n\n") + skill.instruction
                            model.showFeatureHub = false; model.selectedTab = .dot
                        }
                        Spacer()
                        Menu {
                            Button("编辑") { editID = skill.id; name = skill.name; instruction = skill.instruction; editor = true }
                            Button("删除", role: .destructive) { skills.removeAll { $0.id == skill.id }; NexusSkillStore.save(skills) }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
                Button { editID = nil; name = ""; instruction = ""; editor = true } label: { Label("新增技能", systemImage: "plus") }
            }
        }
        .searchable(text: $query, prompt: "搜索技能")
        .navigationTitle("技能与连接")
        .task { registry = try? await model.client.decode(Registry.self,path:"api/nexus/catalog") }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.text,.data]) { result in
            do {
                let url = try result.get()
                instruction = try readNexusText(url)
                name = instruction.components(separatedBy:"\n").first(where:{$0.hasPrefix("name:")}).map { String($0.dropFirst(5)).trimmingCharacters(in:.whitespaces) } ?? url.deletingPathExtension().lastPathComponent
                editID = nil; editor = true
            } catch { problem = error.localizedDescription }
        }
        .sheet(isPresented: $editor) {
            NavigationStack {
                Form {
                    TextField("名称", text: $name)
                    TextEditor(text: $instruction).frame(minHeight: 150)
                    Button("保存") {
                        if let id = editID, let i = skills.firstIndex(where: { $0.id == id }) {
                            skills[i].name = name; skills[i].instruction = instruction
                        } else { skills.append(NexusLocalSkill(name: name, instruction: instruction)) }
                        NexusSkillStore.save(skills); editor = false
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.navigationTitle("技能指令").toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { editor = false } } }
            }
        }
    }
}
