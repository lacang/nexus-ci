#if os(iOS)
import SwiftUI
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
        guard format.sampleRate > 0, format.channelCount > 0,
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
        let n = AVAudioFrameCount(ceil(Double(buffer.frameLength)*16000/buffer.format.sampleRate)) + 64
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
    @Published private(set) var speaking = false
    @Published private(set) var message = ""
    @Published private(set) var muted = false
    private var token: UUID?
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

    func start(_ client: APIClient) {
        guard !busy else { return }
        guard let cookie = client.cookie, !cookie.isEmpty, let csrf = client.csrf, !csrf.isEmpty,
              var parts = URLComponents(url:client.url("api/voice/duplex"), resolvingAgainstBaseURL:false),
              parts.scheme?.lowercased() == "https", parts.host != nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            message = "请先登录，并使用 HTTPS 服务器。"; return
        }
        parts.scheme = "wss"
        guard let url = parts.url else { message = "服务器地址无效"; return }
        let id = UUID()
        guard NexusAudioLease.claim(id) else { message = "请先结束其他录音或通话"; return }
        token = id; busy = true; message = "等待麦克风授权"
        reader = Task { [weak self] in
            let granted = await AVAudioApplication.requestRecordPermission()
            guard let self, self.token == id else { return }
            guard granted else { self.stop("请在系统设置中允许麦克风"); return }
            self.message = "正在连接豆包"
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            var request = URLRequest(url:url,timeoutInterval:12)
            request.setValue(cookie,forHTTPHeaderField:"Cookie")
            request.setValue(csrf,forHTTPHeaderField:"X-Nexus-CSRF")
            let session = URLSession(configuration:configuration,delegate:NoVoiceRedirect(),delegateQueue:nil)
            let task = session.webSocketTask(with:request)
            task.maximumMessageSize = 196608
            self.session = session; self.socket = task; task.resume()
            self.lastPacket = .now
            self.timer = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.seconds(1))
                    guard let self, self.token == id else { return }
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
                    case .string("ready") where !self.ready:
                        do { try self.capture(id,task) }
                        catch { self.stop("音频设备不可用，请检查耳机和麦克风"); return }
                    case .string("disabled"): self.stop("服务器尚未启用豆包全双工"); return
                    case .string("busy"): self.stop("已有通话，请稍后再试"); return
                    case .string("limit"): self.stop("已到单次通话时限"); return
                    case .string("failure"): self.stop("豆包连接失败，请检查服务授权或网络"); return
                    case .string("cut"): self.flush()
                    case .string("ack"): self.blocked = false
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
        try session.setCategory(.playAndRecord,mode:.voiceChat,options:[.allowBluetooth,.defaultToSpeaker])
        try session.setActive(true)
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        let player = AVAudioPlayerNode()
        self.player = player
        engine.attach(player)
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate:24000,channels:1) else { throw URLError(.cannotDecodeContentData) }
        engine.connect(player,to:engine.mainMixerNode,format:fmt)
        let (stream, sink) = AsyncStream<Data>.makeStream(bufferingPolicy:.bufferingNewest(10))
        packets = sink
        let format = input.outputFormat(forBus:0)
        guard let processor = VoicePacketizer(format,sink) else { throw URLError(.cannotDecodeContentData) }
        processor.install(on:input,format:format)
        installed = true
        engine.prepare()
        try engine.start()
        ready = true; message = ""
        writer = Task { [weak self] in
            var next = ContinuousClock.now
            let silence = Data(count:640)
            for await frame in stream {
                if next > .now { try? await Task.sleep(until:next,clock:.continuous) }
                guard let self, self.token == id, !Task.isCancelled else { return }
                if !engine.isRunning || !NexusAudioLease.owns(id) { self.stop("音频已中断"); return }
                let data = self.muted || self.mutedThrough > .now ? silence : frame
                next = max(next.advanced(by:.milliseconds(20)), ContinuousClock.now.advanced(by:.milliseconds(10)))
                do { try await task.send(.data(data)) }
                catch { if self.token == id { self.stop("上传中断，已停止录音") }; return }
            }
            if let self, self.token == id { self.stop("麦克风已停止") }
        }
    }
    func toggleMute() {
        muted.toggle()
        if !muted { mutedThrough = ContinuousClock.now.advanced(by:.milliseconds(350)) }
    }
    func interrupt() {
        guard ready, !blocked, let socket, let id = token else { return }
        blocked = true; flush()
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
        player.scheduleBuffer(buf,completionCallbackType:.dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, generation == self.epoch else { return }
                self.queued -= n
                if self.queued == 0 { self.speaking = false }
            }
        }
        if !player.isPlaying { player.play() }
        if !speaking { speaking = true }
    }
    private func flush() {
        epoch = UUID(); queued = 0; speaking = false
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
        NexusAudioLease.release(id)
        busy = false; ready = false; muted = false; blocked = false; message = reason
    }
}

struct NexusRealtimeVoice: View {
    @ObservedObject var model: AppModel
    @StateObject private var phone = RealtimePhone()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private func close() { phone.stop(); dismiss() }
    var body: some View {
        VStack(spacing:22) {
            HStack {
                Text("豆包全双工").font(.headline)
                Spacer()
                Button(action:close) { Image(systemName:"xmark").frame(width:44,height:44).background(.thinMaterial,in:Circle()) }.accessibilityLabel("关闭通话")
            }
            Spacer()
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().stroke(.white.opacity(0.28),lineWidth:1)
                Image(systemName:phone.muted ? "mic.slash.fill" : "waveform")
                    .font(.system(size:52,weight:.medium,design:.rounded))
                    .symbolEffect(.variableColor.iterative,isActive:phone.speaking)
            }.frame(width:152,height:152)
            Text(phone.ready ? (phone.muted ? "麦克风已静音" : phone.speaking ? "正在回答，随时插话" : "正在听") : "独立语音通话")
                .font(.title2.bold())
            if !phone.message.isEmpty { Text(phone.message).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            Spacer()
            if phone.ready {
                HStack(spacing:36) {
                    Button(action:phone.toggleMute) {
                        Image(systemName:phone.muted ? "mic.slash.fill" : "mic.fill").frame(width:58,height:58).background(.regularMaterial,in:Circle())
                    }.accessibilityLabel(phone.muted ? "取消静音" : "静音")
                    Button { phone.stop("通话已结束") } label: {
                        Image(systemName:"phone.down.fill").foregroundStyle(.white).frame(width:68,height:68).background(Color.red,in:Circle())
                    }.accessibilityLabel("挂断")
                    Button(action:phone.interrupt) {
                        Image(systemName:"stop.fill").frame(width:58,height:58).background(.regularMaterial,in:Circle())
                    }.accessibilityLabel("打断回答").disabled(!phone.speaking)
                }.font(.title2)
            } else if phone.busy {
                Button("取消连接") { phone.stop("已取消") }.buttonStyle(.bordered)
            } else {
                Text("开始后，麦克风音频将经你的服务器发送给豆包，可能按量计费。不会附带当前聊天、记忆或工具。退到后台即挂断。")
                    .foregroundStyle(.secondary).font(.subheadline).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                Button {
                    if phase == .active && model.authenticated && !model.locked { phone.start(model.client) }
                } label: {
                    Label("同意并开始通话",systemImage:"phone.fill").font(.headline).frame(maxWidth:340).padding(.vertical,9)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            }
        }
        .padding(24)
        .background { NexusSharedBackdrop() }
        .onDisappear { phone.stop() }
        .onChange(of:phase) { _,value in if value == .background { close() } }
        .onChange(of:model.locked) { _,value in if value { close() } }
        .onChange(of:model.authenticated) { _,value in if !value { close() } }
        .onChange(of:model.serverURL) { _,_ in close() }
        .onChange(of:model.cookie) { _,_ in close() }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { _ in phone.stop("音频中断，通话已结束") }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)) { note in
            if let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               AVAudioSession.RouteChangeReason(rawValue:raw) == .oldDeviceUnavailable { phone.stop("播放设备已断开") }
        }
    }
}
#endif
