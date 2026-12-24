import Foundation
import NexusHermesKit

/// 本地化入口。当前 String Catalog 以 zh-Hans 为 sourceLanguage；`en` 作为未来目标语言预留。
/// 所有用户可见的静态文案必须走这里，动态值（会话标题/模型/工具名/路径/正文/错误详情）由调用方原样传入。
public enum L10n {
    public static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: .module, comment: "")
    }

    public static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), locale: Locale.current, arguments: arguments)
    }

    public static func error(_ error: Error) -> String {
        HermesErrorPresenter.message(for: error)
    }
}

/// 错误到本地化文案的映射；不把 `error.localizedDescription` 直接当 UI 文案。
public enum HermesErrorPresenter {
    public static func key(for error: Error) -> String {
        if let error = error as? NexusHermesError {
            switch error {
            case .unauthorized:
                return "error.auth.expired"
            case .forbidden:
                return "error.auth.forbidden"
            case .notFound:
                return "error.notFound"
            case .conflict:
                return "error.conflict"
            case .rateLimited:
                return "error.rateLimited"
            case .server(let status, _):
                if status >= 500 { return "error.server.unavailable" }
                return "error.generic"
            case .network:
                return "error.network.offline"
            case .decoding, .protocolViolation:
                return "error.protocol"
            case .timeout:
                return "error.timeout"
            case .cancelled:
                return "error.cancelled"
            case .notConnected:
                return "error.notConnected"
            case .rpc:
                return "error.generic"
            case .auth:
                return "error.auth.expired"
            case .unsupportedPlatform:
                return "error.version.unsupported"
            case .unknown:
                return "error.generic"
            }
        }
        return "error.generic"
    }

    public static func message(for error: Error) -> String {
        L10n.string(key(for: error))
    }
}
