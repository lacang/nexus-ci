import SwiftUI
import Foundation

extension View {
    func nexusGlass(radius: CGFloat = 24) -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75))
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
                    if matches("资料空间 文件") {
                        Button {
                            model.showFeatureHub = false; model.selectedTab = .projects
                        } label: { tile("工程资料", "folder", "工程与交付物") }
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
                        Button { model.showMobile = true } label: { tile("DSH Mobile", "iphone.gen3", "完整网页") }
                    }
                    #endif
                }.buttonStyle(.plain).padding(18)
            }
            .navigationTitle("天枢 · 工具")
            .searchable(text: $query, prompt: "搜索工具")
            .background(Color.chatPaper)
        }
    }
    private func tile(_ label: String, _ icon: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(Color.nexusAccent)
            Text(label).font(.headline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, minHeight: 105, alignment: .leading).padding(16).nexusGlass(radius: 18)
    }
}

struct NexusSchedulesView: View {
    @ObservedObject var model: AppModel
    @State private var filter = "全部"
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
            }
            Section("管理") {
                Button { model.showFeatureHub = false; model.selectedTab = .tasks } label: { Label("完整任务中心", systemImage: "list.bullet.rectangle") }
                Text("仅展示服务端返回的真实状态；未接入的来源不生成任务。").font(.caption).foregroundStyle(.secondary)
            }
        }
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
        guard let data = UserDefaults.standard.data(forKey: "nexus.localSkills") else { return [] }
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
    var body: some View {
        List {
            Section("连接") {
                NavigationLink("模型/API 供应商") { ProvidersView(model: model) }
                #if os(iOS)
                Button("DSH Mobile") { model.showMobile = true }
                #endif
                Text("插件目录需要服务器提供真实安装、权限与授权接口。此处不显示虚构插件。").font(.caption).foregroundStyle(.secondary)
            }
            Section("本机技能 · 可附加指令") {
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
