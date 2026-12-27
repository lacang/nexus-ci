import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("quietTaps") private var quiet = false
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("accentIndex") private var accent = 0
    @AppStorage("nexus.customAccentHex") private var customAccent = ""
    @AppStorage("nexus.navigationMotion") private var navMotion = 1
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("nexus.glassIntensity") private var glassIntensity = 1
    @AppStorage("nexus.reduceMotion") private var reduceMotion = false
    @AppStorage("nexus.readingSize") private var readingSize = 0
    @AppStorage("nexus.readingSpacing") private var readingSpacing = 1
    @AppStorage("nexus.dockLabels") private var dockLabels = false
    @AppStorage("quickTurns") private var turns = 5
    @AppStorage("startDot") private var startDot = false
    @AppStorage("nexus.startupDestination") private var startup = ""
    @AppStorage("nexus.displayDensity") private var density = 1
    @AppStorage("personal.bio") private var about = "请用简体中文直接回答，区分事实、推测和未验证的内容。"
    @State private var daysSinceInstall = 0
    @State private var showUnlock = false
    @State private var checkingUpdate = false
    @State private var updateLinkFailed = false
    @State private var signingOut = false

    var body: some View {
        NavigationStack {
            List {
                Section("Dot 管理设置") {
                    NavigationLink("Dot 设置助手 · 读写与确认") { NexusDotSettingsView(model:model) }
                }
                Section("健康与隐私") {
                    NavigationLink("健康看板与数据权限") { NexusHealthDashboardView() }
                        .accessibilityIdentifier("settings.health")
                    Text("健康记录仅通过本机系统明确授权读取，不自动共享至聊天、服务器或模型。").font(.footnote).foregroundStyle(.secondary)
                }
                Section("普通模型共享背景") {
                    TextField("我的称呼和偏好",text:$about,axis:.vertical).lineLimit(2...6)
                    NavigationLink("能力注册表 · 来源与权限") { NexusCapabilityRegistryView(model:model) }
                    NavigationLink("我的共享记忆 · 长期或限时") { NexusOwnerFactsView(model:model) }
                    Text("默认不发送个人资料。在普通对话输入框「共享权限」中逐轮明确选择，换供应商或模型需要重新批准。").font(.footnote).foregroundStyle(.secondary)
                    NavigationLink("GitHub 连接与项目") { RepositoryHub(model:model) }
                }
                Section("个性化") {
                    Toggle("触感反馈", isOn: Binding(get:{ !quiet }, set:{ quiet = !$0; Haptics.tick() }))
                    NavigationLink("语音与朗读") { VoicePreferences(model:model) }
                    #if os(iOS)
                    NavigationLink("语音通话历史") { VoiceCallHistory(model: model) }
                    #endif
                    NavigationLink("Dot 形象与名称") { FaceStudio(model: model) }
                    Picker("外观", selection:$appearance) { Text("系统").tag(0); Text("浅色").tag(1); Text("深色").tag(2) }
                    ScrollView(.horizontal, showsIndicators: false) {
                      HStack(spacing: 3) {
                        ForEach(NexusBackdrop.colors.indices,id:\.self) { i in
                            Button { customAccent = ""; accent = i } label: {
                                ZStack {
                                    Circle().fill(NexusBackdrop.tint(i)).frame(width: 28, height: 28)
                                    if customAccent.isEmpty && accent == i {
                                        Circle().strokeBorder(NexusBackdrop.tint(i), lineWidth: 2).frame(width: 36, height: 36)
                                    }
                                }
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                            }.buttonStyle(NexusPressStyle()).accessibilityLabel("主题色 · " + NexusAppearanceValues.presetName(i))
                                .accessibilityAddTraits(customAccent.isEmpty && accent == i ? .isSelected : [])
                        }
                      }.padding(.vertical, 2)
                    }
                    NavigationLink {
                        NexusCustomAccentEditor(initial:customAccent) { value in customAccent = value }
                    } label: {
                        HStack {
                            Text("自定义主题色")
                            Spacer()
                            Text(customAccent.isEmpty ? "未启用" : "#" + customAccent)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker("默认启动页或聊天对象", selection: $startup) {
                        Text("沿用旧设置").tag("")
                        ForEach(NexusStartupDestination.fixedOptions.indices, id: \.self) { index in
                            let option = NexusStartupDestination.fixedOptions[index]
                            Text(option.title).tag(option.key)
                        }
                        ForEach(model.providers.filter { $0.isConfigured && $0.isEnabled }) { provider in
                            Text("普通模型 · " + provider.name).tag("provider:" + provider.id)
                        }
                        if startup.hasPrefix("provider:"), !model.providers.contains(where: { "provider:" + $0.id == startup && $0.isConfigured && $0.isEnabled }) {
                            Text("原选供应商（当前未确认）").tag(startup)
                        } else if !startup.isEmpty && !startup.hasPrefix("provider:") && !NexusStartupDestination.fixedOptions.contains(where: { $0.key == startup }) {
                            Text("未知旧设置").tag(startup)
                        }
                    }
                    if startup.isEmpty { Toggle("旧设置：启动时打开 Dot", isOn: $startDot) }
                    Text("下次冷启动或登录生效。你点击的深链优先，不会自动发送消息。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    Stepper("短对话保留最近 \(turns) 轮",value:$turns,in:1...10)
                    NavigationLink("技能与连接器") { NexusSkillsView(model:model) }
                }
                Section("显示与动态") {
                    Picker("玻璃材质", selection: $glassIntensity) {
                        Text("不透明").tag(0); Text("标准").tag(1); Text("通透").tag(2)
                    }
                    Toggle("减少应用动态效果", isOn: $reduceMotion)
                    Picker("导航动效强度", selection:$navMotion) {
                        Text("轻柔").tag(0); Text("标准").tag(1); Text("明显").tag(2)
                    }.disabled(reduceMotion || systemReducedMotion)
                    if reduceMotion || systemReducedMotion {
                        Text("已按减少动态效果设置关闭导航动效。").font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("界面显示密度", selection: $density) {
                        Text("紧凑").tag(0); Text("标准").tag(1); Text("宽松").tag(2)
                    }
                    Text("系统辅助大字优先；紧凑模式仍保留至少44点操作区域。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    Picker("聊天正文", selection: $readingSize) {
                        Text("紧凑").tag(-1); Text("标准").tag(0); Text("大字").tag(1)
                    }
                    Picker("聊天行距", selection: $readingSpacing) {
                        Text("紧凑").tag(0); Text("标准").tag(1); Text("宽松").tag(2)
                    }
                    Toggle("底部导航显示文字", isOn: $dockLabels)
                    Text("系统降低透明度和减少动态效果优先于应用设置。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
                Section("通知与节点") {
                    NavigationLink("免打扰与通知优先级") { NexusNotificationPolicyView(model: model) }
                    NavigationLink("其他 DSH 节点") { NexusDSHNodesView(model: model) }
                }
                Section("连接与版本") {
                    KeyValueRow("服务器", model.serverURL, missingIfEmpty: false)
                    KeyValueRow("当前版本", AppModel.observedAppVersion)
                    KeyValueRow("当前构建", AppModel.appBuild)
                    if let running = model.backendReceipt {
                        KeyValueRow("后端协议", running.protocolName)
                        KeyValueRow("运行中源码", (running.loaded_sha256?["server.py"]).map { String($0.prefix(12)) })
                    } else { KeyValueRow("运行中源码", nil) }
                    if let v = model.versionInfo {
                        KeyValueRow("分发源版本", v.latest)
                        KeyValueRow("分发源构建", v.build)
                        if model.updateAvailable {
                            HStack(spacing: NexusSpace.sm) {
                                StatusPill("有新版本", tone: .warning)
                                Spacer()
                                if let raw = v.ipa_url, let url = NexusEvidenceLink.webURL(raw) {
                                    Button("打开更新地址") {
                                        updateLinkFailed=false
                                        openURL(url) { accepted in if !accepted { updateLinkFailed=true } }
                                    }
                                    .font(NexusFont.caption).buttonStyle(.borderless)
                                }
                            }
                            if let raw=v.ipa_url, NexusEvidenceLink.webURL(raw) != nil {
                                Text("打开的是分发源提供的下载地址，不代表已下载、重签或安装。")
                                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                                if updateLinkFailed {
                                    Text("系统未能打开更新地址。").font(.caption).foregroundStyle(Color.nexusWarning)
                                    CopyButton(raw,label:"复制更新地址")
                                }
                            } else {
                                Text("分发源尚未提供可打开的网页下载地址。")
                                    .font(.caption).foregroundStyle(Color.nexusWarning)
                            }
                            ForEach(Array((v.notes ?? []).enumerated()), id: \.offset) { _,n in
                                Text("· \(n)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                            }
                        } else if v.available != true {
                            Text("分发源未提供新的可安装更新。").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        } else if model.releaseComparison == .same {
                            Text("当前版本与分发源构建一致。").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        } else if model.releaseComparison == .older {
                            Text("分发源比本机旧，不会自动降级。").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        } else {
                            Text("构建号或版本未核实，无法判断是否最新。").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                    } else {
                        Text("未获取到分发源版本。").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                    }
                    Button {
                        guard !checkingUpdate else { return }
                        checkingUpdate = true; updateLinkFailed = false
                        Task {
                            defer { checkingUpdate = false }
                            await model.refreshVersion()
                        }
                    } label: {
                        if checkingUpdate { ProgressView("正在检查分发源…") }
                        else { Label("检查更新", systemImage: "arrow.clockwise") }
                    }.disabled(checkingUpdate || signingOut)
                }

                Section("模型") {
                    NavigationLink {
                        ProvidersView(model: model)
                    } label: {
                        Label("模型供应商", systemImage: "cpu")
                    }
                }

                Section {
                    Toggle("启动时使用 Face ID / 本机密码锁定", isOn: Binding(get: { model.biometricEnabled }, set: { value in
                        #if os(iOS)
                        if value { model.endLiveCall() }
                        #endif
                        model.setBiometric(value)
                    }))
                        .disabled(!model.biometricAvailable && !model.biometricEnabled)
                    Button {
                        #if os(iOS)
                        model.endLiveCall()
                        #endif
                        model.setBiometric(true)
                        dismiss()
                    } label: { Label("立即锁定天枢", systemImage: "lock.fill") }
                    .disabled(!model.biometricEnabled || !model.biometricAvailable)
                    if !model.biometricAvailable {
                        Text("当前环境未检测到可用生物识别；真机上可开启。").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                    }
                    if model.elevatedRemaining > 0 {
                        HStack {
                            Text("敏感操作已解锁").font(NexusFont.footnote)
                            Spacer()
                            Text("剩余约 \(max(1, model.elevatedRemaining / 60)) 分钟").font(NexusFont.caption).foregroundStyle(Color.nexusSuccess)
                        }
                    } else {
                        Button {
                            showUnlock = true
                        } label: {
                            Label("口令解锁敏感操作", systemImage: "lock.open")
                        }
                    }
                    NavigationLink {
                        NexusAccountLoginsView(model:model)
                    } label: { Label("天枢登录设备",systemImage:"person.2.badge.gearshape") }
                    Text("会话 Cookie 与 CSRF 保存在本机 Keychain；退出会清除本机凭据。远端撤销状态以登录设备记录为准。")
                        .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                } header: {
                    Text("本机安全")
                } footer: {
                    Text("口令解锁用于设备白名单动作与异常解决，10 分钟内有效，所有动作写入审计。")
                }

                Section("SideStore 免费签名") {
                    Text("免费 Apple 账号签名 7 天到期：请每 5–6 天打开 SideStore 刷新应用。")
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    if daysSinceInstall >= 5 {
                        Text("距首次安装记录已 \(daysSinceInstall) 天，请尽快在 SideStore 续签。")
                            .font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
                    }
                    Text("推送、App Groups 等能力需付费开发者账号；当前使用应用内 SSE / 轮询。")
                        .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                }

                Section {
                    Button(role:.destructive) {
                        guard !signingOut, model.authenticated else { return }
                        signingOut = true
                        Task {
                            defer { signingOut = false }
                            await model.logout()
                            dismiss()
                        }
                    } label: {
                        if signingOut { ProgressView("正在退出并清除本机登录…") }
                        else { Text("退出登录") }
                    }.disabled(signingOut)
                } footer: {
                    Text("退出后需重新登录才能访问服务端内容；第三方会话不会因此自动确认撤销。")
                }
            }
            .nexusGroupedList()
            .nexusNavigationSurface()
            .navigationTitle("设置")
            .disabled(signingOut)
            .interactiveDismissDisabled(signingOut)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button("关闭") { dismiss() }.disabled(signingOut) }
            }
            .onChange(of:model.versionInfo?.ipa_url) { _ in updateLinkFailed = false }
            .sheet(isPresented: $showUnlock) {
                UnlockSheet(model: model) {}
            }
            .onAppear {
                if let d = UserDefaults.standard.object(forKey: "nexus.installDate") as? Date {
                    daysSinceInstall = Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0
                } else {
                    UserDefaults.standard.set(Date(), forKey: "nexus.installDate")
                    daysSinceInstall = 0
                }
            }
        }
    }
}
