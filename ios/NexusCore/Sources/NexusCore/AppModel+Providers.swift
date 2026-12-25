import Foundation

extension AppModel {
    private func enc(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    // MARK: 供应商列表
    @discardableResult
    public func fetchProviders() async -> (value: [Provider], error: String?) {
        do {
            let r: ProvidersResponse = try await client.decode(ProvidersResponse.self, path: "api/providers")
            providers = r.providers ?? []
            providerPresets = r.presets ?? []
            providersError = nil
            return (providers, nil)
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            let msg = ErrorPresenter.humanMessage(e)
            providersError = msg
            return (providers, msg)
        } catch {
            let msg = CoreL10n.string("供应商读取失败，请检查网络后重试。")
            providersError = msg
            return (providers, msg)
        }
    }

    public func refreshProviders() async {
        _ = await fetchProviders()
    }

    // MARK: 模型会话
    public func loadProviderSessions(_ providerId: String) async {
        do {
            let r: ChatSessionsResponse = try await client.decode(ChatSessionsResponse.self, path: "api/chat/sessions?provider=\(nexusQueryEncode(providerId))")
            let list = r.sessions ?? []
            providerSessions[providerId] = list
            if let cur = providerCurrentSession[providerId], list.contains(where: { $0.id == cur }) {
                await loadProviderMessages(providerId, sid: cur)
            } else if let first = list.first {
                providerCurrentSession[providerId] = first.id
                await loadProviderMessages(providerId, sid: first.id)
            } else {
                providerCurrentSession[providerId] = nil
                providerMessages[providerId] = []
            }
            providerError = nil
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() } else { providerError = ErrorPresenter.humanMessage(e) }
        } catch { providerError = CoreL10n.string("模型会话读取失败，请检查网络后重试。") }
    }

    public func loadProviderMessages(_ providerId: String, sid: String) async {
        do {
            let r: ChatHistoryResponse = try await client.decode(ChatHistoryResponse.self, path: "api/chat/sessions/\(enc(sid))")
            providerMessages[providerId] = (r.messages ?? []).compactMap { m in
                guard let role = m.role, let content = m.content, !content.isEmpty else { return nil }
                return ChatMessage(role: role, text: content, ts: m.ts ?? 0, model: m.model)
            }
            if let u = r.usage { providerUsage[providerId] = u }
            if let s = r.session, var list = providerSessions[providerId], let idx = list.firstIndex(where: { $0.id == s.id }) {
                list[idx] = s
                providerSessions[providerId] = list
            }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() } else { providerError = ErrorPresenter.humanMessage(e) }
        } catch {
            providerError = CoreL10n.string("消息读取失败，请检查网络后重试。")
        }
    }

    public func providerCurrentSessionInfo(_ providerId: String) -> ChatSessionInfo? {
        guard let sid = providerCurrentSession[providerId] else { return nil }
        return (providerSessions[providerId] ?? []).first { $0.id == sid }
    }

    public func newProviderSession(_ providerId: String, title: String? = nil, model: String? = nil) async -> String? {
        let p = provider(providerId)
        let chosen = model ?? p?.selected_model ?? p?.models?.first
        var payload: [String: Any] = ["provider": providerId]
        if let chosen, !chosen.isEmpty { payload["model"] = chosen }
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["title"] = title }
        do {
            let r: ChatSessionResponse = try await decode(ChatSessionResponse.self, path: "api/chat/sessions", method: "POST", payload: payload)
            guard let s = r.session else { providerError = CoreL10n.string("服务端未返回会话"); return nil }
            var list = providerSessions[providerId] ?? []
            list.insert(s, at: 0)
            providerSessions[providerId] = list
            providerCurrentSession[providerId] = s.id
            providerMessages[providerId] = []
            providerError = nil
            return s.id
        } catch {
            providerError = ErrorPresenter.humanMessage(error)
            return nil
        }
    }

    public func selectProviderSession(_ providerId: String, _ sid: String) async {
        providerCurrentSession[providerId] = sid
        await loadProviderMessages(providerId, sid: sid)
    }

    public func renameProviderSession(_ providerId: String, sid: String, title: String) async -> String? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 80 else { return CoreL10n.string("标题不能为空且不超过 80 字") }
        do {
            let r: ChatSessionResponse = try await decode(ChatSessionResponse.self, path: "api/chat/sessions/\(enc(sid))", method: "PATCH", payload: ["title": t])
            if let s = r.session, var list = providerSessions[providerId], let idx = list.firstIndex(where: { $0.id == s.id }) {
                list[idx] = s
                providerSessions[providerId] = list
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func deleteProviderSession(_ providerId: String, sid: String) async -> String? {
        do {
            _ = try await client.raw("api/chat/sessions/\(enc(sid))", method: "DELETE")
            var list = providerSessions[providerId] ?? []
            list.removeAll { $0.id == sid }
            providerSessions[providerId] = list
            if providerCurrentSession[providerId] == sid {
                providerCurrentSession[providerId] = list.first?.id
                if let next = list.first {
                    await loadProviderMessages(providerId, sid: next.id)
                } else {
                    providerMessages[providerId] = []
                }
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func setProviderSessionModel(_ providerId: String, sid: String, model: String) async -> String? {
        do {
            let r: ChatSessionResponse = try await decode(ChatSessionResponse.self, path: "api/chat/sessions/\(enc(sid))", method: "PATCH", payload: ["model": model])
            if let s = r.session, var list = providerSessions[providerId], let idx = list.firstIndex(where: { $0.id == s.id }) {
                list[idx] = s
                providerSessions[providerId] = list
            }
            if let idx = providers.firstIndex(where: { $0.id == providerId }) {
                providers[idx].selected_model = model
            }
            _ = try? await client.raw("api/providers/\(enc(providerId))", method: "PATCH", body: jsonBody(["selected_model": model]))
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func providerDraft(for providerId: String) -> String { providerDrafts[providerId] ?? "" }
    public func setProviderDraft(_ text: String, for providerId: String) { providerDrafts[providerId] = text }

    // MARK: 模型对话发送
    @discardableResult
    public func sendProvider(_ providerId: String, text: String, images: [ChatImagePayload] = [], files: [PendingAttachment] = []) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty || !files.isEmpty else { return false }
        guard providerStreaming[providerId] != true else { return false }
        if providerCurrentSession[providerId] == nil || providerCurrentSession[providerId]?.isEmpty == true {
            guard await newProviderSession(providerId) != nil else { return false }
        }
        guard let sid = providerCurrentSession[providerId], !sid.isEmpty else { return false }
        providerError = nil
        var sendText = trimmed
        for f in files {
            let part = nexusFilePromptPayload(name: f.name, mimeType: f.mimeType, data: f.data)
            sendText += (sendText.isEmpty ? "" : "\n\n") + part
        }
        let localText = trimmed.isEmpty ? (files.isEmpty ? CoreL10n.string("［图片］") : CoreL10n.string("［附件］")) : trimmed
        let localImages = images.compactMap { Data(base64Encoded: $0.data) }
        providerMessages[providerId, default: []].append(ChatMessage(role: "user", text: localText, localImages: localImages))
        setProviderDraft("", for: providerId)
        providerStreaming[providerId] = true
        providerPendingText[providerId] = ""
        providerPendingStatus[providerId] = CoreL10n.string("正在连接…")
        Haptics.impact()
        var payload: [String: Any] = ["text": sendText]
        if !images.isEmpty {
            payload["images"] = images.map { ["media_type": $0.media_type, "data": $0.data] }
        }
        let body = jsonBody(payload)
        var finished = false
        var streamError: String?
        do {
            try await streamSSE(path: "api/chat/sessions/\(enc(sid))/messages", body: body) { ev in
                switch ev.type {
                case "status":
                    providerPendingStatus[providerId] = ev.stage ?? ""
                case "delta":
                    providerPendingText[providerId, default: ""] += ev.text ?? ""
                case "tool":
                    let label = ev.phase == "started" ? CoreL10n.format("正在调用 %@", String(describing: ev.name ?? CoreL10n.string("工具"))) : CoreL10n.format("工具完成 · %@", String(describing: ev.name ?? ""))
                    providerPendingStatus[providerId] = label
                case "done":
                    finished = true
                    let final = providerPendingText[providerId] ?? ""
                    let answer = final.isEmpty ? (ev.messageText ?? ev.text ?? "") : final
                    providerMessages[providerId, default: []].append(ChatMessage(role: "assistant", text: answer.isEmpty ? CoreL10n.string("（本轮未产生文本）") : answer, model: ev.messageModel))
                    if let u = ev.usage { providerUsage[providerId] = u }
                    providerPendingText[providerId] = ""
                    providerPendingStatus[providerId] = ""
                    providerStreaming[providerId] = false
                case "error":
                    streamError = ev.messageText ?? ev.text ?? CoreL10n.string("运行失败")
                    providerPendingStatus[providerId] = CoreL10n.format("错误：%@", String(describing: streamError ?? CoreL10n.string("运行失败")))
                default:
                    break
                }
            }
            if !finished && providerStreaming[providerId] == true {
                let partial = providerPendingText[providerId] ?? ""
                if let err = streamError {
                    providerMessages[providerId, default: []].append(ChatMessage(role: "assistant", text: "⚠️ \(err)"))
                    providerError = err
                } else if !partial.isEmpty {
                    providerMessages[providerId, default: []].append(ChatMessage(role: "assistant", text: partial, interrupted: true))
                } else if let st = providerPendingStatus[providerId], !st.isEmpty {
                    providerMessages[providerId, default: []].append(ChatMessage(role: "assistant", text: "⚠️ \(st)"))
                }
            }
        } catch {
            if providerStreaming[providerId] == true {
                let partial = providerPendingText[providerId] ?? ""
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if !partial.isEmpty {
                    providerMessages[providerId, default: []].append(ChatMessage(role: "assistant", text: partial, interrupted: true))
                }
                providerMessages[providerId, default: []].append(ChatMessage(role: "assistant", text: "⚠️ \(msg)"))
                providerError = msg
            }
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
        }
        providerPendingText[providerId] = ""
        providerPendingStatus[providerId] = ""
        providerStreaming[providerId] = false
        Haptics.success()
        if finished && streamError == nil {
            await loadProviderMessages(providerId, sid: sid)
            await loadProviderSessions(providerId)
        }
        return finished && streamError == nil && providerError == nil
    }

    public func stopProvider(_ providerId: String) async {
        guard let sid = providerCurrentSession[providerId], providerStreaming[providerId] == true else { return }
        providerPendingStatus[providerId] = CoreL10n.string("正在请求停止…")
        _ = try? await client.raw("api/chat/sessions/\(enc(sid))/stop", method: "POST", body: Data("{}".utf8))
    }

    // MARK: 供应商管理
    public func createProvider(name: String, baseURL: String, apiKey: String, models: [String], selectedModel: String?, id: String? = nil) async -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return CoreL10n.string("请填写名称") }
        guard b.hasPrefix("http://") || b.hasPrefix("https://") else { return CoreL10n.string("Base URL 需以 http:// 或 https:// 开头") }
        var payload: [String: Any] = ["name": n, "base_url": b]
        if let id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["id"] = id.trimmingCharacters(in: .whitespacesAndNewlines) }
        if !apiKey.isEmpty { payload["api_key"] = apiKey }
        if !models.isEmpty { payload["models"] = models }
        if let selectedModel, !selectedModel.isEmpty { payload["selected_model"] = selectedModel }
        do {
            let _: ProviderResponse = try await decode(ProviderResponse.self, path: "api/providers", method: "POST", payload: payload)
            _ = await fetchProviders()
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func updateProvider(id: String, name: String, baseURL: String, apiKey: String?, models: [String], selectedModel: String?, enabled: Bool) async -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return CoreL10n.string("请填写名称") }
        guard b.hasPrefix("http://") || b.hasPrefix("https://") else { return CoreL10n.string("Base URL 需以 http:// 或 https:// 开头") }
        var payload: [String: Any] = ["name": n, "base_url": b, "models": models, "enabled": enabled]
        if let apiKey { payload["api_key"] = apiKey }
        if let selectedModel, !selectedModel.isEmpty { payload["selected_model"] = selectedModel }
        do {
            let _: ProviderResponse = try await decode(ProviderResponse.self, path: "api/providers/\(enc(id))", method: "PATCH", payload: payload)
            _ = await fetchProviders()
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func deleteProvider(id: String) async -> String? {
        do {
            _ = try await client.raw("api/providers/\(enc(id))", method: "DELETE")
            _ = await fetchProviders()
            if case .provider(let current) = selectedEngine, current == id {
                selectedEngine = .provider("deepseek")
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func testProvider(id: String) async -> (ok: Bool, message: String) {
        do {
            let r: ProviderTestResponse = try await decode(ProviderTestResponse.self, path: "api/providers/\(enc(id))/test", method: "POST", payload: [:])
            _ = await fetchProviders()
            if r.ok == true {
                let latency = r.latency_ms.map { " · \($0) ms" } ?? ""
                let models = r.models.map { CoreL10n.format(" · %@ 个模型", String(describing: $0.count)) } ?? ""
                return (true, CoreL10n.format("连接成功%@%@", String(describing: latency), String(describing: models)))
            }
            return (false, r.error?.isEmpty == false ? (r.error ?? CoreL10n.string("连接失败")) : CoreL10n.string("连接失败"))
        } catch {
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
            return (false, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    public func syncProviderModels(id: String) async -> (ok: Bool, message: String) {
        do {
            let r: ProviderTestResponse = try await decode(ProviderTestResponse.self, path: "api/providers/\(enc(id))/sync-models", method: "POST", payload: [:])
            _ = await fetchProviders()
            if r.ok == true {
                let count = r.models?.count
                return (true, CoreL10n.format("已同步%@模型", String(describing: count.map { CoreL10n.format(" %@ 个", String(describing: $0)) } ?? "")))
            }
            return (false, r.error?.isEmpty == false ? (r.error ?? CoreL10n.string("同步失败")) : CoreL10n.string("同步失败"))
        } catch {
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
            return (false, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}
