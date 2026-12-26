import SwiftUI

/// A real binary control only where one explicit "off" and one enabled option exist.
struct NexusBinaryReasoning {
    let off:String, on:String
    init?(_ supported:[String]) {
        let choices=Set(supported.filter{!$0.isEmpty})
        let disabled=choices.intersection(["none","no_think"])
        guard choices.count==2, disabled.count==1, let off=disabled.first,
              let on=choices.subtracting(disabled).first else{return nil}
        self.off=off; self.on=on
    }
}
struct NexusBinaryReasoningControl:View {
    let pair:NexusBinaryReasoning
    let value:String
    var compact=false
    let change:(String)->Void
    private var explicit:Bool {value==pair.off || value==pair.on}
    var body:some View {
        HStack(spacing:6) {
            if explicit {
                Toggle(isOn:Binding(get:{value==pair.on},set:{change($0 ? pair.on:pair.off)})) {
                    Text("推理")
                }
                .toggleStyle(.switch).fixedSize().accessibilityLabel("推理开关")
                .accessibilityIdentifier("model.reasoning.switch")
                Button {change("")} label: {
                    if compact {Image(systemName:"arrow.uturn.backward.circle").frame(minWidth:44,minHeight:44)}
                    else {Text("用默认值").frame(minHeight:44)}
                }.buttonStyle(.borderless).accessibilityLabel("恢复供应商默认推理设置")
            } else {
                Menu {
                    Button("开启推理"){change(pair.on)}
                    Button("关闭推理"){change(pair.off)}
                } label: {Label(compact ? "自动" : "随供应商默认，设置推理开关",systemImage:"switch.2").font(.caption).frame(minHeight:44)}
                .accessibilityIdentifier("model.reasoning.useOverride")
            }
        }
    }
}
