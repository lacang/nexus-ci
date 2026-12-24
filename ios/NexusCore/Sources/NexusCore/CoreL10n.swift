import Foundation

/// NexusCore 本地化入口：String Catalog 位于 `Sources/NexusCore/Resources/Localizable.xcstrings`
/// （sourceLanguage=zh-Hans，en 预留）。静态文案走 `string`，含占位符文案走 `format`；
/// 动态数据（会话标题/模型/工具名/路径/正文/错误详情）由调用方原样传入。
public enum CoreL10n {
    public static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: .module, comment: "")
    }

    public static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), locale: Locale.current, arguments: arguments)
    }
}
