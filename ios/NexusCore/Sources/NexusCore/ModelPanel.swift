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
struct ModelPanel:View {
    @ObservedObject var model:AppModel
    let dot:Bool
    @State var choice:RouteChoice
    @State private var search = ""
    @State private var levels = [String:[String:[String]]]()
    @State private var loadingLevels = true
    @State private var levelsProblem: String?
    @AppStorage("nexus.reduceMotion") private var reduceMotion = false
    @Environment(\.dismiss) private var dismiss
    var options:[String] { levels[choice.provider]?[choice.model] ?? [] }
    var providers:[Provider] { model.providers.filter{$0.isConfigured && $0.isEnabled} }
    var body:some View {
        NavigationStack {
            List {
                Section("当前选择") {
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text(choice.model.isEmpty ? (dot ? "跟随 Hermes" : "请选择模型") : shortModel(choice.model)).font(NexusFont.title)
                        if !choice.model.isEmpty {
                            Text((providers.first { $0.id == choice.provider }?.name ?? choice.provider) + " · " + effortName(choice.effort))
                                .font(NexusFont.callout).foregroundStyle(Color.nexusTextSecondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, NexusSpace.sm)
                    if dot {
                        Button { choice = RouteChoice() } label: {
                            HStack {
                                Label("跟随 Hermes 会话", systemImage: "sparkles")
                                Spacer()
                                if choice.model.isEmpty { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.nexusAccent) }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(NexusPressStyle())
                        .accessibilityAddTraits(choice.model.isEmpty ? .isSelected : [])
                    }
                }
                Section("供应商") {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack {
                            ForEach(providers) { p in
                                Button {
                                    choice = RouteChoice(provider:p.id,model:p.selected_model ?? p.models?.first ?? "")
                                    search = ""
                                } label: {
                                    HStack(spacing: 6) {
                                        if p.id == choice.provider { Image(systemName: "checkmark").font(.caption.weight(.semibold)) }
                                        Text(p.name).font(NexusFont.callout.weight(.medium)).lineLimit(1)
                                    }.padding(.horizontal, 14).frame(minHeight: 44)
                                        .nexusGlass(radius: 22)
                                        .foregroundStyle(p.id == choice.provider ? Color.nexusAccent : Color.nexusTextPrimary)
                                        .contentShape(Rectangle())
                                }.buttonStyle(NexusPressStyle())
                                 .accessibilityAddTraits(p.id == choice.provider ? .isSelected : [])
                            }
                        }
                    }
                }
                if !choice.model.isEmpty {
                    Section("推理强度") {
                        if loadingLevels { LoadingRow("正在读取模型支持的档位…") }
                        else if let problem = levelsProblem { ErrorBanner("未能核实推理档位：" + problem) { Task { await refreshLevels() } } }
                        else if options.isEmpty {
                            Text("当前接口未声明可调档位，沿用模型默认值。").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 8)], spacing: 8) {
                                ForEach([""] + options.filter { !$0.isEmpty }, id: \.self) { level in
                                    Button { choice.effort = level } label: {
                                        HStack(spacing: 4) {
                                            if level == choice.effort { Image(systemName: "checkmark").font(.caption.weight(.semibold)) }
                                            Text(effortName(level)).font(NexusFont.callout.weight(.medium))
                                        }
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .foregroundStyle(level == choice.effort ? Color.nexusAccent : Color.nexusTextPrimary)
                                        .nexusGlass(radius: 16)
                                        .contentShape(Rectangle())
                                    }.buttonStyle(NexusPressStyle())
                                     .accessibilityAddTraits(level == choice.effort ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
                ForEach(providers.filter{!search.isEmpty || choice.provider == $0.id || choice.provider.isEmpty}) { p in
                    Section(p.name) {
                        ForEach((p.models ?? []).filter{search.isEmpty || ($0+" "+shortModel($0)).localizedCaseInsensitiveContains(search)},id:\.self) { name in
                            Button { choice = RouteChoice(provider:p.id,model:name) } label: {
                                HStack {
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(shortModel(name)).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                                        if shortModel(name) != name { Text(name).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(2) }
                                    }
                                    Spacer()
                                    if choice.provider == p.id && choice.model == name { Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.nexusAccent) }
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(NexusPressStyle())
                            .accessibilityAddTraits(choice.provider == p.id && choice.model == name ? .isSelected : [])
                        }
                    }
                }
                if let error = model.providersError { Text(error).foregroundStyle(.red) }
                NavigationLink("管理供应商与密钥") { ProvidersView(model:model) }
            }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background(NexusBackdrop())
            .searchable(text:$search,prompt:"搜索全部模型")
            .navigationTitle(dot ? "Dot 使用的模型":"选择模型")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("应用") {
                    if !loadingLevels && levelsProblem == nil && !options.contains(choice.effort) { choice.effort = "" }
                    Haptics.impact()
                    if dot { model.dotRoute = choice }
                    else {
                        let q = model.quickStore
                        q.provider = choice.provider; q.model = choice.model; q.effort = choice.effort; q.caps = levels
                    }
                    dismiss()
                }.disabled(!dot && choice.model.isEmpty) }
            }
            .task {
                if model.authenticated { await model.refreshProviders() } else { loadingLevels = false; return }
                await refreshLevels()
            }
        }
    }
    private func refreshLevels() async {
        loadingLevels = true; levelsProblem = nil
        defer { loadingLevels = false }
        do {
            typealias Levels = [String:[String:[String]]]
            levels = try await model.client.decode(Levels.self, path: "api/providers/capabilities")
        } catch { levelsProblem = error.localizedDescription }
    }
}
