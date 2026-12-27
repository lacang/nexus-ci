import Foundation
enum NexusQuickTitle {
    /// Local deterministic fallback; no extra model bill or privacy disclosure.
    /// The first meaningful user topic supplies the label, not the last turn.
    static func make(_ source:String)->String {
        var phrase=source.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        let fillers=["你好，","你好,","请帮我","请你帮我","帮我","我想知道","我想了解","我想问一下","我想问","我想","请问","你能不能","能不能","可以帮我"]
        for _ in 0..<3 {
            if let prefix=fillers.first(where:{phrase.hasPrefix($0)}){phrase=String(phrase.dropFirst(prefix.count)).trimmingCharacters(in:CharacterSet(charactersIn:" ，,、：:"))}
        }
        let first=phrase.split(whereSeparator:{"。！？!?；;\n".contains($0)}).first.map(String.init) ?? phrase
        let value=String(first.prefix(28)).trimmingCharacters(in:.whitespacesAndNewlines)
        return value.isEmpty ? "新对话":value
    }
}
