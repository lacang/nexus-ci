# 待验证问题清单（截至 2026-12-25）

- 状态：`[ ]` 未验证；`[x]` 已验证并写结论；`[~]` 部分证据/需复查。
- 优先级：**P0** 影响是否可用/是否上线中文/是否与官方文案冲突；**P1** 影响体验一致性；**P2** 优化/边缘。
- 每条给出：当前公开证据 → 为什么重要 → 怎么验证（对应 `04` 测试 ID）。

> 来源代号同 `01-feature-matrix.md` 文末索引：`[M]` Mobile 文档、`[AUTH]` Webapp Auth、`[AS]` App Store、`[IT]` iTunes Lookup、`[TOOLS]`/`[TREF]` 手机访问工具、`[LANG]` Language Packs、`[CONFIG]` Configuration、`[SESS]` Sessions、`[DESKTOP]` Desktop、`[REL-x]` Release、`[GH-编号]` 公开 Issue。

- 公开 Issue 会变化；本文引用仅代表 2026-12-25 的快照。

## P0（必须先有结论）

### Q0-1 移动端到底有没有 i18n/简体中文？
- 当前证据：App Store `languageCodesISO2A=['EN']`，Languages=English；#148341（open）称移动端无 i18n、Settings 无 Language；#171322（closed）称无 zh-Hans/zh-Hant；官方 `[LANG]` 只覆盖 CLI/TUI/Desktop。
- 影响：决定汉化是“新增资源层”还是“打开开关”；也影响 App Store 元数据与 CN 区策略（CN 区不可售）。
- 验证：P0-01 / P0-16。检查 Settings 是否有 Language、系统切简体中文后 App 是否中文、系统权限弹窗/分享扩展/Siri/通知是否中文。
- 待确认：是否有隐藏的本地化（如随系统语言自动切换）；是否存在 `zh-Hans` 资源但未在 App Store 元数据列出（#174076 的俄语界面引用有歧义，不能作为证据）。

### Q0-2 通知内能否直接审批/回答？锁屏是否无操作？
- 当前证据：App Store 写“reply or approve from the notification”；`[M]` FAQ 写 iOS 锁屏/密钥不可用时“无内容、无操作”；#172427（open）请求“无需打开 App 回答审批/提问（含 Apple Watch）”；#174503 报告 smart-approval 无推送、命令超时；#157800 报告 gateway-hosted 会话审批推送无法在 mobile 回答。
- 影响：直接决定“审批体验”是否成立；也是与官方文案的冲突点。
- 验证：P0-10 / P0-11：触发审批 → 锁屏/解锁分别看通知按钮；点通知进 App 是否有待审批卡；不点推送、直接进会话能否看到；超时后状态；Apple Watch（若有）。
- 待确认：App Store 文案是否指“解锁状态下通知可操作”；审批推送是否只在某些模式/版本生效。

### Q0-3 审批/追问的提醒是否可靠？断线/杀进程后是否保留？
- 当前证据：`[M]` 有 Approvals & Questions 类别；#174503 无推送；#144159 重连中 clarify 变 undelivered；#171318 已答 clarify 历史丢失；#149743 clarify 前文本不显示（Android）。
- 影响：审批/追问是“需要你”的关键路径，丢了会卡住任务或超时失败。
- 验证：P0-10：触发后 Don't 点推送，杀 App/重连/等 1 分钟再进；看会话里是否还有卡；回答后是否进历史；超时是否明确。
- 待确认：服务端是否对审批/追问做离线队列/重放；iOS 推送失败时是否有 Inbox 兜底。

### Q0-4 Device Access 到底启用了吗？16 个工具是否可用？
- 当前证据：**官方文档冲突**：`[M]` FAQ 说 Calendar/Health 等“not currently enabled”；`[TOOLS]`/`[TREF]` 说 connector 0.23.6+ 默认安装、16 个 `mobile_device` 工具、按 agent 授权、Reminders iOS only；`[REL-1.0.0]` 说默认 connector 含 push + calendar/reminders/health/location 工具；公开 Issue 显示 App 有 Device Access 设置/配对（#147777、#175428 附近）。
- 影响：是否能把“手机日历/提醒/健康/位置”作为卖点；是否需要修改官网/FAQ；权限隐私评审。
- 验证：P0-15 / P1-03：找 Device Access 入口；授权 Calendar/Reminders；让 agent 调 `mobile_calendar_events`/`mobile_reminders_list`；撤销后是否立即失效；检查 `hermes plugins list` 与 connector 版本；看 `[TOOLS]` 16 工具是否都注册。
- 待确认：FAQ 是否过期；是否只在某些版本/平台启用；Health/Contacts 是否需要额外审核。

### Q0-5 移动端有没有会话搜索？
- 当前证据：服务端有 FTS5、`session_search` 工具（`[SESS]`/`[TOOLS]`）；Desktop 有会话搜索/按 ID 搜索（`[DESKTOP]`）；移动端没有官方说明，公开 Issue 也未见明确证据；#175205 提到 session-list filters，不是搜索。
- 影响：用户清单明确要求“会话搜索”；若没有，是 M1 功能缺口。
- 验证：P0-05：首页/会话列表顶部找搜索入口；输入标题/内容/ID；看范围（当前 agent/全部实例）与结果跳转。
- 待确认：是否只能通过问 agent（`session_search`）间接搜索，而非 UI 搜索。

### Q0-6 Markdown 表格/代码块/LaTeX/Mermaid/HTML/插件块渲染到什么程度？
- 当前证据：公开 Issue #173277 请求“对齐 WebUI/Desktop 与 Mobile 的 Markdown 渲染”；#174644 提到 Android 隐藏 tool/thinking 后黑屏；#156814 图片渲染在末尾；#172311 旧图片变占位文本；#171433/#171349 `::nextsteps`/`::followups` 原样显示；#158818 `::preview` HTML 只显示文件 chip；#147642 请求内联 HTML/图表。
- 影响：用户清单要求表格/代码块/Markdown；渲染差异会影响阅读与复制。
- 验证：P0-07 / P1-10：一条消息同时包含表格、长代码、公式、Mermaid、图片、链接、嵌套列表；隐藏 tool/thinking；长会话；复制纯文本。
- 待确认：表格是横向滚动还是截断；代码高亮/复制是否含围栏；公式是否渲染；未知 block 是否降级。

### Q0-7 工具调用“真实过程”能看到多少？
- 当前证据：`[DESKTOP]` 流式工具输出；公开 Issue #174644（Android 可关闭 tool calls/thinking）、#158390（Live Activity “Thinking · 0 tools”）、#172821（语音气泡露出 server 路径/MEDIA/@file/Attached Context）。
- 影响：用户明确要求“工具调用真实过程”；同时要防止泄密/黑屏。
- 验证：P0-09：工具名/参数/结果/耗时/错误是否可见；默认展开还是折叠；隐藏后是否还能看消息；敏感路径/token 是否显示；长工具输出是否卡。
- 待确认：iOS 是否有显示开关；是否所有工具都展示；审批中的工具是否显示“等待审批”。

### Q0-8 后台/锁屏/重连时任务是否继续，状态是否对账？
- 当前证据：`[CONFIG]` `ws_orphan_activity_stale_s` 默认 600s，客户端缺席但健康 turn 继续；公开 Issue #160581（完成仍 running/计时）、#173184（Android stale timer）、#174478（Bots 空闲仍 Working）、#154556（语音后停在 thinking，点 Stop 才见回复）、#165076（重连后麦克风 permission_denied）、#161128（iPhone↔iPad 不刷新）。
- 影响：核心“手机离开也不丢任务”的承诺是否成立。
- 验证：P0-08 / P0-12：长任务锁屏/后台 20–60 秒；杀 App；飞行模式 10 秒；回来是否继续/补齐/重复；Working 是否及时停；Live Activity 是否收尾。
- 待确认：服务端是否真的在客户端离线时继续（取决于 gateway 是否被系统杀掉）；iOS 后台限制对 Live voice/录音的影响。

### Q0-9 多服务器/多实例是否真的可用？第二台服务器 agents 是否会丢？
- 当前证据：App Store 宣称多机同列；#172707（close，请求会话列表显示实例名）；#175740（open，首页无连接状态）；#171838（open，iOS 第二台自建服务器的 agents 不在主列表，但设置页能开）；#171519（群聊同名 profile 合并）。
- 影响：用户清单第一项“多服务器”。
- 验证：P0-04：两台自建（同名 profile）；看主列表、设置页、会话列表、群聊；切换/离线/重连；记录实例名。
- 待确认：是 UI 缓存/过滤 bug 还是设计限制；Cloud+自建混合是否同样。

### Q0-10 分享入口（iOS Share Sheet）到底有没有？能否选目标会话？
- 当前证据：App Store 宣称可从其他 App 分享链接/照片/视频/文件给任意 agent；#172193（open）请求 iOS Share Extension 在分享表单列出 Hermes；#171322 称 Android 分享只能落 Bot Chat，不能选会话/新建；#173565 请求 iOS 输入框粘贴图片。
- 影响：用户清单“图片/文件/音频”与日常分享体验。
- 验证：P0-14：从 Safari/照片/Files 分享；看是否有 Hermes、能否选会话/agent/新建；分享后落到哪；冷启动/未登录。
- 待确认：App Store 的“share”可能指自定义“Open in”/分享链接到 App，而非系统 Share Extension。

### Q0-11 语音/STT/TTS 实际依赖什么？中文可用吗？
- 当前证据：`[AS]` Live voice + 语音消息；`[VOICE]`/`[TTS]` 服务端；公开 Issue #171603（语音消息不自动转写，除非 ChatGPT 登录；stt.provider 未被使用）、#171166（Android 语音消息变文件，不走 STT）、#174463（iOS 插件 TTS 无声）、#171657（中文听写标点/纠错）、#171636（听写语言独立）、#175031（Android 锁屏/后台 Live voice）。
- 影响：中文语音输入/对话是用户清单明确项；若依赖 ChatGPT 账号/英文 STT，中文体验打折。
- 验证：P0-13：Live voice/语音消息/键盘听写三条路径；中文；标点；是否自动转写；STT provider 配置；TTS/Listen；锁屏/后台；权限拒绝。
- 待确认：iOS 是否支持后台 Live voice；中文听写用的是系统还是服务端；转写语言是否可独立设置。

### Q0-12 首次连接失败的真实错误与恢复路径？
- 当前证据：`[M]` 只列排障清单；公开 Issue #174900（Caddy+Authelia 308/302）、#175200（Android Caddy forward_auth+Authelia 超时）、#172526（OAuth callback 重复）、#171887（不调 native refresh）、#174926（signed-out 假状态）、#175253（OIDC redirect_uri 未编码 403）。
- 影响：首次连接是转化关键；中文用户常配 Tailscale/CF/反向代理；错误若含英文/模糊会卡死。
- 验证：P0-02/P0-03：带端口、错误 host、取消 OAuth、OAuth 回调失败、token 过期、代理错误；记录错误文案与恢复按钮。
- 待确认：App 是否区分网络/服务端/认证/版本错误；是否提供“查看排障”而不只是“失败”。

### Q0-13 中文/本地化资源覆盖边界（通知、Widget、Siri、权限、商店）
- 当前证据：移动端无 i18n（Q0-1）；官方 `[LANG]` 不覆盖 Mobile；Live Activity 在独立 Widget 扩展；通知可能是服务端 AES 加密的英文文本；Siri/Shortcuts 有 App Intents 本地化要求；App Store 元数据仅英文。
- 影响：决定汉化工作量与验收；最容易出现半汉化。
- 验证：P0-16 + P0-11/P0-12/P1-04：切中文后看主 App/通知/锁屏/Live Activity/分享扩展/Siri/权限弹窗/App Store 页；服务端 `display.language=zh` 时看审批/通知静态串。
- 待确认：服务端是否已有 `zh` 推送文案资源；是否支持设备语言偏好；APNs 加密 payload 是否带 key+args。

### Q0-14 当前 iPhone 是否满足硬前置（iOS 26+、非 CN Apple ID、地区）？
- 当前证据：`[M]` FAQ：iOS 26.0+、iOS 版不含中国大陆；`[IT]`：minimumOsVersion 26.0；CN storefront `resultCount=0`。
- 影响：若用户 iPhone 系统 < 26 或用 CN Apple ID，无法安装/更新；测试/上线前必须确认。
- 验证：用户直接告知 iOS 版本、Apple ID 地区、App Store 是否能搜到；安装后记录版本/build。
- 待确认：iOS 26 是否可升级；非 CN Apple ID 的支付方式；CN 区是否未来开放。

### Q0-15 版本偏斜/强制升级体验
- 当前证据：#173966（open）称约 25 个移动修复在等审核，旧 App 会遇 `409 client_upgrade_required`；#171553 提到 TestFlight 与 App Store 构建差异；`[REL-1.1.0]` 2026-12-23 已发布（App 1.0 12-16）。
- 影响：自建 gateway 更新快，App 更新慢；旧 App 可能直接不可用；需要最低版本提示。
- 验证：P1-06（若有旧版/TestFlight）；看 409 提示/升级按钮；服务端能力协商；未知 block 降级。
- 待确认：官方最低 App 版本策略；是否会在启动时检查。

## P1（影响体验一致性）

### Q1-1 会话列表筛选是否持久化？空项目/cron/内部会话如何处理？
- 证据：#175205（筛选不持久）、#172851（Pinned+Working 组合）、#171199（空项目不显示、按 agent/project 不能同时看）、#172287/#172212（内部/cron 会话混入）、#171678（倒序）。
- 验证：P0-05；杀进程重开；cron 任务后看列表；空项目。
- 待确认：哪些筛选是设计的、哪些是 bug。

### Q1-2 会话行“Working/计时”是否真实？结束后是否及时停？
- 证据：#160581、#173184、#174478、#171281；`[CONFIG]` 服务端 liveness。
- 验证：P0-08；长任务/子 agent/完成后回前台；断线重连。
- 待确认：客户端是否用 session 创建时间计时；是否有重连对账。

### Q1-3 通知点击/深链是否稳定落到正确会话与消息？
- 证据：#174456（先显示上一个会话）、#174729（新回复缺失）、#174207（web 消息缺失）、#171755（群聊打开隐藏 session）、#171199（通知/Inbox 与 Desktop 不一致）。
- 验证：P0-06/P0-11；冷启动/后台/前台；群聊；多条未读。
- 待确认：是否用 session/message id；是否先 catch-up 再滚。

### Q1-4 消息失败/重试是否会产生重复或永久钉住？
- 证据：#175048（Not delivered 一直钉住）、#174886（/reload mcp 重复 Not delivered）、#161602（/compress 误报未送达）、#162899（坏附件卡死发送）。
- 验证：P0-08/P0-14；弱网；失败重试；杀进程重开。
- 待确认：幂等键与 ack 机制；失败状态清除逻辑。

### Q1-5 群聊在手机上的体验（成员/滚动/通知/同名）
- 证据：#171519（同名 profile 合并）、#171755（通知进隐藏 session）、#157389（触摸适配）、#157446（滚动回弹）、#171312（Android 滚动复位）。
- 验证：P0-04/P0-15 + P0-11；建群/成员/多 agent 轮流/通知。
- 待确认：群聊是否由 gateway 驱动（关闭 Desktop 后是否继续）；手机能否管理成员。

### Q1-6 Device Access 的权限/数据流/撤销
- 证据：`[TOOLS]` 按 agent 授权、手机权威、撤销立即取消排队并清缓存；请求 20 秒/5 分钟过期；结果进对话并发给模型；请求参数/结果 24 小时删除；`[TREF]` Reminders iOS only。
- 验证：P1-03；授权/缩小/撤销；健康/通讯录数据是否进上下文；Android 对比。
- 待确认：FAQ 与 Tools 的冲突；隐私评审是否接受“健康数据进模型上下文”。

### Q1-7 附件大小/类型/长任务超时
- 证据：#174811（42 MB 视频失败，2.9 MB 可播）、#172108（3 MB zip + Ultra thinking 5h41m 未完成）、#174464/#174463（插件 TTS Ogg/Opus 无声）、#171166（Android 语音消息变文件）。
- 验证：P0-14；分别 3 MB/10 MB+ 视频、zip、PDF、HEIC、音频；上传进度/取消/超时/重试。
- 待确认：iOS 大小上限；视频转码/首帧；长任务超时是否提示。

### Q1-8 账户/商店/订阅/恢复购买/删除账户
- 证据：`[M]` FAQ（Switch account、Restore Purchases、商店隐藏、Delete Account 7 天、订阅与 Cloud 计费分离）；#174985（连接器账号 Inactive）、#174730/#174565（Android login_id）。
- 验证：P1-08；不实际付款；检查商店隐藏逻辑、恢复购买、删除确认/取消。
- 待确认：Apple Hide My Email 导致的账户分裂；取消订阅后 Cloud 是否继续扣额度；删除账户 7 天窗口。

### Q1-9 Siri/快捷指令/控制中心/操作按钮的真实入口
- 证据：`[AS]` 明确；未找到官方文档细节；#172427 提到 Apple Watch；#158356 请求更多 Shortcuts/App Intents。
- 验证：P1-04；快捷指令里是否有 Hermes；启动到新会话/继续/实时语音；锁屏/冷启动。
- 待确认：是否有 App Intents 本地化；是否支持“开始实时语音”。

### Q1-10 通知分类/开关/来源的准确性
- 证据：#175343（system 被 relay 过滤）、#174157（webhook 回复按 Agent Replies 推送，忽略 Automations & Deliveries）、#174632（cron 推送不可靠）、#167847（source=tool/cron deliver=local 仍推）、#173725（新 profile 缺 push 凭证）。
- 验证：P0-11/P1-05；每类单独触发；关闭再开；多 profile；每实例。
- 待确认：relay 过滤逻辑；客户端开关与服务端分类是否一致。

### Q1-11 Live Activity/灵动岛的真实内容与生命周期
- 证据：`[AS]` 显示哪些 agents 正在工作；`[TOOLS]` 只带 counts/times/keyed ids；#175262（通用黄色人像，不是头像）、#158390（停在 Thinking · 0 tools）。
- 验证：P0-12；2 agent 并发；锁屏/灵动岛/展开；结束/失败/取消；点击跳转；头像/图标。
- 待确认：是否显示 agent 名（隐私说明说不显示 names/text，但 App Store 说“which agents are working”——两者需用真机核对：可能是头像/计数而非文字名）。

### Q1-12 中文日期/数字/相对时间/标点/长文案
- 证据：移动端当前无中文（Q0-1）；服务端 zh 支持（`display.language=zh`）。
- 验证：P0-16；切简体中文后看列表时间、计时、字节大小、审批/错误文案、按钮截断、动态字体。
- 待确认：服务端/客户端谁格式化；是否用系统 locale。

### Q1-13 安全边界（Face ID、E2E 预览、证书、token）
- 证据：`[AS]` Face ID；`[M]` E2E AES-256-GCM + 锁屏无内容；`[AUTH]` native bearer 隔离/fail-closed；#171495（Android 不信任用户 CA）、#159086（iOS 轮询/401 循环）、#86741（历史 token 泄漏，已关闭）。
- 验证：P0-11/P0-15；Face ID 冷启动/后台返回/App Switcher；锁屏通知；自签/用户 CA；退出登录撤销；token 不落日志。
- 待确认：通知密钥存哪里；退出登录是否清本地缓存；多账号 token 隔离。

### Q1-14 看板/Kanban 在手机上的可用性
- 证据：`[KANBAN]`；#175110（入口在 agent dashboard 的 Work 下，太深）、#99397/#87186（触屏看板）、#33358（任务详情）、#157389（触摸适配）。
- 验证：P0-15/P1-10 附近；找 Kanban 入口；看板/改状态/回答决策；与 Desktop 同步。
- 待确认：是否只是 WebView/嵌入页面；触控/安全区；入口是否值得提升为顶层。

### Q1-15 账号/实例/语言在 App Store 与真实下载中的差异
- 证据：`[IT]` 美国区 1.0，CN 区 0；App Store 页面 4.7/约 200 评分；`[AS]` 125.9 MB；`[M]` iOS 26+；#171553 TestFlight/商店构建差异。
- 验证：P1-09；US/HK/CN 三区；版本历史；语言列表；截图是否与 App 1.0 一致；TestFlight 是否另有 build。
- 待确认：是否存在 1.0.1/热修；商店版本与 repo 版本关系。

## P2（优化/边缘）

- 深色模式/主题/画布/字体（#170850 请求自定义字体；#148341 的 Look & Feel）。
- 会话倒序/列表密度/文件夹（#171678；#163341 移动视口导航）。
- 消息操作：引用/编辑/分支/重新生成/朗读（#175398 等）。
- 附件多选/一次多拍（#168643）；HEIC 已支持（v1.1.0）。
- 语音消息暂停/继续（#175481）、自动停止静音（#174708）、Live voice 背景音（#171856/#175031）。
- 中文听写标点/纠错（#171657）、听写语言独立（#171636）。
- 子 agent 状态（#173255/#171878）、cron 历史 feed（#172381）、Inbox（#171525）。
- 复制/分享/导出会话、会话搜索（若新增）。
- 通知声音自定义（#173334）、模型 fallback 通知（#172738）、订阅用量（#172977）。
- 可访问性：VoiceOver、动态字体、减少动效、对比度（当前无公开证据，需补）。
- iPad/键盘/多窗口/Handoff（#174387/#174646/#161128）。
- 安全：Android Keystore/SSH 密钥（#173738）、sudo/API key 遮罩（#175428/#173159）。
- 版本/OTA/服务端能力协商（#173966）；未知 block 降级（#171433/#171349/#171267/#172004）。

## 结论使用方式

- 真机结果回来后，把对应 `[ ]` 改为 `[x]`，在 Q 下加“验证记录（日期/设备/App 版本/结论/证据）”；若与公开 Issue 冲突，注明。
- 每条结论只引用脱敏后的日志行/截图；不要把个人账号/对话写进清单。
- P0 中 **Q0-1（i18n）、Q0-2（通知内审批）、Q0-4（Device Access）、Q0-5（搜索）、Q0-10（分享）** 是“公开资料没有定论”的五件事；没有它们，M1 功能矩阵只能停在“官方宣称”。
