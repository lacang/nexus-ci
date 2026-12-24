import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var daysSinceInstall = 0
    @State private var showUnlock = false

    var body: some View {
        NavigationStack {
            List {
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

                Section(CoreL10n.string("模型")) {
                    NavigationLink {
                        ProvidersView(model: model)
                    } label: {
                        Label(CoreL10n.string("模型供应商"), systemImage: "cpu")
                    }
                }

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

                Section {
                    Button(CoreL10n.string("退出登录"), role: .destructive) {
                        Task {
                            await model.logout()
                            dismiss()
                        }
                    }
                } footer: {
                    Text(CoreL10n.string("Dot 记忆、会话与附件不会缓存在本机；退出后不可查看。"))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.nexusBackground)
            .navigationTitle(CoreL10n.string("设置"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { dismiss() } }
            }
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
