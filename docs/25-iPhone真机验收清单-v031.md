# 25 · 天枢 Nexus v0.3.2 iPhone 真机验收清单

> 当前发布：v0.3.2 build 4（SideSign.DeveloperPortalError 10 修复版，应用注册名 Tianshu Nexus；见 `docs/27-v0.3.2-兼容修复.md`）。
> 版本基线：**v0.3.2 build 4**，Bundle ID `com.tianshu.nexus`，iOS 16.0+，arm64 无签名 IPA。
> IPA：`releases/Nexus-0.3.2-unsigned.ipa`（1,454,113 字节；SHA-256 `3bfb69665ab720d7c8f9ec7b84e8f082f6d21b22db5515ffcdd08bd387c349f9`）。
> 构建证据：GitHub Actions run `51457243563`（macos-15 arm64 / Xcode 16.4 / iPhoneOS 18.5 SDK，success）；详见 `results/build_v031.json`。
> 本清单必须由真机操作者逐项勾选；**未执行的真机项目保持 `[ ]`，不得根据源码或构建结果推断通过**。

## 0. 四态定义与判定规则

| 状态 | 含义 | 证据要求 |
|---|---|---|
| **S1 源码完成** | 功能/配置已在本仓库源码中存在，且没有阻塞本项的已知缺陷 | 源码路径与行号；缺陷需单列 |
| **S2 iOS 构建完成** | 已由 GitHub Actions Xcode 16.4/iOS 18.5 构建出 IPA，且本项涉及的代码/Info.plist 字段已进入该 IPA | Actions run、IPA Info.plist/二进制检查；**不等于**真机可用 |
| **S3 真机安装完成** | IPA 已通过 iLoader + SideStore 在物理 iPhone 上安装并能打开 | 设备型号、iOS、SideStore 版本、安装截图/时间 |
| **S4 真机验收完成** | 本项按步骤实测通过，且有证据（截图/录屏/日志/结果文件） | 每项证据；失败项不得勾 S4 |

规则：
1. S1/S2/S3/S4 相互独立；S1、S2 通过不代表 S3、S4。尤其 **macOS Swift 编译通过不算 iOS 构建完成**。
2. S3 只证明“装上了能打开”；功能项必须 S4 逐项实测。
3. 任一必需项失败 → 整个 v0.3.2 不能标“真机验收完成”，记录失败并回归。
4. 外部机制项（SideStore 续签、系统覆盖安装数据保留、发布源回滚）没有 App 内源码可勾 S1/S2，标“—（非 App 构建项）”；其 S3/S4 仍需真机实测。
5. 测试前记录：设备型号 ______、iOS 版本 ______、SideStore 版本 ______（要求 **0.7.0-alpha 或更新**；0.6.4 官方标记 DO NOT USE，登录 503）、LocalDevVPN 已连接 `[ ]`、Wi-Fi `[ ]`、日期时间自动 `[ ]`、Apple ID 仅本地登录（记录团队/账号后四位即可，禁止记录密码）。

## 1. 当前四态总览（2026-12-24 审计时点）

- [x] **S1 源码完成**：功能源码齐全；存在已知缺陷项（见第 4 节：版本显示 0.3.0、推送无后台轮询、附件 mediaType 标注），不阻塞构建但需在验收判定时处理。
- [x] **S2 iOS 构建完成**：run `51457243563` success；IPA 1,454,113 字节，SHA-256 已在线复核；Info.plist：`com.tianshu.nexus` / 0.3.2 / build 4 / MinimumOSVersion 16.0 / arm64 / 无签名 / `NSFaceIDUsageDescription` / `CFBundleURLSchemes=[nexus]` / 无 `NSAppTransportSecurity` 任意放行；`CFBundleIcons` 含 AppIcon；`DTSDKName=iphoneos18.5`、`DTXcode=1640`。
- [ ] **S3 真机安装完成**：未执行（等待本人 iPhone）。
- [ ] **S4 真机验收完成**：未执行。

---

## 2. 安装与基础项

### T0 源添加、安装、启动
- [x] S1 源码完成：`releases/source.json` 通过 `scripts/check_source.py --online`（0 error / 0 warning）；`releases/version.json` `available=true`；IPA/下载链接/SHA 实测一致。
- [x] S2 iOS 构建完成：IPA 存在且 Info.plist/arm64/图标/URL scheme 字段检查通过（`results/build_v031.json`）。
- [ ] S3 真机安装完成：SideStore Sources 添加 `https://120.53.91.20:8082/nexus/releases/source.json`（或 `sidestore://source?url=...`）→ 天枢 Nexus 0.3.2 (4) → Install；桌面出现图标且能打开到登录页。
- [ ] S4 真机验收完成：登录页默认服务器为 `https://120.53.91.20:8082/nexus`；输入 Nexus 口令能进入主界面；杀死 App 重开仍保持登录（除非 Keychain 丢失，重新登录即可）。
- 证据：SideStore 源页截图、App 版本页“0.3.2 (4)”截图、安装时间 ______。

### T1 版本/Bundle ID/图标/arm64
- [x] S1 源码完成：`ios/project.yml`：`PRODUCT_BUNDLE_IDENTIFIER=com.tianshu.nexus`、`MARKETING_VERSION=0.3.2`、`CURRENT_PROJECT_VERSION=2`、`TARGETED_DEVICE_FAMILY=1`；`ios/Assets.xcassets` 1024 图标；Info.plist 生成参数。
- [x] S2 iOS 构建完成：IPA 内 `CFBundleIdentifier=com.tianshu.nexus`、`CFBundleShortVersionString=0.3.2`、`CFBundleVersion=3`、`MinimumOSVersion=16.0`、`UIRequiredDeviceCapabilities=[arm64]`、可执行文件 `cffaedfe` arm64、`CFBundleIcons` 含 `AppIcon`、无 `_CodeSignature`/`embedded.mobileprovision`。
- [ ] S3 真机安装完成：桌面图标正常（非白图标/无占位图）；App 名显示“天枢”。
- [ ] S4 真机验收完成：SideStore 应用详情显示 0.3.2 (4)；无重复 Bundle ID 双图标。
- 证据：IPA 校验输出、SideStore 应用详情截图。

### T2 SideStore 源兼容性 / SHA-256
- [x] S1 源码完成：`scripts/check_source.py` 覆盖 AltStore/SideStore 字段、ISO8601、陌生/重复版本、news、`marketplaceID` 拒收检查、`headerURL` 空串检查、在线 URL 与 SHA 校验；`scripts/publish_ipa.sh` 生成 `buildVersion`、校验 IPA Bundle ID/版本/build/arm64、保留版本与 news 历史。
- [x] S2 iOS 构建完成（发布侧）：`source.json` 0.3.2(4) 条目、`sha256=3bfb69…49f9`、`size=1454113`、`minOSVersion=16.0`；线上 source 与本地一致；线上 IPA SHA-256 下载复算一致。
- [ ] S3 真机安装完成：SideStore 能添加源并正常显示图标/名称/版本，不报“source 无法添加/解码失败”。
- [ ] S4 真机验收完成：SideStore 安装/更新时哈希校验通过；若故意用错误源测试应为拒绝（可选，不要影响正式数据）。
- 证据：`results/source_check_v031.txt`、SideStore 源页面截图。

### T3 证书信任 + LocalDevVPN + 开发者模式
- [—] S1/S2 非 App 构建项（SideStore/iLoader/iOS 系统流程）。
- [ ] S3 真机安装完成：iLoader 安装 SideStore（0.7.0-alpha+）成功；设置→通用→VPN 与设备管理信任开发者证书；iOS 16+ 开启开发者模式并重启；LocalDevVPN 已连接；SideStore 登录成功（无 503）。
- [ ] S4 真机验收完成：关闭 LocalDevVPN 后安装/刷新应失败并可恢复；重新打开 VPN 后刷新成功；证书信任状态重启后保持。
- 证据：VPN 与设备管理截图、LocalDevVPN 连接截图、SideStore 登录成功截图。

---

## 3. 功能验收项（S3 安装完成 + S4 功能通过）

### F1 Face ID / 本机密码应用锁
- [x] S1 源码完成：`ios/NexusCore/Sources/NexusCore/AppModel.swift` 使用 `LocalAuthentication`，`checkBiometric()` 支持生物识别/设备密码回退，`unlockWithBiometrics()` 用 `.deviceOwnerAuthentication`；`ios/project.yml` 声明 `NSFaceIDUsageDescription`。
- [x] S2 iOS 构建完成：IPA Info.plist 含 `NSFaceIDUsageDescription=使用 Face ID 或本机密码解锁天枢 Nexus 控制中心`。
- [ ] S3 真机安装完成：设置页“本机安全”可操作，开关可切换。
- [ ] S4 真机验收完成：开启开关 → 杀 App 重开 → 出现锁屏 → Face ID 解锁成功；遮住 Face ID 后可用设备密码回退解锁；关闭开关后不再锁定；失败/取消保持锁定。
- 证据：锁屏截图、成功解锁后截图、开关状态截图。

### F2 Keychain（会话 Cookie / CSRF）
- [x] S1 源码完成：`Core.swift` `KeychainStore` 使用 `kSecClassGenericPassword`、service `com.tianshu.nexus`、`kSecAttrAccessibleAfterFirstUnlock`；`AppModel` 仅从 Keychain 读 `session_cookie`/`csrf`；退出登录删除；启动网络失败不清凭据。
- [x] S2 iOS 构建完成：Keychain 代码已编入 IPA；IPA 无明文口令/凭据文件；`source.json` 不含凭据。
- [ ] S3 真机安装完成：登录成功后可进入主界面。
- [ ] S4 真机验收完成：登录后杀 App 重开保持登录；退出登录后再开需重新登录；重启手机后仍保持登录（AfterFirstUnlock）；换 Apple ID/重签场景单独记录是否丢失并需重新登录；确认 Cookie/CSRF 不在 UserDefaults/明文文件（可用 Xcode Devices 容器抽查，或至少确认无明文文件）。
- 证据：重开/重启/退出登录前后截图；如能取容器，记录路径与检查结果。

### F3 HTTPS / ATS / 传输安全
- [x] S1 源码完成：`AppModel.login` 强制 `scheme == https`；`APIClient` 默认 URLSession 校验（无自定义信任代理、无关闭 TLS 校验）；`project.yml` 未配置 `NSAllowsArbitraryLoads`，ATS 保持默认严格。
- [x] S2 iOS 构建完成：IPA Info.plist **无** `NSAppTransportSecurity` 键（默认 ATS）；默认服务器 `https://120.53.91.20:8082/nexus`；服务端证书当前 SAN=`IP:120.53.91.20`、签发 Let's Encrypt（链 Root X2→X1）、有效期 2026-12-23 16:13 UTC 至 2026-12-30 08:13 UTC（160h 自动续期）。
- [ ] S3 真机安装完成：真机 Wi-Fi 下能打开登录页并成功登录（证书被 iOS 信任）。
- [ ] S4 真机验收完成：登录页把地址改成 `http://...` 应被拒绝并提示必须 HTTPS；抓包/日志确认无明文 HTTP；证书过期/错误时不会绕过校验（可选：用错误 URL 测试失败）；重启后仍可 HTTPS 登录。
- 证据：登录成功截图、HTTP 地址拒绝截图、服务端证书 `openssl s_client` 输出（`results` 或审计记录）。

### F4 SSE 断线续接（任务事件流）
- [x] S1 源码完成：`AppModel.eventLoop()` 使用 `Last-Event-ID`（`lastEventSeq` 持久化到 UserDefaults）、指数退避 1s→15s、按 seq 去重、401 清会话、回前台（`onForeground`）重连并刷新；任务事件驱动 `refreshTasks()`；聊天流有 SSE 解析与停止/中断展示。
- [x] S2 iOS 构建完成：相关代码已编入 IPA；服务端 `/api/events/stream` 已由后端验收（`results/acceptance_v03.json`）。
- [ ] S3 真机安装完成：登录后任务/事件流连接正常（UI 无持续报错）。
- [ ] S4 真机验收完成：① 触发任务事件（新会话消息/任务状态）→ 任务页/事件更新；② 断网 10–30 秒或切后台再回前台 → 自动重连并补齐缺失事件（不重复、不乱序）；③ 杀 App 重开 → 从 `lastEventSeq` 继续（无重复/漏关键事件）；④ 服务端 401（撤销会话）→ 回到登录页；⑤ 观察 15s 心跳/长时间空闲后仍有连接。
- 证据：断网前后事件列表截图、服务端事件 seq/Last-Event-ID 日志、重连时间记录。

### F5 推送降级（无 APNs 的预期行为）
- [x] S1 源码完成：未实现 APNs（免费签名不支持）；前台用 SSE 实时事件；回前台 `onForeground()` 调 `refreshAll()` 刷新通知/未读数；消息页支持下拉刷新；**无后台轮询定时器**（设置页“轮询”文案不准确，见已知缺陷 K2）。
- [x] S2 iOS 构建完成：IPA 未声明推送 entitlement/能力（免费签名兼容）；当前无远程推送代码。
- [ ] S3 真机安装完成：消息中心能显示未读数/列表，下拉刷新可用。
- [ ] S4 真机验收完成：① App 前台时新消息/任务事件能更新；② App 后台或锁屏时**不期望**收到远程推送（记录实际无推送，不作为失败）；③ 回到前台后未读数/列表自动刷新；④ 手动下拉刷新成功；⑤ 设置页说明与真实降级行为一致（若文案仍说“轮询”，记录 K2 文案/功能缺口）。
- 证据：前台/后台/回前台截图、消息刷新记录。

### F6 深链 `nexus://`
- [x] S1 源码完成：`project.yml` 声明 `CFBundleURLSchemes=[nexus]`；`RootView.onOpenURL` → `handleDeepLink` 解析 `agent=hermes|dsh` 并切到对话页；`RootView` 监听 `nexusOpenChat` 切 tab。
- [x] S2 iOS 构建完成：IPA Info.plist `CFBundleURLTypes=[{CFBundleURLName: com.tianshu.nexus, CFBundleURLSchemes: [nexus]}]`。
- [ ] S3 真机安装完成：快捷指令“打开 URL” `nexus://chat?agent=hermes` 能打开 App。
- [ ] S4 真机验收完成：① `nexus://chat?agent=hermes` 打开并切到 Hermes 对话；② `nexus://chat?agent=dsh` 切到 DSH；③ 非法 agent（如 `foo`）不崩溃、仍打开对话页；④ 锁屏状态下打开深链不绕过应用锁；⑤ 冷启动/热启动均有效。
- 证据：快捷指令配置截图、深链跳转前后截图（含锁定状态测试）。

### F7 图片附件上传
- [x] S1 源码完成：对话页 `fileImporter` 选择图片，大小上限 8MB（超出提示“图片读取失败或超过 8MB”），base64 上传到消息接口；服务端 nginx `client_max_body_size=32m`。已知：客户端把所有图片 `mediaType` 固定为 `image/jpeg`（PNG 会被标成 JPEG，见已知缺陷 K3）。
- [x] S2 iOS 构建完成：附件代码已编入 IPA；无相册/相机权限声明需求（使用系统文件选择器，不触发相册权限）。
- [ ] S3 真机安装完成：对话页能弹出系统图片选择器并选中图片（预览/待发送状态）。
- [ ] S4 真机验收完成：① 选一张 <8MB 的 JPEG 发送成功，服务端能收到并展示；② 选一张 PNG 发送结果记录（成功/失败；若失败归因 K3）；③ 选 >8MB 图片应提示超限且不发送；④ 取消选择不崩溃；⑤ 弱网失败有错误提示且可重试。
- 证据：发送前后截图、服务端返回/会话消息截图、文件大小记录。

### F8 会话管理
- [x] S1 源码完成：对话页会话列表/标题搜索、新建会话（＋/发送自动建）、切换会话并加载历史消息、代理切换（Hermes/DSH）、停止生成、草稿持久化；会话历史来自服务端；任务/消息中心关联会话跳转。
- [x] S2 iOS 构建完成：相关视图/逻辑已编入 IPA；服务端会话接口已由后端验收。
- [ ] S3 真机安装完成：对话页能加载会话列表与历史消息。
- [ ] S4 真机验收完成：① 新建会话并发送消息成功；② 会话列表搜索标题能过滤；③ 切换会话能加载对应历史消息（与 Web/服务端一致）；④ 停止生成按钮能中止并展示中断提示；⑤ 草稿在切换代理/重开 App 后保留；⑥ 长列表滚动/刷新正常。
- 证据：新建/搜索/切换/停止/草稿恢复截图，服务端会话 ID 对照。

---

## 4. 升级、续签、回滚项

### U1 覆盖安装数据保留
- [—] S1 源码完成：外部行为（OS/SideStore 覆盖安装）；App 侧依赖固定 Bundle ID + 稳定 Keychain 访问组（本机 `UserDefaults` 草稿/服务器地址/Face ID 开关）。
- [x] S2 iOS 构建完成：IPA Bundle ID 稳定为 `com.tianshu.nexus`、build 4；源条目的 `bundleIdentifier` 一致。
- [ ] S3 真机安装完成：已在真机装 0.3.2(4) 并登录（升级测试前基线）。
- [ ] S4 真机验收完成：升级前记录（登录状态、草稿、Face ID 开关、服务器地址、历史会话）；用 SideStore 更新/同 Bundle ID 覆盖安装新构建（不得删除 App）；升级后逐项核对：不重新登录（或记录 Keychain 丢失并重登）、草稿仍在、Face ID 状态不变、历史会话/任务/消息仍在；无第二个图标。
- 证据：升级前后截图清单、SideStore Update 记录、版本/构建号（build 4 → 新 build）。

### U2 7 天续签
- [—] S1/S2 非 App 构建项（SideStore 免费签名机制；App 设置页仅显示首次安装天数提醒）。
- [ ] S3 真机安装完成：SideStore 中 SideStore 自身与天枢 Nexus 均已安装，签名为同 Apple ID。
- [ ] S4 真机验收完成：① 连接 LocalDevVPN，SideStore → My Apps 点天数刷新天枢 Nexus（与 SideStore 自身）；② 刷新后打开 App，数据（登录/草稿）仍在；③ 等待/模拟至 7 天边界（或记录到期后刷新流程）；④ 确认免费账号 3 App 上限与每周 10 App ID 限制未被触发；⑤ 记录刷新日期与下次到期日。
- 证据：SideStore My Apps 刷新前后天数截图、App 打开截图、到期日记录。

### U3 回滚
- [x] S1 源码完成（维护侧）：`scripts/publish_ipa.sh` 支持 `--rollback` 并保留版本历史/保留 news；`scripts/check_source.py` 校验源与下载/SHA；文档见 `docs/24` 第 6 节。
- [x] S2 iOS 构建完成（仅当前版本）：当前 `releases/source.json` 只发布 0.3.2(4)；历史 build 2 归档在 `releases/archive/Nexus-0.3.2-build2-unsigned.ipa`（不在源版本列表，仅内部留档），**没有 v0.3.0 的 iOS IPA**，因此当前不能做跨版本 App 回滚真机测试；发布侧回滚可验证 `source.json`/`version.json` 状态但不伪造旧 IPA。
- [ ] S3 真机安装完成：存在可回滚旧 IPA 后，覆盖安装旧版本成功（或明确记录“无旧包，无法执行”）。
- [ ] S4 真机验收完成：① 记录旧版本 SHA/版本/build；② SideStore 导入/覆盖旧 IPA 安装成功、数据核对；③ 服务端接口兼容；④ 回滚后重新升级回 0.3.2(4) 成功；⑤ 若当前无旧包，本项只能标“未测试（缺旧 IPA）”，不能勾通过。
- 证据：旧 IPA 路径与 SHA、安装/数据核对截图、SideStore 记录。

### U4 退出登录与安全状态
- [x] S1 源码完成：退出登录调用服务端 `api/logout` 并清除 Keychain `session_cookie`/`csrf` 与内存状态；`clearCredentials` 清空本机数据缓存。
- [x] S2 iOS 构建完成：相关代码已编入 IPA。
- [ ] S3 真机安装完成：已登录真机。
- [ ] S4 真机验收完成：设置→退出登录→回到登录页；杀 App 重开仍需登录；服务端旧 Cookie 失效（可用服务端日志/撤销验证）；重新登录可恢复会话/消息（服务端数据仍在）。
- 证据：退出前后截图、服务端 401/撤销记录。

---

## 5. 已知缺陷与验收判定项（修复前不得标 S4 全通过）

| 编号 | 缺陷/缺口 | 影响 | 处置 |
|---|---|---|---|
| K1 | `AppModel.appVersion` 在 build 2 曾硬编码为 0.3.0 | 设置页“当前版本”误显示 0.3.0 | **build 4 已修复**：源码改为 0.3.2，Swift 包编译通过并重新通过 Actions run `51457243563` 构建；待真机确认设置页显示 0.3.2 |
| K2 | 设置页文案称“应用内 SSE/轮询降级”，但代码无周期轮询（仅前台 SSE、回前台刷新、手动刷新） | 用户可能误以为后台会轮询；实际无后台推送/轮询 | 改文案或实现前台定时刷新；以 F5 实测为准 |
| K3 | 附件上传把所有图片 `mediaType` 固定为 `image/jpeg` | PNG 等格式可能被服务端按 JPEG 处理失败/误标 | 按 `UniformTypeIdentifiers`/扩展名设置 mediaType；F7 中记录实测结果 |
| K4 | 旧文档曾把 SideStore 0.6.4 写成稳定版 | 用户可能装 0.6.4 遇登录 503 | **已处理**：`docs/15`、`docs/17`、`ios/README.md` 已加更正说明；安装以 `docs/24` 为准：使用 0.7.0-alpha+ |
| K5 | 服务端 HTTPS 使用 Let's Encrypt 公网 IP 短期证书（160h，当前至 2026-12-30 08:13 UTC） | 自动续期若失败，SideStore 取源/下载 IPA 与 App 登录都会失败 | 保持 `nexus-cert-maintain.timer` 与太医告警；真机 S4 时记录证书有效期 |
| K6 | 无 APNs/后台推送（免费签名限制） | 后台收不到通知 | 预期降级；按 F5 验收前台 SSE/回前台刷新，不作为缺陷 |

---

## 6. 验收结论与签字

- 源码完成：`[x]` 2026-12-24（K1、K4 已处理；K2/K3 为已知待改进项）
- iOS 构建完成：`[x]` run `51457243563`，IPA SHA-256 已复核
- 真机安装完成：`[ ]` 待执行
- 真机验收完成：`[ ]` 待执行（必须 S3 完成且第 2–4 节所有必做项 S4 勾选）

真机验收人：__________  日期：__________
设备/系统/SideStore：__________________________________
发现缺陷编号/新问题：__________________________________
证据存放路径：`results/`（建议 `results/device_v031_*.png|txt|json`）
