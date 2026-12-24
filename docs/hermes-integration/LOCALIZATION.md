# Nexus-HermesKit 简体中文本地化规范（M4 全应用迁移完成）

- 范围：Nexus iOS App、NexusHermesKit 共享模块、Live Activity/Widget、Share Extension、App Intents、Notification Service Extension、InfoPlist/权限说明，以及推送/通知文案契约。
- 资源：术语表 `docs/hermes-integration/zh-Hans-glossary.json`；检查器 `tools/check_localization.py`；自测 `tools/tests/test_check_localization.py`。
- 当前状态（2026-12-25，主分支 `df6b566`）：旧 `NexusCore` 用户可见文案已迁移到 `NexusCore` 独立 String Catalog（650 keys）；`NexusHermesKitUI` 新 UI 为 886 keys（P1 时 849，并入 P2 后 886）；**合计 1536 keys**；全仓检查器 `exit 0`、覆盖率 100%、hardcoded 0；`project.yml` 的版本/knownRegions/UI 配置未改；InfoPlist/扩展资源为后续范围。

## 1. 结论先行：sourceLanguage 策略

**推荐：`zh-Hans` 作为 sourceLanguage / 开发语言直出中文，`en` 作为未来目标语言预留；不使用“en 源 + zh-Hans 全译”作为当前阶段基线。**

理由（按工程现状）：

1. **现状是中文直出**：`ios/NexusCore/Sources/NexusCore` 全部为用户可见中文硬编码，`ios/NexusCore/Package.swift:6` 已声明 `defaultLocalization: "zh-Hans"`；仓库无任何 `.xcstrings`/`.lproj`/英文文案源。若改成 en 源，必须先把 428 条中文硬编码全部翻成英文、再回译成 zh-Hans，属于双重改动且引入新语义风险。
2. **目标要求“无未经解释的英文回退”**：`zh-Hans` 为 sourceLanguage 时，缺失翻译只会回落到中文源文案，不会回落到 key 或英文；en 以后作为新增目标语言补齐即可。反之 en 源在当前阶段一旦 zh-Hans 漏译/构建漏资源，会直接出现英文回退。
3. **与 iOS 资源模型兼容**：String Catalog 允许非源语言目标（`zh-Hans` 源 + 未来 `en` 目标）；`CFBundleDevelopmentRegion=zh-Hans`，`knownRegions` 先 `zh-Hans`、预留 `en`。主 App、扩展、共享模块统一该策略，避免同一工程两套源语言。
4. **代价与切换门**：zh-Hans 源不利于直接复用英文原文做多语翻译；未来若产品决定英文优先，需在“英文文案完成母语审校 + zh-Hans 全译 + 检查器 `--source-language en` 全绿”后一次性把 sourceLanguage 切到 en。切换前不得混用两种 sourceLanguage。

**落地要求（后续资源接入时）**：
- `CFBundleDevelopmentRegion`/Xcode `developmentRegion` 设为 `zh-Hans`；`knownRegions = ["zh-Hans", "en"]`（en 预留）；不要把 `developmentRegion` 设为 `en`，否则缺失资源会回落到英文/key。
- 打开 `SWIFT_EMIT_LOC_STRINGS = YES`（后续工程设置；当前迁移使用显式 `CoreL10n` / `NSLocalizedString` 查找，不依赖 Xcode 自动提取）。
- `Package.swift` 的 `defaultLocalization` 保持 `zh-Hans`，不改成 `en`；`NexusCore`/`NexusHermesKitUI` 均声明 `resources: [.process("Resources")]`。
- 旧 App 迁移采用“中文原文作为 key + catalog zh-Hans 值做术语归一”的兼容策略（见 §8）；新 UI 继续用语义 key（见 §2.3）。
- 若未来加 en：每个 target 的 `.xcstrings` 同时补 `en`；检查器通过 `--source-language zh-Hans`（仍校验 zh-Hans 源）并扩展 en 检查；不要在 App 内用英文原文作为 zh-Hans 的兜底回退。
- 服务端 `display.language` 仍按 `zh-Hans → zh` 映射，**不**作为 App UI 语言开关。

## 2. 资源组织（String Catalog）

### 2.1 target 与文件

| Target | 资源（当前/规划） | 说明 |
|---|---|---|
| `NexusCore`（旧 App 主界面/模型层） | `ios/NexusCore/Sources/NexusCore/Resources/Localizable.xcstrings`（**已落地，650 keys**） | 旧 App 全部静态 UI、状态/错误/空态/模型显示文案；`CoreL10n` 通过 `Bundle.module` 查找 |
| `NexusHermesKitUI`（新 Hermes 工作区） | `ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Resources/Localizable.xcstrings`（**已落地，886 keys**） | P0/P1/P2 新 UI；同样 `Bundle.module` + `L10n` helper |
| 主 App `Nexus` | `ios/App/Resources/Localizable.xcstrings`（**当前无**） | 主 App 目前只挂 SwiftPM 依赖；App 自身未直接持有用户可见文案；如未来 App 壳新增文案再建独立 catalog |
| 主 App `Nexus` | `ios/App/Resources/InfoPlist.xcstrings`（**规划**） | `NSFaceIDUsageDescription` 当前仍在 `project.yml` 内联中文；相机/麦克风/照片/日历/健康/通讯录/定位等用途说明后续迁移并真机验证 |
| Live Activity / Widget Extension | `NexusLiveActivityExtension/Resources/Localizable.xcstrings`（**规划**） | 独立 bundle；不能依赖主 App/NexusCore 的 Localizable 表 |
| Share Extension | `NexusShareExtension/Resources/Localizable.xcstrings`（**规划**） | 分享扩展标题/说明/错误 |
| App Intents / 快捷指令 | `NexusIntents/Resources/AppShortcuts.xcstrings` 或 `Localizable.xcstrings`（**规划**） | `AppShortcut` 标题/短语/参数描述 |
| Notification Service Extension | `NexusNotificationServiceExtension/Resources/Localizable.xcstrings`（**规划**） | 解密后的通知标题/正文/动作按 key+args 本地化（见 §5） |

- **每个 target 必须把自己的 `.xcstrings` 加入该 target 的 Copy Bundle Resources**；SwiftPM target 用 `resources: [.process("Resources")]`，运行时通过 `Bundle.module`（`CoreL10n` / `L10n`）查找，不能假设 `Text("字面量")` 会去读模块 bundle。当前 `NexusCore`、`NexusHermesKitUI` 均按此方式落地；CI macOS 构建已验证资源可见性。
- 当前 `ios/project.yml` 已由 UI P1 基线声明 `developmentLanguage: zh-Hans`、`knownRegions: [zh-Hans, en]`、`CFBundleDevelopmentRegion: zh-Hans`，本任务未改 `project.yml`；`NSFaceIDUsageDescription` 仍内联中文，后续用 `InfoPlist.xcstrings`（键名与 Info.plist 原始 key 一致，如 `NSFaceIDUsageDescription`）并真机验证权限弹窗。
- 未来扩展（Live Activity/Widget、Share、App Intents、Notification Service）必须各自建 catalog 并显式加入 target 资源；不能假设主 App 表可见。
- `project.yml`/workflow 改动需单独评审；当前迁移仅改 `NexusCore/Package.swift`（加 resources）与 `NexusCore` 源文件/资源。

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

1. **Swift 源码扫描**：识别 `Text/Button/Label/Toggle/Picker/Section/NavigationLink/TextField/...` 字面量、`.navigationTitle/.alert/.confirmationDialog` 等 modifier、`String(localized:)`、`NSLocalizedString`、`LocalizedStringKey`、`LocalizedStringResource`、**`CoreL10n.string/format`**、`String(format:)`、`Text(verbatim:)`。对 Swift 字面量先做转义解码（`\n`/`\t`/`\"`/`\u{...}`）再匹配 catalog key；忽略注释、日志上下文、URL/路径、代码标识符、协议字段和 `keepEnglish`/`--allowlist`；中文字面量作为迁移 warning，未在 catalog 的英文字面量为 error；`Text(verbatim:)` 自然语言、缺失显式本地化 key 为 error。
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

## 7. 当前仓库扫描基线（2026-12-25，分支 `feat/hermeskit-l10n-app`，代码提交 `9191a3c`）

- 命令（真实执行）：
  - `python3 tools/check_localization.py --format text` → **OK (exit 0)**：
    - `coverage: total=1536 translated=1536 missing=0 exempt=0 percent=100.0%`（P2 合并前为 1499 = UI 849 + NexusCore 650；并入 P2 后 UI 886，合计 1536）
    - `hardcoded: total=0 english=0 cjk=0 dynamic=0 other=0 localized_literals=1061`
    - `NexusHermesKitUI` catalog：886/886；`NexusCore` catalog：650/650。
    - warnings **13** 条：均为技术/品牌名（SSH、Git、SideStore、AI、Cookie/CSRF/Keychain、Apple、Zero、App Groups、IPA、Chat Completions），不是硬编码或漏译；不阻断（`--strict` 下会失败，当前未启用）。
  - 自测：`python3 -m unittest discover -s tools/tests -p 'test_*.py' -v` → **31 tests, OK**（localization 21 + secrets 10）。
  - `swift package dump-package`（`ios/NexusCore`）→ `resources: [{"path":"Resources","rule":{"process":{}}}]`；`swiftc -parse ios/NexusCore/Sources/NexusCore/*.swift` → exit 0。
  - GitHub Actions macOS CI：`workflow_dispatch` run **51667031381**（ref `feat/hermeskit-l10n-app`，version 0.7.0，force=true）→ **success**（head `9191a3c`）；详见 §7.1。
- 迁移事实：
  - 旧 `NexusCore` 20 个源文件（全部用户可见中文/动态文案）迁移；新增 `CoreL10n.swift` 与 `Resources/Localizable.xcstrings`（650 keys）。
  - 原基线 449 条（428 CJK + 18 dynamic + 3 English）→ **0**；另迁移模型/错误/状态/默认标签等非扫描器覆盖的用户可见中文，合计 1061 个本地化查找点。
  - 3 条硬编码英文已处理：`Key：...` → `密钥：...`（format）、`Base URL` → `基础 URL`、`API Key` → `API 密钥`。
- 旧基线（迁移前，保留对比）：`coverage 849/849`（仅 UI catalog）；`hardcoded 449`（english=3 在 `ProvidersView.swift:28/125/147`；cjk=428；dynamic=18）；warnings 446；exit 1。
- **合并 P2 后复核（主分支 `df6b566`，2026-12-25）**：`python3 tools/check_localization.py` → **OK（exit 0）**；`coverage total=1536 translated=1536 missing=0 exempt=0 percent=100.0%`；`hardcoded total=0`；warnings 13（技术/品牌名，不阻断）；`tools/tests` 31 tests OK。`LOCALIZATION.md` §7 原 1499/849 为 P2 合并前数字，已按实际更新为 1536/886；IPA 内 `NexusCore_NexusCore.bundle` 解析 650 keys、`NexusHermesKit_NexusHermesKitUI.bundle` 解析 886 keys（run `51668637988`）。

### 7.1 CI 证据（真实执行，2026-12-25）

- Run：<https://github.com/lacang/nexus/actions/runs/51667031381> — **success**，head `9191a3cd1781b39c175beadba7c638ac17bad4ba`（ref `feat/hermeskit-l10n-app`，`workflow_dispatch`，version=0.7.0，force=true）；build job 用时 **2m28s**（`BUILD_SECONDS=138`）。
- Artifact：`nexus-0.7.0-unsigned-ipa`（id `17800458456`，zip `5,196,494` bytes，未过期）；IPA `Nexus-0.7.0-unsigned.ipa` `5,250,499` bytes，SHA-256 `13d776764421cd4a0221be1a5b2b1caf04c5cfe560a9a5e57e0f5c03bdc7f937`。
- `toolchain.txt`：`NexusSelfTest: 138/138 checks passed, failures=0`、`NEXUS_SELFTEST_EXIT=0`、`NEXUSHERMESKIT_TEST_EXIT=0`；其中 swift test 汇总行仍只取到 7 项 suite（既有 `run-core-tests.sh` grep quirk，退出码 0 证明全量通过）。
- **资源包可见性实测**：IPA 内存在 `Payload/Nexus.app/NexusCore_NexusCore.bundle/zh-Hans.lproj/Localizable.strings`（16,845 bytes，二进制 plist，650 keys），另含 `NexusHermesKit_NexusHermesKitUI.bundle/.../Localizable.strings`；实际解析确认 `基础 URL`→`基础 URL`、`API 密钥`→`API 密钥`、`密钥：%@%@`→`密钥：%@%@`、`未获取到 Base URL`→`未获取到基础 URL`。Info.plist：`CFBundleIdentifier=com.tianshu.nexus`、`CFBundleShortVersionString=0.7.0`、`CFBundleVersion=12`、`CFBundleDevelopmentRegion=zh-Hans`、`MinimumOSVersion=16.0`。
- 说明：当前 workflow 尚未执行 `tools/check_localization.py`（该检查在本任务本地真实执行 exit 0）；CI 成功验证了 macOS 编译、资源 bundle 打包、NexusSelfTest 与核心包测试，不替代本地化检查门禁。

## 8. 本次迁移映射与后续建议

### 8.1 资源与 API 结构

- `NexusCore/Package.swift`：`resources: [.process("Resources")]`；`Sources/NexusCore/Resources/Localizable.xcstrings`，`sourceLanguage=zh-Hans`，全部 `extractionState=manual`、`state=translated`。
- `CoreL10n`（`Sources/NexusCore/CoreL10n.swift`）：
  - `CoreL10n.string(_ key: String) -> String`：`NSLocalizedString(key, bundle: .module, comment: "")`
  - `CoreL10n.format(_ key: String, _ arguments: CVarArg...) -> String`：`String(format: string(key), locale: Locale.current, arguments: arguments)`
- 旧 App 采用**中文原文作为 key**（兼容迁移成本低、避免语义 key 大规模重写）；`zh-Hans` 值在 catalog 中做术语归一（如 `供应商`→`服务商`、`Key`→`密钥`、`Base URL`→`基础 URL`），`Keychain` 等技术名保留。新 `NexusHermesKitUI` 继续使用语义 key（如 `chat.placeholder`）。
- 含插值文案统一转为 `CoreL10n.format("整句 %@ 模板", String(describing: expr), ...)`；不拆分句子、不把用户数据（会话标题/模型/工具名/路径/错误详情）当 key。旧 `String(format:)` 的技术格式（`%.1f KB`/`%.2f`/`#%06x` 等）保留或经 `CoreL10n.string` 读取；自然语言 format 已入 catalog。
- `CoreL10n` 与 UI 的 `L10n` 分属两个模块 bundle；`ChatView` 同时 import `NexusHermesKitUI` 时使用 `CoreL10n` 避免名字冲突。

### 8.2 迁移覆盖与边界

- 迁移范围：`NexusCore` 全部 20 个源文件的用户可见中文/动态文案，包括视图、状态/错误/空态、模型显示辅助（`Models.swift` 的 `nexusTimeAgo`/`nexusBytes`/`nexusDuration`/`nexusOrMissing`/QA 标签/附件 Markdown 引用等）、`APIClient` 错误描述、`AppModel*` 错误/状态文案、`DesignSystem` 默认按钮/占位。
- **有意保留为非 UI 逻辑/数据，不进入 catalog**：
  - `APIClient.swift:27`：`msg.contains("解锁") || msg.contains("高风险")` 用于识别服务端错误语义，不是展示文案；
  - `Models.swift:1428`：`status != "全部"` 是过滤哨兵值，不是展示文案；
  - 品牌/技术名（`Hermes`、`DSH Server`、`Codex`、`Mac`、`MiTV`、`C152`、`P4X`、`CPU`、`PID`、`tokens` 等）保留原文；
  - 纯数据/协议字段/路径/URL/命令/模型名不翻译。
- 说明：`ProvidersView` 的 `Key`/`Base URL`/`API Key` 文案进入 catalog 后，界面展示为“密钥/基础 URL/API 密钥”；代码 key 仍保留原中文（如 `"未配置 Key"`），catalog value 归一，避免改变调用语义。

### 8.3 后续建议

1. 新增/改文案必须走 `CoreL10n.string/format`（旧 App）或 `L10n.string/format`（新 UI），并同步 catalog；禁止新增裸 `Text("中文")`/`Button("中文")`。
2. `InfoPlist.xcstrings`：把 `NSFaceIDUsageDescription` 从 `project.yml` 内联迁出，并补相机/麦克风/照片/日历/健康/通讯录/定位等；需真机验证权限弹窗中文。
3. 扩展 target（Live Activity/Widget、Share、App Intents、Notification Service）各自建 catalog 并加入资源；推送/通知按 §5 的 `message_key+args+category` 契约实现，未实现前保持内容无关中文兜底。
4. CI 接入：在 `ios/run-core-tests.sh` 或独立 job 增加 `python3 tools/check_localization.py --format json`（error 0 阻断）；`--strict` 可在清零技术名 warning（补术语表/评审）后启用。
5. 新 UI 文案继续语义 key；若未来决定 en 源，需先完成英文母语审校 + zh-Hans 全译 + `--source-language en` 检查通过，再统一切换，不能混用源语言。
6. 每 3 天上游巡检如新增 iOS 源码/权限/通知文案，评估是否需要同步 catalog/术语表；不自动升级生产。

## 9. 未决问题 / 局限

- **检查器仍非完整 AST**：正则扫描 + Swift 字面量转义解码；已覆盖 `CoreL10n.string/format`，但不解析多行/raw string 的复杂插值，也不做类型/参数个数类型检查；`String(describing:)` 参数在运行时由 `String(format:)` 校验，CI 构建/单测负责发现语法/类型问题。
- **InfoPlist/扩展尚未迁移**：`NSFaceIDUsageDescription` 仍在 `project.yml` 内联中文；Widget/Share/App Intents/Notification Service 尚无独立 catalog；检查器不会发现这些 target 的资源漏配。
- **13 条术语 warning**：SSH/Git/SideStore/AI/Cookie/CSRF/Keychain/Apple/Zero/App Groups/IPA/Chat Completions 为技术/品牌名，未加入术语表 `keepEnglish`（避免本任务越界改共享术语表）；`--strict` 目前会失败，后续由术语 owner 评审后补白名单或统一译法。
- **中文原文 key 的代价**：旧 App key 是中文，未来 en 翻译需逐 key 补 en 值；中文 key 变更会破坏查找；新增/改动尽量用语义 key。
- **动态数据/格式**：`String(describing:)` 对数字/可选值沿用 Swift 插值语义；如果未来需要本地化数字分组/日期格式，应改用 `Date.FormatStyle`/`NumberFormatter`（当前保持既有行为，避免 UI 变化）。
- **未做真机**：本机 Linux 无法编译 SwiftUI；CI 只验证 macOS 构建、NexusSelfTest、swift test；真机权限/动态字号/中文布局/通知/扩展文案仍需 M5 真机验收。
- **CI 结果**：§7.1 已回填真实 success；CI 尚未接入 `check_localization.py` 门禁，需集成者按 §8.3 添加。

## 10. 合并说明

- 本分支基于 `origin/feat/hermeskit-ui-p1`（`e46f76c`）创建 `feat/hermeskit-l10n-app`；未改 `master`、生产、`ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/**`、`ios/Modules/NexusHermesKit/Package.swift`、`ios/App/**`、`ios/project.yml`、workflow。
- 修改/新增：`ios/NexusCore/Package.swift`、`ios/NexusCore/Sources/NexusCore/**`（20 文件迁移 + `CoreL10n.swift` + `Resources/Localizable.xcstrings`）、`tools/check_localization.py`、`tools/tests/test_check_localization.py`、`docs/hermes-integration/LOCALIZATION.md`。
- 与 P2/UI 分支的隔离：不触碰 `NexusHermesKitUI` 文案/catalog，不触碰 UI `Package.swift`；合并时若 P2 同时改 `docs/hermes-integration/LOCALIZATION.md`，以本文件 + P2 变更人工合并（仅文档冲突）。
- 验证命令：`python3 tools/check_localization.py --format json`、`python3 -m unittest discover -s tools/tests -p 'test_*.py'`、`swift package dump-package`、`swiftc -parse`；CI 见 §7.1。
