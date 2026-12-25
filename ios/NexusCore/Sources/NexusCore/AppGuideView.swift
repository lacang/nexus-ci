import SwiftUI
import Foundation
import NexusDesignTokens

/// 5 Tab 方案中的「资源」Tab：工程 + 设备，保留原 App 能力 ≤2 步可达。
struct ResourceHubView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: Binding(
                    get: { model.resourceSection },
                    set: { model.resourceSection = $0 }
                )) {
                    ForEach(ResourceSection.allCases, id: \.self) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, NexusSpace.md)
                .padding(.bottom, NexusSpace.sm)
                Group {
                    if model.resourceSection == .projects {
                        ProjectsView(model: model)
                    } else {
                        DevicesView(model: model)
                    }
                }
            }
            .background(NexusBackdrop())
        }
    }
}

/// 有保存凭据但启动网络失败：保留会话，明确显示网络状态与重试。
struct OfflineBootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: NexusSpace.md) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 44))
                .foregroundStyle(Color.nexusWarning)
            Text(CoreL10n.string("网络暂时不可用"))
                .font(NexusFont.title)
                .foregroundStyle(Color.nexusTextPrimary)
            Text(CoreL10n.string("已保留本机登录凭据。请检查网络后重试，不会要求重新输入口令。"))
                .font(NexusFont.footnote)
                .foregroundStyle(Color.nexusTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, NexusSpace.xl)
            Button {
                Task { await model.retryBootstrap() }
            } label: {
                HStack(spacing: NexusSpace.sm) {
                    if model.booting { ProgressView().controlSize(.small) }
                    Text(CoreL10n.string("重试连接"))
                }
                .padding(.horizontal, NexusSpace.xl)
                .padding(.vertical, NexusSpace.sm)
                .foregroundStyle(Color.chatPaper)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.nexusAccent))
            }
            .buttonStyle(.plain)
            .disabled(model.booting)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NexusBackdrop())
    }
}

/// Bootstrap failed with a service 5xx (not offline): keep credentials and offer retry.
struct ServiceErrorBootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: NexusSpace.md) {
            Image(systemName: "exclamationmark.icloud")
                .font(.system(size: 44))
                .foregroundStyle(Color.nexusWarning)
            Text(CoreL10n.string("服务暂时不可用"))
                .font(NexusFont.title)
                .foregroundStyle(Color.nexusTextPrimary)
            Text(model.bootstrapError ?? CoreL10n.string("服务器暂时没有响应，请稍后重试；你的登录状态已保留。"))
                .font(NexusFont.footnote)
                .foregroundStyle(Color.nexusTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, NexusSpace.xl)
            Button {
                Task { await model.retryBootstrap() }
            } label: {
                HStack(spacing: NexusSpace.sm) {
                    if model.booting { ProgressView().controlSize(.small) }
                    Text(CoreL10n.string("重试连接"))
                }
                .padding(.horizontal, NexusSpace.xl)
                .padding(.vertical, NexusSpace.sm)
                .foregroundStyle(Color.chatPaper)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.nexusAccent))
            }
            .buttonStyle(.plain)
            .disabled(model.booting)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NexusBackdrop())
    }
}

/// 首次使用引导：一页说明 Dot / Hermes / DSH 三块定位与连接方式；可跳过并持久化。
struct OnboardingView: View {
    let onDone: () -> Void
    var onConnectHermes: (() -> Void)? = nil
    var onPairDSH: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    private func runQuickAction(_ action: (() -> Void)?) {
        onDone()
        dismiss()
        guard let action else { return }
        // 等欢迎页收起后再弹出连接/配对，避免 presentation 冲突（真机走查项）。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { action() }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NexusSpace.lg) {
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text(CoreL10n.string("欢迎使用天枢 Nexus"))
                            .font(NexusFont.largeTitle)
                            .foregroundStyle(Color.nexusTextPrimary)
                        Text(CoreL10n.string("一个 App 里的三块工作区，先认识它们再开始。"))
                            .font(NexusFont.footnote)
                            .foregroundStyle(Color.nexusTextSecondary)
                    }
                    guideCard(
                        title: CoreL10n.string("Dot · 简报"),
                        systemImage: "sparkles",
                        color: Color.nexusAgentHermes,
                        body: CoreL10n.string("只读总览：查看 Hermes 状态、今日简报与记忆。需要对话时点「进入 Hermes 对话」。")
                    )
                    guideCard(
                        title: CoreL10n.string("Hermes · 助理"),
                        systemImage: "bubble.left.and.bubble.right",
                        color: Color.nexusAgentHermes,
                        body: CoreL10n.string("个人总管：在「对话」Tab 直接使用，支持任务、审批、附件、语音与通知。首次需在连接设置填写 Hermes 网关地址与访问令牌。")
                    )
                    guideCard(
                        title: CoreL10n.string("DSH"),
                        systemImage: "square.grid.2x2",
                        color: Color.nexusAgentDsh,
                        body: CoreL10n.string("「DSH」Tab 内含本机 DSH、Mac 工作台与远程桌面。远程桌面通过 DSH 控制台打开电脑端界面，需先在电脑端 DSH 生成配对二维码并扫码。")
                    )
                    guideCard(
                        title: CoreL10n.string("连接与帮助"),
                        systemImage: "questionmark.circle",
                        color: Color.nexusAccent,
                        body: CoreL10n.string("右上角齿轮可打开设置、模型服务商、通知与清除本机连接；随时可在「设置 → 帮助与关于」查看连接方法与术语。")
                    )
                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        Text(CoreL10n.string("快捷开始"))
                            .font(NexusFont.footnote.weight(.semibold))
                            .foregroundStyle(Color.nexusTextPrimary)
                        HStack(spacing: NexusSpace.sm) {
                            if onConnectHermes != nil {
                                Button {
                                    runQuickAction(onConnectHermes)
                                } label: {
                                    Label(CoreL10n.string("连接 Hermes"), systemImage: "bubble.left.and.bubble.right")
                                        .font(NexusFont.footnote.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, NexusSpace.sm)
                                        .background(Capsule().fill(Color.chatFill))
                                }
                                .buttonStyle(.plain)
                            }
                            if onPairDSH != nil {
                                Button {
                                    runQuickAction(onPairDSH)
                                } label: {
                                    Label(CoreL10n.string("配对 DSH"), systemImage: "qrcode.viewfinder")
                                        .font(NexusFont.footnote.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, NexusSpace.sm)
                                        .background(Capsule().fill(Color.chatFill))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.top, NexusSpace.xs)
                    Button {
                        onDone()
                        dismiss()
                    } label: {
                        Text(CoreL10n.string("开始使用"))
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.chatPaper)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, NexusSpace.sm)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.nexusAccent))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, NexusSpace.sm)
                }
                .padding(NexusSpace.lg)
            }
            .background(NexusBackdrop())
            .navigationTitle(CoreL10n.string("欢迎"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CoreL10n.string("跳过")) {
                        onDone()
                        dismiss()
                    }
                }
            }
        }
    }

    private func guideCard(title: String, systemImage: String, color: Color, body: String) -> some View {
        HStack(alignment: .top, spacing: NexusSpace.md) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: NexusSpace.xs) {
                Text(title)
                    .font(NexusFont.headline)
                    .foregroundStyle(Color.nexusTextPrimary)
                Text(body)
                    .font(NexusFont.footnote)
                    .foregroundStyle(Color.nexusTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(NexusSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nexusGlass(radius: 18)
    }
}

/// 统一帮助/关于页：三块定位、连接方式、术语对照、常见错误。
struct NexusHelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(CoreL10n.string("三块定位")) {
                    helpRow(title: CoreL10n.string("Dot · 简报"), text: CoreL10n.string("只读总览，展示 Hermes 状态、简报与记忆；不在这里另开会话。"))
                    helpRow(title: CoreL10n.string("Hermes · 助理"), text: CoreL10n.string("个人总管；「对话」Tab 直接进入，支持会话、审批、附件、语音、通知与自动化。"))
                    helpRow(title: CoreL10n.string("DSH"), text: CoreL10n.string("本机 DSH、Mac 工作台与远程桌面；原生能力与远程桌面统一在「DSH」Tab。"))
                }
                .listRowBackground(Color.clear)
                Section(CoreL10n.string("如何连接")) {
                    helpRow(title: CoreL10n.string("Nexus 服务"), text: CoreL10n.string("在登录页输入 HTTPS 服务器地址与访问口令；登录态保存在本机 Keychain。"))
                    helpRow(title: CoreL10n.string("Hermes 助理"), text: CoreL10n.string("在「对话」Tab 的连接设置填写 Hermes 网关地址与访问令牌；网关地址默认按 Nexus 服务地址派生为同源 /hermes，可手动改。本客户端不提供 OAuth 登录，令牌需在 Hermes 服务端生成/获取。"))
                    helpRow(title: CoreL10n.string("DSH"), text: CoreL10n.string("在电脑端 DSH 打开「移动访问」生成配对二维码，再在 DSH Tab 扫码或在 DSH 控制台粘贴配对链接。远程桌面需要受信任的 HTTPS 地址。"))
                }
                .listRowBackground(Color.clear)
                Section(CoreL10n.string("术语对照")) {
                    helpRow(title: CoreL10n.string("DSH"), text: CoreL10n.string("一级入口；原生能力与远程桌面都从这里进入。"))
                    helpRow(title: CoreL10n.string("本机 DSH"), text: CoreL10n.string("原生 DSH 能力：会话、任务、文件、定时与用量（旧版通道）。"))
                    helpRow(title: CoreL10n.string("Mac 工作台"), text: CoreL10n.string("原生 Mac 任务、文件、会话与模型。"))
                    helpRow(title: CoreL10n.string("远程桌面"), text: CoreL10n.string("通过 DSH 控制台（内嵌 WebView）承载电脑端 DSH 界面；配对、多实例与文件保存由原生壳提供。"))
                    helpRow(title: CoreL10n.string("DSH 控制台"), text: CoreL10n.string("远程桌面的全屏界面；顶部可切换当前实例、桌面 1280 / 适应屏幕、横屏与重新配对，管理实例入口在实例菜单内。"))
                }
                .listRowBackground(Color.clear)
                Section(CoreL10n.string("常见错误")) {
                    helpRow(title: CoreL10n.string("离线启动"), text: CoreL10n.string("App 会保留本机登录凭据并显示重试页，不会要求重新输入口令。"))
                    helpRow(title: CoreL10n.string("服务暂时不可用"), text: CoreL10n.string("服务器返回错误时不要求重新登录；点“重试连接”即可，凭据仍保留在本机。"))
                    helpRow(title: CoreL10n.string("HTTPS 证书不受信任"), text: CoreL10n.string("Nexus 不绕过证书校验。请使用受信任的公网 HTTPS 地址，或在系统设置中安装并完全信任对应 CA。"))
                    helpRow(title: CoreL10n.string("配对码过期"), text: CoreL10n.string("配对码一次性且有效期短（默认约 2 分钟）；请在电脑端重新打开配对窗口生成新二维码。"))
                    helpRow(title: CoreL10n.string("远程桌面内容太小"), text: CoreL10n.string("远程桌面默认保留桌面 1280 布局；可在顶部实例菜单切换“适应屏幕”，或横屏阅读、双指缩放。"))
                }
                .listRowBackground(Color.clear)
                Section {
                    HStack {
                        Text(CoreL10n.string("版本"))
                        Spacer()
                        Text(AppModel.appVersion)
                            .foregroundStyle(Color.nexusTextSecondary)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(CoreL10n.string("帮助与关于"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CoreL10n.string("关闭")) { dismiss() }
                }
            }
        }
    }

    private func helpRow(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
            Text(title).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
            Text(text).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, NexusSpace.xxs)
    }
}
