import Foundation

public extension GatewayClient {
    // MARK: - 连接/能力

    func gatewayPing() async throws -> JSONValue {
        try await request(method: GatewayMethod.gatewayPing, params: RuntimeDescribeParams())
    }

    func runtimeDescribe() async throws -> RuntimeDescribeResult {
        let value = try await request(method: GatewayMethod.runtimeDescribe, params: RuntimeDescribeParams())
        return try decodeResult(RuntimeDescribeResult.self, from: value)
    }

    func clientHello(_ params: ClientHelloParams = ClientHelloParams()) async throws -> ClientHelloResult {
        let value = try await request(method: GatewayMethod.clientHello, params: params)
        return try decodeResult(ClientHelloResult.self, from: value)
    }

    func clientCapabilities(_ params: ClientCapabilitiesParams = ClientCapabilitiesParams()) async throws -> JSONValue {
        try await request(method: GatewayMethod.clientCapabilities, params: params)
    }

    // MARK: - Sessions

    func sessionCreate(_ params: SessionCreateParams) async throws -> SessionSnapshot {
        let value = try await request(method: GatewayMethod.sessionCreate, params: params)
        return try decodeResult(SessionSnapshot.self, from: value)
    }

    func sessionResume(_ params: SessionResumeParams) async throws -> SessionSnapshot {
        let value = try await request(method: GatewayMethod.sessionResume, params: params)
        return try decodeResult(SessionSnapshot.self, from: value)
    }

    func sessionDetach(_ params: SessionDetachParams) async throws -> JSONValue {
        try await request(method: GatewayMethod.sessionDetach, params: params)
    }

    func sessionList(_ params: SessionListParams = SessionListParams()) async throws -> SessionListResult {
        let value = try await request(method: GatewayMethod.sessionList, params: params)
        return try decodeResult(SessionListResult.self, from: value)
    }

    func sessionTranscript(_ params: SessionTranscriptParams) async throws -> JSONValue {
        try await request(method: GatewayMethod.sessionTranscript, params: params)
    }

    func sessionEventsSince(_ params: SessionEventsSinceParams) async throws -> SessionEventsResult {
        let value = try await request(method: GatewayMethod.sessionEventsSince, params: params)
        return try decodeResult(SessionEventsResult.self, from: value)
    }

    func sessionInterrupt(_ params: SessionInterruptParams) async throws -> SessionHandleResult {
        let value = try await request(method: GatewayMethod.sessionInterrupt, params: params)
        return try decodeResult(SessionHandleResult.self, from: value)
    }

    func sessionSteer(_ params: SessionSteerParams) async throws -> CorrectionAck {
        let value = try await request(method: GatewayMethod.sessionSteer, params: params)
        return try decodeResult(CorrectionAck.self, from: value)
    }

    func sessionRedirect(_ params: SessionSteerParams) async throws -> CorrectionAck {
        let value = try await request(method: GatewayMethod.sessionRedirect, params: params)
        return try decodeResult(CorrectionAck.self, from: value)
    }

    func sessionMutate(_ params: SessionMutateParams) async throws -> SessionMutateResult {
        let value = try await request(method: GatewayMethod.sessionMutate, params: params)
        return try decodeResult(SessionMutateResult.self, from: value)
    }

    // MARK: - Prompts / 审批 / 追问

    func promptSubmit(_ params: PromptSubmitParams) async throws -> AdmissionStatus {
        let value = try await request(method: GatewayMethod.promptSubmit, params: params)
        return try decodeResult(AdmissionStatus.self, from: value)
    }

    func promptCancel(_ params: PromptCancelParams) async throws -> JSONValue {
        try await request(method: GatewayMethod.promptCancel, params: params)
    }

    func promptBackground(_ params: PromptBackgroundParams) async throws -> JSONValue {
        try await request(method: GatewayMethod.promptBackground, params: params)
    }

    func approvalRespond(_ params: ApprovalRespondParams) async throws -> PromptResponseResult {
        // 方法名命中 GatewayClient 内部 300s 超时规则。
        let value = try await request(method: GatewayMethod.approvalRespond, params: params)
        return try decodeResult(PromptResponseResult.self, from: value)
    }

    func clarifyRespond(_ params: ClarifyRespondParams) async throws -> PromptResponseResult {
        let value = try await request(method: GatewayMethod.clarifyRespond, params: params)
        return try decodeResult(PromptResponseResult.self, from: value)
    }

    private func decodeResult<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        do {
            return try value.decoded(type)
        } catch {
            throw NexusHermesError.decoding("decode \(String(describing: type)): \(error)")
        }
    }
}
