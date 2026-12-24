# M3/M4 集成状态（INTEGRATION-STATUS）

- 任务：`tsk_40d807982f`（M3 集成预备）→ `tsk_99b4386ccf`（M4 集成：合并 UI 分支并实测）
- 分支：`feat/hermeskit-integration`；worktree：`/opt/data/worktrees/nexus-hermeskit-integration`
- 基线演进：`origin/feat/hermes-official-ios-integration` → 先 fetch `9287806` → 合并 5 个来源分支 → 并入 `1fd06a7` → 并入 `37c364a`（隔离 Hermes 1.1.0 真联调与协议兼容修复，含 7 项 live 测试默认 skip）→ 并入 `1b6a373`（M3 真联调记录/PROGRESS）
- 边界：未改动主 worktree（`/opt/data/worktrees/nexus-hermeskit`，core2 在用）、其他 worker worktree、`master`、生产；未改 core 的 `Protocol/Transport/Auth/Sessions/Events` 语义（仅 UI 新增策略文件/测试 + 少量 UI 调用点）。
- 结论：UI 分支已并入、全部本机测试/夹具/本地化检查/隔离实例 live 测试与 macOS CI 均已真实执行并记录（见下）；当前集成分支为含 P0 SwiftUI 界面、核心状态机、服务线与协议夹具的候选构建。

## 1. 合并记录（全部 `git merge --no-ff`；无冲突、无手工改写）

| 顺序 | 来源 | 源 SHA | 合并/提交 | 结果 |
|---|---|---|---|---|
| 1 | `feat/hermeskit-research` | `b8d3ee7` | `e0ed3cf` | clean（研究资产归档/索引） |
| 2 | `feat/hermeskit-l10n` | `46473b9` | `387b0d5` | clean（zh-Hans 术语表/检查器/规范） |
| 3 | `feat/hermeskit-fixtures` | `a491d2a` | `b171f17` | clean（协议夹具 + FIXTURES.md） |
| 4 | `feat/hermeskit-services-a` | `b2073d2` | `f271176` | clean（Capabilities/Automations + 27 tests） |
| 5 | `feat/hermeskit-services-b` | `4667d12` | `659b55e` | clean（Attachments/Voice/Notifications + 21 tests） |
| 6 | 基线 `feat/hermes-official-ios-integration` | `1fd06a7` | `c2d2b93` | clean（PROGRESS +70） |
| 7 | 安全提交（集成分支既有） | `c550337` | — | 本地 pull --ff-only 纳入（敏感信息扫描器/第三方声明） |
| 8 | 最新基线（live 联调修复） | `37c364a` | `00ef21c` | clean（LiveGatewayTests 7 项 + EventGate +2 + 协议兼容修复） |
| 9 | `feat/hermeskit-ui` | `d84b9d5`（代码 `ad6b830`） | `cb88ffa` | clean（NexusHermesKitUI target/product、P0 工作区、Localizable.xcstrings 748 keys、ChatView 入口 + `NEXUS_HERMES_UI_LEGACY` 回退、project.yml knownRegions、2 项 UI 测试） |
| 10 | 最新基线（真联调记录） | `1b6a373` | `86ff128` | clean（PROGRESS +54） |
| 11 | UI 新建会话 title 回归修复 | — | `1503350` | 新增 `HermesSessionCreationPolicy`（title=nil）+ 2 项 UI 测试；修改 `HermesWorkspaceModel.createSession` 显式传 nil title |
| 12 | 本状态文档 | — | 见分支 HEAD | 仅文档 |

### 1.1 关键文件合并结果（人工核对）

- `ios/Modules/NexusHermesKit/Package.swift`：保留现有 `NexusHermesKit` 目标与 `exclude`（含 `Capabilities/README.md` 等），并合入 `NexusHermesKitUI` product/target（依赖 `NexusHermesKit`、`resources: [.process("Resources")]`）与 `NexusHermesKitUITests` test target。已 `grep` 核对。
- `ios/NexusCore/Package.swift`：保留原有 `NexusCore` + `NexusSelfTest`，新增本地依赖 `../Modules/NexusHermesKit` 与 `NexusHermesKitUI` product 依赖（UI 分支实现）。
- `ios/NexusCore/Sources/NexusCore/ChatView.swift`：保留 UI 分支入口实现——默认 `HermesWorkspaceView(defaultServerURL: model.serverURL)`，`#if NEXUS_HERMES_UI_LEGACY` 回退 `HermesChatView(model:)`；旧视图/旧路径未删除。
- `ios/project.yml`：保留现有 target/preBuildScripts/版本 `0.7.0(12)`，并合入 `developmentLanguage: zh-Hans`、`knownRegions: [zh-Hans, en]`、`CFBundleDevelopmentRegion: zh-Hans`、`NexusHermesKitUI` product。
- 文档：`docs/hermes-integration/UI.md`、`RESEARCH-INDEX.md`、`LOCALIZATION.md`、`FIXTURES.md`、`SERVICES-A/B.md`、`PROGRESS.md` 均保留；本文件新增。
- 冲突：**无**；未出现需要判断的代码/测试冲突；未改 core 语义。

## 2. 本机验证（真实执行，2026-12-25）

### 2.1 `swift test`（NexusHermesKit + UI）

命令：`source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`

结果：**Executed 166 tests, with 7 tests skipped and 0 failures**（5.036s，Swift 6.1.2，Linux x86_64）。

| 分类 | 套件 | 数量 | 失败 |
|---|---|---|---|
| 核心传输/协议 | AuthTests 14、GatewayClientTests 14、HTTPTests 10、ProtocolTests 13 | 51 | 0 |
| 核心状态机/重放 | EventGateTests 11、HermesClientTests 16、InteractionStoreTests 6、MessageStoreTests 12、ReconnectTests 5、SessionStoreTests 6 | 56 | 0 |
| 核心 live 联调（默认 skip） | LiveGatewayTests | 7（全部 skipped，需 `HERMES_LIVE_TEST=1`） | 0 |
| 服务线 A | AutomationsTests 9、CapabilitiesTests 18 | 27 | 0 |
| 服务线 B | AttachmentServiceTests 8、NotificationServiceTests 6、VoiceServiceTests 7 | 21 | 0 |
| UI | ErrorPresenterTests 2、NewSessionPolicyTests 2 | 4 | 0 |

核对：核心 114（51+56+7 skipped）+ 服务线 48 + UI 4 = **166**；默认 `swift test` 退出码 0。较 M3 时 153 增加：live 联调修复带来的 EventGate +2、LiveGatewayTests 7（skip）、UI ErrorPresenterTests 2、NewSessionPolicyTests 2，以及此前并入的 UI/服务线。

### 2.2 隔离实例 live 回归（真实连接 127.0.0.1:19419）

命令：`HERMES_LIVE_TEST=1 swift test --filter LiveGatewayTests`

结果：**Executed 7 tests, with 0 failures (0 unexpected) in 14.444s**，退出码 0；隔离实例健康检查 `http://127.0.0.1:19419/api/health` 返回 `{"ok":true,"version":"1.1.0","commit":"064c0c9d…","auth_required":false}`（mock LLM 19420）。通过用例：

- `testLiveHandshakeRuntimeAndREST`（0.457s）
- `testLiveNormalAndSseMultiTurns`（1.423s）
- `testLiveSlowInterruptAndSteer`（7.952s）
- `testLiveToolCall`（1.032s）
- `testLiveStreamAbortError`（1.290s）
- `testLiveApprovalAndClarify`（1.549s）
- `testLiveReconnectReplayWithLegacyEventsSince`（0.740s）

live 套件由 core 的 `LiveHarness` 从本机 600 凭据文件读取测试凭据（未打印/未写入仓库），tearDown 把隔离实例场景复位 `normal`；运行后复核 `/api/health` 仍 `ok:true`。未连接生产。

### 2.3 协议夹具自测

命令：`bash tests/hermes-compatibility/run_selftest.sh`（在最终 tip `1503350` 上复跑）

结果：**44 tests, OK**（`Ran 44 tests`）+ `127.0.0.1:19511` `canonical_normal` 冒烟（`gateway.ready -> session.create -> prompt.submit -> message.complete`）→ 停止 → 健康端点不可达 → **`ALL SELFTESTS PASSED`**（退出码 0）；无残留 `gateway_fixture.py` 进程。

### 2.4 本地化检查（不放宽）

命令：`python3 tools/check_localization.py` → **退出码 1**（预期；未修改检查器/未加 `--allow-no-catalogs`）：

```text
FAIL localization check (source=zh-Hans, target=zh-Hans)
coverage: total=748 translated=748 missing=0 exempt=0 percent=100.0%
hardcoded: total=449 english=3 cjk=428 dynamic=18 other=0 localized_literals=0
catalog ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Resources/Localizable.xcstrings: sourceLanguage=zh-Hans 748/748 translated, missing=0, exempt=0
errors (3):
  - ios/NexusCore/Sources/NexusCore/ProvidersView.swift:28 ... hardcoded English user-visible literal ...
  - ios/NexusCore/Sources/NexusCore/ProvidersView.swift:125 ... 'Base URL' ...
  - ios/NexusCore/Sources/NexusCore/ProvidersView.swift:147 ... 'API Key' ...
warnings (446): ...（旧 App 中文/动态硬编码，未迁移 xcstrings）
```

- 对比 M3 基线：UI 的 `Localizable.xcstrings` 已纳入，coverage 从 **0.0%（0 keys）→ 100.0%（748/748）**；错误从 4 条（无 catalog + 3 英文）降为 **3 条**（全部是遗留 `NexusCore/ProvidersView.swift` 英文硬编码，未放宽）；warnings 446 不变（旧 App 未迁移范围）。
- 工具自测：`python3 -m unittest discover -s tools/tests -p 'test_*.py'` → **29 tests, OK**（2.998s）。

### 2.5 macOS CI（GitHub Actions，真实执行）

- workflow：`.github/workflows/ios-unsigned-ipa.yml`；触发：`GH_TOKEN`（`/opt/data/.github_token` 注入、未打印）+ `gh workflow run ios-unsigned-ipa.yml --ref feat/hermeskit-integration -f version=0.7.0 -f force=true`；head commit `1503350`。
- Run：**https://github.com/lacang/nexus/actions/runs/51662203063**
- 结果：**success**（`completed success`；head `1503350069`；guard 3s，build 2m26s，`BUILD_SECONDS=134`；步骤 6/7/8 `Build unsigned arm64 iOS app` / `Validate app bundle and package IPA` / `Upload IPA artifact` 全部 success）。
- Artifact：`nexus-0.7.0-unsigned-ipa`（id `17799491789`，zip 4,677,548 bytes）。
  - `Nexus-0.7.0-unsigned.ipa` **4,729,229 bytes**，SHA-256 **`f8da0a425a13bce345cbdf9f44d40c37c3c0aec323600bf22ccc5415a74bb02c`**；arm64 Mach-O；plist：`CFBundleIdentifier=com.tianshu.nexus`、`CFBundleShortVersionString=0.7.0`、`CFBundleVersion=12`、`CFBundleDevelopmentRegion=zh-Hans`。
  - `toolchain.txt`（CI 测试门禁摘要，原文）：
    - `NexusSelfTest: 138/138 checks passed, failures=0`；`NEXUS_SELFTEST_EXIT=0`
    - `Executed 7 tests, with 0 failures (0 unexpected) in 0.013 (0.014) seconds`；`NEXUSHERMESKIT_TEST_EXIT=0`
  - 说明（如实记录）：`toolchain.txt` 的 swift test 汇总行是既有 `ios/run-core-tests.sh` 的 `grep ... | tail -1` 取到的**单个 suite 行**（本次 `LiveGatewayTests` 以 `7 tests skipped` 收尾，其 “with 7 tests skipped and 0 failures” 不匹配现有 grep 正则，导致取到前面某个 7 项 suite 行）；`NEXUSHERMESKIT_TEST_EXIT=0` 证明 `swift test` 全量退出码 0。全量数量以本机真实输出为准：**166 tests, 7 skipped, 0 failures**（§2.1）；本机同代码 `HERMES_LIVE_TEST=1` 的 7 项 live 全部通过（§2.2）。该汇总行 quirk 属既有 CI 脚本问题（修复需改 `ios/run-core-tests.sh`/workflow，不在本次范围；已在 PROGRESS §11.4 记录）。
- 说明：先前在 `cb88ffa` 上的 run `51661858686`（UI 合并、未含 title 修复/1b6a373）在最终 run 触发后被主动取消（`cancelled`，superseded），不作为最终证据；UI 分支自身 CI `51660542238`（`ad6b830`）已成功（UI 代码编译/测试链路验证）。
- 本机 Linux 无法运行 `NexusSelfTest`（依赖 SwiftUI），以 macOS CI 的 artifact `toolchain.txt` 为门禁证据；CI 测试的是代码提交 `1503350`，之后仅追加本状态文档与 PROGRESS 记录（无代码变化）。

## 3. 待并入 / 后续

- **live 联调**：核心真联调（`37c364a`/`1b6a373`，7 项 live 测试）已并入并在本机隔离实例 19419 跑通；后续若主分支再有更新（截至本文件写入，`origin/feat/hermes-official-ios-integration` 为 `1b6a373`），需再 merge 一次最新主分支。
- **UI 后续（P1/P2，源自 `docs/hermes-integration/UI.md` §3）**：
  - P1：服务端会话全文搜索接 UI（当前仅本地过滤）；编辑重发完善（core 无 `rewind` 辅助，当前 `session.mutate operation:"rewind"` + send）；`prompt.resume_queue` 队列“继续发送”；审批 `include`/jobs 勾选；`allow_permanent`/`smart_denied` 呈现；连接/登录升级（OAuth/PKCE 或 token 获取，当前最小 URL+token Keychain）；服务器/智能体切换、模型/Skills/MCP/插件/定时/记忆设置入口；会话固定（pin）；完整设置页；`source=mobile`/`reply_surface=mobile` 待服务端确认。
  - P2/待确认：语音/附件/通知/实时活动/Device Access 入口（当前不显示假入口）；Markdown 图片/LaTeX/Mermaid；`NexusHermesKitUI` 与 `NexusCore.DesignSystem` 双份 token 抽共享 `NexusDesignSystem`；`en` 翻译审校；Live Activity/Widget/Share/Intents/Notification Service 独立 `.xcstrings`。
- **遗留本地化**：`NexusCore/ProvidersView.swift` 3 条英文硬编码 error + 446 条旧 App 中文/动态硬编码 warning 仍需全应用迁移到 `.xcstrings`（本次未放宽检查）。
- **真机/模拟器**：UI 运行态、键盘/长文本/动态字号/中文布局、通知/权限弹窗、Live Activity、Siri/快捷指令、分享扩展、`wss/TLS` 与鉴权失败分类、后台/网络切换等需 M5 真机验证（本轮 CI 仅做 macOS 编译 + 单测 + `NexusSelfTest`）。
- **核心后续**：core2 后续修复/特性（若触及 `Protocol/Transport/Auth/Sessions/Events`）继续由 core 分支合入；本集成分支不在 core 语义上做额外改写。

## 4. 合并注意点

- 来源分支基线各不相同（research `acdf83d`、l10n/services-a/services-b `c24565c`、fixtures `905c1c3`、UI `acdf83d`），改动路径基本不重叠；本次 11 次合并均无冲突。
- UI 分支未包含 `37c364a` 的协议兼容修复；集成顺序为“先并入最新基线（`37c364a` → `1b6a373`）再并入 UI（`d84b9d5`）”，合并后 core 状态机/live 修复与 UI 同时存在（`Package.swift`/`ChatView`/`project.yml` 由 git 自动合并，已人工核对保留双方内容）。
- UI 新建会话传固定 title 会被后端复用旧会话：已核对 UI 原本 `createSession()` 未传 title（默认 nil），本次新增 `HermesSessionCreationPolicy` 显式固定 `title=nil` 并补 2 项 UI 测试（Linux/macOS 均可跑）防回归；标题由用户重命名/服务端自动标题接管，唯一性由 `request_id` 保证。
- CI 并发组按 `ios-ipa-0.7.0` 串行；本次先取消旧 run 再触发最终 run，避免排队/重复消耗 macOS 分钟。
