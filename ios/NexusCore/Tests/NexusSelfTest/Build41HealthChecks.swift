import Foundation
@testable import NexusCore

/// Synthetic rows only; no HealthKit permission, network or private health records.
func runBuild41HealthChecks(_ check:(Bool,String)->Void) {
    var calendar=Calendar(identifier:.gregorian)
    calendar.timeZone=TimeZone(secondsFromGMT:0)!
    let d=Date(timeIntervalSince1970:17280000)
    func row(_ id:String,_ metric:NexusHealthMetric,_ a:Double,_ b:Double,_ label:String?=nil,_ source:String="fixture",_ value:Double?=nil)->NexusHealthRecord {
        .init(id:id,metric:metric,start:d.addingTimeInterval(a),end:d.addingTimeInterval(b),value:value,label:label,source:source)
    }
    let catalog=NexusHealthMetric.allCases
    check(catalog.count==127 && Set(catalog.map(\.id)).count==127 && catalog.allSatisfy{!$0.title.isEmpty && !$0.unit.isEmpty && !$0.category.isEmpty},"Health 127 unique typed catalog entries")
    check(!NexusHealthMetric.ecg.supportsDailySummary && !NexusHealthMetric.audiogram.supportsDailySummary && !NexusHealthMetric.atrialFibrillationBurden.supportsDailySummary,"Health ECG/audiogram/burden not fabricated as daily totals")
    let a=row("a",.sleep,-7200,0,"core"),b=row("b",.sleep,0,3600,"REM")
    let rows=[a,a,b,row("another",.sleep,-10800,4000,"asleepUnspecified","other-source"),row("bed",.sleep,-14000,8000,"inBed")]
    let days=NexusHealthAnalytics.durationDays(.sleep,records:rows,calendar:calendar,from:d,to:d.addingTimeInterval(86400))
    check(days.count==1 && abs((days.first?.value ?? -1)-180)<0.01,"Health sleep deduplicates sources and excludes in-bed")
    let workouts=[row("one",.workouts,0,3600,nil,"first",45),row("two",.workouts,0,3600,nil,"second",45)]
    let workoutDays=NexusHealthAnalytics.durationDays(.workouts,records:workouts,calendar:calendar,from:d,to:d.addingTimeInterval(86400))
    check(abs((workoutDays.first?.value ?? -1)-45)<0.001,"Health exercise duplicate/pause not double counted")
    check(NexusHealthAnalytics.week(records:[],ending:d,calendar:calendar).joined().contains("尚无"),"Health empty is unknown, not zero")
    let partial=NexusHealthAnalytics.week(records:[row("sleep",.sleep,-7200,0,"deep"),row("heart",.hrv,200,210,nil,"fixture",42)],ending:d.addingTimeInterval(600),calendar:calendar).joined()
    check(partial.contains("1 个成对日") && !partial.contains("ρ="),"Health sparse observations not claimed as correlation")
    var index=NexusHealthHistoryIndex()
    let one=row("one",.steps,1,1,nil,"fixture",1),two=row("two",.steps,1,1,nil,"fixture",2),updated=row("one",.steps,1,1,nil,"fixture",3)
    index.apply(records:[one,two],deletedIDs:[])
    index.apply(records:[updated,two],deletedIDs:["two"])
    check(index.newestFirst.count==1 && index.newestFirst.first?.value==3,"Health anchored page replay and deletion")
    index.apply(records:[],deletedIDs:["one","two"])
    check(index.newestFirst.isEmpty,"Health deleted sample no longer shown")
    let waveform=(0..<1000).map{i in NexusECGPoint(seconds:Double(i)*0.005,millivolts:i==211 ? 9:(i==499 ? -8:sin(Double(i)*0.1)))}
    let plotted=NexusHealthECGDisplay.samples(waveform,from:0,to:5,limit:20)
    check(plotted.count<=20 && plotted.first?.seconds==waveform.first?.seconds && plotted.last?.seconds==waveform.last?.seconds && plotted.contains(where:{$0.millivolts==9}) && plotted.contains(where:{$0.millivolts == -8}),"Health ECG downsampling keeps real extrema and endpoints")
    check(plotted.allSatisfy{p in waveform.contains(where:{$0.seconds==p.seconds && $0.millivolts==p.millivolts})},"Health ECG display never invents a sample")
    #if !os(iOS)
    check(!NexusHealthStore().isAvailable,"Health unsupported host is explicitly unavailable")
    #endif
}
