#if os(iOS)
import SwiftUI
import UIKit
@preconcurrency import AVFoundation
import Combine

private final class NoVoiceRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// The input tap has a single writer. Never synchronously call UI or network from it.
private final class VoicePacketizer: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private var pending = Data()
    private let sink: AsyncStream<Data>.Continuation
    init?(_ format: AVAudioFormat, _ sink: AsyncStream<Data>.Continuation) {
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0,
              let target = AVAudioFormat(commonFormat:.pcmFormatInt16, sampleRate:16000, channels:1, interleaved:false),
              let converter = AVAudioConverter(from:format,to:target) else { return nil }
        self.converter = converter
        self.target = target
        self.sink = sink
    }
    func install(on input:AVAudioInputNode, format:AVAudioFormat) {
        input.installTap(onBus:0,bufferSize:1024,format:format) { [self] buffer, _ in
            consume(buffer)
        }
    }
    func consume(_ buffer: AVAudioPCMBuffer) {
        guard buffer.format.sampleRate.isFinite,buffer.format.sampleRate>0,buffer.frameLength>0,buffer.frameLength<65536 else {return}
        let count=ceil(Double(buffer.frameLength)*16000/buffer.format.sampleRate)
        guard count.isFinite,count>0,count<65536 else {return}
        let n = AVAudioFrameCount(count) + 64
        guard let dst = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:n) else { sink.finish(); return }
        var supplied = false
        var error: NSError?
        let result = converter.convert(to:dst,error:&error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        guard result != .error, let raw = dst.int16ChannelData?[0] else { sink.finish(); return }
        pending.append(Data(bytes:raw,count:Int(dst.frameLength)*2))
        while pending.count >= 640 {
            sink.yield(Data(pending.prefix(640)))
            pending.removeFirst(640)
        }
    }
}

@MainActor
private final class RealtimePhone: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    @Published private(set) var systemStartupFailed = false
    @Published private(set) var microphoneDenied = false
    @Published private(set) var usingAppAudio=false
    @Published private(set) var speaking = false
    // Values are quantized RMS from the live capture or rendered player bus.
    // Nil means unavailable; never invent a meter from text/packet arrival.
    @Published private(set) var inputBin: Int?
    @Published private(set) var outputBin: Int?
    private var visualMeterEnabled=false
    private var nextInputMeter = ContinuousClock.now
    private var outputTap = false
    private var meterTask: Task<Void,Never>?
    private var meterSink: AsyncStream<Int>.Continuation?
    nonisolated static func meterBin(sum:Double,count:Int) -> Int {
        guard count>0,sum.isFinite,sum>=0 else { return 0 }
        return Int((16*min(1,sqrt(sum/Double(count))*4)).rounded())
    }
    nonisolated private static func renderedBin(_ buffer:AVAudioPCMBuffer) -> Int {
        guard let samples=buffer.floatChannelData?[0], buffer.frameLength>0 else { return 0 }
        var sum=0.0,count=0
        for i in stride(from:0,to:Int(buffer.frameLength),by:4) {
            let value=Double(samples[i]);sum+=value*value;count+=1
        }
        return meterBin(sum:sum,count:count)
    }
    private func meterInput(_ packet:Data) {
        guard ContinuousClock.now >= nextInputMeter else { return }
        nextInputMeter=ContinuousClock.now.advanced(by:.milliseconds(80))
        let bin=packet.withUnsafeBytes { (raw:UnsafeRawBufferPointer) -> Int in
            let n=raw.count/2
            var sum=0.0,count=0
            for i in stride(from:0,to:n,by:4) {
                let v=Double(Int16(littleEndian:raw.loadUnaligned(fromByteOffset:i*2,as:Int16.self)))/32768
                sum+=v*v;count+=1
            }
            return Self.meterBin(sum:sum,count:count)
        }
        if inputBin != bin {inputBin=bin}
    }
    nonisolated private static func installRenderedMeter(_ player:AVAudioPlayerNode,_ sink:AsyncStream<Int>.Continuation) {
        player.installTap(onBus:0,bufferSize:1024,format:nil) { buffer,_ in
            sink.yield(RealtimePhone.renderedBin(buffer))
        }
    }
    private func startOutputMeter(_ player:AVAudioPlayerNode) {
        let format=player.outputFormat(forBus:0)
        guard !outputTap,engine?.isRunning==true,format.sampleRate.isFinite,format.sampleRate>0,format.channelCount>0 else {return}
        let generation=epoch
        let (stream,sink)=AsyncStream<Int>.makeStream(bufferingPolicy:.bufferingNewest(1))
        meterSink=sink
        Self.installRenderedMeter(player,sink)
        outputTap=true
        meterTask=Task { [weak self] in
            for await bin in stream {
                guard !Task.isCancelled,let self,self.epoch==generation else {return}
                if self.speaking && self.queued>0 && self.outputBin != bin {self.outputBin=bin}
                try? await Task.sleep(for:.milliseconds(65))
            }
        }
    }
    @Published private(set) var message = ""
    @Published private(set) var muted = false
    @Published private(set) var probe = DuplexProbe.checking
    @Published private(set) var captions = DuplexDisplay()
    @Published private(set) var connectedAt: Date?
    @Published private(set) var captionsSupported = false
    @Published private(set) var routeSpeaker=true
    private var greetingSupported=false
    private var flowV2=false
    struct VoiceChoice:Decodable,Identifiable {let id:String;let name:String}
    struct VoiceModelChoice:Decodable,Identifiable {let id:String;let name:String;let voices:[VoiceChoice]}
    private struct VoiceList:Decodable {let configured:Bool;let voices:[VoiceChoice];let models:[VoiceModelChoice]?}
    @Published private(set) var modelChoices=[VoiceModelChoice]()
    @Published private(set) var nextModel:String?
    @Published private(set) var callModel:String?
    private var requestedModel:String?
    private struct RouteReceipt:Decodable {struct Route:Decodable {let provider:String;let model:String;let voice:String};let voice_route:Route}
    private var acceptedRoute:RouteReceipt.Route?
    @Published private(set) var verifiedAudio=false
    func chooseModel(_ id:String) {
        guard let model=modelChoices.first(where:{$0.id==id}) else {return}
        nextModel=id;voiceChoices=model.voices
        if let nextVoice,!voiceChoices.contains(where:{$0.id==nextVoice}) {self.nextVoice=nil}
    }
    @Published private(set) var voiceChoices=[VoiceChoice]()
    @Published var nextVoice:String?
    @Published private(set) var callVoice:String?
    private var actualRequestedVoice:String?
    private var pendingProbe: UUID?
    private var checkingSocket: URLSessionWebSocketTask?
    private var token: UUID?

    func check(_ client: APIClient) async {
        guard !busy else { return }
        cancelCheck()
        // A failed or stale probe must not leave an old provider catalogue usable.
        probe = .checking; voiceChoices=[]; nextVoice=nil; modelChoices=[]; nextModel=nil
        systemStartupFailed=false;message=""
        guard let cookie = client.cookie, !cookie.isEmpty, let csrf = client.csrf, !csrf.isEmpty,
              let url = DuplexProbe.address(client.baseURL,probe:true) else { probe = .authentication; return }
        let id = UUID()
        pendingProbe = id
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let probeSession = URLSession(configuration:configuration,delegate:NoVoiceRedirect(),delegateQueue:nil)
        var request = URLRequest(url:url,timeoutInterval:7)
        request.setValue(cookie,forHTTPHeaderField:"Cookie")
        request.setValue("probe."+csrf,forHTTPHeaderField:"X-Nexus-CSRF")
        request.setValue("1",forHTTPHeaderField:"X-Nexus-Duplex-Probe")
        request.setValue("1",forHTTPHeaderField:"X-Nexus-Voice-List")
        let probeTask = probeSession.webSocketTask(with:request)
        probeTask.maximumMessageSize = 8192
        checkingSocket = probeTask
        let timeout = Task {
            try? await Task.sleep(for:.seconds(8))
            if !Task.isCancelled && self.pendingProbe == id { self.cancelCheck(); self.probe = .unavailable }
        }
        defer {
            timeout.cancel()
            probeSession.invalidateAndCancel()
            if pendingProbe == id { cancelCheck() }
        }
        probeTask.resume()
        do {
            let event = try await probeTask.receive()
            guard pendingProbe == id, !Task.isCancelled else { return }
            switch event {
            case .string("configured"):
                probe = .unavailable;voiceChoices=[];nextVoice=nil;modelChoices=[];nextModel=nil
                message="服务器只报告已配置，尚未提供实际 Seeduplex 3.0 模型与音色目录。"
            case .string("disabled"): probe = .disabled; voiceChoices=[];modelChoices=[];nextModel=nil
            case .string(let json) where json.hasPrefix("{"):
                let value=try JSONDecoder().decode(VoiceList.self,from:Data(json.utf8))
                guard value.configured else {probe = .disabled;return}
                modelChoices=(value.models ?? []).filter{$0.id=="1.2.6.1" && !$0.voices.isEmpty}
                guard let id=modelChoices.first?.id else {
                    nextModel=nil;voiceChoices=[];nextVoice=nil;probe = .unavailable
                    message="服务器未报告 Seeduplex 3.0（1.2.6.1）与授权音色。";return
                }
                chooseModel(id)
                probe = .available;message=""
                if let nextVoice,!voiceChoices.contains(where:{$0.id==nextVoice}) {self.nextVoice=nil}
            default: probe = .unavailable
            }
        } catch {
            guard pendingProbe == id, !Task.isCancelled else { return }
            probe = DuplexProbe.failure((error as NSError).code,http:(probeTask.response as? HTTPURLResponse)?.statusCode)
        }
    }
    func cancelCheck() {
        pendingProbe = nil
        checkingSocket?.cancel(with:.goingAway,reason:nil)
        checkingSocket = nil
    }
    private var systemCall:NexusSystemCall?
    /// A successful probe, pending CallKit transaction or app-only retry must
    /// never retain background microphone access. Only an accepted system
    /// call with the live, authorized capture and transport can continue.
    var canContinueSystemInBackground: Bool {
        guard busy,ready,!usingAppAudio,systemCall != nil,acceptedRoute != nil,
              engine?.isRunning==true,socket != nil,reader != nil,writer != nil,
              let token,NexusAudioLease.owns(token) else {return false}
        return true
    }
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var installed = false
    private var packets: AsyncStream<Data>.Continuation?
    private var reader: Task<Void,Never>?
    private var writer: Task<Void,Never>?
    private var timer: Task<Void,Never>?
    private var epoch = UUID()
    private var queued = 0
    private var blocked = false
    private var mutedThrough = ContinuousClock.now
    private var lastPacket = ContinuousClock.now
    private var lastCapture = ContinuousClock.now

    func start(_ client: APIClient,visualMeter:Bool=false,useSystemCall:Bool=true) {
        guard !busy,probe == .available,nextModel=="1.2.6.1",
              let selected=nextVoice.flatMap({id in voiceChoices.first(where:{$0.id==id})}) ?? voiceChoices.first else {return}
        // App path is an explicit retry after a CallKit error. It may never
        // take audio while the outgoing system transaction is still pending.
        if !useSystemCall {
            guard systemStartupFailed else {return}
            guard NexusSystemCall.appAudioAvailable else {message="系统通话仍在释放，稍后再试。";return}
        }
        guard let cookie = client.cookie, !cookie.isEmpty, let csrf = client.csrf, !csrf.isEmpty,
              let url = DuplexProbe.address(client.baseURL,probe:false) else {
            message = "请先登录，并使用 HTTPS 服务器。"; return
        }
        let id = UUID()
        guard NexusAudioLease.claim(id) else { message = "请先结束其他录音或通话"; return }
        systemStartupFailed=false;microphoneDenied=false;usingAppAudio = !useSystemCall
        visualMeterEnabled=visualMeter;requestedModel=nextModel;actualRequestedVoice=selected.id;token = id; busy = true
        message = useSystemCall ? "正在启动系统通话":"正在启动 App 内豆包全双工"
        if !useSystemCall {
            // Explicit second choice only. Real Seeduplex, not system synthesis.
            connect(id:id,url:url,cookie:cookie,csrf:csrf)
            return
        }
        systemCall=NexusSystemCall(id:id,title:"豆包独立实时语音",
            onActivation:{[weak self] in self?.connect(id:id,url:url,cookie:cookie,csrf:csrf)},
            onDeactivate:{[weak self] in self?.stop("系统音频中断")},
            onEnd:{[weak self] in self?.stop("系统挂断")},
            onMute:{[weak self] muted in
                guard let self,self.token==id else{return false}
                self.applyMute(muted);return true
            },
            onFailure:{[weak self] failure in
                guard let self,self.token==id else{return}
                self.stop(failure.display)
                self.systemStartupFailed=failure.allowsAppAudio
                self.microphoneDenied=failure.stage=="麦克风权限"
            })
        systemCall?.begin()
    }
    private func connect(id:UUID,url:URL,cookie:String,csrf:String) {
        guard token==id,reader==nil else{return}
        message="等待麦克风授权"
        reader = Task { [weak self] in
            let granted = await AVAudioApplication.requestRecordPermission()
            guard let self, self.token == id else { return }
            guard granted else { self.stop("请在系统设置中允许麦克风"); self.microphoneDenied=true; return }
            self.message = "正在连接豆包"
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            var request = URLRequest(url:url,timeoutInterval:12)
            request.setValue(cookie,forHTTPHeaderField:"Cookie")
            request.setValue(csrf,forHTTPHeaderField:"X-Nexus-CSRF")
            request.setValue("1",forHTTPHeaderField:"X-Nexus-Captions")
            request.setValue("2",forHTTPHeaderField:"X-Nexus-Voice-Flow")
            request.setValue("1",forHTTPHeaderField:"X-Nexus-Greeting")
            request.setValue("1",forHTTPHeaderField:"X-Nexus-Voice-Route")
            if let model=self.requestedModel {request.setValue(model,forHTTPHeaderField:"X-Nexus-Voice-Model")}
            if let voice=self.actualRequestedVoice {request.setValue(voice,forHTTPHeaderField:"X-Nexus-Voice")}
            let session = URLSession(configuration:configuration,delegate:NoVoiceRedirect(),delegateQueue:nil)
            let task = session.webSocketTask(with:request)
            task.maximumMessageSize = 196608
            self.session = session; self.socket = task; task.resume()
            self.lastPacket = .now
            self.timer = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.seconds(1))
                    guard let self, self.token == id else { return }
                    if self.ready && (self.engine?.isRunning != true || self.lastCapture.duration(to:.now) > .seconds(5)) {
                        self.stop("麦克风采集已中断，请重新拨打。"); return
                    }
                    if self.lastPacket.duration(to:.now) > .seconds(16) {
                        self.stop("连接超时，通话已结束"); return
                    }
                }
            }
            do {
                while self.token == id {
                    let event = try await task.receive()
                    guard self.token == id else { return }
                    self.lastPacket = .now
                    switch event {
                    case .string("flow-v2") where !self.ready: self.flowV2=true
                    case .string("greeting-v1") where !self.ready: self.greetingSupported=true
                    case .string(let payload) where !self.ready && payload.hasPrefix("{"):
                        guard let route=try? JSONDecoder().decode(RouteReceipt.self,from:Data(payload.utf8)).voice_route,
                              route.provider=="doubao",route.model==(self.requestedModel ?? self.modelChoices.first?.id),
                              route.voice==(self.actualRequestedVoice ?? self.voiceChoices.first?.id) else {
                            self.stop("服务器语音路由与所选模型、音色不匹配。");return
                        }
                        self.acceptedRoute=route
                    case .string("ready") where !self.ready:
                        guard self.acceptedRoute != nil else {self.stop("服务器未确认实际语音模型与音色，请更新服务器。");return}
                        do { try self.capture(id,task) }
                        catch { self.stop(NexusCallStartupFailure("实时音频引擎",error:error).display); return }
                    case .string("voice_unavailable"): self.stop("此音色未获当前服务授权，请重新选择。"); return
                    case .string("disabled"): self.probe = .disabled; self.stop("服务器尚未启用豆包全双工"); return
                    case .string("busy"): self.stop("已有通话，请稍后再试"); return
                    case .string("limit"): self.stop("已到单次通话时限"); return
                    case .string("failure"): self.stop("豆包连接失败，请检查服务授权或网络"); return
                    case .string("cut"): self.captions.interrupt(); self.flush(); if self.flowV2 {self.blocked=true}
                    case .string("audio-start") where self.flowV2 && self.ready: self.blocked=false
                    case .string("captions-v1") where self.ready: self.captionsSupported = true
                    case .string(let payload) where self.ready && payload.hasPrefix("{"):
                        var next = self.captions
                        next.apply(payload,blocked:self.blocked)
                        if self.captions != next { self.captions = next }
                    case .string("ack"): if !self.flowV2 {self.blocked = false}
                    case .string("ping"): break
                    case .data(let pcm) where self.ready:
                        if !self.blocked { try self.play(pcm) }
                    default: throw URLError(.cannotParseResponse)
                    }
                }
            } catch {
                if self.token == id { self.stop(self.ready ? "连接中断，已停止录音" : "连接失败，请检查登录、网络与服务器版本") }
            }
        }
    }

    private func capture(_ id: UUID, _ task: URLSessionWebSocketTask) throws {
        let session = AVAudioSession.sharedInstance()
        guard NexusAudioLease.owns(id) else {throw URLError(.cancelled)}
        if !NexusAudioLease.isSystemManaged(id) {
            try session.setCategory(.playAndRecord,mode:.voiceChat,options:[.allowBluetooth])
        }
        // A preference rather than a hard requirement: actual route may
        // negotiate another duration (Bluetooth especially).
        try? session.setPreferredIOBufferDuration(0.02)
        if !NexusAudioLease.isSystemManaged(id) {try session.setActive(true)}
        guard session.isInputAvailable,session.sampleRate.isFinite,session.sampleRate>0,session.inputNumberOfChannels>0 else {throw URLError(.cannotDecodeContentData)}
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let hardwareFormat=input.inputFormat(forBus:0)
        guard hardwareFormat.sampleRate.isFinite,hardwareFormat.sampleRate>0,hardwareFormat.channelCount>0 else {throw URLError(.cannotDecodeContentData)}
        try input.setVoiceProcessingEnabled(true)
        let player = AVAudioPlayerNode()
        self.player = player
        engine.attach(player)
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate:24000,channels:1) else { throw URLError(.cannotDecodeContentData) }
        engine.connect(player,to:engine.mainMixerNode,format:fmt)
        let (stream, sink) = AsyncStream<Data>.makeStream(bufferingPolicy:.bufferingNewest(4))
        packets = sink
        let format = input.outputFormat(forBus:0)
        guard let processor = VoicePacketizer(format,sink) else { throw URLError(.cannotDecodeContentData) }
        processor.install(on:input,format:format)
        installed = true
        engine.prepare()
        try engine.start()
        lastCapture = .now
        ready = true; message = ""; connectedAt = Date()
        if let connectedAt {systemCall?.connected(at:connectedAt)}
        callModel=acceptedRoute?.model
        callVoice=acceptedRoute?.voice
        routeSpeaker=session.currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
        writer = Task { [weak self] in
            // The negotiated server capability may request a first utterance.
            // Send before the first PCM frame; the server allows one per session.
            do {
                guard let self,self.token==id,!Task.isCancelled,engine.isRunning,NexusAudioLease.owns(id) else {return}
                if self.greetingSupported {try await task.send(.string("greet"))}
            } catch {if let self,self.token==id {self.stop("语音连接中断")};return}
            var next = ContinuousClock.now
            let silence = Data(count:640)
            for await frame in stream {
                if next > .now { try? await Task.sleep(until:next,clock:.continuous) }
                guard let self, self.token == id, !Task.isCancelled else { return }
                if !engine.isRunning || !NexusAudioLease.owns(id) { self.stop("音频已中断"); return }
                self.lastCapture = .now
                let data = self.muted || self.mutedThrough > .now ? silence : frame
                if self.visualMeterEnabled && !self.muted {self.meterInput(data)}
                // Never burst stale audio to catch up. At most 80 ms queued; newest wins.
                next = ContinuousClock.now.advanced(by:.milliseconds(20))
                do { try await task.send(.data(data)) }
                catch { if self.token == id { self.stop("上传中断，已停止录音") }; return }
            }
            if let self, self.token == id { self.stop("麦克风已停止") }
        }
    }
    func toggleSpeaker() {
        guard ready else {return}
        interrupt()
        do {
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(routeSpeaker ? .none:.speaker)
            updateRoute()
        } catch {stop("音频设备不可用，通话已结束")}
    }
    func updateRoute() {
        routeSpeaker=AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
    }
    func toggleMute() {
        if let systemCall {systemCall.requestMute(!muted){[weak self] in self?.message="系统静音切换失败"}}
        else {applyMute(!muted)}
    }
    private func applyMute(_ value:Bool) {
        muted=value
        inputBin=nil
        if !muted { mutedThrough = ContinuousClock.now.advanced(by:.milliseconds(350)) }
    }
    func interrupt() {
        guard ready, !blocked, let socket, let id = token else { return }
        blocked = true; captions.interrupt(); flush()
        Task {
            do { try await socket.send(.string("cancel")) }
            catch { if self.token == id { self.stop("连接中断") } }
        }
    }
    private func play(_ data: Data) throws {
        let n = data.count/2
        guard let player, n > 0, n*2 == data.count, queued+n <= 24000*12,
              let buf = AVAudioPCMBuffer(pcmFormat:player.outputFormat(forBus:0),frameCapacity:AVAudioFrameCount(n)),
              let out = buf.floatChannelData?[0] else { throw URLError(.cannotDecodeContentData) }
        buf.frameLength = AVAudioFrameCount(n)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<n { out[i] = Float(raw.loadUnaligned(fromByteOffset:i*2,as:Int16.self))/32768 }
        }
        let generation = epoch
        queued += n
        if visualMeterEnabled {startOutputMeter(player)}
        player.scheduleBuffer(buf,completionCallbackType:.dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, generation == self.epoch else { return }
                self.queued -= n
                self.verifiedAudio = true
                if self.queued == 0 { self.speaking = false; self.outputBin=nil }
            }
        }
        if !player.isPlaying { player.play() }
        if !speaking { speaking = true }
    }
    private func flush() {
        epoch = UUID(); queued = 0; speaking = false; outputBin=nil
        if outputTap {player?.removeTap(onBus:0);outputTap=false}
        meterSink?.finish();meterSink=nil;meterTask?.cancel();meterTask=nil
        player?.stop()
    }
    func stop(_ reason:String = "") {
        guard let id = token else { return }
        token = nil
        reader?.cancel(); writer?.cancel(); timer?.cancel()
        reader = nil; writer = nil; timer = nil
        packets?.finish(); packets = nil
        if installed { engine?.inputNode.removeTap(onBus:0); installed = false }
        flush(); engine?.stop(); engine = nil; player = nil
        socket?.cancel(with:.goingAway,reason:nil); socket = nil
        session?.invalidateAndCancel(); session = nil
        systemCall?.end();systemCall=nil
        NexusAudioLease.release(id)
        connectedAt = nil; captions = DuplexDisplay(); captionsSupported = false;usingAppAudio=false
        visualMeterEnabled=false;greetingSupported=false;inputBin=nil;flowV2=false;busy = false;callVoice=nil;callModel=nil;requestedModel=nil;actualRequestedVoice=nil;acceptedRoute=nil;verifiedAudio=false; ready = false; muted = false; blocked = false; message = reason
    }
}

struct NexusRealtimeVoice: View {
    @ObservedObject var model: AppModel
    @StateObject private var phone = RealtimePhone()
    @StateObject private var agentHandoff:VoiceAgentHandoff
    @ObservedObject private var privacy=NexusChatPrivacy.shared
    @State private var showAgentHandoff=false
    @AppStorage("nexus.duplex.voice.choice") private var preferredVoice=""
    let classicCall:(()->Void)?
    let origin:String?
    init(model:AppModel,classicCall:(()->Void)?=nil) {
        self.model=model;self.classicCall=classicCall;origin=model.dotSessionId
        _agentHandoff=StateObject(wrappedValue:VoiceAgentHandoff(model:model,target:model.dotSessionId))
    }
    private var permitted:Bool {
        model.authenticated && !model.locked &&
        (classicCall == nil || (model.dotSessionId==origin && model.chatPrivacyPermits("hermes",origin)))
    }
    // This independent voice cover still belongs to ChatShell. Application
    // auto-lock removes it by design; it must not retain protected audio.
    private var allowsBackgroundContinuation:Bool {
        permitted && !model.biometricEnabled
        && !(classicCall != nil && model.chatPrivacyProtected("hermes",origin))
        && phone.canContinueSystemInBackground
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var showCaptions = false
    @State private var checkID = UUID()
    @AppStorage("dot.face") private var face=Data()
    @State private var fluidHue=0
    private func close() { agentHandoff.closeDraft();phone.cancelCheck(); phone.stop(); dismiss() }
    private var connection: some View {
        HStack(spacing:8) {
            if phone.probe == .checking {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName:phone.probe == .available ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(phone.probe == .available ? Color.green : Color.orange)
            }
            Text(phone.probe == .available && !phone.ready ? "服务器配置存在，尚未接通本次通话" : phone.probe.title).font(.subheadline)
            if phone.probe != .checking {
                Button { checkID = UUID() } label: {
                    Image(systemName:"arrow.clockwise").frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel("重新检查语音服务")
            }
        }.padding(.leading,12).padding(.trailing,4).frame(minHeight:44).background(.thinMaterial,in:Capsule())
    }
    private var subtitles:some View {
        VStack(alignment:.leading,spacing:8) {
            if !phone.captions.user.isEmpty {
                Text("你  " + String(phone.captions.user.suffix(60))).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.head)
            }
            if !phone.captions.assistant.isEmpty {
                Text(String(phone.captions.assistant.suffix(140))).font(.body).lineLimit(4).truncationMode(.head)
            }
            if phone.captions.user.isEmpty && phone.captions.assistant.isEmpty {
                Text(phone.captionsSupported ? "等待实时字幕" : "等待服务器提供字幕").font(.subheadline).foregroundStyle(.secondary)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
            .background(.thinMaterial,in:RoundedRectangle(cornerRadius:22)).privacySensitive()
    }
    var body: some View {
        VStack(spacing:14) {
            HStack {
                Text("实时语音").font(.headline)
                Spacer()
                Menu {
                    if phone.ready {
                        Button("校对文字并交给后台") {showAgentHandoff=true}
                    }
                    if phone.ready,let id=phone.callModel {Text("本次声学模型："+(phone.modelChoices.first(where:{$0.id==id})?.name ?? id)+(phone.verifiedAudio ? " · 已播放":" · 等待音频"))}
                    Menu("实时语音模型") {
                        ForEach(phone.modelChoices) { choice in
                            Button { phone.chooseModel(choice.id) } label: {Label(choice.name,systemImage:phone.nextModel==choice.id ? "checkmark":"waveform")}
                        }
                        if phone.modelChoices.isEmpty {Text("服务器未公布可选实时模型")}
                    }.disabled(phone.busy)
                    if phone.ready {Text("本次音色："+(phone.callVoice.map{id in phone.voiceChoices.first(where:{$0.id==id})?.name ?? id} ?? "服务器默认"))}
                    Text("所选音色将在下一次实时连接生效，不会自动重连。")
                    ForEach(phone.voiceChoices) {voice in
                        Button {phone.nextVoice=voice.id;preferredVoice=voice.id} label: {Label(voice.name,systemImage:(phone.nextVoice ?? phone.callVoice ?? phone.voiceChoices.first?.id)==voice.id ? "checkmark":"waveform")}
                    }
                    if phone.voiceChoices.isEmpty {Text("服务器未提供其他已授权音色")}
                } label: {
                    Image(systemName:"ellipsis").frame(width:44,height:44).nexusControlGlass(radius:22)
                }.accessibilityLabel("通话选项与后台任务")
                if phone.ready {
                    Button { showCaptions.toggle() } label: {
                        Image(systemName:showCaptions ? "captions.bubble.fill" : "captions.bubble")
                            .frame(width:44,height:44).nexusControlGlass(radius:22)
                    }.accessibilityLabel(showCaptions ? "隐藏字幕" : "显示字幕")
                }
                Button(action:close) { Image(systemName:"xmark").frame(width:44,height:44).nexusControlGlass(radius:22) }.accessibilityLabel("关闭通话")
            }
            Spacer()
            NexusPhoneFlowOrb(tint:Persona.palette[fluidHue],level:phone.speaking ? Double(phone.outputBin ?? 0)/16:(phone.muted ? 0:Double(phone.inputBin ?? 0)/16),active:phone.ready)
                .frame(width:190,height:190)
            Text(phone.ready ? (phone.muted ? "麦克风已静音" : phone.speaking ? "正在回答，随时插话" : "正在听") : "豆包 · 独立实时语音")
                .font(.subheadline).foregroundStyle(.secondary)
            if let start = phone.connectedAt {
                Text(start,style:.timer).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,alignment:.center).multilineTextAlignment(.center)
                if showCaptions { subtitles }
            } else if !phone.busy { connection }
            if !phone.message.isEmpty { Text(phone.message).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            if phone.ready,!agentHandoff.status.isEmpty {
                Button(agentHandoff.status){showAgentHandoff=true}.font(.footnote).foregroundStyle(.secondary).frame(minHeight:44)
            }
            Spacer()
            if phone.ready {
                if phone.usingAppAudio {
                    Label("App 内豆包全双工（仅前台）",systemImage:"waveform")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label(allowsBackgroundContinuation ? "系统通话 · 可在后台继续":"系统通话 · 离开前台将挂断",systemImage:"phone.fill")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if phone.speaking {
                    Button(action:phone.interrupt) {Label("停止回复",systemImage:"stop.fill").font(.subheadline).frame(minHeight:44)}
                        .buttonStyle(NexusPressStyle())
                }
                HStack(spacing:36) {
                    Button(action:phone.toggleMute) {
                        Image(systemName:phone.muted ? "mic.slash.fill" : "mic.fill").frame(width:58,height:58).nexusControlGlass(radius:29)
                    }.accessibilityLabel(phone.muted ? "取消静音" : "静音")
                    Button { agentHandoff.closeDraft();phone.stop("通话已结束") } label: {
                        Image(systemName:"phone.down.fill").foregroundStyle(.white).frame(width:68,height:68).background(Color.red,in:Circle())
                    }.accessibilityLabel("挂断")
                    Button(action:phone.toggleSpeaker) {
                        Image(systemName:phone.routeSpeaker ? "speaker.wave.2.fill" : "speaker")
                            .frame(width:58,height:58).nexusControlGlass(radius:29)
                    }.accessibilityLabel("扬声器").accessibilityValue(phone.routeSpeaker ? "开启":"关闭")
                }.font(.title2)
            } else if phone.busy {
                Button("取消连接") { phone.stop("已取消") }.buttonStyle(.bordered)
            } else {
                Text("开始后，麦克风音频将经你的服务器发送给豆包，可能按量计费。不会附带当前聊天、记忆或工具。字幕仅在通话期间显示。系统通话接通后可切换应用或锁屏继续收音；受保护会话或开启应用锁时离开前台即挂断。App 内备用语音仅前台使用。每次最长 10 分钟。")
                    .foregroundStyle(.secondary).font(.subheadline).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                Button {
                    if phase == .active && permitted && model.liveCall == nil { phone.start(model.client,visualMeter:true) }
                } label: {
                    Label("同意并开始实时通话",systemImage:"phone.fill").font(.headline).frame(maxWidth:340).padding(.vertical,9)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .disabled(phone.probe != .available || !permitted || model.liveCall != nil)
                    .accessibilityIdentifier("duplex.start")
                if phone.microphoneDenied, let settings=URL(string:UIApplication.openSettingsURLString) {
                    Button("打开系统设置，允许麦克风") { openURL(settings) }.buttonStyle(.bordered)
                }
                if phone.systemStartupFailed && phone.probe == .available {
                    Button("继续 App 内豆包全双工（非系统通话）") {
                        if phase == .active && permitted && model.liveCall == nil {phone.start(model.client,visualMeter:true,useSystemCall:false)}
                    }.buttonStyle(.bordered).accessibilityIdentifier("duplex.inapp")
                }
                if let classicCall {
                    Button {
                        guard permitted,model.liveCall==nil else {return}
                        phone.cancelCheck();agentHandoff.closeDraft();classicCall()
                    } label: {
                        Text("使用传统语音（识别 → 模型 → 合成）").font(.footnote).frame(minHeight:44)
                    }.accessibilityIdentifier("duplex.classic")
                }
            }
        }
        .onChange(of:face,initial:true){_,data in fluidHue=Persona.read(data).hue}
        .padding(24)
        .background { Color.chatPaper.ignoresSafeArea() }
        .tint(Color.nexusTextPrimary)
        .task(id:checkID) {
            if permitted { await phone.check(model.client);if phone.voiceChoices.contains(where:{$0.id==preferredVoice}) {phone.nextVoice=preferredVoice} }
        }
        .sheet(isPresented:$showAgentHandoff){
            VoiceAgentHandoffPanel(handoff:agentHandoff,offerLast:phone.captions.user.isEmpty ? nil:{_ = agentHandoff.propose(phone.captions.user)})
        }
        .onChange(of:phone.captions.finalUserTurn){_,turn in
            // A provider-final transcript may suggest a draft, never execute it.
            guard phase == .active,turn>=0,phone.ready,agentHandoff.permitted else {return}
            if let text=VoiceTaskIntent.draft(phone.captions.finalUserText) {_=agentHandoff.propose(text)}
        }
        .onChange(of:permitted){_,allowed in if !allowed {close()}}
        .onChange(of:phone.ready){_,ready in
            if ready && phase == .active {agentHandoff.reopenDraft()}
            else {agentHandoff.closeDraft();showAgentHandoff=false}
        }
        .onDisappear { agentHandoff.closeDraft();phone.cancelCheck(); phone.stop() }
        .onChange(of:phase) { _,value in
            if value == .background {
                agentHandoff.closeDraft();showAgentHandoff=false;showCaptions=false
                if !allowsBackgroundContinuation {close()}
            } else if value == .active,phone.ready,permitted {
                agentHandoff.reopenDraft()
            }
        }
        .onChange(of:allowsBackgroundContinuation) { _,allowed in
            if phase == .background && !allowed {close()}
        }
        .onChange(of:model.locked) { _,value in if value { close() } }
        .onChange(of:model.authenticated) { _,value in if !value { close() } }
        .onChange(of:model.serverURL) { _,_ in close() }
        .onChange(of:model.cookie) { _,_ in close() }
        .onReceive(NexusAudioDisruption.events) { reason in
            switch reason {
            case .interrupted: phone.stop("音频中断，通话已结束")
            case .deviceLost: phone.stop("播放设备已断开")
            case .servicesLost, .servicesReset: phone.stop("系统音频服务已重置，请重新拨打。")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)) { _ in phone.updateRoute() }
    }
}
#endif
