# 03 · 验收用例（Given / When / Then）

- 数据：只用合成数据；不接生产、不输出真实 token/消息；测试服务器/会话名用 `NHK-UI-TEST`。
- 优先级：**P0** 核心对话闭环；**P1** 会话管理/能力/设置；**P2** 语音/附件/通知/实时活动。
- 断言以“用户可见 + 可观测状态”为准；UI 不得复制 core 状态或伪造进度。

## 1. P0（核心对话闭环）

| ID | Given | When | Then（验收断言） |
|---|---|---|---|
| P0-01 | 已配置服务器且已认证；首次打开 Hermes | 进入 `HermesWorkspaceView` | 先显示 `loading.sessions`；成功后显示会话列表；无假会话/假在线；状态来自 `statusStream` |
| P0-02 | 服务器可用但无会话 | 打开会话列表 | 显示 `sessions.empty.title/description` + 新建按钮；不显示空白页/假加载 |
| P0-03 | 服务器不可达 | 打开列表 | 显示 `sessions.loadFailed` + 重试；点击重试会再次调用 `refreshSessions`（可用 mock 计数断言），不是只关 banner |
| P0-04 | 列表有会话 | 点“新建” | 调用 `createSession`；成功后 push 会话页，`activeSessionID` 为新会话；失败保留列表并显示 `sessions.new.failed`；不出现空标题的幽灵会话 |
| P0-05 | 列表有历史会话 | 点会话行 | 调用 `switchSession`/`resumeSession`；显示 `loading.messages`；消息来自 `MessageStore`；不覆盖其他会话状态；返回列表后仍可再次打开 |
| P0-06 | 会话 idle | 输入文本并点发送 | 立即出现乐观 user 行（`status=pending`）；发送按钮进入发送态；服务端 ack 后状态变 `sent`；同一 `submission_id` 不重复；不显示假“已送达” |
| P0-07 | 发送时网络断开/服务端拒绝 | 发送失败 | user 行 `failed` + `chat.notDelivered`/`chat.sendFailed` + 重试；点重试复用同一 `clientMessageID`/`submissionID`；成功后不出现第二个气泡；失败行不永久钉住 |
| P0-08 | 发送成功 | 服务端流式返回 `message.start/delta` | assistant 行从 `streaming` 逐步更新；仅来自事件；文本不重复/不跳段；完成时 final 与 interim 不重复；`turnState` 从 streaming→completed |
| P0-09 | 正在生成/工具运行 | 点 Stop | 调用 `stop`；`turnState` 进入 stopping→interrupted/stopped；assistant 保留已生成文本并显示 `chat.interrupted`；后台任务/子 agent 仍运行；不显示“已停止”直到服务端确认（或 core 回滚） |
| P0-10 | Stop 请求失败（网络/服务端拒绝） | 点 Stop 后失败 | `turnState` 回滚到之前状态；显示 `chat.stop.failed` + `chat.stop.retry`；不能显示已停止；Retry 仍绑定同一 turn |
| P0-11 | turn 正在运行；用户发送第二条消息且服务端返回 queued | 发送 | 第二条 user 行 `queued`；显示 `chat.queued`/`chat.queued.count`；不打断当前回复；当前 turn 完成后按序进入下一轮；`cancelQueued` 仅在有 admissionID 时可用 |
| P0-12 | turn 正在运行 | 点“引导”并发送 | 调用 `steer`；ack=redirected 显示 `chat.steer.redirected` 并保留当前流；ack=queued 显示 `chat.steer.queued`；失败 `chat.steer.failed`；不产生重复 user 气泡 |
| P0-13 | turn 正在运行 | 点“打断并重定向” | 调用 `redirect`；ack=redirected 后当前流封口并开始新回复；失败回滚并提示；不把旧 turn 的 delta 写入新回复 |
| P0-14 | user 消息有 `serverMessageID`；服务端支持 rewind | 编辑并重发 | 先 `mutateSession(operation:"rewind", target_message_id)`，成功后发送新文本；撤回的回复消失；失败显示 `chat.editResend.failed`；服务端不支持时显示 `chat.editResend.unsupported`，不本地伪造撤回 |
| P0-15 | 一条 assistant 消息有多个 `ToolCallState` | 查看/展开 | 时间线显示工具名/阶段/摘要/耗时；`generating` 不显示成真实工具行；`running` 有系统进度；展开显示 args/result/error；折叠后仍可看到摘要 |
| P0-16 | 工具 `phase=failed` | 查看工具行 | 显示 `tool.failed` + `tool.failed.note`；**不显示“已完成”**；有“让智能体重试”；点击只发送新消息请求重试（`tool.retry.hint`），不重复调用原工具 |
| P0-17 | 有待审批 `PendingInteraction`（canonical 或 legacy） | 点“允许一次” | 调用 `answerApproval(choice:"once")`；提交中禁用按钮；成功后卡消失；工具行/会话状态更新；不重复提交；失败显示 `approval.failed` 并保留卡 |
| P0-18 | 待审批；用户拒绝或等待超时 | 点“拒绝”/等待到期 | 拒绝调用 `answerApproval(choice:"deny")`；超时由 ticker 标 `timedOut`，显示 `approval.timeout.description`，**不自动回答**；卡不残留为可操作 |
| P0-19 | 两个客户端同时看到同一审批 | A 先回答，B 后回答/收到 settled | B 的卡消失并显示 `approval.alreadyResolved`（或静默）；B 再点不会成功；不出现双回答/错误卡永久残留 |
| P0-20 | 有待追问 `PendingInteraction`（单题） | 选择选项并提交 | 调用 `answerClarify`；提交中显示 `clarify.submitting`；成功后卡消失；不把问题文本当回答；失败保留卡 + `clarify.failed` |
| P0-21 | 追问多题/多选/可跳过 | 多选、填空、跳过 | 多选提交为数组；自由文本按 qid 提交；跳过走 `outcome:"skipped"`，不伪造回答；未答必答题不提交；卡状态正确 |
| P0-22 | 网络在线，服务端不可达 | 打开根/会话 | 顶部只显示服务器不可用（`error.server.unreachable`）+ 重试/诊断；**不显示“网络不可用”**；不显示“生成中”；已加载消息保留 |
| P0-23 | 服务端可用，网络离线 | 打开根/会话 | 顶部只显示 `error.network.offline`；不显示“服务器不可用”；已加载消息仍可查看；发送失败保留草稿/消息，不假成功 |
| P0-24 | 会话 A 正在生成，用户切到会话 B | 切换 | A 继续在 core 中运行；B 显示自己的消息/状态；A 的 delta 不进入 B；切回 A 仍显示进行中/结果；草稿按会话隔离；`switchSession` 不取消 A |
| P0-25 | 会话 A 有后台任务/子 agent，当前 turn idle | 查看列表/会话；点 Stop（当前 turn 不运行） | 后台徽标/完成卡显示后台状态；不把 A 标成生成中；Stop 不取消后台（若当前无 turn，Stop 不出现或禁用）；后台完成后出现 `chat.background` 卡/通知 |
| P0-26 | 小屏 + 键盘弹出 + 多行输入 | 输入 5 行并点发送 | 输入框不被键盘遮挡；列表自动滚到底（若原本在底部）；发送按钮可见；不自动发送半截草稿；旋转/横屏仍可操作 |
| P0-27 | 用户上滑阅读历史；新消息到达 | 新消息/流式更新 | 不强制滚底；显示 `chat.scrollToBottom`/`chat.newMessages`；点按钮滚到底；用户回到底部后恢复跟随 |
| P0-28 | 同一消息因重连/重放被重复投递 | 重连/刷新 | 只显示一条消息；工具行不重复；最终回复不重复；`MessageStore` 的 `clientMessageID/submissionID/serverMessageID` 去重生效；UI 不 append 重复项 |
| P0-29 | 网络断开、工具长时间静默、服务端无事件 | 观察界面 | 不显示无依据百分比/假计时；工具/生成状态只由 core 事件驱动；断线显示重连/离线；不把“连接断开”显示成“生成中” |
| P0-30 | 任何错误（发送/加载/工具/审批/诊断） | 点“重试” | 重试真实调用对应 core 方法（`send`/`loadTranscript`/`refreshSessions`/`diagnostics`/`answerApproval` 等）；不是只隐藏错误；成功后会更新状态；重复点击有防抖/单飞 |
| P0-31 | 断线后恢复；服务端有缺失事件/重放窗口 | 回前台/重连 | 显示重连/同步状态；`session.resume` 后补齐 `inflight/queued/open_requests`；不重复/不丢；完成后显示 `chat.reconnected.reconciled`（一次性）；`replay_gap` 触发权威刷新 |
| P0-32 | 断线期间有审批/追问；重连后 | 回到会话 | 审批/追问卡恢复（`open_requests`/pending）；不出现“未送达”而无法回答；已由其他端处理的卡消失；超时卡显示超时状态 |
| P0-33 | 首次打开无消息/无会话，或离线打开已缓存会话 | 查看空态 | 空态文案正确；离线时显示 `chat.empty.offline`/`chat.offlineBanner`；不显示假消息/假加载；重试入口可用 |
| P0-34 | 后台任务完成事件到达 | 当前会话/列表 | 显示后台完成卡/徽标（`chat.background`），不冒充当前 turn 的 assistant 文本；不重复通知；点开可见内容/任务 ID（动态） |
| P0-35 | 审批/追问卡存在时切换会话再切回 | 切换 | 卡仍在原会话（`pendingBySession`）；不在其他会话显示；不丢卡、不重复卡；`needs you` 徽标正确 |
| P0-36 | 连接横幅多个条件同时满足（网络离线+服务端 unknown+有缓存） | 打开页面 | 横幅只显示最高优先级（网络离线），不堆叠多个“离线/不可用/重连”；诊断页可看全部六态；不混用生成/工具状态 |

## 2. P1（会话管理 / 能力 / 设置）

| ID | Given | When | Then |
|---|---|---|---|
| P1-01 | 会话列表有标题；本地/服务端可搜 | 输入关键词 | 本地过滤即时；服务端搜索显示 `searching`，结果合并/去重；无结果显示 `sessions.search.noResults`；失败保留本地结果 + 错误 |
| P1-02 | 会话存在 | 重命名 | 调用 `renameSession`；成功后列表/会话标题更新；失败 `sessions.rename.failed`；空标题不允许/回退 |
| P1-03 | 会话存在 | 固定/取消固定 | 调用 `mutateSession`/catalog 更新；列表分区正确；失败提示；不本地假装成功 |
| P1-04 | 会话存在 | 归档/取消归档 | 归档后默认列表隐藏；已归档筛选可见；失败 `sessions.archive.failed`；不删除数据 |
| P1-05 | 会话存在 | 删除并确认 | 二次确认；调用 `deleteSession`；成功后移除并切回列表（若 active）；失败 `sessions.delete.failed`；不误删其他会话 |
| P1-06 | 当前服务器/智能体已知 | 打开切换页 | 显示当前服务器/智能体；连接状态正确；无多服务器 API 时显示当前项 + `capability.unavailable`，不显示假服务器列表 |
| P1-07 | 多服务器/智能体 API 可用（假设） | 切换服务器/智能体 | 切换中显示请求态；成功后列表/会话刷新；失败 `servers.failed`/`servers.switchFailed`；不清空草稿/不丢会话 |
| P1-08 | 连接诊断可读 | 打开诊断 | 六态分别显示；route/ready/capabilities/watermarks/pending/attached/lastError 正确；不显示 token/ticket/消息正文 |
| P1-09 | 诊断数据存在 | 点复制诊断 | 复制内容只含脱敏字段；显示 `diagnostics.copied`；不复制原始 `readyPayload` 全量/消息正文 |
| P1-10 | 模型目录可用（假设） | 选择模型/推理强度 | 调用 `setSessionModel`/`setSessionReasoning`；保存中禁用；成功后会话摘要/模型更新；失败 `settings.model.saveFailed`；目录不可用显示 `capability.unavailable`，不假列表 |
| P1-11 | Skills API 可用（假设） | 启用/禁用/安装/卸载 | 行内操作态；成功后列表更新；失败 `skills.toggleFailed`；空态/加载/错误正确 |
| P1-12 | MCP API 可用（假设） | 添加/测试/启停/删除 | 测试显示 `mcp.testing`→`mcp.testSuccess`/`mcp.testFailed`；保存/删除失败提示；不伪造测试成功 |
| P1-13 | 插件 API 可用（假设） | 启用/更新/移除 | 操作中状态；更新可用标记；失败 `plugins.toggleFailed`；不显示假“已更新” |
| P1-14 | 定时任务 API 可用（假设） | 暂停/恢复/立即运行/删除 | 调用对应 API；状态 pill 更新；失败提示；不把定时任务当当前会话生成 |
| P1-15 | 长会话（>120 消息） | 打开/上滑 | 先加载最近一页；上滑加载更早；保持滚动位置；不一次性渲染全部；失败可重试 |
| P1-16 | 多个会话同时运行/待处理 | 查看列表 | 每行 running/needsYou 来自 core 状态；不把单个全局状态复制到所有行；待处理计数正确 |
| P1-17 | 设置页能力缺失 | 打开设置/子页 | 显示 `capability.unavailable.*` 或隐藏入口；不显示假数据/假成功；可重试/返回 |
| P1-18 | 记忆/服务商/API key/配置文件（可选） | 打开 | 只读/空态/错误明确；不在日志/UI 显示密钥值；依赖 core 未实现时标注 |

## 3. P2（语音 / 附件 / 通知 / 实时活动）

| ID | Given | When | Then |
|---|---|---|---|
| P2-01 | 麦克风权限已给；Live voice 服务可用（假设） | 开始/结束实时语音 | 显示连接/聆听/思考/播放状态；结束释放；失败 `voice.live.failed`；锁屏/后台行为按真机确认，不假保持 |
| P2-02 | 麦克风权限已给 | 录制语音消息并发送 | 显示录音时长/停止/取消；发送后显示转写中/失败/播放；不把录音文件路径/内部标记显示到气泡 |
| P2-03 | 键盘听写可用 | 中文听写 | 听写文本进入 composer；不自动发送；失败/权限提示；标点/纠错按系统/服务端实际 |
| P2-04 | 相册/相机/文件权限 | 选择附件 | 显示附件 chip/大小/移除；上传进度；取消/失败可重试；不重复附件 |
| P2-05 | 附件上传失败 | 重试/移除 | 失败提示 `attachments.uploadFailed`；重试不重复挂载；移除后发送不带该附件 |
| P2-06 | 系统分享入口（若支持） | 从其他 App 分享 | 进入 Hermes 分享目标/会话选择；失败提示；未支持时不在 App 内伪造入口 |
| P2-07 | 通知权限未给 | 打开通知设置 | 显示 `permission.notifications.*` + 打开系统设置；不显示假“已开启” |
| P2-08 | 通知权限已给；类别开关可用（假设） | 切换类别/来源/发送测试 | 调用对应 API/持久化；测试显示成功/失败；不伪造推送；E2E/锁屏说明可见 |
| P2-09 | 设备支持 Live Activity（假设） | 启用/关闭 | 仅显示 counts/times/keyed ids 的说明；不支持显示 `notifications.liveActivity.unsupported`；不显示消息正文 |
| P2-10 | Device Access 冲突未解决 | 打开设置 | 不显示可操作页面/开关；显示待确认说明或隐藏；不把 Desktop `device_bridge` 当手机权限 |

## 4. 自动化/回归建议

- 用 `NexusHermesKit` 的 mock/fake transport 注入事件序列；UI 层用 `HermesWorkspaceModel` 单测 + ViewInspector/快照（若引入）验证文案/状态；真机补键盘、VoiceOver、APNs、Live Activity、麦克风、分享扩展。
- 每个 P0 用例至少一个断言“没有假进度/没有重复/没有混用六态”；错误用例必须验证重试调用真实 API。
- 测试数据只用 `NHK-UI-TEST`；不得使用真实 token/会话/消息；日志/截图脱敏。
