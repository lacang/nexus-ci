import SwiftUI
import Foundation
import Charts

/// Presentation-only chart values. No authorization, persistence or network logic.
struct NexusHealthChartPoint:Identifiable,Equatable {
    let id:String
    let date:Date
    let value:Double
    let series:String
    let segment:String
    init(date:Date,value:Double,series:String,segment:String="",key:String?=nil){
        self.date=date;self.value=value;self.series=series;self.segment=segment
        id=key ?? String(date.timeIntervalSinceReferenceDate)+":"+series+":"+String(value.bitPattern)+":"+segment
    }
}
enum NexusHealthChartStyle {case line,bar,stacked,points}
struct NexusHealthChartView:View {
    let points:[NexusHealthChartPoint]
    let unit:String
    let style:NexusHealthChartStyle
    var height:CGFloat=180
    var showSelection=false
    var domain:ClosedRange<Date>?=nil
    @State private var selectedDate:Date?
    @Environment(\.colorScheme) private var scheme
    private var values:[NexusHealthChartPoint] {points.filter{$0.value.isFinite}.sorted{$0.date<$1.date}}
    private var series:[String] {
        var seen=Set<String>()
        return values.map{$0.series}.filter{seen.insert($0).inserted}
    }
    private let colors:[Color]=[
        Color(red:0.19,green:0.44,blue:0.64),Color(red:0.50,green:0.40,blue:0.67),
        Color(red:0.25,green:0.55,blue:0.48),Color(red:0.77,green:0.47,blue:0.25),
        Color(red:0.30,green:0.53,blue:0.65),Color(red:0.58,green:0.34,blue:0.43)
    ]
    private var xDomain:ClosedRange<Date> {
        if let domain,domain.lowerBound<domain.upperBound{return domain}
        let first=values.first?.date ?? Date(),last=values.last?.date ?? first
        return first==last ? first.addingTimeInterval(-43200)...last.addingTimeInterval(43200):first...last
    }
    private var selected:[NexusHealthChartPoint] {
        guard let date=selectedDate,let closest=values.min(by:{abs($0.date.timeIntervalSince(date))<abs($1.date.timeIntervalSince(date))}) else{return []}
        return values.filter{$0.date==closest.date}
    }
    private func tint(_ s:String)->Color {colors[(series.firstIndex(of:s) ?? 0)%colors.count]}
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            if values.isEmpty {
                emptyChart
            } else {
                chart
                if series.count > 1 { legend }
                if showSelection, !selected.isEmpty { selectionDetails }
            }
        }
        .onChange(of:points) { _ in selectedDate=nil }
    }
    private var emptyChart: some View {
        VStack(alignment:.leading,spacing:7){
            Text("没有可绘制的记录").font(.subheadline.weight(.medium))
            Text("本机未返回数据。空缺不是零值。").font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,minHeight:height,alignment:.leading)
    }
    private var legend: some View {
        let columns: [GridItem] = [GridItem(.adaptive(minimum:99),alignment:.leading)]
        return LazyVGrid(columns:columns,alignment:.leading,spacing:6) {
            ForEach(series,id:\.self) { item in
                HStack(spacing:5) {
                    Circle().fill(tint(item)).frame(width:8,height:8)
                    Text(item).font(.caption).lineLimit(2)
                }
            }
        }
    }
    private func selectionLabel(_ point: NexusHealthChartPoint) -> String {
        let value: String = point.value.formatted(.number.precision(.fractionLength(0...2)))
        let suffix: String = unit.isEmpty ? "" : " " + unit
        return "\(point.series) · \(value)\(suffix)"
    }
    @ViewBuilder private var selectionDetails: some View {
        if let first = selected.first {
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text(first.date.formatted(date:.abbreviated,time:.shortened)).font(.caption.weight(.medium))
                    ForEach(selected) { point in
                        Text(selectionLabel(point)).font(.subheadline.monospacedDigit())
                    }
                }
                Spacer()
                Button("清除选中"){selectedDate=nil}.font(.caption).buttonStyle(.bordered)
            }
        }
    }
    private var valueAxisLabel: String { unit.isEmpty ? "数值" : unit }
    private func accessibilityDate(_ point: NexusHealthChartPoint, dayOnly: Bool) -> String {
        let date: String = point.date.formatted(date:.abbreviated,time:dayOnly ? .omitted : .shortened)
        return point.series + " " + date
    }
    private func accessibilityAmount(_ point: NexusHealthChartPoint) -> String {
        point.value.formatted() + " " + unit
    }
    @ChartContentBuilder private func barMark(_ point: NexusHealthChartPoint, stacked: Bool) -> some ChartContent {
        if stacked {
            BarMark(x:.value("日期",point.date,unit:.day),y:.value(valueAxisLabel,point.value),stacking:.standard)
                .foregroundStyle(tint(point.series))
                .accessibilityLabel(accessibilityDate(point,dayOnly:true))
                .accessibilityValue(accessibilityAmount(point))
        } else {
            BarMark(x:.value("日期",point.date,unit:.day),y:.value(valueAxisLabel,point.value))
                .foregroundStyle(tint(point.series))
                .accessibilityLabel(accessibilityDate(point,dayOnly:true))
                .accessibilityValue(accessibilityAmount(point))
        }
    }
    private func lineMark(_ point: NexusHealthChartPoint) -> some ChartContent {
        LineMark(x:.value("时间",point.date),y:.value(valueAxisLabel,point.value),
                 series:.value("有效区间",point.series+":"+point.segment))
            .foregroundStyle(tint(point.series)).interpolationMethod(.linear)
    }
    private func pointMark(_ point: NexusHealthChartPoint, size: CGFloat) -> some ChartContent {
        PointMark(x:.value("时间",point.date),y:.value(valueAxisLabel,point.value))
            .foregroundStyle(tint(point.series)).symbolSize(size)
            .accessibilityLabel(accessibilityDate(point,dayOnly:false))
            .accessibilityValue(accessibilityAmount(point))
    }
    @ChartContentBuilder private func marks(_ point: NexusHealthChartPoint) -> some ChartContent {
        switch style {
        case .bar: barMark(point,stacked:false)
        case .stacked: barMark(point,stacked:true)
        case .line: lineMark(point); pointMark(point,size:14)
        case .points: pointMark(point,size:23)
        }
    }
    private var chart:some View {
        Chart {
            ForEach(values){point in marks(point)}
            if let picked=selected.first {
                RuleMark(x:.value("选中日期",picked.date)).foregroundStyle(Color.secondary.opacity(0.62))
                    .lineStyle(StrokeStyle(lineWidth:1,dash:[4,3]))
            }
        }
        .chartXScale(domain:xDomain)
        .chartXAxis {
            AxisMarks(values:.automatic(desiredCount:4)){
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.14))
                AxisValueLabel(format:.dateTime.month().day())
            }
        }
        .chartYAxis {
            AxisMarks(position:.leading,values:.automatic(desiredCount:4)){
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.16))
                AxisValueLabel()
            }
        }
        .chartLegend(.hidden)
        .frame(height:height)
        .chartOverlay {proxy in
            if showSelection {
                GeometryReader {geometry in
                    Rectangle().fill(Color.clear).contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded{tap in
                            let frame=geometry[proxy.plotAreaFrame],x=tap.location.x-frame.minX
                            guard x>=0,x<=frame.width,let date:Date=proxy.value(atX:x) else{return}
                            selectedDate=date
                        })
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

struct NexusHealthSurface:ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content:Content)->some View {
        content
            .background(scheme == .dark ? Color(white:0.13):Color.white,in:RoundedRectangle(cornerRadius:20,style:.continuous))
            .overlay {RoundedRectangle(cornerRadius:20,style:.continuous).strokeBorder(Color.secondary.opacity(scheme == .dark ? 0.27:0.10),lineWidth:0.7).allowsHitTesting(false)}
    }
}
extension View {func nexusHealthCard()->some View{modifier(NexusHealthSurface())}}
