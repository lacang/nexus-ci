import SwiftUI

/// A per-turn display only; never part of the reply, quotes, share sheets, or future context.
struct NexusProviderReplyReceipt:View {
    let receipt:ProviderPublicReceipt
    var body:some View {
        DisclosureGroup("本轮生成信息"){
            VStack(alignment:.leading,spacing:5){
                if let ms=receipt.elapsed_ms {Text("服务端总耗时：\(ms) ms")}
                if let ms=receipt.first_text_ms {Text("首个可见文本：\(ms) ms")}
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
                ForEach(Array((receipt.tool_events ?? []).prefix(24).enumerated()),id:\.offset){ entry in
                    let e=entry.element
                    if ["started","completed","failed","interrupted"].contains(e.phase) {
                        Text((e.phase=="failed" ? "工具失败：" : e.phase=="interrupted" ? "本机调用已中断：" : e.phase=="completed" ? "工具完成：" : "开始调用：")+e.name).foregroundStyle(e.phase=="failed" ? Color.orange : Color.secondary)
                    }
                }
                if let text=receipt.summary,!text.isEmpty{
                    Text("供应商公开摘要"+(receipt.summary_truncated==true ? "（已截断）":"")).fontWeight(.semibold)
                    Text(String(text.prefix(4096))).textSelection(.enabled)
                }
                Text("此回执仅随当次响应显示，不作为后续对话内容。").foregroundStyle(.secondary)
            }.font(.caption).frame(maxWidth:.infinity,alignment:.leading)
        }.font(.caption).accessibilityIdentifier("provider.reply.receipt")
    }
}
