# M3 服务线 B：Attachments、Voice 与 Notifications/Device

- 分支：`feat/hermeskit-services-b`
- 基线：`origin/feat/hermes-official-ios-integration` @ `c24565c0d06c99f6191416e057564367cbe790a7`
- 模块：`ios/Modules/NexusHermesKit`（Foundation-only，Swift 5 语言模式）
- 上游 pin：hermes-agent `50deabc`、hermes-official-plugins `4ee5f2e`（见 `/opt/data/nexus-hermeskit-research/upstream/COMMITS.md`）
- 依据：M1 审计 `§3.12 文件与多媒体`、`§3.13 通知/推送与后台机制`、`§3.14 错误码与失败语义`；以及固定 pin 源码 `hermes_cli/web_routers/{uploads,files,audio}.py`、`hermes-official-plugins/hermes-mobile-app-connector/{dashboard/*,device/bridge.py,push/pairing.py,plugin.yaml,openapi.yaml,README.md}`。

## 1. 范围与结论

已实现三组 Hermes REST 客户端（全部经现有 `HTTPClient`，无共享文件改动）：

1. **Attachments**：chat 文件/图片/媒体上传、managed file JSON/流式上传；WS 附件 payload 纯模型。
2. **Voice**：转写、供应商配置、voice-live 会话/释放/模型、ElevenLabs voices、TTS、TTS/STT lease；音频 WS 仅路径/消息模型。
3. **Notifications/Device**：移动 connector pair 状态/配对/解除、设备注册、设备请求 claim 与结果回传、16 个 `mobile_device` 工具与 grant/feature/limit 常量。

不包含：音频录制/播放（App/UI 层用 AVFoundation）、APNs/私有 push relay、真实音频 WebSocket 连接、把 `install_key`/`preview_key`/设备 token/供应商 API key 落盘（由 App Keychain/运行时负责）。

## 2. 公共 API 摘要

### 2.1 Attachments（`Sources/NexusHermesKit/Attachments/`）

- `HermesAttachmentService(http:)`
  - `uploadChatFile(data:fileName:mimeType:profile:auth:timeout:)` → `ChatFileUploadResponse`
  - `uploadChatImage(dataURL:filename:profile:auth:timeout:)` / `uploadChatImage(data:filename:profile:auth:timeout:)` → `ChatImageUploadResponse`
  - `uploadChatMedia(dataURL:filename:profile:auth:timeout:)` / `uploadChatMedia(data:filename:profile:auth:timeout:)` → `ChatMediaUploadResponse`
  - `uploadManagedFile(path:dataURL:overwrite:auth:timeout:)` / `uploadManagedFile(path:data:mimeType:overwrite:auth:timeout:)` → `ManagedFileWriteResponse`
  - `uploadManagedFileStream(path:data:fileName:mimeType:overwrite:auth:timeout:)` → `ManagedFileWriteResponse`
- 模型：`StagedUploadDescriptor`（`install_id/path/profile_home`）、`ChatFileUploadResponse`、`ChatMediaUploadRequest`、`ChatImageUploadResponse`、`ChatMediaUploadResponse`、`ManagedFileUploadRequest`、`ManagedFileEntry`、`ManagedFileWriteResponse`。
- 常量/校验：`AttachmentLimits`（各端上限、`imageExtensions`/`audioExtensions`/`videoExtensions`/`mediaMIMETypes`、`detectedImageExtension`、`validatedImageDataURL`/`validatedMediaDataURL`/`validatedManagedDataURL`、各 `validate*`）、`AttachmentDataURL`（data URL 编解码）。
- WS 纯模型（不依赖 `GatewayClient`）：
  - `AttachmentGatewayMethod`：`file.attach`、`image.attach_bytes`、`media.attach_bytes`
  - `FileAttachParams`（`session_id/profile/path/data_url/name/staged_upload`；工厂 `.hostPath`/`.dataURL`/`.staged`）
  - `ImageAttachBytesParams`（`content_base64`/`data` 别名、`filename`/`ext`；`from(data:...)` 检查 25 MiB）
  - `MediaAttachBytesParams`（同上；`from(data:...)` 检查 64 MiB）

### 2.2 Voice（`Sources/NexusHermesKit/Voice/`）

- `HermesVoiceService(http:)`
  - `transcribe(dataURL:mimeType:profile:auth:timeout:)` / `transcribe(audio:mimeType:profile:auth:timeout:)` → `VoiceTranscriptionResult`
  - `voiceConfig(profile:auth:timeout:)` → `VoiceConfigResult`
  - `voiceLiveStatus(profile:auth:timeout:)` → `VoiceLiveStatusResult`
  - `createVoiceLiveSession(_:profile:auth:timeout:)` → `VoiceLiveSessionResult`
  - `releaseVoiceLiveSession(_:profile:auth:timeout:)` → `VoiceLiveReleaseResult`
  - `geminiLiveModels(includeAll:profile:auth:timeout:)` → `GeminiLiveModelsResult`
  - `elevenLabsVoices(profile:auth:timeout:)` → `ElevenLabsVoicesResult`
  - `speak(text:profile:auth:timeout:)` → `VoiceSpeakResult`
  - `ttsLease(lease:active:profile:auth:timeout:)` / `sttLease(lease:active:profile:auth:timeout:)` → `VoiceLeaseResult`
- 模型：`VoiceTranscriptionRequest/Result`、`VoiceProviderConfig`/`VoiceConfigResult`、`VoiceLiveEngineStatus`/`VoiceLiveStatusResult`、`VoiceLiveSessionRequest`/`VoiceLiveTransport`/`VoiceLiveSessionResult`、`VoiceLiveReleaseRequest/Result`、`GeminiLiveModel(s)Result`、`ElevenLabsVoice(s)Result`、`VoiceSpeakRequest/Result`、`VoiceLeaseRequest/Result`。
- 常量/校验：`VoiceLimits.transcriptionMaxBytes`（25 MiB）、`validateTranscription`、`makeDataURL`。
- 音频 WS：`VoiceWebSocketPath`（`/api/audio/transcribe-stream`、`/api/audio/speak-stream`）与纯消息模型 `TranscribeStreamStartFrame`/`EndFrame`/`ServerEvent`、`SpeakStreamClientFrame`/`ServerEvent`；**实际 socket 连接未实现（TODO）**。

### 2.3 Notifications/Device（`Sources/NexusHermesKit/Notifications/`）

- `HermesPushPairingService(http:)`
  - `status(profile:auth:timeout:)` → `PushPairStatus`
  - `pair(relayURL:installKey:profile:auth:timeout:)` / `pair(_ request:...)` → `PushPairResult`
  - `unpair(profile:auth:timeout:)` → `PushPairStatus`
  - 本地校验：`PushPairingValidator`（relay URL https/localhost、无 userinfo/query/fragment、端口 1–65535、无空白/控制字符；install key 32–256 `[A-Za-z0-9_-]`；400 只报字段名不回显值）。
  - 密钥脱敏：`PushPairRequest`/`PushPairResult` 的 `description` 不包含 `install_key`/`preview_key`。
- `HermesMobileDeviceService(http:)`
  - `registerDevice(deviceID:registration:profile:auth:timeout:)` → `MobileDeviceRegistrationResult`
  - `claimPending(deviceID:deviceToken:profile:auth:timeout:)` → `MobileDevicePendingResponse`
  - `submitResult(deviceID:requestID:completion:deviceToken:profile:auth:timeout:)` → `MobileDeviceRequest`
  - 常量：`HermesMobileDeviceService.deviceTokenHeader = "X-Hermes-Mobile-Device-Token"`
- 模型：`MobileDeviceScope`/`MobileDeviceCalendarScope`、`MobileDeviceRegistration`、`MobileDeviceRequest`、`MobileDevicePendingResponse`、`MobileDeviceResult`/`MobileDeviceResultStatus`、`MobileDeviceCompletion`。
- 常量/校验：
  - `MobileDeviceGrant`（9 个 grant）、`MobileDeviceTool`（16 个工具及 `grant` 映射）、`MobileDeviceOperation`（14 个 operation 及 `grant` 映射）、`MobileDeviceFeature`（2 个）、`MobileDeviceCatalog`（工具/grant/feature 列表、Health 指标白名单 35 项/可写 12 项、联系人字段、间隔）。
  - `MobileDeviceLimits`：`maxGrants=16`、`maxFeatures=64`、`name 1...128`、`token 32...128`、`maxCalendarIDs/maxCalendars=128`、`maxPendingPerClaim=4`、`claimLeaseSeconds=35`、`maxPendingRequests=32`、`maxRequestArgumentsBytes=16000`、`maxResultBytes=128000`、`defaultRequestTTL=300`（15...900）、`requestRetention=24h`、`spentKeyRetention=30d`、`leaseLength=32`、`protocolVersion=2`、`pluginVersion=2.0.4`。
  - `MobileDeviceValidator`：注册体 422/409 校验、设备 token 401 校验、scope 白名单、lease 长度 32、result ≤128000 字节。
- 请求认证：pair/register 继承 `HTTPClient` 的 dashboard auth（`authProvider` 或显式 `auth`）；设备队列同时发送 `X-Hermes-Mobile-Device-Token`，并按 `auth`/`authProvider` 决定是否附带 dashboard Bearer（只要求设备 token 的部署可传 `auth: .none`）。

## 3. 支持端点（按固定 pin 源码核对）

### 3.1 Attachments

| 方法 | 路径 | 请求 | 上限 | 响应/备注 |
|---|---|---|---|---|
| POST | `/api/chat/file-upload?profile=` | multipart `file`（另有 64 KiB 头部余量） | 16 MiB | `{ok,path,size,staged_upload?}`；`uploads.py:22-54` |
| POST | `/api/chat/image-upload?profile=` | JSON `{data_url, filename?}`（data URL 必须是 `image/*` 且 base64；magic 允许 PNG/JPEG/GIF/WebP/BMP/HEIC/AVIF） | 25 MiB decoded | `{ok,path,name,bytes,mime_type}`；`files.py:808-864` |
| POST | `/api/chat/media-upload?profile=` | JSON `{data_url, filename?}`（按 filename 后缀判定 audio/video） | 64 MiB decoded | `{ok,path,name,bytes,mime_type}`；`files.py:866-913` |
| POST | `/api/files/upload` | JSON `{path, data_url, overwrite}`（默认 overwrite=true） | 100 MiB decoded | `{ok,entry,path,root,locked_root,can_change_path}`；`files.py:1182-1201` |
| POST | `/api/files/upload-stream` | multipart `file` + form `path` + form `overwrite` | 100 MiB | 同上；`files.py:1241-1259` |

源码依据：`hermes_constants.py:30`、`hermes_cli/web_upload_limit.py:20-25`、`hermes_cli/web_routers/uploads.py`、`files.py`、`web_server.py:772`（`_MANAGED_FILE_MAX_BYTES=100 MiB`）、`agent/media_input.py:45-46`（扩展名集合）。

### 3.2 Voice

| 方法 | 路径 | 请求/备注 |
|---|---|---|
| POST | `/api/audio/transcribe?profile=` | JSON `{data_url, mime_type?}`；data URL 需 `audio/*` 或 `video/webm`；≤25 MiB；`{ok,transcript,provider?}` |
| GET | `/api/audio/voice-config?profile=` | `{ok, stt:{...}, tts:{...}}`；direct 配置可能含 `api_key`（仅内存，不落盘/不打印） |
| GET | `/api/audio/voice-live/status?profile=` | `{ok, selected, mode, available, reason, model, voice, greeting, auto_candidates, engines}` |
| POST | `/api/audio/voice-live/session?profile=` | JSON `{engine, sdp, history?, model?, voice?, resume_handle, no_search}`；返回 `engine/greeting/token/ws_url/url/expires_at/release_id/session/transport/protocol/session_update/auth_fallback` 等并集字段 |
| POST | `/api/audio/voice-live/release?profile=` | JSON `{engine, release_id}`；`{ok,outcome,usage?}` |
| GET | `/api/audio/voice-live/gemini/models?profile=&include_all=` | `{ok,available,models:[{id,label,description,conversational}],default}` |
| GET | `/api/audio/elevenlabs/voices?profile=` | `{available, voices:[{voice_id,name,label}], error?}`（无 `ok`） |
| POST | `/api/audio/speak?profile=` | JSON `{text}`（空文本 400）；`{ok,data_url,mime_type,provider?}` |
| POST | `/api/audio/tts-lease?profile=` | JSON `{lease, active}`（空 lease 400）；`{ok,lease,active,leases?,released?,action?,warmed?,provider?,elapsed_ms?,error?}` |
| POST | `/api/audio/stt-lease?profile=` | JSON `{lease, active}`；同上 |
| WS | `/api/audio/transcribe-stream` | 仅路径/消息模型/TODO：首帧 `{sample_rate}` + 二进制 PCM + `{eos:true}`；服务端 `{type:partial|final|error,...}` |
| WS | `/api/audio/speak-stream` | 仅路径/消息模型/TODO：`{text?,done?,stop?}`；服务端 `{type:start|end|fallback,...}` + 二进制 PCM |

源码依据：`hermes_cli/web_routers/audio.py`（行号见 M1 route index）；`web_models.py:109-111,284-316`；`speech/voice/{client_config,live_engines,gemini_live,grok_live,elevenlabs_live}.py`；`speech/synthesis/lifecycle.py`、`speech/transcription/lease.py`。

### 3.3 Notifications / Device

| 方法 | 路径（前缀 `/api/plugins/hermes-mobile-app-connector`） | 认证 | 请求/响应 |
|---|---|---|---|
| GET | `/pair?profile=` | dashboard | `PushPairStatus`（不含密钥） |
| POST | `/pair?profile=` | dashboard | JSON `{relay_url, install_key?}`；`PushPairResult`（含 `install_key`/`preview_key`，仅密钥返回）；同 key 幂等，不同 key 409 |
| DELETE | `/pair?profile=` | dashboard | 删除插件 `pairing.json`，返回剩余 `PushPairStatus`（平台/环境配置保留） |
| PUT | `/devices/{device_id}?profile=` | dashboard | `{name, grants, token, scope, features?}`；`{status:"registered"}`；grants≤16、features≤64、token 32–128 |
| POST | `/devices/{device_id}/pending?profile=` | 设备 token 头（可叠加 dashboard） | 返回 `{requests:[...]}`；同设备最多 4 条、租约 35s、每条含 `lease` |
| POST | `/devices/{device_id}/results/{request_id}?profile=` | 设备 token 头（可叠加 dashboard） | `{lease, result:{status,data?,error?,observed_at}}`；lease 固定 32 字符；结果≤128000 字节 |

源码依据：`dashboard/pair_api.py:193-230`、`dashboard/device_api.py:113-148`、`push/pairing.py:430-590`、`device/bridge.py:55-62,239-280,393-505,547-575`、`plugin.yaml`、`README.md:29-63`、`openapi.yaml`。

## 4. 错误映射

- 传输层统一由 `HTTPClient` 分类：`401 → .unauthorized`、`403 → .forbidden`、`404 → .notFound`、`409 → .conflict`、`429 → .rateLimited`、其余非 2xx → `.server(status:message:)`。
- **413** 在 `NexusHermesError` 中为 `.server(status: 413, message:)`（`httpStatusCode == 413`）；本地超限检查同样抛出该形态。
- 本地参数/类型错误：Attachments/Voice 用 400（类型/data URL/base64）或 413（超限）；pairing 用 400（relay/key 规则）；device 注册用 422（body 约束，对齐 FastAPI）或 409（bridge 拒绝，如未知 grant/非法 scope）；设备 token 缺失/过短用 401；`lease` 非 32 字符用 422；结果过大用 409。
- 服务端 415（pair 非 JSON）、422、503（存储忙）按 `.server(status:...)` 交给调用方重试/提示；测试覆盖了 401/403/409/413 与 415/503。

## 5. 测试与验证

命令（Linux Swift 6.1.2）：

```bash
source /opt/data/toolchains/swift-env.sh
cd ios/Modules/NexusHermesKit
swift test
```

结果（2026-12-25，本机实跑）：**72 tests, 0 failures**（既有 51 + 新增 21）。

- `AttachmentServiceTests`（8）：常量/本地大小校验、multipart 编码与 `?profile=`/Bearer、图片/媒体 data URL 校验、JSON 字段、managed upload 与 upload-stream、401/403/413/409 分类、WS payload 纯模型。
- `VoiceServiceTests`（7）：transcribe 校验/请求/响应、401/403/413 分类、voice-config 解码与 API key 脱敏、voice-live 状态/模型/ElevenLabs、live session/release 字段、speak/leases、音频 WS 消息模型。
- `NotificationServiceTests`（6）：pair GET/POST/DELETE、pair 编码/幂等/冲突/本地校验/415/503、设备注册与 422/409、pending/results 与设备 token/lease 字段、队列本地校验与错误映射、16 工具/9 grant/14 operation/常量。

测试只使用合成数据（`synthetic-*`、本地 `example.test`），不访问真实 Hermes、不读写真实 token/密钥/会话；HTTP 传输使用既有 `MockHTTPTransport`，未修改 `Support/TestSupport.swift`。

## 6. 限制与未实现项

1. **APNs / 私有 push relay 未实现**：官方 `hermes-mobile-app-connector` 的 `POST {relay}/notify`、`POST {relay}/activity`、`POST {relay}/devices/{id}/wake` 走闭源/私有 relay，源码未公开；本模块只实现 dashboard 侧 pair 与设备队列端点，不注册 APNs token、不发送 relay 请求、不做端到端预览加密。`POST /pair` 返回的 `install_key`/`preview_key` 必须由 App Keychain 保存，本模块不落盘、不打日志。
2. **音频流式 WebSocket 未接通**：`/api/audio/transcribe-stream` 与 `/api/audio/speak-stream` 只提供路径与消息模型；实际 socket 需要 `/api/webapp/socket-ticket` 签发的音频 WS ticket 和二进制/文本混合帧处理（现有 `GatewayClient` 只处理 JSON-RPC 文本帧）。后续在 M3/M4 单独实现，并补真机/隔离网关验证。
3. **音频录制/播放不在本模块**：按 brief 留给 App/UI 层（AVFoundation）；本模块只提供 REST 与消息模型。
4. **图片 HEIC/AVIF 不本地转码**：客户端按 magic bytes 允许 HEIC/AVIF 并交给服务端转码；若服务端缺少 Pillow 转码能力会返回 400（`Could not convert ...`），客户端按 `.server(status: 400)` 透传。
5. **未实现的其他 connector 端点**（不在本批次范围）：`GET /setup`、`GET /requests/{request_id}`、`GET /sessions/silent`。
6. **不保存凭据**：`PushPairResult`/`MobileDeviceRegistration`/`VoiceProviderConfig`/`VoiceLiveSessionResult` 等含密钥或短期凭据的类型只在内存返回，`description` 已脱敏；调用方不得打印或写盘。`VoiceProviderConfig.apiKey` 是服务端下发的直连供应商密钥，若使用 client-direct 模式需自行放 Keychain/内存。
7. **网络依赖**：`URLSession`/`HTTPClient` 行为、重试与超时由现有传输层决定；本模块不内置重试队列。分块/大文件上传仍用内存 `Data` 构造 multipart（上限 100 MiB）；未实现真正的磁盘流式上传。
8. **设备结果时钟**：`MobileDeviceResult.observedAt` 由调用方提供 ISO8601 字符串（契约要求 `observed_at`），本模块不伪造时间戳。

## 7. 合并注意点

- 本分支只新增以下路径，未改 `Package.swift`、共享 `Transport/Auth/Protocol/Support`、`ios/project.yml`、workflow 或其他目录：
  - `Sources/NexusHermesKit/Attachments/`（3 个文件）
  - `Sources/NexusHermesKit/Voice/`（3 个文件）
  - `Sources/NexusHermesKit/Notifications/`（3 个文件）
  - `Tests/NexusHermesKitTests/AttachmentServiceTests.swift`、`VoiceServiceTests.swift`、`NotificationServiceTests.swift`
  - `docs/hermes-integration/SERVICES-B.md`
- 公共类型均使用本批次前缀（`HermesAttachmentService`/`HermesVoiceService`/`HermesPushPairingService`/`HermesMobileDeviceService`、`Attachment*`/`Voice*`/`MobileDevice*`/`PushPair*`），与批次 1 的 `HTTPClient`/`HermesAuthClient` 不冲突；合并后若其他批次有同名类型，需按集成者约定重命名。
- 服务只依赖 `Foundation` 与既有 `HTTPClient`/`HTTPAuth`/`NexusHermesError`/`MultipartFormData`/`JSONValue`；不引入新依赖，不依赖 AVFoundation/UIKit。
- 集成到 Xcode/CI 时无需改 `Package.swift`（新文件会被包目标自动包含）；如后续要接入 `ios/project.yml` 与 app target，由 M4 集成任务处理。


## 路径 A（0.8.1 起；0.8.2(16) 完成全双工）与 experimental 边界

- App 正式语音链路：`HermesVoiceService` 的 `/api/audio/transcribe`、`/api/audio/speak`、`/api/audio/tts-lease` + `HermesWorkspaceModel` 当前会话；客户端全双工由 `AVAudioEngine` + voice processing 提供（系统 AEC/VAD），录音/播放/生命周期归 App UI 层，服务端不提供 AEC。
- 0.8.2(16) 起客户端补齐 `VoiceCallController`/`VoiceCallView`/`VoiceCallLogic`：同时采集与播放、VAD/barge-in、静音/计时/挂断/`VoiceCallRecord`、interruption/route/network 生命周期与 UIBackgroundModes=audio；真机声学/系统场景仍需真机验收，`deviceVerified=false`。
- `voice-live/*`（`/api/audio/voice-live/*`）与 `/api/webapp` 音频 WS 仅保留 API/路径/消息模型，UI 无入口，属 experimental/Phase 2；音频流式 WS 仍为 TODO（第 147 行限制未变）。
