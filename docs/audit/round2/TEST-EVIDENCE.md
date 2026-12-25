> 注：本文件为 Fix-C 阶段记录；合并 Fix-A/B/C 后的最终测试结果见文末 §5 与 `FIX-REPORT-R2.md`。

# 第二轮审计 · 测试与真机证据链（R2-F-37）

- 日期：2026-12-25
- 分支：`fix/round2-c-visual`（基于 `6814539`）；**`deviceVerified` 保持 `false`**，以下真机项均为待执行门禁，不得当作已通过。
- 静态/本机证据：`swift test`、`tools/tests`、`check_localization.py`、`check_secrets.py`、fixtures 44、`swiftc -parse`、`swift package dump-package` 结果见 `FIX-REPORT.md` 与提交记录。

## 1. 真机用例（4 条主用例 + 安全/隐私）

| 编号 | 用例 | 步骤 | 通过标准 | 证据要求 | 状态 |
|---|---|---|---|---|---|
| D-01 | 全双工通话 / 打断 / AEC | 1) 进入 Hermes 会话，开始通话；2) 外放音量 80% 连续 10 轮对话；3) 播放 TTS 时人声打断；4) 来电/锁屏/切后台/拔耳机/网络切换各 1 次 | 同时说听可用；外放 10 轮 0 自触发；人声打断 ≤300ms 停播并开新轮；5 场景不闪退且恢复或给出人话提示；`GET /api/voice/aec` 为 `server_side_aec=false/verified_acoustic_aec=false` | 录屏（含音频）+ 时间戳日志；设备/系统/构建号 | ☐ 待真机（Fix-A 代码交付后） |
| D-02 | TTS 首包起播 | 在局域网对 >500 字回复触发语音播放；另测手动朗读/停止/切换会话 | 首句合成完成即起播（不等全文）；目标局域网首句起播 <500ms 实测并记录（未达标如实记）；停止后 0 残留播放 | 录屏 + 首句请求/起播时间戳；网络环境说明 | ☐ 待真机（Fix-A 代码交付后） |
| D-03 | DSH 低内存 / 进程杀 | 1) SE 级设备打开 3 个 DSH 实例来回切换各 3 轮；2) 模拟内存告警/后台压力；3) 强杀 WebContent 进程；4) 断网/黑洞 15s | 3 轮内存差 <10%；内存告警后 warm ≤1；进程被杀 3s 内自动恢复或 1 次失败后明确一键重试；黑洞 15s 内出现可操作错误+重试 | Instruments/设备日志 + 屏幕录制 | ☐ 待真机（Fix-B R2-F-17/18） |
| D-04 | 深链三 scheme（冷/热启动） | 冷/热分别打开 `nexus://...`、`nexus-hermes://...`、`nexus://dsh/pair|open`、`nexus://chat?agent=dsh` 及通知点击 | 落点与路由表一致；无重复处理/双 sheet；DSH 需要时落到具体实例/会话；无凭据泄露到日志 | 录屏 + 日志（脱敏） | ☐ 待真机（Fix-B R2-F-24/29） |
| D-05 | 首次引导 ≤3 步 | 新装/清除 onboarding 标记：欢迎页 →「配对 DSH」→ 扫码/粘贴 → 控制台；以及「连接 Hermes」→ 令牌 → 会话；另测跳过/失败/取消 | 首次到设备在线 ≤3 步；DSH 配对 ≤3 页；跳过后用设置仍可完成；失败/取消路径可达且有人话提示 | 录屏 + 走查记录（见 `GUIDE-WALKTHROUGH.md`） | ☐ 待真机（走查脚本已交付） |

## 2. Fake 流测试说明（可在本环境复现）

- 语音全双工/流式 TTS 的 fake harness 由 Fix-A 在本轮新增：`ios/Modules/NexusHermesKit/Tests/NexusHermesKitUITests/` 下（状态机、VAD/barge-in、TTS 分句流水/取消/缓存、interruption/route 等），以及 `HermesKit/Voice/VoiceServiceTests.swift`、`P4ClarifyTests.swift`。/api/audio 替身与 fake Hermes events 不依赖真机、麦克风或网络。
- 本轮 Fix-C 自测命令（2026-12-25，Linux Swift 6.1.2）：
  - `source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`
  - `python3 tools/check_localization.py`（exit 0；1759/1759；hardcoded 0；warnings 0）
  - `python3 -m unittest discover -s tools/tests -p 'test_*.py'`（38 tests OK，含 R2-F-36 反例）
  - `python3 tools/check_secrets.py --root . --json`（errors 0 / warnings 0）
  - `bash tests/hermes-compatibility/run_selftest.sh`（44 tests）
  - `swiftc -parse` 改动 Swift；`swift package dump-package` 两包（NexusCore / NexusHermesKit）正常。
- 说明：以上均为静态/单测/fake 证据，不等同于 D-01..D-05 的真机运行态通过。

## 3. CI 构建日志证据链

- `.github/workflows/ios-unsigned-ipa.yml`：`xcodebuild ... build | tee build.log | tail -60` 仅截断控制台输出，`ios/build.log` 本就是完整日志；本轮把 `ios/build.log` 加入主 artifact，并新增 `if: always()` 的 `nexus-<ver>-build-log` artifact（构建失败也保留完整日志）。
- nexus-ci 镜像与主仓 workflow 的差异（若镜像未同步本轮 workflow）：需在 nexus-ci 侧同步 workflow 或从 artifact 取 `build.log`；本轮已记录该外部同步项，run 51729808772 历史日志缺口仍需 nexus-ci 侧回补。
- 历史构建：0.8.1(15) run `51729808772` success（IPA 8,823,447 B，SHA-256 `97c6cd1c3a715ac9b499280a8519cade7ffe045f95e1b241660e44a7feed2ece`），`deviceVerified=false`；Fix-C 分支需重新构建后更新 artifact/verification。

## 4. 截图矩阵

见 `docs/audit/round2/SCREENSHOT-MATRIX.md`（浅/深 × 竖/横 × 键盘 × 滚动 × App Switcher × 大字号）。`deviceVerified` 只有全部真机项完成后才可置 true。

## 5. 集成后复验（0.8.2(16)，各 Fix-A/B/C 合并完成后）

- 日期：2026-12-25；基线：合并 Fix-A `56e9c4e` + Fix-B `969085b` + Fix-C `700d8d7` 后的 `feat/nexus-hermes-dsh-merge`。
- 本机结果（Linux Swift 6.1.2）：
  - `swift test`（NexusHermesKit）：**189 tests / 7 skipped / 0 failures**（Fix-A 新增 10 项 VoiceCallLogicTests）。
  - `python3 -m unittest discover -s tools/tests -p 'test_*.py'`：**38 tests OK**。
  - `python3 tools/check_localization.py`：**exit 0；1818/1818（UI 925 + Core 893）；missing 0；hardcoded 0；warnings 0**。
  - `python3 tools/check_secrets.py --root . --json`：**errors 0 / warnings 0**。
  - `bash tests/hermes-compatibility/run_selftest.sh`：**44 tests, ALL SELFTESTS PASSED**。
  - DSH 纯逻辑 harness：**35/35 passed**。
  - `swiftc -parse`：54 个改动/新增 Swift 全部通过；`swift package dump-package` 两包 exit 0；`project.yml` YAML 与两个 `xcstrings` JSON 合法。
- 仍未运行：`NexusSelfTest`（需 macOS/Xcode）、nexus-ci 0.8.2(16) 新构建、真机/模拟器；`deviceVerified=false`。逐条状态见 `FIX-REPORT-R2.md`。
