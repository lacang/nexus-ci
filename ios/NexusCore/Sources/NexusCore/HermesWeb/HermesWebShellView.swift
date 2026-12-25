#if os(iOS)
import SwiftUI
import UIKit
import WebKit
import Combine
import NexusDesignTokens

// MARK: - Shell model

@MainActor
final class HermesWebShellModel: ObservableObject {
    @Published private(set) var session: HermesWebSession
    @Published var credentials: HermesWebCredentials
    let nexusServerURL: String
    private var sessionCancellable: AnyCancellable?

    init(initialSessionID: String?, nexusServerURL: String) {
        self.nexusServerURL = nexusServerURL
        var creds = HermesWebCredentialStore.load() ?? HermesWebEndpoint.defaultCredentials(nexusServerURL: nexusServerURL)
        if creds.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            creds.baseURL = HermesWebEndpoint.resolveBaseURL(credentials: creds, nexusServerURL: nexusServerURL).absoluteString
        }
        if creds.username.isEmpty, (creds.baseURL.contains("120.53.91.20/hermes")) { creds.username = "admin" }
        if creds.basicUsername.isEmpty, (creds.baseURL.contains("120.53.91.20/hermes")) { creds.basicUsername = "wb" }
        self.credentials = creds
        let base = HermesWebEndpoint.resolveBaseURL(credentials: creds, nexusServerURL: nexusServerURL)
        let created = HermesWebSession(baseURL: base, initialSessionID: initialSessionID, credentials: creds)
        self.session = created
        bind(created)
    }

    private func bind(_ session: HermesWebSession) {
        sessionCancellable = session.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    @discardableResult
    func saveCredentials(_ newCredentials: HermesWebCredentials, initialSessionID: String?) -> String? {
        var creds = newCredentials
        creds.baseURL = creds.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = HermesWebEndpoint.normalize(creds.baseURL) else {
            return "入口地址无效：请填写 http:// 或 https:// 开头的地址。"
        }
        creds.baseURL = base.absoluteString
        HermesWebCredentialStore.save(creds)
        UserDefaults.standard.set(base.absoluteString, forKey: HermesWebEndpoint.baseURLDefaultsKey)
        self.credentials = creds
        if session.baseURL.absoluteString != base.absoluteString {
            session.destroy()
            let newSession = HermesWebSession(baseURL: base, initialSessionID: initialSessionID, credentials: creds)
            session = newSession
            bind(newSession)
            newSession.startIfNeeded()
        } else {
            session.updateCredentials(creds)
        }
        return nil
    }
}

// MARK: - Shell view

@MainActor
struct HermesWebShellView: View {
    let initialSessionID: String?
    let onOpenNative: (String?) -> Void
    @StateObject private var model: HermesWebShellModel
    @State private var showLogin = false
    @State private var showSettings = false
    @State private var autoPresentedLogin = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(initialSessionID: String?, nexusServerURL: String, onOpenNative: @escaping (String?) -> Void) {
        self.initialSessionID = initialSessionID
        self.onOpenNative = onOpenNative
        _model = StateObject(wrappedValue: HermesWebShellModel(initialSessionID: initialSessionID, nexusServerURL: nexusServerURL))
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                HermesWebTopBar(
                    session: model.session,
                    onReturnNative: returnToNative,
                    onSettings: { showSettings = true }
                )
                ZStack(alignment: .top) {
                    HermesWebHost(session: model.session)
                        .background(Color(uiColor: .systemBackground))
                    if let issue = model.session.loadIssue {
                        HermesWebIssueOverlay(issue: issue, onRetry: { model.session.retry() }, onLogin: { showLogin = true })
                    } else if model.session.requiresLogin {
                        HermesWebLoginPrompt(
                            isAutoLoggingIn: model.session.isAutoLoggingIn,
                            error: model.session.loginError,
                            onLogin: { showLogin = true },
                            onRetryAutoLogin: { model.session.attemptAutoLogin() }
                        )
                    } else if !model.session.hasLoadedContent && (model.session.connection.isBusy || model.session.connection == .idle) {
                        HermesWebLoadingOverlay()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if scenePhase != .active {
                ZStack {
                    Rectangle().fill(Color.chatPaper).ignoresSafeArea()
                    VStack(spacing: NexusSpace.sm) {
                        Image(systemName: "lock.shield.fill").font(.system(size: 34, weight: .semibold)).foregroundStyle(Color.accentColor)
                        Text(CoreL10n.string("天枢已隐藏 Hermes 网页")).font(.subheadline.weight(.semibold))
                        Text(CoreL10n.string("返回前台后继续")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .transition(.opacity)
            }
        }
        .background(NexusBackdrop())
        .task {
            model.session.startIfNeeded()
        }
        .onChange(of: model.session.requiresLogin) { _, required in
            guard required, !model.session.isAutoLoggingIn else { return }
            if model.session.loginError != nil || !model.credentials.hasDashboardLogin {
                if !autoPresentedLogin {
                    autoPresentedLogin = true
                    showLogin = true
                }
            }
        }
        .onDisappear {
            model.session.destroy()
        }
        .sheet(isPresented: $showLogin) {
            HermesWebLoginSheet(
                credentials: model.credentials,
                error: model.session.loginError,
                onSave: { updated in
                    let err = model.saveCredentials(updated, initialSessionID: initialSessionID)
                    if err == nil {
                        showLogin = false
                    }
                    return err
                },
                onCancel: { showLogin = false }
            )
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                HermesWebSettingsForm(credentials: model.credentials, showSave: true) { updated in
                    let err = model.saveCredentials(updated, initialSessionID: initialSessionID)
                    if err == nil { showSettings = false }
                    return err
                }
            }
        }
    }

    private func returnToNative() {
        model.session.resolveCurrentSessionID { sessionID in
            onOpenNative(sessionID)
            dismiss()
        }
    }
}

// MARK: - Top bar

private struct HermesWebTopBar: View {
    @ObservedObject var session: HermesWebSession
    let onReturnNative: () -> Void
    let onSettings: () -> Void
    @ScaledMetric(relativeTo: .body) private var barButtonSize: CGFloat = 44

    var body: some View {
        HStack(spacing: NexusSpace.xs) {
            Button(action: onReturnNative) {
                HStack(spacing: NexusSpace.xxs) {
                    Image(systemName: "chevron.left")
                    Text(CoreL10n.string("切回原生"))
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, NexusSpace.sm)
                .frame(minWidth: barButtonSize, minHeight: barButtonSize)
            }
            .accessibilityLabel(CoreL10n.string("切回原生"))
            .foregroundStyle(Color.nexusTextPrimary)

            HStack(spacing: NexusSpace.xs) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                Text(displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.nexusTextPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if session.canGoBack {
                Button { session.goBack() } label: {
                    Image(systemName: "chevron.left").frame(width: barButtonSize, height: barButtonSize)
                }
                .accessibilityLabel(CoreL10n.string("后退"))
            }
            if session.canGoForward {
                Button { session.goForward() } label: {
                    Image(systemName: "chevron.right").frame(width: barButtonSize, height: barButtonSize)
                }
                .accessibilityLabel(CoreL10n.string("前进"))
            }
            Button { session.reload() } label: {
                Image(systemName: "arrow.clockwise").frame(width: barButtonSize, height: barButtonSize)
            }
            .accessibilityLabel(CoreL10n.string("重新加载"))
            Button(action: onSettings) {
                Image(systemName: "gearshape").frame(width: barButtonSize, height: barButtonSize)
            }
            .accessibilityLabel(CoreL10n.string("网页版设置"))
            Button { DSHUI.toggleLandscape() } label: {
                Image(systemName: "iphone.landscape").frame(width: barButtonSize, height: barButtonSize)
            }
            .accessibilityLabel(CoreL10n.string("横屏 / 竖屏"))
        }
        .font(.body)
        .foregroundStyle(Color.nexusTextPrimary)
        .padding(.horizontal, NexusSpace.xs)
        .padding(.vertical, 4)
        .frame(minHeight: 54)
        .nexusGlass(radius: 29)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }

    private var statusColor: Color {
        switch session.connection {
        case .online: return .nexusSuccess
        case .connecting, .reconnecting: return .nexusWarning
        case .offline: return .nexusDanger
        case .idle: return .nexusTextSecondary
        }
    }

    private var displayTitle: String {
        if session.requiresLogin { return CoreL10n.string("Hermes 登录") }
        if let title = session.title.nilIfEmpty { return title }
        return CoreL10n.string("Hermes 完整功能")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Web host / overlays

private struct HermesWebHost: UIViewRepresentable {
    let session: HermesWebSession

    func makeUIView(context: Context) -> WKWebView {
        session.webView.removeFromSuperview()
        return session.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

private struct HermesWebLoadingOverlay: View {
    var body: some View {
        ZStack {
            Color.nexusBackground
            VStack(spacing: NexusSpace.md) {
                ProgressView().tint(Color.nexusAccent)
                Text(CoreL10n.string("正在打开 Hermes 完整网页版…")).font(.footnote).foregroundStyle(Color.nexusTextSecondary)
                Text(CoreL10n.string("首次加载可能需要几秒")).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }
}

private struct HermesWebLoginPrompt: View {
    let isAutoLoggingIn: Bool
    let error: String?
    let onLogin: () -> Void
    let onRetryAutoLogin: () -> Void

    var body: some View {
        ZStack {
            Color.nexusBackground
            VStack(spacing: NexusSpace.md) {
                if isAutoLoggingIn {
                    ProgressView().tint(Color.nexusAccent)
                    Text(CoreL10n.string("正在预注入 Hermes 登录态…")).font(.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    Image(systemName: "person.badge.key").font(.title2).foregroundStyle(Color.nexusAccent)
                    Text(CoreL10n.string("需要登录 Hermes 网页版")).font(.headline).foregroundStyle(Color.nexusTextPrimary)
                    if let error, !error.isEmpty {
                        Text(error).font(.footnote).foregroundStyle(Color.nexusDanger).multilineTextAlignment(.center)
                    } else {
                        Text(CoreL10n.string("填写一次网页登录账号密码，保存后会预先注入 Cookie；重启 App 不需要再次登录。"))
                            .font(.footnote).foregroundStyle(Color.nexusTextSecondary).multilineTextAlignment(.center)
                    }
                    HStack(spacing: NexusSpace.md) {
                        Button(action: onLogin) {
                            Label(CoreL10n.string("登录"), systemImage: "key").font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.nexusAccent)
                        if error != nil {
                            Button(action: onRetryAutoLogin) {
                                Label(CoreL10n.string("重试自动登录"), systemImage: "arrow.clockwise").font(.footnote)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .padding(NexusSpace.xl)
            .nexusGlass(radius: 18)
            .padding(NexusSpace.lg)
        }
    }
}

private struct HermesWebIssueOverlay: View {
    let issue: HermesWebLoadIssue
    let onRetry: () -> Void
    let onLogin: () -> Void

    var body: some View {
        ZStack {
            Color.nexusBackground
            ScrollView {
                VStack(alignment: .leading, spacing: NexusSpace.md) {
                    HStack(spacing: NexusSpace.md) {
                        Image(systemName: iconName)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Color.nexusDanger)
                        Text(issue.title).font(.headline).foregroundStyle(Color.nexusTextPrimary)
                    }
                    Text(issue.message).font(.footnote).foregroundStyle(Color.nexusTextPrimary)
                    Text(issue.guidance).font(.caption).foregroundStyle(Color.nexusTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: NexusSpace.md) {
                        Button(action: onRetry) {
                            Label(CoreL10n.string("重试"), systemImage: "arrow.clockwise").font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.nexusAccent)
                        Button(action: onLogin) {
                            Label(CoreL10n.string("登录"), systemImage: "key").font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(NexusSpace.lg)
                .nexusGlass(radius: 18)
                .padding(NexusSpace.lg)
            }
        }
    }

    private var iconName: String {
        switch issue.kind {
        case .tls: return "lock.slash"
        case .network: return "wifi.exclamationmark"
        case .auth: return "person.badge.key"
        default: return "exclamationmark.triangle"
        }
    }
}

// MARK: - Credentials form (login sheet + settings)

struct HermesWebSettingsForm: View {
    let credentials: HermesWebCredentials
    let showSave: Bool
    var externalError: String? = nil
    let onSave: (HermesWebCredentials) -> String?
    @Environment(\.dismiss) private var dismiss

    @State private var baseURL: String = ""
    @State private var basicUsername: String = ""
    @State private var basicPassword: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var errorText: String?

    init(credentials: HermesWebCredentials, showSave: Bool, externalError: String? = nil, onSave: @escaping (HermesWebCredentials) -> String?) {
        self.credentials = credentials
        self.showSave = showSave
        self.externalError = externalError
        self.onSave = onSave
        _baseURL = State(initialValue: credentials.baseURL)
        _basicUsername = State(initialValue: credentials.basicUsername)
        _basicPassword = State(initialValue: credentials.basicPassword)
        _username = State(initialValue: credentials.username)
        _password = State(initialValue: credentials.password)
    }

    var body: some View {
        List {
            Section {
                TextField("http://120.53.91.20/hermes/", text: $baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(.footnote, design: .monospaced))
            } header: {
                Text(CoreL10n.string("Hermes 网页版入口"))
            } footer: {
                Text(CoreL10n.string("运行环境确认的入口：http://120.53.91.20/hermes/（宿主机 80 端口 /hermes/ → Hermes Dashboard 9119）。也支持 HTTPS 隧道地址。"))
            }
            .listRowBackground(Color.clear)

            Section {
                TextField(CoreL10n.string("用户名（如 admin）"), text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField(CoreL10n.string("网页登录密码"), text: $password)
                Text(CoreL10n.string("用于 POST /auth/password-login 预注入会话 Cookie。保存后 Cookie 持久化在本机网站数据；重启 App 免二次登录。"))
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusTextSecondary)
            } header: {
                Text(CoreL10n.string("网页登录（Dashboard）"))
            }
            .listRowBackground(Color.clear)

            Section {
                TextField(CoreL10n.string("用户名（如 wb）"), text: $basicUsername)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField(CoreL10n.string("入口 Basic Auth 密码"), text: $basicPassword)
                Text(CoreL10n.string("如入口有 nginx Basic Auth 则填写；没有就留空。凭据只保存在本机 Keychain。"))
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusTextSecondary)
            } header: {
                Text(CoreL10n.string("入口认证（可选）"))
            }
            .listRowBackground(Color.clear)

            if let shownError = errorText ?? externalError, !shownError.isEmpty {
                Section {
                    Text(shownError).font(.footnote).foregroundStyle(Color.nexusDanger)
                }
                .listRowBackground(Color.clear)
            }

            if showSave {
                Section {
                    Button {
                        save()
                    } label: {
                        Label(CoreL10n.string("保存并登录"), systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .navigationTitle(CoreL10n.string("Hermes 网页版"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showSave {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CoreL10n.string("取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(CoreL10n.string("保存")) { save() }.fontWeight(.semibold)
                }
            }
        }
    }

    private func save() {
        let updated = HermesWebCredentials(baseURL: baseURL, basicUsername: basicUsername,
                                           basicPassword: basicPassword, username: username, password: password)
        if let error = onSave(updated) {
            errorText = error
        } else {
            errorText = nil
        }
    }
}

private struct HermesWebLoginSheet: View {
    let credentials: HermesWebCredentials
    let error: String?
    let onSave: (HermesWebCredentials) -> String?
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            HermesWebSettingsForm(credentials: credentials, showSave: true, externalError: error) { updated in
                onSave(updated)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CoreL10n.string("取消"), action: onCancel)
                }
            }
        }
    }
}

// MARK: - Core settings entry

@MainActor
struct HermesWebSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var credentials: HermesWebCredentials = HermesWebCredentialStore.load()
        ?? HermesWebEndpoint.defaultCredentials(nexusServerURL: UserDefaults.standard.string(forKey: "nexus.serverURL") ?? "https://120.53.91.20:8082/nexus")

    var body: some View {
        HermesWebSettingsForm(credentials: credentials, showSave: true) { updated in
            var next = updated
            guard let base = HermesWebEndpoint.normalize(next.baseURL) else {
                return "入口地址无效：请填写 http:// 或 https:// 开头的地址。"
            }
            next.baseURL = base.absoluteString
            HermesWebCredentialStore.save(next)
            UserDefaults.standard.set(base.absoluteString, forKey: HermesWebEndpoint.baseURLDefaultsKey)
            credentials = next
            return nil
        }
    }
}
#endif
