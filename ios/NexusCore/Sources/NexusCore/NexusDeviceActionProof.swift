import Foundation

/// Mutations use a stronger contract than read-API HTTP success. Older
/// servers may already have run an operation even without returning proof;
/// never automatically replay an indeterminate operation.
struct NexusDeviceActionProof: Decodable {
    let ok: Bool?
    let operation_id: String?
    let audit_complete: Bool?
    let need_confirm: Bool?

    private var checkedID: String? {
        guard let id = operation_id, id.utf8.count == 32,
              id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return id
    }

    var outcome: ActionResult {
        if need_confirm == true { return .failure("服务端仍要求明确确认，未取得执行回执。") }
        guard ok == true else { return .failure("服务端未确认操作成功，请先核实状态。") }
        guard let id = checkedID else {
            return .failure("命令可能已执行，但未返回有效流水号。请先核实状态，不要重复执行。")
        }
        guard audit_complete == true else {
            return .failure("命令报告成功，但最终回执未完整保存。流水号：" + id + "。请先核实，不要重复执行。")
        }
        return .success("流水号：" + id)
    }
}

extension AppModel {
    @MainActor func submitObservedDeviceAction(path: String, payload: [String: Any]) async -> ActionResult {
        do {
            let proof = try await decode(NexusDeviceActionProof.self, path: path, method: "POST", payload: payload)
            return proof.outcome
        } catch let e as APIError {
            if e.isElevationRequired { return .failure("该操作须先解锁。", needsUnlock: true) }
            if e.statusCode == 401 { return .failure("登录已失效，请重新登录。") }
            return .failure("服务端未返回完整确认。请查看操作回执与设备状态，不要直接重试。")
        } catch {
            return .failure("连接或回执格式异常，无法确定执行结果。请先查看状态，不要直接重试。")
        }
    }
}
