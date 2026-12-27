#if os(iOS)
import SwiftUI

/// The UI is the original composer. Only a completed transaction commits
/// words to the actual draft; live hypotheses remain a visibly provisional
/// overlay and never enter the archive, history, or send path.
@MainActor final class NexusInlineDictation: ObservableObject {
    enum Phase:Equatable {case idle,preparing,capturing,finishing}
    @Published private(set) var phase:Phase = .idle
    @Published private(set) var base=""
    @Published private(set) var partial=""
    @Published private(set) var samples=Array(repeating:0.0,count:21)
    @Published private(set) var problem:String?
    var engaged:Bool {phase != .idle}
    private var fence:NexusInlineDictationFence?
    private let speech=NexusDictation()
    private var job:Task<Void,Never>?
    private var deadline:Date?
    private var current:(()->NexusComposerScope?)?
    private var read:(()->String)?
    private var commit:((String)->Void)?
    private var send:(()->Void)?
    private var finishWhenReady=false
    func start(scope:NexusComposerScope,base:String,current:@escaping ()->NexusComposerScope?,read:@escaping ()->String,commit:@escaping (String)->Void,send:@escaping ()->Void) {
        guard !engaged else{return}
        let ticket=NexusInlineDictationFence(scope:scope,base:base)
        self.fence=ticket;self.base=base;self.current=current;self.read=read;self.commit=commit;self.send=send
        partial="";samples=Array(repeating:0,count:21);problem=nil;deadline=nil;finishWhenReady=false
        phase = .preparing
        job=Task { @MainActor [weak self] in
            guard let self else{return}
            guard self.valid(ticket.id) else{if self.fence?.id==ticket.id {self.invalidate()};return}
            await self.speech.start(continuousComposer:true)
            guard self.valid(ticket.id),!Task.isCancelled else{if self.fence?.id==ticket.id {self.invalidate()};return}
            if !self.speech.active {
                self.problem=self.speech.problem ?? "未启动麦克风，可继续输入。"
                self.invalidate(clearProblem:false)
                return
            }
            self.phase = .capturing
            if self.finishWhenReady {self.finish(send:self.fence?.requestSend==true)}
            while !Task.isCancelled,self.valid(ticket.id) {
                self.partial=self.speech.text
                let level=self.speech.level
                self.samples.removeFirst();self.samples.append(level.isFinite ? max(0,min(1,level*5)):0)
                if let event=self.speech.event,event.final || event.failed {
                    if event.failed {self.problem="听写中断，已有文字请核对；未自动发送。"}
                    self.resolve(ticket.id,phrase:event.text,final:event.final && !event.failed)
                    return
                }
                if self.speech.captureEngineLost {
                    self.problem="麦克风已中断，已有文字请核对。"
                    self.resolve(ticket.id,phrase:self.partial,final:false);return
                }
                if let limit=self.deadline,Date()>=limit {
                    self.problem="未收到最终转写，已有文字请核对；没有自动发送。"
                    self.resolve(ticket.id,phrase:self.partial,final:false);return
                }
                do {try await Task.sleep(nanoseconds:65_000_000)} catch {return}
            }
            if self.fence?.id==ticket.id {self.invalidate()}
        }
    }
    private func valid(_ id:UUID)->Bool {
        guard let fence,let current,let read else{return false}
        return fence.accepts(id:id,current:current(),draft:read())
    }
    func finish(send requested:Bool) {
        guard engaged,let id=fence?.id,valid(id) else{invalidate();return}
        fence?.setSend(requested)
        if phase == .preparing {finishWhenReady=true;return}
        guard phase == .capturing else{return}
        phase = .finishing;deadline=Date().addingTimeInterval(3.5)
        if !speech.finishComposerAudio(),let evt=speech.event,evt.final && !evt.failed {
            resolve(id,phrase:evt.text,final:true)
        }
    }
    private func resolve(_ id:UUID,phrase:String,final:Bool) {
        guard valid(id),var ticket=fence,let current,let read,let commit,let send else{invalidate();return}
        let value=ticket.consume(id:id,current:current(),draft:read(),phrase:phrase,validFinal:final)
        let wasSend=ticket.requestSend
        invalidate(clearProblem:false)
        guard let value else{return}
        commit(value.text)
        if value.send {send()}
        else if !final && wasSend {problem="已有文字请核对，未自动发送。"}
    }
    func invalidate(clearProblem:Bool=true) {
        fence?.retire();fence=nil;job?.cancel();job=nil;speech.stop()
        phase = .idle;deadline=nil;finishWhenReady=false;base="";partial=""
        current=nil;read=nil;commit=nil;send=nil
        if clearProblem {problem=nil}
    }
}

@MainActor struct NexusInlineDictationPreview:View {
    @ObservedObject var state:NexusInlineDictation
    let font:Font
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            if !state.base.isEmpty {Text(state.base).font(font).foregroundStyle(Color.nexusTextPrimary)}
            if !state.partial.isEmpty {
                (Text(String(state.partial.dropLast(min(4,state.partial.count)))).foregroundColor(Color.nexusTextPrimary) + Text(String(state.partial.suffix(4))).foregroundColor(Color.nexusAccent))
                    .font(font)
                    .animation(.easeOut(duration:0.16),value:state.partial)
            } else {
                Text(state.phase == .preparing ? "准备麦克风…" : state.phase == .finishing ? "确认转写中…" : "正在听…")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).accessibilityIdentifier("composer.dictation.preview")
    }
}
@MainActor struct NexusInlineDictationControls:View {
    @ObservedObject var state:NexusInlineDictation
    var body:some View {
        HStack(spacing:12) {
            Button {state.invalidate()} label:{Image(systemName:"xmark").frame(width:38,height:38)}
                .accessibilityLabel("取消本次听写").accessibilityIdentifier("composer.dictation.cancel")
            HStack(spacing:3) {
                ForEach(Array(state.samples.enumerated()),id:\.offset){_,v in
                    Capsule().fill(Color.nexusAccent.opacity(0.85)).frame(width:3,height:CGFloat(2+v*24))
                }
            }.frame(maxWidth:.infinity,minHeight:28).accessibilityLabel("实测麦克风波形")
            Button {state.finish(send:false)} label:{Image(systemName:"stop.fill").frame(width:38,height:38)}
                .accessibilityLabel("停止听写并编辑").accessibilityIdentifier("composer.dictation.stop")
                .disabled(state.phase == .finishing)
        }
    }
}
#endif
