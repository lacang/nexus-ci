import Foundation
// Compile with Sources/NexusCore/NexusInlineDictationFence.swift only,
// no network, microphone, or UIKit required.
func scope(_ session:String="s",_ turn:String="t",_ owner:String="owner",_ epoch:UInt64=1)->NexusComposerScope {
    NexusComposerScope(server:"https://fixture.invalid",login:owner,session:session,turn:turn,privacyEpoch:epoch)
}
func check(_ value:@autoclosure ()->Bool,_ label:String) {
    precondition(value(),label)
}
let initial="原输入"
let id=UUID()
var normal=NexusInlineDictationFence(id:id,scope:scope(),base:initial)
normal.setSend(true)
check(normal.accepts(id:id,current:scope(),draft:initial),"initial")
let committed=normal.consume(id:id,current:scope(),draft:initial,phrase:"实时文字",validFinal:true)
check(committed?.text=="原输入\n实时文字" && committed?.send==true,"final/send")
check(normal.consume(id:id,current:scope(),draft:initial,phrase:"迟到文字",validFinal:true)==nil,"one-shot")
for different in [scope("other"),scope("s","newTurn"),scope("s","t","otherOwner"),scope("s","t","owner",2)] {
    var fence=NexusInlineDictationFence(id:id,scope:scope(),base:initial)
    check(fence.consume(id:id,current:different,draft:initial,phrase:"旧录音",validFinal:true)==nil,"scope")
}
var changed=NexusInlineDictationFence(id:id,scope:scope(),base:initial)
check(changed.consume(id:id,current:scope(),draft:"新输入",phrase:"旧返回",validFinal:true)==nil,"new draft")
var cancelled=NexusInlineDictationFence(id:id,scope:scope(),base:initial)
cancelled.retire()
check(cancelled.consume(id:id,current:scope(),draft:initial,phrase:"旧返回",validFinal:true)==nil,"cancel")
var wrong=NexusInlineDictationFence(id:id,scope:scope(),base:initial)
check(wrong.consume(id:UUID(),current:scope(),draft:initial,phrase:"其他ASR",validFinal:true)==nil,"wrong nonce")
var unavailable=NexusInlineDictationFence(id:id,scope:scope(),base:initial)
unavailable.setSend(true)
let review=unavailable.consume(id:id,current:scope(),draft:initial,phrase:"待核对",validFinal:false)
check(review?.text=="原输入\n待核对" && review?.send==false,"never dispatch partial/error")
var noWords=NexusInlineDictationFence(id:id,scope:scope(),base:"")
noWords.setSend(true)
check(noWords.consume(id:id,current:scope(),draft:"",phrase:"   ",validFinal:true)==nil,"empty final")
var stop=NexusInlineDictationFence(id:id,scope:scope(),base:"")
stop.setSend(true);stop.setSend(false)
check(stop.consume(id:id,current:scope(),draft:"",phrase:"编辑",validFinal:true)?.send==false,"stop remains editable")
print("12 inline dictation state contracts passed")
