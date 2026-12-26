import SwiftUI

/// A goal is a user-entered record only. Saving never submits a prompt,
/// launches a worker, or implicitly completes a linked task.
struct NexusActivityGoalEditor: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @Environment(\.dismiss) private var dismiss
    let sourceServer: String
    let sourceLogin:String
    let existing: NexusActivityItem?
    let candidates: [NexusActivityItem]
    let saved: (NexusActivityItem) -> Void

    @State private var title: String
    @State private var progress: String
    @State private var status: String
    @State private var taskIDs: Set<String>
    @State private var confirming = false
    @State private var saving = false
    @State private var blocked = false
    @State private var problem: String?

    init(model: AppModel, sourceServer: String, sourceLogin:String, existing: NexusActivityItem?,
         candidates: [NexusActivityItem], saved: @escaping (NexusActivityItem) -> Void) {
        self.model = model
        self.sourceServer = sourceServer
        self.sourceLogin=sourceLogin
        self.existing = existing
        self.candidates = candidates
        self.saved = saved
        _title = State(initialValue: existing?.title ?? "")
        _progress = State(initialValue: existing?.manual_progress ?? "")
        _status = State(initialValue: existing?.manual_status ?? "unknown")
        _taskIDs = State(initialValue: Set(existing?.task_ids ?? []))
    }

    private var authenticatedContext: Bool {
        model.authenticated && !model.locked && !sourceLogin.isEmpty && sourceLogin == model.cookie && sourceServer == model.serverURL
    }
    private var payload: NexusGoalWrite {
        NexusGoalWrite(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                       progress: progress, status: status, task_ids: taskIDs.sorted(), revision: existing?.revision)
    }
    private var canSave: Bool {
        let allowed = Set(available.map(\.id)).union(existing?.task_ids ?? [])
        return authenticatedContext && !saving && !blocked && payload.valid && taskIDs.isSubset(of: allowed) &&
            (existing == nil || existing?.goalCanEdit == true)
    }
    private var available: [NexusActivityItem] {
        let observed = candidates + (existing?.linked_tasks ?? [])
        var seen = Set<String>()
        return observed.filter { item in
            guard item.kind == "task", item.id.hasPrefix("task-"), item.target?.type == "task",
                  item.target?.isSupported == true, item.target?.agent?.isEmpty == false,
                  activityPermits(model, item.target) else { return false }
            return seen.insert(item.id).inserted
        }
    }
    private var retainedIDs: [String] {
        let observed = Set(available.map(\.id))
        return taskIDs.filter { !observed.contains($0) }.sorted()
    }

    var body: some View {
        Form {
            if authenticatedContext {
                goalFields
                linkSection
                if !retainedIDs.isEmpty { retainedSection }
                if let problem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.nexusWarning) }
                }
            } else {
                Section { Text("登录或服务器上下文已变，不能保存目标。").foregroundStyle(Color.nexusTextSecondary) }
            }
        }
        .nexusNavigationSurface()
        .navigationTitle(existing == nil ? "新建目标" : "编辑目标")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }.disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "保存中…" : "保存") { confirming = true }
                    .disabled(!canSave).accessibilityIdentifier("dot.activity.goalSave")
            }
        }
        .onChange(of:authenticatedContext){ allowed in if !allowed {confirming=false;title="";progress="";taskIDs=[];problem=nil;blocked=true} }
        .interactiveDismissDisabled(saving && authenticatedContext)
        .confirmationDialog("确认保存目标？", isPresented: $confirming, titleVisibility: .visible) {
            Button("确认保存") { Task { await save() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅保存目标及关联，不会派发任务或自动判定任务完成。解除关联也不会停止或删除原任务。")
        }
    }

    private var goalFields: some View {
        Section {
            TextField("目标名称", text: $title)
                .accessibilityIdentifier("dot.activity.goalTitle")
            TextField("手动记录进展（可选）", text: $progress, axis: .vertical).lineLimit(2...6)
            Picker("手动目标状态", selection: $status) {
                Text("状态未知").tag("unknown")
                Text("处理中").tag("processing")
                Text("需要关注").tag("needs_attention")
                Text("已完成").tag("completed")
            }
            if status == "completed" {
                Text("若关联任务仍未成功或状态未知，服务端会显示需要关注。")
                    .font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
            }
        } header: { Text("目标") }
        footer: { Text("名称最多240字符，进展最多512字符。状态为你手动登记，不代表智能体已完成。") }
    }

    private var linkSection: some View {
        Section {
            if available.isEmpty {
                Text("当前没有可确认的任务。可以先保存不关联任务的目标。")
                    .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(available) { task in taskChoice(task) }
            }
        } header: { Text("关联已读取的真实任务（\(taskIDs.count)/30）") }
        footer: { Text("可选任务来自活动列表已读取范围。更多任务请先取消并返回列表加载更多。") }
    }

    private func taskChoice(_ task: NexusActivityItem) -> some View {
        let selected = taskIDs.contains(task.id)
        return Button {
            if selected { taskIDs.remove(task.id) }
            else if taskIDs.count < 30 { taskIDs.insert(task.id) }
        } label: {
            HStack(spacing: NexusSpace.sm) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title.isEmpty ? "标题未获取" : task.title)
                        .font(NexusFont.callout).foregroundStyle(Color.nexusTextPrimary)
                    Text(activitySourceName(task.source) + " · " + task.statusLabel)
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.nexusAccent : Color.nexusTextSecondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(NexusPressStyle())
        .disabled(!selected && taskIDs.count >= 30)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("dot.activity.goalLink." + task.id)
    }

    private var retainedSection: some View {
        Section {
            ForEach(retainedIDs, id: \.self) { id in
                HStack {
                    Text("既有关联 · 来源暂未确认")
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    Spacer()
                    Button("移除") { taskIDs.remove(id) }.buttonStyle(.borderless)
                }
            }
        } header: { Text("原有暂不可见关联") }
        footer: { Text("默认保留原关联；明确移除仅解除关联，不停止或删除真实任务。若新选择已暂不可见，需移除后再保存。") }
    }

    private func save() async {
        guard canSave else { return }
        let path: String
        let method: String
        if let existing {
            guard let detailPath = NexusActivityEndpoint.goal(id: existing.id) else { problem = "目标身份无法确认。"; return }
            path = detailPath; method = "PUT"
        } else {
            path = NexusActivityEndpoint.goals; method = "POST"
        }
        let submitted = payload
        let client = model.client
        saving = true
        problem = nil
        defer { saving = false }
        do {
            let body = try JSONEncoder().encode(submitted)
            let response: NexusActivityDetail = try await client.decode(NexusActivityDetail.self,
                path: path, method: method, body: body)
            guard authenticatedContext, client.cookie == model.client.cookie else { return }
            let item = response.item
            let revisionOK = item.revision.map { $0 > (existing?.revision ?? 0) } == true
            let identityOK = existing.map { $0.id == item.id } ?? item.id.hasPrefix("goal-")
            guard item.kind == "goal", revisionOK, identityOK else {
                blocked = true
                problem = "保存回执无法确认，先返回活动刷新后核对，避免重复提交。"
                return
            }
            saved(item)
            dismiss()
        } catch {
            guard authenticatedContext, client.cookie == model.client.cookie else { return }
            if let api = error as? APIError, let code = api.statusCode {
                switch code {
                case 401:
                    model.handleUnauthorized()
                    problem = "登录已失效。"
                case 403: problem = "保存权限未确认，未自动重试。"
                case 409:
                    blocked = true
                    problem = existing == nil ? "目标无法保存，先刷新确认服务器状态。" : "目标版本已变化，请取消后重新打开详情。未覆盖原记录。"
                case 422: problem = "目标字段或关联任务已失效，请检查并重新选择。"
                case 404:
                    blocked = true
                    problem = "目标接口或原目标已不存在，请刷新。"
                default:
                    blocked = true
                    problem = "保存结果未确认（HTTP \(code)）。请先取消并刷新活动，避免重复提交。"
                }
            } else {
                blocked = true
                problem = "连接中断或保存回执无法确认。请先取消并刷新活动，避免重复提交。"
            }
        }
    }
}
