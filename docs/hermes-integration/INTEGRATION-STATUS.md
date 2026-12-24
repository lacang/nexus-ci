# M3 集成预备状态（INTEGRATION-STATUS）

- 任务：`tsk_40d807982f`（M3 集成预备：合并已完成分支并验证）
- 分支：`feat/hermeskit-integration`；worktree：`/opt/data/worktrees/nexus-hermeskit-integration`
- 基线：`origin/feat/hermes-official-ios-integration` 先 fetch 确认为 `9287806`（`fix(hermeskit): 从 resume 的 running/pending 重建 turn 状态`）；合并 5 个来源分支后再并入最新基线 `1fd06a7`（`docs(hermes-integration): 记录 M3 批次 2 状态机、编排、重放与 105 项单测/CI 实测`，相对 `9287806` 仅新增 `docs/hermes-integration/PROGRESS.md` 70 行）
- 边界：未改动主 worktree（`/opt/data/worktrees/nexus-hermeskit`，core2 在用）、其他 worker worktree、`master`、生产；未改 core 的 `Protocol/Transport/Auth/Sessions/Events` 文件（本集成未产生任何代码修复）

## 1. 合并记录（每步 `git merge --no-ff`）

| 顺序 | 来源分支 | 源 SHA | 合并提交 | 结果 |
|---|---|---|---|---|
| 1 | `feat/hermeskit-research` | `b8d3ee7` | `e0ed3cf` | clean（49 files；`research/hermes-ios/**`、`docs/hermes-integration/RESEARCH-INDEX.md`） |
| 2 | `feat/hermeskit-l10n` | `46473b9` | `387b0d5` | clean（4 files；`docs/hermes-integration/LOCALIZATION.md`、`zh-Hans-glossary.json`、`tools/check_localization.py`、`tools/tests/test_check_localization.py`） |
| 3 | `feat/hermeskit-fixtures` | `a491d2a` | `b171f17` | clean（18 files；`tests/hermes-compatibility/**`、`docs/hermes-integration/FIXTURES.md`） |
| 4 | `feat/hermeskit-services-a` | `b2073d2` | `f271176` | clean（13 files；`Automations/**`、`Capabilities/**`、`AutomationsTests.swift`、`CapabilitiesTests.swift`、`SERVICES-A.md`） |
| 5 | `feat/hermeskit-services-b` | `4667d12` | `659b55e` | clean（13 files；`Attachments/**`、`Notifications/**`、`Voice/**`、`AttachmentServiceTests.swift`、`NotificationServiceTests.swift`、`VoiceServiceTests.swift`、`SERVICES-B.md`） |
| 6 | 最新基线 `origin/feat/hermes-official-ios-integration` | `1fd06a7` | `c2d2b93` | clean（仅 `docs/hermes-integration/PROGRESS.md` +70） |

- **冲突：无。** 六次合并全部由 `ort` 自动完成，未出现冲突文件，未手工改写/覆盖任何来源分支内容。
- 基线关系说明：各来源分支创建基线不同——research 基于 `acdf83d`、l10n/services-a/services-b 基于 `c24565c`、fixtures 基于 `905c1c3`；因改动路径互不重叠（services-a/b 只新增服务文件与测试、l10n 只改 docs/tools、fixtures 只改 tests/hermes-compatibility + FIXTURES.md、research 只改 research/ 与 RESEARCH-INDEX.md），合并没有语义冲突。
- 占位文件（`research/hermes-ios/README.md`、`tests/hermes-compatibility/README.md` 等）以新内容为准（无冲突）。

## 2. 本机验证（真实执行，2026-12-25）

### 2.1 `swift test`（NexusHermesKit）

命令：`source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`

结果：**153 tests, 0 failures**（`Executed 153 tests, with 0 failures (0 unexpected) in 5.032s`，Swift 6.1.2，Linux x86_64）。分套件：

| 套件 | 数量 | 失败 |
|---|---|---|
| AttachmentServiceTests（services-b） | 8 | 0 |
| AuthTests | 14 | 0 |
| AutomationsTests（services-a） | 9 | 0 |
| CapabilitiesTests（services-a） | 18 | 0 |
| EventGateTests | 9 | 0 |
| GatewayClientTests | 14 | 0 |
| HTTPTests | 10 | 0 |
| HermesClientTests | 16 | 0 |
| InteractionStoreTests | 6 | 0 |
| MessageStoreTests | 12 | 0 |
| NotificationServiceTests（services-b） | 6 | 0 |
| ProtocolTests | 13 | 0 |
| ReconnectTests | 5 | 0 |
| SessionStoreTests | 6 | 0 |
| VoiceServiceTests（services-b） | 7 | 0 |

核对：核心状态机基线 105 项（51 传输/鉴权/协议 + 54 状态机/重放/交互）+ services-a 27 项（Automations 9 + Capabilities 18）+ services-b 21 项（Attachments 8 + Notification 6 + Voice 7）= **153 项**，全部通过；无编译错误、无需修改任何 core2 文件。

### 2.2 协议夹具自测

命令：`bash tests/hermes-compatibility/run_selftest.sh`

结果：**44 tests, OK**（`Ran 44 tests in 9.759s`），随后 `127.0.0.1:19511` 启动 `canonical_normal` 冒烟（`gateway.ready -> session.create -> prompt.submit -> message.complete`）→ 停止 → 健康端点不可达 → **`ALL SELFTESTS PASSED`**（退出码 0）；运行后无残留 `gateway_fixture.py` 进程。

### 2.3 本地化检查（记录基线，不放宽检查）

命令：`python3 tools/check_localization.py` → **退出码 1（预期）**，未修改检查器/未加 `--allow-no-catalogs`：

```text
FAIL localization check (source=zh-Hans, target=zh-Hans)
coverage: total=0 translated=0 missing=0 exempt=0 percent=0.0%
hardcoded: total=449 english=3 cjk=428 dynamic=18 other=0 localized_literals=0
errors (4):
  - no *.xcstrings String Catalog found under ios/ (use --allow-no-catalogs for a migration baseline)
  - ios/NexusCore/Sources/NexusCore/ProvidersView.swift:28 ... hardcoded English user-visible literal ...
  - ios/NexusCore/Sources/NexusCore/ProvidersView.swift:125 ... 'Base URL' ...
  - ios/NexusCore/Sources/NexusCore/ProvidersView.swift:147 ... 'API Key' ...
warnings (446): ...
```

- 基线含义：Swift 侧尚未迁移到 `*.xcstrings` String Catalog，覆盖率为 0；另有 3 条英文硬编码 error（`ProvidersView.swift` 28/125/147）与 446 条中文/动态硬编码 warning（`ios/NexusCore/**` 等）。这是 l10n 迁移的已知起点，不是本次合并引入的回归。
- 工具自身测试：`python3 -m unittest discover -s tools/tests -p 'test_*.py'` → **19 tests, OK**（2.047s）。

### 2.4 macOS CI（GitHub Actions，真实执行）

- workflow：`.github/workflows/ios-unsigned-ipa.yml`，`workflow_dispatch`，`ref=feat/hermeskit-integration`，`version=0.7.0`，`force=true`，head commit `c2d2b93`（代码状态与当前分支 HEAD 一致，后续仅追加本状态文档）。
- Run：**https://github.com/lacang/nexus/actions/runs/51659041432**
- 结果：**success**（`completed success`；guard 0m02s、build 2m04s，`BUILD_SECONDS=112`；head commit `c2d2b9366e`）。
- 步骤：guard `Resolve version and deduplicate` success；build `Generate Xcode project` / `Build unsigned arm64 iOS app` / `Validate app bundle and package IPA` / `Upload IPA artifact` 全部 success。
- Artifact：`nexus-0.7.0-unsigned-ipa`（id `17797482525`，zip 4,212,062 bytes；内含 `Nexus-0.7.0-unsigned.ipa` 4,260,760 bytes、`Nexus-0.7.0.sha256`、`plist.txt`、`arch.txt`、`toolchain.txt`、`build-meta.txt`）。
  - IPA SHA-256：`9d8dbf6526da03c4171f55921ad65db75c9ac6c079d7f6f6ac43918212877b8d`；arm64 Mach-O；`CFBundleShortVersionString=0.7.0`（workflow 已校验）、`com.tianshu.nexus`。
  - `toolchain.txt`（CI 测试门禁摘要）：
    - `NexusSelfTest: 138/138 checks passed, failures=0`，`NEXUS_SELFTEST_EXIT=0`
    - `Executed 153 tests, with 0 failures (0 unexpected) in 4.730 (4.740) seconds`，`NEXUSHERMESKIT_TEST_EXIT=0`
- 说明：CI 在 macos-15 上执行 `xcodegen generate` + `xcodebuild`（preBuildScripts 调用 `ios/run-core-tests.sh`：`NexusSelfTest` + `swift test`），并把测试摘要写入 `ios/toolchain.txt` 随 IPA artifact 上传；本机 Linux 无法运行 `NexusSelfTest`（依赖 SwiftUI），故以本次 macOS CI 作为其门禁证据。CI 测试的是代码状态 `c2d2b93`；之后仅追加本状态文档（无代码变化）。

## 3. 待并入 / 后续

- **核心负责人后续在主分支的“隔离实例真实联调测试”提交**：截至本文件写入，`origin/feat/hermes-official-ios-integration` 仍为 `1fd06a7`；该提交出现后需在集成分支再 merge 一次最新主分支（预期只增量新增联调测试/文档；若涉及 core `Protocol/Transport/Auth/Sessions/Events` 文件，保持集成只做合并、不在集成层改写）。
- **UI/core2 后续**：`feat/hermeskit-ui`（`acdf83d` 已随 `9287806`/`1fd06a7` 进入集成基线）之后的 UI 层及 core2 后续修复/特性待并入；当前集成分支包含核心状态机 105 项 + 服务线 48 项 + 夹具 44 项 + l10n 工具 19 项。
- **l10n 迁移**：`check_localization.py` 仍失败（无 `*.xcstrings` + 3 条英文硬编码），需在后续 UI/文案迁移中处理，不在本次集成放宽。
- **未运行项**：iOS/Xcode 端到端与真机/隔离实例联调（除 CI 构建+单测外的真机行为）；生产与隔离实例 19419 未连接、未修改。
- **已知差异/风险**：见 `docs/hermes-integration/FIXTURES.md` §7（真实录制推演项、tool result 类型、profile_id、`/api/auth/ws-ticket` 等）；`PROGRESS.md` 由核心维护，本文件只记录集成态。

## 4. 集成提交

- 集成分支当前 HEAD 见 `gh`/交付报告；合并提交：`e0ed3cf`、`387b0d5`、`b171f17`、`f271176`、`659b55e`、`c2d2b93`（另有本状态文档提交）。
