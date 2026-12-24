import Foundation
import NexusHermesKit

/// 新建会话请求策略（UI 层，Foundation-only，Linux/macOS 均可单测）。
///
/// 实测 Hermes 1.1.0：`session.create` 传入相同 `title` 会复用已有 session 并返回历史消息。
/// 因此 UI 的“新建会话”必须**不传**固定/重复标题（`title == nil`），标题由后续重命名或
/// 服务端自动标题接管；幂等与唯一性由每次新建的 `request_id` 保证（`HermesClient` 自动生成）。
public enum HermesSessionCreationPolicy {
    /// UI 新建会话时发送的 title：始终 nil（不传，避免后端按相同 title 复用旧会话）。
    public static let newSessionTitle: String? = nil

    /// 构造 UI 新建会话的参数：`title` 固定为 nil，`source` 固定 `gui`，`request_id` 由调用方或客户端生成。
    public static func newSessionParams(requestID: String? = nil) -> SessionCreateParams {
        SessionCreateParams(requestID: requestID, source: "gui", title: newSessionTitle)
    }
}
