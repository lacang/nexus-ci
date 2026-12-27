import Foundation

/// Conservative proposal detection. A match only creates an editable draft,
/// never invokes a tool or agent, even for the phrase "confirm".
enum VoiceTaskIntent {
    enum Decision:Equatable { case none,confirm,cancel }
    static func confirmation(_ text:String)->Decision {
        let phrase=text.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。！？，,.!?")))
        if phrase=="确认后台任务" {return .confirm}
        if phrase=="取消后台任务" {return .cancel}
        return .none
    }
    static func draft(_ text:String)->String? {
        let v=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !v.isEmpty,v.count<=4000,confirmation(v) == .none else {return nil}
        // Quotes, negatives, hypothetical examples and ability questions
        // remain ordinary conversation. False positives can still be dismissed.
        let excluded=["不要","别","不用","不需要","无需","不必","如果","假如","假设","例如","比如","是不是","能不能","能否","会不会","你会","你能","怎么","“","”","「","」","\""]
        guard !excluded.contains(where:{v.contains($0)}) else {return nil}
        let explicit=["请交给后台","后台任务","交给后台"]
        if let prefix=explicit.first(where:{v.hasPrefix($0)}) {
            let body=String(v.dropFirst(prefix.count)).trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"：:，,。")))
            return body.count>=2 ? body:nil
        }
        let requests=["你给我查一下","你帮我查","给我查一下","给我搜一下","帮我查一下","帮我查查","帮我查","帮我搜一下","帮我搜","帮我找一下","帮我研究一下","你去查","你去搜索","请帮我查","请替我查","替我查一下","帮我整理一下","帮我整理"]
        if requests.contains(where:{v.hasPrefix($0) && v.count >= $0.count+2}) {return v}
        if v.hasPrefix("把"),v.count>=8,v.contains("发给我") {return v}
        return nil
    }
}
