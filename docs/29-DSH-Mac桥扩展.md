# 29 · DSH Mac 桥扩展（v0.4）

> 2026-12-24。对象：Mac（ssh 别名 `mac`，用户 xuanbo，macOS 15.8.4，Intel x86_64）。
> 只记录事实、探测命令与已知缺口；不含任何 token/key 值。

## 1. 环境事实

| 项 | 实测事实 | 探测命令（只读） |
|---|---|---|
| 系统 | macOS 15.8.4，x86_64 | `sw_vers -productVersion; uname -m` |
| 用户 | xuanbo | `whoami` |
| DSH CLI | `/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh`，版本 `0.3.0-rc.4` | `dsh --version` |
| DSH 桌面 | 运行中（`/Applications/DeepSeek Harness.app/Contents/MacOS/DeepSeek Harness`，加载 `~/.dsh/profiles/desktop`） | `pgrep -fl "DeepSeek Harness"` |
| DSH profiles | `~/.dsh/profiles/desktop`、`headless`、`web` | `ls ~/.dsh/profiles` |
| Codex | `~/.local/bin/codex -> ~/.local/libexec/codex/0.179.0/bin/codex`，`~/.codex/auth.json` 存在 | `codex --version; ls ~/.codex` |
| Python | `/usr/bin/python3` 3.9.6；`zstandard`、`PyYAML 6.0.3` 可导入 | `python3 -c "import zstandard, yaml"` |
| 桥 | `~/.dsh/bridge/bridge.py`，launchd `com.dsh.bridge`，监听 127.0.0.1:8787，经 ssh -R 到宿主机 127.0.0.1:18787，nginx `location /dshmac/` | `launchctl list | grep dsh` |
| 重启脚本 | `~/.dsh/bridge/restart_bridge.sh`（bootout/bootstrap `com.dsh.bridge`，然后 curl /health） | `bash ~/.dsh/bridge/restart_bridge.sh` |
| 备份 | v0.3 备份 `~/.dsh/bridge/bridge.py.bak-v03-20261224-073240`；v0.4 优化前另存 `bridge.py.bak-v04-*` | `ls ~/.dsh/bridge/bridge.py.bak-*` |

DSH CLI 帮助：
- `dsh --help`：`--profile <name>`、`--dump-config`、`--dump-default-config`、`--dump-config-schema`、`--patch`。
- `dsh headless --help`：`--json`（NDJSON run events）、`--session-id <id>`、`--permission-mode <preset>`、`--approval-policy <ask|never>`、`--add-dir <path>`；位置参数留空且 stdin 非 tty 时从 stdin 读任务（源码 `dsh-headless/src/startup.ts`）。

## 2. DSH 持久化会话（`~/.dsh/sessions`）

事实：
- 目录结构：`~/.dsh/sessions/<工作目录编码>/<session-id>/session.v4.jsonl.zstd`。
  - 工作目录编码示例：`--Users-xuanbo-Documents-deepseek-harness-default-workspace--`、`--Users-xuanbo-Downloads-dsh-setup--`、`--Users-xuanbo--`。
  - 当前共 43 个 `session.v4.jsonl.zstd`；会话目录内另有空 `session.lock`。
- 文件是 Zstandard 压缩的 JSONL（事件流），不是明文 JSON；`zstandard` 可解压。
- 第一行 `{"type":"session","version":...,"id":"session-...","createdAt":<ms>,"cwd":"/Users/...","isSeeded":...,"agentPreset":...}`。
- 后续事件通用字段：`type`、`seq`、`time`（毫秒）、`data`（部分带 `surfaceOp`）。
- 标题来源：`{"type":"session/title","seq":...,"time":<ms>,"data":{"title":"...","messageSeqs":[...],"source":{"kind":"fallback"}}}`。
  - 没有该事件时只能用首条 `user/message` 文本回退；`source.kind` 常见 `fallback`（由首条用户消息截断得到）。
- 更新时间：事件流无全局头部字段，最后一条事件 `time` 即最新更新时间；文件 mtime 也随写入更新。
- 其他可读元数据：
  - `~/.dsh/storages/workspace.json`：`tables.workspaces` 有 `path/title/sessionIds/createdAt/updatedAt`（当前 2 个 workspace：`~/Documents/deepseek-harness/default-workspace`、`~/Downloads/dsh-setup`）。
  - `~/.dsh/storages/session_projcache/sessions/<id>.json`：`record.identity` 含 `formatVersion/createdAt/cwd/isSeeded/inheritedEventCount`，`rows` 是投影状态字典；未发现标题/更新时间字段。
- 缺口：会话日志无独立 profile/source 字段；`source` 在桥里统一记为 `dsh`；未合并 `workspace.json` 的 `archivedSessionIds/pinnedSessionIds`；超大日志（单个压缩可达 11MB）全量解析慢，桥实现只扫头部 400 行/2MB 取元数据，`updated_at` 取文件 mtime。

只读探测命令示例：
```bash
python3 - <<'PY'
import json, os, glob, zstandard, io
files = glob.glob(os.path.expanduser("~/.dsh/sessions/*/*/session.v4.jsonl.zstd"))
for sf in files[:1]:
    with open(sf, "rb") as fh:
        r = zstandard.ZstdDecompressor().stream_reader(fh)
        for i, line in enumerate(io.TextIOWrapper(r, encoding="utf-8", errors="replace")):
            o = json.loads(line)
            print(o.get("type"), o.get("time"), list(o.keys()))
            if i > 20: break
PY
```

## 3. DSH 模型配置

事实：
- `dsh --profile headless --dump-config` 输出组合后的 profile 配置（YAML，含 `!!js` 自定义标签与凭据相关引用；不适合直接 `safe_load`）。
- 可直接读取 `~/.dsh/profiles/desktop/cordis.patch.yml` 与 `~/.dsh/profiles/headless/cordis.patch.yml`（PyYAML 可解析）：
  - `id: llm-pi-ai` → `config.providers.<provider>`：
    - `displayName`、`apiKeyEnv`（仅环境变量名，不是值）、`api`、`baseURL`、`models:[{id,name,contextWindow,maxTokens}]`。
    - 当前实测 provider `volcengine`，模型 `id: deepseek-v4-1-flash-261214`、`name: deepseek-v4-1-flash`。
  - `id: agent-default-model` → `config.provider: volcengine`、`config.model: deepseek-v4-1-flash-261214`。
- 桥 `/v2/models` 只返回 `id/name/provider/default/default_provider`，不读取也不返回任何 key。
- 缺口：这是 profile 声明配置，不是供应商在线 `/models` 列表；未验证模型可用性；若未来模型配置写入其他文件/插件，当前解析不会覆盖。

只读检查命令（不打印密钥）：
```bash
python3 - <<'PY'
import yaml, os
for p in ("~/.dsh/profiles/desktop/cordis.patch.yml", "~/.dsh/profiles/headless/cordis.patch.yml"):
    d = yaml.safe_load(open(os.path.expanduser(p), encoding="utf-8"))
    for it in d if isinstance(d, list) else []:
        if it.get("id") in ("llm-pi-ai", "agent-default-model"):
            print(p, it["id"], list((it.get("config") or {}).keys()))
PY
```

## 4. 定时任务（launchd / crontab）

事实：
- `launchctl list` 可看到 `com.dsh.bridge`、`com.dsh.tunnel` 等；`~/Library/LaunchAgents/*.plist` 当前 10 个有效 plist（含 `com.dashao.ark-stt-shim`、`com.dashao.edge-cdp`、`com.dsh.bridge`、`com.dsh.tunnel`、`com.hermes.tunnel` 等）。
- launchd 调度字段来自 plist：`StartInterval`、`StartCalendarInterval`、`KeepAlive`；运行态/上次退出码来自 `launchctl list` 的 PID/Status 列。
- `crontab -l`：`crontab: no crontab for xuanbo`（当前无 cron 任务）。
- 桥 `/v2/schedules` 返回 `{items:[{name,source,schedule,status,last_exit,path}]}`：仅枚举用户 LaunchAgents + crontab；不含系统 LaunchDaemons；cron 无 last_exit。

只读命令：
```bash
launchctl list | grep -i dsh
ls -la ~/Library/LaunchAgents
crontab -l
```

## 5. 系统指标命令（已探明，桥暂未暴露为接口）

可用命令（均在 Mac 上存在）：
- 负载/运行时间：`uptime`、`sysctl -n vm.loadavg`
- 内存：`vm_stat`、`sysctl -n hw.memsize`、`top -l 1 -n 0`
- CPU：`sysctl -n machdep.cpu.brand_string`、`top -l 1 -n 0`
- 磁盘：`df -k` / `df -h`
- 进程：`ps -axo pid,ppid,%cpu,%mem,comm`、`pgrep`
- 电源：`pmset -g batt`
- 系统版本：`sw_vers`
- 网络：`netstat -ibn`

缺口：`/v2/status` 按契约只返回设备/代理/能力信息，未返回 CPU/内存/磁盘/网络指标；设备中心面板 metrics 需由 `device_ops_api.py` 另接（可复用上述只读命令，仍走固定白名单）。

## 6. Mac 桥 v0.4 扩展（实现说明）

- 保留 v0.3：`GET /health`（无鉴权，返回 `{"ok":true,"who":"mac"}`）、`POST /task`（Bearer 鉴权、简报前置、同步 `dsh headless`、`/report` 汇报）。语义未改。
- `/v2/*` 全部要求 `Authorization: Bearer <token>`；token 从 `~/.dsh/bridge/token` 读取，不打印。
- 端点：
  - `GET /v2/status`：online/host/os/bridge/dsh/codex/workspaces_count/capabilities/fetched_at。
  - `GET /v2/workspaces`：白名单根 `~/Projects`、`~/Documents/deepseek-harness-default-workspace`（实际不存在，`exists:false`）、`~/WorkBuddy`、`~/Documents/deepseek-harness/default-workspace`（实际存在）。
  - `GET /v2/directories?path=`：白名单内目录；拒绝隐藏项、凭据目录、符号链接逃逸；目录列举跳过隐藏项与符号链接。
  - `GET /v2/files?path=`：仅文本（UTF-8、无 NUL、<=1MB）；二进制/超限 400 `binary_or_too_large`；不存在 404。
  - `GET /v2/files/download?path=`：白名单内二进制下载（<=20MB），带 Content-Disposition。
  - `POST /v2/files/upload`：`{name,content_base64}`，仅写 `~/Downloads/nexus-inbox/`，拒绝路径分隔/隐藏名/越界文件名，落盘 600。
  - `GET /v2/sessions?limit=30`：读 `~/.dsh/sessions`，头部扫描取 id/title/created_at/cwd；`updated_at`=文件 mtime；缓存 10s。
  - `GET /v2/models`：读 profile patch，返回模型 id/name/provider/default；失败返回空数组+note。
  - `GET /v2/schedules`：LaunchAgents + crontab。
  - `GET /v2/tasks`、`POST /v2/tasks`、`GET /v2/tasks/{id}?after=`、`POST /v2/tasks/{id}/cancel`：
    - 异步 `dsh headless --json`（prompt 写 stdin，避免 argv 长度/前导 `-` 问题），`--session-id` 可选；timeout 1..900s。
    - runs 落盘 `~/.dsh/bridge/runs/<id>.json` 和 `<id>.events.ndjson`；事件逐条累积（seq/ts/type/text/data）。
    - cancel 杀进程组（SIGTERM，2s 后 SIGKILL）；桥启动时把遗留 queued/running 标 failed(`bridge_restarted`)。
    - 不暴露任意 shell；只有固定白名单命令（DSH/Codex 版本、pgrep、launchctl、crontab）。
- 任务事件来自 `dsh headless --json`：`session`、`status`（`turn_start/step_start/step_end/turn_end`）、`thinking`、`text`、`tool_call`、`tool_result`、`final`、`error`。

## 7. Nexus 侧模块（`prototype/dsh_mac_api.py`）

- 导出 `build_router(base_url=..., token_file=..., auth_dependency=None, emit_event=None)`；默认前缀 `/api/dsh-mac`，挂 `Depends(auth_dependency or 自带 Cookie 校验)`。
- 所有 HTTP 调用 `httpx.AsyncClient(trust_env=False)` 防代理；token 只从 token 文件读取，不进日志/响应。
- 归一接口：status/workspaces/directories/files/files download/files upload/sessions/models/schedules/tasks/task detail/task cancel；额外提供 `GET /api/dsh-mac/tasks/{id}/stream` SSE（`event`/`done`/`error`）。
- 创建任务后 `asyncio.create_task` 后台轮询桥 `/v2/tasks/{id}?after=`，按契约第 10 节发事件（agent=`dsh-mac`）：
  - `task.created`、`task.stage`、`task.tool`（started/completed/failed）、`task.deliverable`、`task.completed`、`task.failed`、`task.cancelled`。
- 模块级 `async list_tasks(limit=50)`、`async get_task(task_id, after=0)` 供任务中心复用；桥不可用抛 `BridgeError`。

## 8. 真实缺口汇总

1. 契约路径 `~/Documents/deepseek-harness-default-workspace` 不存在；实际 workspace 是 `~/Documents/deepseek-harness/default-workspace`，已同时白名单并分别返回 exists。
2. 会话来源只覆盖 `~/.dsh/sessions` 持久化日志；无 archived/pinned 状态合并；`updated_at` 用文件 mtime；超大日志只扫头部；标题可能回退首条用户消息。
3. 模型列表来自 profile 配置，非供应商在线查询；不校验 key/可用性；不返回密钥。
4. 定时任务只含用户 LaunchAgents 与 crontab，不含 LaunchDaemons；cron last_exit 未知。
5. 系统指标命令已探明但 `/v2/status` 未暴露 metrics；需设备中心另行接入。
6. Codex auth 只是 `~/.codex/auth.json` 存在性检查，不验证登录态/账号。
7. Nexus 轮询状态在进程内存；Nexus 重启后不重发历史事件（但 `list_tasks/get_task` 可读桥端任务与事件历史）。
8. 任务运行记录未自动清理（`~/.dsh/bridge/runs/` 无上限）；任务 JSON 含用户 prompt。

## 9. 验证记录

- 离线单测：`/opt/hermes/.venv/bin/python -m unittest prototype/tests/test_dsh_mac_api.py` → 15 tests OK。
- 真实端到端结果见 `results/dsh_mac_v04.txt`（含最小任务 `只输出：MAC_OK` 完成事件流、旧 `/task` 错误路径、鉴权/越界/符号链接拒绝、上传/下载、sessions/models/schedules 实测）。
