# 21 · Codex 接入可行性验证（Nexus v0.3.1）

> 日期：2026-12-24 CST。范围：只读探测 + 最小适配器原型 + 一次真实往返。
> 约束：未改 `prototype/server.py` / `app.js` / `releases`，未重启服务，未安装系统软件，未 git commit/push。
> 凭据：全程不记录、不回显、不写入产物；ARK key 只从本地 600 文件读取注入。

## 1. 结论先行

**Codex 不是“不可接入”。本机容器里没有 codex CLI 只是事实之一，真实可用路径在 VPS 主机上。**

| 路径 | 状态 | 证据 |
|---|---|---|
| 容器内直接跑 codex CLI | **不可用** | PATH 与常见路径无 codex；`/opt/data/home/.codex` 不存在 |
| VPS `codex` CLI + ChatGPT 登录 + 7893 代理 | **可用且已实测** | `codex-cli 0.173.0`；`auth_mode=chatgpt`；`codex exec` 返回 `LINK_OK`；app-server JSON-RPC 返回 `NEXUS_PROBE_OK`，`turn/completed`，12,142 tokens |
| Mac `codex` CLI 0.179.0 + ChatGPT 登录 | **可用（未做真实轮次）** | `/Users/xuanbo/.local/bin/codex`；`Logged in using ChatGPT`；桌面 App 内置 0.144.0-alpha.4 且 app-server 在跑 |
| ARK 模型 API（`chat/completions` 与 `/responses`） | **可用且已实测** | 两个端点均 HTTP 200，返回 `ARK_OK`；chat 13 tokens、responses 40 tokens |
| Codex CLI + ARK `wire_api=responses` | **可用且已实测，但慢且贵** | 返回 `ARK_CODEX_OK`，exit 0，58.7s，tokens used 99,070 |
| OpenAI API | **不可用：缺 API key** | 本地无 `OPENAI_API_KEY`；VPS/Mac `auth.json` 均为 ChatGPT 登录、无 API key；无 key 访问 `/v1/models` 返回 401 |
| Codex Cloud | **鉴权链路可用，当前无任务** | `codex cloud list`（经代理）返回 `No tasks found.` |
| VPS 既有 C152 Codex 网关 8651 | **存在但未使用** | 只监听 127.0.0.1；无 token 访问 `/health` 返回 401；容器内无 `CODEX_GATEWAY_TOKEN`；单任务异步 `codex exec` 封装，不是会话接口 |

**最短结论**：生产接入可用 **SSH → VPS `codex app-server --listen stdio://`** 这条真实路径；本仓库已提交可运行的最小适配器与测试。当前缺的不是“Codex 本体”，而是：容器内本地 CLI、OpenAI API key、个人 ChatGPT 登录的长期稳定性/代理依赖、ARK key 的正式环境注入、以及 `server.py` 接线（本轮按约束不改）。

## 2. 官方资料与协议依据

- Codex App Server 官方文档：<https://learn.chatgpt.com/docs/app-server>（2026-12-24 抓取成功）
  - 协议：JSON-RPC 2.0，线上可省略 `"jsonrpc":"2.0"` 头；stdio 传输为 **newline-delimited JSON（JSONL）**。
  - 流程：`initialize` → `initialized` 通知 → `thread/start` → `turn/start`；流式事件 `item/agentMessage/delta`、`item/completed`、`turn/completed`。
  - 传输：`stdio`、`ws://`、`unix://`（Unix socket 走 WebSocket Upgrade）、`off`。
- 开源仓库与 app-server 实现：<https://github.com/openai/codex>、<https://github.com/openai/codex/tree/main/codex-rs/app-server>
  - 原始 README：<https://raw.githubusercontent.com/openai/codex/main/codex-rs/app-server/README.md>（抓取成功）
- OpenAI API 鉴权文档：<https://platform.openai.com/docs/api-reference/authentication>（抓取成功，200）
- 本地 ARK 连接说明：`/opt/data/.codex_ark_connect.md`（600；值不在本报告出现）
  - 端点：`https://ark.cn-beijing.volces.com/api/v3`
  - 模型：`deepseek-v4-1-flash-261017`
  - 已实测 `POST /chat/completions` 与 `POST /responses`。
- Codex CLI 自身命令面（VPS 0.173.0 / Mac 0.179.0 实测 `--help`）：
  - `app-server`（`daemon` / `proxy` / `generate-json-schema` / `--listen stdio://`）
  - `exec`（非交互）、`cloud`（`list`/`exec`/`status`）、`login status`、`doctor`
  - `codex --version` 输出 `codex-cli 0.173.0` 或 `codex-cli 0.179.0`。

### 协议实测注意事项
- 按官方文档在 `initialize` 响应后发送 `{"method":"initialized","params":{}}`，这是完整握手的一部分。
- 本次首轮手工探测**漏发 `initialized`** 时，0.173.0 仍会流式返回 `item/agentMessage/delta` 与 `thread/status/changed:idle`，但未收到 `turn/completed`；按文档补上 `initialized` 后，`turn/completed` 正常出现。适配器按完整官方流程实现，并把“仅 idle”作为极端兜底且显式标记 `terminal_event`，不伪造内容。

## 3. 真实环境盘点（只读）

### 3.1 Nexus 容器（本机）
- hostname：`9b6c9a0c93ff`；用户 `hermes`。
- `codex` CLI：PATH 无；常见路径 `/usr/local/bin/codex`、`/usr/bin/codex`、`/opt/data/home/.local/bin/codex` 均不存在；`/opt/data/home/.codex` 不存在。
- 环境变量键名（只列相关）：`env_relevant_keys=[]`；无 `OPENAI_API_KEY`、无 `ARK_API_KEY`。
- 容器有 `http_proxy`/`https_proxy`/`NO_PROXY` 等代理环境键（不打印值）。
- 外网未授权探测：ARK `/api/v3/models` → 401（可达）；OpenAI `/v1/models` → 401（可达）。
- ARK 本地文件：`/opt/data/.codex_ark_connect.md` 存在，权限 `600`，key 存在（46 字符、`ark-` 前缀），与 `/opt/data/.ark_ds4vf_key` 哈希一致。

### 3.2 VPS（`root@120.53.91.20`，SSH key `/opt/data/.ssh/id_vault`）
- SSH：通（probe `ssh_ok=true`）。
- `codex`：`/usr/local/bin/codex` → `codex-cli 0.173.0`。
- 登录态：`codex login status` → `Logged in using ChatGPT`；`/root/.codex/auth.json`：`auth_mode=chatgpt`，`has_openai_api_key=false`，有 `access_token/refresh_token/id_token` 等（不读值）。
- 配置：`model="gpt-5.6-luna"`，默认 provider `openai`，未定义额外 `model_providers`；`approval_policy=on-request`，`sandbox_mode=workspace-write`（适配器显式覆盖为 read-only/never）。
- `app-server daemon`：`status=running`，`managedCodexVersion=0.180.0`，`appServerVersion=0.180.0`，`cliVersion=0.173.0`，控制 socket 存在；进程扫描 app-server 相关进程 2 个。
- 网络：直连 `chatgpt.com` → `000`（超时）；经 `127.0.0.1:7893` → `200`；ARK `/models`（无鉴权）→ `401`。
- `codex cloud list`（经 7893 代理）：rc=0，`No tasks found.`。
- C152 网关：`/opt/c152-codex-gateway/codex_gateway.py` 存在；`127.0.0.1:8651/health` 无 token → 401（需要 `X-Codex-Token`）。源码显示它是 `/srv/codex-watch` 下单任务串行 `codex exec` 封装（`/jobs` 异步提交、`/jobs/<id>` 轮询），不提供会话/流式聊天。

### 3.3 Mac（`ssh mac`，`xuanbo@MacBookPro`，macOS 15.8.4）
- `codex`：`/Users/xuanbo/.local/bin/codex` → `codex-cli 0.179.0`。
- 登录态：`Logged in using ChatGPT`；`auth_mode=chatgpt`，无 API key。
- 配置：`model="gpt-5.6-luna"`，默认 provider `openai`；已定义 `[model_providers.volcengine_ark]`（`wire_api="responses"`，`env_key="ARK_API_KEY"`，`base_url` 指向 ARK）。
- 桌面 App：`/Applications/ChatGPT.app/Contents/Resources/codex` → `codex-cli 0.144.0-alpha.4`；App 内的 `app-server` 进程在跑（1 个）。
- 代理：`127.0.0.1:7890` 存在；手工 `curl` 曾返回 200（10s 超时退出 28、已收到 71KB）；本次自动探针 15s 返回 `000`，说明该路径慢/不稳定，不作为本轮主验证路径。
- `ARK_API_KEY` 在 SSH 非交互环境未见；ARK 直连 `/models` → 401（可达）。

## 4. 路径逐条核实

### 4.1 Codex CLI `app-server` / JSON-RPC（主路径，已实测）
- 连接方式（适配器默认）：
  `ssh -i /opt/data/.ssh/id_vault -o BatchMode=yes root@120.53.91.20 'env HTTPS_PROXY=... /usr/local/bin/codex app-server --listen stdio://'`
- 握手与调用：
  1. `initialize`（`clientInfo` + `capabilities`）
  2. `initialized`
  3. `thread/start`（`cwd=/tmp`、`sandbox=read-only`、`approvalPolicy=never`、`ephemeral=true`）
  4. `turn/start`（`input=[{type:"text",...}]`）
  5. 接收通知：`item/started` / `item/agentMessage/delta` / `item/completed` / `thread/tokenUsage/updated` / `turn/completed`
- 实测（探针 `--live`，2026-12-24 02:58 CST 左右）：
  - 回复 `NEXUS_PROBE_OK`（精确匹配）
  - `status=completed`，`terminal_event=turn/completed`
  - `session_id=01a2a444-5787-7b51-a7b4-ba713bc6903a`，`turn_id=01a2a444-57e2-7120-92f9-b69fc0b7918f`
  - usage：`totalTokens=12142`，`inputTokens=12132`，`cachedInputTokens=10368`，`outputTokens=10`
  - delta 事件 6 个，总耗时 16,718ms
  - 结果：`results/codex_probe_v031.json` → `summary.verdict="real_path_verified"`
- 适配器测试：`CODEX_LIVE_TEST=1 python3 -m unittest prototype/tests/test_codex_adapter.py -v` → **6 tests OK**（31.808s；含离线 5 个 + live 1 个）。
- `thread/list` 实测：适配器 `list_sessions(limit=3)` 返回 3 个既有线程元数据（0.56s，未读取正文；`status=notLoaded`）。
- 已知观察：`codex app-server proxy` 在 CLI 0.173.0 与 managed 0.180.0 上探测均未返回字节（stdin 保持打开时也如此）。根因未定位（docs 说明 Unix socket 是 WebSocket Upgrade，CLI proxy 与 daemon 版本/传输可能不匹配）。因此适配器**不依赖 daemon**，每次启动自己的 stdio app-server；daemon 仍在运行，未重启/未修改。

### 4.2 Codex CLI `exec`（已实测，适合任务型/非交互）
- 命令：`codex exec --sandbox read-only --cd /tmp --skip-git-repo-check --ephemeral ... "Reply with exactly: LINK_OK"`（经 7893 代理）。
- 结果：输出 `LINK_OK`，exit 0，`tokens used 3,341`，session id `01a2a434-...`。
- 用途：C152 网关已在用的形态；适合一次性任务，不适合 Nexus 的会话/流式交互契约。适配器选择 app-server 而非 exec。

### 4.3 ARK 连接配置与 Codex CLI 自定义 provider
- ARK 直连（脚本从 600 文件读 key 注入）：
  - `/chat/completions`：HTTP 200，891ms，`ARK_OK`，13 tokens。
  - `/responses`：HTTP 200，794ms，`ARK_OK`，40 tokens。
  - `/responses` 支持 Codex 0.177.3+ 所需的 `wire_api="responses"`（Mac 配置注释也这样写）。
- Codex CLI + ARK 实测（VPS 0.173.0，手工）：
  - 通过 `-c model_provider="volcengine_ark" -c model="deepseek-v4-1-flash-261017"` 及 provider 配置覆盖，key 经 stdin 注入远端 env（未进命令行/日志）。
  - 输出 `ARK_CODEX_OK`，exit 0，58.7s，`tokens used 99,070`；stderr 出现连 `chatgpt.com/backend-api/ps/mcp` 失败的日志（因同时存在 ChatGPT 登录态，与 ARK 推理无关），但回合成功。
  - 结论：这是**真实可用**的免 ChatGPT 额度方案，但最小一句就烧 99k tokens、耗时近 1 分钟，不适合作为默认；若启用，需先做成本/用量评估。
- 注意：ARK 是模型 API，不是 Codex 智能体；没有 Codex CLI 就没有 Codex 的会话/工具/审批能力。直接接 ARK 只能得到“模型通道”，不能冒充 Codex 在线。

### 4.4 OpenAI API（阻塞）
- 容器无 `OPENAI_API_KEY`；`/opt/data/.env` 仅有 `API_SERVER_KEY`、`WEIXIN_TOKEN`、`DEEPSEEK_API_KEY`、`TELEGRAM_BOT_TOKEN` 等键，无 OpenAI key。
- VPS/Mac 的 `auth.json`：`auth_mode=chatgpt`、`OPENAI_API_KEY` 为空；Codex 是用 ChatGPT 登录态，不是 API key。
- 未授权 `api.openai.com/v1/models` → 401（网络可达）。
- 没有用 ChatGPT OAuth token 去调 OpenAI Platform API（协议上不是 API key，也不应尝试）。

### 4.5 Codex Cloud
- `codex cloud list` 经 7893 代理返回 `No tasks found.`；说明 ChatGPT 认证到 Cloud 列表链路可用。
- 未提交 `cloud exec`（会产生远端任务，超出只读探测范围）。Cloud 并不能替代本地 Nexus 会话接入；它需要仓库/环境配置。

### 4.6 既有 VPS C152 网关
- 位置：`/opt/c152-codex-gateway/codex_gateway.py`，监听 `127.0.0.1:8651`，环境变量需 `CODEX_GATEWAY_TOKEN`，请求头 `X-Codex-Token`。
- 只读探测：无 token `/health` 返回 401；容器内 127.0.0.1 不是 VPS loopback，无法直连；本地未发现 `CODEX_GATEWAY_TOKEN` 配置（不在 `/opt/data/.env` 等已查键名中）。
- 接口形态：`POST /jobs {"task":...}` → 202 job_id；`GET /jobs/<id>` 轮询；内部 `codex exec --sandbox workspace-write --cd /srv/codex-watch --ephemeral`。**单任务、异步、非会话流式**，与 Nexus 的会话/SSE 契约不匹配，本轮未采用。

## 5. 适配器原型

文件：
- `prototype/adapters/codex_adapter.py`（标准库实现，不依赖 server）
- `prototype/tests/test_codex_adapter.py`（5 个离线单测 + 1 个可选 live 测试）
- `results/codex_probe_v031.json`（探针产物，无密钥）
- `results/codex_roundtrip_v031.txt`（真实往返证据日志）
- `results/codex_adapter_tests_v031.log`（测试输出）

主要 API：
- `CodexAdapter(CodexSettings(...))`
- `health()` → `{id,status,version,auth,latency_ms,detail}`
  - 远端走 SSH `codex --version` + `codex login status`；本地/测试命令走 app-server 握手。
- `server_info()` → 启动 app-server 并完成 `initialize/initialized`（不调用模型）。
- `list_sessions(limit=20)` → `thread/list` 归一为 `{id,title,agent,live,created_at,updated_at,cwd,model,...}`。
- `create_session(title=None)` → `thread/start`（read-only、approval never、ephemeral 可配）+ 可选 `thread/name/set`。
- `send_message(session_id, text, emit=None, timeout=None)` → `turn/start` + 流式事件归一：
  - `delta`：`item/agentMessage/delta`
  - `tool`：`item/started` / `item/completed` 中的命令/MCP/文件变更/搜索
  - `error`：失败/不可重试 error
  - `done`：成功完成，返回最终文本、session_id、turn_id、terminal_event、usage
- `stop(session_id)` → `turn/interrupt`（需与 `send_message` 串行使用；当前单连接设计）。
- `close()` → 关闭 stdin 并回收远端 app-server 进程。

默认配置：`ssh_key=/opt/data/.ssh/id_vault`、`ssh_target=root@120.53.91.20`、`remote_bin=/usr/local/bin/codex`、`proxy=http://127.0.0.1:7893`、`cwd=/tmp`、`sandbox=read-only`、`approval_policy=never`、`ephemeral=False`。
适配器**不读取** `auth.json` 或 ARK key；登录态由远端 Codex 管理；错误信息做邮箱/令牌形态脱敏。

测试命令与结果：
```bash
# 离线（假 app-server，完整 JSON-RPC 事件流）
python3 -m unittest prototype/tests/test_codex_adapter.py -v
# 结果：5 个单测通过，1 个 live 跳过

# 真实往返（消耗一次 ChatGPT 额度）
CODEX_LIVE_TEST=1 python3 -m unittest prototype/tests/test_codex_adapter.py -v
# 结果：6 tests OK（31.808s），回复 NEXUS_CODEX_OK
```

已知限制/未实现：
- 未接 `prototype/server.py` 的 `/api/agents/codex`，按本轮约束不改 server/app/releases；因此 Nexus UI 仍按旧逻辑显示 unavailable。
- 未实现历史消息回放映射（`thread/read` / `thread/turns/list`）；可后续补 `messages()`。
- 未做同一实例并发 `send_message`/`stop`（单连接串行）；真接入时需每会话/每请求选择连接策略。
- 每个适配器实例启动一个远端 app-server；未复用 VPS 常驻 daemon（因 proxy 探测无输出）。
- 依赖 SSH key、VPS 上的 ChatGPT 登录态与 7893 代理；个人登录刷新/失效时需用户重新授权。

## 6. 证据分级（按规范）

**官方文档支持**
- app-server 使用 JSON-RPC 2.0 / stdio JSONL；`initialize` → `initialized` → `thread/start` → `turn/start`；`item/agentMessage/delta`、`turn/completed`；`thread/list`、`thread/name/set`、`turn/interrupt`；`sandbox`/`approvalPolicy` 参数。
- `exec` 非交互模式；`cloud` 子命令；OpenAI API 使用 API key Bearer。

**实测通过（本轮）**
- VPS `codex-cli 0.173.0`、`auth_mode=chatgpt`；`codex exec` 返回 `LINK_OK`（3,341 tokens）。
- VPS app-server JSON-RPC 真实轮次返回 `NEXUS_PROBE_OK`、`turn/completed`（12,142 tokens，16.7s）；适配器 live 测试通过。
- ARK `/chat/completions` 与 `/responses` 均 200 且回复 `ARK_OK`。
- Codex CLI + ARK `responses` 返回 `ARK_CODEX_OK`（99,070 tokens，58.7s）。
- `codex cloud list` 经代理返回 `No tasks found.`。
- 容器内无 codex；VPS 直连 chatgpt 不通、7893 代理通；VPS C152 网关 401 无 token；daemon 0.180 在运行。

**未验证（不据此下结论）**
- Mac 上用 `codex 0.179.0` 做真实轮次（本次只验证版本/登录/配置/进程）。
- OpenAI Platform API 带真实 key 调用（当前无 key）。
- Codex Cloud 提交 `exec` 与结果回写（只做了 `list`）。
- VPS 常驻 app-server daemon 的会话复用/remote-control 配对/MFA（未重测）。
- ARK key 的余额、长期额度、Codex+ARK 的批量成本曲线（仅观察到一次 99k tokens）。
- app-server 历史回放、并发 stop、长会话稳定性、多用户隔离。

## 7. 缺口与最短解除条件

| 缺口 | 证据 | 谁提供/做什么 | 如何验证 |
|---|---|---|---|
| 容器内无本地 codex CLI | `local.codex_cli_in_path=null`，无 `~/.codex` | 当前无需解除：走 SSH 到 VPS 已可用。若要求容器内直跑，由用户/运维批准安装 codex 或把适配器部署到 VPS | `codex --version`；`codex login status`；最小 `exec` |
| 无 OpenAI API key | 本地/VPS/Mac 均无 `OPENAI_API_KEY`；未授权 API 401 | 用户提供 API key 或授权 API 计费；注入环境变量（不落日志） | 带 key 调一次 `/v1/responses`；或 Codex `login --with-api-key` 后状态为 api_key |
| ChatGPT 登录依赖个人账号 + VPS 代理 7893 | `auth_mode=chatgpt`；直连 chatgpt 000、代理 200 | 用户保持登录有效；运维保持 7893 代理。登录过期时由用户本人走 device auth（可能涉及 MFA） | `codex login status`；`curl -x 127.0.0.1:7893` 200；一次最小 `exec` |
| ARK key 只在 600 文件、未注入 env | `env_relevant_keys=[]`；note 有 key（46 位） | 用户/运维在启动器里从本地 600 文件注入 env；禁止打印、禁止进日志 | `scripts/codex_probe.py --live` 显示两个端点 200；需监控余额 |
| ARK+Codex 成本/时延 | 最小句 58.7s、99,070 tokens；ChatGPT 路径同一类最小句 12k tokens/17s | 用户决定是否启用 ARK fallback；先用探针/小流量评估 | 固定小任务对比 token/时延；设预算上限 |
| `app-server proxy` 不返回数据 | 0.173 CLI 与 0.180 managed 均探测无字节；daemon 本身 running | 不阻塞：适配器用直接 stdio；若要复用 daemon 会话，另行定位 WebSocket-over-Unix 传输 | 用 daemon socket 的 WebSocket 客户端发 `initialize` 得响应 |
| Codex Cloud 无任务 | `cloud list` 返回 `No tasks found.` | 用户创建 Cloud 环境/任务后可用；不影响本地会话 | `codex cloud list` 出现任务；`cloud exec` 成功 |
| 现有 VPS 网关缺容器侧 token | 网关 `/health` 401；容器无 `CODEX_GATEWAY_TOKEN` | 若要复用它，由用户/运维提供 token 或经 SSH 转发；但它是单任务接口 | 带 `X-Codex-Token` 请求 `/health` 得 200；提交最小 task 轮询完成 |
| 未接入 Nexus server/UI | 按约束未改 `server.py`/`app.js` | 后续由 lead 将适配器接进 `_agent_codex` 与会话/SSE 接口；决定默认用 ChatGPT 还是 ARK | `/api/agents` 中 codex 状态来自真实探测；会话收发实测 |

**最短解除（给下一步）**
1. 若现在就要在 Nexus 里出现可聊天的 Codex：无需新买凭据，直接以现有 `prototype/adapters/codex_adapter.py` 为上游，完成 `server.py` 接线（本轮不改，留给 lead）；依赖 `/opt/data/.ssh/id_vault`、VPS ChatGPT 登录、7893 代理。
2. 若要求容器自包含：安装 codex CLI 并由用户本人做一次登录（device auth；可能需 MFA），或把适配器进程放到 VPS。
3. 若要绕开 ChatGPT 额度/登录：提供 OpenAI API key（走 API），或用已有 ARK key 走 Codex 自定义 provider（`wire_api=responses`），但先接受 99k tokens/最小句的成本。
4. 若只需要模型对话而非 Codex 智能体：ARK 两个端点已可用；应另做模型适配器，不要在 UI 冒充 Codex。

## 8. 复现与产物

```bash
cd /opt/data/nexus
# 只读探测（不调模型）
python3 scripts/codex_probe.py --out results/codex_probe_v031.json
# 含最小真实调用（ARK 两次 + Codex 一次只读 ephemeral 轮次）
python3 scripts/codex_probe.py --live --out results/codex_probe_v031.json
# 离线单测
python3 -m unittest prototype/tests/test_codex_adapter.py -v
# 真实往返测试
CODEX_LIVE_TEST=1 python3 -m unittest prototype/tests/test_codex_adapter.py -v
```

产物：
- `scripts/codex_probe.py`
- `results/codex_probe_v031.json`（无密钥/令牌/邮箱；`summary.verdict=real_path_verified`）
- `prototype/adapters/codex_adapter.py`
- `prototype/tests/test_codex_adapter.py`
- `results/codex_roundtrip_v031.txt`
- `results/codex_adapter_tests_v031.log`

> 历史文档 `docs/01`、`docs/17` 中“无 codex CLI / 未取得可用接口”的结论基于当时只查了容器与 Mac PATH；本轮补充核对了 VPS `/usr/local/bin/codex`、VPS daemon 与 Mac `~/.local/bin/codex`，以本报告与 `results/codex_probe_v031.json` 为准。
