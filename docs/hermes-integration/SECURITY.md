# Nexus-HermesKit 安全与合规基线（M6 前置）

- 适用范围：`feat/hermeskit-integration` 集成分支上的 iOS 客户端（`ios/`）、NexusHermesKit 共享模块、协议夹具/测试、工具脚本（`tools/`）、研究材料（`research/`）与发布流程。
- 非范围：生产 Hermes/天枢服务、生产 API Key、生产网关/数据库、其他 worktree、`master`。本任务不部署、不重启、不升级、不改生产。
- 相关文件：敏感扫描器 `tools/check_secrets.py`（自测 `tools/tests/test_check_secrets.py`）；本地化检查器 `tools/check_localization.py`；第三方声明 `THIRD_PARTY_NOTICES.md`；上游审计 `research/hermes-ios/upstream/COMMITS.md`。

## 1. 凭据与密钥

- **禁止入仓**：API Key、OAuth access/refresh token、session token、WS ticket、install key、preview key、device token、`.env` 值、`.p12/.mobileprovision/.ipa`、私钥/证书、Cookie/Authorization 抓包原文、真实用户数据。
- **本地存储**：iOS 端只放 Keychain（`KeychainCredentialStore`，`AfterFirstUnlock`；`InMemoryCredentialStore` 仅测试）；主机侧凭据文件必须 `0600`，由部署者持有，不入 repo/日志/Issue/报告。`~/.github_token` 仅作为进程环境/请求头使用，不打印、不写入日志或产物。
- **日志脱敏**：`SecretRedactor`（`Sources/NexusHermesKit/Support/Logging.swift`）对日志文本/URL 做脱敏；`Credentials.redactedSummary` 只输出布尔与脱敏 URL；`GatewayConfiguration.redactedDescription` 用于连接日志。不得新增打印 token/header/body 的日志。
- **API 面**：`ConfigEnvironmentCapabilitiesService` 的 `setEnv`/`saveToolsetEnv` 拒绝把 `«redacted…`、`«redacted-secret»`、`***`、`abcd...wxyz` 等脱敏占位符写回；`EnvVarInfo.redactedValue` 仅用于展示；`revealEnv` 返回真实密钥，只能在用户明确操作时调用，调用方不得记录/落盘/上报。
- **推送/设备**：`install_key`、`preview_key`、设备 token 只在内存/Keychain；`PushPairResult`/`MobileDeviceRegistration`/`VoiceProviderConfig` 等类型的 `description` 已脱敏，不调用 `String(reflecting:)`/`debugPrint` 打印响应；通知预览必须 AES-256-GCM 加密，失败时降级为内容无关提醒，**绝不明文发送**。
- **测试数据**：全部使用合成数据/脱敏占位值（如 `fixture-token`、`synthetic-*`、`sk-abcdefgh1234`、`example.com`）；不得使用真实账号、手机号、邮箱、生产 URL、真实抓包；测试夹具的假密钥必须在扫描器白名单/占位符规则内，不能演变成真实密钥。

## 2. 网络与端口

- **传输**：客户端到 gateway/控制面只允许 **HTTPS/WSS**；禁止明文 HTTP/WS 承载 token/会话/审批/文件内容。远程接入用 Tailscale Serve、Cloudflare Tunnel 或 TLS 终止反代（Caddy/nginx/Traefik）并配置正确 `webapp.public_url`/可信代理；不要直接端口转发 Webapp。
- **端口隔离（生产不得暴露）**：**9119、8642、19419** 不得暴露到公网/不可信网络；`8642`（API server）、`19419`（隔离测试 gateway）与 `9119` 仅回环/受控内网。Webapp 监听 `9120` 同样不应直接暴露，必须经 HTTPS 反代/隧道。
- **本地测试/夹具**：只绑定回环并使用隔离端口（如 `19501`/`19511`；测试 fixture 避开 `19419`）；不连接生产或共享测试实例；真实 Gateway/port 19419 联调须由任务单独授权并使用隔离实例。
- **证书/域名**：生产使用有效 TLS 证书；不关闭证书校验；`webapp.public_url`/`dashboard.trusted_proxies` 按部署配置；禁止 `--insecure`/跳过校验进入发布配置。
- **推送**：APNs/FCM 证书/密钥只放发布环境密钥存储，不入 repo；push relay 服务端未开源（见 §7），在未验证 E2E 前不得把通知预览明文交给 relay。

## 3. 鉴权、授权与权限边界

- 远程使用 Hermes 原生 OAuth（RFC 8252 + PKCE S256 + loopback redirect）或部署 session token/受支持 OIDC；access token 过期由 `AuthSession` 单飞 refresh；401 不静默降级到匿名/明文。
- WS 使用 30 秒一次性 ticket / 受支持 Bearer；重连必须重新取票；不把 ticket/token 写入 URL 日志或崩溃报告。
- Hermes 为**单主人**模型：登录即等同于所有者；多用户需独立实例/profile，不能把“app 内账号”当安全边界。
- `approval`/`clarify` 必须带 `execution_generation`/`prompt_id` 栅栏；不要伪造/复用旧 generation；审批超时/取消按服务端语义清卡。
- 设备能力：pair/设备注册需已认证 dashboard 会话；设备仅持配对 token 领取/回答请求，不能注册权限或读会话；服务端 grants/scope 才是否决边界；撤销/缩窄立即生效。
- 403/409 不自动重试；503/429 不自动升级生产；`client_upgrade_required` 提示升级客户端，不绕过版本栅栏。

## 4. 数据与隐私

- 不采集/提交真实用户数据（消息、联系人、健康、位置、日历、通知内容、设备 token、手机号、邮箱）；测试只用合成数据并脱敏。
- `research/hermes-ios/protocol-recordings/` 只允许隔离测试/合成记录，不含真实凭据/真实用户数据；不把抓包原文写进日志/文档/Issue。
- 推送预览/实时活动：端到端加密；活动快照只含计数/时间/HMAC 键；锁屏不显示正文；权限说明与系统弹窗用中文且不泄露额外数据。
- 崩溃/诊断/分析：不附带 token、请求体、文件内容或用户标识；脱敏后再记录。
- 不冒充真人、不把实验/真机数据外发；不绕过 DRM/授权。

## 5. 敏感信息扫描器（`tools/check_secrets.py`）

- 只读扫描工作树；排除 `.git`、`.build`/`build`/`DerivedData`/`Pods`/`node_modules`/`__pycache__` 等；支持 `--root`、`--json`、`--allowlist`、`--max-file-bytes`（默认 2 MiB）。
- 检测类型：GitHub token（`ghp_/gho_/...`）、`github_pat_`、`sk-`、`AKIA`、JWT、私钥头、`Authorization: Bearer` 长令牌、URL 内嵌凭据、凭据赋值（password/token/secret/api_key 等字面量）、禁止入仓文件（`.env`、`.p12`、`.mobileprovision`、`.ipa`、`.pem/.key/.cer` 等）、大文件/意外二进制、真实邮箱/手机号（**仅 warning**）。命中只输出 `文件:行号 + 类型`，**绝不输出命中值**；有 error 非零退出。
- 白名单：合成占位符（`fixture-token`、`synthetic-*`、`example.com`、`a@b.com` 等）默认放行；项目可通过 `--allowlist` JSON（`paths`/`values`/`patterns`/`emails`/`domains`/`phones`）扩展；不得用白名单掩盖真实密钥。
- 当前基线（2026-12-25，集成分支 `97a748a` + 本任务新增文档/工具，真实运行）：文件 **372**、字节 **13,259,543**、**0 error / 0 warning / 0 finding**；`--json` 与 text 输出一致。自测：`python3 -m unittest discover -s tools/tests -p 'test_check_secrets.py' -v` → **10 tests, OK**；全工具测试（含 localization）29 tests OK。
- 自测覆盖：合成假 token/私钥/JWT/Bearer/URL credential、凭据赋值、占位符与白名单、禁止文件、大文件/二进制、邮箱/手机号 warning、`.git/.build` 排除、JSON/text 不回显值、干净根通过。
- CI/发布接入（由集成者执行；本任务不改 workflow）：`python3 tools/check_secrets.py --json` 非零退出即阻断合入/发布；另将 `tools/tests` 与 `swift test` 作为门禁。持续集成不以 `--allowlist` 放宽，除非有 PR 说明且经评审。

## 6. 第三方组件与许可证合规

- 上游组件、固定 commit、MIT 全文与附加声明见 `THIRD_PARTY_NOTICES.md` 与 `research/hermes-ios/upstream/COMMITS.md`。
- `hermes-agent` MIT + 分叉/凭据声明：不得复用 Nous 的 Google Cloud OAuth Client ID/注册凭据；Apache-2.0 部分（security-guidance / hermes-security）未混入本仓库。
- `hermes-official-plugins`/mobile connector MIT；本仓库 NexusHermesKit 为独立 Swift 实现，未复制上游源码；若后续引入衍生代码必须保留版权/许可/NOTICE 并更新声明。
- 官方 iOS App 闭源：未使用其源码/二进制/图标/截图/文案资产；只参考公开文档/元数据并注明来源。
- 每 3 天跟踪上游（GitHub Release、App Store、connector/协议、安全公告、iOS 源码是否公开）；无变化记简短状态，实质变化出兼容影响报告与候选测试任务；不自动升级生产。

## 7. 已知限制

- **push relay 未开源**：`POST {relay}/notify`、`/activity`、`/devices/{id}/wake` 的服务端实现、设备注册、过滤/静音、留存与 APNs/FCM 凭据不在公开仓库；Nexus 仅实现/对接公开客户端契约，服务端需自行实现并单独评估。
- **APNs/FCM 未在本仓库实现/验证**：推送证书/密钥不入 repo；真实推送、Live Activity 更新、锁屏解密需真机与发布环境验证。
- **无真实生产/真机安全测试**：当前扫描/单测为静态与合成数据；未做渗透测试、真实 gateway TLS 联调、官方 App 抓包或生产 9119/8642/19419 连接。
- **扫描器边界**：正则/启发式非完整 AST/熵分析；可能漏掉自定义格式密钥、二进制内嵌密钥、加密/压缩内容；邮箱/手机号为 warning 且需上下文（手机号）；白名单与占位符规则需维护（新增测试夹具/文档示例时同步评审）。
- **不保护已存在/历史泄露**：本工具只扫描当前工作树；不清理 git 历史，不校验已发布 IPA/App Store 二进制；发现历史/真实泄露需按 §8 停止并上报。
- **服务端/官方 App 行为**：官方 App 的推送、审批、刷新、Device Access 行为未真机验证；以真机清单为准。

## 8. 发现敏感信息的处置流程

1. **立即停止**：不打印值（仅记录文件/行号/类型/脱敏摘要），不把值粘贴到聊天/Issue/PR/日志，不提交/推送包含真实值的改动。
2. **不改生产/不擅自删除**：不重置仓库、不删除历史、不自行轮换生产密钥；报告 Router/项目所有者，由所有者决定撤销/轮换/清理历史。
3. **隔离**：必要时本地保留证据元数据（文件/行号/类型），值只在受控环境处理；若已推送远端，按组织流程撤销/清理并通知。
4. **回归**：修复/轮换后重跑 `python3 tools/check_secrets.py --json` 与 CI 门禁；在报告中只写“发现/已处置/验证结果”，不写敏感值。

## 9. 发布前安全验收清单

- [ ] `python3 tools/check_secrets.py --json`：errors=0；warnings 逐条评审/有结论；无真实密钥/邮箱/手机号/禁止文件。
- [ ] `python3 tools/check_localization.py --format json`：按 LOCALIZATION.md 达到目标覆盖率（最终 error=0、hardcoded_cjk=0；迁移期按基线记录）。
- [ ] `swift test` 全绿；`python3 -m unittest discover -s tools/tests -p 'test_*.py'` 全绿（含 secrets/localization）。
- [ ] `THIRD_PARTY_NOTICES.md` 与 `research/hermes-ios/upstream/COMMITS.md` 已更新；未复用 Nous OAuth 客户端；未混入 Apache 部分；未使用官方 App 资产。
- [ ] iOS Keychain/CredentialStore 生效；无凭据写入 UserDefaults/日志/文件；`SecretRedactor`/`redactedSummary` 覆盖新增日志。
- [ ] 所有远程/生产地址 HTTPS/WSS；无 `--insecure`、无明文端口；生产不暴露 9119/8642/19419/9120 直连。
- [ ] 推送/预览 AES-GCM 且失败降级无内容；`install_key`/`preview_key`/device token 不落盘不入日志；relay/APNs 未验证项已记录。
- [ ] 测试/夹具全部合成数据并脱敏；`research/hermes-ios/protocol-recordings/` 无真实凭据/真实用户数据。
- [ ] 生产无变更：未重启/升级/改 API Key/改天枢；部署/发布需用户单独授权。
- [ ] 发布产物（IPA/Source/版本）SHA 与来源可追溯；不发布未通过上述门禁的构建。
- [ ] 已知限制（push relay 未开源、APNs 未实现/验证、扫描器边界）已在发布说明中如实写明。

## 10. 合并与 CI 注意点

- 本任务仅新增/修改：`tools/check_secrets.py`、`tools/tests/test_check_secrets.py`、`THIRD_PARTY_NOTICES.md`、`docs/hermes-integration/SECURITY.md`；未改 `ios/`、`tests/`、`project.yml`、workflow、已有代码、master。
- 集成者可在 `ios/run-core-tests.sh` 或独立 CI job 增加：
  - `python3 tools/check_secrets.py --json`
  - `python3 -m unittest discover -s tools/tests -p 'test_*.py' -v`
  - `python3 tools/check_localization.py --format json`（资源迁移完成后）
- 本分支较基线 `97a748a` 仅追加上述 4 文件；与 l10n/services/fixtures 等已合并内容无文件冲突。默认扫描器不依赖外部包/网络/凭据。
