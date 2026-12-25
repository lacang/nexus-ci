import Foundation

extension AppModel {
    private func enc(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    /// 拉取 Dot 状态 / 简报 / 记忆 / 当前会话消息。记忆只在内存与界面展示，不打印、不落盘。
    public func fetchDot() async {
        await refreshDot()
    }

    public func refreshDot() async {
        guard authenticated, !locked else { return }
        dotRefreshing = true
        defer { dotRefreshing = false }
        var errors: [String] = []
        do {
            let s: DotStatus = try await client.decode(DotStatus.self, path: "api/dot/status")
            dotStatus = s
            if let e = s.error, !e.isEmpty { errors.append(e) }
            if let id = s.session_id, !id.isEmpty { dotSessionId = id }
            if dotMemory == nil { dotMemory = s.memory }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            errors.append(CoreL10n.format("Dot 状态：%@", String(describing: e.errorDescription ?? CoreL10n.string("读取失败"))))
        } catch {
            errors.append(CoreL10n.string("Dot 状态：读取失败"))
        }
        do {
            let b: DotBriefing = try await client.decode(DotBriefing.self, path: "api/dot/briefing")
            dotBriefing = b
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            errors.append(CoreL10n.format("Briefing：%@", String(describing: e.errorDescription ?? CoreL10n.string("读取失败"))))
        } catch {
            errors.append(CoreL10n.string("Briefing：读取失败"))
        }
        do {
            let m: DotMemory = try await client.decode(DotMemory.self, path: "api/dot/memory")
            dotMemory = m
        } catch {
            if dotMemory == nil { dotMemory = dotStatus?.memory }
        }
        #if NEXUS_HERMES_UI_LEGACY
        if let sid = dotSessionId, !sid.isEmpty {
            await loadDotMessages(sid)
        } else {
            dotMessages = []
        }
        #else
        // 非 legacy：Dot 只展示 /api/dot/* 的只读快照；会话内容属于对话 Tab 的
        // HermesWorkspaceModel（Gateway），不再请求旧 /api/agents/hermes/sessions。
        dotMessages = []
        #endif
        dotLoaded = true
        dotError = errors.isEmpty ? nil : errors.joined(separator: "；")
    }

    public func refreshDotBriefingOnly() async {
        guard authenticated, !locked else { return }
        if let b: DotBriefing = try? await client.decode(DotBriefing.self, path: "api/dot/briefing") {
            dotBriefing = b
        }
        if let s: DotStatus = try? await client.decode(DotStatus.self, path: "api/dot/status") {
            dotStatus = s
            if let id = s.session_id, !id.isEmpty { dotSessionId = id }
        }
    }

    #if NEXUS_HERMES_UI_LEGACY
    public func loadDotMessages(_ sid: String) async {
        guard !sid.isEmpty else { return }
        do {
            let r: MessagesResponse = try await client.decode(MessagesResponse.self, path: "api/agents/hermes/sessions/\(enc(sid))/messages")
            dotMessages = (r.messages ?? []).compactMap { row in
                guard let role = row.role else { return nil }
                let text = row.text ?? ""
                if text.isEmpty && role != "user" { return nil }
                return ChatMessage(role: role, text: text, ts: row.ts ?? 0)
            }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() } else { dotError = ErrorPresenter.humanMessage(e) }
        } catch {
            dotError = CoreL10n.string("消息读取失败，请检查网络后重试。")
        }
    }

    @discardableResult
    public func newDotSession(title: String? = nil) async -> String? {
        var payload: [String: Any] = [:]
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["title"] = title }
        do {
            let r: DotSessionResponse = try await decode(DotSessionResponse.self, path: "api/dot/sessions", method: "POST", payload: payload)
            guard let s = r.session, let sid = s.id, !sid.isEmpty else { return CoreL10n.string("服务端未返回 Dot 会话") }
            dotSessionId = sid
            dotMessages = []
            dotError = nil
            await refreshDot()
            return nil
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            dotError = msg
            return msg
        }
    }

    public func sendDot(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !dotStreaming else { return }
        if dotSessionId == nil || dotSessionId?.isEmpty == true {
            if let err = await newDotSession() { dotError = err; return }
        }
        guard let sid = dotSessionId, !sid.isEmpty else {
            dotError = CoreL10n.string("Dot 会话尚未就绪")
            return
        }
        dotMessages.append(ChatMessage(role: "user", text: trimmed))
        dotDraft = ""
        dotStreaming = true
        dotPendingText = ""
        dotPendingStatus = CoreL10n.string("正在连接 Hermes…")
        dotError = nil
        Haptics.impact()
        var finished = false
        var streamError: String?
        let body = jsonBody(["text": trimmed])
        do {
            try await streamSSE(path: "api/agents/hermes/sessions/\(enc(sid))/message", body: body) { ev in
                switch ev.type {
                case "delta":
                    dotPendingText += ev.text ?? ""
                case "status":
                    dotPendingStatus = ev.stage ?? ""
                case "tool":
                    dotPendingStatus = ev.phase == "started" ? CoreL10n.format("正在调用 %@", String(describing: ev.name ?? CoreL10n.string("工具"))) : CoreL10n.format("工具完成 · %@", String(describing: ev.name ?? ""))
                case "done":
                    finished = true
                    let final = dotPendingText.isEmpty ? (ev.text ?? ev.messageText ?? "") : dotPendingText
                    dotMessages.append(ChatMessage(role: "assistant", text: final.isEmpty ? CoreL10n.string("（本轮未产生文本）") : final, model: ev.messageModel))
                    dotPendingText = ""
                    dotPendingStatus = ""
                    dotStreaming = false
                case "error":
                    streamError = ev.messageText ?? ev.text ?? CoreL10n.string("运行失败")
                    dotPendingStatus = CoreL10n.format("错误：%@", String(describing: streamError ?? CoreL10n.string("运行失败")))
                default:
                    break
                }
            }
            if !finished && dotStreaming {
                if let err = streamError {
                    dotError = err
                    dotMessages.append(ChatMessage(role: "assistant", text: "⚠️ \(err)"))
                } else if !dotPendingText.isEmpty {
                    dotMessages.append(ChatMessage(role: "assistant", text: dotPendingText, interrupted: true))
                } else if !dotPendingStatus.isEmpty {
                    dotMessages.append(ChatMessage(role: "assistant", text: "⚠️ \(dotPendingStatus)"))
                }
            }
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            dotError = msg
            if !dotPendingText.isEmpty {
                dotMessages.append(ChatMessage(role: "assistant", text: dotPendingText, interrupted: true))
            }
            dotMessages.append(ChatMessage(role: "assistant", text: "⚠️ \(msg)"))
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
        }
        dotPendingText = ""
        dotPendingStatus = ""
        dotStreaming = false
        Haptics.success()
        if finished && streamError == nil {
            await loadDotMessages(sid)
            await refreshDotBriefingOnly()
        }
    }

    public func stopDot() async {
        guard let sid = dotSessionId, dotStreaming else { return }
        dotPendingStatus = CoreL10n.string("正在请求停止…")
        _ = try? await client.raw("api/agents/hermes/sessions/\(enc(sid))/stop", method: "POST", body: Data("{}".utf8))
    }
    #endif
}