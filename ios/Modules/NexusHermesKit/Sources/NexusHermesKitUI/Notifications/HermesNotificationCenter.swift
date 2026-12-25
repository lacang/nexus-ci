#if canImport(SwiftUI)
import SwiftUI
import Foundation
import Combine
import UserNotifications
import NexusHermesKit

private final class HermesLocalNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // 前台由应用内横幅/通知中心呈现，避免系统横幅与 in-app 横幅重复；后台/锁定由系统展示。
        completionHandler([])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let sessionID = response.notification.request.content.userInfo["session_id"] as? String
        Task { @MainActor in
            if let sessionID, !sessionID.isEmpty {
                _ = HermesDeepLinkRouter.shared.handle(HermesDeepLink.conversation(sessionID: sessionID))
            } else {
                _ = HermesDeepLinkRouter.shared.handle(HermesDeepLink.notifications)
            }
        }
        completionHandler()
    }
}

@MainActor
public final class HermesNotificationCenter: ObservableObject {
    @Published public private(set) var items: [HermesInAppNotification] = []
    @Published public var banner: HermesInAppNotification?
    @Published public var authorizationStatus: HermesNotificationAuthorization = .notDetermined
    @Published public var permissionError: String?
    @Published public var localNotificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(localNotificationsEnabled, forKey: Self.localEnabledKey)
            if !localNotificationsEnabled {
                UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
                UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            }
        }
    }
    @Published public var isRequestingAuthorization = false

    private var feed = HermesNotificationFeed()
    private let delegate = HermesLocalNotificationDelegate()
    private let center = UNUserNotificationCenter.current()
    private static let localEnabledKey = "nexus.hermes.localNotificationsEnabled"

    public var unreadCount: Int { feed.unreadCount }

    public init() {
        if UserDefaults.standard.object(forKey: Self.localEnabledKey) != nil {
            localNotificationsEnabled = UserDefaults.standard.bool(forKey: Self.localEnabledKey)
        } else {
            localNotificationsEnabled = true
        }
        center.delegate = delegate
        Task { await refreshAuthorizationStatus() }
    }

    public func refreshAuthorizationStatus() async {
        let settings = await center.notificationSettings()
        authorizationStatus = Self.map(settings.authorizationStatus)
    }

    public func requestAuthorization() async {
        guard !isRequestingAuthorization else { return }
        isRequestingAuthorization = true
        permissionError = nil
        defer { isRequestingAuthorization = false }
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorizationStatus()
            if authorizationStatus == .denied {
                permissionError = L10n.string("notifications.permission.denied")
            }
        } catch {
            permissionError = HermesErrorPresenter.message(for: error)
        }
    }

    public func handle(event: GatewayEvent) {
        if let key = HermesNotificationRouter.clearKey(for: event) {
            clear(key: key)
            return
        }
        guard let draft = HermesNotificationRouter.showDraft(for: event) else { return }
        append(draft)
    }

    public func append(_ draft: HermesNotificationDraft) {
        let body: String
        if !draft.body.isEmpty {
            body = draft.body
        } else if let key = draft.bodyKey {
            body = L10n.string(key)
        } else {
            body = ""
        }
        let item = HermesInAppNotification(
            id: UUID().uuidString,
            key: draft.key,
            title: L10n.string(draft.titleKey),
            body: body,
            kind: draft.kind,
            sessionID: draft.sessionID,
            createdAt: Date(),
            isRead: false
        )
        _ = feed.upsert(item)
        items = feed.items
        banner = feed.items.first(where: { $0.key == draft.key }) ?? item
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.authorizationStatus == .notDetermined {
                await self.requestAuthorization()
            }
            await self.scheduleLocal(item)
        }
    }

    public func dismissBanner() {
        banner = nil
    }

    public func markRead(id: String) {
        feed.markRead(id: id)
        items = feed.items
        if banner?.id == id { banner = nil }
    }

    public func markAllRead() {
        feed.markAllRead()
        items = feed.items
        banner = nil
    }

    public func clear(key: String) {
        feed.clear(key: key)
        items = feed.items
        if key == "*" || banner?.key == key { banner = nil }
        let center = UNUserNotificationCenter.current()
        if key == "*" {
            center.removeAllPendingNotificationRequests()
            center.removeAllDeliveredNotifications()
        } else {
            center.removePendingNotificationRequests(withIdentifiers: [key])
            center.removeDeliveredNotifications(withIdentifiers: [key])
        }
    }

    public func clearAll() {
        feed.clearAll()
        items = []
        banner = nil
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    private func scheduleLocal(_ item: HermesInAppNotification) async {
        guard localNotificationsEnabled else { return }
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            break
        default:
            return
        }
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.sound = .default
        content.userInfo = [
            "key": item.key,
            "kind": item.kind.rawValue,
            "session_id": item.sessionID ?? "",
        ]
        let request = UNNotificationRequest(
            identifier: "hermes-\(item.key)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    private static func map(_ status: UNAuthorizationStatus) -> HermesNotificationAuthorization {
        switch status {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional: return .provisional
        #if os(iOS)
        case .ephemeral: return .ephemeral
        #endif
        @unknown default: return .unknown
        }
    }
}

public struct HermesNotificationBanner: View {
    let record: HermesInAppNotification
    var onOpen: () -> Void
    var onDismiss: () -> Void

    public var body: some View {
        HStack(alignment: .top, spacing: HermesSpace.sm) {
            Image(systemName: iconName)
                .foregroundStyle(HermesPalette.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title)
                    .font(HermesFont.footnote.weight(.semibold))
                    .foregroundStyle(HermesPalette.textPrimary)
                if !record.body.isEmpty {
                    Text(record.body)
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(L10n.string("common.close")))
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).stroke(HermesPalette.warning.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var iconName: String {
        switch record.kind {
        case .approval: return "checkmark.shield.fill"
        case .clarify: return "questionmark.bubble.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .background: return "clock.badge.checkmark"
        case .gateway: return "bell.fill"
        }
    }
}

public struct HermesNotificationBannerOverlay: View {
    @ObservedObject var center: HermesNotificationCenter
    var onOpen: (HermesInAppNotification) -> Void

    public init(center: HermesNotificationCenter, onOpen: @escaping (HermesInAppNotification) -> Void) {
        self.center = center
        self.onOpen = onOpen
    }

    public var body: some View {
        if let banner = center.banner {
            HermesNotificationBanner(
                record: banner,
                onOpen: {
                    onOpen(banner)
                },
                onDismiss: { center.dismissBanner() }
            )
            .padding(.horizontal, HermesSpace.md)
            .padding(.top, HermesSpace.xs)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

public struct HermesNotificationBell: View {
    @ObservedObject var center: HermesNotificationCenter
    var action: () -> Void

    public init(center: HermesNotificationCenter, action: @escaping () -> Void) {
        self.center = center
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "bell")
                    .font(.title3)
                if center.unreadCount > 0 {
                    Text(verbatim: String(center.unreadCount))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(HermesPalette.danger))
                        .offset(x: 8, y: -6)
                }
            }
            .frame(width: 34, height: 34)
        }
        .accessibilityLabel(Text(L10n.format("notifications.unreadCount", Int64(center.unreadCount))))
    }
}

public struct HermesNotificationCenterView: View {
    @ObservedObject var center: HermesNotificationCenter
    var onOpenSession: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var showClearAllConfirm = false

    public init(center: HermesNotificationCenter, onOpenSession: ((String) -> Void)? = nil) {
        self.center = center
        self.onOpenSession = onOpenSession
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(L10n.string("notifications.authorization.title"))
                            .font(HermesFont.footnote)
                        Spacer()
                        HermesStatusPill(authorizationText, tone: authorizationTone)
                    }
                    if center.authorizationStatus == .notDetermined {
                        Button {
                            Task { await center.requestAuthorization() }
                        } label: {
                            Text(L10n.string("notifications.permission.request"))
                                .font(HermesFont.caption)
                        }
                        .disabled(center.isRequestingAuthorization)
                    }
                    Toggle(isOn: $center.localNotificationsEnabled) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L10n.string("notifications.local.title"))
                                .font(HermesFont.footnote)
                            Text(L10n.string("notifications.local.description"))
                                .font(HermesFont.caption2)
                                .foregroundStyle(HermesPalette.textSecondary)
                        }
                    }
                    if let error = center.permissionError {
                        HermesInlineMessage(error, tone: .danger)
                    }
                } header: {
                    Text(L10n.string("notifications.title"))
                } footer: {
                    Text(L10n.string("notifications.remoteUnsupported"))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                }

                Section {
                    if center.items.isEmpty {
                        HermesEmptyState(
                            L10n.string("notifications.empty.title"),
                            systemImage: "bell.slash",
                            description: L10n.string("notifications.empty.description")
                        )
                    } else {
                        ForEach(center.items) { item in
                            notificationRow(item)
                        }
                    }
                } header: {
                    HStack {
                        Text(L10n.string("notifications.inApp.title"))
                        Spacer()
                        if !center.items.isEmpty {
                            Button {
                                center.markAllRead()
                            } label: {
                                Text(L10n.string("notifications.markAllRead"))
                                    .font(HermesFont.caption2)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(HermesPalette.background.ignoresSafeArea())
            .navigationTitle(Text(L10n.string("notifications.title")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(L10n.string("common.close"))
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) {
                        showClearAllConfirm = true
                    } label: {
                        Text(L10n.string("notifications.clearAll"))
                    }
                    .disabled(center.items.isEmpty)
                }
            }
            .alert(L10n.string("notifications.clearAll.confirm"), isPresented: $showClearAllConfirm) {
                Button(L10n.string("notifications.clearAll"), role: .destructive) { center.clearAll() }
                Button(L10n.string("common.cancel"), role: .cancel) {}
            } message: {
                Text(L10n.string("notifications.clearAll.confirmMessage"))
            }
            .task {
                await center.refreshAuthorizationStatus()
            }
        }
    }

    private func notificationRow(_ item: HermesInAppNotification) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: HermesSpace.sm) {
                if !item.isRead {
                    Circle()
                        .fill(HermesPalette.accent)
                        .frame(width: 7, height: 7)
                }
                Text(item.title)
                    .font(HermesFont.footnote.weight(.semibold))
                    .foregroundStyle(HermesPalette.textPrimary)
                Spacer(minLength: 0)
                Button(role: .destructive) {
                    center.clear(key: item.key)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(L10n.string("notifications.clear")))
            }
            if !item.body.isEmpty {
                Text(item.body)
                    .font(HermesFont.caption)
                    .foregroundStyle(HermesPalette.textSecondary)
            }
            HStack(spacing: HermesSpace.xs) {
                if item.sessionID != nil {
                    HermesStatusPill(L10n.string("notifications.sessionBadge"), tone: .neutral)
                }
                Spacer(minLength: 0)
                Button {
                    center.markRead(id: item.id)
                } label: {
                    Text(L10n.string(item.isRead ? "notifications.read" : "notifications.markRead"))
                        .font(HermesFont.caption2)
                }
                .buttonStyle(.borderless)
                .disabled(item.isRead)
            }
        }
        .padding(.vertical, HermesSpace.xs)
        .contentShape(Rectangle())
        .onTapGesture {
            if let sessionID = item.sessionID, let onOpenSession {
                onOpenSession(sessionID)
            }
        }
    }

    private var authorizationText: String {
        switch center.authorizationStatus {
        case .notDetermined: return L10n.string("notifications.authorization.notDetermined")
        case .denied: return L10n.string("notifications.authorization.denied")
        case .authorized: return L10n.string("notifications.authorization.authorized")
        case .provisional: return L10n.string("notifications.authorization.provisional")
        case .ephemeral: return L10n.string("notifications.authorization.ephemeral")
        case .unknown: return L10n.string("notifications.authorization.unknown")
        }
    }

    private var authorizationTone: HermesTone {
        switch center.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return .success
        case .denied: return .danger
        case .notDetermined, .unknown: return .neutral
        }
    }
}
#endif
