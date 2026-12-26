import SwiftUI
import AVFoundation

@MainActor final class VoiceQueue:ObservableObject {
    @Published var problem:String?
    private var queue = [String]()
    private var player:AVAudioPlayer?
    private var worker:Task<Void,Never>?
    private var epoch = UUID()
    private var paused = false
    var playing:Bool { worker != nil }
    var finished:(()->Void)?
    func append(_ text:String,client:APIClient) {
        var phrase = ""
        for char in text {
            phrase.append(char)
            if phrase.utf8.count >= 540 || (phrase.count >= 44 && "。？！\n".contains(char)) {
                queue.append(phrase); phrase = ""
            }
        }
        if !phrase.isEmpty { queue.append(phrase) }
        guard worker == nil else { return }
        let token = epoch
        problem = nil
        worker = Task {
            defer {
                if token == epoch { player = nil; worker = nil; finished?() }
            }
            do {
                while !queue.isEmpty {
                    try Task.checkCancellation()
                    while paused { try await Task.sleep(nanoseconds:80_000_000) }
                    try Task.checkCancellation()
                    guard token == epoch, !queue.isEmpty else { return }
                    let value = queue.removeFirst().trimmingCharacters(in:.whitespacesAndNewlines)
                    if value.isEmpty { continue }
                    let body = try JSONEncoder().encode(["text":value])
                    let (data,_) = try await client.raw("api/nexus/speech",method:"POST",body:body)
                    try Task.checkCancellation()
                    let audio = try AVAudioPlayer(data:data)
                    player = audio
                    while paused { try await Task.sleep(nanoseconds:80_000_000) }
                    try Task.checkCancellation()
                    guard token == epoch else { return }
                    guard audio.play() else { throw URLError(.cannotDecodeContentData) }
                    while audio.isPlaying || paused { try await Task.sleep(nanoseconds:45_000_000) }
                }
            } catch {
                if epoch == token { problem = "豆包朗读失败，请在设置里检查语音服务。"; queue = [] }
            }
        }
    }
    func pause(_ on:Bool) {
        paused = on
        if on { player?.pause() } else { player?.play() }
    }
    func stop() {
        epoch = UUID(); worker?.cancel(); worker = nil; queue = []
        player?.stop(); player = nil; paused = false; problem = nil
    }
}

struct VoicePreferences:View {
    @ObservedObject var model:AppModel
    @AppStorage("useDoubaoVoice") var enabled = false
    @State var note = ""
    @StateObject var voice = VoiceQueue()
    struct Config:Decodable { let configured:Bool; let speaker:String }
    var body:some View {
        Form {
            Section("回复朗读和通话") {
                Toggle("豆包语音合成 · 1.0 字符版",isOn:$enabled)
                Text("开启后只把待朗读的文字交给豆包合成，按字符计费。麦克风在本机识别，对话继续使用你选择的文字模型。关闭后使用系统朗读。").font(.footnote).foregroundStyle(.secondary)
                Text(note).font(.callout)
                if let problem = voice.problem { Text(problem).foregroundStyle(.red) }
                Button("试听豆包女声") {
                    voice.stop()
                    #if os(iOS)
                    try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.spokenAudio)
                    try? AVAudioSession.sharedInstance().setActive(true)
                    #endif
                    voice.append("你好，我是天枢。现在可以边听边聊了。",client:model.client)
                }
            }
        }.navigationTitle("语音与朗读").onDisappear { voice.stop() }
        .task {
            do {
                let config = try await model.client.decode(Config.self,path:"api/nexus/speech")
                note = config.configured ? "服务器已配置 · "+config.speaker : "服务端尚未配置豆包语音密钥"
            } catch { note = "无法读取语音配置，请核对服务端版本和连接。" }
        }
    }
}
