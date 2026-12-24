# 天枢现有 iOS 架构与旧 Hermes 板块审计报告（M5 前置）

- 任务：`tsk_43af9ef317`
- 工作区：`/opt/data/worktrees/nexus-hermeskit`
- 分支：`feat/hermes-official-ios-integration`
- 基线：`12fa483`；审计时 HEAD：`4cb9371`（M0 台账提交）
- 方式：只读审计；未修改任何现有源码；未提交主工作树未提交的 `releases/*` / `results/*`
- 环境限制：本机为 Debian/Linux，无 `swift` / `xcodebuild` / `xcodegen`，本报告的编译与测试结论均来自静态代码与配置，未经运行验证（见 §7）

> 证据约定：`文件:行号` 均相对本 worktree；服务端仅作只读参考，不修改。

---

## 0. 结论摘要

1. **当前 iOS 是单工程、单体状态**：`ios/App` 只有 11 行入口，全部业务在 `NexusCore` SwiftPM 包内；一个 `@MainActor AppModel`（`AppModel.swift:13-167`）用大量 `@Published` 字典承载所有智能体会话、流式、附件和全局事件。Hermes 有两个入口：底部 `Dot` Tab（`DotView.swift:3`）和 `对话 → Hermes`（`ChatView.swift:596`），两者都调用 `/api/agents/hermes/...`，但各自维护一份消息/会话状态（`AppModel.swift:82-94`、`54-66`），没有独立的 Hermes 模块。
2. **Hermes 当前协议是 HTTP JSON + 一次性 POST SSE**：`APIClient` 只有 `URLSession` 普通/流式两个会话（`APIClient.swift:70-86`），没有 WebSocket；聊天流 `streamSSE`（`AppModel+Chat.swift:37-53`）只发一次请求、只解析 `data` 字段、没有重连/续传/空闲超时；只有全局 `/api/events/stream` 有指数退避和 `Last-Event-ID`（`AppModel.swift:526-572`）。
3. **会话状态按 agent 而不是按 session 隔离**：`messages[agent]`、`streaming[agent]`、`pendingText[agent]`、`currentSessionId[agent]` 都是 per-agent（`AppModel.swift:83-91`）。在生成中切换会话、新建会话、切回前台刷新，都会覆盖当前数组或把结果写进错误会话，是“切换丢任务/重复消息”类问题的共同根因（见 §2.3）。
4. **“执行中显示离线”不是单点文案问题，而是状态模型缺口**：在线状态由实时健康探测计算（服务端 `_agent_hermes` 调 `/v1/health`，6s 超时，`prototype/server.py:1020-1038`；Dot `dot_api.py:118-172`，5s 超时），客户端把 `online` 直接渲染成“在线/离线”（`DotView.swift:61-64`、`ChatView.swift:656-658`），且运行态没有独立的 `running` 状态；Dot 发送期间不更新 `dotStatus`（`AppModel+Dot.swift:99-169`），Hermes 头部在线状态不会随任务事件刷新。服务端其实已有 `_active_runs` 运行态（`prototype/server.py:2169-2171`、`2666`）。
5. **无过程展示**：服务端会发 `tool` 事件（`started/completed/failed`）并写入任务事件（`prototype/server.py:2186-2191`），也在消息接口返回 `activities`（`prototype/server.py:870-911`）；客户端只把它们折叠成一行 `pendingStatus`，并且 `loadMessages` 直接丢弃 `activities`（`AppModel+Chat.swift:81-86`、`AppModel+Dot.swift:69-74`）。没有工具时间线/步骤列表。
6. **假进度/错误语义问题**：客户端发请求前就显示“正在连接…”（`AppModel+Chat.swift:252`）、“正在连接 Hermes…”（`AppModel+Dot.swift:113`）；服务端在还没收到上游事件前就下发“正在思考…”（`prototype/server.py:2159`）。更具体的是工具失败被渲染成成功：客户端只判断 `phase == "started"`，其余一律“工具完成”（`AppModel+Chat.swift:271-273`、`AppModel+Dot.swift:126-127`）。此外上游 `error` 后若仍收到 `done`，`done` 分支会把 `finished` 置真并清空状态，错误消息可能被“（本轮未产生文本）”吞掉（`AppModel+Chat.swift:278-305`、`AppModel+Dot.swift:128-151`）。
7. **能力与基础设施缺口明确**：无本地持久化/离线缓存；无 APNs/本地通知/实时活动；无语音输入、无 TTS 播放（服务端已有 `/api/nexus/speech` 与 `/api/voice`）；无 String Catalog（`Package.swift` 声明 `defaultLocalization: "zh-Hans"` 但无资源文件，全部硬编码中文）；Markdown 仅支持围栏代码块 + 行内 `AttributedString`；无模型档位/工具技能目录/定时任务的 iOS UI。0.6.1 发布说明提到的模型档位与按会话路由、TTS、技能目录、DSH-m 配对均未进入 HEAD 的 iOS 源码。
8. **版本不一致且发布源码不可复现**：HEAD 的 `project.yml` 与 `AppModel.appVersion` 均为 0.4.0(5)（`ios/project.yml:25-26,43-44`、`AppModel.swift:147`）；当前已发布 `0.6.1(11)` 的元数据只存在于主工作树未提交的 `releases/version.json` / `source.json`，仓库内无 `v0.6.1` tag，也无任何提交的 `project.yml` 为 0.6.1。构建脚本默认版本仍硬编码 0.3.2（`ios/build-unsigned-ipa.sh:6`）。
9. **测试与 CI**：现有 `NexusSelfTest` 是 SwiftPM 可执行目标 + 手写 `check()`（`ios/NexusCore/Tests/NexusSelfTest/main.swift:5-13`），不是 XCTest；`project.yml` 没有测试 target；CI 唯一工作流只做无签名 IPA 构建（`.github/workflows/ios-unsigned-ipa.yml`），没有单测/模拟器测试步骤。M3/M4 必须先补纯逻辑测试与 CI 门禁，再做 UI 替换。

---

## 1. 架构与基础设施

### 1.1 工程结构与构建

| 项 | 事实 | 证据 |
|---|---|---|
| App 入口 | `NexusApp` 直接 `WindowGroup { RootView() }` | `ios/App/NexusApp.swift:1-11` |
| 业务包 | `NexusCore` SwiftPM 包，产物 `NexusCore` + 可执行 `NexusSelfTest` | `ios/NexusCore/Package.swift:1-17` |
| 平台/语言 | iOS 16+ / macOS 13+；Swift tools 5.9；`swiftLanguageVersions: [.v5]` | `ios/NexusCore/Package.swift:6-7,16` |
| Xcode 工程 | XcodeGen `ios/project.yml`；本地包依赖 `NexusCore`；无 test target；无 `NexusHermesKit` | `ios/project.yml:1-56` |
| 部署目标 | iOS 16.0，仅 iPhone（`TARGETED_DEVICE_FAMILY: "1"`），竖屏 | `ios/project.yml:4-6,47-50` |
| 版本 | `CFBundleShortVersionString` / `MARKETING_VERSION` = 0.4.0；build = 5 | `ios/project.yml:25-26,43-44` |
| 权限/能力 | Face ID 说明、`nexus` URL scheme；无麦克风/相机/照片/后台/通知/App Group 声明 | `ios/project.yml:28-41` |
| 构建脚本 | 需要本机 `xcodebuild` + `xcodegen`；默认版本硬编码 0.3.2 | `ios/build-unsigned-ipa.sh:5-6` |
| 资产 | 仅 `Assets.xcassets` 与 AppIcon；无 `.lproj` / `.xcstrings` | `find ios -name "*.lproj" -o -name "*.xcstrings"` 为空 |
| 新增模块目录 | `ios/Modules/NexusHermesKit/` 仅 M0 README，未接入工程 | `ios/Modules/NexusHermesKit/README.md`；`ios/project.yml` 无相关条目 |

### 1.2 入口、导航与状态管理

- 启动门禁：`booting → 未登录(LoginView) → locked(LockView) → MainTabs`（`RootView.swift:8-28`）。`MainTabs` 为 5 个 Tab：Dot / 对话 / 任务 / 工程 / 设备（`RootView.swift:31-63`）；对话 Tab 内再按 `selectedEngine` 分派到模型 / Hermes / DSH Server / DSH Mac / Codex（`ChatView.swift:12-45`）。
- 状态：单一 `AppModel`，`@MainActor ObservableObject`（`AppModel.swift:13-14`）；每个视图 `@ObservedObject var model`，任一 `@Published` 变化都会让相关视图重算。模型/供应商状态按键值字典隔离（`providerMessages[providerId]` 等，`AppModel.swift:68-80`），而旧智能体（Hermes/DSH）仍用 `[String: ...]` 按 agent 维度（`AppModel.swift:82-94`）。
- 导航与弹层：`showOpsCenter` / `showSettings` / `pendingTarget` 是全局 sheet（`RootView.swift:54-62`），深链 `nexus://` 通过 `handleDeepLink` 解析（`AppModel.swift:582-588`），`openTarget` 负责跳转（`AppModel.swift:450-490`）。
- 生命周期：`RootView.task { onAppear }`（`RootView.swift:23`）；`scenePhase == .active` 调 `onForeground()`（`RootView.swift:25-27`），`onForeground` 重开事件流并 `refreshAll()` + `onChatAppear()`（`AppModel.swift:574-579`）。这意味着**前台恢复会重新拉取会话列表/消息**，是流式期间覆盖本地临时消息的触发点之一。

### 1.3 网络层

| 项 | 事实 | 证据 |
|---|---|---|
| 客户端 | `struct APIClient`：`baseURL` + `cookie` + `csrf`，URL 拼接、请求构造、登录、附件、下载 | `APIClient.swift:34-191` |
| 普通请求 | `plainSession`：请求超时 20s，无资源超时设置，禁 Cookie 存储 | `APIClient.swift:80-86` |
| 流式请求 | `streamSession`：请求超时 3600s，资源超时 0；禁 Cookie 存储 | `APIClient.swift:70-78` |
| 错误分类 | `APIError`：`.http(code,msg)` / `.invalidResponse` / `.decoding` / `.noCredential`；`isElevationRequired` 仅识别 403 且消息含“解锁/elevation/高风险” | `APIClient.swift:10-31` |
| 重试/退避 | 普通请求无重试；聊天流无重试；仅全局事件流指数退避 1s→15s | `APIClient.swift:88-99`；`AppModel.swift:526-572` |
| 断点续传 | 仅 `/api/events/stream` 使用 `Last-Event-ID` 和内存 `lastEventSeq` | `AppModel.swift:505-572`；`APIClient.swift:55-68` |
| 聊天 SSE | `streamSSE` POST 一次性读取；忽略帧的 `event:` 名，只解码 `data` 里的 `StreamEvent.type`；无空闲超时/心跳处理 | `AppModel+Chat.swift:37-53` |
| 事件解析 | `SSEParser` 支持注释、`id/event/data`、多行、CRLF；`StreamEvent` 字段 `type/text/stage/message/name/phase/session_id/usage/deliverable/data` | `Models.swift:1120-1176` |
| 服务端鉴权 | 除 `/api/login` 外所有非 GET `/api/*` 经 CSRF 中间件；`_origin_ok` 对无 `Origin` 的原生请求放行 | `prototype/server.py:1894-1907,273-278` |
| 服务端上游超时 | `hermes_get` 默认 12s、`hermes_post` 20s；流式上游 `SSE_CLIENT` 无总超时、连接 8s | `prototype/server.py:124,834-865,2140-2152` |

关键结论：**聊天链路没有“可恢复的 turn”抽象**。服务端 `run_id` 只存在内存 `_active_runs`（`prototype/server.py:2169-2171`）且只用于停止；客户端断线后既不能续接，也不能按 turn 查询结果，只能重新拉 `/messages`（可能滞后/截断）。

### 1.4 鉴权与凭据

- 登录：`AppModel.login` 强制 `https` scheme（`AppModel.swift:220-243`），调 `APIClient.login` → `POST api/login`，从 `Set-Cookie` 提取 `nexus_session=...` 与 `csrf`，不自动保存（`APIClient.swift:134-146`）；随后写入 Keychain（`AppModel.swift:230-232`）。
- Keychain：`kSecClassGenericPassword`，service `com.tianshu.nexus`，`kSecAttrAccessibleAfterFirstUnlock`，无 access group（`APIClient.swift:194-232`）。
- 服务端：Cookie `nexus_session`，30 天（`prototype/server.py:59-60,1933-1937`），`httponly`、`samesite=strict`、按 HTTPS 设 `secure`；登录 5 次失败锁 5 分钟（`prototype/server.py:1918-1930`）。
- 401：`AppModel.decode` / 各 fetch 统一调 `handleUnauthorized()` 清凭据并要求重新登录（`AppModel.swift:275-296,355-381`）；但大量 `try? await client.raw(...)`（如重命名、标记已读、停止）不会处理 401。
- 生物识别：可选 `LAContext` 锁定/解锁（`AppModel.swift:591-610`）；设置页 Face ID 开关（`SettingsView.swift:55-80`）。注意 `biometricAvailable` 只在登录/启动时刷新（`AppModel.swift:204-207,235`）。
- 解锁敏感操作：`POST api/security/unlock` 返回 `elevated_remaining`（`AppModel.swift:619-626`）；服务端 10 分钟有效（`prototype/server.py:2017-2038`）。iOS 目前只有 `performAction` 的重试提示与 Settings 解锁入口，自动化任务写操作尚未接入。
- 无证书固定、无 OAuth/刷新令牌、无服务端 URL 证书校验（`serverURL` 可在登录页改，`RootView.swift:100-105`）。

### 1.5 数据持久化（消息/会话/设备）

| 数据 | 现状 | 证据 |
|---|---|---|
| 服务器地址、选中引擎、草稿、生物识别开关、事件游标、安装日期 | 仅 `UserDefaults` | `AppModel.swift:152-167,153-157,597-600`；`ChatView.swift:219-223`；`SettingsView.swift:114-120` |
| Cookie / CSRF | 仅 Keychain | `AppModel.swift:155-156,230-232,251-254`；`APIClient.swift:194-232` |
| 消息、会话、附件、设备、任务 | 全部内存态；无数据库/文件缓存；退出登录即清空 | `AppModel.swift:251-273`；`SettingsView.swift:100-102` |
| 消息/会话恢复 | 每次进前台/选引擎重新拉接口；无本地乐观队列 | `AppModel.swift:323-353,574-579`；`AppModel+Chat.swift:56-90` |
| 离线 | 无；断网时登录页可重试保留 Keychain，登录后请求直接失败 | `AppModel.swift:214-217`；`APIClient` 无缓存 |

结论：**离线不可用、后台不可恢复**。App 进入后台后聊天 SSE 依赖系统挂起，回来只能 `onForeground` 重拉；没有“运行中任务”本地记录，也没有未读/完成提醒（除全局事件流在前台接收）。

### 1.6 渲染、附件、语音、通知、实时活动、本地化、设计系统

| 能力 | 现状 | 证据 |
|---|---|---|
| Markdown | 自研 `parseMarkdownBlocks`，仅识别 ``` 围栏代码块；行内用 `AttributedString(markdown:)`；代码块有复制按钮、无语法高亮/表格/LaTeX | `Models.swift:1284-1323`；`DesignSystem.swift:329-372` |
| 消息气泡 | 用户气泡纯文本 + 本地图片 + 附件按钮；助手气泡用 `MarkdownText`；`StreamingBubble` 为流式气泡 | `DesignSystem.swift:375-470` |
| 图片 | 用 `fileImporter(.image)`（不是 `PhotosPicker`/相机），单张 ≤8MB，转 base64 放进消息 `images`；服务端最多 4 张、单张 ≤8MB | `ChatView.swift:635-640,880-897`；`AppModel+Chat.swift:255-260`；`prototype/server.py:2615-2626` |
| 文件附件 | `fileImporter(.item)`，单个 ≤10MB，multipart 上传；支持列表/预览/下载/删除 | `ChatView.swift:638-640,880-897`；`APIClient.swift:148-185`；`AppModel+Chat.swift:151-181` |
| 语音输入 / TTS 播放 / 实时语音 | **iOS 无任何实现**；服务端有 `/api/nexus/speech`（POST 文本→MP3，GET 配置）和 `/api/voice` 探测；全双工语音编排在独立 `prototype/voice_rt.py`，默认未配置 | `grep -rn "speech\|tts\|AVAudio\|Speech" ios/NexusCore/Sources` 无命中；`prototype/server.py:2508-2568,2932` |
| 通知 | 仅应用内 `/api/notifications` + 全局事件流；无 `UNUserNotificationCenter`、无 APNs、无本地通知 | `AppModel.swift:375-407`；`grep UNUserNotification` 无命中；`SettingsView.swift:89` |
| 实时活动 | 无 `ActivityKit` / Live Activity；`Info.plist` 无相关配置 | `grep ActivityKit` 无命中；`ios/project.yml:17-41` |
| 本地化 | 无 String Catalog / `.strings` / `.lproj`；全部中文硬编码；日期格式 `zh_CN`；英文回退不存在 | `Package.swift:6`（仅声明）；`grep LocalizedString` 无命中；`Models.swift:1218-1225` |
| 设计系统 | 集中 `DesignSystem.swift`：动态浅/深色 token、间距/圆角/字体、`StatusPill`/`ErrorBanner`/`EmptyStateView`/`KeyValueRow`/`MarkdownText`/`ChatMessageBubble`/`StreamingBubble` 等；`SharedViews.swift` 复用附件/交付物/通知/文件浏览 | `DesignSystem.swift:1-490`；`SharedViews.swift:1-666` |
| 触觉 | `Haptics.impact()/success()` 在发送/完成时调用 | `DesignSystem.swift:151-171`；`AppModel+Chat.swift:253,320` |

---

## 2. 旧 Hermes 板块

### 2.1 双入口与完整用户流程

**入口 A：Dot（底部 Tab，个人会话）**

1. 启动/前台后 `refreshDot()`：并行/顺序请求 `GET api/dot/status`、`api/dot/briefing`、`api/dot/memory`，再按 `dotStatus.session_id` 加载 `GET api/agents/hermes/sessions/{sid}/messages`（`AppModel+Dot.swift:13-52`）。
2. 状态区展示在线/离线、任务/定时/关注计数、当前会话标题与 ID、记忆只读搜索（`DotView.swift:56-222`）。
3. 发送：无会话时先 `POST api/dot/sessions` 创建（`AppModel+Dot.swift:81-97`，服务端 `dot_api.py:125-142`）；本地追加用户消息 → `POST api/agents/hermes/sessions/{sid}/message`（SSE）→ 解析 `delta/status/tool/done/error` → `done` 时本地追加助手消息并清 pending（`AppModel+Dot.swift:99-169`）。
4. 完成后重新 `loadDotMessages(sid)` + `refreshDotBriefingOnly()`（`AppModel+Dot.swift:165-168`），以服务端历史覆盖本地消息。
5. 停止：`POST api/agents/hermes/sessions/{sid}/stop`；本地只改状态文案为“正在请求停止…”，不取消本地流任务（`AppModel+Dot.swift:171-175`）。
6. 新建 Dot 会话：工具栏“+”或“新建 Dot 会话” → `POST api/dot/sessions`（`DotView.swift:26-40,79-92`）。

**入口 B：对话 → Hermes（完整会话管理）**

1. `ChatRootView` 选引擎 → `selectEngine(.hermes)` → `loadSessions("hermes")`：`GET api/agents/hermes/sessions` + `GET api/sessions/overlay?agent=hermes`；自动选最近未归档会话或第一条，再加载消息（`AppModel+Chat.swift:14-34,56-90`）。
2. 会话列表 sheet：搜索/排序/显示归档/重命名/归档/取消归档/新建（`ChatView.swift:776-878`；`AppModel+Chat.swift:92-149,183-217`）。重命名/归档走本地 overlay `PATCH api/agents/{agent}/sessions/{sid}/overlay`（`AppModel+Chat.swift:137-149`）。
3. 发送：保证会话存在（不存在则 `POST api/agents/hermes/sessions`，标题“新会话”，服务端自动加时间戳避免 Hermes 标题唯一冲突，`prototype/server.py:2090-2100`）→ 逐个上传附件（multipart）→ 本地追加用户消息（附件引用拼接进 `text`，图片 base64 放 `images`）→ `streamSSE` → 事件处理（`AppModel+Chat.swift:225-322`）。
4. 附件：`loadAttachments` / 预览 / 下载 / 删除（`AppModel+Chat.swift:151-181`）；预览 sheet 复用 `AttachmentPreviewSheet`（`ChatView.swift:632-634`；`SharedViews.swift:95-197`）。
5. 停止：`POST api/agents/hermes/sessions/{sid}/stop`（`AppModel+Chat.swift:324-328`）。
6. 引用/深链：通知或 briefing 的 `target` 可打开会话（`AppModel.swift:450-490,492-502`）；Hermes 会话同时可出现在“任务”页的 `/api/tasks/v2/hermes/{sid}`（事件库 `events.db`，`prototype/projects_tasks_api.py:781-828`）。“任务”页能展示真实时间线（`TasksView.swift:382-390`），但 Hermes 对话页不展示。

**服务端接口映射（旧 Hermes）**

| iOS 调用 | 服务端路由 | 上游 Hermes/实现 | 备注 |
|---|---|---|---|
| `POST api/login` | `prototype/server.py:1908-1940` | 口令校验 + 签名 Cookie/CSRF | 强制 HTTPS（代理头） |
| `GET api/agents` | `prototype/server.py:2069-2075` → `_agent_hermes` `1020-1038` | `GET /v1/health`（6s）+ `/api/sessions` | `online/status` 来自健康探测 |
| `GET api/agents/hermes/sessions` | `server.py:2077-2089` → `_hermes_sessions` `963-...` | `GET /api/sessions?limit=...` | 过滤 hidden；标题兜底 |
| `POST api/agents/hermes/sessions` | `server.py:2090-2100` | `POST /api/sessions`（id/title/source） | 标题唯一冲突自动加时间 |
| `GET api/agents/hermes/sessions/{sid}/messages` | `server.py:2121-2128` | `GET /api/sessions/{sid}/messages` | `project_hermes_messages` 仅保留 user/assistant 文本 + tool 摘要；截断最近 120 消息 / 80 activities |
| `POST api/agents/hermes/sessions/{sid}/message` | `server.py:2602-2652`（`_send_impl` `2609-2652`） | `POST {HERMES_BASE}/api/sessions/{sid}/chat/stream`（`_hermes_stream` `2140-2212`） | 请求体 `text`、`images`；响应 `text/event-stream`（无 `event:` 名，全是 `data:` JSON） |
| `POST api/agents/hermes/sessions/{sid}/routed-message` | `server.py:2597-2600` → `_send_impl(routed=True)` | 先 `POST /api/sessions/{sid}/model` 锁路由，再流式 | iOS HEAD 未使用；0.6.1 能力 |
| `POST api/agents/hermes/sessions/{sid}/stop` | `server.py:2654-2675` | `POST /v1/runs/{run_id}/stop` | run_id 仅内存；无 run 时 409 |
| `GET api/sessions/overlay?agent=hermes` / `PATCH .../overlay` | `prototype/features_api.py:603-659` | 本地 JSON overlay | 只影响本地显示，不改上游会话 |
| `.../attachments`（GET/POST/PREVIEW/DELETE/download） | `prototype/features_api.py:328-500` | 本地附件目录 | 需 Cookie+CSRF；multipart |
| `GET api/dot/status` / `briefing` / `memory` / `POST api/dot/sessions` | `prototype/dot_api.py:232-...` | `GET /v1/health`、`/api/sessions`、本地 `dot.json` + `USER.md`/`MEMORY.md` | `status` 每次探测健康，且可能 `ensure_session` 自动创建会话 |
| `GET api/events/stream` | `server.py:3063-3108` | SQLite 事件库 + 内存订阅 | `id:` 单调 seq；`Last-Event-ID` 续传；心跳 `: ping` 15s |

**流事件映射（服务端 `_hermes_stream` → iOS 客户端）**

| 上游事件 | 服务端下发 `data`（`prototype/server.py:2140-2212`） | iOS 处理位置 | 现状问题 |
|---|---|---|---|
| `run.started` | `status: 正在思考…` + `task.created/task.stage` 事件 | `AppModel+Chat.swift:269-270`；`AppModel+Dot.swift:124-125` | 固定文案；未记录 run_id |
| `assistant.delta` | `delta: text` | 累加 `pendingText` | 无首 token/空闲超时 |
| `assistant.commentary` | `delta: text` | 同上，混入正文 | 注释与最终答复边界不清 |
| `tool.started/completed/failed` | `tool: {phase,name}` + `task.tool` 事件 | 只覆盖一行 `pendingStatus`（`started`/其它） | `failed` 被显示为“工具完成”；无工具参数/结果/历史 |
| `tool.progress` | `status: 工具执行中 · {name}` | 覆盖状态行 | 仍非结构化 |
| `approval.requested/question.requested` | `status: Hermes 等待你确认（请在 Hermes 客户端处理）` | 覆盖状态行；无操作入口 | 无法在 iOS 完成确认，只能转客户端 |
| `assistant.completed` | `status: Hermes 完成回复` + `task.deliverable` | 覆盖状态行 | 不是真正的结束状态，后面还有 `done` |
| `error` | `error: message` | 设 `streamError`，但随后 `done` 可能覆盖 | 见 §2.3 |
| `done` | `done: {text: final_text, session_id}` | 结束并追加助手消息，或 `done` 携带兜底文本 | 若 `pendingText` 有 commentary，最终文本用前者，丢失 `final_text` |
| 连接异常 | `error: Hermes 连接中断：{type}` | 追加 `⚠️ …` 到消息列表 | 无自动重试/续传 |

### 2.2 已知体验问题逐项定位

> 下表区分“代码可直接推出的确定行为”与“需真机/线上复现验证的触发条件”。行号均为 HEAD `4cb9371`。

| # | 问题 | 代码根因与证据 | 影响/复现条件 | 建议修法 |
|---|---|---|---|---|
| 1 | **无意义断线提示** | ① 流在未收到 `done` 时结束，且无正文，客户端把当前 `pendingStatus` 当作错误消息追加：`AppModel+Chat.swift:293-304`（状态以“正在连接…”开头，`252`）；Dot 同逻辑 `AppModel+Dot.swift:142-151`（`dotPendingStatus` 初始“正在连接 Hermes…”，`113`）。② 服务端 `_hermes_stream` 在异常时发 `error`（`prototype/server.py:2210-2211`），客户端再追加 `⚠️`（`AppModel+Chat.swift:306-316`、`AppModel+Dot.swift:152-159`）。③ 这些提示进入消息数组而非可重试的错误态，之后 `loadSessions` 覆盖可能让提示闪现/消失。 | 弱网、后台切换、代理/网关超时、SSE 被中断；用户看到“⚠️ 正在连接…”或“⚠️ 正在思考…”，没有重试按钮。 | 引入明确的 turn 状态机（connecting/streaming/tool/running/completed/failed/cancelled/stalled）；错误单独呈现并提供“重试本轮”；空连接不产出 assistant 气泡。 |
| 2 | **执行中显示离线** | ① 在线由健康探测计算：`_agent_hermes` 6s `/v1/health`（`server.py:1020-1023`），Dot 5s（`dot_api.py:118-123`）；探测失败即 `online=false`。② 客户端直接渲染：`DotView.swift:61-64,93-97`；`ChatView.swift:656-658`。③ 没有 `running` 状态；Dot 的 `sendDot` 不更新 `dotStatus`（`AppModel+Dot.swift:99-169`），Hermes 头部用 `model.agent("hermes")`，任务事件只刷新 `tasks/dotBriefing/dshMac`（`AppModel.swift:512-523`），不刷新 `agents`。④ 运行态只在服务端内存 `_active_runs`（`server.py:2169-2171`）；会话列表的“运行中”也是近 3 分钟活动启发式：`live = ended_at is None && message_count>0 && last_active<180s`（`server.py:972-978`），客户端在会话列表直接把它渲染成“运行中”（`ChatView.swift:817`），可能把刚聊完的会话误标运行中，也可能漏掉工具执行超过 3 分钟无消息写入的运行中会话。 | Hermes 执行长工具/高负载时 `/v1/health` 超时，或健康探测与流式请求竞争；界面显示“离线”但流仍在输出；或启动时离线后一直显示离线，实际可对话。需线上/真机复现确认健康端点阻塞情况。 | 把“传输在线（health）”与“会话运行态（run）”拆开；运行态以 `task.created/stage/tool/completed/cancelled` 事件和 `_active_runs` 为准；客户端在发送时立即置 `running`，事件流空闲/重连不改变运行态；离线仅用于“无法建立连接且无活动 turn”。 |
| 3 | **无过程展示** | ① 服务端发 `tool` 事件并写 `task.tool`（`server.py:2186-2191`），`/messages` 返回 `activities`（`server.py:870-902`）；② 客户端把 tool 事件压成一行字符串（`AppModel+Chat.swift:271-273`、`AppModel+Dot.swift:126-127`）；③ `loadMessages` 只取 `messages`，`activities` 被丢弃（`AppModel+Chat.swift:78-90`、`AppModel+Dot.swift:65-78`，`MessagesResponse.activities` 定义在 `Models.swift:321-327`）；④ 任务页已有 `TaskV2Detail.timeline` 渲染（`TasksView.swift:382-390`），但 Hermes 对话页未复用。 | 用户只看到“正在调用 bash/工具完成”，看不到步骤、参数、结果、耗时；长任务无法判断卡在哪。 | 建立 `HermesEvent` 结构化模型（tool call id、name、phase、args、结果摘要、时间）；流内展示步骤列表/折叠时间线；历史消息用 `/messages` 的 `activities` 或 `/api/tasks/v2/hermes/{sid}` 时间线补齐；复用 `TaskV2Detail` 行样式。 |
| 4 | **假进度** | ① 客户端请求前写“正在连接…”（`AppModel+Chat.swift:252`、`AppModel+Dot.swift:113`）；② 服务端在未收到上游事件前固定发“正在思考…”（`server.py:2159`），`assistant.completed` 固定发“Hermes 完成回复”（`server.py:2200`）；③ 工具失败被渲染成“工具完成”：只有 `phase == "started"` 分支，其他全归“工具完成”（`AppModel+Chat.swift:271-273`、`AppModel+Dot.swift:126-127`）；④ `StreamingBubble` 只有无限 `ProgressView` + 文本（`DesignSystem.swift:440-470`），无真实耗时/阶段/取消状态；⑤ 会话列表“运行中”来自 `last_active<180s` 启发式（`server.py:972-978`，`ChatView.swift:817`），非真实运行态。 | 任何工具失败、审批等待、网络挂起都显示成正常进度；用户误判任务在推进。 | 状态文案只来自真实事件（连接中/首 token/工具运行/等待确认/停止中/已取消）；区分 `completed`/`failed`/`cancelled`；用 `task.tool` 的 `phase` 枚举；不显示没有数据支撑的百分比或“完成”。 |
| 5 | **重复消息** | ① 发送按钮在附件上传完成前未置忙：`streaming[agent]` 在附件上传后才置 true（`AppModel+Chat.swift:225-253`），上传期间可再次点击，两个 `send` 都通过 `guard streaming != true`（`228`），各自追加用户消息并同时流式；② 流结束后 `send` 先置 `streaming=false`（`318-319`）再 `await loadSessions`（`321`），这段窗口可再次发送，`loadSessions` 的响应会覆盖/合并错乱；③ 流式期间 `onForeground → refreshAll → onChatAppear → loadSessions` 会用服务端历史覆盖本地 `messages`（`AppModel.swift:574-579`；`AppModel+Chat.swift:56-90`），而原 SSE 回调仍会向 `messages[agent]` 追加 `done`（`283`），可能重复助手消息；④ 客户端消息无服务端 ID，`MessageRow.id` 被忽略（`AppModel+Chat.swift:81-86`；`Models.swift:235-240`），无法按 ID 去重/对账；⑤ Dot 同样在 `done` 后 `loadDotMessages` 覆盖（`AppModel+Dot.swift:128-134,165-168`）。 | 弱网/大附件/连点发送、完成后立刻再发、切后台再回前台；重复用户气泡或重复助手气泡。需真机复现确认时序。 | 发送入口单飞锁（上传前置 busy）；乐观消息带客户端 `clientMessageId` + 幂等键；流式结果先按 turn 暂存、完成后用服务端消息 ID 合并去重；前台刷新只做增量对账，不覆盖进行中的 turn；SSE 断点恢复按 `run_id`/消息 ID 去重。 |
| 6 | **切换丢任务** | ① `selectSession` 直接替换 `currentSessionId[agent]` 并 `loadMessages` 覆盖 `messages[agent]`（`AppModel+Chat.swift:183-187`），此时 `streaming[agent]` / `pendingText[agent]` 仍为 true，新的会话页会显示旧任务的流式气泡，旧会话的回复被丢弃（回调仍写入 `messages[agent]`，`278-284`）；② 新建会话按钮在流式期间可用，`newSession` 把 `messages[agent]=[]` 并切到新会话（`AppModel+Chat.swift:197-217`；`ChatView.swift:659-665,851-860`），旧流继续写入；③ 切引擎回来 `selectEngine(.hermes)` 会 `loadSessions`，同样覆盖进行中的数组（`AppModel+Chat.swift:14-34`）；④ 无 `turn`/`session` 绑定，`streaming` 是 per-agent（`AppModel.swift:86`）。 | 生成中切换会话/新建会话/切引擎再切回/Hermes 回到前台；表现为回复“没回来”、部分文本消失、或出现在另一个会话里。 | 状态按 `(agent, sessionId)` 建 store；每个 turn 有独立 `turnID` 与所属 session；切换只切视图，不取消 turn；失败/完成结果写回原 session 并标记未读；明确“后台运行中”标识；禁止在流式期间隐式覆盖。 |
| 7 | **键盘遮挡** | ① Hermes 对话页是 `VStack { header; ErrorBanner; messagesView; composer }`（`ChatView.swift:620-630`），`messagesView` 是 `ScrollView`（`671-697`），只在消息数量/`pendingText` 变化时滚到底（`694-695`），键盘出现/输入框增高（`TextField(axis: .vertical)` `lineLimit(1...5)`，`740-741`）不会触发滚动；无 `@FocusState`/键盘通知/`scrollDismissesKeyboard`；② Dot 用 `.safeAreaInset(edge: .bottom) { composer }`（`DotView.swift:45`），输入框会随键盘上移，但同样只在消息/文本变化时滚到底（`46-51`）。③ 键盘避让依赖系统默认，未显式 `.ignoresSafeArea(.keyboard)`（`grep` 无命中）。 | 真机输入多行文本或键盘弹出后，最新消息/输入框上方的上下文被键盘遮挡；iPhone 小屏更明显（需真机验收，`docs/10-iPhone真机验收清单.md:48`）。 | 用 `safeAreaInset` 统一承载 composer；监听键盘/focus 变化并滚动到底部锚点；发送后失焦/收起键盘；用 `ScrollViewReader` + `scrollDismissesKeyboard(.interactively)`；真机测试矩阵覆盖小屏/横屏（当前仅竖屏）。 |

补充说明（与上述问题直接相关）：
- **错误被 `done` 吞掉**：`error` 只设置 `streamError`（`AppModel+Chat.swift:286-288`），后续 `done` 会置 `finished=true` 并追加最终文本（`278-285`）；循环结束后 `if !finished` 不成立（`293`），因此既有错误不展示，还可能显示“（本轮未产生文本）”。Dot 同构（`AppModel+Dot.swift:128-151`）。
- **停止竞态**：停止只在 `_active_runs` 有 `run_id` 时成功，`run_id` 要等上游 `run.started` 才写入（`server.py:2169-2171`）；客户端发送后立刻点停止会得到 409，但客户端用 `try?` 忽略（`AppModel+Chat.swift:324-328`；`AppModel+Dot.swift:171-175`），界面停在“正在请求停止…”。需要本地取消 + 服务端重试/幂等 + 明确错误反馈。
- **历史截断**：服务端 `project_hermes_messages` 只返回最近 120 条消息/80 条 activities（`server.py:902`；DSH 为 `956`），iOS `/messages` 默认 `limit=150`（`server.py:2121-2128`），长会话更早内容不可见，且无分页/“加载更早”。
- **审批/提问无法在 iOS 处理**：服务端只下发“请在 Hermes 客户端处理”的文案（`server.py:2194-2195`），没有 approval/question 的结构化事件或应答接口；若官方 Hermes iOS 协议支持，应在 NexusHermesKit 中补。
- **通知跳转**：`openTarget` 对 `session` 只设置引擎并 `selectSession`（`AppModel.swift:469-490`），若会话已归档/被过滤，`selectSession` 仍会加载（直接按 ID），但列表未同步；可接受但需测试。
- **重复/乱序事件**：全局事件流按 `seq <= lastEventSeq` 去重（`AppModel.swift:543-547`），聊天流没有 seq/ID，不能去重。

---

## 3. 能力缺口矩阵

> 状态：✅ 已有可用 / ⚠️ 有但不完整或存在缺陷 / ❌ 缺失。

| 能力 | 旧 iOS 现状 | 证据 | NexusHermesKit 目标 | 处置 |
|---|---|---|---|---|
| 传输（REST/JSON） | ✅ `APIClient`；无重试/统一错误分类 | `APIClient.swift:34-105` | 统一 `Transport`：超时、重试、错误分类、401/403、脱敏日志 | 复用+重写 |
| 流式对话 | ⚠️ 一次性 POST SSE；无重连/续传/空闲超时 | `AppModel+Chat.swift:37-53` | 可恢复 turn 流、事件类型化、心跳/超时、取消 | 替换 |
| 全局事件 | ✅ `/api/events/stream` + `Last-Event-ID` + 退避 | `AppModel.swift:505-572` | 事件总线客户端，支持按 session/agent 订阅；与聊天 turn 关联 | 复用+扩展 |
| WebSocket | ❌ 无（`grep WebSocket` 无命中） | `ios/NexusCore/Sources` | 若官方 Hermes iOS 需要，再在 Transport 层抽象；当前无需 | 按 M1 结论新增 |
| 鉴权 | ✅ Cookie+CSRF+Keychain；Face ID；敏感解锁 | `APIClient.swift:134-232`；`AppModel.swift:194-281` | `Auth` 模块：凭据存储协议、单飞刷新、统一 401 处理 | 复用+重写 |
| 会话管理 | ⚠️ 列表/切换/重命名/归档；状态 per-agent；无分页；选会话与流式冲突 | `AppModel+Chat.swift:56-217`；`ChatView.swift:776-878` | `Sessions`：session store、按会话隔离、分页、归档覆盖层 | 替换状态层 |
| 消息发送/对账 | ⚠️ 本地乐观追加 + 完成后整表覆盖；无 ID/幂等 | `AppModel+Chat.swift:225-322` | `Messages`：clientMessageId、服务端 ID 合并、去重、失败重试 | 重写 |
| 过程/工具事件 | ⚠️ 仅一行状态；历史 activities 丢弃 | `AppModel+Chat.swift:78-90,271-273` | `Events`：tool call 生命周期、参数/结果摘要、时间线 | 新增 |
| 模型档位/路由 | ❌ iOS 未接 `/api/providers/capabilities` 与 `routed-message` | `prototype/providers_api.py:1152`；`prototype/server.py:2597-2650` | `Capabilities`：模型能力/档位、按会话锁路由、错误 409 处理 | 新增 |
| 工具/技能目录 | ❌ 无 iOS UI/调用 | `prototype/server.py:1950-1960` | `Capabilities`：`/api/nexus/tools`、`/api/nexus/catalog` | 新增 |
| 自动化（Hermes jobs） | ❌ iOS 只有 DSH schedules 只读/DSH Mac 任务；Hermes `/api/jobs` 未接 | `AppModel+Chat.swift:355-361`；`prototype/server.py:1958-2005` | `Automations`：列表/创建/编辑/暂停/恢复/运行/删除，需敏感解锁 | 新增 |
| 语音（TTS） | ❌ iOS 无；服务端 `/api/nexus/speech` 已实现（需豆包授权） | `prototype/server.py:2508-2568` | `Voice`：配置检查、文本→MP3 播放、缓存/取消、错误 503/429 | 新增 |
| 语音输入/全双工 | ❌ iOS 无；服务端 `voice_rt.py` 默认未配置 | `prototype/voice_rt.py:1-40` | 先做 TTS；ASR/全双工按官方协议与授权决定 | 待 M1 确认 |
| 附件 | ✅ 上传/图片/预览/下载/删除；无相册/相机/本地缓存 | `APIClient.swift:148-185`；`ChatView.swift:880-897` | `Attachments`：PhotosPicker/相机、压缩、断点重试、缓存、校验 | 复用+增强 |
| 通知 | ⚠️ 仅应用内；无推送/本地通知 | `AppModel.swift:375-407` | `Notifications`：应用内中心 + 本地通知（无付费账号时降级）；推送需单独评估 | 新增 |
| 实时活动 | ❌ 无 | `grep ActivityKit` 无命中 | 不纳入 M3；M6 后评估需付费账号/Info.plist | 暂缓 |
| 本地化 | ❌ 无 String Catalog，硬编码中文 | `Package.swift:6`；全源码 | `Localization`：String Catalog（zh-Hans 默认，英文回退），模块内资源 | 新增 |
| 设计系统/视图 | ✅ 基础 token/组件；Hermes 专用视图耦合在 `ChatView`/`DotView` | `DesignSystem.swift`；`ChatView.swift:596-898`；`DotView.swift:3-280` | `Views`：Hermes 会话视图、流式/工具时间线、错误/重试、键盘与安全区 | 替换 Hermes 视图 |
| 测试 | ⚠️ 自测可执行目标，非 XCTest，无 CI 步骤 | `NexusSelfTest/main.swift`；CI | `Tests`：SwiftPM XCTest + 可选模拟器 UI 测试 | 新增 |
| 离线缓存 | ❌ 无 | `AppModel.swift:251-273` | 可选：最近会话/草稿/待发队列（需先定隐私策略） | 后续 |
| 版本/发布 | ⚠️ 0.4.0(5) 源码 vs 0.6.1(11) 发布；无 tag/提交对应 | 见 §5 | 单版本源、CI 校验、发布 PR 流程 | 修复 |

---

## 4. NexusHermesKit 接入/替换方案

### 4.1 模块划分与现有文件映射

| 模块 | 现有代码/文件（证据） | 复用 | 新增/替换建议 | 建议所有权 |
|---|---|---|---|---|
| **Transport** | `APIClient.swift:34-191`（URL 拼接、headers、plain/stream session、raw/decode、附件、登录）；`AppModel+Chat.swift:37-53`（`streamSSE`）；`AppModel.swift:526-572`（`eventLoop`）；`Models.swift:1120-1176`（SSE 解析/事件） | `SSEParser`、URLSession 配置思路、错误 JSON 提取（`APIClient.errorMessage`） | 新建 `Transport/`：`NexusHTTPClient`、`SSEClient`、`APIError`（含 `unauthorized`/`forbiddenElevation`/`offline`/`timeout`/`server`/`decoding`）、重试策略、日志脱敏；替换 `streamSSE`/`eventLoop` 的网络部分 | 轨道 A（基础层） |
| **Auth** | `APIClient.swift:134-146,194-232`（login/Keychain）；`AppModel.swift:194-281`（bootstrap/login/logout/clear/401）；`AppModel.swift:591-626`（生物识别/敏感解锁）；`RootView.swift:79-181`（登录/锁屏） | Keychain 存储、Face ID 流程、解锁 sheet（`SharedViews.swift:35-93`） | 新建 `Auth/`：`AuthSession`（cookie/csrf/expiry）、`CredentialStore` 协议（Keychain/内存）、单飞 401 登出、服务地址校验；替换 `AppModel` 认证字段 | 轨道 A |
| **Sessions** | `AppModel+Chat.swift:56-149,183-217`（会话/overlay/新建/选择）；`AppModel+Dot.swift:13-97`（Dot 状态/会话）；`Models.swift:223-243,294-315`；`ChatView.swift:776-878`；`DotView.swift:56-114` | overlay 接口、排序/搜索逻辑、`SessionItem` 模型 | 新建 `Sessions/`：`SessionStore`（按 `(agent, sessionId)`，`currentSession` 与 `turns` 分离）、分页、归档、运行时状态；替换 per-agent 字典 | 轨道 B |
| **Messages** | `AppModel+Chat.swift:78-90,219-322`；`AppModel+Dot.swift:65-78,99-169`；`Models.swift:182-197,235-240`；`DesignSystem.swift:375-470`（气泡）；`ChatView.swift:671-774`；`DotView.swift:225-279` | `ChatMessageBubble`/`StreamingBubble` 视觉、草稿持久化 | 新建 `Messages/`：`MessageStore`、`ChatMessage`（增加服务端 id/clientId/turnId/status）、发送队列、去重合并、乐观更新；替换 `send`/`sendDot` | 轨道 B |
| **Events** | `Models.swift:1120-1176`（SSE/StreamEvent）、`Models.swift:336-...`（TaskEvent）、`Models.swift:603-660`（TaskV2/TaskV2Detail）、`AppModel.swift:505-572`、`TasksView.swift:382-390`、`AppModel+Operations.swift:28-47` | `SSEParser`、`TaskEvent`、`TaskV2Detail` 时间线 UI 结构 | 新建 `Events/`：`HermesEvent`（status/delta/tool[started/completed/failed]/approval/question/deliverable/done/error/cancelled）、`TurnState` 状态机、按 session 订阅、事件到 UI 的 reducer；替换零散 `switch ev.type` | 轨道 A（与轨道 B 共同定义 reducer） |
| **Capabilities** | iOS 无对应；服务端 `prototype/providers_api.py:1152`（模型档位）、`prototype/server.py:1950-1960`（tools/skills）、`prototype/providers_api.py:1174-1180`（catalog） | `Provider` 模型、`Models.swift` 的 capabilities 字段、`ProvidersView` 框架 | 新建 `Capabilities/`：模型能力/档位模型、工具/技能目录、能力探测与缓存；`/routed-message` 路由参数（provider/model/effort）与 409 处理 | 轨道 C |
| **Automations** | iOS 无 Hermes jobs；DSH 只读 `AppModel+Chat.swift:355-361`、`DshSchedule` 模型；敏感解锁 `AppModel.swift:619-626` | `UnlockSheet`、`performAction` 审计模式 | 新建 `Automations/`：Hermes `/api/jobs` 列表/CRUD/动作；调用前要求 elevated；冲突/未确认错误显式提示 | 轨道 C |
| **Voice** | iOS 无；服务端 `prototype/server.py:2508-2568`（TTS）、`2932`（/api/voice）、`prototype/voice_rt.py`（全双工编排，默认未配置） | 无 | 新建 `Voice/`：`SpeechService`（`GET/POST /api/nexus/speech`）、`AVAudioPlayer` 播放/取消/缓存、503/429 错误展示；语音输入/实时语音待 M1 协议确认 | 轨道 C |
| **Attachments** | `APIClient.swift:148-185`；`AppModel+Chat.swift:151-181`；`ChatView.swift:635-640,699-774,880-897`；`SharedViews.swift:95-197` | multipart 上传、`AttachmentPreviewSheet`、列表/删除 | 新建 `Attachments/`：`AttachmentService`、`AttachmentPicker`（PhotosPicker+fileImporter）、压缩/大小校验、缓存、下载断点重试；替换 `ModelChatView`/`HermesChatView` 重复的 picker 逻辑 | 轨道 C |
| **Notifications** | `AppModel.swift:375-407`；`Models.swift` NotifItem；`SharedViews.swift:333-416`；`OpsView` | 应用内通知中心与已读 API | 新建 `Notifications/`：应用内通知 store、`UNUserNotificationCenter` 本地通知（可选）、提醒策略；APNs 需付费账号/单独评估 | 轨道 C |
| **Localization** | 无资源文件；`Package.swift:6` 仅声明 `zh-Hans`；所有中文硬编码 | 现有中文文案为基线 | 新建 `Localization/` + `Localizable.xcstrings`（zh-Hans 默认，en 回退），首期只把 Hermes 模块文案抽离；后续迁移全局 | 轨道 D |
| **Views** | `RootView.swift:222`（导航壳）；`ChatView.swift:12-98`（引擎切换）、`596-898`（Hermes 对话）；`DotView.swift:3-280`；`DesignSystem.swift`；`SharedViews.swift` | DesignSystem token/组件、`UnlockSheet`、`AttachmentPreviewSheet`、`TaskDetailV2View` | 新建 `NexusHermesKitUI`：`HermesChatView`（含过程/工具时间线、错误/重试、会话切换不中断）、`HermesDotView`、`HermesSessionsView`；保留 `RootView` 壳，旧视图先并存开关 | 轨道 D（需避开轨道 B 的模型路径） |
| **Tests** | `ios/NexusCore/Tests/NexusSelfTest/main.swift`（304 行手写自测）；`Package.swift:10-15`（无 testTarget）；CI 无测试 | `check()`/`decode()`/SSE/StreamEvent fixture 思路 | 新建 `NexusHermesKit/Tests/NexusHermesKitTests`（XCTest）；按 §6 加契约/reducer/store 测试；CI 加步骤 | 轨道 E |

### 4.2 SwiftPM 接入 `project.yml` 与依赖方向（风险点）

目标：`ios/Modules/NexusHermesKit/` 成为本地 SwiftPM 包，接入 XcodeGen 与 CI。建议分两步，避免与现有 `NexusCore` 形成循环依赖：

- **步骤 1（M2，先接核心）**：`NexusHermesKit/Package.swift` 暴露库 `NexusHermesKit`（Foundation-only：Transport/Auth/Sessions/Messages/Events/Capabilities/Automations/Voice/Attachments/Notifications/Localization 的逻辑与模型，无 SwiftUI）。`ios/project.yml` 增加：

  ```yaml
  packages:
    NexusCore:
      path: NexusCore
    NexusHermesKit:
      path: Modules/NexusHermesKit
  targets:
    Nexus:
      dependencies:
        - package: NexusCore
          product: NexusCore
        - package: NexusHermesKit
          product: NexusHermesKit
  ```

  同时让 `NexusCore` 可选依赖 `NexusHermesKit`（若要让 `NexusCore` 内的 AppModel 调用新核心，需在 `Package.swift` 增加依赖；但建议先在 App/适配层桥接，避免让 `NexusCore` 反向污染）。

- **步骤 2（M3/M4，接 UI）**：新增 `NexusHermesKitUI` 目标（SwiftUI，依赖 `NexusHermesKit` + `NexusCore` 仅取 DesignSystem/SharedViews），或反过来让 `NexusHermesKitUI` 自带最小设计 token、完全不依赖 `NexusCore`。**不要把 `NexusHermesKitUI` 再反向依赖进 `NexusCore` 并由 `NexusCore` 引用它**，否则 `NexusCore → NexusHermesKitUI → NexusCore` 成环。推荐落地：
  - 把 `RootView`/`MainTabs` 留在 `NexusCore`，但 Hermes 新视图通过协议/闭包注入（`NexusCore` 不直接 import UI 包）；或
  - 将 `RootView.swift`、`MainTabs` 与 App 壳移到 `ios/App`（App target 同时依赖 `NexusCore` + `NexusHermesKitUI`），`NexusCore` 只留通用组件与旧视图。后者更清晰，但改动面大，适合 M4 一次切换。
  
  风险：XcodeGen 对本地包 target 的 `resources`（String Catalog）需显式声明；若 `NexusHermesKitUI` 依赖 `NexusCore` 的 public 类型，注意 `DesignSystem` 中很多组件是 `public` 可直接用，但 `ChatView`/`DotView` 等是 internal（无法跨包引用），需要提升可见性或复制适配层。

- **CI**：现有 workflow 只跑 `xcodegen generate` + `xcodebuild build`（`.github/workflows/ios-unsigned-ipa.yml:78-90`）。接入后应在同一 `macos-15` job 或独立 job 增加：
  1. `swift test --package-path ios/Modules/NexusHermesKit`（纯逻辑，最快）；
  2. `swift run --package-path ios/NexusCore NexusSelfTest`（现有自测；或改为 XCTest）；
  3. 可选模拟器测试（需 test target + 模拟器 runtime，见 `TEST-PLAN.md`）。
  本地包路径变化会影响 XcodeGen 的 scheme 生成与 SPM 缓存；在 CI 首次解析本地包不需要网络，但 Xcode 版本锁定仍需保留 16.4 / iOS 18.5（`.github/workflows/ios-unsigned-ipa.yml:61-68`）。

- **版本冲突**：`ios/project.yml` 的 `packages` 键名不能与 target 同名冲突；本地包 `Package.swift` 需设置 `platforms: [.iOS(.v16)]`（可同时 `.macOS(.v13)` 便于 `swift test` 在 macOS 运行，但 UI target 需 `#if canImport(UIKit)`）。Swift 5 模式与现有 `swiftLanguageVersions: [.v5]` 保持一致，避免 Swift 6 并发检查一次性引入大量 warning/error。

### 4.3 替换与分阶段实施建议

- **P0（M1/M2，无 UI 替换）**：冻结 `HermesEvent`/`TurnState`/`SessionStore` 契约；搭建 `NexusHermesKit` 包与 XCTest；实现 Transport/Auth/Events 核心并给旧 `APIClient` 做适配（新旧并存）。验收：纯逻辑测试全绿；旧 App 行为不变。
- **P1（M3，先修状态模型）**：用 `SessionStore` + `MessageStore` 重写 `send/sendDot/loadMessages/selectSession` 的状态管理；实现：
  - 每会话独立 turn，流式回调绑定 `(sid, turnID)`；切换/新建/切引擎不打断、不串写；
  - 发送单飞锁 + 幂等 `clientMessageId` + 服务端消息 ID 合并去重；
  - `TurnState` 状态机（connecting → streaming/tool → completed/failed/cancelled），只有真实事件驱动状态；错误/停止/断线显式展示与重试；
  - `tool` 事件结构化，对话页内展示时间线（可复用 `TaskV2Detail` 的时间线数据）。
  验收：自动测试覆盖切换、重复发送、断线、错误后 done、停止 409 等 reducer 用例；旧 UI 可用新 store 驱动。
- **P2（M4，视图与能力）**：迁移 `HermesChatView`/`DotView` 到新视图；键盘安全区、会话列表分页/归档、附件 PhotosPicker、本地通知（可选）、TTS 播放、模型档位与工具/技能目录、Hermes 定时任务（敏感解锁）；String Catalog 首期迁移 Hermes 模块。验收：模拟器/真机交互清单 + 快照/UI 冒烟。
- **P3（M5/M6）**：文档、验收矩阵、版本号统一（见 §5）、CI 测试门禁、真机 SideStore 验证。发布动作单独确认，不自动升级生产。
- **P4（暂缓）**：实时活动、APNs、全双工语音、离线缓存；待账号能力（付费开发者）与 M1 官方协议结论明确后再做。

### 4.4 核心改动文件与建议所有权

| 轨道 | 建议 owner | 独占/主要文件 | 依赖 |
|---|---|---|---|
| A Transport/Auth/Events 基础 | 工程师 A | 新增 `ios/Modules/NexusHermesKit/Sources/NexusHermesKit/{Transport,Auth,Events}/**`；`ios/NexusCore/Sources/NexusCore/APIClient.swift`；`Models.swift` 的 SSE/StreamEvent 部分；`ios/NexusCore/Package.swift` | 无 |
| B Sessions/Messages 状态 | 工程师 B | 新增 `Sessions/`、`Messages/`；`AppModel+Chat.swift`（会话/发送/停止段）；`AppModel+Dot.swift`（状态/发送段）；`Models.swift` 的会话/消息模型 | A 的契约 |
| C Capabilities/Automations/Voice/Attachments/Notifications | 工程师 C | 新增 `Capabilities/`、`Automations/`、`Voice/`、`Attachments/`、`Notifications/`；`ProvidersView.swift`（仅档位接入） | A |
| D Views/Localization | 设计师/工程师 D | 新增 `NexusHermesKitUI/**`、String Catalog；`ChatView.swift:596-898`、`DotView.swift`（替换时一次性迁移）；`RootView.swift`（如需移壳） | B 的 store、A 的事件 |
| E Tests/CI/版本 | 工程师 E | 新增 `ios/Modules/NexusHermesKit/Tests/**`；`.github/workflows/ios-unsigned-ipa.yml`；`ios/project.yml`；`ios/NexusCore/Tests/NexusSelfTest/main.swift`（版本断言） | A/B/C |
| 服务端（只读参考） | 不分配修改 | `prototype/server.py`、`dot_api.py`、`providers_api.py` 等仅作为契约依据；如需改服务端单独立项 | — |

**冲突热点文件**（必须单 owner、按顺序合并）：`AppModel.swift`（尤其 `refreshAll`/`eventLoop`/`onForeground`）、`AppModel+Chat.swift`、`AppModel+Dot.swift`、`Models.swift`（1577 行的大杂烩）、`project.yml`、workflow、`releases/*`。建议 A/B 先定义协议与 reducer，C/D 只通过新模块接口接入，避免同时编辑上述文件。

---

## 5. 版本与构建事实

### 5.1 事实核对

| 来源 | 版本 / 构建 | 证据/命令 |
|---|---|---|
| 专项 worktree HEAD `project.yml` | **0.4.0 / 5** | `ios/project.yml:25-26,43-44`；`git show HEAD:ios/project.yml` |
| HEAD `AppModel.appVersion` | **0.4.0** | `AppModel.swift:147`；自测断言 `NexusSelfTest/main.swift:103` |
| HEAD `releases/version.json`（worktree） | **0.4.0 / 5** | `git show HEAD:releases/version.json`（worktree 未含 0.6.1） |
| 当前发布（主工作树未提交元数据） | **0.6.1 / 11**，`published_at=2026-12-24T16:36:30Z`，IPA `Nexus-0.6.1-unsigned.ipa`，SHA `226c4a94…` | 只读读取 `/opt/data/nexus/releases/version.json`；`/opt/data/nexus/releases/source.json`；`git -C /opt/data/nexus status` 显示两文件为 `M` |
| 发布说明的 0.6.1 内容 | 模型能力档位与按会话路由、豆包 seed-tts-1.0 语音合成、技能目录与工具清单、设备状态修正、DSH-m 手机连接界面 | `/opt/data/nexus/releases/version.json` 的 `notes`（只读） |
| 仓库 tag | 无 `v0.6.1`；最新 iOS tag 为 `v0.4.0` | `git tag --list` |
| 任何提交的 0.6.1 `project.yml` | 未找到；`git show v0.4.0:ios/project.yml` 为 0.4.0(5) | 本地 `git log --all` / tag 检查 |
| 构建脚本默认版本 | `VER="${1:-0.3.2}"` 与 HEAD 0.4.0 不一致 | `ios/build-unsigned-ipa.sh:6` |
| CI 版本校验 | 仅把构建出的 Info.plist `CFBundleShortVersionString` 与输入 `VER` 比对；未校验 `project.yml` 或 `AppModel.appVersion`；输入 `version` 默认 `0.4.0` | `.github/workflows/ios-unsigned-ipa.yml:4-9,91-110` |
| 0.6.1 发布事实 | 主工作树未提交的 `releases/*` 有 0.6.1(11) 且 IPA 大小 10,658,620 字节（0.4.0 为 2,800,040） | `/opt/data/nexus/releases` 只读文件属性；`results/nexus061_evidence.json`（仅参考，未提交、不含密钥） |

结论：**当前发布 0.6.1(11) 无法由本专项分支 HEAD 源码复现**；源码版本与发布元数据脱节，且 0.6.1 的 iOS 侧改动（档位路由、TTS、技能目录、DSH-m 配对等）不在 HEAD 的 `ios/` 中。该事实需在 M3 开始前由路由确认：若 M3 基于 HEAD 0.4.0，会把已发布的 0.6.1 能力当作“待新增”重复实现；若要基于 0.6.1 源码，需要找到其构建来源/工作树。

### 5.2 专项分支版本策略建议

1. **不修改 `master`，不提交主工作树未提交的 `releases/*`、`results/*`**；`0.6.1(11)` 已是发布版本，不能把发布号降回 0.4.0 或重复发布 0.6.1。
2. 在专项分支（或后续集成分支）确定下一次发布版本，建议 **0.7.0 / build 12**（新功能 + 架构替换，语义化小版本升级）。在 M3 集成前先做一个**独立版本提交**：
   - `ios/project.yml`：`CFBundleShortVersionString`、`MARKETING_VERSION` → `0.7.0`；`CFBundleVersion`、`CURRENT_PROJECT_VERSION` → `12`；
   - `AppModel.swift:147` `appVersion` → `0.7.0`；
   - `NexusSelfTest/main.swift:103` 断言同步；
   - 在 CI 中增加 guard：解析输入 `version` 与 `project.yml` 的版本/构建号必须一致，否则 `skip/fail`，避免出现“输入 0.6.1、工程 0.4.0 构建失败”或“未知来源发布”。
3. **单一版本源**：优先只保留 `project.yml` 的 `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION`，用 `Info.plist` 读取展示（需要把 `NexusCore` 的 `appVersion` 改为由 Bundle 读取，或在生成阶段注入），保留自测断言但更新为期望值。若短期不改代码，至少让 CI 校验三处一致。
4. `ios/build-unsigned-ipa.sh` 的默认版本改为从 `project.yml` 读取或强制参数；不再硬编码 0.3.2。
5. 发布元数据（`releases/version.json`、`source.json`）只在**发布阶段、经用户明确批准**后更新，使用独立提交/PR，记录 IPA SHA 与构建号；不把主工作树未提交的 0.6.1 元数据带入专项提交（它们会被 0.7.0 覆盖，造成历史丢失）。
6. 若必须立即修复 0.6.1 生产线，应先由路由确认 0.6.1 源码来源；本专项不自行改写发布号。

---

## 6. 测试与 CI 建议（摘要，详见 `TEST-PLAN.md`）

- 现有 `NexusSelfTest`：SwiftPM 可执行目标（`ios/NexusCore/Package.swift:10-15`），手写 `check(_:_:)` 统计失败（`main.swift:5-13`），覆盖 SSE 解析（`15-31`）、StreamEvent（`46-61`）、Dot（`87-104`）、任务/工程/设备/运维/深链（`106-266`）、附件/Markdown/请求头/设计 token（`268-301`）。**不是 XCTest，没有 test target，CI 未运行**。
- 可复用：`check()` 断言模式、JSON fixture 解码、`SSEParser` 边界用例、`APIClient` 请求头/URL 拼接用例、`TaskStopEndpoint` 路由断言；注意 `main.swift:103` 的版本断言会在版本升级时失败，必须同步。
- 最小 CI 增补（macOS 15 / Xcode 16.4）：
  1. 独立 `test` job：`swift run --package-path ios/NexusCore NexusSelfTest`；
  2. 新包 `swift test --package-path ios/Modules/NexusHermesKit`；
  3. 可选模拟器 job：`xcodegen generate` 后 `xcodebuild test -project ios/Nexus.xcodeproj -scheme Nexus -destination 'platform=iOS Simulator,name=iPhone 16,OS=18.5'`（需先在 `project.yml` 增加 test target；模拟器 runtime 是否预装需在 CI 实测）；
  4. 测试失败阻断 IPA 构建（`needs: [test]`），保留现有 guard 去重逻辑。
- 自动化测试骨架见 `TEST-PLAN.md`（Transport、StreamReducer/TurnState、SessionStore 切换隔离、重复发送去重、错误后 done、停止 409、Dot 在线/运行态、附件、能力/定时/语音、契约 fixture），全部使用合成数据/无真实令牌。

---

## 7. 风险与待确认项

1. **未编译/未运行**：本机无 Swift/Xcode，所有结论为静态审计；M3 开始前必须在 macOS CI 或真机上跑一次 `NexusSelfTest` 与新增测试。`NexusSelfTest` 依赖 `SwiftUI`，不能在 Linux 上运行。
2. **“执行中显示离线”的真实触发条件未实测**：从代码可确认状态来源是 5s/6s 健康探测、客户端无运行态、无刷新；但 Hermes `/v1/health` 在长任务期间是否会被阻塞/超时，需要线上或隔离实例用长工具调用复现（不改生产）。
3. **重复消息/切换丢任务的具体时序**：静态推导出多个触发路径（附件上传窗口、完成后 `loadSessions` 窗口、前台刷新覆盖、流式期间切会话/切引擎），需在模拟器/真机用可控延迟的假上游复现并固化为测试；没有真实用户数据/日志。
4. **0.6.1 源码来源缺失**：无 tag/提交对应 0.6.1；若 M3 需要基于 0.6.1，需要路由/作者确认构建所用工作树或补提交；否则会重复实现已发布能力或误把 0.4.0 当最新。
5. **官方 Hermes 协议边界**：本审计只覆盖本仓库 `/api/agents/hermes` 适配层与 `prototype/server.py`；官方 Hermes iOS 客户端/仓库、鉴权、会话与事件协议由 M1 调研，不在本报告范围。WebSocket、审批/提问、语音输入等是否需要取决于 M1 结论。
6. **服务端契约限制**：`/messages` 截断 120 条/80 activities（`server.py:902`；DSH 为 `956`）、无分页游标；`run_id` 仅内存；`/api/dot/status` 可能自动创建会话（`dot_api.py:161-164`）；停止返回 409 的竞态；这些需要 M3/M4 与服务端 owner 对齐，或由客户端以轮询/任务事件补偿。
7. **系统能力与账号限制**：无付费开发者账号时 APNs/App Groups/部分推送不可用（`SettingsView.swift:89` 的自述），实时活动需额外 entitlement/Info.plist；本专项先不做，避免承诺未验证能力。
8. **隐私/安全**：Keychain `AfterFirstUnlock` 在设备锁定后仍可被后台访问；报告/测试必须只用合成数据，不输出令牌/真实用户数据。附件下载和日志需脱敏。
9. **版本/发布**：版本号三处重复、CI 不校验 `project.yml`、构建脚本默认 0.3.2、主工作树未提交 0.6.1 元数据；必须在 M5 前统一，且发布需单独确认（不自动升级生产）。

---

## 8. 新增文件与提交

- `research/hermes-ios/AUDIT-REPORT.md`（本报告）
- `research/hermes-ios/MODULE-MAP.md`（模块/文件/所有权明细）
- `research/hermes-ios/TEST-PLAN.md`（测试与 CI 方案）
- 提交：见本报告所在分支的 `git log`；首笔研究文档提交 SHA 记录在最终交付消息与 `MODULE-MAP.md` 末尾（本报告不包含自引用的最终 SHA）。

未修改：任何现有 iOS 源码、`prototype/*`、`ios/project.yml`、CI workflow、`releases/*`、主工作树未提交文件。
