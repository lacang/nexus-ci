import SwiftUI
import Foundation

/// True anchored HealthKit pagination. The cursor never leaves RAM, is tied
/// to this store, metric and the fixed query range, and is cleared on exit.
struct NexusHealthRawHistoryView:View {
    let metric:NexusHealthMetric
    @ObservedObject var data:NexusHealthDashboardModel
    @Environment(\.scenePhase) private var phase
    @State private var allHistory=false
    @State private var index=NexusHealthHistoryIndex()
    @State private var cursor:NexusHealthCursor?
    @State private var fixedRange:ClosedRange<Date>?
    @State private var hasMore=false
    @State private var loading=false
    @State private var started=false
    @State private var generation=UUID()
    @State private var filter=""
    @State private var error:String?
    private var rows:[NexusHealthRecord]{index.newestFirst}
    private var filtered:[NexusHealthRecord]{filter.isEmpty ? rows:rows.filter{$0.sourceID==filter}}
    private struct Source:Identifiable{let id:String,name:String}
    private var sources:[Source]{
        let groups=Dictionary(grouping:rows,by:\.sourceID)
        return groups.keys.sorted().map{.init(id:$0,name:groups[$0]?.first?.source ?? "未知来源")}
    }
    var body:some View{
        List{
            Section("范围"){
                Toggle("全部可见历史",isOn:$allHistory)
                    .disabled(loading)
                Text(allHistory ? "从系统可返回的最早记录开始分页，不会一次加载全部。":"当前选择的日期范围："+data.dayLabel)
                    .font(.caption).foregroundStyle(.secondary)
                if !data.scope.contains(metric){Text("当前项目未在本机读取范围内。").foregroundStyle(.secondary)}
                else if !started{Button("读取首批记录"){Task{await load(first:true)}}.disabled(loading).accessibilityIdentifier("health.history.first")}
                else{
                    HStack{
                        Text("已收到 \(rows.count) 条唯一记录").font(.subheadline)
                        Spacer()
                        Button("重新读取"){clear();Task{await load(first:true)}}.disabled(loading)
                    }
                    if !sources.isEmpty{
                        Picker("查看来源（仅已加载记录）",selection:$filter){
                            Text("全部来源").tag("")
                            ForEach(sources){source in Text(source.name).tag(source.id)}
                        }
                    }
                }
                if loading{ProgressView("读取最多200条")}
                if let error{Text(error).font(.footnote).foregroundStyle(.secondary)}
                if started && rows.isEmpty && !loading && error==nil {
                    Text("没有返回可读记录；不等于零值或已拒绝授权。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !filtered.isEmpty {
                Section("记录"){
                    ForEach(filtered){r in
                        VStack(alignment:.leading,spacing:5){
                            HStack(alignment:.top){
                                Text(r.start.formatted(date:.abbreviated,time:.shortened)).font(.caption)
                                Spacer();Text(NexusHealthUIValues.recordValue(r)).font(.subheadline.weight(.medium)).multilineTextAlignment(.trailing)
                            }
                            Text(r.source+(r.device.map{" · "+$0} ?? "")+(r.isManual==true ? " · 手动录入":""))
                                .font(.caption2).foregroundStyle(.secondary)
                            if r.end>r.start{Text("截至 "+r.end.formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundStyle(.secondary)}
                            if let zone=r.timeZone{Text("时区："+zone).font(.caption2).foregroundStyle(.secondary)}
                            if r.metric == .ecg{NavigationLink("查看这次心电波形"){NexusHealthECGDetail(record:r,data:data)}.font(.footnote)}
                        }
                    }
                }
            }else if started && !rows.isEmpty {Text("已加载记录中没有此来源。").font(.footnote).foregroundStyle(.secondary)}
            if started && hasMore{
                Section{
                    Button("继续加载下一页"){Task{await load(first:false)}}.disabled(loading || cursor==nil)
                        .accessibilityIdentifier("health.history.more")
                    Text("查询返回的页面顺序由系统决定；本页按时间重排、去重并应用系统删除回执。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }else if started && !loading && error==nil{
                Section{Text("系统已返回当前查询的最后一页。").font(.caption).foregroundStyle(.secondary)}
            }
            Section{
                Text("所有本页记录与游标仅存在内存；切换范围、关闭页面或进入后台后销毁。不会上传、写入 Apple 健康或生成诊断。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(metric.title+" · 原始记录")
        .onDisappear{clear()}
        .onChange(of:allHistory){_ in clear()}
        .onChange(of:data.queryKey){_ in clear()}
        .onChange(of:phase){value in if value != .active{clear()}}
        .nexusHealthPrivacy(data)
    }
    private func clear(){
        generation=UUID();index=NexusHealthHistoryIndex();cursor=nil;fixedRange=nil
        hasMore=false;loading=false;started=false;filter="";error=nil
    }
    @MainActor private func load(first:Bool)async {
        guard !loading,phase == .active,data.scope.contains(metric),data.available else{return}
        if first {
            index=NexusHealthHistoryIndex();cursor=nil;hasMore=false;filter=""
            fixedRange=allHistory ? Date.distantPast...Date():data.bounds
        }
        guard let range=fixedRange,first || (hasMore && cursor != nil) else{return}
        let token=generation;loading=true;error=nil
        do {
            let page=try await data.store.historyPage(metric,from:range.lowerBound,to:range.upperBound,cursor:first ? nil:cursor,limit:200)
            guard generation==token,phase == .active,data.scope.contains(metric) else{return}
            index.apply(records:page.records,deletedIDs:page.deletedIDs);cursor=page.next
            hasMore=page.hasMore && page.next != nil;started=true;loading=false
        }catch {
            guard generation==token else{return}
            loading=false;self.error="当前健康历史页面未能读取；本机已显示的记录保留，可重试。"
        }
    }
}
