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
    @Environment(\.dismiss) private var dismiss
    var options:[String] { levels[choice.provider]?[choice.model] ?? [] }
    var providers:[Provider] { model.providers.filter{$0.isConfigured && $0.isEnabled} }
    var body:some View {
        NavigationStack {
            List {
                if dot {
                    Button { choice = RouteChoice() } label: {
                        Label("跟随 Hermes 会话",systemImage:choice.model.isEmpty ? "checkmark.circle.fill":"circle")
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
                                    Text(p.name).font(.subheadline.weight(.medium)).padding(12)
                                        .background(p.id == choice.provider ? Color.accentColor.opacity(0.16):Color.secondary.opacity(0.08),in:Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                if !choice.model.isEmpty {
                    Section("推理强度") {
                        Picker("推理强度",selection:$choice.effort) {
                            ForEach([""]+options,id:\.self) { level in Text(effortName(level)).tag(level) }
                        }.pickerStyle(.segmented)
                        if options.isEmpty { Text("当前接口未声明可调档位，沿用模型默认值。").font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                ForEach(providers.filter{!search.isEmpty || choice.provider == $0.id || choice.provider.isEmpty}) { p in
                    Section(p.name) {
                        ForEach((p.models ?? []).filter{search.isEmpty || ($0+" "+shortModel($0)).localizedCaseInsensitiveContains(search)},id:\.self) { name in
                            Button { choice = RouteChoice(provider:p.id,model:name) } label: {
                                HStack {
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(shortModel(name)).font(.body.weight(.medium)).foregroundStyle(.primary)
                                        Text(name).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if choice.provider == p.id && choice.model == name { Image(systemName:"checkmark") }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if let error = model.providersError { Text(error).foregroundStyle(.red) }
                NavigationLink("管理供应商与密钥") { ProvidersView(model:model) }
            }.searchable(text:$search,prompt:"搜索全部模型")
            .scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle(dot ? "Dot 使用的模型":"选择模型")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("应用") {
                    if !options.contains(choice.effort) { choice.effort = "" }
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
                if model.authenticated { await model.refreshProviders() } else { return }
                typealias Levels = [String:[String:[String]]]
                levels = (try? await model.client.decode(Levels.self,path:"api/providers/capabilities")) ?? [:]
            }
        }
    }
}
