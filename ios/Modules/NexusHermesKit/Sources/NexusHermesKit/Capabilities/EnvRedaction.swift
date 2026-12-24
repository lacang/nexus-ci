import Foundation

/// 服务端脱敏占位符识别（与 `hermes_cli/web_routers/_common.py::is_redacted_credential_preview` 同形）。
/// 这些值只用于展示，**不得**写回 `PUT /api/env`、`PUT /api/tools/toolsets/{name}/env` 等写接口。
enum EnvRedaction {
    static func isRedactedPreview(_ value: String) -> Bool {
        let trimmed = value
        if trimmed.isEmpty { return false }
        if trimmed.hasPrefix("«redacted") { return true }
        if trimmed == "***" { return true }
        // Legacy bare mask: four characters + "..." + four characters.
        let scalars = Array(trimmed.unicodeScalars)
        if scalars.count == 11 {
            let prefix = String(String.UnicodeScalarView(scalars[0..<4]))
            let middle = String(String.UnicodeScalarView(scalars[4..<7]))
            let suffix = String(String.UnicodeScalarView(scalars[7..<11]))
            if middle == "..." && !prefix.isEmpty && !suffix.isEmpty { return true }
        }
        return false
    }
}
