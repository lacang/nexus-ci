import Foundation

/// All fields are captured at the first mic tap and compared again at each
/// provisional/final event. A reused text value is not a reused transaction.
struct NexusComposerScope: Equatable {
    let server:String
    let login:String?
    let session:String
    let turn:String
    let privacyEpoch:UInt64
}
struct NexusInlineDictationFence {
    let id:UUID
    let scope:NexusComposerScope
    let base:String
    private(set) var requestSend=false
    private(set) var retired=false
    init(id:UUID=UUID(),scope:NexusComposerScope,base:String) {
        self.id=id;self.scope=scope;self.base=base
    }
    mutating func setSend(_ value:Bool) {if !retired {requestSend=value}}
    mutating func retire() {retired=true}
    func accepts(id:UUID,current:NexusComposerScope?,draft:String)->Bool {
        !retired && self.id==id && scope==current && base==draft
    }
    mutating func consume(id:UUID,current:NexusComposerScope?,draft:String,phrase:String,validFinal:Bool)->(text:String,send:Bool)? {
        guard accepts(id:id,current:current,draft:draft) else {retire();return nil}
        retire()
        let words=phrase.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !words.isEmpty else{return nil}
        let spacer=base.isEmpty || base.last?.isWhitespace==true ? "" : "\n"
        return (base+spacer+words, requestSend && validFinal)
    }
}
