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
        guard authenticated, !locked, !dotRefreshing, !dotStreaming else { return }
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
            errors.append("Dot 状态：\(e.errorDescription ?? "读取失败")")
        } catch {
            errors.append("Dot 状态：读取失败")
        }
        if let sid = dotSessionId, !sid.isEmpty {
            await loadDotMessages(sid)
        } else {
            dotMessages = []
        }
        dotLoaded = true
        guard authenticated, !locked else { return }
        do {
            let b: DotBriefing = try await client.decode(DotBriefing.self, path: "api/dot/briefing")
            dotBriefing = b
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            errors.append("Briefing：\(e.errorDescription ?? "读取失败")")
        } catch {
            errors.append("Briefing：读取失败")
        }
        do {
            let m: DotMemory = try await client.decode(DotMemory.self, path: "api/dot/memory")
            dotMemory = m
        } catch {
            if dotMemory == nil { dotMemory = dotStatus?.memory }
        }
        dotError = errors.isEmpty ? nil : errors.joined(separator: "；")
    }

    public func refreshDotBriefingOnly() async {
        guard authenticated, !locked, !dotStreaming else { return }
        if let b: DotBriefing = try? await client.decode(DotBriefing.self, path: "api/dot/briefing") {
            dotBriefing = b
        }
        if let s: DotStatus = try? await client.decode(DotStatus.self, path: "api/dot/status") {
            dotStatus = s
            if let id = s.session_id, !id.isEmpty { dotSessionId = id }
        }
    }

    public func loadDotMessages(_ sid: String) async {
        guard !sid.isEmpty else { return }
        do {
            let r: MessagesResponse = try await client.decode(MessagesResponse.self, path: "api/agents/hermes/sessions/\(enc(sid))/messages")
            guard dotSessionId == sid, !dotStreaming else { return }
            dotMessages = (r.messages ?? []).compactMap { row in
                guard let role = row.role else { return nil }
                let text = row.text ?? ""
                if text.isEmpty && role != "user" { return nil }
                return ChatMessage(role: role, text: text, ts: row.ts ?? 0)
            }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
        } catch {}
    }

    @discardableResult
    public func newDotSession(title: String? = nil) async -> String? {
        var payload: [String: Any] = [:]
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["title"] = title }
        do {
            let r: DotSessionResponse = try await decode(DotSessionResponse.self, path: "api/dot/sessions", method: "POST", payload: payload)
            guard let s = r.session, let sid = s.id, !sid.isEmpty else { return "服务端未返回 Dot 会话" }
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

    public func sendDot(_ text: String, photos: [Data] = [], files: [PendingAttachment] = []) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dotStreaming, !dotPreparing, !trimmed.isEmpty || !photos.isEmpty || !files.isEmpty else { return }
        dotPreparing = true
        defer { dotPreparing = false }
        if dotSessionId == nil || dotSessionId?.isEmpty == true {
            if let err = await newDotSession() { dotError = err; return }
        }
        guard let sid = dotSessionId, !sid.isEmpty else {
            dotError = "Dot 会话尚未就绪"
            return
        }
        var uploaded: [AttachmentItem] = []
        for file in files {
            do {
                let item = try await client.uploadAttachment(agent: "hermes", sid: sid, name: file.name,
                                                             mimeType: file.mimeType, data: file.data)
                guard let ref = item.ref, !ref.isEmpty else {
                    dotError = "附件未返回引用，请重新选择。"
                    return
                }
                uploaded.append(item)
            } catch {
                dotError = "附件上传失败，请重试。"
                return
            }
        }
        guard authenticated, dotSessionId == sid else { return }
        let refs = uploaded.compactMap { $0.ref }
        let content = ([trimmed] + refs).filter { !$0.isEmpty }.joined(separator: "\n\n")
        dotMessages.append(ChatMessage(role: "user", text: trimmed, attachments: uploaded, localImages: photos))
        dotFiles = []
        dotPhotos = []
        dotPreparing = false
        dotDraft = ""
        dotStreaming = true
        dotPendingText = ""
        dotPendingStatus = "正在连接 Hermes…"
        dotError = nil
        Haptics.impact()
        var finished = false
        var streamError: String?
        let images = photos.map { ["data": $0.base64EncodedString(), "mediaType": "image/jpeg"] }
        let body = jsonBody(["text": content, "images": images])
        do {
            try await streamSSE(path: "api/agents/hermes/sessions/\(enc(sid))/message", body: body) { ev in
                switch ev.type {
                case "delta":
                    dotPendingText += ev.text ?? ""
                case "status":
                    dotPendingStatus = ev.stage ?? ""
                case "tool":
                    dotPendingStatus = ev.phase == "started" ? "正在调用 \(ev.name ?? "工具")" : "工具完成 · \(ev.name ?? "")"
                case "done":
                    finished = true
                    let final = dotPendingText.isEmpty ? (ev.text ?? ev.messageText ?? "") : dotPendingText
                    dotMessages.append(ChatMessage(role: "assistant", text: final.isEmpty ? "（本轮未产生文本）" : final, model: ev.messageModel))
                    dotPendingText = ""
                    dotPendingStatus = ""
                    dotStreaming = false
                case "error":
                    streamError = ev.messageText ?? ev.text ?? "运行失败"
                    dotPendingStatus = "错误：\(streamError ?? "运行失败")"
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
            if dotSessionId == sid { await refreshDotBriefingOnly() }
        }
    }

    public func stopDot() async {
        guard let sid = dotSessionId, dotStreaming else { return }
        dotPendingStatus = "正在请求停止…"
        _ = try? await client.raw("api/agents/hermes/sessions/\(enc(sid))/stop", method: "POST", body: Data("{}".utf8))
    }
}
