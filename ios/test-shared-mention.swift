import Foundation
@main struct MentionChecks {
    static func main() {
        let value=SharedMention.parse("分析一下 /审查")!
        precondition(value.kind=="skill" && value.query=="审查")
        precondition(value.removing(from:"分析一下 /审查")=="分析一下 ")
        precondition(value.removing(from:"其他 /工程")=="其他 /工程")
        precondition(SharedMention.parse("看看 @天枢")?.kind=="reference")
        precondition(SharedMention.parse("https://example.com")==nil)
        precondition(SharedMention.parse("read /usr/bin")==nil)
        precondition(SharedMention.parse("user@example.com")==nil)
        precondition(SharedMention.parse("word ")==nil)
        print("Explicit mention parser checks passed")
    }
}
