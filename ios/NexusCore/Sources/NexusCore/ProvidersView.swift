import SwiftUI
import NexusDesignTokens

struct ProvidersView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        List {
            if let err = model.providersError {
                Section { ErrorBanner(err) { Task { await model.refreshProviders() } } }
                .listRowBackground(Color.clear)
            }
            Section {
                if model.providers.isEmpty && model.providersError == nil {
                    LoadingRow(CoreL10n.string("正在读取供应商…"))
                }
                ForEach(model.providers) { p in
                    NavigationLink {
                        ProviderEditView(model: model, providerId: p.id)
                    } label: {
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(p.name).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                                if p.isCustom { StatusPill(CoreL10n.string("自定义"), tone: .info) }
                                StatusPill(p.isConfigured ? CoreL10n.string("已配置") : CoreL10n.string("未配置 Key"), tone: p.isConfigured ? .success : .warning)
                                if !p.isEnabled { StatusPill(CoreL10n.string("已停用"), tone: .neutral) }
                            }
                            Text(p.base_url ?? CoreL10n.string("未获取到 Base URL")).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                            HStack(spacing: NexusSpace.xs) {
                                Text(CoreL10n.format("密钥：%@%@", String(describing: p.keySourceLabel), String(describing: p.key_hint.map { " \($0)" } ?? "")))
                                Text(CoreL10n.format("· 模型 %@ 个", String(describing: p.models?.count ?? 0)))
                                if let sm = p.selected_model, !sm.isEmpty { Text(CoreL10n.format("· 默认 %@", String(describing: sm))) }
                            }
                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                            if let t = p.test {
                                HStack(spacing: NexusSpace.xs) {
                                    StatusPill(t.ok == true ? CoreL10n.string("测试通过") : CoreL10n.string("测试失败"), tone: t.ok == true ? .success : .danger)
                                    if let ms = t.latency_ms, t.ok == true {
                                        Text("\(ms) ms").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                                    }
                                    if let e = t.error, !e.isEmpty, t.ok != true {
                                        Text(e).font(NexusFont.caption2).foregroundStyle(Color.nexusDanger).lineLimit(1)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, NexusSpace.xxs)
                    }
                }
            } header: {
                Text(CoreL10n.string("供应商"))
            } footer: {
                Text(CoreL10n.string("API Key 只在服务端保存，客户端仅显示末 4 位提示，永不回显已存 Key。"))
            }
            .listRowBackground(Color.clear)
            Section {
                NavigationLink {
                    ProviderEditView(model: model, providerId: nil)
                } label: {
                    Label(CoreL10n.string("新增自定义供应商"), systemImage: "plus")
                }
            } footer: {
                Text(CoreL10n.string("自定义供应商需兼容 OpenAI Chat Completions 接口。"))
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .navigationTitle(CoreL10n.string("模型供应商"))
        .refreshable { await model.refreshProviders() }
        .task { if model.providers.isEmpty { await model.refreshProviders() } }
    }
}

struct ProviderEditView: View {
    @ObservedObject var model: AppModel
    let providerId: String?
    @Environment(\.dismiss) private var dismiss

    @State private var loaded = false
    @State private var idField = ""
    @State private var name = ""
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var modelsText = ""
    @State private var selectedModel = ""
    @State private var enabled = true
    @State private var error: String?
    @State private var info: String?
    @State private var busy = false
    @State private var testOK: Bool?
    @State private var testMessage: String?
    @State private var confirmDelete = false
    @State private var confirmClearKey = false

    private var isCreate: Bool { providerId == nil }
    private var provider: Provider? { providerId.flatMap { model.provider($0) } }

    private var parsedModels: [String] {
        modelsText
            .components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var modelOptions: [String] {
        var list = parsedModels
        if !selectedModel.isEmpty && !list.contains(selectedModel) { list.append(selectedModel) }
        return list
    }

    var body: some View {
        Form {
            if let error {
                Section { ErrorBanner(error) }
                .listRowBackground(Color.clear)
            }
            if let info {
                Section {
                    Text(info).font(NexusFont.footnote).foregroundStyle(Color.nexusSuccess)
                }
                .listRowBackground(Color.clear)
            }
            Section(CoreL10n.string("基本信息")) {
                if isCreate {
                    TextField(CoreL10n.string("ID（可选，[a-z0-9_-]{2,32}）"), text: $idField)
                        .autocorrectionDisabled()
                }
                TextField(CoreL10n.string("名称"), text: $name)
                TextField(CoreL10n.string("基础 URL"), text: $baseURL)
                    .autocorrectionDisabled()
                if !isCreate {
                    Toggle(CoreL10n.string("启用"), isOn: $enabled)
                }
            }
            .listRowBackground(Color.clear)
            Section {
                SecureField(isCreate ? CoreL10n.string("API Key（可选）") : CoreL10n.string("输入新 API Key（留空表示不修改）"), text: $apiKey)
                    .autocorrectionDisabled()
                if let p = provider {
                    KeyValueRow(CoreL10n.string("当前 Key 状态"), "\(p.keySourceLabel)\(p.key_hint.map { " · \($0)" } ?? "")", missingIfEmpty: false)
                    if p.key_source == "stored" {
                        Button(role: .destructive) {
                            confirmClearKey = true
                        } label: {
                            Text(CoreL10n.string("清除已保存的 Key"))
                        }
                    }
                }
                Text(CoreL10n.string("已保存的 Key 不会回显；留空保存表示保持原 Key 不变。"))
                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            } header: {
                Text(CoreL10n.string("API 密钥"))
            } footer: {
                Text(CoreL10n.string("Key 由服务端保存在受保护状态文件中，客户端日志与界面均不输出完整 Key。"))
            }
            .listRowBackground(Color.clear)
            Section(CoreL10n.string("模型")) {
                TextField(CoreL10n.string("模型列表（逗号或换行分隔）"), text: $modelsText, axis: .vertical)
                    .lineLimit(2...6)
                    .font(NexusFont.monoSmall)
                    .autocorrectionDisabled()
                Picker(CoreL10n.string("默认模型"), selection: $selectedModel) {
                    Text(CoreL10n.string("未选择")).tag("")
                    ForEach(modelOptions, id: \.self) { m in
                        Text(m).tag(m)
                    }
                }
                if let p = provider {
                    Text(CoreL10n.format("已获取模型：%@ 个", String(describing: p.models?.count ?? 0))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                }
            }
            .listRowBackground(Color.clear)
            if let testMessage {
                Section(CoreL10n.string("测试结果")) {
                    Text(testMessage)
                        .font(NexusFont.footnote)
                        .foregroundStyle(testOK == true ? Color.nexusSuccess : Color.nexusDanger)
                }
                .listRowBackground(Color.clear)
            }
            Section {
                if isCreate {
                    Button {
                        create()
                    } label: {
                        HStack {
                            if busy { ProgressView().controlSize(.small) }
                            Text(CoreL10n.string("创建供应商"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(busy)
                } else if let id = providerId {
                    Button {
                        save(id: id)
                    } label: {
                        HStack {
                            if busy { ProgressView().controlSize(.small) }
                            Text(CoreL10n.string("保存修改"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(busy)
                    Button {
                        runTest(id: id)
                    } label: {
                        HStack {
                            if busy { ProgressView().controlSize(.small) }
                            Text(CoreL10n.string("测试连接"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(busy)
                    Button {
                        syncModels(id: id)
                    } label: {
                        HStack {
                            if busy { ProgressView().controlSize(.small) }
                            Text(CoreL10n.string("同步模型"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(busy)
                    if provider?.isCustom == true {
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Text(CoreL10n.string("删除自定义供应商")).frame(maxWidth: .infinity)
                        }
                        .disabled(busy)
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        .navigationTitle(isCreate ? CoreL10n.string("新增供应商") : (provider?.name ?? CoreL10n.string("供应商")))
        .task {
            if !loaded {
                if !isCreate, provider == nil { await model.refreshProviders() }
                apply(provider)
                loaded = true
            }
        }
        .confirmationDialog(CoreL10n.string("删除这个自定义供应商？"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(CoreL10n.string("删除"), role: .destructive) {
                guard let id = providerId else { return }
                busy = true
                Task {
                    let err = await model.deleteProvider(id: id)
                    busy = false
                    if let err { error = err } else { dismiss() }
                }
            }
            Button(CoreL10n.string("取消"), role: .cancel) {}
        } message: {
            Text(CoreL10n.string("删除后其自定义配置与存储 Key 将移除；会话记录保留。"))
        }
        .confirmationDialog(CoreL10n.string("清除已保存的 API Key？"), isPresented: $confirmClearKey, titleVisibility: .visible) {
            Button(CoreL10n.string("清除"), role: .destructive) {
                clearStoredKey()
            }
            Button(CoreL10n.string("取消"), role: .cancel) {}
        } message: {
            Text(CoreL10n.string("清除后该供应商将变为未配置，直到重新填写 Key。"))
        }
    }

    private func apply(_ p: Provider?) {
        guard let p else {
            enabled = true
            return
        }
        idField = p.id
        name = p.name
        baseURL = p.base_url ?? ""
        apiKey = ""
        modelsText = (p.models ?? []).joined(separator: "\n")
        selectedModel = p.selected_model ?? ""
        enabled = p.isEnabled
    }

    private func create() {
        guard !busy else { return }
        busy = true
        error = nil
        info = nil
        let id = idField.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = parsedModels
        let sel = selectedModel.isEmpty ? nil : selectedModel
        Task {
            let err = await model.createProvider(name: name, baseURL: baseURL, apiKey: apiKey, models: m, selectedModel: sel, id: id.isEmpty ? nil : id)
            busy = false
            if let err { error = err } else {
                apiKey = ""
                info = CoreL10n.string("已创建")
                dismiss()
            }
        }
    }

    private func save(id: String) {
        guard !busy else { return }
        busy = true
        error = nil
        info = nil
        let m = parsedModels
        let sel = selectedModel.isEmpty ? nil : selectedModel
        let key = apiKey.isEmpty ? nil : apiKey
        Task {
            let err = await model.updateProvider(id: id, name: name, baseURL: baseURL, apiKey: key, models: m, selectedModel: sel, enabled: enabled)
            busy = false
            if let err { error = err } else {
                apiKey = ""
                info = CoreL10n.string("已保存")
                if let updated = model.provider(id) { apply(updated) }
            }
        }
    }

    private func clearStoredKey() {
        guard let id = providerId, !busy else { return }
        busy = true
        error = nil
        info = nil
        let m = parsedModels
        let sel = selectedModel.isEmpty ? nil : selectedModel
        Task {
            let err = await model.updateProvider(id: id, name: name, baseURL: baseURL, apiKey: "", models: m, selectedModel: sel, enabled: enabled)
            busy = false
            if let err { error = err } else {
                info = CoreL10n.string("已清除存储的 Key")
                apiKey = ""
                if let updated = model.provider(id) { apply(updated) }
            }
        }
    }

    private func runTest(id: String) {
        guard !busy else { return }
        busy = true
        testMessage = nil
        testOK = nil
        Task {
            let r = await model.testProvider(id: id)
            busy = false
            testOK = r.ok
            testMessage = r.message
            if let p = model.provider(id), p.test?.error == nil, p.test?.ok == true, let ms = p.test?.latency_ms {
                testMessage = CoreL10n.format("连接成功 · %@ ms", String(describing: ms))
            }
        }
    }

    private func syncModels(id: String) {
        guard !busy else { return }
        busy = true
        testMessage = nil
        testOK = nil
        Task {
            let r = await model.syncProviderModels(id: id)
            busy = false
            testOK = r.ok
            testMessage = r.message
            if r.ok, let updated = model.provider(id) {
                apply(updated)
            }
        }
    }
}
