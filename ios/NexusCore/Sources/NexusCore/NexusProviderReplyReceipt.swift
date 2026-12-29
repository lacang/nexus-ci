import SwiftUI

/// A per-turn display only; never part of the reply, quotes, share sheets, or future context.
struct NexusProviderReplyReceipt:View {
    let receipt:ProviderPublicReceipt
    @State private var expanded=false
    @State private var diagnosticsExpanded=false
    private var toolEvents:[ProviderPublicReceipt.ToolEvent] {(receipt.tool_events ?? []).filter{!$0.name.isEmpty}}
    private var displayedRows:[String] {
        var log=NexusLiveToolLog()
        for event in toolEvents {log.record(NexusToolTimeline.phase(event.name,event.phase),textCount:0)}
        return log.records
    }
    static func summary(_ receipt:ProviderPublicReceipt)->String? {
        var parts=[String]()
        if let ms=receipt.elapsed_ms,ms>=0,ms<=86_400_000 {
            let seconds=ms/1000
            let elapsed=seconds>=60 ? "\(seconds/60) 分钟 \(seconds%60) 秒" : (ms<1000 ? "\(ms) 毫秒":"\(seconds) 秒")
            parts.append("用时 "+elapsed)
        }
        // Receipt has phase records, not distinct call IDs. Do not double count
        // a started/completed pair or imply success from an attempted start.
        let events=(receipt.tool_events ?? []).filter{!$0.name.isEmpty}
        let starts=events.filter{$0.phase=="started"}.count
        if !events.isEmpty {
            parts.insert(NexusToolTimeline.endedTitle(events.map{$0.phase}),at:0)
            if starts>0 {parts.append("\(starts) 次调用发起")}
            else {parts.append("工具记录")}
        }
        if let source=receipt.current_source {
            parts.append(source.full_source_forwarded ? "原文已分段提交":"原文已保存 · 尚未完整提交")
        }
        return parts.isEmpty ? nil:parts.joined(separator:" · ")
    }
    var body:some View {
        if let summary=Self.summary(receipt) {
        VStack(alignment:.leading,spacing:8){
            Button {expanded.toggle();if !expanded{diagnosticsExpanded=false}} label:{
                HStack(spacing:6){Text(summary).font(NexusFont.caption);Spacer();Image(systemName:expanded ? "chevron.down":"chevron.right").font(.caption.weight(.semibold))}
                    .foregroundStyle(Color.nexusTextSecondary).contentShape(Rectangle()).frame(minHeight:28)
            }.buttonStyle(.plain).accessibilityLabel("本轮生成信息："+summary).accessibilityIdentifier("provider.reply.receipt")
            if expanded {
            VStack(alignment:.leading,spacing:10){
                if !toolEvents.isEmpty {
                    ForEach(Array(displayedRows.enumerated()),id:\.offset){entry in
                        let info=NexusToolTimeline.presentation(entry.element)
                        Label(info.label,systemImage:info.icon).font(NexusFont.callout)
                            .foregroundStyle(entry.element.hasPrefix("工具失败 · ") ? Color.orange:Color.nexusTextSecondary)
                            .fixedSize(horizontal:false,vertical:true)
                            .accessibilityElement(children:.ignore)
                            .accessibilityLabel(info.label)
                            .accessibilityIdentifier("provider.toolTrace.row.\(entry.offset)")
                    }
                }
                DisclosureGroup("详细诊断",isExpanded:$diagnosticsExpanded){
                VStack(alignment:.leading,spacing:5){
                if let ms=receipt.elapsed_ms {Text("服务端总耗时：\(ms) ms")}
                if let ms=receipt.first_text_ms {Text("首个可见文本：\(ms) ms")}
                if let c=receipt.context_policy,let budget=c.input_budget {
                    if c.source=="upstream_declared",let declared=c.declared_context {
                        Text("模型已声明上下文：\(declared) token；本轮文字预算：\(budget) token。")
                    } else {Text("本轮文字预算：\(budget) token（供应商未确认容量或本轮为受限专用模式）。")}
                    if let reserve=c.output_reserve {Text("已为模型输出预留 \(reserve) token（本地估算，不是计费）。").foregroundStyle(.secondary)}
                }
                if let h=receipt.history_compaction {
                    Text("本轮候选旧消息：\(h.candidate_messages) 条；完整发送 \(h.full_messages) 条，原文节选 \(h.excerpt_messages) 条，未发 \(h.omitted_messages) 条。")
                    Text("旧上下文估算 token：\(h.estimated_candidate_tokens) → \(h.estimated_forwarded_tokens)（不含本轮问题，不代表计费 token，不是全部历史）。").foregroundStyle(.secondary)
                }
                if let source=receipt.current_source {
                    Text((source.persistent_session==false ? "短对话原文保留于本机，服务器临时会话将清理：" : "完整原文已保存：")+"\(source.source_chars) 字符；本轮发起提交 \(source.forwarded_chars) 字符。")
                    Text((source.prior_cursor_client_attested==true ? "含本机上一轮回执的连续位置：" : "连续已确认提交至 ")+"\(source.sequential_cursor) / \(source.source_chars) 字符。仅为请求提交记录，不代表模型逐字理解。").foregroundStyle(.secondary)
                    if !source.full_source_forwarded {
                        Text(source.persistent_session==false ? "还没完整提交。同一短会话、同一接收线路且本机拥有有效原文与回执时，可说「继续读取原文」。" : "还没完整提交。直接说「继续读取原文」，不需要重复上传。").foregroundStyle(.orange)
                    }
                }
                if let scan=receipt.history_source_scan,scan.local_omitted_messages>0 {
                    Text("同会话共 \(scan.source_messages) 条历史；本次本地候选 \(scan.local_candidates) 条；未选旧消息保留原文，不代表已送模型。").foregroundStyle(.secondary)
                }
                if let rounds=receipt.upstream_http_rounds,!rounds.isEmpty {
                    ForEach(Array(rounds.prefix(16).enumerated()),id:\.offset){ entry in
                        let row=entry.element
                        if row.stage=="headers" || row.stage=="body" {
                            Text("上游第 \(entry.offset+1) 次请求 · HTTP \(row.status) · "+(row.stage=="headers" ? "收到响应头" : "收到完整响应体")+" \(row.elapsed_ms) ms")
                        }
                    }
                    Text("从各次实际 HTTP 发出开始测量，含网络等待；不是模型推理耗时。").foregroundStyle(.secondary)
                }
                if let ms=receipt.upstream_reasoning_ms {Text("供应商回报的推理耗时：\(ms) ms")}
                else {Text("供应商未回报单独的推理耗时")}
                if let setting=receipt.reasoning_request {
                    Text(setting=="provider_default" ? "本轮请求：未指定推理参数，由供应商决定" : "本轮请求参数："+String(setting.prefix(60)))
                    if let matches=receipt.returned_model_matches_request {
                        Text(matches ? "响应中的模型 ID 与请求一致" : "响应中的模型 ID 不同（可能为接入点别名）")
                    }
                    if let n=receipt.upstream_reasoning_tokens {
                        Text("供应商记录的推理 token：\(n)")
                        if n>0 && ["thinking.type=disabled","reasoning_effort=none","reasoning_effort=no_think"].contains(setting) {
                            Text("请求关闭推理，但供应商仍报告了推理 token。").foregroundStyle(.orange)
                        }
                    }
                    Text("请求参数与上游统计分别列示；仅凭回复不能证明指定档位生效。").foregroundStyle(.secondary)
                }
                if let count=receipt.server_skill_texts,count>0 {Text("已完整装入上游请求的服务器技能文本：\(count) 项")}
                if let count=receipt.client_skill_selections,count>0 {Text("客户端声明选用的本机技能：\(count) 项（不代表执行）")}
                if !toolEvents.isEmpty {
                    ForEach(Array(toolEvents.enumerated()),id:\.offset){entry in
                        Text(NexusToolTimeline.phase(entry.element.name,entry.element.phase))
                    }
                }
                if let text=receipt.summary,!text.isEmpty{
                    Text("供应商公开摘要"+(receipt.summary_truncated==true ? "（已截断）":"")).fontWeight(.semibold)
                    Text(String(text.prefix(4096))).textSelection(.enabled)
                }
                Text("此回执仅随当次响应显示，不作为后续对话内容。").foregroundStyle(.secondary)
                }.font(.caption).frame(maxWidth:.infinity,alignment:.leading)
                }.font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }
        }
    }
}
