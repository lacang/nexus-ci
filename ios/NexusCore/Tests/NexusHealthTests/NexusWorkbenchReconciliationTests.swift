import Foundation
import XCTest
@testable import NexusCore

final class NexusWorkbenchReconciliationTests:XCTestCase {
    private func rows(_ input:[[String:Any]]) throws->[NexusWorkbenchMessage] {
        let bytes=try JSONSerialization.data(withJSONObject:input)
        return try JSONDecoder().decode([NexusWorkbenchMessage].self,from:bytes)
    }
    private func row(_ id:String,_ role:String,_ text:String,_ ts:Int,request:String?=nil,turn:String?=nil)->[String:Any]{
        var r:[String:Any]=["id":id,"scoped_id":"m_"+id,"role":role,"text":text,"ts":ts]
        if let request{r["request_id"]=request};if let turn{r["source_turn_id"]=turn}
        return r
    }
    func testReportedDSHFinalReplyAppearsOnlyOnceWithoutRequestID() throws {
        let before=try rows([row("u1","user","测试",1798405200000),row("a1","assistant","测试成功。",1798405201000)])
        let answer="收到第二次测试。你可以继续输入。"
        let after=before + (try rows([row("u2","user","再次测试?",1798405202000),row("a2","assistant",answer,1798405203000)]))
        var f=NexusWorkbenchTurnFence(requestID:"current",submittedText:"再次测试?",history:before,baselineKnown:true)
        f.terminal=true;f.terminalText=answer;f.streamClosed=true
        XCTAssertNil(f.canonical(in:before,stream:answer))
        XCTAssertEqual(f.canonical(in:after,stream:answer)?.identity,"m_a2")
        XCTAssertTrue(f.reconcile(after,stream:answer))
        XCTAssertEqual(f.unrenderedStream(in:after,stream:answer),"")
        // The previous delayed poll cannot resurrect the transient reply.
        XCTAssertTrue(f.reconcile(before,stream:answer))
        XCTAssertEqual(NexusWorkbenchPresentation.mergeHistory(after,before).count,4)
    }
    func testEqualTextInDistinctTurnsNeverDeduplicated() throws {
        let before=try rows([row("q1","user","测试",1798405200000),row("a1","assistant","一样",1798405201000)])
        let later=try rows([row("q2","user","测试",1798405202000),row("a2","assistant","一样",1798405203000)])
        var f=NexusWorkbenchTurnFence(requestID:"second",submittedText:"测试",history:before,baselineKnown:true)
        f.terminal=true;f.terminalText="一样"
        XCTAssertNil(f.canonical(in:before,stream:"一样"))
        XCTAssertEqual(f.canonical(in:before+later,stream:"一样")?.identity,"m_a2")
        let merged=NexusWorkbenchPresentation.mergeHistory(before+later,before)
        XCTAssertEqual(merged.filter{$0.body=="一样"}.count,2)
    }
    func testProgressThenFinalSameRequestDoesNotRetireLiveTurn() throws {
        let input=try rows([row("q","user","做事",1798405200000,request:"r"),row("p","assistant","正在处理",1798405201000,request:"r")])
        var f=NexusWorkbenchTurnFence(requestID:"r",submittedText:"做事",history:[],baselineKnown:true)
        XCTAssertFalse(f.reconcile(input,stream:"正在处理"))
        XCTAssertEqual(f.unrenderedStream(in:input,stream:"正在处理继续"),"继续")
        f.terminal=true;f.terminalText="最终结果"
        XCTAssertNil(f.canonical(in:input,stream:"最终结果"))
        let result=input + (try rows([row("a","assistant","最终结果",1798405202000,request:"r")]))
        XCTAssertTrue(f.reconcile(result,stream:"最终结果"))
        XCTAssertEqual(result.filter{$0.role=="assistant"}.count,2)
    }
    func testConcurrentAmbiguousTurnsFailClosedButObservedIdentityWorks() throws {
        let input=try rows([row("q1","user","同一个问题",1798405200000),row("a1","assistant","同答案",1798405201000),row("q2","user","同一个问题",1798405202000),row("a2","assistant","同答案",1798405203000)])
        var f=NexusWorkbenchTurnFence(requestID:"r",submittedText:"同一个问题",history:[],baselineKnown:true)
        f.terminal=true;f.terminalText="同答案"
        XCTAssertNil(f.canonical(in:input,stream:"同答案"))
        XCTAssertEqual(f.unrenderedStream(in:input,stream:"同答案"),"") // hidden receipt remains, not attributed
        XCTAssertFalse(f.reconciled)
        f.observedAssistantScopedID="m_a2"
        XCTAssertEqual(f.canonical(in:input,stream:"同答案")?.identity,"m_a2")
    }
    func testSourceTurnDisambiguatesQueuedReplies() throws {
        let input=try rows([row("q1","user","甲",1798405200000,turn:"turn_1_3"),row("a1","assistant","同答案",1798405201000,turn:"turn_1_3"),row("q2","user","乙",1798405202000,turn:"turn_4_9"),row("a2","assistant","同答案",1798405203000,turn:"turn_4_9")])
        var f=NexusWorkbenchTurnFence(requestID:"r",submittedText:"乙",history:[],baselineKnown:true)
        f.terminal=true;f.terminalText="同答案"
        XCTAssertEqual(f.canonical(in:input,stream:"同答案")?.identity,"m_a2")
    }
    func testInterruptedStreamAndMissingBaselineNeverMatchOldAnswer() throws {
        let before=try rows([row("q1","user","问题",1798405200000),row("a1","assistant","部分答案",1798405201000)])
        var f=NexusWorkbenchTurnFence(requestID:"r",submittedText:"新问题",history:before,baselineKnown:true)
        f.streamClosed=true
        XCTAssertFalse(f.reconcile(before,stream:"部分"))
        let after=before+(try rows([row("q2","user","新问题",1798405202000),row("a2","assistant","部分答案并已完成",1798405203000)]))
        XCTAssertTrue(f.reconcile(after,stream:"部分"))
        var unknown=NexusWorkbenchTurnFence(requestID:"unknown",submittedText:"新问题",history:before,baselineKnown:false)
        unknown.terminal=true;unknown.terminalText="部分答案并已完成"
        XCTAssertNil(unknown.canonical(in:after,stream:"部分答案并已完成"))
    }
}
