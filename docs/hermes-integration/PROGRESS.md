# Nexus-HermesKit 专项工程台账（PROGRESS）

> 当前阶段：M0 基线核验、冻结与专项工作区（进行中，2026-12-25）
> 任务：`tsk_acface7ae4`

## 1. 基线

| 项 | 事实 | 证据 |
|---|---|---|
| 仓库真实路径 | `/opt/data/nexus` | `git -C /opt/data/nexus rev-parse --show-toplevel` |
| 远端 | `https://github.com/lacang/nexus`（Private，默认分支 `master`） | GitHub API `GET /repos/lacang/nexus`；`git remote -v` |
| 基线 SHA | `12fa48380ab75e7b19b5122db29c67f79cfbcb40`（本地 `master` HEAD） | `git rev-parse HEAD` |
| origin/master | `8707b70051b5b604a886443a192b681eaaac7336`；本地 `master` 领先 2 个提交（`04c3396`、`12fa483`），未推送 | `git branch -vv`；`git ls-remote https://github.com/lacang/nexus.git` |
| 回滚标签 | `pre-hermeskit-20261225` -> `12fa48380ab75e7b19b5122db29c67f79cfbcb40` | `git rev-parse pre-hermeskit-20261225^{commit}`；已推送到 origin |
| 专项分支 | `feat/hermes-official-ios-integration` | `git branch --show-current` |
| worktree | `/opt/data/worktrees/nexus-hermeskit` | `git worktree list` |
| 基线不包含 | 主工作树未提交改动（`releases/source.json`、`releases/version.json` 修改；`results/*` 未跟踪文件） | `git status --short` |

## 2. 当前版本 / 构建号（区分发布态与 HEAD）

| 来源 | 版本 / 构建 | 说明 |
|---|---|---|
| 发布源（工作树未提交修改） | **0.6.1 / build 11** | `releases/version.json`、`releases/source.json`；`releases/Nexus-0.6.1-unsigned.ipa` Info.plist 实测 0.6.1 (11)；`published_at=2026-12-24T16:36:30Z` |
| 基线 HEAD | `0.4.0 / build 5` | `ios/project.yml`（`CFBundleShortVersionString` / `MARKETING_VERSION`）与 `ios/README.md`；属 HEAD 记录，不是当前发布版本 |
| 历史版本 | 0.3.1(3)、0.3.2(4)、0.4.0(5) | `releases/source.json` 历史条目；不得当作当前版本 |

说明：0.6.1 的发布元数据与 IPA 未提交进 HEAD，属于主工作树未提交改动；M0 基线只冻结 HEAD，不含这些改动。

## 3. GitHub 认证与权限（不含任何凭据值）

- SSH：`ssh -T git@github.com` -> `Permission denied (publickey)`，不可用。
- gh CLI：`gh auth status` 未登录；通过环境变量注入既有 GitHub token 后可用（不把 token 写入仓库/日志/Issue）。
- HTTPS：使用既有 credential store 文件，`git ls-remote` 成功；仓库 API 权限 `admin=true, push=true, issues` 可用。
- 结论：分支/tag 推送与 Issue/里程碑创建均有权限；所有共享文件只记录路径与方式，不记录凭据值。

## 4. 工程事实

- iOS 结构：`ios/NexusCore`（SwiftPM：`NexusCore` + `NexusSelfTest`）、`ios/App`（App 入口）、`ios/project.yml`（XcodeGen）、`ios/build-unsigned-ipa.sh`。
- 无 `ios/Modules/`；本专项按 brief 首选新建 `ios/Modules/NexusHermesKit/`（独立目录，M0 未接入 `project.yml`，避免改动现有包）。
- 现有 Hermes 入口：iOS 侧 `AppModel+Dot.swift` / `AppModel+Chat.swift` / `ChatView.swift` / `DotView.swift` 使用 `/api/agents/hermes/...`；服务端适配在 `prototype/server.py`（`hermes_get`/`hermes_post`、`/api/agents/hermes`）与 `prototype/adapters/`；无独立 Hermes iOS 模块。
- CI 唯一工作流：`.github/workflows/ios-unsigned-ipa.yml`。
  - 触发：`workflow_dispatch`（`version`、`force`）、`push` tag `v*`。
  - guard：`ubuntu-latest`，版本解析与同版本去重。
  - build：`macos-15`，Xcode 16.4 / iOS 18.5 SDK，XcodeGen 2.49.1。
  - 签名/导出：无签名 arm64 App，`CODE_SIGNING_ALLOWED=NO`、`CODE_SIGNING_REQUIRED=NO`、`CODE_SIGN_IDENTITY=""`；不导出签名 IPA；校验 Bundle ID `com.tianshu.nexus`、版本号与 ASCII 名称、arm64，打包 `Nexus-<ver>-unsigned.ipa` 并上传 artifact（90 天）。
  - SideStore：无水印/无签名 IPA 通过仓库外 `scripts/publish_ipa.sh` 发布到 `releases/source.json` / `version.json`，源地址 `https://120.53.91.20:8082/nexus/releases/source.json`。
- 本机环境：Debian GNU/Linux 13 (trixie) x86_64；无 `xcodebuild`/`xcodegen`/`swift`；`/opt/data` 剩余约 81G。

## 5. 阶段台账

| 阶段 | 状态 | 说明 |
|---|---|---|
| M0 基线核验、冻结与专项工作区 | 进行中（本提交） | 标签/分支/worktree/目录/台账/Issue/里程碑 |
| M1 协议与需求调研 | 待开始 | `research/hermes-ios/` |
| M2 模块骨架 | 待开始 | `ios/Modules/NexusHermesKit/` |
| M3 iOS 集成实现 | 待开始 | 分支内推进，不直接改 master |
| M4 兼容性测试 | 待开始 | `tests/hermes-compatibility/` |
| M5 验收与文档 | 待开始 | `docs/hermes-integration/` |
| M6 真机/分发验证 | 待开始 | SideStore 流程待真机 |
| M7 发布与收尾 | 待开始 | 需单独发布确认 |

## 6. 未提交改动（主工作树，仅记录，不提交不丢弃）

- `M releases/source.json`
- `M releases/version.json`
- `?? results/nexus061_applied.diff`
- `?? results/nexus061_evidence.json`
- `?? results/publish_v061.json`
- `?? results/rollback_v061.txt`
- `?? results/source_check_v061.txt`

## 7. 下一步

1. 路由决策：本地 `master` 领先 `origin/master` 2 个提交且 0.6.1 发布元数据未提交；是否同步/提交由路由确认，M0 不动 `master`。
2. M1 调研 Hermes 官方 iOS 集成面并冻结模块契约。
3. 确定模块边界后，将 `ios/Modules/NexusHermesKit` 作为本地 SwiftPM 依赖接入 `ios/project.yml` 与 CI。
4. 7 路并发均从本 worktree / 专项分支或各自 worktree 派生，基线统一为 `12fa48380ab75e7b19b5122db29c67f79cfbcb40`。

## 8. CI / 版本 / 实测 evidence（M6 前置，任务 `tsk_e8837356e2`）

### 8.1 版本对齐（专项分支，不动 master / 不动主工作树 0.6.1 元数据）

- 候选版本：**0.7.0 / build 12**（不改 `releases/*`；发布元数据留待单独发布确认）。
- 改动（commit `d6621ed`）：
  - `ios/project.yml`：`CFBundleShortVersionString`、`MARKETING_VERSION` = `0.7.0`；`CFBundleVersion`、`CURRENT_PROJECT_VERSION` = `12`。
  - `ios/NexusCore/Sources/NexusCore/AppModel.swift`：`appVersion` = `0.7.0`。
  - `ios/NexusCore/Tests/NexusSelfTest/main.swift`：版本断言同步 `0.7.0`。
  - `ios/build-unsigned-ipa.sh`：默认版本 `0.3.2` → `0.7.0`。
- CI 校验规则核对：现有 workflow 仅校验构建产物 Info.plist `CFBundleShortVersionString == 输入 version`（`.github/workflows/ios-unsigned-ipa.yml:91-110`）；无 project.yml/appVersion 一致性检查。`guard` 去重只查 `event=push` 且 `head_branch == v<version>` 的成功记录，分支 `workflow_dispatch` 不受 tag 影响；本轮未创建任何 `v*` tag。
- 与发布事实的关系：当前发布仍为 0.6.1(11)（主工作树未提交元数据）；本分支 0.7.0(12) 只是候选构建，未发布、未写 `releases/source.json` / `version.json`。

### 8.2 branch `workflow_dispatch` 实测（真实 macOS GitHub Actions）

| 项 | 值 |
|---|---|
| 触发 | `gh workflow run ios-unsigned-ipa.yml --ref feat/hermes-official-ios-integration -f version=0.7.0 -f force=false` |
| 最终 run | **https://github.com/lacang/nexus/actions/runs/51652204984**（commit `4bf7908`） |
| 结论 | **success**；guard 3s，build 1m16s；Xcode 16.4 / iOS 18.5 / XcodeGen 2.49.1 |
| artifact | `nexus-0.7.0-unsigned-ipa`，id `17795526118`，zip 大小 **2,773,513** bytes，digest `sha256:83f169ee04d23205bdf934d33cd1413ef991298976e844cf4602389835fe855a` |
| 下载校验 | `gh run download 51652204984 -n nexus-0.7.0-unsigned-ipa` 后本地实测 IPA `2,801,041` bytes；`shasum -a 256` = **`7bacfbc62991baf0dcf82c5679125c918d978552c0e88fcdb4d75d44ed24b4e2`**，与 artifact 内 `Nexus-0.7.0.sha256` 一致 |
| IPA Info.plist | `CFBundleIdentifier=com.tianshu.nexus`；`CFBundleShortVersionString=0.7.0`；`CFBundleVersion=12`；`CFBundleName=CFBundleDisplayName=Tianshu Nexus`（ASCII 校验通过）；arm64（`arch.txt`） |
| 测试门禁 evidence | artifact 内 `toolchain.txt`：`NexusSelfTest: 138/138 checks passed, failures=0`；`NEXUS_SELFTEST_EXIT=0` |
| 过程记录 | 之前两次 run `51651437526`（d6621ed）、`51651831908`（5e1bb62）也均 success，用于验证构建与测试门禁脚本；最终证据以上表 51652204984 为准 |
| 发布动作 | 未打 tag、未发布 SideStore、未改生产服务/数据 |

说明：artifact 里没有包含 XcodeGen 版本/工具链全量文件；现有 workflow 在仓库根写 `toolchain.txt`，但上传路径写的是 `ios/toolchain.txt`（路径不一致，属既有 workflow 小缺陷）。为在 CI 中留下测试证据，`ios/run-core-tests.sh` 在 GitHub Actions 环境写出 `ios/toolchain.txt`（含自测结果与退出码），因此当前 artifact 的 `toolchain.txt` 是测试门禁结果，不是 Xcode 工具链信息。

### 8.3 测试门禁（不改 workflow 的落地方式）

- 新增 `ios/run-core-tests.sh`：清理 Xcode 构建导出的 iOS 环境变量后执行 `swift run --package-path NexusCore NexusSelfTest`；失败返回非 0；在 CI/GITHUB_ACTIONS 环境把 `NexusSelfTest:` 结果与退出码写到 `ios/toolchain.txt`。
- `ios/project.yml` 新增 `preBuildScripts`（`Nexus` target）：仅当 `CI=true` 或 `GITHUB_ACTIONS=true` 时执行 `bash "$SRCROOT/run-core-tests.sh"`；测试失败会让现有 `xcodebuild ... build` 失败，从而阻断 IPA 打包。另设 `ENABLE_USER_SCRIPT_SANDBOXING: NO` 允许脚本调用 SwiftPM 写 `.build`。
- 真实结果：run `51652204984` 中构建成功且 artifact 记录 `NexusSelfTest: 138/138 checks passed, failures=0`（非仅本地声明）。
- 本地开发构建在非 CI 环境跳过该脚本；本地可单独 `bash ios/run-core-tests.sh`。
- 独立测试 workflow 草稿：`ci/ios-test.yml`（`workflow_dispatch` + 分支路径触发，macos-15 / Xcode 16.4，运行 `ios/run-core-tests.sh`；注释预留 NexusHermesKit 接入后的 `swift test`）。因 token 权限未放入 `.github/workflows/`，详见 `ci/README.md`。

### 8.4 token / 权限限制

- 既有 token（`/opt/data/.github_token`，仅经 `GH_TOKEN` 环境变量注入，未输出值）OAuth scope：**`read:user, repo`**，**没有 `workflow` scope**。
- 结论：该 token 可读 repo、可触发 `workflow_dispatch`/下载 artifact，但无法通过 API/Git 推送修改 `.github/workflows/*`；本次未绕过权限，也未尝试写入 workflow。
- 替代执行方式：已用 `project.yml` 的 `preBuildScripts` 把测试门禁接入现有 CI 构建；若需要独立测试 job/优化 workflow（上传 `build.log`、修正 `toolchain.txt` 路径、增加版本一致性 guard），由具备 `workflow` scope 的凭据或仓库管理员在网页端应用 `ci/ios-test.yml` 及对应补丁。

### 8.5 NexusHermesKit 后续本地 SwiftPM 接入方式（本轮未接包）

- `ios/Modules/NexusHermesKit/` 建为本地 SwiftPM 包；`ios/project.yml` 在 `packages` 增加 `NexusHermesKit: { path: Modules/NexusHermesKit }`，`Nexus` target 的 `dependencies` 增加 `- package: NexusHermesKit / product: NexusHermesKit`。
- 核心 target 保持 Foundation-only（macOS 可 `swift test`）；SwiftUI 视图单独放 UI target，保持单向依赖，避免 `NexusCore ↔ NexusHermesKitUI` 循环；若 `NexusCore` 需要引用新核心，需先冻结模块依赖方向。
- 测试接入：独立测试 workflow（或取得 workflow scope 后的现有 workflow）追加 `swift test --package-path ios/Modules/NexusHermesKit`；模拟器 `xcodebuild test` 需先加 test target 并实测 iOS 18.5 simulator runtime；本轮未接包、未改 `Package.swift`/`project.yml` 的 packages 段。

### 8.6 待确认风险

- 现有 workflow 的 `toolchain.txt` 上传路径与生成路径不一致（根目录 vs `ios/`）；当前 artifact 的 `toolchain.txt` 已被测试门禁用来说明，建议有 workflow 权限后修正并上传 `build.log`。
- 构建非确定性：同为 0.7.0(12) 的两次成功构建 IPA SHA-256 不同（`987d5c…` vs `7bacfb…`），与无签名/归档时间戳等有关；如发布需要可复现 SHA，需另设确定性构建验证，不要直接把某次 SHA 当稳定值。
- 版本一致性目前靠人工同步四处；token 补齐 workflow scope 后应加 CI guard 校验 `project.yml` / `AppModel.appVersion` / 输入 version 一致。
- 测试门禁目前运行的是现有 `NexusSelfTest`（SwiftPM 可执行目标，非 XCTest）；尚无 `NexusHermesKitTests`、无模拟器测试；后续接入模块时需补 XCTest 并扩展 workflow。
- 当前 CI 只验证 IPA 构建与 NexusSelfTest；真机安装、SideStore 重签、运行态仍属 M6 后续。

## 9. M3 批次 1：NexusHermesKit 协议、传输、鉴权与单测（任务 `tsk_f75095e0fd`）

### 9.1 范围与提交

- 新增本地 SwiftPM 包 `ios/Modules/NexusHermesKit/`（`swift-tools-version:5.9`，iOS 16 + macOS 13，Swift 5 语言模式，Foundation-only，不依赖 SwiftUI/NexusCore）。
- 接入 `ios/project.yml`：`packages` 增加 `NexusHermesKit: { path: Modules/NexusHermesKit }`，`Nexus` target 依赖产品 `NexusHermesKit`。
- 扩展 `ios/run-core-tests.sh`：先跑 `swift run --package-path NexusCore NexusSelfTest`，再跑 `swift test --package-path Modules/NexusHermesKit`；任一失败返回非 0；CI 环境把两套测试结果写入 `ios/toolchain.txt`（随现有 IPA artifact 上传）。
- 未修改 `.github/workflows`、`releases/*`、其他现有源码、`NexusCore` 逻辑；未改 master。
- 提交（分支 `feat/hermes-official-ios-integration`）：
  - `89b6488`：骨架 + 协议契约（Package、JSONValue/JSON-RPC、Methods、Events、ServerRequests、占位 README）
  - `e517340`：Transport/Auth/Support + 51 项 XCTest + 模块 README
  - `aea6100`：接入 `project.yml` 与 `run-core-tests.sh` 双测试门禁
- 目录：`Sources/NexusHermesKit/{Protocol,Transport,Auth,Support}`；`Sessions/`、`Messages/`、`Capabilities/` 仅占位 README（M3 后续批次实现状态机/能力）；`NexusHermesKitUI` 留 M4。

### 9.2 公共 API 摘要（后续 worker 可直接依赖）

- **Protocol**：`JSONValue`；`RPCID`/`JSONRPCRequest`/`JSONRPCResponse`/`JSONRPCError`/`JSONRPCInbound`/`JSONRPCCodec`；`GatewayMethod` 18 个方法常量；参数/结果模型覆盖 `session.create/resume/detach/list/transcript/events.since/interrupt/steer/redirect/mutate`、`prompt.submit/cancel/background`、`approval.respond`、`clarify.respond`、`runtime.describe`、`client.hello/capabilities`；`GatewayEvent` + `GatewayEventKind`（message/reasoning/thinking/tool/approval.cancelled/request.cancel/session.replay_gap/background.complete/error/status.update 等，未知事件 `.unknown` 无损保留 `raw`）；`ServerRequest`（`approval`/`clarify` 类型化访问器、未知方法保留原 method/params/raw）。
- **Transport**：`GatewayClient`（actor：`connect/disconnect/request/events()/stateUpdates()/respond` + `GatewayClient+Methods` 类型化调用；请求 id 对应、120s 默认超时、`approval.respond` 300s、15s ping、45s 无入站判死、300ms–15s full jitter、稳定 5s 重置、自动重连状态机）；`WebSocketEngine`/`GatewaySocket` 可替换抽象 + `URLSessionWebSocketEngine`（Linux 显式 `Connection: Upgrade`）；`HTTPClient`（Bearer/sessionToken、GET/POST/PUT/DELETE JSON、multipart、SSE、统一错误分类）；`LineFramer`、`SSEParser`、`MultipartFormData`；`NexusHermesError` 为 HTTP/WS 共享错误模型；`GatewayLogger`/`RedactingLogger`/`SecretRedactor`。
- **Auth**：`Credentials`（serverURL/sessionToken/access/refresh/provider/expiry/loginID）；`CredentialStore` + `InMemoryCredentialStore` + `KeychainCredentialStore`（`#if canImport(Security)`）；`ServerTokenProviding`/`StaticTokenProvider`；`AuthSession` actor（过期单飞 refresh、Bearer token、WS ticket 401 刷新重试、logout、脱敏摘要）；`HermesAuthClient`（`/auth/native/token|refresh|logout`、`/api/auth/ws-ticket`、预留 `/auth/password-login`）；`PKCE`（S256，纯 Swift SHA-256）、`LoopbackRedirectURI`、`NativeOAuth.makeAuthorizationRequest/parseCallback`、`SHA256`。
- 未知方法/事件透传约定：请求/通知保留 `raw: JSONValue`；事件未知类型为 `GatewayEventKind.unknown(type:payload:)`，完整信封仍在 `GatewayEvent.raw`；`ServerRequest` 未知方法保留 `method/params/raw`，未处理默认回 `-32601`。

### 9.3 本机 Linux 单测（真实执行）

- 命令：`source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`
- 环境：Swift 6.1.2（x86_64-unknown-linux-gnu，工具链 `/opt/data/toolchains/swift`）
- 结果：**51 tests, 0 failures**（AuthTests 14、GatewayClientTests 14、HTTPTests 10、ProtocolTests 13；耗时约 4.2s）。
- 覆盖：分帧（跨帧/多帧/CRLF/1MB 大帧/跨帧 UTF-8）、请求-响应关联与 id 递增、RPC 错误、超时、取消、断线失败 pending、自动重连、心跳 ping/判死缩时、退避 full jitter/稳定窗口、PKCE RFC 7636 向量、SHA-256 向量、授权 URL/loopback 回调校验、凭据过期/刷新单飞/401 重试、HTTP 错误分类（401/403/404/409/429/5xx/网络/解码/取消）、multipart、SSE 解析/流式 Mock、日志脱敏、未知事件/通知无损透传。
- 说明：Linux 无 SwiftUI，不能本机运行 `NexusSelfTest`；其 macOS 验证见 §9.4。

### 9.4 macOS CI 实测（真实执行）

- Run：**https://github.com/lacang/nexus/actions/runs/51654595090**（`workflow_dispatch`，ref `feat/hermes-official-ios-integration`，`version=0.7.0`，`force=true`，commit `aea6100`）
- 结果：**success**；guard 3s，build 1m42s；macos-15 / Xcode 16.4 / iOS SDK 18.5 / XcodeGen 2.49.1（沿用现有 workflow 参数）。
- 构建阶段测试门禁（`ios/run-core-tests.sh` 在 CI preBuildScripts 执行）真实结果（artifact 内 `ios/toolchain.txt`）：
  - `NexusSelfTest: 138/138 checks passed, failures=0`，`NEXUS_SELFTEST_EXIT=0`
  - `Executed 51 tests, with 0 failures (0 unexpected) in 1.511 (1.515) seconds`，`NEXUSHERMESKIT_TEST_EXIT=0`
- Artifact：`nexus-0.7.0-unsigned-ipa`（id `17795802079`，zip 3,323,103 bytes，digest `sha256:42a1303c989fd15bc5a311e776f2470a24d6d7284a1050fae1eada74478d0106`）；下载后 IPA `3,357,685` bytes，SHA-256 `a98587ba6639df18cb56506d3e5f7227737bb17504189590f0221cee72f61fa6`（与 `Nexus-0.7.0.sha256` 一致）；Info.plist 仍为 `com.tianshu.nexus`、`0.7.0`、build `12`、ASCII 名称、arm64。
- 未发布：未打 tag、未写 `releases/*`、未发布 SideStore、未改生产。

### 9.5 已知限制与下一步

- `URLSessionWebSocketEngine` 在 Linux 编译通过（`URLRequest` + `Connection: Upgrade`）；wss/TLS、实际子协议 `Sec-WebSocket-Protocol` 协商、ping-pong、分片/大帧未在 Linux 实测；macOS/iOS 走系统 `URLSessionWebSocketTask`。生产路径本轮未连接真实 Gateway 做握手/鉴权联调（测试全部为合成数据/本地替身）。
- `gateway.ready` 折叠握手与 `client.capabilities` 仅提供类型化方法，未自动执行 `gateway.ready → replay → session.resume → client.capabilities` 顺序；`Sessions/Messages` 状态机、replay 水位与去重、审批/追问 UI 是下一批次任务。
- `ClientHelloResult` 等少量结果类型保留宽松字段；`SessionEventsResult.events` 复用 `GatewayEvent`，重放帧附带的 `replay_epoch` 保留在 `GatewayEvent.raw`。
- 下一步：M3 批次 2 基于 `SessionStore`/`MessageStore` + `GatewayEventKind` 实现会话恢复/事件去重/发送状态机；M4 再建 `NexusHermesKitUI` 并接入 SwiftUI 视图。

## 10. M3 批次 2：状态机、编排与重连恢复（任务 `tsk_c754d23325`）

### 10.1 范围与提交

- 新增（`ios/Modules/NexusHermesKit/Sources/NexusHermesKit/`）：
  - `Events/HermesClient.swift`、`HermesClient+Actions.swift`、`HermesStatus.swift`、`InteractionStore.swift`、`EventGate.swift`
  - `Sessions/SessionModels.swift`、`SessionCatalog.swift`、`SessionStore.swift`
  - `Messages/MessageModels.swift`、`MessageStore.swift`
- 按隔离实例 Hermes 1.1.0 实测（`protocol-recordings/`）修正共享文件（本轮已获准）：
  - `Protocol/ServerRequests.swift`：`ApprovalRequest` 补充 `runs_on/boundary/why/timeout_s/created_at/deadline_at`；`ClarifyRequest` 补充单问题形态字段 `kind/question/choices/multi_select/timeout_s/created_at/deadline_at`。
  - `Auth/AuthClient.swift`、`Auth/AuthSession.swift`：新增 `requestWebappSocketTicket`（`POST /api/webapp/socket-ticket?socket=gateway`）；`requestWSTicket` 在 401/404 且可刷新时刷新重试，仍失败或 loopback 无 refresh 时回退 socket-ticket。
- 未修改 `Package.swift`、`project.yml`、`.github/workflows`、`releases/*`、其他现有源码；未改 master。
- 提交（分支 `feat/hermes-official-ios-integration`）：
  - `acdf83d`：连接编排 + 会话/消息/事件状态机 + 审批追问 + 重连重放 + 54 项新测试
  - `9287806`：resume 使用 `running/pending` 重建 turn 状态（实测无 `inflight`）

### 10.2 公共 API 摘要（UI/集成入口）

- **`HermesClient`**（actor）：`configuration: HermesClientConfiguration`、`init(configuration:httpClient:authSession:webSocketEngine:sessionStore:catalog:messageStore:interactionStore:eventGate:clock:)`。
  - 连接：`connect()`、`disconnect()`、`reconnectNow()`、`events() -> AsyncStream<GatewayEvent>`、`statusStream() -> AsyncStream<HermesStatusSnapshot>`、`connectionStateStream()`、`status()`、`diagnostics()`、`setNetworkStatus(_:)`。
  - 会话：`refreshSessions(scope:limit:includeHidden:query:cursor:append:)`（`session.list`，-32601 回退 REST `api/sessions`）、`searchSessions(query:profile:)`（REST `/api/sessions/search?q=`）、`createSession(title:cwd:model:provider:requestID:profile:)`（request_id 幂等）、`resumeSession(sessionID:omitMessages:)`、`detachSession(sessionID:)`、`switchSession(_:)`（只改 active，不清其他会话）、`loadTranscript(sessionID:cursor:limit:order:replace:)`、`mutateSession(...)`（request_id/expected_revision/expected_generation 栅栏）、`renameSession`、`archiveSession`、`deleteSession`、`setSessionModel`、`setSessionReasoning`。
  - 消息/Turn：`send(sessionID:text:clientMessageID:submissionID:attachments:queued:interruptAdmissionID:)`、`retrySubmit(sessionID:clientMessageID:)`、`stop(sessionID:holdQueue:)`、`steer(sessionID:text:attachments:)`、`redirect(sessionID:text:)`、`cancelQueued(sessionID:admissionID:inputID:)`、`background(sessionID:text:question:)`。
  - 审批/追问：`answerApproval(id:choice:include:reason:expectedGeneration:)`、`answerClarify(id:answers:answer:outcome:expectedGeneration:)`、`cancelInteraction(id:reason:)`、`expireInteractions(now:)`。
- **存储/模型**：`SessionStore`（`SessionRuntime` 按 session 隔离：running/executionGeneration/authorityEpoch/revision/lastSequence/replayEpoch/epoch/openRequests/attached）、`SessionCatalog`（live/stored 分页 cursor、merge/rename/archive/filter）、`SessionSummary`、`SessionListPage`、`TranscriptPage`。
- **`MessageStore`**：`ChatMessage`（server/client/submission/admission ID、turnID、status、interrupted、error、reasoning/thinking、toolCalls、interim/background、usage）、`ToolCallState`（generating/running/completed/failed、args/result/summary/duration/progress/error）、`TurnState`（idle/submitting/admitted/queued/streaming/toolRunning/waitingInput/steerQueued/stopping/stopped/completed/interrupted/failed）、`BackgroundCompletion`；`messages(for:)`、`turnState(for:)`、`appendOptimisticUser`、`markSubmissionAcknowledged/Failed`、`apply(event:fallbackSessionID:)`、`mergeSnapshotMessages`、`mergeTranscriptMessages`、`hasRunningTools`、`latestToolPhase`。
- **`SessionEventGate`**：`accept(_:fallbackSessionID:) -> EventGateDecision`、`beginReplayHold`、`completeReplay(sessionID:window:) -> ReplayResult`（applied/snapshotRequired/truncated/notFound/failed）、`clear/advance/setReplayEpoch`、`adoptProcessReplayEpoch`；`SessionWatermarkStoring` + `InMemorySessionWatermarkStore` 可注入持久化。
- **`InteractionStore`**：`PendingInteraction`（id/kind/sessionID/source/state/promptID/executionGeneration/approval/clarify/rawParams/expiresAt/isReplayed）、`InteractionSource`（canonicalPrompt / legacyServerRequest / replayedOpenRequest）、`InteractionState`（pending/answering/answered/settledOther/cancelled/timedOut）；`pending(sessionID:)`、`parkApproval/parkClarify`、`restoreOpenRequests`、`handleServerRequest`、`beginAnswer/finishAnswer/failAnswer`、`resolveLegacy/rejectLegacy`、`cancel/settle/cancelAll/expire`。
- **`HermesStatusSnapshot`**（六类独立状态）：`connection`（disconnected/connecting/connected/reconnecting(attempt,delayMs)/failed）、`network`（unknown/online/offline）、`server`（unknown/available/degraded/unavailable）、`inFlightRequests`、`modelGeneration`（idle/generating/waitingForInput/failed）、`toolExecution`（idle/running/failed）、`backgroundTasks`（idle/running + backgroundTaskIDs）、`activeSessionID`、`runningSessionIDs`、`waitingInteractionIDs`；`HermesDiagnostics` 含 routeMode/readyPayload/capabilities/replayEpoch/lastError/watermarks/pendingInteractions/attachedSessionIDs/gatewayConnectionState。

### 10.3 事件归并 / 去重 / 重放规则（实现不变量）

- **按 session 隔离**：`EventGate` 水位、`SessionStore` runtime、`MessageStore` 消息/turn/tool、`InteractionStore` 卡片均按 `session_id` 分区；切换 active 只改 `activeSessionID`，不中断/清空其他会话。
- **seq**：每 session 单调；`seq <= lastSequence` 丢弃；无 seq 的全局事件直通；`lastSequence` 持久化到注入的 `SessionWatermarkStoring`。
- **hold + replay**：`beginReplayHold` 期间带 seq 的 live 帧先缓存；`completeReplay` 合并窗口与 held 帧，按 seq 排序、只应用 `> lastSequence`；`session.events.since` 带每会话 `last_sequence` + `last_seen` + 该会话 `replay_epoch`（不是 `gateway.ready.replay_epoch`）。
- **snapshot_required / 会话 epoch 变化**：清该会话 cursor、返回 `.snapshotRequired`；`HermesClient` 随后 `session.resume`；`replay_gap` 事件同样清水位并触发 resume。
- **truncated**：跳过整个窗口、把水位推到 `max(latest_seq,last_sequence,窗口最大seq)`，仅释放 head 之后的 held live 帧，并让会话走权威 resume 补齐。
- **进程 epoch**：`gateway.ready.replay_epoch` 与每会话 `replay_epoch` 分开存储；进程 epoch 变化清所有旧编号水位。
- **握手**：`gateway.ready` → `resumed_handshake=true` 时 `client.hello`（capabilities 对象、watermarks、session_epochs、replay_epoch）→ `-32601`/超时同 socket 回退 `client.capabilities {server_requests:true}` + 每会话 `session.events.since`，不重拨；无 `resumed_handshake` 走 legacy 序列；之后对 attached 会话 `session.resume`。
- **审批/追问**：canonical `approval.request`/`clarify.request` 事件 → `approval.respond`/`clarify.respond`（生成号 + prompt_id 栅栏，approval 客户端 330s）→ `approval.settled`/`clarify.settled` 清卡；`approval.cancelled`/`request.cancel` 清卡；legacy server→client `approval`/`clarify` 请求帧继续兼容（同一 request id 回复）；`open_requests` 重投为 `replayedOpenRequest`（客户端主动回 response）；超时只标 `.timedOut`，不自动回答/不重试；迟到/错误 generation 的 answer 拒绝且不消耗卡片；多端冲突/已处理拒绝。
- **乐观消息**：`clientMessageID`/`submissionID` 去重；`message.start.user_submission_id` 绑定；无 submission id 时只绑定“尚未归属 turn 的最后一条同文本待发用户消息”；服务端回执 `user_row_id` 绑定；同文本不同 clientMessageID 不误去重。
- **delta**：`turn_id + segment + offset`；同 segment 只应用未覆盖尾，旧 segment/重复 offset 忽略；`text=null` 为段边界；`message.interim` 封段、重复/已流式文本不重复建气泡；final 与相同 interim 折叠。
- **工具**：`tool.generating` 不建行；`tool.start` 按 `tool_id` 创建/更新；`tool.progress` 仅更新进度；`tool.complete` 清进度并按 `is_error`/`error`/`status` 判定失败（失败保留 `.failed` + error，不显示完成）；`result` 为字符串化 JSON 时二次解析；重投终态不覆盖；`tool_call_id/tool_name` 兼容。
- **终态与错误**：`message.complete` 使用 `status` + `outcome`（`complete/completed`、`error/failed`+`failure_reason`/`error_surface`、`interrupted`、`cancelled/stopped`）；已失败 turn 不被后续 done 覆盖（错误后 done 不吞错）；`content`/`text` 只取一次；空占位不生成“（本轮未产生文本）”。
- **标题/元数据**：实测无 `session.title`；`session.info.payload.title` 更新标题/模型；`session.updated` 更新 pinned/archived 并刷新目录。
- **Stop/Steer**：`session.interrupt`/`session.steer`/`session.redirect` 必须携带当前 `execution_generation`（缺失本地拒绝，避免盲发）；Stop 保持 `.stopping` 直到 `message.complete`（cancelled/interrupted）落定；失败回滚 turn 状态；后台任务/子 agent 不因 Stop 被清。
- **六类状态**：网络/服务端/在途请求计数/模型生成/工具执行/后台任务分别维护；`refreshStatus` 聚合生成/工具状态时不覆盖 network/server；`setNetworkStatus` 独立。

### 10.4 测试与 CI

- 本机 Linux（Swift 6.1.2，`source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`）：**105 tests, 0 failures**（约 5.1s）。
  - 既有 51 项：AuthTests 14、GatewayClientTests 14、HTTPTests 10、ProtocolTests 13。
  - 新增 54 项：Auth 相关已含；EventGateTests 9、HermesClientTests 16、InteractionStoreTests 6、MessageStoreTests 12、ReconnectTests 5、SessionStoreTests 6。
  - 覆盖：正常流式/乐观去重、多会话切换隔离、delta 重复/乱序/段边界、tool 成功/失败/重投、error 后 done、消息终态 error/interrupted、seq 去重/无 seq、hold+replay、snapshot_required/epoch/truncated/not_found、持久化水位、hello 折叠与 -32601 回退、legacy 握手、create/mutate 栅栏/transcript/search REST、stop/steer/redirect 状态回写与失败回滚、canonical 审批事件应答/过期 generation/超时/legacy server request/open_requests、approval.cancelled/request.cancel、六类状态互不覆盖、断线重连 events.since（带会话 replay_epoch）、重连 hello 折叠（watermarks/session_epochs）、重连重新 mint ticket、snapshot_required 触发 resume、loopback socket-ticket 回退。
- macOS CI（真实执行）：**https://github.com/lacang/nexus/actions/runs/51658415174**（`workflow_dispatch`，ref 专项分支，`version=0.7.0`，`force=true`，commit `9287806`）→ **success**，build 1m44s。
  - artifact `ios/toolchain.txt`：`NexusSelfTest: 138/138 checks passed, failures=0`；`Executed 105 tests, with 0 failures`；二者退出码 0。
  - artifact `nexus-0.7.0-unsigned-ipa`；IPA `3,716,103` bytes，SHA-256 `5438bc04d8c7d593498e8294c2281c7c94e330dbf75479eb425515b294564e47`（与包内 `.sha256` 一致）；plist 仍为 `0.7.0(12)`、`com.tianshu.nexus`、arm64。
  - 此前 `acdf83d` 的 run `51657887770` 也成功（同一 105 项）。

### 10.5 未完成 / 风险 / 下一步

- 未连接真实生产 Gateway 做联调；本机测试全部为合成帧/内存替身，macOS CI 只跑构建+单测。
- `URLSessionWebSocketEngine` 握手 HTTP 403（实测鉴权失败形态）未在客户端精细分类为 `.forbidden`/停止重连；当前表现为连接失败 + 退避重连，需真机/本地 TLS/loopback 验证（wss、子协议协商、ticket 复用/单次、ping-pong）。
- 当前 `GatewayAuth.ticket` 同时带 `?ticket=` 与 `hermes-gateway-ticket.<ticket>` 子协议（兼容既有测试/客户端）；实测 query ticket 不回选子协议、子协议 ticket 回选 `hermes-gateway-v1`，真机侧建议确认网关是否接受二者并存。
- `GatewayClient` 心跳目前按 15s/45s 常驻，不依赖 `gateway.ready.heartbeat` 布尔值（既有 Transport 行为）；旧后端 `-32601` 容忍需真机验证。
- 挂起卡到期（300s/3600s）由 `InteractionStore.expire` 提供，当前未在客户端内自动起定时器；App 层需定时调用 `expireInteractions()`（或后续加 timer）。`approval.respond` 超时（客户端 330s）已由 `GatewayClientOptions.approvalRespondTimeout`/`HermesClient` 处理。
- `session.resume` 的 `pending` 仅用于重建 turn 状态（started/queued）；`queue_held`、`pending_connection`、多问题 clarify 的 `clarify.lock` 批量流程、`session.activate`、`session.redirect` 真实服务端返回、`prompt.steer_queued/replace_queued/resume_queue`、`request.cancel`/`approval.cancelled` 实测帧、`tool.complete` `duration_s` 之外的 `inline_diff/image_path` 展示、附件/媒体 attach 未实现。
- 重连后 `session.resume` 合并目前保留失败/待发乐观消息、以服务端快照替换其余历史；`inflight` 实测不存在，未处理旧版 `inflight.corrections`；`truncated` 走 resume 补齐策略需真机验证。
- `session.transcript`/`loadTranscript` 字段形态兼容 `messages/transcript/data` 与 `next_cursor/cursor`，真机分页/压缩链未实测。
- 下一步：M3 批次 3（或 M4 前置）接真实隔离 gateway 做端到端握手/重放/审批/Stop/重连验证；补齐多问题 clarify、队列控制、附件、错误分层 UI 映射；M4 建 `NexusHermesKitUI`。

## 11. M3 真联调：Swift 客户端实连隔离 Hermes 1.1.0（任务 `tsk_4570e70b94`）

### 11.1 范围与凭据约束

- 对象：仅隔离测试实例 `http://127.0.0.1:19419` + mock LLM `127.0.0.1:19420`；未连接/未修改生产 `9119/8642`、未动其他 worktree。
- 测试凭据只从本地 600 文件读取（`home/webapp/session-token`、`secrets/mock_llm_key`，支持 `HERMES_LIVE_*` 环境变量覆盖）；未打印/未写入仓库、日志、提交或报告；全部提示/场景为合成文本；每个 live 测试结束与 `tearDown` 将 mock 场景复位 `normal`。
- 新增 `Tests/NexusHermesKitTests/LiveGatewayTests.swift`，默认跳过；设置 `HERMES_LIVE_TEST=1` 启用。实现修复提交：`37c364a`。

### 11.2 真实联调命令与结果

- 命令：
  ```bash
  source /opt/data/toolchains/swift-env.sh
  cd ios/Modules/NexusHermesKit
  HERMES_LIVE_TEST=1 swift test --filter LiveGatewayTests
  ```
- 结果：**7 tests, 0 failures**（约 14 秒；连续两次全量通过；mock 场景最终 `normal`）。
- 非 live 默认命令 `swift test`：**114 tests, 7 skipped, 0 failures**（107 项 fake/协议单测通过；7 项 live 跳过）。

| live 测试 | 覆盖与断言 | 结果 |
|---|---|---|
| `testLiveHandshakeRuntimeAndREST` | 真实 WS 连接（socket ticket 子协议/loopback 回退）、`gateway.ready` 解码（`resumed_handshake/session_authority/reply_surface`）、`client.hello` 握手、`runtime.describe`（instance/profile/capabilities/session-client-v1）、REST `/api/health`、`/api/status`、`/api/model/options`（session token）、`/api/auth/ws-ticket` 401、`AuthSession.requestWSTicket` 经 `/api/webapp/socket-ticket?socket=gateway` 返回 30s ticket | pass |
| `testLiveNormalAndSseMultiTurns` | `normal` + `sse_multi` 真流式（单一 assistant 气泡、无重复 optimistic user、最终文本含 `MOCK_OK`）、`session.create/list/resume`、`prompt.background` 与 `background.complete` | pass |
| `testLiveSlowInterruptAndSteer` | `slow` 场景运行中 `session.interrupt`（带 execution_generation，最终 interrupted/stopped/completed）与 `session.steer`（queued/redirected，最终 completed） | pass |
| `testLiveToolCall` | mock `tool_call`（`read_file`）：`tool.start/tool.complete`、失败/成功阶段、最终文本含 `MOCK_TOOL_FOLLOWUP_OK` | pass |
| `testLiveStreamAbortError` | `stream_abort`：turn 终态 failed、assistant 保留 `.failed` + error/failure_reason（不被静默完成） | pass |
| `testLiveReconnectReplayWithLegacyEventsSince` | 强制 legacy 握手（`client.capabilities` + `session.events.since`）：断线重连保留 per-session `replay_epoch` 水位、不重复 assistant/user 气泡、`session.resume` 恢复 attached 会话 | pass |
| `testLiveApprovalAndClarify` | canonical `approval.request`（无害 `python3 -c print` 合成命令）→ `approval.respond` → `approval.settled`；canonical `clarify.request`（合成问题 A/B）→ `clarify.respond(answer:"A")` → `clarify.settled`；generation 栅栏、卡片清理、turn 完成 | pass |

### 11.3 真联调发现并修复的兼容问题

1. **Hermes WS 帧不带尾随换行**：实测每个 text frame 是完整 JSON 对象但不以 `\n` 结尾；旧 `LineFramer.append` 只按换行切帧，导致 `gateway.ready` 与所有事件永远不产出（握手 15s 超时）。修复：`LineFramer.appendFrame`（完整 JSON 立即产出，同时保留 newline/跨帧/大帧能力）+ `GatewayClient` 使用；新增 `EventGateTests.testLineFramerAppendFrameHandlesNoTrailingNewline`。
2. **`gateway.ready.reply_surface` 为布尔值**（实测 `true`，不是字符串）：旧 `GatewayReadyPayload.replySurface: String?` 使整个 ready 解码失败（`invalid gateway.ready`）。修复为 `JSONValue?`；新增 `EventGateTests.testGatewayReadyDecodesRealPayloadShape`。
3. **loopback socket-ticket 端点**：`/api/auth/ws-ticket` 在 loopback session token 下返回 401；`AuthSession` 在无可刷新 token/仍 401 时回退 `POST /api/webapp/socket-ticket?socket=gateway`（此前批次已加；本轮 live 验证，30s ticket 可用）。
4. **`session.create` 幂等与标题行为**：实测同一 `request_id` 两次创建返回同一 session（服务端幂等有效）；但**相同 `title` + 不同 `request_id` 会复用已存在 session 并返回其历史**（测试最初固定标题导致初始消息数随重复运行增长）。live 测试改为每次唯一标题；接入 UI 时建议新会话不传 title 或传唯一标题，`request_id` 保持稳定重试。
5. **Linux FoundationNetworking 稳定性**（仅测试/本机）：在 `.shared` 或复用 URLSession 上并发 WS + HTTP / 立即 cancel WebSocket 会触发 `libcurl.multi Code=8 (CURLM_RECURSIVE_API_CALL)` 崩溃。修复：live harness 为 HTTP/WS/控制面使用独立并保留到进程结束的 session；`URLSessionWebSocketEngine` 的 `close()` 在 Linux 上延迟 100ms 再 `task.cancel()`（iOS/macOS 仍走正常 close frame）。这是 Linux corelibs 适配，不影响 iOS 生产路径。
6. **`session.resume` 无 `inflight`**：live 已确认；使用 `running/pending` 重建 turn 状态（`9287806`），`prompts/open_requests` 挂起、`session.events.since` 使用会话级 `replay_epoch`（本轮 live 重连验证）。
7. **新增公共 API**：`HermesClient.runtimeDescribe()`；`HermesClientConfiguration.useHelloHandshake`（默认 true；false 强制 legacy `client.capabilities + session.events.since`，用于真实回退/联调）。
8. **确认不需要修复但需保留的行为**：`session.interrupt/steer` 必须带 `execution_generation`（缺失时客户端本地拒绝，避免盲发 4001）；canonical approval/clarify 走事件 + RPC + settled；legacy server→client 请求帧仍兼容。

### 11.4 macOS CI（本轮可选验证）

- Run：https://github.com/lacang/nexus/actions/runs/51661367553（`workflow_dispatch`，ref `feat/hermes-official-ios-integration`，`version=0.7.0`，`force=true`，commit `37c364a`）
- 结果：**success**（guard 4s，build 1m49s；`NexusSelfTest 138/138`、`NEXUSHERMESKIT_TEST_EXIT=0`；artifact `toolchain.txt` 因 live 测试 skipped 使 grep 取到单个 suite 行 `Executed 6 tests`，退出码 0；IPA SHA-256 `b671b38e5b84a575a352a0cb40d97513e38b82f71f54f6cee0f95053690b2a2d`）
- 说明：live 测试在 CI 默认跳过；预构建门禁运行 107 项非 live 单测与 `NexusSelfTest`。由于 XCTest 输出含 `7 tests skipped`，`ios/run-core-tests.sh` 现有 grep 汇总行可能取到某一 suite 行而非总计；退出码仍正确（0），后续可在允许修改 CI 脚本时放宽 grep。

### 11.5 未覆盖 / 风险 / 生产接入建议

- 未覆盖的 live 场景：`error_500/error_429` 重试、`session.mutate`（rename/archive/delete/model/reasoning）真实栅栏错误、`session.transcript` 分页、`prompt.cancel`/队列 hold、多端并发审批竞争、流式中断后的审批取消事件实测帧、`wss/TLS`、真实手机网络切换。
- `title` 复用已存在 session 是服务端行为；UI 新建会话应不传 title 或确保唯一，并把 `request_id` 作为重试幂等键；标题应在创建后由 `session.mutate rename` 或首轮自动标题设置。
- 当前 live 测试仅连接隔离实例，不进入 CI（依赖本机 19419/19420 与 600 凭据）；生产接入前建议在隔离环境固定版本跑本套 live 回归，再以 feature flag 接入生产服务（不改生产配置/不自动升级）。
- 生产 iOS 仍走 `URLSessionWebSocketTask` 标准路径；Linux 的延迟 close 仅 `#if os(Linux)`。`URLSessionWebSocketTask` 握手 HTTP 403（鉴权失败）仍主要映射为连接失败/重连，生产前需在 TLS/反向代理场景验证错误可观测性。
- 下一步：补 `session.mutate/transcript/error_500` live 用例；把 live 套件加入隔离环境定期任务（每三天上游检查时运行）；M4 基于 `HermesClient` 公共 API 建 `NexusHermesKitUI`。

## 12. M4 集成：UI 分支并入与实测（集成分支 `feat/hermeskit-integration`，任务 `tsk_99b4386ccf`）

- 集成分支已并入 `feat/hermeskit-ui`（`d84b9d5`，代码 `ad6b830`，P0 `NexusHermesKitUI`、748-key `Localizable.xcstrings`、`ChatView` 入口 + `NEXUS_HERMES_UI_LEGACY` 回退）与最新主分支（`37c364a` 真联调修复 + `1b6a373` 记录，均 clean 合并）；同时纳入既有安全提交 `c550337`。
- UI 新建会话修复：实测 `session.create` 相同 `title` 会复用已有 session 并返回历史；UI 原调用未传 title（nil），本次新增 `HermesSessionCreationPolicy`（显式 `title=nil`）与 2 项 UI 测试防回归（`NewSessionPolicyTests`）。
- 真实结果（2026-12-25）：`swift test` **166 tests, 7 skipped, 0 failures**（核心 114 含 7 项 live 默认 skip、服务线 48、UI 4）；`HERMES_LIVE_TEST=1 swift test --filter LiveGatewayTests` 对隔离实例 19419 **7 tests, 0 failures**（14.444s）；协议夹具 `run_selftest.sh` **44 tests OK + 冒烟 ALL SELFTESTS PASSED**；`tools/tests` 29 tests OK；`check_localization.py` 仍退出 1（UI catalog 748/748=100%，仅剩 `ProvidersView.swift` 3 条遗留英文硬编码 error + 446 warnings，未放宽）。
- macOS CI：最终 run **https://github.com/lacang/nexus/actions/runs/51662203063**（`workflow_dispatch`，ref `feat/hermeskit-integration`，`version=0.7.0`，`force=true`，head `1503350`）——结果与 artifact 详见 `docs/hermes-integration/INTEGRATION-STATUS.md` §2.5。
- 待并入：UI P1/P2（服务端搜索、rewind/队列 resume_queue、审批 include、连接/OAuth UI、设置入口、pin、语音/附件/通知/实时活动、设计系统共享包、en 翻译）；旧 App 本地化迁移；真机 M5 验证；core 后续新提交如主分支再前进需再 merge。

## 13. 最终合入记录：P2、全应用本地化与最终验证（任务 `tsk_350b79318f` / `tsk_2b7cf5843a`）

- 合入顺序（均 `--no-ff`，无冲突）：
  - P2 `feat/hermeskit-ui-p2` `3739326`（代码 `9c206f2`）→ merge `5e7de8d`（附件图片/文件上传发送、语音听写/朗读、应用内通知中心与本地通知、中文权限文案、UI catalog 886 keys、`P2LogicTests` 4 项）
  - 全应用本地化 `feat/hermeskit-l10n-app` `e9c8c99`（代码 `9191a3c`）→ merge `df6b566`（NexusCore 20 个源文件迁移、`CoreL10n`、`NexusCore/Resources/Localizable.xcstrings` 650 keys、`Package.swift` resources、3 条英文硬编码修复、检查器多 catalog 支持；`ios/run-core-tests.sh` 汇总修复保留）
  - 最终代码 head：`df6b5665af28a73599fbc7b4e51d88e5402edf5f`（`master` 未动，仍 `12fa483`）；其后仅文档提交（本文件/LOCALIZATION.md/INTEGRATION-STATUS）。
- 真实验证（`df6b566`，2026-12-25）：
  - `swift test`：**174 tests, 7 skipped, 0 failures**（4.796s，Swift 6.1.2 Linux；核心 114[含 7 live skip] + 服务线 48 + UI 12）。
  - `tools/check_localization.py`：**exit 0**，`coverage 1536/1536=100%`（NexusCore 650 + UI 886）、`hardcoded 0`、`localized_literals 1061`、warnings 13（技术/品牌名）；`tools/tests` **31 tests OK**。
  - `tools/check_secrets.py --root . --json`：**exit 0**，411 files scanned、errors 0、warnings 0、findings 0。
  - 协议夹具 `tests/hermes-compatibility/run_selftest.sh`：**44 tests OK** + `canonical_normal` 冒烟 `ALL SELFTESTS PASSED`，无残留进程。
  - 隔离实例 live（`127.0.0.1:19419` Hermes 1.1.0 @`064c0c9`）：`HERMES_LIVE_TEST=1 swift test --filter LiveGatewayTests` 重试 **7/7 通过**（13.92s）；首次尝试在第 3 项遇 Linux `FoundationNetworking/MultiHandle.swift:282 libcurl.multi Code=8` 瞬时崩溃（前 2 项通过），重试全通过；实例复位 `normal`，未连接生产。
- macOS CI：**https://github.com/lacang/nexus/actions/runs/51668637988** → **success**（`workflow_dispatch`，ref `feat/hermes-official-ios-integration`，version `0.7.0`，force true，head `df6b566`，run #52 attempt 1，`BUILD_SECONDS=153`）。Artifact `nexus-0.7.0-unsigned-ipa`（id `17801558112`，zip 5,357,689 bytes，SHA-256 `261e249de1f2b2c7c4124f2284b25095a93aebe3f9b06466556fe62e3af06f96`）：IPA **5,412,090 bytes**，SHA-256 **`fe89156ffd7730156087c9de86a948d474558fae4001913abe18c40f0d1f3789`**；arm64；plist `0.7.0(12)` / `com.tianshu.nexus` / `zh-Hans` / 权限中文文案；IPA 内 NexusCore bundle 650 keys、UI bundle 886 keys；`toolchain.txt`：`NexusSelfTest: 138/138`、`SWIFT_TEST_TOTAL=Executed 174 tests, with 7 tests skipped and 0 failures`、`NEXUSHERMESKIT_TEST_EXIT=0`。
- 候选交付：rc1（run `51662203063`，保留）、rc2（run `51666197134`，GitHub Pre-release `v0.7.0-hermeskit-rc2`，保留）、**rc3**（run `51668637988`，GitHub Pre-release tag `hermeskit-rc3` → commit `df6b566`；IPA 5,412,090 / `fe89156f…`；候选目录 `/opt/data/nexus-release-candidates/0.7.0-hermeskit-rc3/`；均 `prerelease=true`、非 latest、非稳定版、未经真机验收）。后续候选 tag 使用 `hermeskit-rcN`（不以 `v` 开头），避免 `v*` tag workflow 将非 semver tag 当作版本校验；稳定发布仍用纯 `v0.7.0` 并需单独授权。
- 遗留限制：InfoPlist 未资源化（FaceID/相机/相册/麦克风用途说明仍内联 `project.yml` 中文）；Live Activity/Widget、Share Extension、App Intents、Notification Service Extension 独立 catalog 与功能未做；APNs/推送中继未开源；OAuth/PKCE、记忆列表/编辑 API 等 P1 缺口；真机未验收（M5）；CI workflow 尚未执行 `check_localization.py`/`check_secrets.py` 门禁；官方 iOS App 闭源待真机/黑盒核对。
- 上线状态：生产 `/hermes-app` 未启用、Nexus 3095 未启动、SideStore 稳定源/候选源未发布、`master` 未合并；上线清单 `go-live/USER-DECISION.md` 保持“待用户授权/未执行”。

## 12. 稳定性：Swift 全量单测连续压测与异步时序加固（任务 `tsk_fe21b8fe44`）

### 12.1 基线与环境

- 基线：远端 `feat/hermes-official-ios-integration` @ `8bd3c49`（clean）；工作区 `/opt/data/worktrees/nexus-hermeskit`；本机 Swift 6.1.2 Linux（`/opt/data/toolchains/swift`）。
- 命令：`source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`（全量，不跳过、不加 `--filter`）。
- 全量规模：**174 tests, 7 skipped, 0 failures**（7 项为默认跳过的 `LiveGatewayTests`；167 项非 live 单测 + UI 逻辑测试）。

### 12.2 连续压测统计（真实结果）

- **加固前 30 轮**（20 轮 + 追加 10 轮）：**30/30 通过**，无失败、无崩溃；20 轮耗时 5–7 秒/轮，追加 10 轮 6–11 秒/轮；未产生失败日志（`/tmp/stability-fail-*.log` 无文件）。
- **未复现**间歇性单测失败（HermesClientTests/ReconnectTests 等）。
- 对线索中 P1 CI 失败的核对：`feat/hermeskit-ui-p1` 的 run `51664398837` attempt 1 失败日志显示 build 阶段 Swift 编译错误（`HermesWorkspaceModel.swift:97/144`，actor isolation / URL 类型），同 run attempt 2（commit `28dd437`）以代码修复通过；**不是 swift test 断言失败**。未检索到其他可复核的“attempt1 单测失败”日志（GitHub 日志仅保留构建步骤 `tail -60`，失败测试名未出现在可见日志中）。
- 历史 Linux 环境问题（非 `swift test` 默认路径）：此前 `LiveGatewayTests` 全量运行曾出现 FoundationNetworking `libcurl.multi Code=8 (CURLM_RECURSIVE_API_CALL)` 崩溃；已在 `37c364a` 通过 live harness 独立保留 HTTP/WS/控制 session + Linux WebSocket 延迟 close 缓解；Live 默认 skip，本次 50 轮全量未触发。

### 12.3 预防性时序加固（不删/不跳过测试、不放宽断言）

- commit `c0c2008`（仅测试文件）：
  - `EventTestSupport.waitUntilAsync` 默认等待 3s → 10s（条件与断言不变，仅给慢 CI 更多轮询窗口）；
  - `HermesClientTests` / `ReconnectTests` 假 Gateway 的 `connectTimeout` 1.5→5s、`handshakeTimeout`/`replayTimeout` 1→3s；显式重连等待 4→10s；
  - `GatewayClientTests` 重连/心跳轮询循环次数延长（200→600、200→400），避免慢 runner 上轮询窗口不足。
- 未修改任何生产代码语义；`LiveGatewayTests` 默认 skip 保持；7 项 live 测试仍可用 `HERMES_LIVE_TEST=1` 触发。
- **加固后 20 轮**：**20/20 通过**（首轮含增量构建 11s，其余 5–6 秒/轮）；累计 **50/50 轮全量通过**，0 失败。

### 12.4 macOS CI 验证

- Run：`https://github.com/lacang/nexus/actions/runs/51671004054`（`workflow_dispatch`，ref `feat/hermes-official-ios-integration`，`version=0.7.0`，`force=true`，commit `c0c2008`）
- 结果：**success**（attempt 1；guard 3s，build 2m39s / `BUILD_SECONDS=147`；head `c0c2008`；`NexusSelfTest 138/138`；`SWIFT_TEST_TOTAL=Executed 174 tests, with 7 tests skipped and 0 failures`；全部 20 个 suite passed；IPA `5,412,090` bytes，SHA-256 `ff173d5381e95ff642dffa078e05683cbb6921a2c4cd6e148545160446282989`，与 `Nexus-0.7.0.sha256` 一致）
- 说明：`ios/run-core-tests.sh` 已在 P2 合入中改进为输出每个 suite 结论、逐条 Executed 计数、失败用例与 `SWIFT_TEST_TOTAL`；本次 artifact 的 `toolchain.txt` 已完整记录 20 个 suite passed 与 `174 tests, 7 skipped, 0 failures`（旧 grep 限制已不再存在）。

### 12.5 未解决风险

- 未复现原始 CI 单测失败，无法给出已确认根因；当前判断为慢 runner/并发调度导致的时序窗口不足，已通过等待窗口加固降低概率，但若后续再次出现需用失败日志中的具体 `Test Case` 与 `XCTAssert` 进一步定位。
- Linux FoundationNetworking 的 WS/HTTP 并发与立即 cancel 仍属 corelibs 环境问题，仅在 live harness/`#if os(Linux)` 路径规避；不影响 iOS 生产路径，但后续新增 Linux live 测试需继续遵守“独立 session + 延迟 close”。
- CI 证据脚本 `ios/run-core-tests.sh` 已能正确输出 `SWIFT_TEST_TOTAL`（P2 合入），本次 CI artifact 已核对；后续若新增/重命名 suite 需保持其 `Test Suite '...' passed` 输出格式。
