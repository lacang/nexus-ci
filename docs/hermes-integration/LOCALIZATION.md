# Nexus-HermesKit 简体中文本地化规范（M4 前置）

- 范围：Nexus iOS App、NexusHermesKit 共享模块、Live Activity/Widget、Share Extension、App Intents、Notification Service Extension、InfoPlist/权限说明，以及推送/通知文案契约。
- 资源：术语表 `docs/hermes-integration/zh-Hans-glossary.json`；检查器 `tools/check_localization.py`；自测 `tools/tests/test_check_localization.py`。
- 约束：本文只定义规范与检查器，不改 Swift 源码、不改 `project.yml`、不改 workflow；后续实现按本文落地。

## 1. 结论先行：sourceLanguage 策略

**推荐：`zh-Hans` 作为 sourceLanguage / 开发语言直出中文，`en` 作为未来目标语言预留；不使用“en 源 + zh-Hans 全译”作为当前阶段基线。**

理由（按工程现状）：

1. **现状是中文直出**：`ios/NexusCore/Sources/NexusCore` 全部为用户可见中文硬编码，`ios/NexusCore/Package.swift:6` 已声明 `defaultLocalization: "zh-Hans"`；仓库无任何 `.xcstrings`/`.lproj`/英文文案源。若改成 en 源，必须先把 428 条中文硬编码全部翻成英文、再回译成 zh-Hans，属于双重改动且引入新语义风险。
2. **目标要求“无未经解释的英文回退”**：`zh-Hans` 为 sourceLanguage 时，缺失翻译只会回落到中文源文案，不会回落到 key 或英文；en 以后作为新增目标语言补齐即可。反之 en 源在当前阶段一旦 zh-Hans 漏译/构建漏资源，会直接出现英文回退。
3. **与 iOS 资源模型兼容**：String Catalog 允许非源语言目标（`zh-Hans` 源 + 未来 `en` 目标）；`CFBundleDevelopmentRegion=zh-Hans`，`knownRegions` 先 `zh-Hans`、预留 `en`。主 App、扩展、共享模块统一该策略，避免同一工程两套源语言。
4. **代价与切换门**：zh-Hans 源不利于直接复用英文原文做多语翻译；未来若产品决定英文优先，需在“英文文案完成母语审校 + zh-Hans 全译 + 检查器 `--source-language en` 全绿”后一次性把 sourceLanguage 切到 en。切换前不得混用两种 sourceLanguage。

**落地要求（后续资源接入时）**：
- `CFBundleDevelopmentRegion`/Xcode `developmentRegion` 设为 `zh-Hans`；`knownRegions = ["zh-Hans", "en"]`（en 预留）；不要把 `developmentRegion` 设为 `en`，否则缺失资源会回落到英文/key。
- 打开 `SWIFT_EMIT_LOC_STRINGS = YES`，让 SwiftUI 字面量可被 Xcode 提取；新字符串用语义 key（见 §3）。
- `Package.swift` 的 `defaultLocalization` 保持 `zh-Hans`，不改成 `en`。
- 若未来加 en：每个 target 的 `.xcstrings` 同时补 `en`；检查器通过 `--source-language zh-Hans`（仍校验 zh-Hans 源）并扩展 en 检查；不要在 App 内用英文原文作为 zh-Hans 的兜底回退。
- 服务端 `display.language` 仍按 `zh-Hans → zh` 映射，**不**作为 App UI 语言开关。

## 2. 资源组织（String Catalog）

### 2.1 target 与文件

| Target | 资源 | 说明 |
|---|---|---|
| 主 App `Nexus` | `ios/App/Resources/Localizable.xcstrings` | 导航/连接/对话/设置/审批/错误/设备访问等全部静态 UI |
| 主 App `Nexus` | `ios/App/Resources/InfoPlist.xcstrings` | `NSFaceIDUsageDescription` 及未来相机/麦克风/照片/日历/健康/通讯录/定位等用途说明 |
| `NexusHermesKit`（或 UI 模块） | `ios/Modules/NexusHermesKit/.../Resources/Localizable.xcstrings` | 共享文案；SwiftPM 需在 `Package.swift` 声明 `resources: [.process("Resources")]`（由后续模块 owner 做，本任务不改；检查器按 `ios/**/*.xcstrings` 自动发现） |
| Live Activity / Widget Extension | `NexusLiveActivityExtension/Resources/Localizable.xcstrings` | 独立 bundle；不能依赖主 App 的 Localizable 表 |
| Share Extension | `NexusShareExtension/Resources/Localizable.xcstrings` | 分享扩展标题/说明/错误 |
| App Intents / 快捷指令 | `NexusIntents/Resources/AppShortcuts.xcstrings` 或 `Localizable.xcstrings` | `AppShortcut` 标题/短语/参数描述 |
| Notification Service Extension | `NexusNotificationServiceExtension/Resources/Localizable.xcstrings` | 解密后的通知标题/正文/动作按 key+args 本地化（见 §5） |

- **每个 target 必须把自己的 `.xcstrings` 加入该 target 的 Copy Bundle Resources**；不能假设主 App 的表对 Widget/Extension 可见。共享 framework 也要显式传 bundle。
- 当前工程 `ios/project.yml` 未声明 `developmentRegion`/`knownRegions`，且 `NSFaceIDUsageDescription` 直接写中文；资源接入时添加 target 资源与 `InfoPlist.xcstrings`，并在真机验证权限弹窗为中文。`InfoPlist.strings`/`InfoPlist.xcstrings` 的键名必须与 Info.plist 的原始 key 一致（如 `NSFaceIDUsageDescription`）。
- 不修改 `ios/project.yml`/workflow 是本任务边界；相关接入由集成者按本节执行。

### 2.2 Catalog 结构

```json
{
  "sourceLanguage": "zh-Hans",
  "version": "1.0",
  "strings": {
    "nav.chat": {
      "extractionState": "manual",
      "localizations": {
        "zh-Hans": { "stringUnit": { "state": "translated", "value": "对话" } },
        "en": { "stringUnit": { "state": "translated", "value": "Chat" } }
      }
    }
  }
}
```

- 所有 key 必须有 `zh-Hans` 值（当前源语言）；新增 en 时再补 `en`。
- `zh-Hans` 值为空、纯英文、含未解释英文单词、占位符不匹配、缺复数 `other`、重复 key、`sourceLanguage` 不符，检查器均报错（非零退出）。
- `shouldTranslate=false` 仅用于标识符/品牌/协议 token；需在 PR 说明原因，并优先放进术语表白名单。自然语言句子不得用 `shouldTranslate=false` 或 `Text(verbatim:)` 绕过。
- 标点：中文用全角标点，省略号用 `…`；中英文/数字间统一空格（如“5 分钟”“Hermes 云端”）；不要拼接句子，用 `%@`/`%1$@`/`%lld` 整句模板。

### 2.3 Key 命名

- 新增字符串用语义 key，不用英文句子当 key：`nav.chat`、`connect.selfHosted.button`、`chat.status.working`、`chat.action.stop`、`tool.call.running`、`approval.action.allowOnce`、`notif.category.agentReplies`、`notif.setup.paired`、`liveActivity.working`、`deviceAccess.calendar.grant`、`account.delete.confirm`、`error.network.offline`、`error.version.upgradeRequired`。
- 现有中文硬编码迁移时可保留原中文文案作为 key（降低一次性大改成本），新增/新屏优先语义 key；同一屏不要混用两种风格。
- 动态参数用整句模板 + 占位符，禁止 `"已配对" + " " + "（此设备）"` 这类拼接；复数用 String Catalog plural（en 有 `one`/`other`，zh-Hans 至少 `other`）。
- 日期/时间/字节/数量用 `Date.FormatStyle`、`RelativeDateTimeFormatter`、`ByteCountFormatStyle`，不要把 `min`/`MB` 作为自然语言拼接；技术单位按白名单。

## 3. 术语表使用

- 单一事实来源：`docs/hermes-integration/zh-Hans-glossary.json`（329 条；分类 `UI/状态/工具/审批/网络/错误/系统权限/通知`；含 `keepEnglish` 白名单、`forbidden` 禁用译法、`disambiguation` 统一决策）。
- 统一推荐（针对官方 zh 混用）：**Agent=智能体、Subagent=子智能体、Approval=审批、Approve=批准、Allow=允许、Deny/Reject=拒绝、Provider=服务商、Session=会话、Chat=对话、Routine=例行任务、Scheduled/Cron=定时任务**；不在 UI 使用“代理/子代理/提供方/供应商/提供商/聊天（作导航）/排程（作名词）”。
- 官方未统一处：Desktop `zh.ts` 有“代理/子代理”“提供方/服务商”“批准/审批”混用；本专项以术语表为准，新增文案不得沿用旧混用。
- 保留英文：产品名/模型名/技术名（Hermes、Nous、MCP、API、OAuth、Face ID、Siri…）、协议字段（`session_id`、`prompt.submit`…）、错误码（`409 client_upgrade_required`）、命令/路径/代码标识符，见 `keepEnglish` 分组。标识符用 `Text(verbatim:)` 或 `shouldTranslate=false`；自然语言不得 verbatim。
- 用户数据（agent 名、会话标题、profile 名、模型名、工具名、插件内容、LLM 回复、代码/命令/路径）不翻译、不本地化；静态 UI 与动态内容分离。
- 新增术语流程：先在 `terms` 补 en/zh-Hans/category/notes/forbidden；评审后冻结；检查器对 `forbidden` 命中给出 warning（不阻断，但 PR 需处理/说明）。

## 4. 检查器 `tools/check_localization.py`

### 4.1 命令

```bash
# 默认：扫描当前仓库（无 catalog 会失败，符合资源接入后的 CI 门禁）
python3 tools/check_localization.py

# 迁移基线（当前仓库尚未建 catalog 时）
python3 tools/check_localization.py --allow-no-catalogs

# 机器可读
python3 tools/check_localization.py --format json
python3 tools/check_localization.py --json
# 可选：--root . --glossary docs/hermes-integration/zh-Hans-glossary.json
#       --source-language zh-Hans --allowlist <json> --strict
```

### 4.2 能力

1. **Swift 源码扫描**：识别 `Text/Button/Label/Toggle/Picker/Section/NavigationLink/TextField/...` 字面量、`.navigationTitle/.alert/.confirmationDialog` 等 modifier、`String(localized:)`、`NSLocalizedString`、`LocalizedStringKey`、`LocalizedStringResource`、`String(format:)`、`Text(verbatim:)`。忽略注释、日志上下文、URL/路径、代码标识符、协议字段和 `keepEnglish`/`--allowlist`；中文字面量作为迁移 warning，未在 catalog 的英文字面量为 error；`Text(verbatim:)` 自然语言、缺失显式本地化 key 为 error。
2. **`.xcstrings` 校验**：`sourceLanguage` 匹配（默认 zh-Hans）；每个非 `shouldTranslate=false` 的 key 有非空 `zh-Hans`；纯英文/未解释英文 error；占位符类型/数量对比（en 或 zh-Hans 源；复数按类别匹配）；`%n$` 位置参数合法性；缺失 plural `other` error；重复 JSON key error；`state != translated`、禁止术语、混合未解释英文 token 为 warning。
3. **覆盖率**：`coverage.total`（可翻译 key 数）、`translated`、`missing`、`exempt`（`shouldTranslate=false`）、`percent`、`hardcoded` 分类（`english`/`cjk`/`dynamic`/`other`）、`localized_literals`；JSON 与 text 均输出。
4. **退出码**：0 无 error；1 有 error（缺 zh-Hans、空值、未解释英文、占位符/复数/重复/sourceLanguage、硬编码英文、verbatim 自然语言、缺失 lookup key、无 catalog；`--strict` 时 warning 也算 error）。
5. **配置**：`--root`、`--glossary`、`--format text|json`、`--source-language`、`--allowlist`（`{"strings":[...],"regex":[...]}`）、`--allow-no-catalogs`、`--strict`。

### 4.3 100% 覆盖率定义（CI 门槛）

**一个 target 达到 100% 中文覆盖，当且仅当**：
- 所有非 `shouldTranslate=false` 的 key 有 `zh-Hans` 值，非空、非未解释英文、无占位符/复数缺失、无重复 key、`sourceLanguage` 正确；
- 该 target 的 Swift 源码无 `hardcoded_english`、无自然语言 `Text(verbatim:)`、无 `String(localized:)`/`NSLocalizedString` 缺失 key；
- `hardcoded_cjk` 为 0（迁移完成后；迁移期允许 warning，但不得作为发布门禁通过）；
- 所有 target（主 App、模块、Live Activity/Widget、Share Extension、App Intents、Notification Service Extension、InfoPlist）各自通过检查；不能只查主 App；
- 通知/审批/错误等动态文案遵守 §5/§6，不出现“界面中文、锁屏英文”。

**CI 接入（由集成者执行，本任务不改 workflow）**：
- 资源落地后，在 `ios/run-core-tests.sh` 或独立 CI job 增加 `python3 tools/check_localization.py --format json`；非零退出阻断合并。
- 迁移期可先跑 `--allow-no-catalogs --format json` 作为基线；一旦首个 catalog 合入，去掉 `--allow-no-catalogs`，逐 target 把 warning 清零。
- PR 门槛建议：error 0；新增 `--strict` 可按团队节奏启用；每次修改术语表需同步跑 `python3 -m unittest discover -s tools/tests -v`。

### 4.4 例外白名单流程

1. 优先在术语表 `keepEnglish` 增加条目（写清分类、owner、理由），不要加宽检查器代码里的通用正则。
2. 仅单个 key 例外：使用 `shouldTranslate=false` 并写 PR 说明；不得用于句子/按钮/错误提示。
3. `--allowlist` 仅用于临时迁移/实验，不作为长期生产配置；合入前应迁移到术语表。
4. `Text(verbatim:)` 只用于白名单内的标识符/工具名/模型名/产品名；自然语言一律 catalog。
5. 用户数据、模型/插件生成内容、LLM 回复、命令/路径、日志/诊断原文永远不做翻译例外到 UI 静态文案；如需展示，保留原文并折叠详情。
6. 任何例外不得用于规避“缺 zh-Hans/占位符错误/重复 key”等硬错误。

## 5. 推送 / 通知语言契约（E2E 关键）

- **推荐方案 A（E2E 友好）**：主机在加密前的 payload 中携带稳定 `message_key`（如 `notif.approval.title`、`notif.reply.body`、`notif.delivery.title`）+ `args`（占位符参数）+ `category`（`reply/approval/clarify/sudo/secret/input/delivery/system/turn_error/credits`）+ `profile/session_id`；Notification Service Extension 解密后用 App/String Catalog 生成标题/正文；未知 key 使用通用中文兜底或内容无关提醒，绝不显示英文原文/密钥/路径。
- **备选方案 B**：设备注册 `locale`（仅语言，不传内容），主机在加密前按设备语言本地化（需要主机端维护语言表；切换语言需同步；relay 不可见无法兜底）。
- **方案 C 兜底**：解密失败/无 key/旧客户端：内容无关 alert（如“有新活动，打开 Hermes Agent 查看”），不泄露正文；锁屏无内容、无操作。
- **禁止**：把英文 title/body 发到 relay 明文预览；依赖 relay 翻译（E2E 后 relay 看不到）；依赖服务端 `display.language` 驱动 App UI；把 Desktop `surface:'desktop'` 语言包当 iOS 资源（服务端 `LocaleSurface` 只有 `core|tui|desktop`，没有 `mobile`）。
- 当前官方 connector v2.0.4 仅发送 title/body/kind 等（见 M1 审计）；`message_key+args` 是 Nexus 侧目标契约，需服务端/推送适配层实现并在真机验证；在实现前继续保持内容无关 fallback，不把英文明文当最终方案。
- 通知类别映射：Agent Replies=智能体回复；Approvals & Questions=审批与提问；Automations & Deliveries=自动化与投递；Gateway Status=网关状态；Sub-agent Completions=子智能体完成。
- 锁屏/实时活动（Live Activity）使用自己的 target 资源；Widget/Activity 文案不能引用主 App bundle 的表。

## 6. 动态内容与静态 UI 分离

- **不翻译**：agent 名、会话标题、profile 名、模型名、工具名（`terminal`、`read_file`…）、插件名、文件路径/文件名、代码块、命令、URL、LLM 回复、工具输出、日志、未知 block（`::nextsteps`/`::followups`/`::preview` 等协议指令）。
- **映射而非直译**：服务端错误码/状态码（`409 client_upgrade_required`、`401/403/404/409/429/5xx`、`turn_error` 等）→ App 内稳定 key → 中文文案；原始详情折叠显示，保留英文原文用于排障。
- **不靠英文文案判断逻辑**：状态机用枚举/错误码，不用 `status == "Working"` 之类字符串比较（检查器后续可加规则）。
- 日期/数字/字节使用系统 format style；技术单位/模型名按白名单保留。

## 7. 当前仓库扫描基线（2026-12-25，commit `c24565c`）

- 命令（真实执行）：
  - `python3 tools/check_localization.py --format text` → **FAIL (exit 1)**：4 errors（1 条无 catalog + 3 条硬编码英文）；warnings 446。
  - `python3 tools/check_localization.py --allow-no-catalogs --format json` → **FAIL (exit 1)**：3 errors；coverage `total=0, translated=0, missing=0, percent=0.0%`；hardcoded `total=449`（english=3, cjk=428, dynamic=18, other=0）；localized_literals=0；warnings=446（428 条 CJK 迁移告警 + 18 条动态字面量告警）。
  - 自测：`python3 -m unittest discover -s tools/tests -v` → **19 tests, OK**。
- 基线事实：当前 `ios/` 下**没有任何 `.xcstrings`/`.strings`/`.lproj`**；`NexusCore` 用户可见文案全部为 Swift 硬编码（中文为主）；因此“String Catalog 覆盖率”为 0%（0 个 key），不能宣称 100% 资源覆盖。
- 当前 3 条硬编码英文（已触发 error）：`ios/NexusCore/Sources/NexusCore/ProvidersView.swift:28`（`Key：\(...)`）、`:125`（`Base URL`）、`:147`（`API Key`）。
- 428 条硬编码中文 + 18 条动态拼接是迁移工作量的主要部分；其中已有术语混用迹象（如“供应商”），迁移入 catalog 后术语 lint 会给出 warning，按术语表统一（Provider→服务商）。
- 现有 `NSFaceIDUsageDescription` 在 `ios/project.yml` 中直接写中文，尚未进入 `InfoPlist.xcstrings`；资源接入时需迁移并真机验证。
- 结论：**当前基线不是“100% 中文资源覆盖”**，但现有界面绝大多数为中文直出、无英文回退；本任务建立了可执行的检查器与基线，资源迁移由后续实现任务完成。

## 8. 迁移建议（按优先级）

1. 先修 3 条硬编码英文（`Key：`→`密钥：`、`Base URL`→`基础 URL`/`Base URL` 按术语评审、`API Key`→`API 密钥`），消除英文回退。
2. 新建主 App `Localizable.xcstrings`（sourceLanguage zh-Hans）与 `InfoPlist.xcstrings`；先迁移新 Hermes 模块/新 UI（NexusHermesKit）文案，再迁移旧 `NexusCore` 页面；保留中文原文作为 key 或语义 key。
3. 新扩展（Live Activity/Widget、Share Extension、Notification Service Extension、App Intents）从一开始就用独立 catalog；一次把 target 加进 Copy Bundle Resources，避免“主 App 中文、扩展英文”。
4. 推送/通知先接 `message_key+args+category` 契约；在服务端/connector 未支持前，保持内容无关中文兜底，绝不放英文预览明文。
5. 将 `python3 tools/check_localization.py --format json` 接入 `ios/run-core-tests.sh` 或独立 CI job；迁移期允许 `--allow-no-catalogs`，首个 catalog 合入后移除；最终 error 0 且 `hardcoded_cjk=0` 才宣称 100%。

## 9. 未决问题 / 局限

- **检查器正则局限**：不做完整 Swift AST/SwiftSyntax；不解析多行字符串、raw string 的复杂插值；对 `Text(verbatim:)`/自定义 helper 的覆盖有限；后续可升级 SwiftSyntax 或补充规则。
- **未校验的 target 项**：InfoPlist 的 usage description 目前不在检查器内（需 `InfoPlist.xcstrings` 专项检查/构建后校验）；App Intents/Shortcuts 与 Widget target 的资源漏配未被自动发现；尚未校验 `knownRegions`/`developmentRegion` 配置。
- **未校验 en 目标**：当前只强制 zh-Hans（源）；未来加 en 时需补“en 覆盖/占位符一致”检查，并决定是否切换 sourceLanguage。
- **服务端/推送**：`message_key+args` 契约尚未在服务端/connector 实现；官方 connector 当前仍是 title/body；需要在 M5/服务端任务中落地并用真机验证锁屏/来源/审批推送。
- **术语表冻结**：`Face ID` 保留 vs“面容 ID”、`Base URL`/`API Key` 等少量技术标签仍需产品/母语审校；`forbidden` 目前为 warning，是否升级为 error 需团队决定。
- **基线范围**：本次只扫描 `ios/**/*.swift` 与 `ios/**/*.xcstrings`；未扫描 `ios/project.yml`/Info.plist/其他非 Swift 源（如未来的 `.strings`）。
- **未做真机**：无 Xcode/真机验证；权限弹窗、扩展资源加载、通知/Live Activity 文案需 M5 真机验收。

## 10. 合并说明

- 仅新增/修改：`tools/check_localization.py`、`tools/tests/test_check_localization.py`、`docs/hermes-integration/LOCALIZATION.md`、`docs/hermes-integration/zh-Hans-glossary.json`；未改 `ios/`、`project.yml`、workflow、其他 worker 文件、master。
- 与资源实现任务（修改 `ios/`、`project.yml`）无文件冲突；集成者需在本分支合并后接入资源与 CI 命令。
- 术语表检查器共用：检查器读取 `keepEnglish`（产品/技术/代码标识符/命令/错误码/路径）作为白名单、`forbidden` 作为 warning；不要直接改检查器硬编码来绕过术语评审。
