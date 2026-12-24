# NexusHermesKit（iOS 模块目录）

Nexus-HermesKit 专项的 iOS 模块落点。

## 与现有工程结构的关系

- 现有 iOS 工程：`ios/NexusCore/` 为 SwiftPM 包（target `NexusCore` + `NexusSelfTest`），`ios/App/` 为 App 入口，`ios/project.yml` 为 XcodeGen 工程描述；原仓库不存在 `ios/Modules/`。
- 本目录按专项 brief 的首选路径新建为独立模块目录，避免在 M0 阶段改动现有 `NexusCore` 包与 `project.yml`。
- M0 仅建立目录；后续阶段确定模块边界后，再把本模块作为本地 SwiftPM 依赖接入 `ios/project.yml` / 构建流水线。

## 约束

- 模块代码不得内置任何 token/密钥；敏感配置只经 Keychain/运行时注入。
- 版本号与构建号以实际发布链为准，不照抄历史文档。
