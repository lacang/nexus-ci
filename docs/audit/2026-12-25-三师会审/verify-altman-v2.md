# 三师复验 · 奥特曼回归复核（0.8.1 build 15）

- 对象：`lacang/nexus` `feat/nexus-hermes-dsh-merge` @ **`5917534bb85276ea8be6757c4298bc217f98e1cd`**（0.8.1(15)）；工作副本 `/opt/data/worktrees/nexus-hermes-dsh-merge`，fetch 后 HEAD 一致、`git status --short` 为空；只读复验，未改代码/未提交/未推送。
- 对照：上一轮 `verify-altman.md`、`MASTER-ISSUE-TABLE.md`、`FIX-REPORT.md`、`RELEASE-NOTES-0.8.1.md`、`VERIFICATION.md`、`DELIVERY.md`。
- 构建证据：**0.8.1(14)** nexus-ci run `51724019299` success，IPA `8,801,789` bytes，SHA-256 `f8584fb9a6e141f1c0e84bd0e29532ce656749fe0610cd53690c6699c840d38c`（`/opt/data/nexus-release-candidates/0.8.1-hermes-dsh/verification.json`）；**0.8.1(15) 尚无 IPA/CI 结果**（DELIVERY/RELEASE-NOTES 均写待构建），本次只能静态/本地检查，不能声称 15 已构建或真机通过。

## 0. 结论（3 句）

1. **V-NEW-01、V-NEW-02/A13、V-NEW-03 均已真实落到代码**：Hermes UI 558 处 `L10n` 引用 + Core 1278 处 `CoreL10n` 引用缺失 0；catalog 908+848=1756；检查器已覆盖 `L10n.string/format` 并按模块匹配；`DevicesView` 已有 DSH 实例分区/状态/打开/空态/错误 banner+重试；DSH 配对步骤 key 已改真实换行。
2. **V-NEW-05 仅部分完成**：RELEASE-NOTES/FIX-REPORT §7/NEXUS-MERGE-REPORT §7/DELIVERY/VERIFICATION 已更新，但仍有旧口径残留（Release notes 仍写 project.yml 0.8.1(14) 和“未编译”；FIX-REPORT/合并报告仍写 checker tests 23、0.8.1(14)/未编译）；DELIVERY 的 15 产物为占位。
3. **G1 仍不通过**：A13 修复让设备页能看到 DSH 实例，但首次启动仍为登录+引导+资源+设备分段约 **5 步**，DSH 配对仍 **6+ 步**；G2/G3/G4 静态通过，G5 通过（默认 Gateway 仍需手改）。未发现 build 15 新功能回归；**0.8.1(15) 未构建，现有 IPA 是 14，不含上述修复，不能拿 14 当 15 发布**。

## 1. V-NEW-01/02/03/05 逐项判定

| 项 | 判定 | 证据 | 说明/遗留 |
|---|---|---|---|
| **V-NEW-01** Hermes UI 缺失 10 key/16 引用 | **已验证（静态）** | 全量扫描 `L10n.string/format`：**558 处引用，missing 0**；`CoreL10n`：**1278 处，missing 0**；catalog **UI 908 / Core 848 / 总 1756**；新增 10 key 均有合理 zh-Hans 值（`servers.tokenHelpSteps`=如何获取…、`servers.connectAction`=去连接、`chat.retry.continuePrompt`=请继续上次未完成的回复。、`chat.editResend.*` 提示等）；`tools/check_localization.py` `localized` 模式已含 `L10n.string/format`（`:50`），按文件模块选 Hermes/Core catalog（`:635-650`）；`tools/tests` 35 tests OK（含 localization 25） | 0.8.1(14) IPA 内 UI catalog 仍是 896 keys、仍缺这些 key；**必须构建 15 并重验 IPA**。检查器 `candidates` 仍保留 raw literal，未来若 catalog key 写成字面转义可能误匹配（当前 DSH key 已修正；建议 helper 仅用 decoded 候选）。 |
| **V-NEW-02 / A13** DevicesView 无 DSH 分区/错误 UI | **已验证（静态）** | `DevicesView.swift:29-33` 顶部 `devicesError` `ErrorBanner`+重试；`:34-78` `#if os(iOS)` DSH 工作台实例分区：空态按钮跳 DSH Tab（`:36-41`）、实例列表名称/状态点/状态文案/待配对-已配对（`:43-73`）、点击 setActive+consolePresented（`:44-46`）、footer（`:75-77`）；`#if os(iOS)` 同时守卫 `dshStore` 属性（`:21-23`）；`AppModel.swift:433-443` 写/清 `devicesError` | `swiftc -parse` 改动文件通过；macOS 预构建未见未守卫 DSH 符号；**15 尚未 macOS 构建**，需构建确认；DSH 实例状态在控制台未打开前为“未连接”属现状。 |
| **V-NEW-03** DSH 配对步骤 catalog 字面 `\n` | **已验证（静态）** | `DSHConsoleView.swift:259` 源码 `\n`；Core catalog 对应 key/value 字符实测为 `[10,50,46,32]`（真实换行），与运行时 key 一致；全量 `CoreL10n` missing 0 | 当前中文/未来 en 均能命中；检查器 raw candidate 风险见 V-NEW-01 备注。 |
| **V-NEW-05** 文档仍写未编译 | **部分** | 已更新：`RELEASE-NOTES-0.8.1.md:1-7`（Build 15、14 已构建/15 待构建）、`:68-72`（1756/1756、25 tests、14 构建证据）；`FIX-REPORT.md:96-103` §7；`NEXUS-MERGE-REPORT.md:126`；新增 `DELIVERY.md`、`VERIFICATION.md`；`verify-*` 归档 | 残留旧口径：`RELEASE-NOTES-0.8.1.md:55` 仍写 project.yml 0.8.1(14)；`:60` 仍写“未编译/未截图”；`FIX-REPORT.md:68,70` 仍写 checker tests 23/构建阻塞；`NEXUS-MERGE-REPORT.md:117-118` 仍写 checker tests 23/0.8.1(14)/未编译；`DELIVERY.md:18-22` 的 15 IPA/大小/SHA/自测为 `<待填>`（符合“待构建 worker 回填”，但未完成）。 |

## 2. 检查器/本地验证真实输出

- `python3 tools/check_localization.py --format text` → **OK (exit 0)**：`coverage 1756/1756 (100%)`；`hardcoded 0`；`localized_literals=1837`；UI `908/908`、Core `848/848`；warnings 36（技术/品牌名等，非 error）。
- `python3 -m unittest discover -s tools/tests -p 'test_*.py'` → **35 tests OK**（localization 25 + secrets 10）；新增模块 key 测试覆盖“Hermes 文件使用 Core key 失败 / Core 使用 Core key 通过”。
- `swiftc -parse`（DevicesView/HermesComposerView/HermesDiagnosticsView/SharedViews）→ exit 0。
- 说明：`check_localization` 现在能抓到之前 16 处缺失；但 0.8.1(14) IPA 里旧 catalog 仍缺，需构建 15 后验证新 IPA 的 UI catalog 908 keys。

## 3. M-16/17/18/20 抽查

| 项 | 判定 | 证据 | 说明 |
|---|---|---|---|
| **M-16** 工具“重试”发新消息 | **部分（真实改进）** | `HermesMessageViews.swift:387` 按钮改“再次发送”；`:431-435` 展开时显示 `tool.retry.hint`（“将发送一条新消息请求重试，不会重复执行原工具调用。”）；`tool.retry`/`hint` catalog 有值 | 仍不是确定性工具重试，且 hint 只在展开详情内，用户可未展开直接点；未加确认。属可接受的 P2 降级，但非完全修复。 |
| **M-17** 重定向无确认/禁用无原因 | **部分** | `HermesComposerView.swift:102-105` 改为 `showRedirectConfirm=true`；`:182-190` 新增确认 alert（`chat.redirect.confirm/Message` 有值） | 确认已加；`:113` 空草稿/未连接仍 `.disabled`，无可见原因/hint 未补。 |
| **M-18** 诊断重连无 loading/文字 | **部分** | `HermesDiagnosticsView.swift:48-76` 新增 `busy`、ProgressView、disabled、防连点；refresh/reconnect 都走 busy | 仍为 icon-only（`arrow.clockwise`/`wifi`，仅 accessibilityLabel），无可见文字/最近结果；原问题“图标语义模糊”未完全解决。 |
| **M-20** 空路径前往无反应 | **已验证（静态）** | `SharedViews.swift:450-457` `onSubmit` 空路径 guard；`前往` 在 `trimmedPathInput.isEmpty` 时 disabled；`请输入路径` help（Core catalog 有值） | 无回归；真机确认 help 不遮挡。 |

## 4. G1–G5 新判定（静态）

| 任务 | 新步数/路径 | 判定 | 证据 |
|---|---|---|---|
| **G1** 首次启动→连接/配对→看到设备在线（≤3 步） | 登录（输入+登录 2）→ 首次引导“开始使用”（1）→ 资源 Tab（1）→ 设备分段（1）→ 设备页；A13 后设备页顶部可看到 DSH 实例分区（已配对实例），但首次启动仍 **5 步**；DSH 配对：登录+引导+DSH Tab+添加/扫码/保存 = **6+ 步**。 | **不通过**（A13 改善可见性，但首次 ≤3 仍不满足；DSH 配对 6+） | `RootView.swift:14-23,28-39,63-80`；`AppGuideView.swift:69-161`；`DevicesView.swift:29-78`；`DSHHubView.swift:58-60,96-104` |
| **G2** 首页→Hermes 对话发消息收回复（≤2 步进会话） | 简报底部「进入 Hermes 对话」1 步进 Hermes；对话 Tab 默认 Hermes 0 步；发送另需输入+点发送 2 步（从简报全流程 3 步）。 | **通过（静态，进会话≤2 步）**；全流程 3 步 | `DotView.swift:192-215`；`ChatView.swift:22-40`；`AppModel.swift:167-172` |
| **G3** DSH 发起会话/查看任务并回来 | DSH Tab → 本机 DSH/Mac 工作台（1）→ 新建/点任务（2-3）→ 返回 DSH Hub（4）；不再跳对话 Tab；远程桌面 2 步+配对。 | **通过（静态；原生 4 步）**；远程 WebView 待真机 | `DSHHubView.swift:24-60`；`DSHViews.swift:34-51,642-667`；`DSHConsoleView.swift:43-110` |
| **G4** 首页→设置改偏好并持久化 | 简报齿轮（1）→ 设置；Face ID（2）持久化；DSH 实例/配对、通知、帮助均在；**无主题**。 | **通过（静态；主题缺口）** | `RootView.swift:254-259`；`SettingsView.swift:65-70,92-123`；`AppModel.swift:668-672` |
| **G5** 断网/未登录/未配对：清楚状态+下一步 | 离线有 cookie → `OfflineBootView`+重试；未登录 → 登录页；DSH 未配对 → 人话 3 步空态+添加；Hermes 未连接/能力页 → “去连接”CTA（key 已补）+ token 获取步骤（key 已补）。 | **通过（静态）**；默认 Gateway 仍 Nexus URL，需用户手改（A04 残留） | `AppModel.swift:213-244`；`RootView.swift:14-18`；`AppGuideView.swift:34-67`；`DSHConsoleView.swift:243-279`；`HermesConnectionSheet.swift:53-58,129-133`；`HermesAutomationsView.swift:16-23` |

## 5. 剩余 P1/P2 与新回归

**剩余 P1（均为上一轮已知/部分修复，不是 build 15 新引入）**
- **A04 / N-27**：默认 Gateway 仍传 Nexus 服务 URL（`ChatView.swift:32` → `HermesConnectionSheet.swift:130`）；token 指引已补但无 OAuth/PKCE（部分修复）。
- **N-29**：编辑重发仍非服务端原子事务（失败尽力重发，不能保证完整分支恢复）。
- **N-09**：DSH 仍 1280px 桌面布局，仅加横屏提示/缩放；未接移动响应式。

**剩余 P2 / 残留**
- **V-NEW-04（仍开放）**：DSH 会话深链/通知目标只切 DSH Tab，不恢复具体会话（`AppModel+Chat.swift:14-21`、`AppModel.swift:537-553`）。
- **V-NEW-05**：文档旧口径残留（见 §1）。
- **A08**：DSH Hub 副标题/添加页仍有“内嵌桌面前端控制台/WebKit/Keychain”等；**A10** 无主题设置；**A14** Hermes 自定义 header/DSH 控制台自定义顶栏仍在；**A15** DSHWebSession/DSHPairing/DSHPreflight/DSHBridgeSupport 内部错误未入 catalog；**A16** API 仍透传 detail/error、DSH 错误仍含 HTTP 码；**A19** Hermes 深链仍为 sheet；**A05** `clearAllStoredCredentials` 仍 `try?`；**A11** bootstrap 对所有错误（含 5xx）都走 offline 文案；**A12** 切 Tab/引擎共享但重启不持久化草稿。
- **M-16/17/18**：如上，分别仍缺确认/禁用原因/可见文字；**M-20** 已修。
- **V-NEW-01 备注**：检查器 raw literal 候选仍可能掩盖未来转义 key 错误；建议对 `L10n/CoreL10n` 仅用 decoded key 匹配并补测试。

**新回归**：本轮抽查未发现 build 15 代码新回归；但 **0.8.1(15) 未构建**，现有 IPA 仍为 0.8.1(14)（含旧缺失 key），不可将 14 当作 15 发布；V-NEW-05 文档残留属未闭环。

## 6. 证据与限制

- 工作树 `5917534bb85276ea8be6757c4298bc217f98e1cd`，`git status --short` 空；只读。
- 本地命令：`python3 tools/check_localization.py` exit 0（1756/1756、hardcoded 0、localized_literals 1837）；`python3 -m unittest discover -s tools/tests -p 'test_*.py'` 35 OK；`swiftc -parse` 4 个改动文件通过。
- 未执行：0.8.1(15) 构建/IPA 校验、真机/模拟器/截图、macOS 预构建实跑、DSH 配对 POST/WebView 1280/键盘/横屏/后台。
- 未改代码/未提交/未推送/未输出凭据；报告仅写入 `/opt/data/nexus-audit-reports/verify-altman-v2.md`。
