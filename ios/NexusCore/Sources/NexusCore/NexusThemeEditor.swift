import SwiftUI

struct NexusThemeEditor:View {
    @AppStorage("accentIndex") private var savedIndex=0
    @AppStorage("nexus.customAccentHex") private var savedHex=""
    @AppStorage("nexus.theme.followDot") private var savedFollow=NexusThemePalette.initialFollowDot
    @AppStorage("dot.face") private var personaData=Data()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var picked=0
    @State private var custom=""
    @State private var follow=true
    @State private var initialized=false
    @State private var conversionError=false
    private var persona:Persona{Persona.read(personaData)}
    private var pigment:UInt32?{NexusThemePalette.pigment(preset:picked,customHex:custom,followDot:follow,persona:persona)}
    private var theme:Color{NexusThemePalette.orbTint(preset:picked,customHex:custom,followDot:follow,persona:persona)}
    private var control:Color{NexusThemePalette.controlAccent(preset:picked,customHex:custom,followDot:follow,persona:persona)}
    private var bubble:NexusThemePalette.Bubble{NexusThemePalette.bubble(pigment,dark:scheme == .dark)}
    private var valid:Bool{follow || custom.isEmpty || NexusAppearanceValues.normalizedHex(custom) != nil}
    private var chosenTitle:String{follow ? "跟随 "+persona.name : (custom.isEmpty ? NexusThemePalette.preset(picked).title:"#"+custom)}
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:19){
                Text("让角色色彩贯穿交互").font(.title2.bold())
                Text("保留中性背景，主题只用于消息、行动按钮、选中状态与实时语音。挂断、错误等语义颜色不随主题变。").font(.subheadline).foregroundStyle(Color.nexusTextSecondary)
                preview
                Toggle("跟随 Dot 形象颜色",isOn:$follow)
                    .padding(14).nexusGlass(radius:20)
                    .accessibilityIdentifier("theme.followDot")
                Text("精选主题").font(.headline)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:88),spacing:8)],spacing:8){
                    ForEach(NexusThemePalette.presets){swatch in
                        Button{
                            picked=swatch.id;custom="";follow=false
                        }label:{
                            VStack(spacing:6){
                                Circle().fill(swatch.color).frame(width:34,height:34)
                                    .overlay(Circle().strokeBorder(Color.nexusSeparator,lineWidth:0.6))
                                    .overlay(alignment:.bottomTrailing){
                                        if !follow && custom.isEmpty && picked==swatch.id{
                                            Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette)
                                                .foregroundStyle(Color.white,control).font(.system(size:16,weight:.semibold))
                                        }
                                    }
                                Text(swatch.title).font(.caption.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                            }.frame(maxWidth:.infinity,minHeight:73)
                              .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:15,style:.continuous))
                              .overlay(RoundedRectangle(cornerRadius:15,style:.continuous).strokeBorder(!follow && custom.isEmpty && picked==swatch.id ? control:Color.nexusSeparator.opacity(0.25),lineWidth:!follow && custom.isEmpty && picked==swatch.id ? 1.8:0.7).allowsHitTesting(false))
                        }.buttonStyle(NexusPressStyle()).accessibilityLabel(swatch.title+"主题")
                         .accessibilityAddTraits(!follow && custom.isEmpty && picked==swatch.id ? .isSelected:[])
                         .accessibilityIdentifier("theme.preset."+String(swatch.id))
                    }
                }
                VStack(alignment:.leading,spacing:8){
                    Text("自定义").font(.headline)
                    ColorPicker("选择任意色",selection:Binding(get:{NexusAppearanceValues.color(custom) ?? theme},set:{new in
                        guard let value=NexusAppearanceValues.hex(new) else{conversionError=true;return}
                        custom=value;follow=false;conversionError=false
                    }),supportsOpacity:false)
                    TextField("#RRGGBB",text:Binding(get:{custom},set:{custom=$0;follow=false})).autocorrectionDisabled()
                        .accessibilityIdentifier("theme.customHex")
                    if !valid || conversionError{Text("请选择有效的六位 sRGB 色值。").font(.caption).foregroundStyle(Color.nexusDanger)}
                }.padding(14).nexusGlass(radius:20)
                Button("应用主题 · "+chosenTitle){
                    guard valid else{return}
                    savedIndex=picked;savedHex=NexusAppearanceValues.normalizedHex(custom) ?? "";savedFollow=follow
                    Haptics.success();dismiss()
                }.buttonStyle(.borderedProminent).tint(control).disabled(!valid).accessibilityIdentifier("theme.apply")
                Text("预览和存储均在本机。返回不应用会保留旧主题；不改变 Dot 的账号、记忆和任务。").font(.caption).foregroundStyle(Color.nexusTextSecondary)
            }.padding(18)
        }
        .background(Color.chatPaper.ignoresSafeArea())
        .navigationTitle("主题色")
        .nexusVisibleNavigationBar()
        .onAppear{
            guard !initialized else{return};initialized=true
            picked=NexusThemePalette.preset(savedIndex).id;custom=savedHex;follow=savedFollow
        }
    }
    private var preview:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Circle().fill(theme).frame(width:30,height:30)
                Text(chosenTitle).font(.headline)
                Spacer();Image(systemName:"checkmark.circle.fill").foregroundStyle(control)
            }
            HStack{Spacer(minLength:35);Text("这就是你之后看到的消息颜色。")
                .font(.body).foregroundStyle(NexusThemePalette.color(bubble.text)).padding(12)
                .background(NexusThemePalette.color(bubble.fill),in:RoundedRectangle(cornerRadius:21,style:.continuous))}
            Text("背景清爽，文字对比明确，主题会应用到实际按钮与选中状态。").font(.body).foregroundStyle(Color.nexusTextPrimary)
                .padding(12).background(Color.nexusAssistantBubble,in:RoundedRectangle(cornerRadius:21,style:.continuous))
            HStack(spacing:12){
                Image(systemName:"checkmark.circle.fill").foregroundStyle(control).font(.title2)
                Label("已选",systemImage:"checkmark").font(.caption.weight(.medium)).foregroundStyle(control)
                    .padding(8).background(control.opacity(0.12),in:Capsule())
                Spacer()
                Circle().fill(RadialGradient(colors:[.white,theme,theme.opacity(0.48)],center:.topLeading,startRadius:0,endRadius:42))
                    .frame(width:34,height:34)
                Image(systemName:"phone.down.fill").foregroundStyle(.white).padding(8).background(Color.nexusDanger,in:Circle())
            }
        }.padding(14).nexusGlass(radius:22)
    }
}
