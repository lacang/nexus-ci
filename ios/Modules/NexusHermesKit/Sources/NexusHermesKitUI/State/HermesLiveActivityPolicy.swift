import Foundation
import NexusHermesKit

/// 本地 Live Activity 的阶段映射；纯逻辑，可 Linux 单测。
public enum HermesLiveActivityPhaseMapper {
    /// 仅运行中的 turn 映射为本地化 key；idle/completed/interrupted/failed 返回 nil 以结束 Activity。
    public static func phaseKey(for turn: TurnState) -> String? {
        switch turn {
        case .submitting, .admitted, .streaming, .queued, .steerQueued:
            return "status.generation.generating"
        case .toolRunning:
            return "status.tools.running"
        case .waitingInput:
            return "status.generation.waitingForInput"
        case .stopping:
            return "chat.stop.stopping"
        case .idle, .stopped, .completed, .interrupted, .failed:
            return nil
        }
    }
}
