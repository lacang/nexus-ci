import SwiftUI
import Foundation
import Charts

enum NexusHealthECGDisplay {
    /// Keep actual samples. For unusually dense windows, retain each bucket's
    /// original extrema instead of inventing intermediate measurement points.
    static func samples(_ raw:[NexusECGPoint],from:Double,to:Double,limit:Int=1800)->[NexusECGPoint] {
        guard from.isFinite,to.isFinite,from<to,limit>=4 else{return []}
        let valid=raw.filter{$0.seconds.isFinite && $0.millivolts.isFinite && $0.seconds>=from && $0.seconds<=to}.sorted{$0.seconds<$1.seconds}
        if valid.count<=limit{return valid}
        let interior=valid.dropFirst().dropLast(),bucket=max(1,Int(ceil(Double(interior.count)/Double((limit-2)/2))))
        var result=[valid[0]]
        var i=1
        while i<valid.count-1{
            let tail=min(valid.count-1,i+bucket),part=valid[i..<tail]
            if let lo=part.min(by:{$0.millivolts<$1.millivolts}),let hi=part.max(by:{$0.millivolts<$1.millivolts}) {
                if lo.seconds==hi.seconds{result.append(lo)}
                else{result.append(contentsOf:[lo,hi].sorted{$0.seconds<$1.seconds})}
            }
            i=tail
        }
        result.append(valid[valid.count-1]);return result
    }
}
struct NexusHealthECGDetail:View {
    let record:NexusHealthRecord
    @ObservedObject var data:NexusHealthDashboardModel
    @Environment(\.scenePhase) private var phase
    @State private var points=[NexusECGPoint]()
    @State private var loading=false
    @State private var attempted=false
    @State private var generation=UUID()
    @State private var error:String?
    @State private var offset:Double=0
    private var duration:Double{max(0,points.last?.seconds ?? 0)}
    private var maximumOffset:Double{max(0,duration-5)}
    private var upper:Double{max(offset+0.001,min(duration,offset+5))}
    private var visible:[NexusECGPoint]{NexusHealthECGDisplay.samples(points,from:offset,to:upper)}
    private var tint:Color{Color(red:0.24,green:0.48,blue:0.62)}
    var body:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                VStack(alignment:.leading,spacing:8){
                    Text("一次设备心电记录").font(.title2.bold())
                    Text(record.start.formatted(date:.abbreviated,time:.shortened)).font(.subheadline)
                    Text(record.source).font(.caption).foregroundStyle(.secondary)
                    if let label=record.label {Text("设备返回："+label).font(.footnote).foregroundStyle(.secondary)}
                    Text("仅在明确点击时读取这一次 Apple Watch 类 I 导联的电压采样。天枢不识别波形类别或作临床诊断。").font(.footnote).foregroundStyle(.secondary)
                    Button{Task{await read()}}label:{
                        Label(loading ? "正在本机读取…":"读取这次真实波形",systemImage:"waveform.path.ecg")
                    }.buttonStyle(.borderedProminent).tint(tint).disabled(loading || !data.scope.contains(.ecg))
                    if let error{Text(error).font(.caption).foregroundStyle(.secondary)}
                    if attempted && points.isEmpty && !loading && error==nil{
                        Text("系统未返回此记录的可读电压采样；不能据此推断授权结果。").font(.caption)
                    }
                }.padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
                if !visible.isEmpty{
                    VStack(alignment:.leading,spacing:12){
                        Text("电压 / mV").font(.headline)
                        Chart{
                            ForEach(Array(visible.enumerated()),id:\.offset){_,sample in
                                LineMark(x:.value("秒",sample.seconds),y:.value("毫伏",sample.millivolts))
                                    .foregroundStyle(tint).interpolationMethod(.linear)
                            }
                        }.chartXScale(domain:offset...upper).frame(height:250)
                        HStack{
                            Button("前5秒"){offset=max(0,offset-5)}.disabled(offset==0)
                            Spacer()
                            Text(offset.formatted(.number.precision(.fractionLength(1)))+"–"+upper.formatted(.number.precision(.fractionLength(1)))+" 秒").font(.caption.monospacedDigit())
                            Spacer()
                            Button("后5秒"){offset=min(maximumOffset,offset+5)}.disabled(offset>=maximumOffset)
                        }.buttonStyle(.bordered)
                        if maximumOffset>0 {Slider(value:$offset,in:0...maximumOffset).accessibilityLabel("选择波形时间窗")}
                        Text("\(points.count) 个实际采样；当前窗口密集时仅绘制原始极值，不插补数据。秒与毫伏使用系统返回的原始单位。").font(.caption).foregroundStyle(.secondary)
                        Button("清除本次波形"){clear()}.font(.footnote)
                    }.padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
                }
            }.padding(16)
        }.navigationTitle("心电波形")
         .onDisappear{clear()}
         .onChange(of:phase){value in if value != .active{clear()}}
         .onChange(of:data.queryKey){_ in clear()}
         .nexusHealthPrivacy(data)
    }
    private func clear(){generation=UUID();points=[];loading=false;attempted=false;offset=0;error=nil}
    @MainActor private func read()async{
        guard !loading,phase == .active,data.available,data.scope.contains(.ecg),record.metric == .ecg else{return}
        let token=UUID();generation=token;loading=true;attempted=false;points=[];offset=0;error=nil
        do{
            let result=try await data.store.ecgMeasurements(recordID:record.id)
            guard generation==token,phase == .active,data.scope.contains(.ecg) else{return}
            points=result.filter{$0.seconds.isFinite && $0.millivolts.isFinite && $0.seconds>=0}.sorted{$0.seconds<$1.seconds}
            attempted=true;loading=false
        }catch{
            guard generation==token else{return}
            loading=false;attempted=true;self.error="此记录波形未能读取，未生成或补造任何采样。"
        }
    }
}
