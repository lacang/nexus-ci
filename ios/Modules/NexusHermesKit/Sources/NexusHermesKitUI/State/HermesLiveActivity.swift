#if os(iOS) && canImport(ActivityKit)
import Foundation
import ActivityKit

/// 本地 Live Activity 的共享属性；只放会话标题/运行阶段/工具名，不含消息正文/路径/凭据。
@available(iOS 16.2, *)
public struct HermesActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var title: String
        public var phase: String
        public var toolName: String?
        public var updatedAt: Date

        public init(title: String, phase: String, toolName: String? = nil, updatedAt: Date = Date()) {
            self.title = title
            self.phase = phase
            self.toolName = toolName
            self.updatedAt = updatedAt
        }
    }

    public var sessionID: String

    public init(sessionID: String) {
        self.sessionID = sessionID
    }
}

/// 仅本地 start/update/end；不注册/更新 Activity push token，不实现远程 Live Activity 更新。
@available(iOS 16.2, *)
@MainActor
public final class HermesLiveActivityManager {
    public static let shared = HermesLiveActivityManager()

    private var activity: Activity<HermesActivityAttributes>?
    private var activeSessionID: String?

    public init() {}

    public func sync(sessionID: String, title: String, phase: String, toolName: String?) async {
        let state = HermesActivityAttributes.ContentState(
            title: title,
            phase: phase,
            toolName: toolName,
            updatedAt: Date()
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
        if let activity, activeSessionID == sessionID {
            await activity.update(content)
            return
        }
        if let existing = activity {
            await existing.end(nil, dismissalPolicy: .immediate)
            activity = nil
            activeSessionID = nil
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            let created = try Activity.request(
                attributes: HermesActivityAttributes(sessionID: sessionID),
                content: content,
                pushType: nil
            )
            activity = created
            activeSessionID = sessionID
        } catch {
            activity = nil
            activeSessionID = nil
        }
    }

    public func endIfSession(_ sessionID: String) async {
        guard activeSessionID == sessionID, let activity else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
        self.activity = nil
        activeSessionID = nil
    }

    public func endAll() async {
        guard let activity else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
        self.activity = nil
        activeSessionID = nil
    }
}
#endif
