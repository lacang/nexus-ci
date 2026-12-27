import Foundation
// Offline contract. Build36 provider chat used to prefer the opposite of the actual completed result.
// Run alongside NexusFinalReplyText.swift in the next authorized Swift validation batch.
@main enum FinalReplyTextContract {
    static func main() {
        let result=NexusFinalReplyText.resolve
        precondition(result("未提交","已提交","已提交")=="未提交")
        precondition(result(nil,"未提交","已提交")=="未提交")
        precondition(result("  \n","未提交","已提交")=="未提交")
        precondition(result("",nil,"流式回答")=="流式回答")
        precondition(result("  保留原空白\n",nil,"旧")=="  保留原空白\n")
        precondition(result(nil,nil," \n")=="")
    }
}
