import SwiftUI
import Foundation
import UniformTypeIdentifiers

extension View {
    @ViewBuilder func nexusGlass(radius: CGFloat = 24) -> some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *) {
            self.background { Color.clear.glassEffect(.regular.tint(Color.nexusAccent.opacity(0.035)), in: RoundedRectangle(cornerRadius: radius, style: .continuous)).allowsHitTesting(false) }.contentShape(Rectangle())
        } else { classicGlass(radius) }
        #else
        classicGlass(radius)
        #endif
    }
    private func classicGlass(_ radius: CGFloat) -> some View {
        background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75).allowsHitTesting(false)).contentShape(Rectangle())
    }
}

struct NexusFeatureHub: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    private func matches(_ label: String) -> Bool { query.isEmpty || label.localizedCaseInsensitiveContains(query) }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    if matches("图像 创作 模板") {
                        NavigationLink { NexusImagesView() } label: { tile("图像工坊", "photo.on.rectangle.angled", "120 种创作方案") }
                    }
                    if matches("定时任务 日程") {
                        NavigationLink { NexusSchedulesView(model: model) } label: { tile("定时任务", "clock.badge.checkmark", "真实任务") }
                    }
                    if matches("插件 技能 GPT 智能体") {
                        NavigationLink { NexusSkillsView(model: model) } label: { tile("技能与连接", "puzzlepiece.extension", "本地技能和模型") }
                    }
                    #if os(iOS)
                    if matches("Hermes 手机版") {
                        Button { model.openWeb(.hermes) } label: { tile("Hermes","globe","手机版") }.accessibilityIdentifier("web.hermes")
                    }
                    #endif
                    if matches("工程 GitHub 资料空间 文件") {
                        Button {
                            model.showFeatureHub = false; model.selectedTab = .projects
                        } label: { tile("工程", "folder", "GitHub 与跨端任务") }
                    }
                    if matches("设备") {
                        Button { model.showFeatureHub = false; model.selectedTab = .devices } label: { tile("设备", "desktopcomputer", "设备状态") }
                    }
                    if matches("运维 消息") {
                        Button { model.presentOps(.attention) } label: { tile("运维中心", "waveform.path.ecg", "太医与通知") }
                    }
                    if matches("模型 API 供应商") {
                        NavigationLink { ProvidersView(model: model) } label: { tile("模型连接", "point.3.connected.trianglepath.dotted", "真实供应商") }
                    }
                    if matches("设置 账户") {
                        Button { model.showSettings = true } label: { tile("设置", "gearshape", "账户与安全") }
                    }
                    #if os(iOS)
                    if matches("DSH 站点") {
                        Button { model.openDSHWebHub() } label: { tile("DSH", "laptopcomputer", "服务器 · 家中 Mac") }
                    }
                    #endif
                }.buttonStyle(.plain).padding(18)
            }
            .scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle("天枢 · 工具")
            .searchable(text: $query, prompt: "搜索工具")
            .background(NexusBackdrop())
        }
    }
    private func tile(_ label: String, _ icon: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Image(systemName:icon).font(.system(size:21,weight:.medium)).foregroundStyle(Color.nexusAccent).frame(width:41,height:41).background(Color.nexusAccent.opacity(0.10),in:Circle()); Spacer(); Image(systemName:"chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary) }
            Text(label).font(.title3.weight(.semibold))
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, minHeight: 105, alignment: .leading).padding(16).nexusGlass(radius: 26)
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
        .scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle("定时任务").searchable(text: $query, prompt: "搜索任务")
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
        .scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle("技能与连接")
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
                }.scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle("技能指令").toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { editor = false } } }
            }
        }
    }
}
