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
