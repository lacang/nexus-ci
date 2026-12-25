# 第二轮审计 · 首次引导与 DSH 配对走查记录（R2-F-34）

- 日期：2026-12-25；`deviceVerified=false`（以下为单测/静态走查 + 待真机项）。
- 目标：首次到设备在线 ≤3 步；DSH 配对 ≤3 页；保留跳过/失败路径。

## 1. 改动

- `OnboardingView`（`ios/NexusCore/Sources/NexusCore/AppGuideView.swift`）新增「快捷开始」区：`连接 Hermes`（关闭欢迎页 → 切对话 Tab → 打开 `HermesConnectionSheet`）、`配对 DSH`（关闭欢迎页 → 切 DSH Tab → 打开 `DSHAddInstanceView`）。原有「开始使用」「跳过」保留。
- `DSHInstanceStore.addPresented` + `DSHHubView` 绑定，使引导页/其他入口可直接打开添加实例页（无实例时也走同一 sheet）。
- 首次路径收敛：
  - Hermes：欢迎页 1 步 →（快捷动作）连接 sheet 填地址/令牌 → 对话在线，共 ≤3 步；失败留在 sheet 可重试/取消。
  - DSH：欢迎页 → 配对 DSH（添加实例页）→ 扫码/粘贴/手动（内嵌 sheet 或同页）→ 保存后进入控制台，共 2–3 页；保存失败在表单用 `ErrorBanner` 显示并滚动/聚焦到错误字段；可取消返回。
  - 跳过：欢迎页「跳过」置 `nexus.onboarding.seen.v1`，之后从设置/DSH Tab/对话 Tab 仍可完成连接与配对（失败/取消路径不阻断主流程）。

## 2. 走查清单（真机待执行）

| 步骤 | 期望 | 状态 |
|---|---|---|
| 清除 `nexus.onboarding.seen.v1` 后登录 | 出现欢迎页，含「连接 Hermes」「配对 DSH」「开始使用」「跳过」 | ☐ 待真机 |
| 点「连接 Hermes」 | 欢迎页收起，切到对话 Tab，弹出 Hermes 连接设置 | ☐ 待真机 |
| 点「配对 DSH」 | 欢迎页收起，切到 DSH Tab，弹出添加实例页（默认扫码） | ☐ 待真机 |
| DSH 扫码 → 保存成功 | 直接进入 DSH 控制台 | ☐ 待真机 |
| DSH 保存失败（无效链接/不可达地址） | 顶部/字段旁 `ErrorBanner` 可见，自动滚动并聚焦错误字段；可修改重试 | ☐ 待真机 |
| 欢迎页「跳过」 | 关闭欢迎页；设置中仍可连接 Hermes/管理 DSH 实例 | ☐ 待真机 |
| 取消连接/配对 | 返回主界面，不残留半开 sheet；再次进入可继续 | ☐ 待真机 |
| 失败路径（无网络/令牌错误） | 人话提示 + 重试/取消，不崩溃 | ☐ 待真机 |

## 3. 代码/单测证据

- `swiftc -parse` 通过（`AppGuideView.swift`、`RootView.swift`、`DSHHubView.swift`、`DSHInstanceStore.swift`、`DSHConsoleView.swift`）。
- `CoreL10n` 新增 keys（3）：`快捷开始`、`连接 Hermes`、`配对 DSH`；检查器 1759/1759、hardcoded 0。
- 真机走查项：引导 sheet 关闭后再弹连接/配对 sheet 的时序（0.35s 延迟），以及 XXL/XXXL 字号下按钮不截断。
