# Nexus-HermesKit 测试与 CI 接入建议

> 配套主报告：`research/hermes-ios/AUDIT-REPORT.md`；基线 HEAD `4cb9371`。仅使用合成数据，不记录真实令牌/密钥/用户数据。

## 0. 结论先行

- 现有测试只有 `NexusSelfTest`：SwiftPM 可执行目标 + 手写 `check()`，不是 XCTest，`project.yml` 没有 test target，CI 唯一 workflow 只构建无签名 IPA（`.github/workflows/ios-unsigned-ipa.yml`），**当前 CI 没有任何测试门禁**。
- 最先要补的不是 UI 测试，而是**纯逻辑 reducer/store 测试**（切会话、重复发送、错误后 done、停止 409、工具事件），它们能直接锁住 §2 的体验问题，且在 macOS runner 上 `swift test` 成本最低。
- 建议 CI 分两层：
  1. Linux 无 macOS 分钟：保留现有版本解析/去重 guard；
  2. macOS 15 + Xcode 16.4：新增 `test` job（`swift run NexusSelfTest` + `swift test` 新包）；模拟器 `xcodebuild test` 作为后续独立 job（需先加 test target，且 iOS 18.5 simulator runtime 可用性待实测）。
- 本机无 Swift/Xcode，以下命令是**建议**，尚未实际跑通；M3 首笔提交应在 CI 或 Mac 上验证。

## 1. 现有测试结构（事实）

| 项 | 事实 | 证据 |
|---|---|---|
| 测试形态 | `NexusSelfTest` 是可执行 target，`@testable import NexusCore`，顶层脚本顺序执行 | `ios/NexusCore/Package.swift:10-15`；`ios/NexusCore/Tests/NexusSelfTest/main.swift:1-13` |
| 断言方式 | 手写 `check(_:_:)` 递增 `checks`/`failures`，结束打印 `NexusSelfTest: x/y checks passed`，`exit(failures == 0 ? 0 : 1)` | `main.swift:5-10,303-304` |
| 解码辅助 | `decode<T: Decodable>(_:, _ JSON: String)` 用 `try? JSONDecoder()` | `main.swift:11-13` |
| 覆盖范围 | SSE 解析（`15-31`）；JSONValue（`33-44`）；StreamEvent（`46-61`）；Provider/模型会话（`63-85`）；Dot（`87-104`）；DSH Server（`106-125`）；DSH Mac（`127-138`）；Codex（`140-148`）；任务 v2（`150-171`）；工程 v2（`173-185`）；设备面板（`187-202`）；运维/六问（`204-233`）；深链/路由（`235-266`）；附件/Markdown/请求头/设计系统（`268-301`） | `main.swift` |
| 版本断言 | `check(AppModel.appVersion == "0.4.0", ...)`，升级版本时必须同步 | `main.swift:103` |
| Xcode 工程 | `project.yml` 只有 `Nexus` app target，无 test target | `ios/project.yml:11-56` |
| CI | 仅 `.github/workflows/ios-unsigned-ipa.yml`：guard（ubuntu）→ build（macos-15，Xcode 16.4，XcodeGen 2.49.1）→ 校验/打包 IPA；无 test 步骤 | workflow `1-120` 行 |
| 本机 | 无 `swift`/`xcodebuild`/`xcodegen`；`NexusSelfTest` 依赖 SwiftUI，不能在当前 Linux 主机运行 | 本环境 `command -v` 结果；`main.swift:2` |

可复用点：
- `check()` + `decode()` 的轻量模式可保留在 `NexusSelfTest` 作为 smoke；新模块用 XCTest 更合适。
- SSE 解析边界（注释、多行、CRLF、空行、无空格 `data:`，`main.swift:15-31`）应迁移/复用为 `SSEParserTests`。
- `APIClient` 请求头断言（Cookie、CSRF、GET 不带 CSRF、`Last-Event-ID`、URL 拼接，`main.swift:282-293`）应保留并扩展为 Transport 测试。
- `TaskStopEndpoint` 路由断言（`main.swift:163-165`）可扩展覆盖 Hermes stop/超时/409。

## 2. 新增测试分层与用例清单

建议新包 `ios/Modules/NexusHermesKit/Tests/NexusHermesKitTests/`（XCTest），目标是把“网络/状态/事件”做成可用假传输驱动的纯逻辑。

### 2.1 TransportTests（无真实网络）

- 用 `URLProtocol` stub 或 `MockHTTPTransport`：
  - URL 拼接：base 带/不带尾斜杠、路径带前导 `/`、中文/特殊字符 query 编码。
  - 请求头：Cookie、`X-Nexus-CSRF` 仅非 GET、`Accept: application/json`、`Last-Event-ID`、`Content-Type`。
  - 响应：200 解码、400/401/403/404/409/413/429/500/502；`detail`/`error`/`elevation_required` 解析；非 JSON 文本截断。
  - 错误分类：`unauthorized`（401，触发一次登出回调）、`elevationRequired`（403 + 解锁文案）、`timeout`、`offline`（`URLError`）、`cancelled`（不重试）、`decoding`、`server`。
  - 重试策略：只对幂等 GET + 特定网络错误重试；POST/流式不自动重试；退避上限；取消中断等待。此点避免把“假重试”引入消息发送。
  - SSE：分帧、多行 data、CRLF、注释、`id:`、空行、EOF 半帧；`event:` 名与 `data` JSON 解析；流中途取消；收到 `Last-Event-ID` 后只派发 `seq > last`。

### 2.2 TurnReducerTests（核心 bug 的回归）

用 `HermesEvent` 序列驱动 `TurnReducer`，断言最终 `TurnState` 与消息数组：

| 用例 | 输入事件序列 | 期望 |
|---|---|---|
| 正常完成 | status → delta("你") → delta("好") → done | 一个 assistant 消息“你好”；无 pending；状态 completed |
| 空完成 | status → done(text:"最终") | 使用 done 文本；不产生“（本轮未产生文本）” |
| 注释+最终文本 | delta("思考中")（commentary）→ done(text:"最终") | 明确策略：最终文本优先或分段展示，不能静默丢失最终文本 |
| 工具失败 | tool(started,"bash") → tool(failed,"bash") → done | 工具步骤标记 failed（不能显示“工具完成”）；消息仍完成 |
| 错误后 done | error("boom") → done | 保留错误状态/展示错误，不被 done 吞掉；不追加空回复 |
| 无 done 断流 | status → delta("部分") → EOF | 状态 failed/interrupted；保留部分文本并标记 interrupted；提供可重试入口，不追加“⚠️ 正在连接…” |
| 无任何事件断流 | 初始 status("正在连接…") → EOF | 不新增 assistant 气泡；错误态可重试 |
| 停止 | 用户 stop（本地立即 cancelling）→ error/cancelled 或 EOF | 状态 cancelled；不追加错误气泡；停止请求 409 时有明确提示（“可能已完成”），非静默 |
| 重复 done/delta | done 后迟到 delta/done | 忽略迟到事件；不重复追加消息 |
| 重复 error | error 两次 | 只保留首错/去重；不重复气泡 |
| 会话运行态 | 会话列表 `live` 字段（服务端 `last_active<180s` 启发式）与流式 turn 状态交叉 | 不把 `live` 当作本机会话运行态；运行态只认 turn/task 事件 |
| 审批/提问 | approval.requested | 状态 waitingApproval；若暂不支持操作，给出“去 Hermes 客户端处理”且不伪装为运行中 |

### 2.3 SessionStoreTests（切换/隔离/对账）

- 同一 agent 两个会话 A/B，A 正在流式；`selectSession(B)`：B 不显示 A 的 pending/气泡；A 的最终结果写回 A 并标记未读/完成。
- 流式中 `newSession()`：A 不中断；新会话可显示“A 正在后台运行”及返回入口；不可把 A 的 delta 写入新会话。
- 流式中切引擎再切回：不覆盖、不丢 turn；返回后恢复 A 的视图（若流仍存活）或显示历史+完成状态。
- `onForeground` 对账：本地有进行中 turn + 服务端已产生完整消息；以 turnId/消息 ID 合并，不重复 assistant 气泡、不丢本地未确认用户消息。
- 发送单飞：附件上传中再次 send 被拒绝或排队；完成后立刻 send 不覆盖前一结果（用可控延迟的 mock 逐时序断言）。
- 列表分页/归档：overlay 覆盖层不改变上游会话；归档会话默认隐藏，搜索可召回。

### 2.4 MessageStoreTests（去重/幂等/重试）

- 同一 `clientMessageId` 重复提交只产生一条用户消息；重试复用同一 idempotency key。
- 服务端返回消息 ID 时与本地乐观消息合并（不重复）；服务端历史含同 ID 时去重。
- 服务端 `/messages` 截断（>120 条）时 UI 显示“仅最近 120 条/加载更早”，不静默丢数据。
- 失败重试：网络失败保留草稿与附件；用户点击重试后只发一次；成功后清空本地 pending。
- 附件上传失败（413/500/超时）：不发送空消息；保留已选附件并提示重试。

### 2.5 DotTests（在线与运行态解耦）

- `/api/dot/status` 返回 `online=false` 但本地有进行中 turn：状态显示“执行中（连接异常）”而不是简单“离线”；发送按钮/停止按钮可用性符合设计。
- 健康探测失败但 SSE 仍输出 delta：不因 status 刷新把运行态改为离线。
- 服务端 `online=true` 但无进行中任务：显示“在线/空闲”。
- 记忆搜索空/命中/无匹配（复用现有 `DotMemorySearch` 用例，`main.swift:97-100`）。
- 新建 Dot 会话失败（标题冲突/503）：显示具体错误并保留当前会话。

### 2.6 Capabilities/Automations/Voice/AttachmentsTests

- Capabilities：解析模型档位 fixture（包含 `none/no_think/low/high/max`）；`routed-message` 缺少模型/路由锁失败（409）时展示“Hermes 未确认所选模型”；不重用错误路由。
- Automations：未解锁（403 elevation）→ 引导 `UnlockSheet`；`create/edit/pause/resume/run/delete` 各动作请求体/路径 fixture；服务端 502 未确认时提示“先查看任务状态，避免重复操作”；成功后刷新列表。
- Voice：`GET /api/nexus/speech` configured=false → 隐藏/禁用播放并说明未配置；POST 503/429/502 错误文案；播放完成/取消/切会话停止播放；超过 600 字拒绝。
- Attachments：multipart boundary/文件名去引号换行/中文编码；8MB 图片、10MB 文件边界；空文件；MIME 识别；删除后刷新；服务端返回 `max_file_bytes`/`allowed_extensions` 时遵循。
- 本地化：关键 key 在 zh-Hans 与 en 均存在（用脚本或测试扫描 String Catalog）；不允许 UI 硬编码新增文案。

### 2.7 服务端契约测试（可选，隔离实例）

- 参照 `prototype/tests/test_dot_api.py` 的假上游模式，起本地 `prototype/server.py` + fake Hermes（不是生产），断言：
  - `/api/agents/hermes/sessions/{sid}/message` 的 SSE：status/delta/tool/done/error 顺序与字段；`error` 后是否仍发 `done`。
  - `stop` 在无 run_id 时返回 409；有 `run_id` 时透传 `/v1/runs/{run_id}/stop`。
  - `/api/events/stream` 的 `Last-Event-ID`/`after` 续传与重复 seq 过滤。
  - `/api/dot/status` 健康超时返回 `online=false`；`/api/dot/sessions` 标题冲突重试。
- 不连接生产 Hermes、不使用真实 API key；需要合成的本地 session/token fixture。

### 2.8 UI 测试建议（后续，成本较高）

- 仅覆盖 4 个高价值流程：① 流式期间切会话/切引擎再回来不丢；② 断网/代理断开显示可重试而非“⚠️ 正在连接”；③ 键盘弹出后最新消息/输入框可见；④ 停止按钮即时反馈与 409 提示。
- 用 `XCUITest` + 注入假传输（启动参数指向本地 stub/`URLProtocol` 不可跨进程时用 mock server）或至少用 SwiftUI snapshot 验证状态文案（无真实网络）。模拟器 runtime 需在 CI 实际确认。

## 3. CI 接入方案

### 3.1 现状 workflow 要点

- 触发：`workflow_dispatch`（`version`、`force`）与 `push` tag `v*`（workflow `3-15`）。
- guard（ubuntu-latest）：版本解析/同 tag 成功构建去重（`25-52`）。
- build（macos-15）：`Select pinned Xcode 16.4 / iOS 18.5 SDK`（`61-68`）、安装 XcodeGen 2.49.1（`69-77`）、`xcodegen generate`（`78-80`）、无签名 arm64 构建（`81-89`）、Info.plist 校验/打包 IPA（`91-110`）、上传 artifact（`111-120`）。
- **无测试步骤**；构建 job 与测试应解耦或前置，避免测试失败仍产出 IPA。

### 3.2 建议新增的 job（最小改动）

```yaml
  test-core:
    runs-on: macos-15
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@v4
      - name: Select pinned Xcode 16.4 / iOS 18.5 SDK
        run: |
          set -euo pipefail
          sudo xcode-select -s /Applications/Xcode_16.4.app/Contents/Developer
          echo "DEVELOPER_DIR=/Applications/Xcode_16.4.app/Contents/Developer" >> "$GITHUB_ENV"
      - name: Run NexusSelfTest (existing)
        working-directory: ios/NexusCore
        run: swift run NexusSelfTest
      - name: Run NexusHermesKit unit tests
        run: swift test --package-path ios/Modules/NexusHermesKit
```

- `build` job增加 `needs: [guard, test-core]`（或 `needs: [guard, test-core, test-sim]`）；测试挂掉不打包。
- 如 `swift test` 需要 SwiftPM 解析新包本地依赖，不需要网络（本地 path 依赖）；若 `NexusHermesKit` 依赖 `NexusCore` 的 `DesignSystem` 会影响 macOS 编译（SwiftUI 可用但 UIKit 分支用 `#if canImport`），确保核心 target 不依赖 `NexusCore`，UI target 只在 iOS 模拟器 job 编译。
- 版本 guard 增补（在 guard 或单独 job）：用 `python3`/`ruby`（runner 自带）解析 `ios/project.yml` 的 `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION`，与 `INPUT_VERSION` 和解析出的 build 比对；当前 workflow 只比对构建后的 Info.plist（`91-110`），且 `version` 输入默认 `0.4.0`（`6-9`）。建议同时校验 `AppModel.appVersion` 与 `NexusSelfTest` 断言，失败即 fail。

### 3.3 模拟器测试（可选，需先建 test target）

前置：
1. `ios/project.yml` 增加测试 target（如 `NexusTests`，type `bundle.unit-test`，依赖 `Nexus`/`NexusCore`），或对纯逻辑用 SwiftPM（推荐，避免 Xcode 工程复杂度）。
2. 确认 CI 镜像包含 iOS 18.5 simulator runtime：在 macOS runner 上 `xcrun simctl list runtimes`、`xcodebuild -showsdks` 实测；不同 runner 镜像预装设备名可能不同。
3. 命令示例：

```bash
xcodegen generate
xcodebuild test \
  -project Nexus.xcodeproj \
  -scheme Nexus \
  -destination 'platform=iOS Simulator,name=iPhone 16,OS=18.5' \
  CODE_SIGNING_ALLOWED=NO
```

建议作为独立 job，超时 30–40 分钟；若 runtime 不可用则先跳过并记录 issue，不让主发版链路依赖未验证的模拟器名。UI 测试（XCUITest）可放同一 job 的独立 scheme，先只跑 smoke。

### 3.4 CI 风险

- macOS runner 分钟成本：每条 push 都跑测试可能昂贵；建议 `workflow_dispatch`/tag 必跑、PR 路径过滤（`ios/**`、`prototype/**`、`research/**` 不需要打 IPA 时可只跑测试 job）。
- test job 与 build 并行会重复签出/Xcode；可接受，先保证门禁。
- 现有 `guard` 依赖 `actions/workflows/.../runs?event=push&status=success`，测试 job 失败不会产生成功 run，天然阻止同版本跳过；但 tag 构建需确保 test-core 自身也跑（tag 触发时 `needs` 生效）。
- 本报告未在 GitHub Actions 实际运行；M3 首个 PR 应打印 `xcodebuild -version`、`swift --version`、`xcrun simctl list runtimes` 作为证据。

## 4. 测试骨架（建议文件）

```text
ios/Modules/NexusHermesKit/Tests/NexusHermesKitTests/
  Fixtures/
    stream-events.json          # 合成 SSE 帧/事件序列（无真实数据）
    sessions.json               # 合成会话/overlay
    messages.json               # 合成用户/助手/工具活动
    capabilities.json           # 模型档位 fixture
    dot-status.json             # online/offline/running fixture
  Support/
    FakeTransport.swift         # 实现 Transport 协议的脚本化桩
    EventSequence.swift         # 构造 HermesEvent 序列
    XCTestCase+Helpers.swift    # 等待异步状态、断言消息数组
  TransportTests.swift
  TurnReducerTests.swift
  SessionStoreTests.swift
  MessageStoreTests.swift
  DotTests.swift
  CapabilitiesTests.swift
  AutomationsTests.swift
  VoiceTests.swift
  AttachmentsTests.swift
  LocalizationTests.swift
```

伪代码（TurnReducer 测试风格）：

```swift
func testErrorThenDoneKeepsError() async {
    let sut = TurnReducer()
    sut.apply(.status("正在思考…"))
    sut.apply(.error("Hermes 运行失败"))
    sut.apply(.done(text: ""))
    XCTAssertEqual(sut.state, .failed("Hermes 运行失败"))
    XCTAssertTrue(sut.messages.filter { $0.role == "assistant" && $0.text.contains("⚠️") }.isEmpty)
}

func testSwitchSessionKeepsRunningTurnIsolated() async {
    let store = SessionStore(agent: "hermes")
    await store.startTurn(sessionId: "A", text: "hi")
    await store.selectSession("B")
    XCTAssertTrue(store.pending(for: "B") == nil)
    await store.apply(.done(text: "answer"), turnId: "A-turn", sessionId: "A")
    XCTAssertEqual(store.messages(for: "A").last?.text, "answer")
    XCTAssertTrue(store.messages(for: "B").isEmpty)
}
```

## 5. 验收前必须补的证据

- `swift run NexusSelfTest` 输出（现有 138/138 或实际数字）与 `swift test` 输出。
- 在 macOS 15 / Xcode 16.4 上实际构建一次新包接入后的 `project.yml`（`xcodegen generate` 无 warning/error）。
- 模拟器 runtime 列表（若启用 simulator test）。
- 版本 guard 对 0.4.0 vs 0.7.0(12) 的通过/失败样例。
- 真机验收项：切换会话不丢任务、断网重试、键盘遮挡、停止 409、长时间工具执行时状态不显示离线（用隔离实例/假上游，不改生产）。
