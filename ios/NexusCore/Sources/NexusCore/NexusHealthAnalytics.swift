import Foundation

/// Stateless and offline. All calculations are derived; no HealthKit write or remote call.
public enum NexusHealthAnalytics {
    private static func unique(_ input:[NexusHealthRecord])->[NexusHealthRecord] {
        var seen=Set<String>();return input.filter{ seen.insert($0.metric.id+":"+$0.id).inserted && $0.end >= $0.start }
    }
    private static let asleep:Set<String>=["asleepUnspecified","core","deep","REM"]
    private static func minutes(_ intervals:[DateInterval])->Double {
        var total=0.0;var last:DateInterval?
        for i in intervals.sorted(by:{$0.start<$1.start}) where i.duration>0 {
            if let p=last, i.start<=p.end {last=DateInterval(start:p.start,end:max(p.end,i.end))}
            else { total += last?.duration ?? 0; last=i }
        }
        return (total+(last?.duration ?? 0))/60
    }
    private static func med(_ a:[Double])->Double?{
        let x=a.filter(\.isFinite).sorted();guard !x.isEmpty else{return nil};let k=x.count/2
        return x.count%2==0 ? (x[k-1]+x[k])/2 : x[k]
    }
    private static func chunkSleep(_ input:[NexusHealthRecord],calendar:Calendar)->[(day:Date,minutes:Double,end:Date)]{
        var groups=[[NexusHealthRecord]](),group=[NexusHealthRecord](),tail=Date.distantPast
        for row in unique(input).filter({$0.metric == .sleep && asleep.contains($0.label ?? "") && $0.end>$0.start}).sorted(by:{$0.start<$1.start}) {
            if !group.isEmpty && row.start.timeIntervalSince(tail)>5400 {groups.append(group);group=[];tail = .distantPast}
            group.append(row);tail=max(tail,row.end)
        }
        if !group.isEmpty {groups.append(group)}
        var result: [(day: Date, minutes: Double, end: Date)] = []
        for rows in groups {
            // Prefer staged sleep; never add competing providers.
            let sources: [String: [NexusHealthRecord]] = Dictionary(grouping: rows, by: \.sourceID)
            let stageNames: Set<String> = ["core", "deep", "REM"]
            var ranked: [(source: String, staged: Bool, minutes: Double, end: Date)] = []
            for (source, list) in sources {
                let staged = list.contains { row in stageNames.contains(row.label ?? "") }
                let intervals: [DateInterval] = list.map { row in DateInterval(start: row.start, end: row.end) }
                guard let end = list.map(\.end).max() else { continue }
                let duration = minutes(intervals)
                ranked.append((source: source, staged: staged, minutes: duration, end: end))
            }
            ranked.sort { a, b in
                if a.staged != b.staged { return a.staged }
                if a.minutes != b.minutes { return a.minutes > b.minutes }
                return a.source < b.source
            }
            if let best = ranked.first {
                let day = calendar.startOfDay(for: best.end)
                result.append((day: day, minutes: best.minutes, end: best.end))
            }
        }
        return result
    }
    public static func durationDays(_ metric:NexusHealthMetric,records:[NexusHealthRecord],calendar:Calendar,from:Date,to:Date)->[NexusHealthDay]{
        guard from<to else{return []};var days=[Date:Double]()
        if metric == .sleep {
            for row in chunkSleep(records,calendar:calendar) where row.end>=from && row.end<to {
                days[row.day,default:0]+=row.minutes
            }
        } else {
            let relevant=unique(records).filter{$0.metric==metric && $0.end>from && $0.start<to && $0.end>$0.start}
            var bins=[Date:[(DateInterval,Double)]]()
            for r in relevant {
                var t=max(r.start,from);let end=min(r.end,to)
                let ratio = metric == .workouts ? min(1,max(0,(r.value ?? 0)*60/r.end.timeIntervalSince(r.start))) : 1
                while t<end {
                    let day=calendar.startOfDay(for:t);guard let next=calendar.date(byAdding:.day,value:1,to:day),next>t else{break}
                    let stop=min(end,next);bins[day,default:[]].append((DateInterval(start:t,end:stop),ratio));t=stop
                }
            }
            // Use maximum active fraction within shared wall time. For paused workouts
            // split across dates this is an estimate; underlying duration remains unchanged in details.
            for (day,bits) in bins {
                var events=[Date:[(Double,Int)]]()
                for (iv,frac) in bits {events[iv.start,default:[]].append((frac,1));events[iv.end,default:[]].append((frac,-1))}
                var weights=[Double:Int](),prev:Date?,sum=0.0
                for t in events.keys.sorted() {
                    if let p=prev {sum+=t.timeIntervalSince(p)*(weights.keys.max() ?? 0)}
                    for (frac,delta) in events[t] ?? [] {weights[frac,default:0]+=delta;if weights[frac]==0 {weights.removeValue(forKey:frac)}}
                    prev=t
                }
                days[day]=sum/60
            }
        }
        return days.map{NexusHealthDay(date:$0.key,value:$0.value)}.sorted{$0.date<$1.date}
    }
    private static func ranks(_ a:[Double])->[Double]{
        let order=a.indices.sorted{a[$0]<a[$1]};var out=Array(repeating:0.0,count:a.count),i=0
        while i<order.count {var j=i+1;while j<order.count && a[order[j]]==a[order[i]]{j+=1}
            for k in i..<j{out[order[k]]=Double(i+j-1)/2};i=j};return out
    }
    private static func rho(_ a:[Double],_ b:[Double])->Double? {
        guard a.count==b.count,a.count>=2 else{return nil};let x=ranks(a),y=ranks(b),m=Double(a.count-1)/2
        var xx=0.0,yy=0.0,xy=0.0;for i in x.indices {let dx=x[i]-m,dy=y[i]-m;xx+=dx*dx;yy+=dy*dy;xy+=dx*dy}
        guard xx>0,yy>0 else{return nil};return xy/sqrt(xx*yy)
    }
    public static func week(records:[NexusHealthRecord],ending:Date,calendar:Calendar)->[String] {
        let today=calendar.startOfDay(for:ending)
        guard let start=calendar.date(byAdding:.day,value:-6,to:today),let earlier=calendar.date(byAdding:.day,value:-55,to:today),let prev=calendar.date(byAdding:.day,value:-7,to:start) else{return []}
        let rows=unique(records).filter{$0.end<=ending && $0.end>=earlier},sleeps=chunkSleep(rows,calendar:calendar)
        var summary=[String]()
        let night=Dictionary(grouping:sleeps,by:{$0.day}).mapValues{$0.map(\.minutes).max() ?? 0}
        func covered(_ metric:NexusHealthMetric, _ values:[Date:Double],_ unit:String){
            let this=values.filter{$0.key>=start && $0.key<=today}.map(\.value),last=values.filter{$0.key>=prev && $0.key<start}.map(\.value)
            guard let m=med(this) else {summary.append("\(metric.title)：本周无可读取记录。");return}
            let title=metric == .sleep ? "每日最长睡眠段" : metric.title
            var text="\(title)：\(this.count)/7 天有记录，中位数 \(String(format:"%.1f",m)) \(unit)"
            if this.count>=4,last.count>=4,let base=med(last){text+="；较前七天中位数 \(String(format:"%+.1f",m-base)) \(unit)（前期 \(last.count)/7 天）。"}else{text+="；两期至少各四天才比较。"};summary.append(text)
        }
        if !night.isEmpty {covered(.sleep,night,"分钟")}
        for metric in [NexusHealthMetric.restingHeartRate,.hrv,.weight] {
            let subset=rows.filter{$0.metric==metric && $0.value?.isFinite==true}
            guard !subset.isEmpty else{continue}
            // Do not merge recordings from different apps/instruments into a pseudo-comparable median.
            let bySource=Dictionary(grouping:subset,by:\.sourceID)
            let best=bySource.keys.sorted {a,b in
                func coverage(_ k:String)->Int {Set((bySource[k] ?? []).map{calendar.startOfDay(for:$0.end)}).count}
                let ac=coverage(a),bc=coverage(b);return ac != bc ? ac>bc : a<b
            }.first!
            let selected=bySource[best] ?? []
            let day=Dictionary(grouping:selected,by:{calendar.startOfDay(for:$0.end)}).compactMapValues{list in med(list.compactMap(\.value))}
            covered(metric,day,metric.unit)
            if let name=selected.first?.source {summary.append("\(metric.title)依据：\(name)；先取每日中位数，再比较各日。")}
            guard metric == .hrv || metric == .restingHeartRate else{continue}
            // Sleep episode ends -> readings from same date 0...4 h after awakening, not all-day HRV.
            let nights=Dictionary(grouping:sleeps,by:{$0.day}).compactMapValues{$0.max(by:{$0.minutes<$1.minutes})}
            var pairs=[(Double,Double)]()
            let byDate=Dictionary(grouping:selected,by:{calendar.startOfDay(for:$0.start)})
            for (d,s) in nights {
                let after=(byDate[d] ?? []).filter{$0.start>=s.end && $0.start.timeIntervalSince(s.end)<=14400}
                if let value=med(after.compactMap(\.value)){pairs.append((s.minutes,value))}
            }
            guard pairs.count>=21,let r=rho(pairs.map{$0.0},pairs.map{$0.1}) else {
                summary.append("睡眠与醒后\(metric.title)：\(pairs.count) 个成对日，至少需 21 天且两项都有变化，暂不判断关联。");continue
            }
            summary.append("近 56 天，最长睡眠段与醒后4小时\(metric.title)共 \(pairs.count) 个成对日，Spearman ρ=\(String(format:"%.2f",r))。仅是本人记录的描述，不表示因果。")
        }
        if rows.contains(where:{$0.metric == .workouts}){
            let ds=durationDays(.workouts,records:rows,calendar:calendar,from:start,to:ending)
            summary.append("训练：有记录的 \(ds.count)/7 天合计约 \(Int(ds.map(\.value).reduce(0,+).rounded())) 分钟；未记录日不作零训练。")
        }
        return summary.isEmpty ? ["本周尚无可用于复盘的可见睡眠、心率变异性、静息心率、体重或训练记录。"] : summary
    }
}
