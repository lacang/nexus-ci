# CI / 测试门禁说明（Nexus-HermesKit）

## 当前状态

- 唯一工作流：`.github/workflows/ios-unsigned-ipa.yml`（`workflow_dispatch` + `push tag v*`；macos-15 / Xcode 16.4 / iOS 18.5 / XcodeGen 2.49.1）。
- 既有 token 的 OAuth scope 为 `read:user, repo`，**没有 `workflow` scope**，GitHub 会拒绝通过该 token 修改 `.github/workflows/*`。本仓库未绕过权限。
- 为保证测试真实进入 macOS CI，测试门禁放在 `ios/project.yml` 的 `preBuildScripts`：
  - GitHub Actions 环境（`CI=true` / `GITHUB_ACTIONS=true`）下执行 `ios/run-core-tests.sh`；
  - 脚本运行 `swift run --package-path NexusCore NexusSelfTest`，失败会使 `xcodebuild build` 失败；
  - 结果写入 `ios/toolchain.txt`，随现有 workflow 的 artifact 上传，便于核对 `NexusSelfTest: x/y checks passed` 与退出码。
- 本地非 CI 构建跳过该测试门禁（避免无谓拖慢开发构建）；本地可单独运行 `bash ios/run-core-tests.sh`。

## 启用独立测试工作流

`ci/ios-test.yml` 是已准备好的独立测试工作流草稿。因缺少 `workflow` scope 未放入 `.github/workflows/`。由有权限的 token 或仓库管理员在网页端复制为 `.github/workflows/ios-test.yml` 即可启用（含 `workflow_dispatch` 与分支路径触发）。

## NexusHermesKit 后续接入（本轮不接包）

`ios/Modules/NexusHermesKit/` 作为本地 SwiftPM 包接入 `ios/project.yml` 的最小改动：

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

- 核心 target 保持 Foundation-only（可 macOS 跑 `swift test`）；UI target 单独成包，避免 `NexusCore ↔ NexusHermesKitUI` 循环依赖。
- 接入后在测试工作流追加 `swift test --package-path ios/Modules/NexusHermesKit`（或 `xcodebuild test` 模拟器方案）；模拟器 runtime 可用性需在 macos-15 实测。
- 版本约定：当前专项分支已对齐候选版本 **0.7.0 (build 12)**（`ios/project.yml` 四处 + `AppModel.appVersion` + `NexusSelfTest` 断言 + `ios/build-unsigned-ipa.sh` 默认值）。发布元数据仍由独立发布流程更新，不自动写 `releases/*`。
