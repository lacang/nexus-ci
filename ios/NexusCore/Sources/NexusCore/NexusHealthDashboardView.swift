import SwiftUI
import Foundation
#if os(iOS) && canImport(UIKit)
import UIKit
#endif

private func healthNumericDate(_ date:Date, format:String="yyyy-MM-dd") -> String {
    let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.timeZone = .current;f.dateFormat=format
    return f.string(from:date)
}

enum NexusHealthWindow:Int,CaseIterable,Identifiable {
    case week=7,month=30,eightWeeks=56
    var id:Int{rawValue}
    var title:String {switch self{case .week:return "7天";case .month:return "30天";case .eightWeeks:return "56天"}}
}
@MainActor final class NexusHealthDashboardModel:ObservableObject {
    let store=NexusHealthStore()
    @Published var window:NexusHealthWindow = .week
    @Published var ending=Date()
    @Published private(set) var scope=Set((UserDefaults.standard.array(forKey:"nexus.health.requested-types.v1") as? [String] ?? []).compactMap(NexusHealthMetric.init(rawValue:)))
    var requested:Bool{!scope.isEmpty}
    @Published private(set) var loading=false
    @Published private(set) var requesting=false
    @Published private(set) var readouts:[NexusHealthMetric:NexusHealthReadout]=[:]
    @Published private(set) var failures=Set<NexusHealthMetric>()
    @Published private(set) var dailyReadouts:[NexusHealthMetric:[NexusHealthDay]]=[:]
    @Published private(set) var dailyFailures=Set<NexusHealthMetric>()
    @Published private(set) var summaries=[String]()
    @Published private(set) var authorizationMessage:String?
    @Published private(set) var authorizationDiagnostic:String?
    @Published private(set) var signingEvidence:NexusHealthSigningEvidence?
    @Published private(set) var completed=false
    private var generation=UUID()
    private var activeQuery:QueryKey?
    private var loadedQuery:QueryKey?
    private var loadTask:Task<Void,Never>?
    private let calendar=Calendar.current
    var available:Bool{store.isAvailable}
    private var foreground:Bool {
        #if os(iOS) && canImport(UIKit)
        return UIApplication.shared.applicationState == .active
        #else
        return true
        #endif
    }
    struct QueryKey:Hashable {let window:Int;let day:Date;let scope:[String]}
    var queryKey:QueryKey{.init(window:window.rawValue,day:calendar.startOfDay(for:ending),scope:scope.map(\.id).sorted())}
    static var coreCategories:Set<String>{["睡眠","心脏","活动","训练","身体测量","生命体征"]}
    var bounds:ClosedRange<Date>{
        let day=calendar.startOfDay(for:ending)
        let from=calendar.date(byAdding:.day,value:-(window.rawValue-1),to:day) ?? day
        let tomorrow=calendar.date(byAdding:.day,value:1,to:day) ?? day.addingTimeInterval(86400)
        return from...max(from,min(Date(),tomorrow))
    }
    var dayLabel:String {
        healthNumericDate(bounds.lowerBound)+" – "+healthNumericDate(calendar.startOfDay(for:ending),format:"MM-dd")
    }
    func inspectSigning() { signingEvidence=NexusHealthSigningEvidence.inspect() }
    func authorize(categories:Set<String>) async {
        await authorizeMetrics(Set(NexusHealthMetric.allCases.filter{categories.contains($0.category)}),merge:false)
    }
    /// A minimal diagnostic is an explicit owner action, never an automatic
    /// second system permission prompt following a refusal.
    func authorizeSleepOnly() async {
        await authorizeMetrics([.sleep])
    }
    private func authorizeMetrics(_ chosen:Set<NexusHealthMetric>,merge:Bool=true) async {
        guard available,!requesting,!chosen.isEmpty else{return}
        requesting=true;authorizationMessage=nil;authorizationDiagnostic=nil;defer{requesting=false}
        inspectSigning()
        do {
            let result = try await store.requestRead(chosen)
            // Merge the minimal diagnostic into the prior requested scope,
            // while full category selection replaces the old scope.
            scope = merge ? scope.union(result.requested):result.requested
            UserDefaults.standard.set(scope.map(\.id).sorted(),forKey:"nexus.health.requested-types.v1")
            authorizationMessage = result.noNewPromptExpected
                ? "Apple 没有新的权限请求。可在健康 App 检查数据访问权限。"
                : "授权请求已结束，请查看下方记录。"
            if !result.unavailable.isEmpty {authorizationDiagnostic="本机不支持 \(result.unavailable.count) 项，已单独跳过。"}
            if let diagnostic=result.preflightDiagnostic {authorizationDiagnostic=(authorizationDiagnostic ?? "")+" 授权预检："+diagnostic+"。"}
            // A system permission sheet can temporarily make the scene inactive.
            // Release the request gate before refreshing so a foreground scene
            // transition can resume loading if the sheet has not yet closed.
            requesting=false
            if foreground {await refresh()}
        } catch {
            // Only a safe error domain/code goes to technical detail; raw
            // user-health content is never attached to diagnostics.
            let e=error as NSError
            let reason=(error as? NexusHealthError)?.errorDescription ?? "Apple 健康读取授权未能完成。未将这次请求记录为已申请。"
            authorizationMessage=reason
            authorizationDiagnostic=e.domain+" #"+String(e.code)
        }
    }
    func clearMemory() {
        generation=UUID();loadTask?.cancel();loadTask=nil;activeQuery=nil;loadedQuery=nil
        readouts=[:];failures=[];dailyReadouts=[:];dailyFailures=[];summaries=[];completed=false;loading=false
    }
    func stopDisplaying() {
        NexusHealthContext.shared.clear()
        clearMemory()
        scope=[]
        UserDefaults.standard.removeObject(forKey:"nexus.health.requested-types.v1")
        authorizationMessage="已停止读取。系统权限可在健康 App 管理。"
        authorizationDiagnostic=nil
    }
    func ensureLoaded() async {
        let key=queryKey
        if loadedQuery==key && completed{return}
        if activeQuery != key || loadTask==nil{beginRefresh()}
        await loadTask?.value
    }
    func refresh() async {
        beginRefresh()
        await loadTask?.value
    }
    private func beginRefresh(){
        guard available,requested,foreground else{return}
        loadTask?.cancel()
        let token=UUID(),key=queryKey,upper=bounds.upperBound,lower=bounds.lowerBound,day=calendar.startOfDay(for:ending)
        let analysisFrom=calendar.date(byAdding:.day,value:-(max(window.rawValue,56)-1),to:day) ?? lower
        // Only five metrics are used by the cross-category 56-day review.
        let review:Set<NexusHealthMetric>=[.sleep,.restingHeartRate,.hrv,.weight,.workouts]
        // Historical ranges end at the next midnight, but the analysis anchor
        // must remain within the selected day rather than silently shift one day.
        let analysisEnding = calendar.isDate(upper,inSameDayAs:day) ? upper:upper.addingTimeInterval(-0.001)
        generation=token;activeQuery=key;loading=true;completed=false
        readouts=[:];failures=[];dailyReadouts=[:];dailyFailures=[];summaries=[]
        let selected=scope
        let priority:[NexusHealthMetric]=[.sleep,.restingHeartRate,.hrv,.weight,.workouts,.heartRate,.steps,.activeEnergy,.respiration,.oxygen,.wristTemp]
        let order=priority+NexusHealthMetric.allCases.filter{!priority.contains($0)}
        loadTask=Task {
            defer{if generation==token {loading=false;activeQuery=nil;loadTask=nil}}
            for metric in order where selected.contains(metric){
                guard !Task.isCancelled,generation==token,requested else{return}
                do {
                    let result=try await store.read(metric,from:review.contains(metric) ? analysisFrom:lower,to:upper)
                    guard !Task.isCancelled,generation==token,requested else{return}
                    readouts[metric]=result
                }catch{
                    guard !Task.isCancelled,generation==token,requested else{return}
                    failures.insert(metric)
                }
                if metric.supportsDailySummary {
                    do {
                        let ds=try await store.daily(metric,from:lower,to:upper,calendar:calendar)
                        guard !Task.isCancelled,generation==token,requested else{return}
                        dailyReadouts[metric]=ds
                    }catch{
                        guard !Task.isCancelled,generation==token,requested else{return}
                        dailyFailures.insert(metric)
                    }
                }
                if summaries.isEmpty,review.intersection(selected).isSubset(of:Set(readouts.keys).union(failures)) {
                    let current=readouts.values.filter{!$0.isTruncated}.flatMap{$0.records}
                    summaries=NexusHealthAnalytics.week(records:current,ending:analysisEnding,calendar:calendar)
                }
            }
            guard !Task.isCancelled,generation==token,requested else{return}
            let trustworthy=readouts.values.filter{!$0.isTruncated}.flatMap{$0.records}
            // This API is local, deterministic and does not send records to a model.
            summaries=NexusHealthAnalytics.week(records:trustworthy,ending:analysisEnding,calendar:calendar)
            loadedQuery=key;completed=true
        }
    }
    func days(_ metric:NexusHealthMetric)->[NexusHealthDay] {
        let b=bounds
        return (dailyReadouts[metric] ?? []).filter{$0.date>=b.lowerBound && $0.date<=b.upperBound && $0.value.isFinite}.sorted{$0.date<$1.date}
    }
    func records(_ metric:NexusHealthMetric)->[NexusHealthRecord] {
        let b=bounds
        return (readouts[metric]?.records ?? []).filter{
            $0.start<b.upperBound && ($0.start==$0.end ? $0.start>=b.lowerBound:$0.end>b.lowerBound)
        }.sorted{$0.start>$1.start}
    }
    var categories:[String] {
        var seen=Set<String>()
        return NexusHealthMetric.allCases.map(\.category).filter{seen.insert($0).inserted}
    }
    func metrics(_ category:String)->[NexusHealthMetric]{NexusHealthMetric.allCases.filter{$0.category==category}}
    var returnedMetrics:Int{NexusHealthMetric.allCases.filter{!records($0).isEmpty || !days($0).isEmpty}.count}
    var returnedCategories:Int{categories.filter{category in metrics(category).contains{!records($0).isEmpty || !days($0).isEmpty}}.count}
    func status(_ metric:NexusHealthMetric)->String? {
        if !available {return "当前设备不支持本机健康读取。"}
        if !requested{return "尚未发起本机读取授权。"}
        if !scope.contains(metric){return "该项目未加入本机读取范围；可在健康隐私中选择。"}
        if !days(metric).isEmpty {return nil}
        if failures.contains(metric){return "本次查询失败，请刷新或检查系统设置。"}
        if readouts[metric]==nil{return loading ? "正在读取…":"尚未查询。"}
        if records(metric).isEmpty{return "所选日期内未返回可读记录；可能没有记录或未获得读取权限。"}
        return nil
    }
}
private struct NexusHealthDateControl:View {
    @ObservedObject var data:NexusHealthDashboardModel
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            Picker("时间范围",selection:$data.window){ForEach(NexusHealthWindow.allCases){Text($0.title).tag($0)}}
                .pickerStyle(.segmented).accessibilityIdentifier("health.range")
            HStack{
                DatePicker("结束日期",selection:$data.ending,in:...Date(),displayedComponents:.date)
                    .environment(\.locale,Locale(identifier:"zh_CN"))
                    .accessibilityIdentifier("health.endDate")
                Spacer(minLength:0)
                Button("今天"){data.ending=Date()}.font(.caption).buttonStyle(.bordered)
            }
            Text(data.dayLabel).font(.caption).foregroundStyle(.secondary)
        }.padding(14).nexusHealthCard()
    }
}
private struct NexusHealthBackground:ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content:Content)->some View {
        content.background((scheme == .dark ? Color(white:0.075):Color(red:0.96,green:0.96,blue:0.97)).ignoresSafeArea())
    }
}
private extension View {func healthBackground()->some View{modifier(NexusHealthBackground())}}
private let healthAccent=Color(red:0.76,green:0.34,blue:0.48)
private func healthSymbol(_ category:String)->String {
    let s=category.lowercased()
    if s.contains("睡眠") || s.contains("sleep"){return "bed.double.fill"}
    if s.contains("心") || s.contains("heart"){return "heart.fill"}
    if s.contains("活动") || s.contains("运动") || s.contains("activity"){return "figure.walk"}
    if s.contains("身体") || s.contains("体重") || s.contains("body"){return "scalemass.fill"}
    if s.contains("呼吸") || s.contains("respiratory"){return "lungs.fill"}
    return "waveform.path"
}
struct NexusHealthDashboardView:View {
    @StateObject private var data=NexusHealthDashboardModel()
    @State private var showPrivacy=false
    @State private var confirmStop=false
    @State private var showSigningDetails=false
    @State private var showAllCategories=false
    @State private var query=""
    @State private var scopeDraft=Set<String>()
    private enum AuthorizationIntent { case sleep, categories(Set<String>) }
    @State private var pendingAuthorization:AuthorizationIntent?
    private func submitPendingAuthorization() {
        guard let intent=pendingAuthorization else{return}
        pendingAuthorization=nil
        Task {
            switch intent {
            case .sleep: await data.authorizeSleepOnly()
            case .categories(let categories): await data.authorize(categories:categories)
            }
        }
    }
    @Environment(\.dynamicTypeSize) private var typeSize
     private var displayedCategories:[String]{
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return data.categories.filter{category in
            if !q.isEmpty {return (category+" "+data.metrics(category).map(\.title).joined(separator:" ")).localizedCaseInsensitiveContains(q)}
            return showAllCategories || data.metrics(category).contains{data.scope.contains($0)}
        }
    }
    var body:some View {
        navigationContent
            .nexusHealthPrivacy(data)
            .sheet(isPresented:$showPrivacy,onDismiss:submitPendingAuthorization){privacySheet}
            .confirmationDialog("停止本应用读取健康记录？",isPresented:$confirmStop,titleVisibility:.visible){
                Button("停止本应用读取",role:.destructive){data.stopDisplaying()}
            }message:{Text("清空当前内存视图及本机读取开关，不删除 Apple 健康原有记录，也不声称撤销了系统授权。")}
    }
    private var navigationContent: some View {
        dashboardScroll
            .healthBackground()
            .navigationTitle("健康")
            .searchable(text:$query,prompt:"搜索睡眠、心率、步数等")
            .toolbar {
                ToolbarItem(placement:.primaryAction) {
                    Button {showPrivacy=true} label:{Image(systemName:"lock.shield")}
                        .accessibilityLabel("健康与隐私")
                }
            }
            .refreshable{await data.refresh()}
            .task(id:data.queryKey){if data.requested && !data.requesting {await data.ensureLoaded()}}
    }
    private var dashboardScroll: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                permissionCard
                if data.requested {
                    NexusHealthDateControl(data:data)
                    summaryCard
                    if data.loading { readProgress }
                }
                if data.requested || showAllCategories || !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {categoryLinks}
                if data.available && !showAllCategories && query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    Button("浏览全部健康类别"){showAllCategories=true}.font(.subheadline)
                }
            }.padding(16)
        }.scrollDismissesKeyboard(.interactively)
    }
    private var readProgress: some View {
        let received: Int = data.readouts.count + data.failures.count
        let total: Int = data.scope.count
        return ProgressView(value:Double(received),total:Double(max(1,total))) {
            Text("读取本机健康记录 · \(received)/\(total)")
        }.font(.footnote)
    }
    @ViewBuilder private var categoryLinks: some View {
        Text("分类").font(.title2.bold())
        if displayedCategories.isEmpty {
            Text("没有符合条件的健康分类。").font(.caption).foregroundStyle(.secondary)
        }
        ForEach(displayedCategories,id:\.self) { category in
            NavigationLink { NexusHealthCategoryView(category:category,data:data) } label: {categoryCard(category)}
                .buttonStyle(.plain).accessibilityIdentifier("health.category."+category)
        }
    }
    private var permissionCard:some View {
        VStack(alignment:.leading,spacing:12){
            Label(!data.available ? "暂不可用":(data.returnedMetrics > 0 ? "本机健康记录":(data.requested ? "读取健康记录":"连接 Apple 健康")),systemImage:"heart.fill")
                .font(.headline).foregroundStyle(healthAccent)
            Text(!data.available ? "此设备不支持 Apple 健康读取。":
                 (data.returnedMetrics > 0 ? "记录来自 Apple 健康，仅在本机显示。":
                 (data.requested ? (data.loading ? "正在读取所选日期的健康记录。":"所选日期尚未返回记录。可能没有数据或没有读取权限。"):"从睡眠开始，其他健康类别由你选择。数据默认不离开手机。")))
                .font(.subheadline).foregroundStyle(.secondary)
            if data.available{
                if data.requested {
                    HStack {
                        Button{Task{await data.refresh()}}label:{Label("刷新",systemImage:"arrow.clockwise")}
                            .disabled(data.loading || data.requesting).buttonStyle(.bordered)
                        Button("管理授权"){showPrivacy=true}.buttonStyle(.bordered).disabled(data.requesting)
                    }
                    Button("停止读取",role:.destructive){confirmStop=true}.font(.footnote).disabled(data.requesting)
                }else{
                    Button{Task{await data.authorizeSleepOnly()}}label:{Label(data.requesting ? "正在等待 Apple 授权":"先连接睡眠",systemImage:"bed.double")}
                        .buttonStyle(.borderedProminent).tint(healthAccent).disabled(data.requesting)
                        .accessibilityIdentifier("health.authorize")
                    Button("选择其他健康类别"){showPrivacy=true}.disabled(data.requesting)
                }
            }
            if let e=data.signingEvidence, e.profile == .absent || e.signature == .absent {
                Label("本机签名可能缺少健康权限，重新点击授权无法补齐签名。",systemImage:"exclamationmark.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let message=data.authorizationMessage {
                Text(message).font(.footnote).foregroundStyle(.primary)
            }
            if data.authorizationDiagnostic != nil || data.signingEvidence?.profile == .absent || data.signingEvidence?.signature == .absent {
                signingDetails
            }
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
    }
    private var signingDetails:some View {
        DisclosureGroup("高级诊断",isExpanded:$showSigningDetails){
                VStack(alignment:.leading,spacing:8){
                    Button("检查本机健康签名"){data.inspectSigning()}.font(.footnote).disabled(data.requesting)
                    if let evidence=data.signingEvidence {
                        Text(evidence.summary).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            .accessibilityIdentifier("health.signingEvidence")
                        Text(evidence.explanation).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let diagnostic=data.authorizationDiagnostic {
                        Text(diagnostic).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.font(.footnote).foregroundStyle(.secondary)
    }
    private var summaryCard:some View {
        VStack(alignment:.leading,spacing:10){
            Text("全局观察").font(.headline)
            if !data.available || !data.requested {Text("连接后才会显示本机记录及跨类别趋势。").font(.footnote).foregroundStyle(.secondary)}
            else if data.loading && data.summaries.isEmpty {Text("正在收集最近一周与个人历史；取齐必要项目后才显示观察。").font(.footnote).foregroundStyle(.secondary)}
            else if data.returnedMetrics==0{Text("数据不足：当前范围没有返回可读记录，无法比较个人基线。").font(.footnote).foregroundStyle(.secondary)}
            else{
                HStack(spacing:20){
                    VStack(alignment:.leading,spacing:3){Text("\(data.returnedCategories)").font(.title2.bold().monospacedDigit());Text("有记录的类别").font(.caption).foregroundStyle(.secondary)}
                    VStack(alignment:.leading,spacing:3){Text("\(data.returnedMetrics)").font(.title2.bold().monospacedDigit());Text("有记录的项目").font(.caption).foregroundStyle(.secondary)}
                }
                if data.summaries.isEmpty {Text("个人基线或配对记录不足，不推断跨类别关系。").font(.footnote).foregroundStyle(.secondary)}
                else {
                    ForEach(Array(data.summaries.enumerated()),id:\.offset){_,summary in
                        HStack(alignment:.top,spacing:8){Image(systemName:"circle.fill").font(.system(size:6)).padding(.top,6).foregroundStyle(healthAccent);Text(summary).font(.subheadline).fixedSize(horizontal:false,vertical:true)}
                    }
                }
                if !data.failures.isEmpty || data.readouts.values.contains(where:{$0.isTruncated}){
                    Text("部分项目读取失败或记录不完整，分析已排除不完整项目。").font(.caption).foregroundStyle(.secondary)
                }
                Text("以截至选定日期的最近一周与可用个人历史比较；不代表医学上的正常范围或因果关系。").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
    }
    private func categoryCard(_ category:String)->some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Image(systemName:healthSymbol(category)).font(.title3).foregroundStyle(healthAccent)
                Text(category).font(.headline)
                Spacer();Image(systemName:"chevron.right").foregroundStyle(.secondary).font(.caption)
            }
            let metrics=data.metrics(category),withRecords=metrics.filter{!data.records($0).isEmpty || !data.days($0).isEmpty}
            if data.requested && metrics.contains(where:{data.scope.contains($0)}) {
            Text("\(withRecords.count)/\(metrics.filter{data.scope.contains($0)}.count) 项有记录").font(.caption).foregroundStyle(.secondary)
            if typeSize.isAccessibilitySize{
                ForEach(Array(metrics.filter{data.scope.contains($0)}.prefix(3))){m in miniMetric(m)}
            }else{
                LazyVGrid(columns:[GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading)],alignment:.leading,spacing:10){
                    ForEach(Array(metrics.filter{data.scope.contains($0)}.prefix(4))){m in miniMetric(m)}
                }
            }
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
    }
    private func miniMetric(_ m:NexusHealthMetric)->some View{
        let r=data.records(m)
        return VStack(alignment:.leading,spacing:4){
            Text(m.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Text(NexusHealthUIValues.headline(metric:m,records:r,days:data.days(m))).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(2)
            if let last=data.days(m).last {Text(healthNumericDate(last.date,format:"MM-dd")).font(.caption2).foregroundStyle(.secondary)}
        }
    }
    private var privacySheet:some View {
        NavigationStack{
            ScrollView{
                VStack(alignment:.leading,spacing:15){
                    Text("选择允许读取的类别，最后由 Apple 系统确认。应用只读取，不写入健康记录。").font(.subheadline).foregroundStyle(.secondary)
                    if data.available {
                        VStack(alignment:.leading,spacing:8){
                            Text("授权范围").font(.headline)
                            ForEach(data.categories,id:\.self){category in
                                Toggle(category+"（\(data.metrics(category).count)项）",isOn:Binding(
                                    get:{scopeDraft.contains(category)},set:{on in
                                        if on{scopeDraft.insert(category)}else{scopeDraft.remove(category)}
                                    }))
                            }
                            Button{scopeDraft=Set(data.categories)}label:{Label("选择全部类别",systemImage:"checklist")}
                            Button("清空选择"){scopeDraft=[]}.disabled(scopeDraft.isEmpty)
                            Button{pendingAuthorization = .sleep;showPrivacy=false}label:{Label("先连接睡眠",systemImage:"bed.double")}
                                .disabled(data.requesting)
                            Button{pendingAuthorization = .categories(scopeDraft);showPrivacy=false}label:{
                                Label(data.requesting ? "正在处理系统授权":"向 Apple 健康发起读取授权",systemImage:"lock.open")
                            }.buttonStyle(.borderedProminent).tint(healthAccent)
                             .disabled(data.requesting || scopeDraft.isEmpty).accessibilityIdentifier("health.requestSystemPermission")
                            Text("只查询你在此选择并明确请求的类别；未选择的扩展类别不读取。").font(.caption).foregroundStyle(.secondary)
                            if let result=data.authorizationMessage {Text(result).font(.caption).foregroundStyle(.secondary)}
                        }.padding(14).nexusHealthCard()
                    }
                    Text("默认仅本机显示和分析；只有会话中明确选择内容和接收模型并确认共享，才会发送。")
                    Text("Apple 不会告知应用读取权限是否被拒绝。没有记录也可能是没有可用数据。")
                    signingDetails
                    DisclosureGroup("数据与权限说明") {
                        VStack(alignment:.leading,spacing:8){
                            Text("系统权限由你在 iPhone 健康 App 的头像 → App／数据访问与设备，或系统设置中管理。")
                            Text("停止读取会清除本机显示与读取范围，不删除 Apple 健康记录，也不撤销 Apple 系统授权。")
                            Text("本看板仅描述已有记录的趋势，不用于诊断或治疗。")
                        }
                    }.font(.footnote).foregroundStyle(.secondary)
                }.padding()
            }.scrollDismissesKeyboard(.interactively).navigationTitle("健康与隐私")
             .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭"){showPrivacy=false} } }
             .onAppear {scopeDraft=data.requested ? Set(data.scope.map(\.category)):[]}
        }.nexusHealthPrivacy(data)
    }
}

private struct NexusHealthCategoryView:View {
    let category:String
    @ObservedObject var data:NexusHealthDashboardModel
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:12){
                NexusHealthDateControl(data:data)
                ForEach(data.metrics(category)){metric in
                    NavigationLink{NexusHealthMetricDetail(metric:metric,data:data)}label:{
                        VStack(alignment:.leading,spacing:9){
                            HStack{Text(metric.title).font(.headline);Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)}
                            let records=data.records(metric)
                            Text(NexusHealthUIValues.headline(metric:metric,records:records,days:data.days(metric))).font(.title2.bold().monospacedDigit())
                            if let status=data.status(metric){Text(status).font(.caption).foregroundStyle(.secondary)}
                            else {
                                NexusHealthChartView(points:NexusHealthUIValues.points(metric:metric,records:records,days:data.days(metric)),unit:NexusHealthUIValues.chartUnit(metric),style:NexusHealthUIValues.style(metric),height:110,domain:data.bounds)
                                Text(NexusHealthUIValues.sourceSummary(records)).font(.caption2).foregroundStyle(.secondary)
                            }
                        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
                    }.buttonStyle(.plain).accessibilityIdentifier("health.metric."+metric.id)
                }
            }.padding(16)
        }.scrollDismissesKeyboard(.interactively).healthBackground().navigationTitle(category)
         .refreshable{await data.refresh()}.task(id:data.queryKey){if data.requested && !data.requesting {await data.ensureLoaded()}}
         .nexusHealthPrivacy(data)
    }
}
private struct NexusHealthMetricDetail:View {
    let metric:NexusHealthMetric
    @ObservedObject var data:NexusHealthDashboardModel
     var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:15){
                NexusHealthDateControl(data:data)
                let records=data.records(metric)
                VStack(alignment:.leading,spacing:12){
                    Text(NexusHealthUIValues.headline(metric:metric,records:records,days:data.days(metric))).font(.largeTitle.bold().monospacedDigit())
                    if let note=data.status(metric){Text(note).font(.footnote).foregroundStyle(.secondary)}
                    else{
                        Text(NexusHealthUIValues.summaryLabel(metric)).font(.caption).foregroundStyle(.secondary)
                        if let last=data.days(metric).last {Text("最新有记录日期："+healthNumericDate(last.date)).font(.caption2).foregroundStyle(.secondary)}
                        NexusHealthChartView(points:NexusHealthUIValues.points(metric:metric,records:records,days:data.days(metric)),unit:NexusHealthUIValues.chartUnit(metric),style:NexusHealthUIValues.style(metric),height:220,showSelection:true,domain:data.bounds)
                        Text("轻点图表查看实际日期的数值；空白代表未返回记录。").font(.caption).foregroundStyle(.secondary)
                        if !metric.supportsDailySummary && records.filter({$0.value?.isFinite==true}).count>400 {Text("图表仅展示最近400条带数值的原始记录；全部记录见分页历史。").font(.caption).foregroundStyle(.secondary)}
                        if metric.supportsDailySummary && data.dailyFailures.contains(metric){Text("日统计暂未返回；保留原始记录，不用它们相加代替。").font(.caption).foregroundStyle(.secondary)}
                    }
                    if let note=data.readouts[metric]?.note{Text(note).font(.caption).foregroundStyle(.secondary)}
                    if data.readouts[metric]?.isTruncated==true {Text("记录达到读取上限；图表仅反映已返回数据，不代表完整历史。").font(.caption).foregroundStyle(.orange)}
                }.padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
                if metric == .sleep && !records.isEmpty{NexusHealthSleepStages(records:records)}
                if !records.isEmpty{
                    sourceCard(records)
                    VStack(alignment:.leading,spacing:9){
                        Text("原始记录预览").font(.headline)
                        ForEach(Array(records.prefix(10))) {record in recordRow(record)}
                        Text("这里只预览最近10条；需要更完整记录可进入本机分页历史。").font(.caption).foregroundStyle(.secondary)
                    }.padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
                }
                if data.scope.contains(metric){
                    NavigationLink {NexusHealthRawHistoryView(metric:metric,data:data)}label:{
                        HStack{Label("查看全部原始记录（分页）",systemImage:"list.bullet.rectangle");Spacer();Image(systemName:"chevron.right")}
                            .font(.subheadline.weight(.medium)).padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
                    }.buttonStyle(.plain).accessibilityIdentifier("health.history."+metric.id)
                }
            }.padding(16)
        }.scrollDismissesKeyboard(.interactively).healthBackground().navigationTitle(metric.title)
         .refreshable{await data.refresh()}.task(id:data.queryKey){if data.requested && !data.requesting {await data.ensureLoaded()}}
         .nexusHealthPrivacy(data)
    }
    private func sourceCard(_ records:[NexusHealthRecord])->some View {
        VStack(alignment:.leading,spacing:8){
            Text("数据来源").font(.headline)
            let grouped=Dictionary(grouping:records,by:{$0.source})
            ForEach(grouped.keys.sorted(),id:\.self){source in
                VStack(alignment:.leading,spacing:4){
                    HStack{Text(source.isEmpty ? "系统未提供来源":source).font(.subheadline.weight(.medium));Spacer();Text("\(grouped[source]?.count ?? 0)条").font(.caption).foregroundStyle(.secondary)}
                    let devices=Set((grouped[source] ?? []).compactMap(\.device)).sorted()
                    if !devices.isEmpty{Text(devices.joined(separator:"、")).font(.caption).foregroundStyle(.secondary)}
                }
            }
            Text("来源统计是返回的原始记录数，并非去重后的活动总量。").font(.caption2).foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).nexusHealthCard()
    }
    private func recordRow(_ r:NexusHealthRecord)->some View{
        VStack(alignment:.leading,spacing:4){
            HStack(alignment:.top){Text(healthNumericDate(r.start,format:"yyyy-MM-dd HH:mm")).font(.caption);Spacer();Text(NexusHealthUIValues.recordValue(r)).font(.subheadline.weight(.medium)).multilineTextAlignment(.trailing)}
            Text(r.source+(r.isManual == true ? " · 手动录入":"")+(r.device.map{" · "+$0} ?? "")).font(.caption2).foregroundStyle(.secondary)
            if r.end>r.start{Text("截至 "+healthNumericDate(r.end,format:"yyyy-MM-dd HH:mm")).font(.caption2).foregroundStyle(.secondary)}
            if let zone=r.timeZone {Text("记录时区："+zone).font(.caption2).foregroundStyle(.secondary)}
            if r.metric == .ecg {
                NavigationLink("查看这次心电波形"){NexusHealthECGDetail(record:r,data:data)}.font(.footnote)
            }
            Divider()
        }
    }
}
