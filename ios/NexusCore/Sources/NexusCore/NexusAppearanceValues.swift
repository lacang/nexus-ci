import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum NexusAppearanceValues {
    static func normalizedHex(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.utf8.count == 6,
              text.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { return nil }
        return text.uppercased()
    }
    static func color(_ hex: String) -> Color? {
        guard let normalized = normalizedHex(hex), let rgb = Int(normalized, radix:16) else { return nil }
        return Color(.sRGB, red:Double((rgb >> 16) & 255)/255, green:Double((rgb >> 8) & 255)/255, blue:Double(rgb & 255)/255, opacity:1)
    }
    static func tint(_ preset: Int, hex:String) -> Color {
        color(hex) ?? NexusBackdrop.tint(preset)
    }
    static func hex(_ color: Color) -> String? {
        #if os(iOS)
        let input = UIColor(color).cgColor
        #elseif os(macOS)
        let input = NSColor(color).cgColor
        #else
        return nil
        #endif
        #if os(iOS) || os(macOS)
        guard let srgb = CGColorSpace(name:CGColorSpace.sRGB),
              let rgb = input.converted(to:srgb, intent:.defaultIntent, options:nil)?.components,
              rgb.count >= 3, rgb.prefix(3).allSatisfy({ $0.isFinite }) else { return nil }
        return rgb.prefix(3).map { String(format:"%02X",Int((max(0,min(1,$0))*255).rounded())) }.joined()
        #endif
    }
    static func presetName(_ i:Int) -> String {
        let names = ["粉红","靛蓝","蓝色","青绿","橙色","紫色","跟随文字色"]
        return names.indices.contains(i) ? names[i] : "预设色"
    }
    static func drawerSeconds(_ intensity:Int) -> Double { intensity == 0 ? 0.15 : intensity == 2 ? 0.28 : 0.22 }
    static func dockSeconds(_ intensity:Int) -> Double { intensity == 0 ? 0.24 : intensity == 2 ? 0.46 : 0.38 }
    static func dockDamping(_ intensity:Int) -> Double { intensity == 0 ? 1.0 : intensity == 2 ? 0.78 : 0.84 }
}

struct NexusCustomAccentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @State private var conversionError = false
    private let save: (String) -> Void
    init(initial:String,save:@escaping (String)->Void) {
        _draft = State(initialValue:NexusAppearanceValues.normalizedHex(initial) ?? "C43C76")
        self.save = save
    }
    var body: some View {
        Form {
            Section("颜色") {
                ColorPicker("选择颜色",selection:Binding(get:{
                    NexusAppearanceValues.color(draft) ?? .gray
                },set:{ color in
                    guard let hex = NexusAppearanceValues.hex(color) else { conversionError = true; return }
                    conversionError = false; draft = hex
                }),supportsOpacity:false)
                TextField("#RRGGBB",text:$draft).autocorrectionDisabled()
                if NexusAppearanceValues.normalizedHex(draft) == nil {
                    Text("请输入六位十六进制色值，例如 007C83。").font(.caption).foregroundStyle(.secondary)
                }
                if conversionError { Text("未能读取选色，可直接输入六位色值。").font(.caption) }
            }
            Section {
                Button("应用主题色") {
                    guard let hex = NexusAppearanceValues.normalizedHex(draft) else { return }
                    save(hex); dismiss()
                }.disabled(NexusAppearanceValues.normalizedHex(draft) == nil)
                Button("恢复上次预设色") { save(""); dismiss() }
            } footer: { Text("仅更改本机界面，不改变角色配色。返回而不应用会放弃此次更改。") }
        }
        .nexusNavigationSurface().navigationTitle("自定义主题色")
        .nexusVisibleNavigationBar()
    }
}
