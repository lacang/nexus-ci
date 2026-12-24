# 文案键清单（zh-Hans）

- 共 **739** 个 key；base=en，目标=zh-Hans；与 `mobile-ux/03-glossary-zh-hans.md` 对齐。
- 动态内容不翻译：会话标题、智能体/服务器名、模型名、工具名、路径、消息正文、工具参数/结果、错误详情、日期/数字（用格式化器）。
- 占位符：`%@`（字符串）、`%lld`（整数）、`%.1f`（小数）、`%1$@`（换序）；`%%` 是字面 `%`。
- 分类统计：导航 25、标题 16、按钮 86、标签 301、状态 96、错误 71、权限 18、通知 32、空状态 33、帮助 27、占位符 6、无障碍 28。

| Key | 中文（zh-Hans） | English (base) | 分类 | 占位符 | 备注 |
|---|---|---|---|---|---|
| `nav.about` | 关于 | About | 导航 | — |  |
| `nav.account` | 账户 | Account | 导航 | — |  |
| `nav.agents` | 智能体 | Agents | 导航 | — |  |
| `nav.apiKeys` | API 密钥 | API Keys | 导航 | — |  |
| `nav.appearance` | 外观 | Appearance | 导航 | — |  |
| `nav.attachments` | 附件与分享 | Attachments & Sharing | 导航 | — |  |
| `nav.automations` | 定时任务 | Automations | 导航 | — |  |
| `nav.configFile` | 配置文件 | Config File | 导航 | — |  |
| `nav.deviceAccess` | 设备访问 | Device Access | 导航 | — |  |
| `nav.diagnostics` | 连接诊断 | Connection Diagnostics | 导航 | — |  |
| `nav.liveActivity` | 实时活动 | Live Activity | 导航 | — |  |
| `nav.mcp` | MCP 服务器 | MCP servers | 导航 | — |  |
| `nav.memory` | 记忆 | Memory | 导航 | — |  |
| `nav.models` | 模型 | Models | 导航 | — |  |
| `nav.newSession` | 新会话 | New session | 导航 | — |  |
| `nav.notifications` | 通知 | Notifications | 导航 | — |  |
| `nav.plugins` | 插件 | Plugins | 导航 | — |  |
| `nav.privacy` | 隐私与安全 | Privacy & Security | 导航 | — |  |
| `nav.providers` | 服务商 | Providers | 导航 | — |  |
| `nav.search` | 搜索 | Search | 导航 | — |  |
| `nav.servers` | 服务器 | Servers | 导航 | — |  |
| `nav.sessions` | 会话 | Sessions | 导航 | — |  |
| `nav.settings` | 设置 | Settings | 导航 | — |  |
| `nav.skills` | 技能 | Skills | 导航 | — |  |
| `nav.voice` | 语音 | Voice | 导航 | — |  |
| `app.title` | Hermes | Hermes | 标题 | — | 产品名，不翻译 |
| `approval.title` | 需要审批 | Approval needed | 标题 | — |  |
| `approval.title.named` | 需要审批 — %@ | Approval needed — %@ | 标题 | %@ |  |
| `chat.busyMode.title` | 忙碌时发送 | Sending while busy | 标题 | — |  |
| `chat.editResend.title` | 编辑并重发 | Edit and resend | 标题 | — |  |
| `chat.queue.title` | 消息队列 | Message queue | 标题 | — |  |
| `chat.title` | 对话 | Chat | 标题 | — |  |
| `clarify.title` | 需要你的回答 | Your answer is needed | 标题 | — |  |
| `sessions.delete.title` | 删除会话？ | Delete session? | 标题 | — |  |
| `sessions.new.title` | 新会话 | New session | 标题 | — |  |
| `sessions.rename.title` | 重命名会话 | Rename session | 标题 | — |  |
| `sessions.section.archived` | 已归档 | Archived | 标题 | — |  |
| `sessions.section.pinned` | 已固定 | Pinned | 标题 | — |  |
| `sessions.section.recent` | 最近 | Recent | 标题 | — |  |
| `sessions.title` | 会话 | Sessions | 标题 | — |  |
| `tool.timeline.title` | 工具调用 | Tool calls | 标题 | — |  |
| `approval.allowOnce` | 允许一次 | Allow once | 按钮 | — |  |
| `approval.allowSession` | 允许本会话 | Allow for this session | 按钮 | — |  |
| `approval.alwaysAllow` | 始终允许 | Always allow | 按钮 | — |  |
| `approval.cancel` | 取消审批 | Cancel approval | 按钮 | — |  |
| `approval.deny` | 拒绝 | Deny | 按钮 | — |  |
| `approval.hideDetails` | 收起 | Hide details | 按钮 | — |  |
| `approval.reject` | 拒绝 | Reject | 按钮 | — |  |
| `approval.showDetails` | 查看详情 | Show details | 按钮 | — |  |
| `chat.busyMode.queue` | 排队 | Queue | 按钮 | — |  |
| `chat.busyMode.redirect` | 打断并重定向 | Interrupt and redirect | 按钮 | — |  |
| `chat.busyMode.steer` | 引导 | Steer | 按钮 | — |  |
| `chat.copy` | 复制 | Copy | 按钮 | — |  |
| `chat.edit` | 编辑 | Edit | 按钮 | — |  |
| `chat.editResend.confirm` | 撤回并重发 | Withdraw and resend | 按钮 | — |  |
| `chat.failed.dismiss` | 关闭 | Dismiss | 按钮 | — |  |
| `chat.failed.retry` | 重试 | Retry | 按钮 | — |  |
| `chat.loadOlder` | 加载更早的消息 | Load earlier messages | 按钮 | — |  |
| `chat.queue.cancel` | 取消 | Cancel queued message | 按钮 | — |  |
| `chat.queue.edit` | 编辑 | Edit queued message | 按钮 | — |  |
| `chat.queue.resume` | 继续发送 | Resume queue | 按钮 | — |  |
| `chat.queue.steer` | 引导当前回复 | Steer current reply | 按钮 | — |  |
| `chat.reasoning.hide` | 隐藏思考过程 | Hide reasoning | 按钮 | — |  |
| `chat.reasoning.show` | 显示思考过程 | Show reasoning | 按钮 | — |  |
| `chat.redirect` | 打断并重定向 | Interrupt and redirect | 按钮 | — |  |
| `chat.resend` | 重新发送 | Resend | 按钮 | — |  |
| `chat.retrySend` | 重试发送 | Retry send | 按钮 | — |  |
| `chat.scrollToBottom` | 回到底部 | Scroll to bottom | 按钮 | — |  |
| `chat.send` | 发送 | Send | 按钮 | — |  |
| `chat.steer` | 引导 | Steer | 按钮 | — |  |
| `chat.stop` | 停止 | Stop | 按钮 | — |  |
| `chat.stop.retry` | 重试停止 | Retry stop | 按钮 | — |  |
| `chat.tool.hide` | 隐藏工具调用 | Hide tool calls | 按钮 | — |  |
| `chat.tool.show` | 显示工具调用 | Show tool calls | 按钮 | — |  |
| `clarify.cancel` | 取消 | Cancel | 按钮 | — |  |
| `clarify.other` | 其他 | Other | 按钮 | — |  |
| `clarify.skip` | 跳过 | Skip | 按钮 | — |  |
| `clarify.submit` | 提交 | Submit | 按钮 | — |  |
| `common.back` | 返回 | Back | 按钮 | — |  |
| `common.cancel` | 取消 | Cancel | 按钮 | — |  |
| `common.close` | 关闭 | Close | 按钮 | — |  |
| `common.collapse` | 收起 | Collapse | 按钮 | — |  |
| `common.confirm` | 确认 | Confirm | 按钮 | — |  |
| `common.continue` | 继续 | Continue | 按钮 | — |  |
| `common.copy` | 复制 | Copy | 按钮 | — |  |
| `common.copyError` | 复制错误 | Copy Error | 按钮 | — |  |
| `common.delete` | 删除 | Delete | 按钮 | — |  |
| `common.dismiss` | 关闭 | Dismiss | 按钮 | — |  |
| `common.done` | 完成 | Done | 按钮 | — |  |
| `common.edit` | 编辑 | Edit | 按钮 | — |  |
| `common.expand` | 展开 | Expand | 按钮 | — |  |
| `common.more` | 更多 | More | 按钮 | — |  |
| `common.openSettings` | 打开系统设置 | Open System Settings | 按钮 | — |  |
| `common.refresh` | 刷新 | Refresh | 按钮 | — |  |
| `common.remove` | 移除 | Remove | 按钮 | — |  |
| `common.resume` | 继续 | Resume | 按钮 | — |  |
| `common.retry` | 重试 | Retry | 按钮 | — |  |
| `common.save` | 保存 | Save | 按钮 | — |  |
| `common.search` | 搜索 | Search | 按钮 | — |  |
| `common.send` | 发送 | Send | 按钮 | — |  |
| `common.share` | 分享 | Share | 按钮 | — |  |
| `common.skip` | 跳过 | Skip | 按钮 | — |  |
| `common.stop` | 停止 | Stop | 按钮 | — |  |
| `sessions.chooseAgent` | 选择智能体 | Choose an agent | 按钮 | — |  |
| `sessions.chooseServer` | 选择服务器 | Choose a server | 按钮 | — |  |
| `sessions.delete.confirm` | 删除 | Delete | 按钮 | — |  |
| `sessions.filter.all` | 全部 | All | 按钮 | — |  |
| `sessions.filter.archived` | 已归档 | Archived | 按钮 | — |  |
| `sessions.filter.pinned` | 已固定 | Pinned | 按钮 | — |  |
| `sessions.menu.archive` | 归档 | Archive | 按钮 | — |  |
| `sessions.menu.delete` | 删除 | Delete | 按钮 | — |  |
| `sessions.menu.pin` | 固定 | Pin | 按钮 | — |  |
| `sessions.menu.rename` | 重命名 | Rename | 按钮 | — |  |
| `sessions.menu.unarchive` | 取消归档 | Unarchive | 按钮 | — |  |
| `sessions.menu.unpin` | 取消固定 | Unpin | 按钮 | — |  |
| `sessions.refresh` | 刷新 | Refresh | 按钮 | — |  |
| `sessions.rename.save` | 保存 | Save | 按钮 | — |  |
| `sessions.search.remote` | 搜索服务器 | Search server | 按钮 | — |  |
| `sessions.searchClear` | 清除搜索 | Clear search | 按钮 | — |  |
| `tool.copyArgs` | 复制参数 | Copy arguments | 按钮 | — |  |
| `tool.copyError` | 复制错误 | Copy error | 按钮 | — |  |
| `tool.copyResult` | 复制结果 | Copy result | 按钮 | — |  |
| `tool.hideDetails` | 收起 | Hide details | 按钮 | — |  |
| `tool.result.collapse` | 收起 | Collapse | 按钮 | — |  |
| `tool.result.expand` | 展开全部 | Show all | 按钮 | — |  |
| `tool.retry` | 让智能体重试 | Ask agent to retry | 按钮 | — |  |
| `tool.showDetails` | 查看详情 | Show details | 按钮 | — |  |
| `about.build` | 构建 | Build | 标签 | — |  |
| `about.core` | 核心 | Core | 标签 | — |  |
| `about.disclaimer` | 本应用是第三方客户端，与 Nous Research 无隶属关系。 | This is a third-party client and is not affiliated with Nous Research. | 标签 | — |  |
| `about.licenses` | 开源许可 | Open Source Licenses | 标签 | — |  |
| `about.privacy` | 隐私 | Privacy | 标签 | — |  |
| `about.privacy.description` | 消息、令牌和附件不会写入日志。 | Messages, tokens, and attachments are not written to logs. | 标签 | — |  |
| `about.support` | 支持 | Support | 标签 | — |  |
| `about.terms` | 服务条款 | Terms of Service | 标签 | — |  |
| `about.title` | 关于 | About | 标签 | — |  |
| `about.version` | 版本 | Version | 标签 | — |  |
| `about.website` | 官网 | Website | 标签 | — |  |
| `account.credits` | 额度 | Credits | 标签 | — |  |
| `account.delete` | 删除账户 | Delete account | 标签 | — |  |
| `account.delete.confirm` | 7 天后生效。 | This takes effect after 7 days. | 标签 | — |  |
| `account.payAsYouGo` | 按量付费 | Pay-as-you-go | 标签 | — |  |
| `account.plan` | 套餐 | Plan | 标签 | — |  |
| `account.privacyMode` | 隐私模式 | Privacy Mode | 标签 | — |  |
| `account.restorePurchases` | 恢复购买 | Restore Purchases | 标签 | — |  |
| `account.signIn` | 登录 | Sign in | 标签 | — |  |
| `account.signOut` | 退出登录 | Sign out | 标签 | — |  |
| `account.subscription` | 订阅 | Subscription | 标签 | — |  |
| `account.switch` | 切换账户 | Switch account | 标签 | — |  |
| `account.title` | 账户 | Account | 标签 | — |  |
| `approval.access.read` | 读取文件夹 | Read folder | 标签 | — |  |
| `approval.access.readWrite` | 读写文件夹 | Read and write folder | 标签 | — |  |
| `approval.command` | 命令 | Command | 标签 | — |  |
| `approval.description` | 说明 | Description | 标签 | — |  |
| `approval.jobs` | 任务 | Jobs | 标签 | — |  |
| `approval.network` | 网络访问 | Network access | 标签 | — |  |
| `approval.risk` | 风险 | Risk | 标签 | — |  |
| `attachments.add` | 添加附件 | Add attachment | 标签 | — |  |
| `attachments.count` | %lld 个附件 | %lld attachments | 标签 | %lld |  |
| `attachments.download` | 下载 | Download | 标签 | — |  |
| `attachments.empty` | 还没有附件 | No attachments | 标签 | — |  |
| `attachments.note` | 附件会随消息发送到当前智能体。 | Attachments are sent to the current agent with the message. | 标签 | — |  |
| `attachments.open` | 打开 | Open | 标签 | — |  |
| `attachments.permission.camera` | 需要相机权限。 | Camera permission is needed. | 标签 | — |  |
| `attachments.permission.photo` | 需要照片权限。 | Photo permission is needed. | 标签 | — |  |
| `attachments.picker.camera` | 相机 | Camera | 标签 | — |  |
| `attachments.picker.cancel` | 取消 | Cancel | 标签 | — |  |
| `attachments.picker.files` | 文件 | Files | 标签 | — |  |
| `attachments.picker.paste` | 粘贴 | Paste | 标签 | — |  |
| `attachments.picker.photoLibrary` | 照片图库 | Photo Library | 标签 | — |  |
| `attachments.picker.title` | 添加附件 | Add attachment | 标签 | — |  |
| `attachments.preview` | 预览 | Preview | 标签 | — |  |
| `attachments.remove` | 移除 | Remove | 标签 | — |  |
| `attachments.save` | 保存 | Save | 标签 | — |  |
| `attachments.share` | 分享 | Share | 标签 | — |  |
| `attachments.title` | 附件与分享 | Attachments & Sharing | 标签 | — |  |
| `attachments.unavailable` | 附件不可用 | Attachment unavailable | 标签 | — |  |
| `attachments.unsupported` | 不支持的文件类型 | Unsupported file type | 标签 | — |  |
| `attachments.uploading` | 正在上传… | Uploading… | 标签 | — |  |
| `automations.delete` | 删除 | Delete | 标签 | — |  |
| `automations.deleteConfirm` | 删除这个定时任务？ | Delete this automation? | 标签 | — |  |
| `automations.empty` | 没有定时任务 | No automations | 标签 | — |  |
| `automations.enabled` | 已启用 | Enabled | 标签 | — |  |
| `automations.lastRun` | 上次运行：%@ | Last run: %@ | 标签 | %@ |  |
| `automations.loadFailed` | 加载定时任务失败 | Could not load automations | 标签 | — |  |
| `automations.name` | 名称 | Name | 标签 | — |  |
| `automations.new` | 新建定时任务 | New automation | 标签 | — |  |
| `automations.nextRun` | 下次运行：%@ | Next run: %@ | 标签 | %@ |  |
| `automations.note` | 定时任务由服务器执行，关闭应用后仍会运行。 | Automations run on the server even when the app is closed. | 标签 | — |  |
| `automations.pause` | 暂停 | Pause | 标签 | — |  |
| `automations.paused` | 已暂停 | Paused | 标签 | — |  |
| `automations.prompt` | 提示词 | Prompt | 标签 | — |  |
| `automations.resume` | 恢复 | Resume | 标签 | — |  |
| `automations.runNow` | 立即运行 | Run now | 标签 | — |  |
| `automations.schedule` | 计划 | Schedule | 标签 | — |  |
| `automations.title` | 定时任务 | Automations | 标签 | — |  |
| `chat.attachments` | 附件 | Attachments | 标签 | — |  |
| `chat.background` | 后台任务 | Background task | 标签 | — |  |
| `chat.error.detail` | 错误详情 | Error details | 标签 | — |  |
| `chat.interim` | 中间回复 | Interim reply | 标签 | — |  |
| `chat.model` | 模型 | Model | 标签 | — |  |
| `chat.reasoning` | 思考过程 | Reasoning | 标签 | — |  |
| `chat.usage` | %lld 输入 · %lld 输出 | %lld input · %lld output | 标签 | %lld %lld |  |
| `clarify.answer` | 回答 | Answer | 标签 | — |  |
| `clarify.answerCount` | %lld 个问题 | %lld questions | 标签 | %lld |  |
| `clarify.kind` | 追问 | Question | 标签 | — |  |
| `clarify.optional` | 可选 | Optional | 标签 | — |  |
| `clarify.question` | 问题 | Question | 标签 | — |  |
| `common.details` | 详情 | Details | 标签 | — |  |
| `common.unknown` | 未知 | Unknown | 标签 | — |  |
| `diagnostics.activeSession` | 当前会话 | Active session | 标签 | — |  |
| `diagnostics.attachedSessions` | 已附加会话 | Attached sessions | 标签 | — |  |
| `diagnostics.background` | 后台任务 | Background tasks | 标签 | — |  |
| `diagnostics.capabilities` | 能力 | Capabilities | 标签 | — |  |
| `diagnostics.connectionState` | 连接 | Connection | 标签 | — |  |
| `diagnostics.copied` | 诊断信息已复制 | Diagnostics copied | 标签 | — |  |
| `diagnostics.copy` | 复制诊断信息 | Copy diagnostics | 标签 | — |  |
| `diagnostics.generation` | 模型生成 | Generation | 标签 | — |  |
| `diagnostics.inFlight` | 进行中的请求 | In-flight requests | 标签 | — |  |
| `diagnostics.lastError` | 最近错误 | Last error | 标签 | — |  |
| `diagnostics.network` | 网络 | Network | 标签 | — |  |
| `diagnostics.noData` | 暂无诊断数据 | No diagnostics yet | 标签 | — |  |
| `diagnostics.pendingInteractions` | 待处理交互 | Pending interactions | 标签 | — |  |
| `diagnostics.ready` | 握手信息 | Handshake | 标签 | — |  |
| `diagnostics.reconnect` | 重新连接 | Reconnect | 标签 | — |  |
| `diagnostics.refresh` | 刷新诊断 | Refresh diagnostics | 标签 | — |  |
| `diagnostics.replayEpoch` | 重放纪元 | Replay epoch | 标签 | — |  |
| `diagnostics.route` | 协议线路 | Protocol route | 标签 | — |  |
| `diagnostics.route.canonical` | 标准模式 | Standard mode | 标签 | — |  |
| `diagnostics.route.legacy` | 兼容模式 | Compatibility mode | 标签 | — |  |
| `diagnostics.runningSessions` | 运行中的会话 | Running sessions | 标签 | — |  |
| `diagnostics.sensitiveNote` | 诊断信息不包含令牌、ticket 或消息正文。 | Diagnostics never include tokens, tickets, or message content. | 标签 | — |  |
| `diagnostics.server` | 服务器 | Server | 标签 | — |  |
| `diagnostics.title` | 连接诊断 | Connection Diagnostics | 标签 | — |  |
| `diagnostics.tools` | 工具执行 | Tools | 标签 | — |  |
| `diagnostics.unknown` | 未知 | Unknown | 标签 | — |  |
| `diagnostics.unsupported` | 当前核心版本不提供该诊断项 | This diagnostic item is unavailable in the current core version. | 标签 | — |  |
| `diagnostics.watermarks` | 会话水位 | Session watermarks | 标签 | — |  |
| `mcp.add` | 添加 MCP 服务器 | Add MCP server | 标签 | — |  |
| `mcp.args` | 参数 | Arguments | 标签 | — |  |
| `mcp.command` | 命令 | Command | 标签 | — |  |
| `mcp.delete` | 删除 | Delete | 标签 | — |  |
| `mcp.disabled` | 已禁用 | Disabled | 标签 | — |  |
| `mcp.empty` | 没有 MCP 服务器 | No MCP servers | 标签 | — |  |
| `mcp.enabled` | 已启用 | Enabled | 标签 | — |  |
| `mcp.loadFailed` | 加载 MCP 服务器失败 | Could not load MCP servers | 标签 | — |  |
| `mcp.name` | 名称 | Name | 标签 | — |  |
| `mcp.note` | MCP 服务器由服务器配置。 | MCP servers are configured on the server. | 标签 | — |  |
| `mcp.save` | 保存 | Save | 标签 | — |  |
| `mcp.test` | 测试连接 | Test connection | 标签 | — |  |
| `mcp.testSuccess` | 连接成功 | Connection succeeded | 标签 | — |  |
| `mcp.testing` | 正在测试… | Testing… | 标签 | — |  |
| `mcp.title` | MCP 服务器 | MCP servers | 标签 | — |  |
| `mcp.tools` | 工具 | Tools | 标签 | — |  |
| `mcp.toolsCount` | %lld 个工具 | %lld tools | 标签 | %lld |  |
| `mcp.url` | URL | URL | 标签 | — |  |
| `models.current` | 当前模型 | Current model | 标签 | — |  |
| `models.empty` | 没有可用模型 | No models available | 标签 | — |  |
| `models.loadFailed` | 加载模型失败 | Could not load models | 标签 | — |  |
| `models.noProvider` | 未配置模型服务商 | No model provider configured | 标签 | — |  |
| `models.note` | 模型列表由服务器提供。 | Models are provided by the server. | 标签 | — |  |
| `models.provider` | 服务商 | Provider | 标签 | — |  |
| `models.reasoning` | 推理强度 | Reasoning effort | 标签 | — |  |
| `models.retry` | 重试 | Retry | 标签 | — |  |
| `models.search` | 搜索模型 | Search models | 标签 | — |  |
| `models.title` | 模型 | Models | 标签 | — |  |
| `plugins.disabled` | 已禁用 | Disabled | 标签 | — |  |
| `plugins.empty` | 没有插件 | No plugins | 标签 | — |  |
| `plugins.enabled` | 已启用 | Enabled | 标签 | — |  |
| `plugins.install` | 安装 | Install | 标签 | — |  |
| `plugins.loadFailed` | 加载插件失败 | Could not load plugins | 标签 | — |  |
| `plugins.note` | 插件由服务器管理。 | Plugins are managed by the server. | 标签 | — |  |
| `plugins.remove` | 移除 | Remove | 标签 | — |  |
| `plugins.source` | 来源 | Source | 标签 | — |  |
| `plugins.title` | 插件 | Plugins | 标签 | — |  |
| `plugins.update` | 更新 | Update | 标签 | — |  |
| `plugins.updateAvailable` | 有可用更新 | Update available | 标签 | — |  |
| `plugins.version` | 版本 | Version | 标签 | — |  |
| `servers.add` | 添加服务器 | Add server | 标签 | — |  |
| `servers.agent.current` | 当前智能体 | Current agent | 标签 | — |  |
| `servers.agent.default` | 默认 | Default | 标签 | — |  |
| `servers.agent.empty` | 没有可用智能体 | No agents available | 标签 | — |  |
| `servers.agent.note` | 会话、记忆和技能都属于各自的智能体。 | Sessions, memory, and skills belong to each agent. | 标签 | — |  |
| `servers.agent.select` | 选择智能体 | Choose agent | 标签 | — |  |
| `servers.agent.switch` | 切换智能体 | Switch agent | 标签 | — |  |
| `servers.agent.unknown` | 未知智能体 | Unknown agent | 标签 | — |  |
| `servers.cancel` | 取消 | Cancel | 标签 | — |  |
| `servers.connect` | 连接 | Connect | 标签 | — |  |
| `servers.connected` | 已连接 | Connected | 标签 | — |  |
| `servers.connecting` | 正在连接… | Connecting… | 标签 | — |  |
| `servers.current` | 当前 | Current | 标签 | — |  |
| `servers.delete` | 删除服务器 | Delete server | 标签 | — |  |
| `servers.delete.confirm` | 删除后需要重新添加。 | You will need to add it again. | 标签 | — |  |
| `servers.disconnect` | 断开 | Disconnect | 标签 | — |  |
| `servers.edit` | 编辑服务器 | Edit server | 标签 | — |  |
| `servers.empty` | 还没有服务器 | No servers yet | 标签 | — |  |
| `servers.empty.description` | 添加一个 Hermes 服务器以开始。 | Add a Hermes server to get started. | 标签 | — |  |
| `servers.name` | 名称 | Name | 标签 | — |  |
| `servers.name.placeholder` | 例如：家里的服务器 | e.g. Home server | 标签 | — |  |
| `servers.profile` | 配置档案 | Profile | 标签 | — |  |
| `servers.profile.default` | 默认 | Default | 标签 | — |  |
| `servers.save` | 保存 | Save | 标签 | — |  |
| `servers.section.agents` | 智能体 | Agents | 标签 | — |  |
| `servers.section.servers` | 服务器 | Servers | 标签 | — |  |
| `servers.title` | 服务器与智能体 | Servers & Agents | 标签 | — |  |
| `servers.url` | 服务器地址 | Server URL | 标签 | — |  |
| `servers.url.invalid` | 请输入有效的 HTTPS 地址。 | Enter a valid HTTPS address. | 标签 | — |  |
| `servers.url.placeholder` | https://example.com | https://example.com | 标签 | — |  |
| `sessions.current` | 当前 | Current | 标签 | — |  |
| `sessions.row.archived` | 已归档 | Archived | 标签 | — |  |
| `sessions.row.messageCount` | %lld 条消息 | %lld messages | 标签 | %lld |  |
| `sessions.row.model` | 模型：%@ | Model: %@ | 标签 | %@ |  |
| `sessions.row.pinned` | 已固定 | Pinned | 标签 | — |  |
| `sessions.row.updatedAt` | 更新于 %@ | Updated %@ | 标签 | %@ |  |
| `sessions.untitled` | 未命名会话 | Untitled session | 标签 | — |  |
| `settings.about` | 关于 | About | 标签 | — |  |
| `settings.about.build` | 构建 | Build | 标签 | — |  |
| `settings.about.coreVersion` | 核心版本 | Core version | 标签 | — |  |
| `settings.about.disclaimer` | 本应用是第三方客户端，与 Nous Research 无隶属关系。 | This is a third-party client and is not affiliated with Nous Research. | 标签 | — |  |
| `settings.about.licenses` | 开源许可 | Open Source Licenses | 标签 | — |  |
| `settings.about.privacy` | 隐私与安全 | Privacy & Security | 标签 | — |  |
| `settings.about.privacyDescription` | 消息、令牌和附件不会写入日志。 | Messages, tokens, and attachments are not written to logs. | 标签 | — |  |
| `settings.about.support` | 支持 | Support | 标签 | — |  |
| `settings.about.terms` | 服务条款 | Terms of Service | 标签 | — |  |
| `settings.about.version` | 版本 | Version | 标签 | — |  |
| `settings.about.website` | 官网 | Website | 标签 | — |  |
| `settings.agent` | 智能体 | Agent | 标签 | — |  |
| `settings.agent.current` | 当前智能体 | Current agent | 标签 | — |  |
| `settings.agent.default` | 默认智能体 | Default agent | 标签 | — |  |
| `settings.agent.switch` | 切换智能体 | Switch agent | 标签 | — |  |
| `settings.apiKeys` | API 密钥 | API Keys | 标签 | — |  |
| `settings.attachments` | 附件与分享 | Attachments & Sharing | 标签 | — |  |
| `settings.automations` | 定时任务 | Automations | 标签 | — |  |
| `settings.configFile` | 配置文件 | Config File | 标签 | — |  |
| `settings.connectionStatus` | 连接状态 | Connection status | 标签 | — |  |
| `settings.deviceAccess` | 设备访问 | Device Access | 标签 | — |  |
| `settings.diagnostics` | 连接诊断 | Connection diagnostics | 标签 | — |  |
| `settings.mcp` | MCP 服务器 | MCP servers | 标签 | — |  |
| `settings.memory` | 记忆 | Memory | 标签 | — |  |
| `settings.model` | 模型 | Model | 标签 | — |  |
| `settings.model.current` | 当前模型 | Current model | 标签 | — |  |
| `settings.model.fast` | 快速模式 | Fast mode | 标签 | — |  |
| `settings.model.fast.description` | 优先响应速度。 | Prioritizes response speed. | 标签 | — |  |
| `settings.model.reasoning` | 推理强度 | Reasoning effort | 标签 | — |  |
| `settings.model.reasoning.high` | 高 | High | 标签 | — |  |
| `settings.model.reasoning.low` | 低 | Low | 标签 | — |  |
| `settings.model.reasoning.medium` | 中 | Medium | 标签 | — |  |
| `settings.model.reasoning.persistent` | 持续 | Persistent | 标签 | — |  |
| `settings.model.select` | 选择模型 | Choose model | 标签 | — |  |
| `settings.model.unavailable` | 模型目录不可用。 | Model catalog is unavailable. | 标签 | — |  |
| `settings.notifications` | 通知 | Notifications | 标签 | — |  |
| `settings.plugins` | 插件 | Plugins | 标签 | — |  |
| `settings.providers` | 服务商 | Providers | 标签 | — |  |
| `settings.section.about` | 关于 | About | 标签 | — |  |
| `settings.section.assistant` | 智能体 | Agent | 标签 | — |  |
| `settings.section.capabilities` | 能力 | Capabilities | 标签 | — |  |
| `settings.section.connection` | 连接 | Connection | 标签 | — |  |
| `settings.server` | 服务器 | Server | 标签 | — |  |
| `settings.server.add` | 添加服务器 | Add server | 标签 | — |  |
| `settings.server.current` | 当前服务器 | Current server | 标签 | — |  |
| `settings.server.lastConnected` | 上次连接：%@ | Last connected: %@ | 标签 | %@ |  |
| `settings.server.remove` | 移除服务器 | Remove server | 标签 | — |  |
| `settings.server.switch` | 切换服务器 | Switch server | 标签 | — |  |
| `settings.server.unreachable` | 无法连接 | Unreachable | 标签 | — |  |
| `settings.server.url` | 服务器地址 | Server URL | 标签 | — |  |
| `settings.skills` | 技能 | Skills | 标签 | — |  |
| `settings.title` | 设置 | Settings | 标签 | — |  |
| `settings.voice` | 语音 | Voice | 标签 | — |  |
| `skills.detail` | 详情 | Details | 标签 | — |  |
| `skills.disable` | 禁用 | Disable | 标签 | — |  |
| `skills.disabled` | 已禁用 | Disabled | 标签 | — |  |
| `skills.empty` | 没有技能 | No skills | 标签 | — |  |
| `skills.enable` | 启用 | Enable | 标签 | — |  |
| `skills.enabled` | 已启用 | Enabled | 标签 | — |  |
| `skills.install` | 安装 | Install | 标签 | — |  |
| `skills.loadFailed` | 加载技能失败 | Could not load skills | 标签 | — |  |
| `skills.note` | 技能由服务器管理。 | Skills are managed by the server. | 标签 | — |  |
| `skills.search` | 搜索技能 | Search skills | 标签 | — |  |
| `skills.source` | 来源 | Source | 标签 | — |  |
| `skills.title` | 技能 | Skills | 标签 | — |  |
| `skills.uninstall` | 卸载 | Uninstall | 标签 | — |  |
| `skills.version` | 版本 | Version | 标签 | — |  |
| `tool.args` | 参数 | Arguments | 标签 | — |  |
| `tool.count` | %lld 个工具调用 | %lld tool calls | 标签 | %lld |  |
| `tool.duration` | 耗时 | Duration | 标签 | — |  |
| `tool.duration.seconds` | %.1f 秒 | %.1fs | 标签 | %.1f |  |
| `tool.error` | 错误 | Error | 标签 | — |  |
| `tool.name` | 工具 | Tool | 标签 | — |  |
| `tool.progress` | 进度 | Progress | 标签 | — |  |
| `tool.progress.percent` | %lld%% | %lld%% | 标签 | %lld |  |
| `tool.result` | 结果 | Result | 标签 | — |  |
| `voice.dictation.listening` | 正在听写… | Dictating… | 标签 | — |  |
| `voice.dictation.start` | 开始听写 | Start dictation | 标签 | — |  |
| `voice.dictation.stop` | 停止听写 | Stop dictation | 标签 | — |  |
| `voice.live` | 实时语音 | Live voice | 标签 | — |  |
| `voice.live.connecting` | 正在连接实时语音… | Connecting live voice… | 标签 | — |  |
| `voice.live.end` | 结束实时语音 | End live voice | 标签 | — |  |
| `voice.live.listening` | 正在聆听… | Listening… | 标签 | — |  |
| `voice.live.mute` | 静音 | Mute | 标签 | — |  |
| `voice.live.muted` | 已静音 | Muted | 标签 | — |  |
| `voice.live.speaking` | 正在播放… | Speaking… | 标签 | — |  |
| `voice.live.start` | 开始实时语音 | Start live voice | 标签 | — |  |
| `voice.live.thinking` | 正在思考… | Thinking… | 标签 | — |  |
| `voice.live.unavailable` | 实时语音不可用。 | Live voice is unavailable. | 标签 | — |  |
| `voice.live.unmute` | 取消静音 | Unmute | 标签 | — |  |
| `voice.message.cancel` | 取消 | Cancel | 标签 | — |  |
| `voice.message.duration` | %@ | %@ | 标签 | %@ |  |
| `voice.message.pause` | 暂停 | Pause | 标签 | — |  |
| `voice.message.play` | 播放 | Play | 标签 | — |  |
| `voice.message.record` | 录制语音消息 | Record voice message | 标签 | — |  |
| `voice.message.recording` | 正在录音… | Recording… | 标签 | — |  |
| `voice.message.send` | 发送 | Send | 标签 | — |  |
| `voice.message.stop` | 停止录音 | Stop recording | 标签 | — |  |
| `voice.message.transcribing` | 正在转写… | Transcribing… | 标签 | — |  |
| `voice.message.transcriptionFailed` | 转写失败 | Transcription failed | 标签 | — |  |
| `voice.permission.denied` | 麦克风权限被拒绝。 | Microphone permission was denied. | 标签 | — |  |
| `voice.settings.autoTTS` | 自动朗读 | Read replies automatically | 标签 | — |  |
| `voice.settings.engine` | 引擎 | Engine | 标签 | — |  |
| `voice.settings.engine.auto` | 自动 | Auto | 标签 | — |  |
| `voice.settings.language` | 语音语言 | Voice language | 标签 | — |  |
| `voice.settings.language.system` | 跟随系统 | Follow system | 标签 | — |  |
| `voice.settings.note` | 语音由服务器或设备提供；不会在设备上保存服务商密钥。 | Voice runs through the server or device. Provider keys are not stored on the device. | 标签 | — |  |
| `voice.settings.readAloud` | 朗读回复 | Read replies aloud | 标签 | — |  |
| `voice.settings.stt` | 语音转文字 | Speech to text | 标签 | — |  |
| `voice.settings.title` | 语音设置 | Voice settings | 标签 | — |  |
| `voice.settings.tts` | 文字转语音 | Text to speech | 标签 | — |  |
| `voice.settings.unavailable` | 当前核心版本尚未提供语音能力 | Voice is not available in the current core version. | 标签 | — |  |
| `voice.title` | 语音 | Voice | 标签 | — |  |
| `approval.alreadyResolved` | 该审批已在其他设备处理 | This approval was handled on another device. | 状态 | — |  |
| `approval.cancelled` | 审批已取消 | Approval cancelled | 状态 | — |  |
| `approval.expired` | 已超时 | Expired | 状态 | — |  |
| `approval.expiresIn` | %lld 秒后超时 | %llds until timeout | 状态 | %lld |  |
| `approval.more` | 还有 %lld 个待审批 | %lld more approvals | 状态 | %lld |  |
| `approval.pendingCount` | %lld 个待审批 | %lld pending approvals | 状态 | %lld |  |
| `approval.submitting` | 正在提交… | Submitting… | 状态 | — |  |
| `approval.waiting` | 等待你的审批 | Waiting for your approval | 状态 | — |  |
| `capability.comingSoon` | 即将推出 | Coming soon | 状态 | — |  |
| `capability.retry` | 重试 | Retry | 状态 | — |  |
| `chat.background.running` | 后台任务运行中 | Background task running | 状态 | — |  |
| `chat.copied` | 已复制 | Copied | 状态 | — |  |
| `chat.delivered` | 已送达 | Delivered | 状态 | — |  |
| `chat.draft.restored` | 已恢复未发送的草稿 | Unsent draft restored | 状态 | — |  |
| `chat.empty.message` | （无文本内容） | No content | 状态 | — |  |
| `chat.failed.partial` | 部分内容已保留 | Partial content kept | 状态 | — |  |
| `chat.interrupted` | 已中断 | Interrupted | 状态 | — |  |
| `chat.loading` | 正在加载消息… | Loading messages… | 状态 | — |  |
| `chat.loadingOlder` | 正在加载更早的消息… | Loading earlier messages… | 状态 | — |  |
| `chat.newMessages` | 有新消息 | New messages | 状态 | — |  |
| `chat.notDelivered` | 未送达 | Not delivered | 状态 | — |  |
| `chat.queued` | 排队中 | Queued | 状态 | — |  |
| `chat.queued.count` | %lld 条排队 | %lld queued | 状态 | %lld |  |
| `chat.queued.paused` | %lld 条排队 · 已暂停 | %lld queued · Paused | 状态 | %lld |  |
| `chat.reconnected` | 连接已恢复 | Connection restored | 状态 | — |  |
| `chat.reconnected.reconciled` | 连接已恢复，会话已同步。 | Connection restored and conversation synced. | 状态 | — |  |
| `chat.sending` | 发送中… | Sending… | 状态 | — |  |
| `chat.sent` | 已发送 | Sent | 状态 | — |  |
| `chat.steer.queued` | 已排队，等待当前工具结束 | Queued for the next tool boundary | 状态 | — |  |
| `chat.steer.redirected` | 已引导当前回复 | Steered the current reply | 状态 | — |  |
| `chat.stop.stopping` | 正在停止… | Stopping… | 状态 | — |  |
| `chat.stopped` | 已停止 | Stopped | 状态 | — |  |
| `chat.syncing` | 正在同步会话… | Syncing conversation… | 状态 | — |  |
| `clarify.alreadyResolved` | 该问题已在其他设备回答 | This question was answered on another device. | 状态 | — |  |
| `clarify.pendingCount` | %lld 个待回答 | %lld pending questions | 状态 | %lld |  |
| `clarify.submitting` | 正在提交… | Submitting… | 状态 | — |  |
| `common.comingSoon` | 即将推出 | Coming soon | 状态 | — |  |
| `common.copied` | 已复制 | Copied | 状态 | — |  |
| `common.loading` | 加载中… | Loading… | 状态 | — |  |
| `common.notAvailable` | 不可用 | Not available | 状态 | — |  |
| `common.unsupported` | 不支持 | Unsupported | 状态 | — |  |
| `loading.attachments` | 正在加载附件… | Loading attachments… | 状态 | — |  |
| `loading.automations` | 正在加载定时任务… | Loading automations… | 状态 | — |  |
| `loading.diagnostics` | 正在读取诊断… | Loading diagnostics… | 状态 | — |  |
| `loading.generic` | 加载中… | Loading… | 状态 | — |  |
| `loading.mcp` | 正在加载 MCP 服务器… | Loading MCP servers… | 状态 | — |  |
| `loading.messages` | 正在加载消息… | Loading messages… | 状态 | — |  |
| `loading.models` | 正在加载模型… | Loading models… | 状态 | — |  |
| `loading.notifications` | 正在加载通知设置… | Loading notification settings… | 状态 | — |  |
| `loading.plugins` | 正在加载插件… | Loading plugins… | 状态 | — |  |
| `loading.sessions` | 正在加载会话… | Loading sessions… | 状态 | — |  |
| `loading.settings` | 正在加载设置… | Loading settings… | 状态 | — |  |
| `loading.skills` | 正在加载技能… | Loading skills… | 状态 | — |  |
| `loading.voice` | 正在加载语音… | Loading voice… | 状态 | — |  |
| `sessions.loading` | 正在加载会话… | Loading sessions… | 状态 | — |  |
| `sessions.noServer` | 未连接服务器 | No server connected | 状态 | — |  |
| `sessions.pendingApprovals` | %lld 个待审批 | %lld pending approvals | 状态 | %lld |  |
| `sessions.pendingQuestions` | %lld 个待回答 | %lld pending questions | 状态 | %lld |  |
| `sessions.row.needsYou` | 需要你处理 | Needs you | 状态 | — |  |
| `sessions.row.running` | 运行中 | Running | 状态 | — |  |
| `sessions.search.searching` | 正在搜索… | Searching… | 状态 | — |  |
| `status.auth.expired` | 登录已过期 | Session expired | 状态 | — |  |
| `status.background.idle` | 无后台任务 | No background tasks | 状态 | — |  |
| `status.background.running` | 后台任务运行中 | Background tasks running | 状态 | — |  |
| `status.connection.connected` | 已连接 | Connected | 状态 | — |  |
| `status.connection.connecting` | 正在连接… | Connecting… | 状态 | — |  |
| `status.connection.disconnected` | 已断开 | Disconnected | 状态 | — |  |
| `status.connection.failed` | 连接失败 | Connection failed | 状态 | — |  |
| `status.connection.reconnecting` | 正在重新连接… | Reconnecting… | 状态 | — |  |
| `status.connection.reconnectingAttempt` | 正在重新连接（第 %lld 次，%lld 秒后） | Reconnecting (attempt %lld, in %llds) | 状态 | %lld %lld |  |
| `status.generation.failed` | 生成失败 | Generation failed | 状态 | — |  |
| `status.generation.generating` | 生成中 | Generating | 状态 | — |  |
| `status.generation.idle` | 空闲 | Idle | 状态 | — |  |
| `status.generation.waitingForInput` | 等待你的输入 | Waiting for your input | 状态 | — |  |
| `status.inFlight.count` | %lld 个请求进行中 | %lld requests in flight | 状态 | %lld |  |
| `status.network.offline` | 网络不可用 | Offline | 状态 | — |  |
| `status.network.online` | 网络正常 | Online | 状态 | — |  |
| `status.network.unknown` | 网络状态未知 | Network status unknown | 状态 | — |  |
| `status.route.canonical` | 标准模式 | Standard mode | 状态 | — |  |
| `status.route.legacy` | 兼容模式 | Compatibility mode | 状态 | — |  |
| `status.runningSessions` | %lld 个会话运行中 | %lld sessions running | 状态 | %lld |  |
| `status.server.available` | 服务器可用 | Available | 状态 | — |  |
| `status.server.degraded` | 服务器部分可用 | Partially available | 状态 | — |  |
| `status.server.unavailable` | 服务器不可用 | Unavailable | 状态 | — |  |
| `status.server.unknown` | 服务器状态未知 | Server status unknown | 状态 | — |  |
| `status.tools.idle` | 无工具运行 | No tools running | 状态 | — |  |
| `status.tools.running` | 工具运行中 | Tools running | 状态 | — |  |
| `tool.awaitingApproval` | 等待你的审批 | Waiting for your approval | 状态 | — |  |
| `tool.cancelled` | 已取消 | Cancelled | 状态 | — |  |
| `tool.completed` | 已完成 | Completed | 状态 | — |  |
| `tool.failed` | 失败 | Failed | 状态 | — |  |
| `tool.generating` | 正在准备工具调用… | Preparing tool call… | 状态 | — |  |
| `tool.result.truncated` | 结果过长，已折叠 | Output is long and collapsed | 状态 | — |  |
| `tool.retry.sent` | 已请求重试 | Retry requested | 状态 | — |  |
| `tool.running` | 运行中 | Running | 状态 | — |  |
| `tool.sensitive` | 部分内容已隐藏 | Some content is hidden | 状态 | — |  |
| `approval.failed` | 提交审批失败：%@ | Could not submit approval: %@ | 错误 | %@ |  |
| `approval.timeout` | 审批超时 | Approval timed out | 错误 | — |  |
| `attachments.imageLimit` | 图片不能超过 %@ | Images must be under %@ | 错误 | %@ |  |
| `attachments.limit` | 单个附件不能超过 %@ | Each attachment must be under %@ | 错误 | %@ |  |
| `attachments.uploadFailed` | 上传失败：%@ | Upload failed: %@ | 错误 | %@ |  |
| `automations.saveFailed` | 保存定时任务失败：%@ | Could not save automation: %@ | 错误 | %@ |  |
| `chat.editResend.failed` | 编辑重发失败：%@ | Edit and resend failed: %@ | 错误 | %@ |  |
| `chat.editResend.unsupported` | 当前服务器不支持编辑重发。 | This server does not support edit and resend. | 错误 | — |  |
| `chat.error` | 回复失败 | Reply failed | 错误 | — |  |
| `chat.loadFailed` | 加载消息失败 | Could not load messages | 错误 | — |  |
| `chat.queue.failed` | 队列操作失败：%@ | Queue action failed: %@ | 错误 | %@ |  |
| `chat.sendFailed` | 发送失败：%@ | Send failed: %@ | 错误 | %@ |  |
| `chat.sessionBusy` | 会话正忙，请稍后重试。 | Session is busy. Try again shortly. | 错误 | — |  |
| `chat.sessionNotOwned` | 会话已在其他设备打开。 | This session is open on another device. | 错误 | — |  |
| `chat.sessionUnavailable` | 会话不存在或已删除。 | Session is no longer available. | 错误 | — |  |
| `chat.stalePrompt` | 该审批/追问已过期，请刷新会话。 | This prompt is no longer valid. Refresh the conversation. | 错误 | — |  |
| `chat.steer.failed` | 引导失败：%@ | Steer failed: %@ | 错误 | %@ |  |
| `chat.stop.failed` | 停止失败：%@ | Could not stop: %@ | 错误 | %@ |  |
| `chat.syncFailed` | 同步会话失败：%@ | Could not sync conversation: %@ | 错误 | %@ |  |
| `clarify.failed` | 提交回答失败：%@ | Could not submit answer: %@ | 错误 | %@ |  |
| `clarify.notDelivered` | 此问题未送达应用，无法在此回答。 | This question was not delivered to the app. | 错误 | — |  |
| `clarify.required` | 请先回答这个问题。 | Answer this question first. | 错误 | — |  |
| `clarify.timeout` | 等待超时 | Timed out | 错误 | — |  |
| `diagnostics.loadFailed` | 读取诊断失败：%@ | Could not load diagnostics: %@ | 错误 | %@ |  |
| `error.auth.expired` | 登录已过期，请重新登录。 | Your session expired. Sign in again. | 错误 | — |  |
| `error.auth.forbidden` | 没有权限执行此操作。 | You do not have permission to do that. | 错误 | — |  |
| `error.cancelled` | 操作已取消。 | The operation was cancelled. | 错误 | — |  |
| `error.conflict` | 操作冲突，请刷新后重试。 | The action conflicts with a newer change. Refresh and try again. | 错误 | — |  |
| `error.copy` | 复制错误 | Copy error | 错误 | — |  |
| `error.details` | 详情 | Details | 错误 | — |  |
| `error.diagnostics` | 读取诊断失败：%@ | Diagnostics failed: %@ | 错误 | %@ |  |
| `error.generic` | 发生错误，请重试。 | Something went wrong. Try again. | 错误 | — |  |
| `error.interrupted` | 操作被中断。 | The operation was interrupted. | 错误 | — |  |
| `error.network.offline` | 网络不可用，请检查网络连接。 | No network. Check your connection. | 错误 | — |  |
| `error.network.timeout` | 请求超时，请重试。 | Request timed out. Try again. | 错误 | — |  |
| `error.noMessage` | 没有错误信息 | No error details | 错误 | — |  |
| `error.notConnected` | 尚未连接服务器。 | Not connected to a server. | 错误 | — |  |
| `error.notFound` | 未找到请求的内容。 | The requested item was not found. | 错误 | — |  |
| `error.protocol` | 服务器返回了无法识别的响应。 | The server returned an unrecognized response. | 错误 | — |  |
| `error.rateLimited` | 请求过于频繁，请稍后重试。 | Too many requests. Try again later. | 错误 | — |  |
| `error.retry` | 重试 | Retry | 错误 | — |  |
| `error.send` | 发送失败：%@ | Send failed: %@ | 错误 | %@ |  |
| `error.server.degraded` | 服务器部分功能不可用。 | Some server features are unavailable. | 错误 | — |  |
| `error.server.unavailable` | 服务器暂时不可用，请稍后重试。 | The server is temporarily unavailable. | 错误 | — |  |
| `error.server.unreachable` | 无法连接服务器，请检查地址和网络。 | Could not reach the server. Check the address and network. | 错误 | — |  |
| `error.sessionBusy` | 会话正忙，请稍后重试。 | The session is busy. Try again shortly. | 错误 | — |  |
| `error.sessionNotFound` | 会话不存在或已删除。 | The session does not exist or was deleted. | 错误 | — |  |
| `error.sessionNotOwned` | 会话已在其他设备打开。 | The session is open on another device. | 错误 | — |  |
| `error.sessionOwnerBusy` | 智能体正在处理其他请求，请稍后重试。 | The agent is handling another request. Try again shortly. | 错误 | — |  |
| `error.stalePrompt` | 审批/追问已过期，请刷新会话。 | The prompt is no longer valid. Refresh the conversation. | 错误 | — |  |
| `error.timeout` | 操作超时。 | The operation timed out. | 错误 | — |  |
| `error.unknown` | 未知错误 | Unknown error | 错误 | — |  |
| `error.version.unsupported` | 客户端或服务器版本不兼容，请更新后重试。 | Client and server versions are incompatible. Update and try again. | 错误 | — |  |
| `mcp.saveFailed` | 保存 MCP 服务器失败：%@ | Could not save MCP server: %@ | 错误 | %@ |  |
| `mcp.testFailed` | 连接失败：%@ | Connection failed: %@ | 错误 | %@ |  |
| `models.setFailed` | 选择模型失败：%@ | Could not select model: %@ | 错误 | %@ |  |
| `notifications.pairFailed` | 配对通知失败：%@ | Could not pair notifications: %@ | 错误 | %@ |  |
| `plugins.toggleFailed` | 更新插件失败：%@ | Could not update plugin: %@ | 错误 | %@ |  |
| `servers.failed` | 连接失败：%@ | Connection failed: %@ | 错误 | %@ |  |
| `servers.switchFailed` | 切换失败：%@ | Could not switch: %@ | 错误 | %@ |  |
| `sessions.archive.failed` | 归档失败：%@ | Archive failed: %@ | 错误 | %@ |  |
| `sessions.delete.failed` | 删除失败：%@ | Delete failed: %@ | 错误 | %@ |  |
| `sessions.loadFailed` | 加载会话失败 | Could not load sessions | 错误 | — |  |
| `sessions.new.failed` | 新建会话失败：%@ | Could not create session: %@ | 错误 | %@ |  |
| `sessions.rename.failed` | 重命名失败：%@ | Rename failed: %@ | 错误 | %@ |  |
| `sessions.search.failed` | 搜索失败：%@ | Search failed: %@ | 错误 | %@ |  |
| `settings.memory.loadFailed` | 加载记忆失败 | Could not load memory | 错误 | — |  |
| `settings.model.loadFailed` | 加载模型失败：%@ | Could not load models: %@ | 错误 | %@ |  |
| `settings.model.saveFailed` | 切换模型失败：%@ | Could not change model: %@ | 错误 | %@ |  |
| `skills.toggleFailed` | 更新技能失败：%@ | Could not update skill: %@ | 错误 | %@ |  |
| `voice.live.failed` | 实时语音失败：%@ | Live voice failed: %@ | 错误 | %@ |  |
| `permission.calendar.title` | 需要日历权限 | Calendar access needed | 权限 | — |  |
| `permission.camera.message` | 用于拍摄并发送图片。 | Used to take and send photos. | 权限 | — |  |
| `permission.camera.title` | 需要相机权限 | Camera access needed | 权限 | — |  |
| `permission.contacts.title` | 需要通讯录权限 | Contacts access needed | 权限 | — |  |
| `permission.denied` | 权限被拒绝 | Permission denied | 权限 | — |  |
| `permission.deviceAccess.message` | 设备访问按智能体授权，可随时撤销。 | Device access is granted per agent and can be revoked at any time. | 权限 | — |  |
| `permission.faceID.message` | 用于保护会话内容。 | Used to protect your conversations. | 权限 | — |  |
| `permission.faceID.title` | 需要 Face ID | Face ID needed | 权限 | — |  |
| `permission.health.title` | 需要健康权限 | Health access needed | 权限 | — |  |
| `permission.location.title` | 需要位置权限 | Location access needed | 权限 | — |  |
| `permission.microphone.message` | 用于语音输入和实时语音。 | Used for voice input and live voice. | 权限 | — |  |
| `permission.microphone.title` | 需要麦克风权限 | Microphone access needed | 权限 | — |  |
| `permission.notifications.message` | 用于接收任务完成、审批和追问提醒。 | Used for task completion, approval, and question alerts. | 权限 | — |  |
| `permission.notifications.title` | 需要通知权限 | Notification access needed | 权限 | — |  |
| `permission.openSettings` | 打开系统设置 | Open System Settings | 权限 | — |  |
| `permission.photos.message` | 用于选择并发送照片。 | Used to choose and send photos. | 权限 | — |  |
| `permission.photos.title` | 需要照片权限 | Photo access needed | 权限 | — |  |
| `permission.reminders.title` | 需要提醒事项权限 | Reminders access needed | 权限 | — |  |
| `notifications.categories` | 通知内容 | Notify me about | 通知 | — |  |
| `notifications.category.agentReplies` | 智能体回复 | Agent replies | 通知 | — |  |
| `notifications.category.approvalsQuestions` | 审批与提问 | Approvals & questions | 通知 | — |  |
| `notifications.category.automationsDeliveries` | 自动化与投递 | Automations & deliveries | 通知 | — |  |
| `notifications.category.gatewayStatus` | 网关状态 | Gateway status | 通知 | — |  |
| `notifications.category.subagentCompletions` | 子智能体完成 | Sub-agent completions | 通知 | — |  |
| `notifications.disabled` | 通知未开启 | Notifications are off | 通知 | — |  |
| `notifications.e2e` | 通知预览端到端加密 | End-to-end encrypted previews | 通知 | — |  |
| `notifications.e2e.description` | 服务器和推送服务无法读取通知内容。 | The server and push service cannot read notification content. | 通知 | — |  |
| `notifications.enable` | 启用通知 | Enable notifications | 通知 | — |  |
| `notifications.liveActivity.description` | 在锁定屏幕和灵动岛显示正在工作的智能体数量。 | Shows how many agents are working on the Lock Screen and in the Dynamic Island. | 通知 | — |  |
| `notifications.liveActivity.enable` | 启用实时活动 | Enable Live Activity | 通知 | — |  |
| `notifications.liveActivity.title` | 实时活动 | Live Activity | 通知 | — |  |
| `notifications.liveActivity.unsupported` | 当前设备不支持实时活动。 | Live Activity is not supported on this device. | 通知 | — |  |
| `notifications.lockScreen.noContent` | 锁定时不显示消息内容。 | Message content is hidden while locked. | 通知 | — |  |
| `notifications.pair` | 配对通知 | Pair notifications | 通知 | — |  |
| `notifications.paired` | 已配对 | Paired | 通知 | — |  |
| `notifications.permission.denied` | 通知权限被拒绝，请在系统设置中开启。 | Notification permission was denied. Enable it in System Settings. | 通知 | — |  |
| `notifications.permissionNeeded` | 需要通知权限。 | Notification permission is needed. | 通知 | — |  |
| `notifications.sendTest` | 发送测试通知 | Send test notification | 通知 | — |  |
| `notifications.settings.note` | 通知偏好由当前服务器/实例管理。 | Notification preferences are managed by the current server/instance. | 通知 | — |  |
| `notifications.sources` | 消息来源 | Message sources | 通知 | — |  |
| `notifications.sources.always` | 始终 | Always | 通知 | — |  |
| `notifications.sources.desktopMessages` | 桌面端消息 | Desktop messages | 通知 | — |  |
| `notifications.sources.never` | 从不 | Never | 通知 | — |  |
| `notifications.sources.onlyWhenAway` | 仅在我离开时 | Only when I'm away | 通知 | — |  |
| `notifications.test.body` | 如果你看到这条通知，说明通知已配置成功。 | If you see this, notifications are configured. | 通知 | — |  |
| `notifications.test.failed` | 测试通知发送失败 | Could not send test notification | 通知 | — |  |
| `notifications.test.sent` | 测试通知已发送 | Test notification sent | 通知 | — |  |
| `notifications.test.title` | Hermes 测试通知 | Hermes test notification | 通知 | — |  |
| `notifications.title` | 通知 | Notifications | 通知 | — |  |
| `notifications.unpaired` | 未配对 | Not paired | 通知 | — |  |
| `capability.unavailable.description` | 当前核心版本尚未提供此能力。 | This capability is not available in the current core version. | 空状态 | — |  |
| `capability.unavailable.title` | 功能不可用 | Feature unavailable | 空状态 | — |  |
| `chat.empty.description` | 发送消息开始新的对话。 | Send a message to begin. | 空状态 | — |  |
| `chat.empty.offline` | 连接恢复后即可继续对话。 | You can continue when the connection is restored. | 空状态 | — |  |
| `chat.empty.title` | 开始对话 | Start a conversation | 空状态 | — |  |
| `chat.queue.empty` | 没有排队消息 | No queued messages | 空状态 | — |  |
| `clarify.noQuestions` | 没有问题需要回答 | No questions to answer | 空状态 | — |  |
| `empty.attachments.description` | 发送或接收的附件会显示在这里。 | Attachments you send or receive appear here. | 空状态 | — |  |
| `empty.attachments.title` | 没有附件 | No attachments | 空状态 | — |  |
| `empty.automations.description` | 创建定时任务，按计划运行提示词。 | Create an automation to run prompts on a schedule. | 空状态 | — |  |
| `empty.automations.title` | 没有定时任务 | No automations | 空状态 | — |  |
| `empty.generic.description` | 没有可显示的内容。 | There is nothing to show. | 空状态 | — |  |
| `empty.generic.title` | 暂无内容 | Nothing here yet | 空状态 | — |  |
| `empty.mcp.description` | 尚未配置 MCP 服务器。 | No MCP servers are configured. | 空状态 | — |  |
| `empty.mcp.title` | 没有 MCP 服务器 | No MCP servers | 空状态 | — |  |
| `empty.models.description` | 此服务器没有可用模型。 | No models are available from this server. | 空状态 | — |  |
| `empty.models.title` | 没有模型 | No models | 空状态 | — |  |
| `empty.notifications.description` | 启用通知，在任务完成或需要你时收到提醒。 | Enable notifications to get alerts when tasks finish or need you. | 空状态 | — |  |
| `empty.notifications.title` | 通知未开启 | Notifications off | 空状态 | — |  |
| `empty.plugins.description` | 尚未安装插件。 | No plugins are installed. | 空状态 | — |  |
| `empty.plugins.title` | 没有插件 | No plugins | 空状态 | — |  |
| `empty.search.description` | 换个关键词试试。 | Try a different search. | 空状态 | — |  |
| `empty.search.title` | 没有结果 | No results | 空状态 | — |  |
| `empty.skills.description` | 此智能体尚未安装技能。 | No skills are installed for this agent. | 空状态 | — |  |
| `empty.skills.title` | 没有技能 | No skills | 空状态 | — |  |
| `empty.voice.description` | 此服务器未配置语音。 | Voice is not configured on this server. | 空状态 | — |  |
| `empty.voice.title` | 语音不可用 | Voice unavailable | 空状态 | — |  |
| `sessions.empty.description` | 开始一个新会话，或检查服务器连接。 | Start a new session, or check your server connection. | 空状态 | — |  |
| `sessions.empty.title` | 还没有会话 | No sessions yet | 空状态 | — |  |
| `sessions.search.noResults` | 没有匹配的会话 | No matching sessions | 空状态 | — |  |
| `settings.memory.empty` | 没有记忆条目 | No memory entries | 空状态 | — |  |
| `tool.noDetails` | 暂无详情 | No details | 空状态 | — |  |
| `tool.timeline.empty` | 没有工具调用 | No tool calls | 空状态 | — |  |
| `approval.timeout.description` | 审批已超时，命令不会执行。请让智能体重试。 | The command was not run. Ask the agent to retry. | 帮助 | — |  |
| `chat.busyMode.description` | 智能体回复期间，新消息如何处理。 | How new messages are handled while the agent is replying. | 帮助 | — |  |
| `chat.editResend.message` | 将撤回此消息之后的回复并重新发送。 | This will withdraw replies after this message and send again. | 帮助 | — |  |
| `chat.offlineBanner` | 当前离线，已加载的消息仍可查看。 | You are offline. Loaded messages remain available. | 帮助 | — |  |
| `chat.stop.hint` | 只停止当前回复，后台任务和子智能体会继续运行。 | Stops the current reply only. Background tasks and sub-agents keep running. | 帮助 | — |  |
| `clarify.choose` | 请选择 | Choose | 帮助 | — |  |
| `clarify.multiSelect` | 可多选 | Select all that apply | 帮助 | — |  |
| `clarify.timeout.description` | 未收到回答，已结束等待。 | No answer was received; the wait has ended. | 帮助 | — |  |
| `help.approvalTimeout` | 审批超时后命令不会执行，需要让智能体重新发起。 | After a timeout the command is not run; ask the agent to retry. | 帮助 | — |  |
| `help.attachments` | 附件会上传到当前服务器并随消息发送。 | Attachments are uploaded to the current server and sent with the message. | 帮助 | — |  |
| `help.connection` | 连接失败时，请检查服务器地址、网络和登录状态。 | If connection fails, check the server URL, network, and sign-in. | 帮助 | — |  |
| `help.deviceAccess` | 设备访问按智能体授权，可随时撤销。 | Device access is granted per agent and can be revoked at any time. | 帮助 | — |  |
| `help.diagnostics` | 诊断信息不包含令牌、ticket 或消息正文。 | Diagnostics never include tokens, tickets, or message content. | 帮助 | — |  |
| `help.editResend` | 编辑重发会撤回此消息之后的回复。 | Editing and resending withdraws replies after the edited message. | 帮助 | — |  |
| `help.liveActivity` | 实时活动只显示工作数量和经过时间，不显示消息内容。 | Live Activity shows only working counts and elapsed time, not message content. | 帮助 | — |  |
| `help.model` | 模型可用性由服务器和服务商控制。 | Model availability is controlled by the server and provider. | 帮助 | — |  |
| `help.notifications` | 通知预览在服务器端加密，锁定时不显示正文。 | Notification previews are encrypted on the server; locked screens do not show content. | 帮助 | — |  |
| `help.offline` | 离线时已加载的会话仍可查看，恢复连接后可继续发送。 | Loaded sessions remain available offline; sending resumes after reconnecting. | 帮助 | — |  |
| `help.queue` | 排队消息会在当前回复结束后依次发送。 | Queued messages are sent in order after the current reply finishes. | 帮助 | — |  |
| `help.search` | 本地搜索标题；服务器搜索会检索消息内容。 | Search titles locally; search the server for message content. | 帮助 | — |  |
| `help.steer` | 引导会在下一次工具调用后插入当前回复。 | A steer is inserted after the next tool call in the current reply. | 帮助 | — |  |
| `help.stop` | 停止只结束当前回复，后台任务和子智能体会继续运行。 | Stopping ends the current reply only; background tasks and sub-agents keep running. | 帮助 | — |  |
| `sessions.delete.message` | 删除后无法恢复。 | This cannot be undone. | 帮助 | — |  |
| `sessions.search.scope` | 服务器搜索会检索消息内容。 | Server search covers message content. | 帮助 | — |  |
| `settings.memory.note` | 记忆由服务器管理。 | Memory is managed by the server. | 帮助 | — |  |
| `tool.failed.note` | 工具执行失败，智能体可能继续回复。 | The tool failed. The agent may continue replying. | 帮助 | — |  |
| `tool.retry.hint` | 将发送一条新消息请求重试，不会重复执行原工具调用。 | Sends a new message asking for a retry; it does not re-run the original tool call. | 帮助 | — |  |
| `approval.reason.placeholder` | 拒绝原因（可选） | Reason for denial (optional) | 占位符 | — |  |
| `chat.placeholder` | 给 Hermes 发消息… | Message Hermes… | 占位符 | — |  |
| `clarify.freeText.placeholder` | 输入回答… | Type your answer… | 占位符 | — |  |
| `clarify.other.placeholder` | 输入其他内容… | Type something else… | 占位符 | — |  |
| `sessions.rename.placeholder` | 会话标题 | Session title | 占位符 | — |  |
| `sessions.search.placeholder` | 搜索会话 | Search sessions | 占位符 | — |  |
| `a11y.agentSwitcher` | 切换智能体 | Switch agent | 无障碍 | — |  |
| `a11y.approvalCard` | 审批：%@ | Approval: %@ | 无障碍 | %@ |  |
| `a11y.attachment` | 附件：%@ | Attachment: %@ | 无障碍 | %@ |  |
| `a11y.back` | 返回 | Back | 无障碍 | — |  |
| `a11y.clarifyCard` | 问题：%@ | Question: %@ | 无障碍 | %@ |  |
| `a11y.close` | 关闭 | Close | 无障碍 | — |  |
| `a11y.connectionStatus` | 连接状态：%@ | Connection status: %@ | 无障碍 | %@ |  |
| `a11y.copy` | 复制 | Copy | 无障碍 | — |  |
| `a11y.diagnostics` | 连接诊断 | Connection diagnostics | 无障碍 | — |  |
| `a11y.dismissKeyboard` | 收起键盘 | Dismiss keyboard | 无障碍 | — |  |
| `a11y.hideDetails` | 隐藏详情 | Hide details | 无障碍 | — |  |
| `a11y.liveVoice` | 实时语音 | Live voice | 无障碍 | — |  |
| `a11y.messageStatus` | 消息状态：%@ | Message status: %@ | 无障碍 | %@ |  |
| `a11y.more` | 更多 | More | 无障碍 | — |  |
| `a11y.newSession` | 新建会话 | New session | 无障碍 | — |  |
| `a11y.retry` | 重试 | Retry | 无障碍 | — |  |
| `a11y.scrollToBottom` | 回到底部 | Scroll to bottom | 无障碍 | — |  |
| `a11y.search` | 搜索 | Search | 无障碍 | — |  |
| `a11y.serverSwitcher` | 切换服务器 | Switch server | 无障碍 | — |  |
| `a11y.sessionRow` | 会话：%@ | Session: %@ | 无障碍 | %@ |  |
| `a11y.settings` | 设置 | Settings | 无障碍 | — |  |
| `a11y.showDetails` | 显示详情 | Show details | 无障碍 | — |  |
| `a11y.toolRow` | 工具：%@，%@ | Tool: %@, %@ | 无障碍 | %@ %@ |  |
| `a11y.voiceRecord` | 录制语音消息 | Record voice message | 无障碍 | — |  |
| `approval.a11y` | 审批：%@ | Approval: %@ | 无障碍 | %@ |  |
| `chat.send.a11y` | 发送消息 | Send message | 无障碍 | — |  |
| `chat.stop.a11y` | 停止回复 | Stop reply | 无障碍 | — |  |
| `clarify.a11y` | 问题：%@ | Question: %@ | 无障碍 | %@ |  |
