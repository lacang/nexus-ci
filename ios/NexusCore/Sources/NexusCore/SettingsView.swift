import SwiftUI
import NexusHermesKitUI
import NexusDesignTokens

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("accentIndex") private var accentIndex = 0
    @State private var daysSinceInstall = 0
    @State private var showUnlock = false
    @State private var showHermesSettings = false
    @State private var showHermesWebSettings = false
    @State private var showDSHManage = false
    @State private var showNotifications = false
    @State private var showHelp = false
    @State private var showClearAllConfirm = false
    @State private var isClearing = false
    #if os(iOS)
    @ObservedObject private var dshStore = DSHInstanceStore.shared
    #endif

    var body: some View {
        NavigationStack {
            List {
                // 0.6.1 个性化：外观 + 7 色主题（立即生效；persisted in UserDefaults）。
                Section(CoreL10n.string("个性化")) {
                    Picker(CoreL10n.string("外观"), selection: $appearance) {
                        Text(CoreL10n.string("跟随系统")).tag(0)
                        Text(CoreL10n.string("浅色")).tag(1)
                        Text(CoreL10n.string("深色")).tag(2)
                    }
                    HStack(spacing: 10) {
                        ForEach(NexusBackdrop.colors.indices, id: \.self) { i in
                            Button {
                                accentIndex = i
                            } label: {
                                Circle()
                                    .fill(NexusBackdrop.tint(i))
                                    .frame(width: 28, height: 28)
                                    .overlay {
                                        if i == accentIndex {
                                            Circle().strokeBorder(Color.primary, lineWidth: 2)
                                                .frame(width: 34, height: 34)
                                        }
                                    }
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(CoreL10n.format("主题色 %@", String(describing: i + 1))))
                            .accessibilityAddTraits(i == accentIndex ? .isSelected : AccessibilityTraits())
                        }
                    }
                }
                .listRowBackground(Color.clear)

                Section(CoreL10n.string("连接与版本")) {
                    KeyValueRow(CoreL10n.string("服务器"), model.serverURL, missingIfEmpty: false)
                    KeyValueRow(CoreL10n.string("当前版本"), AppModel.appVersion, missingIfEmpty: false)
                    if let v = model.versionInfo {
                        KeyValueRow(CoreL10n.string("最新版本"), v.latest)
                        if model.updateAvailable {
                            HStack(spacing: NexusSpace.sm) {
                                StatusPill(CoreL10n.string("有新版本"), tone: .warning)
                                Spacer()
                                if let url = v.ipa_url, !url.isEmpty {
                                    Button(CoreL10n.string("打开更新地址")) {
                                        if let u = URL(string: url) { NexusPlatform.openExternal(u) }
                                    }
                                    .font(NexusFont.caption)
                                }
                            }
                            ForEach(v.notes ?? [], id: \.self) { n in
                                Text("· \(n)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                            }
                        } else if v.available != true {
                            Text(CoreL10n.string("暂无新的 IPA 发布记录。")).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        } else {
                            Text(CoreL10n.string("当前已是最新版本。")).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                    }
                    Button {
                        Task {
                            await model.refreshVersion()
                            await model.refreshAll()
                        }
                    } label: {
                        Label(CoreL10n.string("检查更新"), systemImage: "arrow.clockwise")
                    }
                }
                .listRowBackground(Color.clear)

                Section(CoreL10n.string("模型")) {
                    NavigationLink {
                        ProvidersView(model: model)
                    } label: {
                        Label(CoreL10n.string("模型供应商"), systemImage: "cpu")
                    }
                }
                .listRowBackground(Color.clear)

                Section {
                    Toggle(CoreL10n.string("启动时使用 Face ID / 本机密码锁定"), isOn: Binding(get: { model.biometricEnabled }, set: { model.setBiometric($0) }))
                        .disabled(!model.biometricAvailable && !model.biometricEnabled)
                    if !model.biometricAvailable {
                        Text(CoreL10n.string("当前环境未检测到可用生物识别；真机上可开启。")).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                    }
                    if model.elevatedRemaining > 0 {
                        HStack {
                            Text(CoreL10n.string("敏感操作已解锁")).font(NexusFont.footnote)
                            Spacer()
                            Text(CoreL10n.format("剩余约 %@ 分钟", String(describing: max(1, model.elevatedRemaining / 60)))).font(NexusFont.caption).foregroundStyle(Color.nexusSuccess)
                        }
                    } else {
                        Button {
                            showUnlock = true
                        } label: {
                            Label(CoreL10n.string("口令解锁敏感操作"), systemImage: "lock.open")
                        }
                    }
                    Text(CoreL10n.string("会话 Cookie 与 CSRF 只保存在本机 Keychain；退出登录即撤销本机会话。"))
                        .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                } header: {
                    Text(CoreL10n.string("本机安全"))
                } footer: {
                    Text(CoreL10n.string("口令解锁用于设备白名单动作与异常解决，10 分钟内有效，所有动作写入审计。"))
                }
                .listRowBackground(Color.clear)

                Section(CoreL10n.string("智能体与工作台")) {
                    Button {
                        showHermesSettings = true
                    } label: {
                        Label(CoreL10n.string("Hermes 设置"), systemImage: "sparkles")
                    }
                    #if os(iOS)
                    Button {
                        showHermesWebSettings = true
                    } label: {
                        Label(CoreL10n.string("Hermes 网页版入口与登录"), systemImage: "globe")
                    }
                    #endif
                    #if os(iOS)
                    Button {
                        showDSHManage = true
                    } label: {
                        Label(CoreL10n.string("管理 DSH 实例"), systemImage: "server.rack")
                    }
                    #endif
                    Button {
                        showNotifications = true
                    } label: {
                        Label(CoreL10n.string("通知与权限"), systemImage: "bell")
                    }
                    Button {
                        showHelp = true
                    } label: {
                        Label(CoreL10n.string("帮助与关于"), systemImage: "questionmark.circle")
                    }
                }
                .listRowBackground(Color.clear)

                Section(CoreL10n.string("连接状态")) {
                    let overview = NexusConnectionSnapshot.current(model: model)
                    KeyValueRow(CoreL10n.string("Nexus 服务"), overview.nexusLabel, missingIfEmpty: false)
                    KeyValueRow(CoreL10n.string("Hermes 助理"), overview.hermesLabel, missingIfEmpty: false)
                    #if os(iOS)
                    KeyValueRow(CoreL10n.string("DSH"), dshStore.instances.isEmpty ? CoreL10n.string("未添加实例") : overview.dshLabel + " · " + CoreL10n.format("%@ 个实例", String(describing: dshStore.instances.count)), missingIfEmpty: false)
                    ConnectionOverviewBar(model: model)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    #endif
                }
                .listRowBackground(Color.clear)

                Section(CoreL10n.string("SideStore 免费签名")) {
                    Text(CoreL10n.string("免费 Apple 账号签名 7 天到期：请每 5–6 天打开 SideStore 刷新应用。"))
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    if daysSinceInstall >= 5 {
                        Text(CoreL10n.format("距首次安装记录已 %@ 天，请尽快在 SideStore 续签。", String(describing: daysSinceInstall)))
                            .font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
                    }
                    Text(CoreL10n.string("推送、App Groups 等能力需付费开发者账号；当前使用应用内 SSE / 轮询。"))
                        .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                }
                .listRowBackground(Color.clear)

                Section {
                    Button(role: .destructive) {
                        showClearAllConfirm = true
                    } label: {
                        HStack {
                            if isClearing { ProgressView().controlSize(.small) }
                            Text(CoreL10n.string("清除本机连接并退出"))
                        }
                    }
                    .disabled(isClearing)
                } footer: {
                    Text(CoreL10n.string("将清除 Nexus 登录、Hermes 凭据与 DSH 配对/网站数据；不会撤销电脑端 DSH 设备配对。"))
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(CoreL10n.string("设置"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { dismiss() } }
            }
            .sheet(isPresented: $showUnlock) {
                UnlockSheet(model: model) {}
            }
            .sheet(isPresented: $showHermesSettings) {
                HermesSettingsView(workspace: HermesWorkspaceModel.shared)
            }
            #if os(iOS)
            .sheet(isPresented: $showHermesWebSettings) {
                NavigationStack { HermesWebSettingsView() }
            }
            #endif
            #if os(iOS)
            .sheet(isPresented: $showDSHManage) {
                DSHInstanceManagerView(
                    store: dshStore,
                    onOpen: { id in
                        showDSHManage = false
                        dismiss()
                        DispatchQueue.main.async { DSHCoordinator.shared.open(instanceID: id) }
                    },
                    onClose: { showDSHManage = false }
                )
            }
            #endif
            .sheet(isPresented: $showNotifications) {
                HermesNotificationCenterView(center: HermesWorkspaceModel.shared.notifications)
            }
            .sheet(isPresented: $showHelp) {
                NexusHelpView()
            }
            .alert(CoreL10n.string("清除本机连接并退出？"), isPresented: $showClearAllConfirm) {
                Button(CoreL10n.string("清除并退出"), role: .destructive) {
                    isClearing = true
                    Task {
                        await model.logoutAllLocal()
                        isClearing = false
                        dismiss()
                    }
                }
                Button(CoreL10n.string("取消"), role: .cancel) {}
            } message: {
                Text(CoreL10n.string("将清除 Nexus 登录、Hermes 凭据与 DSH 配对/网站数据；不会撤销电脑端 DSH 设备配对。"))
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
