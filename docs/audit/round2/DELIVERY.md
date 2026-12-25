# 0.8.2 (build 16) 交付说明（DELIVERY）

- 分支：`feat/nexus-hermes-dsh-merge`；基线 `6814539`/0.8.1(15)；Fix-A `56e9c4e` → Fix-B `969085b`（merge `836bfe3`）→ Fix-C `700d8d7`（merge `69f55e6`）→ 集成 `5f76aac`/`68a2c6e` → 编译修复 `2388532`/`0b635aa`/`372c157`。
- 当前版本：**0.8.2 (16)**；最低系统 **iOS 17.0**；`NexusHermesWidgets` 扩展 iOS 16.2+；新增 `UIBackgroundModes=[audio]`。
- 状态：**候选已构建并通过独立复核（代码+单测+构建口径）；尚未真机验收（`deviceVerified=false`）、非稳定版**；已发布 GitHub Pre-release **`hermeskit-0.8.2-rc`**（prerelease=true、非 latest；https://github.com/lacang/nexus/releases/tag/hermeskit-0.8.2-rc ）；未改 `releases/*` 稳定源、未推 `master`、未 force、未触碰生产/3095。旧 0.8.1 build15 目录保留未动。
- 代码提交：**`372c157d14f41a46c73d47173fdabda51bd663de`**（0.8.2(16)，IPA 构建来源）；本交付文档所在 docs-only commit 仅文档差异，不重编 IPA；`master` 仍 `12fa483`。

## 1. 构建证据

- CI：`lacang/nexus-ci` **run `51747880760`**（run #12，attempt 1，**success**；created 2026-12-25T07:31:08Z，updated 07:48:31Z；Xcode 16.4 / iOS 18.5 SDK；XcodeGen 2.49.1；`BUILD_SECONDS=390`；guard/build/validate/upload 全成功）。
- 运行 URL：https://github.com/lacang/nexus-ci/actions/runs/51747880760
- 镜像：nexus-ci 分支 `mirror/0.8.2-372c157` @ **`a92e61262d2c03e069b47a75270556ec3d53547f`**（父 `7baf1ca` nexus-ci main；树 = 源 `372c157` 应用代码/文档，仅 `.github/workflows/ios-unsigned-ipa.yml` 保留 nexus-ci main `7baf1ca` 完整日志版；源 workflow 的 0.8.2 默认值/构建号校验/build.log artifact 上传因 token 无 workflow scope 未入镜像，构建号已人工校验 0.8.2/16；完整构建日志见 job log 与 `/opt/data/merge-recon/nexus-ci-run-51747880760.log`）。
- Artifact：`nexus-0.8.2-unsigned-ipa`（id `17834053303`，zip `9,203,175` bytes，SHA-256 `dc9ed91b9fa6685b8a69807f8d1caee2ed16876b68cca0c121238290c11e3b17`）。
- IPA：`/opt/data/nexus-release-candidates/0.8.2-hermes-dsh/Nexus-0.8.2-unsigned.ipa`，**9,301,195 bytes**，SHA-256 **`56bd024bd25550ade336c36a8795b6b1b9b1e55296760ccc6de653521bf9094b`**（与包内 `Nexus-0.8.2.sha256` / `SHA256SUMS` / Release asset digest 一致；unzip 校验通过）。
- Info.plist：`CFBundleIdentifier=com.tianshu.nexus`、`CFBundleShortVersionString=0.8.2`、`CFBundleVersion=16`、`MinimumOSVersion=17.0`、`CFBundleDevelopmentRegion=zh-Hans`、`NSSupportsLiveActivities=true`、**`UIBackgroundModes=[audio]`**；URL schemes `nexus` + `nexus-hermes`；方向 Portrait + LandscapeLeft + LandscapeRight；权限文案 Face ID/相机（含 DSH 扫码/拍摄）/相册/相册新增/麦克风/本地网络齐全；arm64。
- Widget：`PlugIns/NexusHermesWidgets.appex/` 存在且含二进制；`com.tianshu.nexus.hermeswidgets`、版本 **0.8.2(16)**、`MinimumOSVersion=16.2`、`com.apple.widgetkit-extension`。
- 本地化资源（IPA 实测）：`NexusCore_NexusCore.bundle/zh-Hans.lproj/Localizable.strings` **893 keys**；`NexusHermesKit_NexusHermesKitUI.bundle/...` **925 keys**（Widget appex 内副本 925；唯一 key 合计 **1818**）；UI catalog 含 15 个 `voice.call.*` key，`voice.call.aec` 为诚实披露文案。
- toolchain.txt：`NexusSelfTest: 287/287 checks passed, failures=0`、`NEXUS_SELFTEST_EXIT=0`；`SWIFT_TEST_TOTAL=Executed 189 tests, with 7 tests skipped and 0 failures (0 unexpected) in 4.012 (4.032) seconds`、`NEXUSHERMESKIT_TEST_EXIT=0`；25 个 Test Suite 结论 passed。
- 本机静态/逻辑验证（构建前/复核）：`NexusHermesKit` 189 tests/7 skipped；`tools/tests` 38；本地化 1818/1818（UI 925 + Core 893）、hardcoded 0/warnings 0；secrets 0/0；fixtures 44；DSH harness 35/35；`swiftc -parse` 54 个改动 Swift 通过；`swift package dump-package` 两包 exit 0。
- 构建/修复链：`51742639774` 暴露 `VoiceCallController.swift:412 scheduleFile` 签名错误（`2388532` 修）；`51743251505` 排队中按指示取消改用 `0b635aa`；`51744713394` attempt 1 runner 容量取消、attempt 2 暴露 `DSHWebSession.swift:1158 .reconnecting` 与 `DSHViews.swift:98 chatError`（`372c157` 修）；最终 `51747880760` success。失败证据：`/opt/data/merge-recon/build-0.8.2-errors-51742639774.log`、`build-0.8.2-errors-51744713394.log`。

## 2. 独立复核结论

- 报告：`docs/audit/round2/VERIFY-R2.md`（v1 基线 `68a2c6e` 判 5 通过/1 不通过/1 部分；v2 基线 `372c157` 判 **7 通过 / 0 不通过 / 0 部分**，口径为代码+单测/自测+构建）。
- 通过项：**R2-F-01** 全双工通话（VoiceCall 控制器/UI/状态机/VAD/barge-in/计时/挂断/记录/同会话发送；`VoiceCallController.swift` 已编入 Release-iphoneos、`BUILD SUCCEEDED`、NexusSelfTest 287/287）；**R2-F-02** TTS 分句/缓存/lease/delegate/自动朗读；**R2-F-03** AEC/VAD/barge-in/静音/诚实文案；**R2-F-04** AudioSession 生命周期/后台/重连/plist audio；**R2-F-05** 同 session/记录/计时/挂断清理；**R2-F-17** DSH 内存/12s 超时/预热/进程杀自动恢复；**R2-F-20** Dot 旧 Hermes API 门控 + `allowsLegacyRequest` 断言（非 legacy 启动不再请求旧 sessions/messages API）。
- 边界：**真机 0 项**；独立复核未逐项覆盖 P2；不得把 287/287、189/7 或 Linux 测试当作设备运行态通过，也不得称“已全双工”。

## 3. 真机门禁（D-01..D-05，全部待验，`deviceVerified=false`）

| 门禁 | 验收内容 | 状态 |
|---|---|---|
| **D-01** | 全双工通话：同时说听、AEC 外放 80% 音量 10 轮 0 自触发、≤300ms 人声打断（barge-in）、挂断释放引擎/清理、转写进入同一 Hermes 会话、重启后通话记录可查 | 待真机 |
| **D-02** | TTS 首句起播 <500ms（局域网 >500 字回复）、停止/打断后 0 残留播放、自动/手动朗读切换、缓存复用、非 mpeg 格式兼容 | 待真机 |
| **D-03** | 音频生命周期：来电/闹钟中断恢复、锁屏/后台持续（`UIBackgroundModes=audio`）、拔耳机/蓝牙/扬声器路由、网络切换重连+一次重试、麦克风拒绝→设置→返回重试 | 待真机 |
| **D-04** | DSH：SE 3 实例切换 3 轮内存差 <10%、内存告警后 warm ≤1、进程被杀 3s 内自动恢复/明确重试、断网/黑洞 15s 内错误+重试、空白 DOM/登录页/未配对判定、深链三 scheme 冷/热落到会话/任务 | 待真机 |
| **D-05** | 视觉/引导：浅/深色 × 竖/横 × 键盘 × 滚动 × App Switcher × 大字号截图矩阵（`SCREENSHOT-MATRIX.md` S-01..S-10）、首次引导/快捷连接 Hermes/配对 DSH 2–3 页（`GUIDE-WALKTHROUGH.md`）、DSH 顶栏/错误态/对比度 | 待真机 |

- 截图矩阵：`docs/audit/round2/SCREENSHOT-MATRIX.md`；测试证据：`docs/audit/round2/TEST-EVIDENCE.md`；对比度：`CONTRAST.md`；本地化警告：`LOCALIZATION-WARNINGS.md`。
- 麦克风拒绝→设置→返回路径：`HermesAudioSupport.swift`/`HermesComposerView.swift` 已实现“去设置”按钮，需真机验证授权后恢复通话/朗读。

## 4. 遗留 P2 与结构性后续

- **P2 部分/后续**：R2-F-15（截图矩阵待真机）、R2-F-27（三状态源未做 `SessionRepository`，后续）、R2-F-28（Feed/路由/去重已落地；全局/Hermes 双铃铛 UI 未完全合并，部分）、R2-F-31（三套传输栈未合并，后续；F-10/F-30 已交付）、R2-F-32（新增架构/token/删除 shim；大文件仍待拆，部分）、R2-F-33（默认 Gateway 派生完成；OAuth/PKCE 未做，部分）、R2-F-37（构建已通过；真机/截图待验，部分）。
- **非阻塞 P2 残留**（VERIFY-R2 v2 §回归与新发现 3）：`VoiceCallController.swift:182` `#available(iOS 17` 死分支；`setVoiceProcessingEnabled(true)` 用 `try?` 吞错且 `aecMode` 固定 `ios.voice_processing`（失败无降级提示）；`VoiceCallController.fail()` 不写 `VoiceCallRecord`、不 `coordinator.deactivate()`；`HermesLegacyGating.allowsLegacyRequest` 仅被 NexusSelfTest 消费、未接入 `APIClient` 纵深防御；`DSHConsoleView.swift:80` `onChange(of:perform:)` iOS 17 弃用警告。
- **沿用/未做**：无 OAuth/PKCE（Hermes 仍手填令牌；默认 Gateway 已派生）；编辑重发仍非服务端原子；`voice_rt`/`voice-live` 仍 experimental、后端未注入、非实时 WS；`prototype/server.py` 未改；无 APNs/远程 Live Activity/Share Extension/Device Access/Notification Service Extension；远程 Live Activity 等沿用 0.8.1 限制；`DSHWebSession`/`AppModel` 大文件拆分继续。
- **发布边界**：候选 Pre-release 非稳定版；真机 D-01..D-05 与截图矩阵完成前不得称“已验证/已全双工”、不得晋升稳定或写稳定源/生产/3095。

## 5. 候选归档、发布与回滚

- 候选目录：`/opt/data/nexus-release-candidates/0.8.2-hermes-dsh/`：`Nexus-0.8.2-unsigned.ipa`、`SHA256SUMS`、`verification.json`、`artifact/`（`Nexus-0.8.2.sha256`、`arch.txt`、`build-meta.txt`、`plist.txt`、`toolchain.txt`、`artifact-meta.json`）、`CHANGELOG-zh.md`、`RELEASE-NOTES-0.8.2.md`、`INSTALL.md`、`PUBLISH-ROLLBACK.md`、`DELIVERY.md`。
- GitHub Pre-release：**`hermeskit-0.8.2-rc`** → commit `372c157`（prerelease=true、draft=false、非 latest）：https://github.com/lacang/nexus/releases/tag/hermeskit-0.8.2-rc ；资产：IPA、SHA256SUMS、CHANGELOG-zh.md、RELEASE-NOTES-0.8.2.md、VERIFY-R2.md；已通过 API 重新下载 IPA 校验大小/SHA 与本地一致。
- 旧预发布：`hermeskit-0.8.1-rc2`（0.8.1(15)）资产保留，正文顶部加粗“已被 hermeskit-0.8.2-rc 取代，保留回滚”；`hermeskit-0.8.1-rc`（build14）保持原“请勿安装”警告；0.7.0 rc4/0.6.1 资产未动；旧 0.8.1 build15 目录未动。
- 回滚：0.8.1(15) `/opt/data/nexus-release-candidates/0.8.1-hermes-dsh-build15/Nexus-0.8.1-unsigned.ipa`（8,823,447 bytes / `97c6cd1c…`）；0.7.0 rc4（5,412,090 bytes / `fe89156f…`）；稳定 0.6.1（10,658,620 bytes / `226c4a94…`）；稳定源/备份未改。
- 上线授权：`/opt/data/nexus-hermeskit-research/go-live/USER-DECISION-0.8.2.md`（候选体验清单；不授权生产/稳定源/A-B-C 变更）。
