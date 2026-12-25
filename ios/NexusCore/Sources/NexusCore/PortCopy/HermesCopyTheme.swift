import SwiftUI

/// 官方 Hermes iOS 参考截图像素取色与排版常量（暗海军蓝主题）。
enum HermesCopyTheme {
    static let navy = Color(red: 0/255, green: 0/255, blue: 34/255)
    static let bubble = Color(red: 38/255, green: 38/255, blue: 64/255)
    static let toolCard = Color(red: 23/255, green: 49/255, blue: 62/255)
    static let tableCard = Color(red: 10/255, green: 10/255, blue: 41/255)
    static let tableHeader = Color(red: 17/255, green: 18/255, blue: 49/255)
    static let fieldFill = Color(red: 30/255, green: 31/255, blue: 75/255)
    static let chipSelected = Color(red: 38/255, green: 45/255, blue: 99/255)
    static let chipNormal = Color(red: 26/255, green: 26/255, blue: 62/255)
    static let accentBlue = Color(red: 2/255, green: 2/255, blue: 227/255)
    static let buttonBlue = Color(red: 45/255, green: 63/255, blue: 129/255)
    static let iconBlue = Color(red: 69/255, green: 123/255, blue: 255/255)
    static let cognac = Color(red: 35/255, green: 34/255, blue: 74/255)
    static let portalCard = Color(red: 34/255, green: 35/255, blue: 81/255)
    static let textPrimary = Color(red: 251/255, green: 251/255, blue: 252/255)
    static let textSecondary = Color(red: 157/255, green: 158/255, blue: 168/255)
    static let textTertiary = Color(red: 114/255, green: 116/255, blue: 134/255)
    static let green = Color(red: 42/255, green: 147/255, blue: 81/255)
    static let greenBright = Color(red: 49/255, green: 208/255, blue: 89/255)
    static let divider = Color.white.opacity(0.08)

    static let composerGradient = LinearGradient(
        colors: [Color(red: 54/255, green: 54/255, blue: 108/255), Color(red: 62/255, green: 69/255, blue: 137/255)],
        startPoint: .leading,
        endPoint: .trailing
    )
    static let portalGradient = LinearGradient(
        colors: [Color(red: 0/255, green: 0/255, blue: 38/255), Color(red: 1/255, green: 4/255, blue: 233/255)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let avatarGradient = LinearGradient(
        colors: [Color(red: 36/255, green: 84/255, blue: 72/255), Color(red: 42/255, green: 147/255, blue: 81/255)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}
