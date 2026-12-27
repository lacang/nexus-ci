import Foundation
#if os(iOS)
import UIKit

/// Low-cost main run-loop heartbeat. Measures scheduling delay, not network
/// latency or GPU FPS; only active, authenticated UI sessions are sampled.
/// Emits coarse metadata, never the view contents or interaction text.
@MainActor final class NexusUIResponsivenessMonitor: NSObject {
    static let shared = NexusUIResponsivenessMonitor()
    private var timer: Timer?
    private var last: TimeInterval?
    private var lastReport: TimeInterval = 0
    private var provider: (() -> APIClient?)?
    private let interval: TimeInterval = 0.25
    func start(client: @escaping () -> APIClient?) {
        provider = client
        guard timer == nil else { return }
        last = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: interval, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }
    func stop() {
        timer?.invalidate(); timer = nil; last = nil; provider = nil; lastReport = 0
    }
    @objc private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        guard UIApplication.shared.applicationState == .active else { last = now; return }
        defer { last = now }
        guard let last, let client = provider?() else { return }
        let gap = now - last - interval
        guard gap >= 0.5, now - lastReport >= 2 else { return }
        lastReport = now
        let duration = Int(min(gap * 1000, 86_400_000))
        Task {
            await NexusRemoteDiagnostics.shared.record(NexusDiagnosticEvent(
                feature: "ui", event: "stall", level: "warning", duration: duration), using: client)
        }
    }
}
#endif
