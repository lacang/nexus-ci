# Capabilities（模型 / 技能 / 插件 / MCP / 工具集 / 配置环境）

`CapabilitiesService`、`MCPCapabilitiesService`、`ToolsetsCapabilitiesService`、`ConfigEnvironmentCapabilitiesService` 基于共享 `HTTPClient` 封装 Hermes Dashboard/Webapp REST 能力面，端点按 M1 审计源码（`hermes_cli/web_routers/*`）。响应宽松解码：稳定结构用类型化模型（缺字段有默认值），复杂/易变 payload 用 `JSONValue`。

- 模型：`/api/model/info`、`options`、`recommended-default`、`set`（昂贵模型确认由调用方重发）。
- 技能：列表/锁/开关/内容读写/创建。
- 插件：dashboard 列表、hub、catalog、安装/批量更新/激活/启停/更新/删除。
- MCP：服务器 CRUD、test、OAuth flow/callback、enabled/tools、catalog（已移除，install 410）。
- 工具集：列表/开关/config/models/model/provider/env/post-setup、终端后端。
- 配置/环境：config 读/改/defaults/schema；env 读/写/删、显式高风险 reveal；provider validate。
- 安全：不记录请求/响应正文；`setEnv`/`saveToolsetEnv` 拒绝把脱敏占位符写回；`revealEnv` 仅显式调用。

细节见 `docs/hermes-integration/SERVICES-A.md`；Automations（cron）在同级 `Automations/`。
