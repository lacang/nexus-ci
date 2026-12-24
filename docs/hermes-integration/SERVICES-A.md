# M3 服务线 A：Capabilities 与 Automations

> 范围：在独立 worktree `feat/hermeskit-services-a`（基于 `origin/feat/hermes-official-ios-integration` `c24565c`）中，基于既有 `HTTPClient`/`HTTPAuth` 增加 Hermes REST 能力服务与单测。
>
> 约束遵守：只改 `Sources/NexusHermesKit/Capabilities/**`、`Sources/NexusHermesKit/Automations/**`、`Tests/NexusHermesKitTests/Capabilities*.swift`、`Automations*.swift`、`docs/hermes-integration/SERVICES-A.md`；未改 `Package.swift`、Transport/Auth/Protocol/Support、project.yml、workflow、master。
>
> 端点全部来自 M1 审计的 Hermes 源码（`hermes_cli/web_routers/{models,skills,dashboard_ui,mcp,tools,config_env,cron}.py`），未发明接口。HTTP 语义复用 `HTTPClient.error(for:)`：401→`.unauthorized`、403→`.forbidden`、404→`.notFound`、409→`.conflict`、429→`.rateLimited(retryAfter:message:)`（读 `Retry-After`）、503/410/其他→`.server(status:message:)`。

## 1. 公共 API 摘要

### `CapabilitiesService`（模型 / 技能 / 插件）

```swift
let caps = CapabilitiesService(http: http)

// Models
try await caps.modelInfo(profile: "work")                    // ModelInfo
try await caps.modelOptions(profile: "work", refresh: true)   // JSONValue（picker 原始 payload）
try await caps.recommendedDefaultModel(provider: "nous")      // RecommendedModel
try await caps.setModel(ModelAssignment(scope: "main", provider: "nous", model: "…"))

// Skills
try await caps.skills(profile: "work")                        // [SkillInfo]
try await caps.setSkillLock(name: "skill", locked: true, path: nil, profile: "work")
try await caps.setSkillEnabled(name: "skill", enabled: false, path: nil, profile: "work")
try await caps.skillContent(name: "skill", path: nil, profile: "work") // SkillContent
try await caps.createSkill(name: "new", content: "# …", category: "ops", profile: "work")
try await caps.updateSkillContent(name: "skill", content: "# …", path: nil, profile: "work")

// Plugins
try await caps.dashboardPlugins(profile: "work")              // [JSONValue]
try await caps.pluginsHub(profile: "work")                    // JSONValue
try await caps.pluginsCatalog()                               // JSONValue
try await caps.installAgentPlugin(AgentPluginInstallRequest(identifier: "", catalogName: "hermes-mobile-app-connector"))
try await caps.updateAllAgentPlugins()                        // JSONValue
try await caps.activateAgentPlugin(name: "p", home: "/home/u/.hermes")
try await caps.setAgentPluginEnabled(name: "p", enabled: false, force: false)
try await caps.updateAgentPlugin(name: "p", acceptCapabilities: false, force: false)
try await caps.deleteAgentPlugin(name: "p", force: false)
```

- `ModelAssignment`：`scope` (`main`/`auxiliary`)、`task`（空 = 全部辅助槽位，`__reset__` = 全重置）、`reasoningEffort`、`baseURL`、`apiKey`、`confirmExpensiveModel`、`profile`。
- `ModelSetResult`：`ok`、`scope/provider/model/task`、`confirmRequired`、`confirmMessage`；**昂贵模型未确认由调用方弹确认后重发**，服务不自动重试。
- 复杂/易变响应（model options、plugins hub/catalog、插件安装/更新结果、MCP test/flow）保留 `JSONValue` 以宽松兼容；稳定结构用类型化模型，字段缺失/类型漂移有默认值。

### `MCPCapabilitiesService`

```swift
let mcp = MCPCapabilitiesService(http: http)
try await mcp.servers(profile: "work")                        // [MCPServer]
try await mcp.addServer(MCPServerCreate(name: "fs", command: "npx", args: ["-y", "fs"]))
try await mcp.replaceServers(["fs": .object(["command": .string("npx")])])
try await mcp.removeServer(name: "fs")
try await mcp.testServer(name: "fs", refresh: true)           // MCPTestResult
try await mcp.startOAuth(name: "remote")                      // MCPOAuthFlow
try await mcp.oauthFlow(flowID: "…")                          // MCPOAuthFlow
try await mcp.cancelOAuthFlow(flowID: "…")                    // JSONValue
try await mcp.oauthCallback(serverName: "remote", code: "…", state: "…") // HTTPResponse(HTML)
try await mcp.setEnabled(name: "fs", enabled: false)
try await mcp.setTools(name: "fs", include: ["t1"], exclude: ["t2"])
try await mcp.catalog()                                       // JSONValue（当前恒空）
```

### `ToolsetsCapabilitiesService`

```swift
let tools = ToolsetsCapabilitiesService(http: http)
try await tools.toolsets(profile: "work")                     // [ToolsetInfo]
try await tools.setToolsetEnabled(name: "web", enabled: true)
try await tools.toolsetConfig(name: "web")                    // ToolsetConfig
try await tools.toolsetModels(name: "image_gen", provider: "…") // JSONValue
try await tools.setToolsetModel(name: "image_gen", model: "…", provider: "…")
try await tools.setToolsetProvider(name: "web", provider: "firecrawl", capability: "search")
try await tools.saveToolsetEnv(name: "web", env: ["FIRECRAWL_API_KEY": "…"])
try await tools.runToolsetPostSetup(name: "web", key: "…")
try await tools.terminalBackends()                            // JSONValue
try await tools.setTerminalBackend(backend: "docker")
```

### `ConfigEnvironmentCapabilitiesService`

```swift
let env = ConfigEnvironmentCapabilitiesService(http: http)
try await env.config(profile: "work", includeDefaults: true)  // JSONValue
try await env.updateConfig(ConfigUpdate(config: .object([...]), unset: nil, profile: "work"))
try await env.env(profile: "work")                            // [String: EnvVarInfo]
try await env.setEnv(key: "OPENAI_API_KEY", value: "…")       // 拒绝脱敏占位符
try await env.deleteEnv(key: "OPENAI_API_KEY")
try await env.revealEnv(key: "OPENAI_API_KEY")                // RevealedEnvValue（高风险，显式调用）
try await env.validateProvider(key: "OPENAI_API_KEY", value: "…")
```

- `EnvVarInfo.redactedValue` 只作展示；`setEnv` 与 `saveToolsetEnv` 在客户端就识别并拒绝 `«redacted…`、`«redacted-secret»`、`***`、`xxxx...xxxx`，**不发请求**；服务端同样会 400/409。
- `revealEnv` 返回真实值：仅用于用户明确点击“查看/复制”；调用方不得打印/落盘/写日志；服务本身不记录任何请求/响应报文。

### `AutomationsService`

```swift
let autos = AutomationsService(http: http)
try await autos.jobs(profile: "all")                          // [CronJob]
try await autos.job(id: "j1", profile: "work")                // CronJob
try await autos.runs(jobID: "j1", profile: "work", limit: 20) // JSONValue
try await autos.createJob(CronJobCreate(schedule: "0 9 * * *", prompt: "…", name: "Daily"))
try await autos.pausedTarget(draftID: "…", profile: "work")   // PausedCronTarget
try await autos.createPausedJob(draftID: "…", request: create, profile: "work",
                                expectedProfile: "work", expectedInstall: "…")
try await autos.deliveryTargets(profile: "work")              // [CronDeliveryTarget]
try await autos.updateJob(id: "j1", updates: ["name": .string("…")])
try await autos.pauseJob(id: "j1")                            // CronJob
try await autos.resumeJob(id: "j1")                           // CronJob
try await autos.triggerJob(id: "j1")                          // CronJob
try await autos.cancelJob(id: "j1")                           // CronCancelResult
try await autos.deleteJob(id: "j1", profile: "work", undoSession: nil)
try await autos.blueprints(profile: "work")                   // JSONValue
try await autos.instantiateBlueprint(blueprint: "morning-brief", values: ["topic": .string("AI")])
```

- `CronJobCreate` 支持：`paused`、`pausedReason`、`prompt`、`schedule`、`name`、`deliver`、`repeatRule`（JSON 键 `repeat`；`CronRepeatValue.count(3)` / `.forever` / `.once` / `.text("3")`）、`skills`、`model`、`provider`、`baseURL`、`script`、`contextFrom`（JSONValue，字符串或数组）、`enabledToolsets`（空数组保留）、`workdir`、`noAgent`、`timezone`、`graceMinutes`、`catchUp`、`wrapResponse`。
- `CronJob` 宽松解码：`schedule` 保留原始 JSON（对象或字符串）；未知字段忽略；缺失 `enabled` 默认 false；含 `next_run_at/last_run_at/state/deliver`、`repeatRule`（JSON 键 `repeat`）等。

## 2. 支持的端点（全部按 M1 源码）

### 2.1 Capabilities

| 服务 | 方法 | 路径 |
|---|---|---|
| Models | GET | `/api/model/info` |
| Models | GET | `/api/model/options?refresh=&include_unconfigured=&explicit_only=&picker_usage=` |
| Models | GET | `/api/model/recommended-default?provider=` |
| Models | POST | `/api/model/set` |
| Skills | GET | `/api/skills` |
| Skills | PUT | `/api/skills/lock` |
| Skills | PUT | `/api/skills/toggle` |
| Skills | GET | `/api/skills/content?name=&path=` |
| Skills | POST | `/api/skills` |
| Skills | PUT | `/api/skills/content` |
| Plugins | GET | `/api/dashboard/plugins` |
| Plugins | GET | `/api/dashboard/plugins/hub` |
| Plugins | GET | `/api/dashboard/plugins/catalog` |
| Plugins | POST | `/api/dashboard/agent-plugins/install` |
| Plugins | POST | `/api/dashboard/agent-plugins/update-all` |
| Plugins | POST | `/api/dashboard/agent-plugins/activate` |
| Plugins | POST | `/api/dashboard/agent-plugins/{name}/enable` / `disable` |
| Plugins | POST | `/api/dashboard/agent-plugins/{name}/update` |
| Plugins | DELETE | `/api/dashboard/agent-plugins/{name}` |
| MCP | GET/POST/PUT | `/api/mcp/servers` |
| MCP | DELETE | `/api/mcp/servers/{name}` |
| MCP | POST | `/api/mcp/servers/{name}/test?refresh=` |
| MCP | POST | `/api/mcp/servers/{name}/auth` |
| MCP | GET/DELETE | `/api/mcp/oauth/flows/{flow_id}` |
| MCP | GET | `/api/mcp/oauth/callback/{server_name}?code=&state=&error=&iss=` |
| MCP | PUT | `/api/mcp/servers/{name}/enabled` |
| MCP | PUT | `/api/mcp/servers/{name}/tools` |
| MCP | GET/POST | `/api/mcp/catalog` / `/api/mcp/catalog/install`（已移除，install 恒 410） |
| Toolsets | GET | `/api/tools/toolsets` |
| Toolsets | PUT | `/api/tools/toolsets/{name}` |
| Toolsets | GET | `/api/tools/toolsets/{name}/config` |
| Toolsets | GET | `/api/tools/toolsets/{name}/models?provider=` |
| Toolsets | PUT | `/api/tools/toolsets/{name}/model` / `provider` / `env` |
| Toolsets | POST | `/api/tools/toolsets/{name}/post-setup` |
| Toolsets | GET/PUT | `/api/tools/terminal/backends` / `/api/tools/terminal/backend` |
| Config/Env | GET/PUT | `/api/config` |
| Config/Env | GET | `/api/config/defaults`、`/api/config/schema` |
| Config/Env | GET | `/api/env` |
| Config/Env | PUT/DELETE | `/api/env`（DELETE 带 body `{key}`） |
| Config/Env | POST | `/api/env/reveal`（高风险） |
| Config/Env | POST | `/api/providers/validate` |

### 2.2 Automations

| 方法 | 路径 |
|---|---|
| GET | `/api/cron/jobs?profile=all|...` |
| GET | `/api/cron/jobs/{job_id}` |
| GET | `/api/cron/jobs/{job_id}/runs?limit=` |
| POST | `/api/cron/jobs` |
| GET/POST | `/api/cron/jobs/paused/{draft_id}?profile=&expected_profile=&expected_install=` |
| GET | `/api/cron/delivery-targets` |
| PUT/DELETE | `/api/cron/jobs/{job_id}`（DELETE 支持 `undo_session`） |
| POST | `/api/cron/jobs/{job_id}/pause`、`resume`、`trigger`、`cancel` |
| GET | `/api/cron/blueprints` |
| POST | `/api/cron/blueprints/instantiate` |

## 3. 未实现项 / 后续

- **WS `cron.*`**：`cron.submit` / `cron.cancel` / `cron.recover` / `cron.status` 留在 WS 层（本服务仅 REST）；会话/事件层接入后补。
- Models：`/api/model/auxiliary`、`/api/model/moa`（读/写 MoA 配置）未包装。
- Skills：Hub 安装/卸载/更新（`/api/skills/hub/*`）未包装；当前核心为列表/锁/开关/内容读写/创建。
- Plugins：`/api/dashboard/plugins/rescan`、`auto-update` 读写、`plugin-providers`、`plugins/{name}/visibility`、插件静态资源未包装。
- MCP：`/api/mcp/catalog/install` 仍在源码中被移除（410），仅保留错误映射；无新目录实现。
- Tools：`browser/real-profile`、`computer-use/status|permissions/grant` 未包装；终端后端已包装。
- Config：`/api/config/issues`、`/api/egress/status`、`/api/providers/custom-endpoints*` 未包装。
- Automations：`POST /api/cron/fire`（NAS JWT webhook，非 dashboard 会话）未包装；cron 输出/行动审批等属于其它线。
- 未实现任何 Sessions/Messages/Transport/Auth 共享文件改动；未改 `Package.swift`。

## 4. 安全 / 错误语义与风险

- **敏感值**：服务不写日志、不落盘；`EnvVarInfo` 只存脱敏预览；`setEnv`/`saveToolsetEnv` 拒绝占位符写回；`revealEnv` 是显式高风险方法，调用方必须只在用户明确操作时调用且不得记录返回值。`ModelAssignment.apiKey`、`MCPServerCreate.bearerToken`、`setToolsetEnv` 值等只进入请求体，不进日志。
- **401/403**：401 表示未登录/登录过期；若使用 `AuthSession` + `HTTPClient.authProvider`，由上层决定刷新/重登，本服务不自动刷新。403 可能是权限、CSRF/来源或 managed install 锁定；不要重试。
- **409**：常见于：重复技能名、MCP 服务器名已存在或由插件提供、包管理安装的 config 保存、cron 暂停已结束任务、trigger 已被其它 scheduler 认领、paused 草稿目标不匹配、技能被 revoke 时启用。客户应展示 `error.errorDescription`，不要自动重试同一写请求。
- **429**：`env/reveal`（5 次/30s）、MCP OAuth 并发、api 限流；`HTTPClient` 已解析 `Retry-After` 到 `.rateLimited(retryAfter:)`，按值退避。
- **503**：可能为 code skew（要求重启服务端）、storage busy、runtime draining；`NexusHermesError.server(status:503)`，不自动升级/重启生产。
- **410**：`POST /api/mcp/catalog/install` 已移除；调用即错误，改用 `addServer`。
- **宽松解码**：未知字段忽略；`ModelInfo`/`MCPServer`/`Toolset*`/`CronJob` 等缺失字段有默认值；`schedule`、`tools`、`usage`、`models` 等易变结构保留 `JSONValue`。
- **路径编码**：`HTTPClient.makeURL` 用 `URLComponents.path` 自动编码空格等；`pathComponent` 不再预先编码，避免 `%20` 二次编码。插件/MCP 名称含 `/` 时按服务端路由形态处理。
- **权限边界**：全部端点沿用 Hermes 单 owner 模型；`GET /api/dashboard/plugins/hub|catalog`、插件安装/更新、MCP OAuth、`env/reveal`、`providers/validate` 等带 `_require_token`/会话校验，需使用已认证的 `HTTPClient`（gated 模式 cookie/Bearer，loopback 需 session token；`HTTPAuth.sessionToken` 同时带 Bearer 与 `X-Hermes-Session-Token`）。
- **不保证端到端联调**：本批单测全部使用注入的 `MockHTTPTransport` 与合成数据；未在真实 gateway 上执行写操作（不修改生产）。

## 5. 测试

- 命令：`source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`
- 新增：`Tests/NexusHermesKitTests/CapabilitiesTests.swift`（18 项）、`AutomationsTests.swift`（9 项）；原 51 项保持通过，共 **78 项 0 失败**。
- 覆盖：URL 组装（含 profile/refresh/limit 查询）、请求方法与 body 编码、Bearer 注入、宽松解码（未知字段/缺失字段/schedule 字符串或对象）、空列表、401/403/404/409/429/503/410 分类、昂贵模型确认、env 脱敏占位符不写回且不发请求、cron 创建/暂停/恢复/触发/取消/删除/草稿/blueprint/delivery targets、repeat 值编码（数字/forever）、错误消息。

## 6. 合并注意点

- 仅新增：`Sources/NexusHermesKit/Capabilities/*.swift`、`Sources/NexusHermesKit/Automations/*.swift`、测试文件、本文档；`Capabilities/README.md` 更新为实际说明。未触碰共享 Transport/Auth/Protocol/Support、`Package.swift`、workflow、master。
- 与另一服务线（Sessions/Messages 状态层）无文件重叠；公共类型名均带服务语义（`ModelInfo`、`CronJob`、`MCPServer` 等），若另一线也定义同名类型，集成者需统一或加模块前缀（当前包为单一 module）。
- `CapabilitiesHTTP` 为 internal 小工具，仅新增文件使用；不改 `HTTPClient` 的 `postJSON/putJSON`（它们不接受 query，本服务用 `HTTPClient.json(...)` 带 query + `encodeJSON` 封装）。
- 契约变化风险：上游 `GET /api/config`/`/api/env`/skills 等响应字段可能继续扩展；类型化模型默认忽略未知字段，复杂结构用 `JSONValue`，后续按 M1 巡检更新。
