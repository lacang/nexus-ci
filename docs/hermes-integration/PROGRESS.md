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
