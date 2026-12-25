import Foundation
public enum ProbeCore {
    public static func hello() -> String { CoreL10n.string("hello") }
    public static func pair() -> String { String(format: CoreL10n.string("fmt.pairColon"), "a", "b") }
}
enum CoreL10n {
    static func string(_ key: String) -> String { NSLocalizedString(key, bundle: .module, comment: "") }
}
