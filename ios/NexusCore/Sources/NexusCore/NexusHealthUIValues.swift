import Foundation
import SwiftUI
import Charts

enum NexusHealthUIValues {
    static func formatted(_ v:Double,unit:String)->String {
        guard v.isFinite else{return "—"}
        let digits=(unit=="步" || unit=="次" || unit=="层" || unit=="分钟") ? 0:1
        return v.formatted(.number.precision(.fractionLength(0...digits)))+(unit.isEmpty ? "":" "+unit)
    }
    static func sleepStage(_ input:String?)->String {
        switch input {
        case "inBed":return "在床"
        case "awake":return "清醒"
        case "core":return "核心睡眠"
        case "deep":return "深度睡眠"
        case "REM":return "快速眼动 REM"
        case "asleepUnspecified":return "睡眠（未分期）"
        default:return input ?? "未知睡眠阶段"
        }
    }
    static func headline(metric:NexusHealthMetric,records:[NexusHealthRecord],days:[NexusHealthDay])->String{
        if let d=days.max(by:{$0.date<$1.date}){return formatted(d.value,unit:metric.unit)}
        if !metric.supportsDailySummary,let r=records.first{return recordValue(r)}
        return records.isEmpty ? "暂无记录":"日汇总未返回"
    }
    static func recordValue(_ record:NexusHealthRecord)->String {
        if record.metric == .sleep {
            let mins=max(0,record.end.timeIntervalSince(record.start)/60)
            return sleepStage(record.label)+" · "+formatted(mins,unit:"分钟")
        }
        let val=record.value.map{formatted($0,unit:record.metric.unit)}
        if let label=record.label,let val{return label+" · "+val}
        return val ?? record.label ?? "未提供数值"
    }
    static func chartUnit(_ metric:NexusHealthMetric)->String{metric.unit}
    static func summaryLabel(_ metric:NexusHealthMetric)->String{
        switch metric.mode {
        case "sum":return "最近有记录日期的系统日累计（未记录日不作零处理）"
        case "latest":return "最近有记录日期的最新值"
        case "mean":return "最近有记录日期的系统日平均"
        case "sleep":return "最近有记录日期的睡眠分钟数；按醒来日归档并处理重叠"
        case "workouts":return "最近有记录日期的训练分钟数（按活动率估算）"
        case "duration":return "最近有记录日期的时长汇总"
        default:return "最近返回的原始记录（不作日平均）"
        }
    }
    static func style(_ metric:NexusHealthMetric)->NexusHealthChartStyle{
        switch metric.mode {
        case "sum","duration","sleep","workouts":return .bar
        case "mean","latest":return .line
        default:return .points
        }
    }
    static func points(metric:NexusHealthMetric,records:[NexusHealthRecord],days:[NexusHealthDay],calendar:Calendar = .current)->[NexusHealthChartPoint] {
        if metric.supportsDailySummary {
            var previous:Date?,segment=0
            return days.filter{$0.value.isFinite}.sorted{$0.date<$1.date}.map{d in
                let day=calendar.startOfDay(for:d.date)
                if let previous,calendar.dateComponents([.day],from:previous,to:day).day != 1 {segment+=1}
                previous=day
                return NexusHealthChartPoint(date:day,value:d.value,series:metric.title,segment:String(segment))
            }
        }
        // Raw dBA and symptoms must not be averaged or given synthetic numbers.
        return Array(records.filter{$0.value?.isFinite==true}.prefix(400)).compactMap{r in
            guard let value=r.value,value.isFinite else{return nil}
            return NexusHealthChartPoint(date:r.start,value:value,series:r.source.isEmpty ? metric.title:r.source,key:r.id)
        }
    }
    static func sourceSummary(_ records:[NexusHealthRecord])->String {
        let count=Set(records.map(\.sourceID)).count
        return count==0 ? "系统未返回原始来源记录" : "\(count) 个记录来源 · \(records.count) 条原始记录"
    }
}

/// A raw-stage timeline for one explicitly selected source. It does not merge
/// phases across watches/apps or estimate sleep quality. Time intervals are actual.
struct NexusHealthSleepStages:View {
    let records:[NexusHealthRecord]
    @State private var selectedSource=""
    @State private var selectedDay:Date?
    private struct Source:Identifiable {let id:String,name:String}
    private var sources:[Source] {
        let g=Dictionary(grouping:records,by:\.sourceID)
        return g.keys.sorted().map{.init(id:$0,name:g[$0]?.first?.source ?? "未知来源")}
    }
    private var actualSource:String {sources.contains(where:{$0.id==selectedSource}) ? selectedSource:(sources.first?.id ?? "")}
    private var sourceRecords:[NexusHealthRecord]{records.filter{$0.sourceID==actualSource && $0.end>$0.start}}
    private var days:[Date]{Set(sourceRecords.map{Calendar.current.startOfDay(for:$0.end)}).sorted(by:>)}
    private var activeDay:Date?{if let selectedDay,days.contains(selectedDay){return selectedDay};return days.first}
    private var stages:[NexusHealthRecord]{
        guard let day=activeDay else{return []}
        return sourceRecords.filter{Calendar.current.startOfDay(for:$0.end)==day}.sorted{$0.start<$1.start}
    }
    private let colors:[String:Color]=[
        "inBed":Color.secondary.opacity(0.55),"awake":Color(red:0.83,green:0.47,blue:0.32),
        "REM":Color(red:0.29,green:0.59,blue:0.66),"core":Color(red:0.31,green:0.47,blue:0.75),
        "deep":Color(red:0.42,green:0.35,blue:0.66),"asleepUnspecified":Color(red:0.50,green:0.53,blue:0.64)]
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            Text("睡眠阶段时间线").font(.headline)
            if sources.isEmpty{Text("没有可展示的阶段来源。").font(.caption).foregroundStyle(.secondary)}
            else{
                Picker("原始数据来源",selection:Binding(get:{actualSource},set:{selectedSource=$0;selectedDay=nil})){
                    ForEach(sources){source in Text(source.name).tag(source.id)}
                }
                if !days.isEmpty{
                    Picker("记录结束日期",selection:Binding(get:{activeDay ?? days[0]},set:{selectedDay=$0})){
                        ForEach(days,id:\.self){day in Text(day.formatted(.dateTime.month().day())).tag(day)}
                    }
                }
                if stages.isEmpty{Text("此来源当天没有阶段区间。").font(.caption).foregroundStyle(.secondary)}
                else{
                    Chart{
                        ForEach(stages){record in
                            BarMark(xStart:.value("开始",record.start),xEnd:.value("结束",record.end),
                                    y:.value("阶段",NexusHealthUIValues.sleepStage(record.label)))
                                .foregroundStyle(colors[record.label ?? ""] ?? .secondary)
                                .accessibilityLabel(NexusHealthUIValues.sleepStage(record.label))
                                .accessibilityValue(record.start.formatted(date:.abbreviated,time:.shortened)+"至"+record.end.formatted(date:.abbreviated,time:.shortened))
                        }
                    }
                    .chartXAxis {AxisMarks(values:.automatic(desiredCount:4)){AxisGridLine();AxisValueLabel(format:.dateTime.hour().minute())}}
                    .frame(height:190)
                    Text("这是所选来源、按记录结束日期分组的原始阶段区间；跨午夜或重叠记录保持原样，不把图形相加成睡眠总时长。日汇总按上方独立规则计算。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
    }
}
