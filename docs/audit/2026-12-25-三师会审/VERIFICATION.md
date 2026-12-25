# 三师会审复验汇总（0.8.1）

- 复验对象：`feat/nexus-hermes-dsh-merge` @ `d9a5469`（0.8.1(14)）；三份独立复验报告归档于同目录：
  - `verify-jobs.md`（乔布斯·视觉/毛玻璃）
  - `verify-musk.md`（马斯克·逻辑/按钮；原任务 429 后由乔布斯复验 worker 代查）
  - `verify-altman.md`（奥特曼·易用性/融合）
- 复验方式：只读静态 + 已有构建/单测证据；无真机/模拟器/截图。

## 1. 复验统计

| 报告 | 已验证（静态） | 部分修复 | 未修 | 运行态待真机（独立项） |
|---|---|---|---|---|
| 乔布斯（J-01..J-13） | 5 | 4（J-06/09/10/13） | 0 | 4（J-03/05/08/11） |
| 马斯克（M-01..M-23） | 11 | 8（M-09/12/13/14/15/19/21/22） | 4（M-16/17/18/20） | 0（已验证项仍需真机） |
| 奥特曼（A01..A20 + 新发现） | 11 | 8（A04/08/09/10/14/15/16/19） | 1（A13） | 20（全部待真机） |

- **复验新发现**：P1 V-NEW-01（16 处/10 个 Hermes L10n key 缺失，检查器假绿）、P1 V-NEW-02/A13（DevicesView 无 DSH 分区/错误 banner）；P2 V-NEW-03（DSH 配对步骤 catalog `\\n`）、V-NEW-04（DSH 会话深链，未在本轮修复范围）、V-NEW-05（发布文档滞后）。
- **既有构建证据（0.8.1(14)）**：nexus-ci run `51724019299` success；IPA 8,801,789 bytes，SHA-256 `f8584fb9a6e141f1c0e84bd0e29532ce656749fe0610cd53690c6699c840d38c`；NexusSelfTest 192/192；Swift tests 179/7 skipped。

## 2. 0.8.1(15) 回归修复状态

- V-NEW-01：已修待构建/复验（Hermes 10 keys 补齐；检查器 module-aware key 校验 + 25 tests）。
- V-NEW-02/A13：已修待构建/真机（DevicesView DSH 分区/待配对已配对/错误 banner+重试，iOS guard 保 macOS 预构建）。
- V-NEW-03：已修（DSH 步骤 key/value 真实换行）。
- V-NEW-05：已修（本汇总 + DELIVERY + 发布说明/FIX-REPORT/合并报告更新；verify 报告归档）。
- 低风险 P2：M-16/17/18/20 已修待复验；其余 P2 见 FIX-REPORT §二/§三。

## 3. 真机待验清单（合并三份）

1. 浅/深色 + 横屏 + SE/Pro Max：5 Tab 首屏、导航栏/列表/卡片、DSH Hub/控制台、空态/错误态、键盘/滚动穿栏、App Switcher 隐私遮罩、回到底部按钮、通知横幅。
2. 交互：首次引导可跳过/持久化、离线启动重试、清除本机连接（清三块）、Hermes 连接/能力页 CTA、DSH 配对 POST/多实例/插件桥/文件保存、通知/本地通知/Live Activity、语音/TTS、深链冷/热启动。
3. 逻辑回归重点：HermesServersView 同视图多 alert（断开/清除/删除确认是否都弹出）；HermesSettingsView 与 HermesWorkspaceView 双 connection sheet；clarify 取消 live 行为；编辑重发弱网；send 失败保留附件；上传刷新；DSH 添加校验与错误展示。
