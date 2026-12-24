#!/usr/bin/env python3
"""天枢 Nexus v0.4 PWA 检查脚本（静态检查 + 可选无头浏览器 + 本地 mock 服务）。
只读静态文件；mock 服务仅监听 127.0.0.1 随机端口，不触碰生产 3095 与任何真实状态。
用法：
  python3 scripts/ui_check_v04.py            # 静态检查 + 无头浏览器（若可用）
  python3 scripts/ui_check_v04.py --static   # 仅静态检查
"""
import base64
import glob
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STATIC = ROOT / "prototype" / "static"
OUT_EVIDENCE = ROOT / "docs" / "evidence"
OUT_RESULTS = ROOT / "results"
OUT_EVIDENCE.mkdir(parents=True, exist_ok=True)
OUT_RESULTS.mkdir(parents=True, exist_ok=True)

NOW = int(time.time() * 1000)

# ---------------------------------------------------------------------------
# 静态检查
# ---------------------------------------------------------------------------
REQUIRED_ENDPOINTS = [
    ("登录", "api/login"), ("退出", "api/logout"), ("会话状态", "api/me"),
    ("解锁", "api/security/unlock"), ("安全状态", "api/security/status"), ("撤销会话", "api/security/revoke-all"),
    ("通知", "api/notifications"), ("通知已读", "api/notifications/read"),
    ("Hermes/DSH 会话", "api/agents/"), ("消息", "/message"), ("停止", "/stop"), ("附件", "/attachments"), ("覆盖层", "/overlay"),
    ("供应商", "api/providers"), ("测试连接", "/test"), ("同步模型", "/sync-models"),
    ("模型聊天", "api/chat/sessions"),
    ("Dot 状态", "api/dot/status"), ("Dot 简报", "api/dot/briefing"), ("Dot 记忆", "api/dot/memory"), ("Dot 新会话", "api/dot/sessions"),
    ("DSH Server 状态", "api/dsh-server/status"), ("DSH 模型", "api/dsh-server/models"), ("DSH 会话配置", "config"),
    ("DSH 工作空间", "api/dsh-server/workspaces"), ("DSH 目录", "api/dsh-server/directories"), ("DSH 文件", "api/dsh-server/files"),
    ("DSH 定时", "api/dsh-server/schedules"), ("DSH 用量", "api/dsh-server/usage"),
    ("DSH Mac 状态", "api/dsh-mac/status"), ("DSH Mac 工作空间", "api/dsh-mac/workspaces"), ("DSH Mac 目录", "api/dsh-mac/directories"),
    ("DSH Mac 文件", "api/dsh-mac/files"), ("DSH Mac 会话", "api/dsh-mac/sessions"), ("DSH Mac 任务", "api/dsh-mac/tasks"),
    ("DSH Mac 取消", "/cancel"), ("DSH Mac 定时", "api/dsh-mac/schedules"), ("DSH Mac 模型", "api/dsh-mac/models"),
    ("DSH Mac 上传", "api/dsh-mac/files/upload"), ("DSH Mac 下载", "api/dsh-mac/files/download"),
    ("Codex 状态", "api/codex/status"), ("Codex 会话", "api/codex/sessions"),
    ("任务 v2", "api/tasks/v2"), ("工程 v2", "api/projects/v2"),
    ("服务器面板", "api/devices/server/panel"), ("容器日志", "/logs?tail="), ("服务器动作", "api/devices/server/action"),
    ("Mac 面板", "api/devices/mac/panel"), ("Mac 动作", "api/devices/mac/action"), ("Mac 目录", "api/devices/mac/directories"),
    ("Mac 上传", "api/devices/mac/files/upload"), ("Mac 下载", "api/devices/mac/files/download"),
    ("设备面板动态", "api/devices/${id}/panel"),
    ("运维事故", "api/ops/incidents"), ("事故解决", "/resolve"), ("关注事项", "api/attention"),
    ("统一快照", "api/core/snapshot"), ("事件流", "api/events/stream"),
]

def static_checks():
    results = {}
    app_js = (STATIC / "app.js").read_text(encoding="utf-8")
    index_html = (STATIC / "index.html").read_text(encoding="utf-8")
    styles_css = (STATIC / "styles.css").read_text(encoding="utf-8")
    sw_js = (STATIC / "sw.js").read_text(encoding="utf-8")

    # 1. JS 语法
    r = subprocess.run(["node", "--check", str(STATIC / "app.js")], capture_output=True, text=True, timeout=30)
    results["node_check"] = {"ok": r.returncode == 0, "stderr": (r.stderr or "").strip()[:500]}

    # 2. HTML 结构
    need_ids = ["login", "app", "view-dot", "view-chat", "view-tasks", "view-projects", "view-devices", "view-ops", "view-settings", "view-subpage", "sheet", "modal", "toast", "btnMessages", "btnTheme", "btnSettings", "btnBack", "chatInput", "dotInput", "dotMessages", "chatMessages"]
    missing_ids = [x for x in need_ids if f'id="{x}"' not in index_html]
    tabs = re.findall(r'class="tab[^"]*"[^>]*data-view="([a-z]+)"', index_html)
    expected_tabs = ["dot", "chat", "tasks", "projects", "devices"]
    html_ok = (not missing_ids) and tabs == expected_tabs and "viewport-fit=cover" in index_html and "apple-mobile-web-app-capable" in index_html
    results["html_structure"] = {"ok": html_ok, "missing_ids": missing_ids, "tabs": tabs}

    # 3. 旧设计与外部依赖移除
    forbidden = ["aurora", "login-glow", "一切尽在掌控", "TIANSHU · NEXUS", "cdn.jsdelivr", "unpkg.com", "fonts.googleapis"]
    found_forbidden = [x for x in forbidden if x in index_html or x in styles_css or x in app_js]
    ext_links = re.findall(r'(?:src|href)="(https?://[^"]+)"', index_html)
    results["design_cleanup"] = {"ok": not found_forbidden and not ext_links, "found_forbidden": found_forbidden, "external_assets": ext_links}

    # 4. CSS 设计系统变量
    css_tokens = ["--bg:", "--surface:", "--text:", "--accent:", "--font:", "--font-mono:", "safe-area-inset-top", "safe-area-inset-bottom", "env(safe-area-inset-bottom"]
    missing_css = [x for x in css_tokens if x not in styles_css]
    results["css_system"] = {"ok": not missing_css, "missing": missing_css, "lines": len(styles_css.splitlines())}

    # 5. 接口路径静态引用
    eps_missing = []
    for label, token in REQUIRED_ENDPOINTS:
        hay = app_js
        if token == "api/devices/server/panel":
            hay = app_js
        # 动态构造路径分别核对
        if token == "api/devices/${id}/panel":
            ok = "api/devices/${id}/panel" in app_js or "api/devices/${encodeURIComponent(id)}/panel" in app_js
        elif token == "/logs?tail=":
            ok = "/logs?tail=" in app_js
        else:
            ok = token in app_js or (token.startswith("api/") and token in index_html)
        if not ok:
            eps_missing.append({"label": label, "token": token})
    device_ids_ok = all(x in app_js for x in ["'zero'", "'mitv'", "'c152'", "'p4x'"])
    results["endpoint_references"] = {"ok": not eps_missing and device_ids_ok, "missing": eps_missing, "device_ids_ok": device_ids_ok, "checked": len(REQUIRED_ENDPOINTS)}

    # 6. 安全 / 质量静态检查
    xss_guards = {
        "esc_defined": "const esc =" in app_js,
        "md_escapes": "esc(src)" in app_js and "mdToHtml" in app_js,
        "no_javascript_links": "javascript:" not in app_js,
        "no_inline_onclick": "onclick=" not in index_html,
    }
    results["xss_static"] = {"ok": all(xss_guards.values()), **xss_guards}
    results["sw_cache"] = {"ok": "nexus-shell-v4" in sw_js and "nexus-shell-v3" not in sw_js, "cache_line": next((l.strip() for l in sw_js.splitlines() if "const CACHE" in l), "")}
    results["modal_sheet_aria"] = {"ok": 'role="dialog"' in index_html and 'aria-modal="true"' in index_html and 'role="alertdialog"' in index_html}
    results["lines"] = {"app_js": len(app_js.splitlines()), "styles_css": len(styles_css.splitlines()), "index_html": len(index_html.splitlines())}
    results["ok"] = all(v.get("ok") for k, v in results.items() if isinstance(v, dict) and "ok" in v)
    return results

# ---------------------------------------------------------------------------
# Mock 数据与服务
# ---------------------------------------------------------------------------
DOT_MEMORY = {
    "files": [
        {"name": "USER.md", "path": "/opt/data/memories/USER.md", "updated_at": NOW - 3600e3, "facts": ["偏好简洁直接的中文汇报", "移动端主要使用 PWA 与 iOS", "不接受伪造数据与进度百分比"]},
        {"name": "MEMORY.md", "path": "/opt/data/memories/MEMORY.md", "updated_at": NOW - 7200e3, "facts": ["Nexus 生产端口 3095", "PWA 静态文件位于 prototype/static", "太医是运维 AIOps 工程"]},
    ],
    "updated_at": NOW - 3600e3,
}
PROVIDERS = [
    {"id": "deepseek", "name": "DeepSeek", "kind": "openai_compatible", "base_url": "https://api.deepseek.com/v1", "configured": True, "key_source": "env", "key_hint": "sk-…9f2a", "models": ["deepseek-flash", "deepseek-chat"], "selected_model": "deepseek-flash", "enabled": True, "custom": False, "test": {"ok": True, "latency_ms": 320, "at": NOW - 600000, "error": None}, "note": "预设"},
    {"id": "hunyuan", "name": "混元 / TokenHub", "kind": "openai_compatible", "base_url": "https://tokenhub.tencentmaas.com/v1", "configured": True, "key_source": "file", "key_hint": "hy-…7c11", "models": ["hy4-flash", "hy4-pro"], "selected_model": "hy4-flash", "enabled": True, "custom": False, "test": {"ok": True, "latency_ms": 410, "at": NOW - 600000, "error": None}, "note": "预设"},
    {"id": "doubao", "name": "豆包 / 火山方舟", "kind": "openai_compatible", "base_url": "https://ark.cn-beijing.volces.com/api/v3", "configured": True, "key_source": "file", "key_hint": "ark-…3a8b", "models": ["doubao-seed-1.6", "doubao-seed-1.6-flash"], "selected_model": "doubao-seed-1.6", "enabled": True, "custom": False, "test": None, "note": "预设"},
    {"id": "openai", "name": "OpenAI", "kind": "openai_compatible", "base_url": "https://api.openai.com/v1", "configured": False, "key_source": "none", "key_hint": "", "models": [], "selected_model": "", "enabled": True, "custom": False, "test": None, "note": "预设"},
    {"id": "grok", "name": "Grok（xAI）", "kind": "openai_compatible", "base_url": "https://api.x.ai/v1", "configured": False, "key_source": "none", "key_hint": "", "models": [], "selected_model": "", "enabled": True, "custom": False, "test": None, "note": "预设"},
    {"id": "custom-abc123", "name": "本地兼容网关", "kind": "openai_compatible", "base_url": "https://llm.example.test/v1", "configured": True, "key_source": "stored", "key_hint": "sk-…beef", "models": ["demo-model"], "selected_model": "demo-model", "enabled": True, "custom": True, "test": {"ok": False, "latency_ms": 512, "at": NOW - 120000, "error": "HTTP 401"}, "note": "自定义 OpenAI 兼容接口"},
]
CHAT_MESSAGES = [
    {"id": "cm1", "role": "user", "content": "只回复四个字：界面通过", "ts": NOW - 180000},
    {"id": "cm2", "role": "assistant", "content": "**界面通过**\n\n```js\nconsole.log('pwa v0.4 ok');\n```\n\n- 列表\n- 代码块", "ts": NOW - 170000, "model": "deepseek-flash", "usage": {"total": 64}},
]
HERMES_MESSAGES = [
    {"id": "hm1", "role": "user", "content": "查一下今天有什么需要关注的", "ts": NOW - 300000},
    {"id": "hm2", "role": "assistant", "content": "今天有 **1 项**需要你处理：\n\n1. taiyi-web 容器重启\n2. 查看 `/api/attention`", "ts": NOW - 290000},
]
DSH_MESSAGES = [
    {"id": "dm1", "role": "user", "content": "读一下契约文件", "ts": NOW - 400000},
    {"id": "dm2", "role": "assistant", "content": "已读取 `docs/28-v0.4-API契约.md`，共 176 行。", "ts": NOW - 390000},
]
CODEX_MESSAGES = [
    {"id": "xm1", "role": "user", "content": "给出最小可行改动", "ts": NOW - 500000},
    {"id": "xm2", "role": "assistant", "content": "建议先补前端静态界面，再按契约截图验证。", "ts": NOW - 490000},
]
TASK_1 = {
    "id": "task-1", "agent": "dsh", "device": "server", "kind": "session", "title": "重构 PWA v0.4 前端",
    "goal": "把 PWA 从旧首页重构为 5 Tab 同构界面并按契约调用接口", "stage": "实现中", "status": "running",
    "started_at": NOW - 3725000, "updated_at": NOW - 60000, "finished_at": None, "elapsed_sec": 3725,
    "actions": [{"ts": NOW - 300000, "name": "edit", "detail": "prototype/static/app.js", "status": "ok"}, {"ts": NOW - 120000, "name": "node --check", "detail": "语法通过", "status": "ok"}],
    "completed": ["读取 API 契约与 IA 调研", "重写 index.html / styles.css / app.js"],
    "results": [{"name": "实现说明", "text": "# PWA v0.4 实现\n\n已完成 5 Tab 与设计系统重写。"}],
    "blockers": ["等待后端 v0.4 路由集成后做真实联调"], "consumption": {"tokens": 12800, "cost_usd": 0.04, "source": "dsh events"},
    "next_plan": "接入真实接口并回归截图", "deliverables": [{"name": "UI 检查报告", "text": "# 验证结果\n\n- 语法检查通过"}],
    "can_stop": True, "source": "dsh-session",
}
PROJECT_NEXUS = {
    "id": "PROJ-2026-123", "name": "天枢 Nexus", "aliases": ["Nexus", "天枢"], "status": "进行中", "stage": "v0.4 开发", "priority": "P0",
    "updated": NOW - 3600000, "goal": "单人多设备统一 AI 操作中枢：一个后端、一个事件流、统一客户端数据。",
    "capabilities": [{"name": "PWA 备用客户端", "detail": "5 Tab、运维消息、设备独立面板", "evidence": "prototype/static/app.js"}],
    "assets": [{"name": "Nexus 后端", "kind": "repo", "location": "/opt/data/nexus", "evidence": "prototype/server.py"}],
    "outcomes": [{"name": "v0.3 发布", "evidence": "results/acceptance_v032.json"}],
    "issues": [{"title": "v0.4 后端路由尚未挂载到生产", "detail": "模块已实现，等待集成", "evidence": "prototype/server.py"}],
    "next_actions": [{"action": "集成 v0.4 模块并重启发布", "evidence": "docs/28-v0.4-API契约.md"}],
    "evidence": [{"label": "API 契约", "path": "docs/28-v0.4-API契约.md"}, {"label": "IA 调研", "path": "docs/31-产品信息架构调研-v0.4.md"}],
    "secondary": {"docs": [{"title": "产品 IA 调研", "path": "docs/31-产品信息架构调研-v0.4.md"}], "sessions": [], "git": [{"hash": "abc1234", "at": NOW - 3600000, "subject": "feat: pwa v0.4 refactor"}], "updated_at": NOW - 3600000},
    "source": "projects_v2",
}
PROJECT_TAIYI = {
    "id": "PROJ-2026-002", "name": "太医", "aliases": ["Taiyi"], "status": "运行中", "stage": "v1.2.3", "priority": "P0",
    "updated": NOW - 7200000, "goal": "运维 AIOps 与事故处理。",
    "capabilities": [{"name": "事故聚合", "detail": "太医 DB 真实字段映射", "evidence": "/opt/data/projects/taiyi"}],
    "assets": [{"name": "太医工程", "kind": "repo", "location": "/opt/data/projects/taiyi", "evidence": "/opt/data/projects/taiyi"}],
    "outcomes": [], "issues": [], "next_actions": [],
    "evidence": [{"label": "太医工程目录", "path": "/opt/data/projects/taiyi"}],
    "secondary": {"docs": [], "sessions": [], "git": [], "updated_at": NOW - 7200000},
    "source": "projects_v2",
}
INCIDENTS = {
    "incidents": [
        {"id": "INC-1001", "title": "taiyi-web 容器反复重启", "severity": "high", "status": "open", "what_happened": "taiyi-web 容器在 5 分钟内退出 3 次", "impact": "Web 面板短时不可用；已有 1 次自动拉起成功", "resolved": False, "resolved_at": None, "resolution": None, "actions": [{"ts": NOW - 3600000, "action_id": "restart_container", "status": "success", "detail": "自动重启 taiyi-web 一次"}], "need_user": True, "need_user_reason": "需要确认是否回滚镜像", "how_to_handle": "打开设备面板查看容器日志；确认后标记事故已解决", "target": {"type": "incident", "id": "INC-1001"}, "related": {"device": "server", "project": "PROJ-2026-002", "task": "dsh:task-1"}, "timestamps": {"first_seen": NOW - 4000000, "last_seen": NOW - 600000, "updated_at": NOW - 600000}, "source": "taiyi"},
    ],
    "workflows": [], "quiet": False, "source": "taiyi", "fetched_at": NOW,
}
ATTENTION = {
    "items": [
        {"id": "att-task-1", "source": "nexus", "kind": "task", "severity": "info", "title": "PWA v0.4 重构进行中", "what": "DSH 会话执行中：阶段 实现中", "impact": "dsh · session", "resolved": False, "taiyi_actions": [], "need_user": False, "how_to_handle": "打开任务中心查看真实过程；需要时停止任务", "target": {"type": "task", "id": "dsh:task-1"}, "ts": NOW - 60000},
        {"id": "att-device-mac", "source": "nexus", "kind": "alert", "severity": "medium", "title": "Mac 桥接响应偏慢", "what": "最近 3 次健康检查延迟超过 2 秒", "impact": "Mac 任务创建可能变慢", "resolved": False, "taiyi_actions": ["已记录 1 条自动检查"], "need_user": False, "how_to_handle": "打开设备页查看 Mac 面板与桥接状态", "target": {"type": "device", "id": "mac"}, "ts": NOW - 900000},
    ],
    "count": 2, "quiet": False, "fetched_at": NOW,
}
NOTIFICATIONS = {
    "items": [
        {"id": "n1", "agent": "dsh", "kind": "info", "title": "DSH 会话已有新回复", "detail": "PWA v0.4 重构任务更新阶段", "time": NOW - 600000, "sessionId": "dsh-task-1", "unread": True, "target": {"type": "task", "id": "dsh:task-1"}, "actionable": True},
        {"id": "n2", "agent": "hermes", "kind": "alert", "title": "Hermes 已完成巡检", "detail": "每日巡检正常", "time": NOW - 3600000, "sessionId": "hermes-1", "unread": False, "target": {"type": "message", "id": "n2"}, "actionable": False},
    ],
    "unread": 1, "dsh_error": None,
}
SERVER_PANEL = {
    "online": True, "hostname": "nexus-prod", "os": "Ubuntu 24.04", "kernel": "6.8.0-51-generic", "uptime_sec": 934200,
    "metrics": {"cpu": {"cores": 4, "usage_pct": 23, "load": [0.42, 0.38, 0.31]}, "memory": {"total": 8 * 1024 ** 3, "used": 5 * 1024 ** 3, "available": 3 * 1024 ** 3}, "disk": {"total": 100 * 1024 ** 3, "used": 62 * 1024 ** 3, "available": 38 * 1024 ** 3, "pct": 62}, "network": {"rx_bytes": 12 * 1024 ** 3, "tx_bytes": 3 * 1024 ** 3, "rx_rate": 120 * 1024, "tx_rate": 40 * 1024, "interfaces": ["eth0", "tailscale0"]}},
    "containers": [{"name": "taiyi-web", "image": "taiyi/web:1.2.3", "status": "Up 2 hours", "state": "running", "ports": "0.0.0.0:8080->8080/tcp"}, {"name": "nexus-test", "image": "nexus:test", "status": "Exited (0) 3 hours ago", "state": "exited", "ports": ""}],
    "images": [{"repo": "taiyi/web", "tag": "1.2.3", "size": 420 * 1024 * 1024, "id": "sha256:abc123"}],
    "services": [{"name": "nginx", "state": "active", "sub": "running"}, {"name": "docker", "state": "active", "sub": "running"}],
    "cron": [{"user": "hermes", "schedule": "0 8 * * *", "command": "/opt/data/scripts/daily.sh"}],
    "agents": [{"name": "hermes", "status": "online", "pid": 1234}, {"name": "dsh", "status": "online", "pid": 5678}],
    "api_health": [{"name": "Nexus", "url": "http://127.0.0.1:3095/healthz", "ok": True, "status": 200, "latency_ms": 12}],
    "storage": [{"mount": "/", "total": 100 * 1024 ** 3, "used": 62 * 1024 ** 3, "available": 38 * 1024 ** 3, "pct": 62}],
    "backups": [{"path": "/opt/data/backups/nexus-20261224.tar.gz", "size": 88 * 1024 * 1024, "mtime": NOW - 86400e3}],
    "actions_allowed": ["container_restart", "container_start", "container_stop"], "fetched_at": NOW, "source": "mock",
}
MAC_PANEL = {
    "online": True, "hostname": "MacBook-Pro", "os": "macOS 15.3", "model": "MacBookPro18,3", "uptime_sec": 182000,
    "metrics": {"cpu_load": [1.2, 1.5, 1.3], "memory": {"total": 16 * 1024 ** 3, "used": 10 * 1024 ** 3, "available": 6 * 1024 ** 3}, "disk": {"total": 512 * 1024 ** 3, "used": 300 * 1024 ** 3, "available": 212 * 1024 ** 3, "pct": 59}, "network": {"rx_bytes": 5 * 1024 ** 3, "tx_bytes": 1024 ** 3}},
    "projects": [{"name": "nexus", "path": "~/Projects/nexus", "branch": "main", "last_commit": "abc1234"}],
    "dsh": {"running": True, "version": "1.0.0", "bridge_ok": True}, "codex": {"version": "0.9.1", "auth": "ok"},
    "processes": [{"name": "dsh", "pid": 4321, "cpu": "2.1%", "mem": "120MB"}], "services": [{"label": "dsh-mac-bridge", "status": "running"}],
    "files_roots": ["~/Projects", "~/Documents/deepseek-harness-default-workspace", "~/WorkBuddy"],
    "capabilities": [{"name": "桥接控制", "available": True, "detail": "支持重启"}, {"name": "Codex", "available": True, "detail": "已认证"}],
    "actions_allowed": ["bridge_restart"], "fetched_at": NOW, "source": "mock",
}
DEVICE_SIMPLE = {
    "zero": {"device": {"id": "zero", "name": "Zero", "online": True, "status": "online", "summary": "天枢 Zero 在线（Tailscale 可达）", "detail": {"version": "天枢 0.4.8", "heartbeat_age_sec": 5, "tailscale": {"online": True, "ip": ["100.64.0.2"]}}, "capabilities": [{"name": "任务事件总线", "available": True, "detail": "已连接"}, {"name": "语音通道", "available": False, "detail": "设备离线时不可用", "reason": "Zero 未启用语音服务"}], "source": "mock", "fetched_at": NOW}},
    "mitv": {"device": {"id": "mitv", "name": "MiTV", "online": True, "status": "online", "summary": "电视端在线，可只读查看", "detail": {"volume": 12}, "capabilities": [{"name": "白名单控制", "available": True, "detail": "音量 / MiTV Hub"}, {"name": "截屏", "available": False, "detail": "", "reason": "未接入截屏接口"}], "source": "mock", "fetched_at": NOW}},
    "c152": {"device": {"id": "c152", "name": "C152", "online": False, "status": "offline", "summary": "C152 桥接服务未运行", "detail": {"service": "inactive"}, "capabilities": [{"name": "对讲桥接", "available": False, "detail": "", "reason": "systemd c152-bridge inactive"}], "source": "mock", "fetched_at": NOW}},
    "p4x": {"device": {"id": "p4x", "name": "P4X", "online": False, "status": "unavailable", "summary": "P4X 未接入", "detail": {}, "capabilities": [{"name": "设备控制", "available": False, "detail": "", "reason": "尚未配置设备接口"}], "source": "mock", "fetched_at": NOW}},
}

def sse_events(events, delay=0.03):
    chunks = []
    for ev in events:
        chunks.append(("data: " + json.dumps(ev, ensure_ascii=False) + "\n\n").encode("utf-8"))
    return chunks

class MockHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, fmt, *args):
        pass
    def _send(self, code, body=b"", ctype="application/json; charset=utf-8", headers=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False).encode("utf-8")
        elif isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if body:
            self.wfile.write(body)
    def _json_body(self):
        try:
            n = int(self.headers.get("Content-Length") or 0)
            raw = self.rfile.read(n) if n else b"{}"
            return json.loads(raw.decode("utf-8") or "{}")
        except Exception:
            return {}
    def _sse(self, events):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        try:
            for ev in events:
                self.wfile.write(("data: " + json.dumps(ev, ensure_ascii=False) + "\n\n").encode("utf-8"))
                self.wfile.flush()
                time.sleep(0.06)
        except Exception:
            pass
    def do_POST(self):
        p = urllib.parse.urlparse(self.path)
        path = p.path
        body = self._json_body()
        if path == "/api/login":
            return self._send(200, {"ok": True, "csrf": "mock-csrf", "secure": False})
        if path == "/api/logout":
            return self._send(200, {"ok": True})
        if path == "/api/security/unlock":
            return self._send(200, {"ok": True, "elevated_remaining": 600})
        if path == "/api/security/revoke-all":
            return self._send(200, {"ok": True, "detail": "revoked"})
        if path == "/api/notifications/read":
            return self._send(200, {"ok": True, "read": 1})
        if path == "/api/dot/sessions":
            return self._send(200, {"session": {"id": "dot-sess-new", "title": "Dot", "created_at": NOW}})
        if path == "/api/providers":
            return self._send(200, {"provider": {**PROVIDERS[-1], "id": "custom-new", "name": body.get("name") or "新供应商", "base_url": body.get("base_url") or "https://example.test/v1", "models": body.get("models") or [], "selected_model": (body.get("models") or [""])[0]}})
        m = re.match(r"^/api/providers/([^/]+)$", path)
        if m and self.command == "POST":
            pass
        if re.match(r"^/api/providers/[^/]+/test$", path):
            return self._send(200, {"ok": True, "latency_ms": 123, "models": ["deepseek-flash"], "error": None})
        if re.match(r"^/api/providers/[^/]+/sync-models$", path):
            return self._send(200, {"ok": True, "latency_ms": 140, "models": ["deepseek-flash", "deepseek-chat", "deepseek-reasoner"], "error": None})
        if path == "/api/chat/sessions":
            pid = body.get("provider") or "deepseek"
            return self._send(200, {"session": {"id": "chat-new", "provider": pid, "title": "新对话", "model": body.get("model") or "deepseek-flash", "created_at": NOW, "updated_at": NOW, "message_count": 0}})
        if re.match(r"^/api/chat/sessions/[^/]+/messages$", path):
            sid = path.split("/")[4]
            return self._sse([
                {"type": "status", "stage": "正在连接 DeepSeek"},
                {"type": "delta", "text": "**界面通过**\n\n```js\nconsole.log('pwa v0.4 ok');\n```\n\n"},
                {"type": "delta", "text": "流式 Markdown 渲染完成。"},
                {"type": "done", "message": {"id": "cm-new", "role": "assistant", "content": "**界面通过**", "ts": NOW, "model": "deepseek-flash"}, "usage": {"input": 20, "output": 30, "total": 50}},
            ])
        if re.match(r"^/api/chat/sessions/[^/]+/stop$", path):
            return self._send(200, {"ok": True})
        m = re.match(r"^/api/agents/(hermes|dsh)/sessions$", path)
        if m:
            agent = m.group(1)
            return self._send(200, {"session": {"id": f"{agent}-new", "title": body.get("title") or "新会话", "created_at": NOW, "updated_at": NOW, "live": True}})
        if re.match(r"^/api/agents/(hermes|dsh)/sessions/[^/]+/message$", path):
            agent = path.split("/")[3]
            txt = "收到，界面通过。" if agent == "hermes" else "DSH 已收到：界面通过。"
            return self._sse([
                {"type": "status", "stage": "正在连接 " + agent},
                {"type": "delta", "text": txt},
                {"type": "done", "text": txt, "usage": {"total": 30}},
            ])
        if re.match(r"^/api/agents/(hermes|dsh)/sessions/[^/]+/stop$", path):
            return self._send(200, {"ok": True})
        if re.match(r"^/api/agents/(hermes|dsh)/sessions/[^/]+/attachments$", path):
            return self._send(200, {"attachment": {"id": "att-1", "name": "note.txt", "ref": "[附件] note.txt (id=att-1)"}})
        if re.match(r"^/api/agents/(hermes|dsh)/sessions/[^/]+/overlay$", path):
            return self._send(200, {"overlay": {"session_id": path.split("/")[5], "title": body.get("title"), "archived_set": "archived" in body, "archived": bool(body.get("archived"))}})
        if path == "/api/codex/sessions":
            return self._send(200, {"session": {"id": "codex-new", "title": "新会话", "created_at": NOW, "updated_at": NOW, "live": True}})
        if re.match(r"^/api/codex/sessions/[^/]+/messages$", path):
            return self._sse([
                {"type": "status", "stage": "Codex 连接中"},
                {"type": "delta", "text": "Codex 界面通过。"},
                {"type": "done", "text": "Codex 界面通过。"},
            ])
        if re.match(r"^/api/codex/sessions/[^/]+/stop$", path):
            return self._send(200, {"ok": True})
        if path.startswith("/api/dsh-server/sessions/") and path.endswith("/config"):
            return self._send(200, {"provider": body.get("provider") or "deepseek", "model": body.get("model") or "deepseek-flash", "reasoning_effort": body.get("reasoning_effort") or "medium"})
        if path == "/api/dsh-mac/tasks":
            return self._send(200, {"task": {"id": "mac-task-1", "title": (body.get("prompt") or "")[:40], "prompt": body.get("prompt"), "status": "running", "created_at": NOW, "started_at": NOW, "finished_at": None, "cwd": body.get("cwd"), "exit_code": None, "output_excerpt": "", "error": None}})
        if re.match(r"^/api/dsh-mac/tasks/[^/]+/cancel$", path):
            return self._send(200, {"ok": True})
        if path == "/api/dsh-mac/files/upload":
            return self._send(200, {"ok": True, "path": "~/Downloads/nexus-inbox/" + (body.get("name") or "file"), "size": 1024})
        if re.match(r"^/api/devices/server/action$", path):
            return self._send(200, {"ok": True, "result": {"stdout": "restarted"}})
        if re.match(r"^/api/devices/mac/action$", path):
            return self._send(200, {"ok": True})
        if path == "/api/devices/mac/files/upload":
            return self._send(200, {"ok": True, "path": "~/Downloads/nexus-inbox/" + (body.get("name") or "file"), "size": 1024})
        if re.match(r"^/api/ops/incidents/[^/]+/resolve$", path):
            INCIDENTS["incidents"][0]["resolved"] = True
            INCIDENTS["incidents"][0]["status"] = "resolved"
            INCIDENTS["incidents"][0]["resolution"] = body.get("note") or "已处理"
            return self._send(200, {"ok": True, "output": "incident resolved"})
        return self._send(404, {"detail": "mock endpoint not found: " + path})
    def do_PATCH(self):
        p = urllib.parse.urlparse(self.path)
        body = self._json_body()
        if re.match(r"^/api/providers/[^/]+$", p.path):
            pid = p.path.split("/")[-1]
            cur = next((x for x in PROVIDERS if x["id"] == pid), PROVIDERS[0])
            upd = dict(cur)
            for k in ("name", "base_url", "models", "selected_model", "enabled"):
                if k in body:
                    upd[k] = body[k]
            return self._send(200, {"provider": upd})
        if re.match(r"^/api/chat/sessions/[^/]+$", p.path):
            return self._send(200, {"session": {"id": p.path.split("/")[-1], "title": body.get("title") or "会话", "model": body.get("model") or "deepseek-flash"}})
        return self._send(404, {"detail": "mock patch not found"})
    def do_DELETE(self):
        p = urllib.parse.urlparse(self.path)
        if re.match(r"^/api/providers/[^/]+$", p.path) or re.match(r"^/api/chat/sessions/[^/]+$", p.path) or re.match(r"^/api/agents/(hermes|dsh)/sessions/[^/]+/attachments/[^/]+$", p.path):
            return self._send(200, {"ok": True})
        return self._send(404, {"detail": "mock delete not found"})
    def do_GET(self):
        p = urllib.parse.urlparse(self.path)
        path = p.path
        q = urllib.parse.parse_qs(p.query)
        # static
        if path == "/" or path == "/index.html":
            return self._send_bytes((STATIC / "index.html").read_bytes(), "text/html; charset=utf-8")
        if path == "/manifest.webmanifest":
            return self._send_bytes((STATIC / "manifest.webmanifest").read_bytes(), "application/manifest+json")
        if path == "/sw.js":
            return self._send_bytes((STATIC / "sw.js").read_bytes(), "application/javascript")
        if path.startswith("/static/"):
            fp = (STATIC / path[len("/static/"):]).resolve()
            if str(fp).startswith(str(STATIC.resolve())) and fp.is_file():
                ctype = "text/css" if fp.suffix == ".css" else "application/javascript" if fp.suffix == ".js" else "image/png" if fp.suffix == ".png" else "application/octet-stream"
                return self._send_bytes(fp.read_bytes(), ctype)
            return self._send(404, {"detail": "not found"})
        # SSE
        if path == "/api/events/stream":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "keep-alive")
            self.end_headers()
            try:
                self.wfile.write(b": connected\nretry: 600000\n\n")
                self.wfile.flush()
                for _ in range(120):
                    time.sleep(0.5)
                    self.wfile.write(b": keep-alive\n\n")
                    self.wfile.flush()
            except Exception:
                pass
            return
        # API
        if path == "/api/me":
            return self._send(200, {"authenticated": True, "csrf": "mock-csrf", "elevated_remaining": 0})
        if path == "/api/dot/status":
            return self._send(200, {"online": True, "agent": "hermes", "session_id": "dot-sess-1", "session_title": "Dot", "session_created_at": NOW - 86400e3, "memory": DOT_MEMORY, "counts": {"active_tasks": 1, "scheduled_tasks": 1, "attention": 2}, "fetched_at": NOW})
        if path == "/api/dot/briefing":
            return self._send(200, {"summary": {"active_tasks": 1, "scheduled_tasks": 1, "attention_count": 2}, "items": [
                {"id": "att-task-1", "source": "nexus", "kind": "task", "severity": "info", "title": "PWA v0.4 重构进行中", "what": "DSH 会话执行中：阶段 实现中", "impact": "dsh · session", "resolved": False, "taiyi_actions": [], "need_user": False, "how_to_handle": "打开任务中心查看真实过程；需要时停止任务", "target": {"type": "task", "id": "dsh:task-1", "agent": "dsh"}, "ts": NOW - 60000},
                {"id": "att-device-mac", "source": "nexus", "kind": "alert", "severity": "medium", "title": "Mac 桥接响应偏慢", "what": "最近 3 次健康检查延迟超过 2 秒", "impact": "Mac 任务创建可能变慢", "resolved": False, "taiyi_actions": ["已记录自动检查"], "need_user": False, "how_to_handle": "打开设备页查看 Mac 面板与桥接状态", "target": {"type": "device", "id": "mac"}, "ts": NOW - 900000},
            ], "generated_at": NOW})
        if path == "/api/dot/memory":
            return self._send(200, DOT_MEMORY)
        if path == "/api/providers":
            return self._send(200, {"providers": PROVIDERS, "presets": ["deepseek", "hunyuan", "doubao", "openai", "grok"]})
        m = re.match(r"^/api/chat/sessions/([^/]+)$", path)
        if m:
            sid = m.group(1)
            return self._send(200, {"session": {"id": sid, "provider": "deepseek", "title": "模型讨论", "model": "deepseek-flash", "created_at": NOW - 3600000, "updated_at": NOW - 100000, "message_count": len(CHAT_MESSAGES)}, "messages": CHAT_MESSAGES, "usage": {"input": 1200, "output": 800, "total": 2000}})
        if path == "/api/chat/sessions":
            pid = (q.get("provider") or ["deepseek"])[0]
            return self._send(200, {"sessions": [{"id": "chat-1", "provider": pid, "title": "模型讨论", "model": "deepseek-flash", "created_at": NOW - 3600000, "updated_at": NOW - 100000, "message_count": 2}]})
        if path == "/api/sessions/overlay":
            return self._send(200, {"items": []})
        m = re.match(r"^/api/agents/(hermes|dsh)/sessions$", path)
        if m:
            agent = m.group(1)
            if agent == "hermes":
                sess = [{"id": "hermes-1", "title": "Hermes 会话", "live": False, "updated_at": NOW - 200000, "created_at": NOW - 86400e3, "message_count": 2}, {"id": "dot-sess-1", "title": "Dot", "live": False, "updated_at": NOW - 500000, "created_at": NOW - 86400e3, "message_count": 2}]
            else:
                sess = [{"id": "dsh-task-1", "title": "DSH 工程任务", "live": True, "cwd": "/opt/data/nexus", "updated_at": NOW - 60000, "created_at": NOW - 3600000, "message_count": 2}]
            return self._send(200, {"sessions": sess})
        m = re.match(r"^/api/agents/(hermes|dsh)/sessions/([^/]+)/messages$", path)
        if m:
            agent, sid = m.group(1), m.group(2)
            if agent == "hermes":
                msgs = HERMES_MESSAGES if sid != "dot-sess-1" else CHAT_MESSAGES[:2]
            else:
                msgs = DSH_MESSAGES
            return self._send(200, {"messages": msgs, "activities": []})
        if path == "/api/dsh-server/status":
            return self._send(200, {"online": True, "version": "1.4.2", "plugin_version": "0.3.0", "workspaces_count": 2, "sessions_count": 1, "capabilities": ["sessions", "models", "files"], "fetched_at": NOW})
        if path == "/api/dsh-server/models":
            return self._send(200, {"default": {"provider": "deepseek", "model": "deepseek-flash", "reasoning_effort": "medium"}, "groups": [{"provider": "deepseek", "models": [{"id": "deepseek-flash", "name": "DeepSeek Flash", "reasoning": {"efforts": ["low", "medium", "high"], "default": "medium"}}, {"id": "deepseek-chat", "name": "DeepSeek Chat"}]}, {"provider": "hunyuan", "models": [{"id": "hy4-flash", "name": "混元 Flash"}]}], "reasoning_efforts": ["low", "medium", "high"], "count": 3})
        m = re.match(r"^/api/dsh-server/sessions/([^/]+)/config$", path)
        if m:
            return self._send(200, {"provider": "deepseek", "model": "deepseek-flash", "reasoning_effort": "medium"})
        if path == "/api/dsh-server/schedules":
            return self._send(200, {"items": [{"id": "sc-1", "title": "每日巡检", "status": "active", "enabled": True, "running": False, "schedule": "0 8 * * *", "next_run_at": NOW + 3600000 * 6, "last_run_at": NOW - 3600000 * 18}]})
        if path == "/api/dsh-server/usage":
            return self._send(200, {"usage": {"input_tokens": 5200, "output_tokens": 3100, "total_tokens": 8300, "cost_usd": 0.021}})
        if path == "/api/dsh-server/workspaces":
            return self._send(200, {"workspaces": [{"id": "ws1", "path": "/opt/data/nexus", "title": "Nexus", "session_ids": ["dsh-task-1"]}, {"id": "ws2", "path": "/opt/data/projects/taiyi", "title": "太医", "session_ids": []}]})
        if path == "/api/dsh-server/directories":
            cur = (q.get("path") or ["/opt/data/nexus"])[0]
            if cur == "/opt/data/nexus":
                return self._send(200, {"path": cur, "parent": "/opt/data", "dirs": [{"name": "prototype", "path": "/opt/data/nexus/prototype"}, {"name": "docs", "path": "/opt/data/nexus/docs"}], "files": [{"name": "README.md", "path": "/opt/data/nexus/README.md", "size": 5431, "mtime_ms": NOW - 86400e3, "mime": "text/markdown"}]})
            return self._send(200, {"path": cur, "parent": "/opt/data/nexus", "dirs": [], "files": [{"name": "server.py", "path": cur + "/server.py", "size": 123197, "mtime_ms": NOW - 3600000, "mime": "text/x-python"}]})
        if path == "/api/dsh-server/files":
            fp = (q.get("path") or ["/opt/data/nexus/README.md"])[0]
            return self._send(200, {"path": fp, "name": fp.split("/")[-1], "size": 42, "mime": "text/markdown", "content": "# Nexus\n\nmock file content.\n", "encoding": "utf-8", "truncated": False})
        if path == "/api/dsh-mac/status":
            return self._send(200, {"online": True, "host": "MacBook-Pro", "os": "macOS 15.3", "bridge": {"ok": True, "version": "2.1.0"}, "dsh": {"running": True, "version": "1.0.0", "cli_path": "/usr/local/bin/dsh", "profile": "default"}, "codex": {"version": "0.9.1", "auth": "ok"}, "workspaces_count": 3, "capabilities": [{"name": "文件", "available": True, "detail": "白名单根目录"}, {"name": "桥接重启", "available": True, "detail": "需确认"}, {"name": "Codex", "available": False, "detail": "", "reason": "未认证"}], "fetched_at": NOW})
        if path == "/api/dsh-mac/workspaces":
            return self._send(200, {"workspaces": [{"path": "~/Projects", "title": "Projects", "exists": True}, {"path": "~/Documents/deepseek-harness-default-workspace", "title": "DSH Workspace", "exists": True}, {"path": "~/WorkBuddy", "title": "WorkBuddy", "exists": False}]})
        if path == "/api/dsh-mac/directories":
            cur = (q.get("path") or ["~/Projects"])[0]
            return self._send(200, {"path": cur, "parent": None, "dirs": [{"name": "nexus", "path": cur + "/nexus"}], "files": [{"name": "todo.md", "path": cur + "/todo.md", "size": 1200, "mtime_ms": NOW - 3600000, "mime": "text/markdown"}]})
        if path == "/api/dsh-mac/files":
            fp = (q.get("path") or ["~/Projects/todo.md"])[0]
            return self._send(200, {"path": fp, "name": fp.split("/")[-1], "size": 20, "mime": "text/markdown", "content": "Mac file content.\n", "encoding": "utf-8", "truncated": False})
        if path == "/api/dsh-mac/models":
            return self._send(200, {"models": [{"id": "deepseek-flash", "name": "DeepSeek Flash", "provider": "deepseek"}], "default": "deepseek-flash", "note": "读取自 DSH 配置"})
        if path == "/api/dsh-mac/sessions":
            return self._send(200, {"sessions": [{"id": "mac-sess-1", "title": "Mac 会话示例", "updated_at": NOW - 600000, "created_at": NOW - 86400e3, "cwd": "~/Projects", "source": "dsh"}], "note": "只读持久化会话"})
        if path == "/api/dsh-mac/schedules":
            return self._send(200, {"items": [{"name": "backup.plist", "source": "launchd", "schedule": "每日 03:00", "status": "active", "last_exit": 0, "path": "~/Library/LaunchAgents/backup.plist"}]})
        if path == "/api/dsh-mac/tasks":
            return self._send(200, {"tasks": [{"id": "mac-task-old", "title": "整理下载目录", "status": "completed", "created_at": NOW - 7200000, "started_at": NOW - 7100000, "finished_at": NOW - 7000000, "cwd": "~/Projects", "exit_code": 0, "output_excerpt": "done", "error": None}]})
        m = re.match(r"^/api/dsh-mac/tasks/([^/]+)$", path)
        if m:
            tid = m.group(1)
            if tid == "mac-task-1":
                return self._send(200, {"task": {"id": tid, "title": "Mac 任务", "status": "completed", "created_at": NOW, "started_at": NOW, "finished_at": NOW + 1000, "cwd": "~/Projects", "exit_code": 0, "output_excerpt": "Mac 任务完成：界面通过。", "error": None}, "events": [{"seq": 1, "ts": NOW, "type": "task.created", "text": "已创建任务"}, {"seq": 2, "ts": NOW + 500, "type": "task.completed", "text": "任务完成"}]})
            return self._send(200, {"task": {"id": tid, "title": "整理下载目录", "status": "completed", "created_at": NOW - 7200000, "finished_at": NOW - 7000000, "cwd": "~/Projects", "exit_code": 0, "output_excerpt": "done", "error": None}, "events": []})
        if path == "/api/codex/status":
            return self._send(200, {"online": True, "version": "0.9.1", "auth": "chatgpt", "detail": "SSH app-server ok", "latency_ms": 180, "source": "SSH codex app-server"})
        if path == "/api/codex/sessions":
            return self._send(200, {"sessions": [{"id": "codex-1", "title": "Codex 会话", "live": True, "created_at": NOW - 3600000, "updated_at": NOW - 300000}]})
        m = re.match(r"^/api/codex/sessions/([^/]+)/messages$", path)
        if m:
            return self._send(200, {"session": {"id": m.group(1), "title": "Codex 会话", "live": True, "created_at": NOW - 3600000, "updated_at": NOW - 300000}, "messages": CODEX_MESSAGES, "activities": [{"type": "tool", "text": "读取文件"}]})
        if path == "/api/tasks/v2":
            return self._send(200, {"tasks": [TASK_1], "scheduled": [{"id": "job-1", "agent": "hermes", "device": "server", "kind": "job", "title": "每日巡检", "goal": None, "stage": "已启用", "status": "scheduled", "started_at": None, "updated_at": NOW - 3600000 * 18, "finished_at": None, "elapsed_sec": None, "actions": [], "completed": [], "results": [], "blockers": [], "consumption": None, "next_plan": None, "deliverables": [], "can_stop": False, "source": "hermes", "schedule": "0 8 * * *", "enabled": True, "running": False, "next_run_at": NOW + 3600000 * 6, "last_run_at": NOW - 3600000 * 18}], "history": [{"id": "task-old", "agent": "hermes", "device": "server", "kind": "session", "title": "历史会话", "goal": None, "stage": "已完成", "status": "completed", "started_at": NOW - 200000, "updated_at": NOW - 100000, "finished_at": NOW - 100000, "elapsed_sec": 120, "actions": [], "completed": [], "results": [], "blockers": [], "consumption": None, "next_plan": None, "deliverables": [], "can_stop": False, "source": "hermes"}], "errors": {}, "fetched_at": NOW})
        m = re.match(r"^/api/tasks/v2/([^/]+)/([^/]+)$", path)
        if m:
            agent, tid = m.group(1), m.group(2)
            if tid == "task-1":
                task = TASK_1
            else:
                task = {"id": tid, "agent": agent, "device": "server", "kind": "session", "title": "历史会话", "goal": None, "stage": "已完成", "status": "completed", "started_at": NOW - 200000, "updated_at": NOW - 100000, "finished_at": NOW - 100000, "elapsed_sec": 120, "actions": [], "completed": [], "results": [], "blockers": [], "consumption": None, "next_plan": None, "deliverables": [], "can_stop": False, "source": "hermes"}
            return self._send(200, {"task": task, "events": [{"seq": 1, "ts": NOW - 3600000, "type": "task.created", "data": {"title": task["title"], "agent": agent}}, {"seq": 2, "ts": NOW - 300000, "type": "task.stage", "data": {"stage": task["stage"]}}], "timeline": []})
        if path == "/api/projects/v2":
            return self._send(200, {"projects": [PROJECT_NEXUS, PROJECT_TAIYI], "fetched_at": NOW})
        m = re.match(r"^/api/projects/v2/([^/]+)$", path)
        if m:
            pid = m.group(1)
            p = PROJECT_NEXUS if pid == PROJECT_NEXUS["id"] else PROJECT_TAIYI
            return self._send(200, {"project": p, "project_md": f"# {p['name']}\n\n## 目标\n\n{p['goal']}\n\n- 证据路径 `{p['evidence'][0]['path']}`", "related_sessions": [{"id": "dsh-task-1", "agent": "dsh", "title": "DSH 工程任务", "live": True, "updated_at": NOW - 60000}], "related_tasks": [{"id": "task-1", "agent": "dsh", "title": "重构 PWA v0.4 前端", "stage": "实现中"}], "fetched_at": NOW})
        if path == "/api/devices/server/panel":
            return self._send(200, SERVER_PANEL)
        if path == "/api/devices/mac/panel":
            return self._send(200, MAC_PANEL)
        m = re.match(r"^/api/devices/(zero|mitv|c152|p4x)/panel$", path)
        if m:
            return self._send(200, DEVICE_SIMPLE[m.group(1)])
        if re.match(r"^/api/devices/server/containers/[^/]+/logs$", path):
            name = path.split("/")[-2]
            return self._send(200, {"name": name, "logs": "2026-12-24 07:00:01 INFO started\n2026-12-24 07:05:12 WARN health slow\n"})
        if path == "/api/devices/mac/directories":
            cur = (q.get("path") or ["~/Projects"])[0]
            return self._send(200, {"path": cur, "parent": None, "dirs": [{"name": "nexus", "path": cur + "/nexus"}], "files": [{"name": "notes.md", "path": cur + "/notes.md", "size": 2000, "mtime_ms": NOW - 3600000, "mime": "text/markdown"}]})
        if path == "/api/devices/mac/files":
            fp = (q.get("path") or ["~/Projects/notes.md"])[0]
            return self._send(200, {"path": fp, "name": fp.split("/")[-1], "size": 20, "mime": "text/markdown", "content": "Mac device file content.\n", "encoding": "utf-8", "truncated": False})
        if path == "/api/devices/mac/files/download":
            return self._send_bytes(b"mock binary download", "application/octet-stream")
        if path == "/api/ops/incidents":
            return self._send(200, INCIDENTS)
        if path == "/api/attention":
            return self._send(200, ATTENTION)
        if path == "/api/notifications":
            return self._send(200, NOTIFICATIONS)
        if path == "/api/core/snapshot":
            return self._send(200, {"server_time": NOW, "version": "0.4.0", "agents": [{"id": "hermes", "status": "online"}], "providers": PROVIDERS, "dot": {"online": True, "session_id": "dot-sess-1"}, "tasks": {"active": [TASK_1], "scheduled": [{"id": "job-1"}], "history": [], "errors": {}}, "projects_summary": [{"id": PROJECT_NEXUS["id"], "name": "天枢 Nexus", "status": "进行中"}], "devices_summary": [{"id": "server", "name": "云服务器", "online": True, "status": "online", "summary": "ok"}], "attention": {"items": ATTENTION["items"], "count": 2, "quiet": False}, "notifications_unread": 1, "fetched_at": NOW})
        if path == "/api/security/status":
            return self._send(200, {"elevated_remaining": 0, "https": True, "password_file": "/opt/data/.nexus_pass", "audit": [{"ts": NOW - 60000, "event": "login_ok", "detail": "https=true", "ip": "127.0.0.1"}, {"ts": NOW - 3600000, "event": "unlock_ok", "detail": "seconds=600", "ip": "127.0.0.1"}]})
        return self._send(404, {"detail": "mock endpoint not found: " + path})
    def _send_bytes(self, data, ctype):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()
        self.wfile.write(data)

# ---------------------------------------------------------------------------
# 无头浏览器（CDP）
# ---------------------------------------------------------------------------
def find_chrome():
    cands = [os.environ.get("NEXUS_CHROME", "")]
    cands += glob.glob("/opt/data/home/.cache/patchright-browsers/chromium-*/chrome-linux64/chrome")
    cands += glob.glob("/opt/data/home/.cache/patchright-browsers/chromium_headless_shell-*/chrome-headless-shell-linux64/chrome-headless-shell")
    cands += glob.glob("/root/.cache/ms-playwright/chromium-*/chrome-linux*/chrome")
    for c in cands:
        if c and os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    return None

def visual_check(results_path=None):
    import websocket
    chrome = find_chrome()
    if not chrome:
        return {"ok": False, "skipped": True, "reason": "未找到可执行 Chrome/Chromium"}
    srv = ThreadingHTTPServer(("127.0.0.1", 0), MockHandler)
    srv.daemon_threads = True
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{port}/"
    # free port for CDP
    s = socket.socket(); s.bind(("127.0.0.1", 0)); cdp_port = s.getsockname()[1]; s.close()
    profile = tempfile.mkdtemp(prefix="nexus_v04_chrome_")
    cmd = [chrome, "--headless=new", "--no-sandbox", "--disable-gpu", "--disable-dev-shm-usage", "--hide-scrollbars",
           f"--remote-debugging-port={cdp_port}", f"--user-data-dir={profile}", "--window-size=390,844", "about:blank"]
    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    out = {"ok": False, "base": base, "shots": [], "checks": {}, "console_errors": []}
    ws = None
    try:
        target = None
        for _ in range(60):
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{cdp_port}/json/list", timeout=2) as r:
                    tabs = json.load(r)
                target = next((t for t in tabs if t.get("type") == "page"), None)
                if target:
                    break
            except Exception:
                pass
            time.sleep(0.2)
        if not target:
            raise RuntimeError("Chrome CDP 未就绪")
        ws = websocket.create_connection(target["webSocketDebuggerUrl"], timeout=60)
        msg_id = 0
        events = []
        def send(method, params=None):
            nonlocal msg_id
            msg_id += 1
            ws.send(json.dumps({"id": msg_id, "method": method, "params": params or {}}))
            while True:
                msg = json.loads(ws.recv())
                if msg.get("id") == msg_id:
                    if "error" in msg:
                        raise RuntimeError(f"{method}: {msg['error']}")
                    return msg.get("result", {})
                events.append(msg)
        def ev(expr):
            r = send("Runtime.evaluate", {"expression": expr, "returnByValue": True, "awaitPromise": True})
            res = r.get("result", {})
            if res.get("subtype") == "error" or r.get("exceptionDetails"):
                raise RuntimeError(f"eval failed: {expr[:100]} :: {json.dumps(r.get('exceptionDetails') or res, ensure_ascii=False)[:300]}")
            return res.get("value")
        def wait_for(expr, timeout=15, label=""):
            t0 = time.time()
            while time.time() - t0 < timeout:
                try:
                    if ev(f"Boolean({expr})"):
                        return True
                except Exception:
                    pass
                time.sleep(0.25)
            out["checks"].setdefault("wait_failures", []).append(label or expr[:80])
            return False
        def shot(name):
            r = send("Page.captureScreenshot", {"format": "png"})
            path = OUT_EVIDENCE / name
            path.write_bytes(base64.b64decode(r["data"]))
            out["shots"].append(name)
        def metrics(label):
            m = ev("""(() => {
              const de = document.documentElement;
              const active = document.querySelector('.page.active');
              const over = [];
              if (active) {
                const vw = window.innerWidth;
                for (const el of active.querySelectorAll('*')) {
                  const r = el.getBoundingClientRect();
                  if (r.width > 0 && (r.right > vw + 2 || r.left < -2) && getComputedStyle(el).position !== 'fixed') {
                    over.push(el.tagName + '.' + (el.className && el.className.baseVal === undefined ? String(el.className).split(' ')[0] : ''));
                    if (over.length >= 8) break;
                  }
                }
              }
              return {view: (window.__nexus_view || ''), scrollW: de.scrollWidth, innerW: window.innerWidth,
                bodyW: document.body.scrollWidth, overflow: de.scrollWidth > window.innerWidth + 1 || document.body.scrollWidth > window.innerWidth + 1,
                overflowEls: over, active: active ? active.id : ''};
            })()""")
            m["label"] = label
            out["checks"].setdefault("metrics", {})[label] = m
            return m
        def click(sel):
            return ev(f"(() => {{ const el = document.querySelector({json.dumps(sel)}); if (!el) return false; el.click(); return true; }})()")
        def wait_text(sel, text, timeout=10):
            return wait_for(f"!!document.querySelector({json.dumps(sel)}) && document.querySelector({json.dumps(sel)}).innerText.includes({json.dumps(text)})", timeout, f"text {text}")

        send("Page.enable"); send("Runtime.enable"); send("Log.enable"); send("Network.enable")
        send("Emulation.setDeviceMetricsOverride", {"width": 390, "height": 844, "deviceScaleFactor": 2, "mobile": True})
        send("Emulation.setTouchEmulationEnabled", {"enabled": True, "maxTouchPoints": 5})
        send("Page.navigate", {"url": base})
        wait_for("document.readyState==='complete' && !!document.querySelector('#app') && !document.querySelector('#app').classList.contains('hidden')", 20, "app boot")
        wait_for("!!document.querySelector('#dotStatus .dot-status')", 15, "dot status")
        time.sleep(0.5)
        out["checks"]["dot"] = metrics("dot")
        # login page visual via showLogin then reload
        ev("showLogin()")
        time.sleep(0.3)
        shot("pwa-v04-01-login.png")
        out["checks"]["login"] = metrics("login")
        ev("location.reload()")
        wait_for("!!document.querySelector('#app') && !document.querySelector('#app').classList.contains('hidden')", 20, "app reload")
        wait_for("!!document.querySelector('#dotStatus .dot-status')", 15, "dot reloaded")
        time.sleep(0.4)
        shot("pwa-v04-02-dot.png")
        # dot memory expand + search
        click('[data-action="dot-memory-toggle"]')
        wait_for("!!document.querySelector('#dotMemorySearch')", 10, "dot memory")
        time.sleep(0.3)
        ev("""(() => { const i=document.querySelector('#dotMemorySearch'); i.value='Nexus'; i.dispatchEvent(new Event('input',{bubbles:true})); })()""")
        time.sleep(0.2)
        out["checks"]["dot_memory_filtered"] = ev("document.querySelector('#dotMemoryList').innerText.includes('Nexus') && !document.querySelector('#dotMemoryList').innerText.includes('偏好简洁直接')")
        shot("pwa-v04-03-dot-memory.png")
        ev("""(() => { const i=document.querySelector('#dotMemorySearch'); i.value=''; i.dispatchEvent(new Event('input',{bubbles:true})); })()""")
        # dot chat send
        ev("""(() => { const ta=document.querySelector('#dotInput'); ta.value='你好 Dot'; ta.dispatchEvent(new Event('input',{bubbles:true})); document.querySelector('#dotSend').click(); })()""")
        wait_for("document.querySelector('#dotMessages').innerText.includes('收到，界面通过')", 15, "dot send reply")
        wait_for("!document.querySelector('#dotSend').classList.contains('stop')", 10, "dot send done")
        out["checks"]["dot_send_reply"] = ev("document.querySelector('#dotMessages').innerText.includes('收到，界面通过')")
        shot("pwa-v04-03b-dot-chat.png")
        # dot brief target click -> task detail
        click('[data-action="dot-brief-target"]')
        wait_for("document.querySelector('#view-subpage.active') && document.querySelector('#view-subpage').innerText.includes('重构 PWA v0.4 前端')", 15, "dot brief -> task detail")
        time.sleep(0.4)
        shot("pwa-v04-04-task-detail.png")
        out["checks"]["task_detail"] = metrics("task-detail")
        ev("history.back()")
        wait_for("document.querySelector('#view-dot.active')", 10, "back to dot")
        time.sleep(0.3)

        # chat: hermes -> model deepseek
        click('.tab[data-view="chat"]')
        wait_for("!!document.querySelector('#view-chat.active') && document.querySelector('#chatMessages').innerText.length>0", 15, "chat hermes")
        time.sleep(0.4)
        ev("""(() => { const ta=document.querySelector('#chatInput'); ta.value='你好 Hermes'; ta.dispatchEvent(new Event('input',{bubbles:true})); document.querySelector('#chatSend').click(); })()""")
        wait_for("document.querySelector('#chatMessages').innerText.includes('收到，界面通过')", 15, "hermes send reply")
        wait_for("!document.querySelector('#chatSend').classList.contains('stop')", 10, "hermes send done")
        out["checks"]["hermes_send_reply"] = ev("document.querySelector('#chatMessages').innerText.includes('收到，界面通过')")
        click('#engineBtn')
        wait_for("!!document.querySelector('#sheet:not(.hidden)') && document.querySelector('#sheetBody').innerText.includes('DeepSeek')", 15, "engine picker")
        time.sleep(0.3)
        shot("pwa-v04-05-engine-picker.png")
        click('[data-action="switch-engine"][data-engine="model:deepseek"]')
        wait_for("!!document.querySelector('#modelSelect') && document.querySelector('#chatMessages').innerText.includes('界面通过')", 15, "model chat")
        time.sleep(0.4)
        out["checks"]["model_chat"] = metrics("chat-model")
        shot("pwa-v04-06-chat-model.png")
        # send message streaming
        ev("""(() => { const ta=document.querySelector('#chatInput'); ta.value='只回复四个字：界面通过'; ta.dispatchEvent(new Event('input',{bubbles:true})); document.querySelector('#chatSend').click(); })()""")
        wait_for("!document.querySelector('#chatInput').disabled && document.querySelector('#chatMessages').innerText.includes('流式 Markdown 渲染完成')", 15, "model send")
        wait_for("!document.querySelector('#chatSend').classList.contains('stop')", 10, "model send done")
        time.sleep(0.3)
        out["checks"]["model_send_reply"] = ev("document.querySelector('#chatMessages').innerText.includes('流式 Markdown 渲染完成')")
        out["checks"]["model_codeblock"] = ev("!!document.querySelector('#chatMessages .codeblock')")
        shot("pwa-v04-07-chat-streaming-done.png")
        # provider settings sheet
        click('[data-action="provider-settings"]')
        wait_for("!!document.querySelector('#sheet:not(.hidden)') && !!document.querySelector('#provBase')", 15, "provider settings")
        time.sleep(0.4)
        out["checks"]["provider_key_not_echoed"] = ev("document.querySelector('#provKey').value === '' && document.querySelector('#provKey').placeholder.includes('已配置')")
        shot("pwa-v04-08-provider-settings.png")
        click('[data-action="provider-test"]')
        wait_for("document.querySelector('#toast').innerText.includes('连接测试通过')", 12, "provider test")
        out["checks"]["provider_test_ok"] = ev("document.querySelector('#toast').innerText.includes('连接测试通过')")
        click('#sheetClose')
        # dsh engine
        click('#engineBtn')
        wait_for("!!document.querySelector('[data-action=\"switch-engine\"][data-engine=\"dsh\"]')", 10, "picker2")
        click('[data-action="switch-engine"][data-engine="dsh"]')
        wait_for("!!document.querySelector('#dshModelSelect') && document.querySelector('#chatMessages').innerText.includes('契约')", 15, "dsh chat")
        time.sleep(0.4)
        out["checks"]["dsh_chat"] = metrics("chat-dsh")
        shot("pwa-v04-09-chat-dsh.png")
        # codex engine
        click('#engineBtn')
        wait_for("!!document.querySelector('[data-action=\"switch-engine\"][data-engine=\"codex\"]')", 10, "picker3")
        click('[data-action="switch-engine"][data-engine="codex"]')
        wait_for("!!document.querySelector('#chatMessages') && document.querySelector('#chatComposerMeta').innerText.includes('在 ChatGPT 打开')", 15, "codex chat")
        time.sleep(0.4)
        shot("pwa-v04-10-chat-codex.png")
        ev("""(() => { const ta=document.querySelector('#chatInput'); ta.value='你好 Codex'; ta.dispatchEvent(new Event('input',{bubbles:true})); document.querySelector('#chatSend').click(); })()""")
        wait_for("document.querySelector('#chatMessages').innerText.includes('Codex 界面通过')", 15, "codex send reply")
        wait_for("!document.querySelector('#chatSend').classList.contains('stop')", 10, "codex send done")
        out["checks"]["codex_send_reply"] = ev("document.querySelector('#chatMessages').innerText.includes('Codex 界面通过')")
        # dsh mac engine
        click('#engineBtn')
        wait_for("!!document.querySelector('[data-action=\"switch-engine\"][data-engine=\"dshmac\"]')", 10, "picker4")
        click('[data-action="switch-engine"][data-engine="dshmac"]')
        wait_for("document.querySelector('#chatComposerMeta').innerText.includes('工作目录')", 15, "dshmac chat")
        time.sleep(0.4)
        shot("pwa-v04-11-chat-dshmac.png")
        ev("""(() => { const ta=document.querySelector('#chatInput'); ta.value='在 Mac 上执行任务'; ta.dispatchEvent(new Event('input',{bubbles:true})); document.querySelector('#chatSend').click(); })()""")
        wait_for("document.querySelector('#chatMessages').innerText.includes('Mac 任务完成：界面通过。')", 15, "dshmac send reply")
        wait_for("!document.querySelector('#chatSend').classList.contains('stop')", 10, "dshmac send done")
        out["checks"]["dshmac_send_reply"] = ev("document.querySelector('#chatMessages').innerText.includes('Mac 任务完成：界面通过。')")

        # tasks
        click('.tab[data-view="tasks"]')
        wait_for("!!document.querySelector('#view-tasks.active') && document.querySelector('#view-tasks').innerText.includes('重构 PWA v0.4 前端')", 15, "tasks")
        time.sleep(0.4)
        out["checks"]["tasks"] = metrics("tasks")
        shot("pwa-v04-12-tasks.png")
        click('[data-action="tasks-tab"][data-tab="scheduled"]')
        time.sleep(0.2)
        out["checks"]["tasks_scheduled"] = ev("document.querySelector('#view-tasks').innerText.includes('每日巡检')")
        click('[data-action="tasks-tab"][data-tab="history"]')
        time.sleep(0.2)
        out["checks"]["tasks_history"] = ev("document.querySelector('#view-tasks').innerText.includes('历史会话')")
        click('[data-action="task-detail"][data-agent="hermes"]')
        wait_for("document.querySelector('#view-subpage.active') && document.querySelector('#view-subpage').innerText.includes('未获取到')", 15, "task detail NA")
        time.sleep(0.3)
        out["checks"]["task_detail_na"] = ev("document.querySelector('#view-subpage').innerText.includes('未获取到') && !document.querySelector('#view-subpage').innerText.includes('NaN')")
        shot("pwa-v04-13-task-detail-na.png")
        click('#btnBack')
        time.sleep(0.3)

        # projects
        click('.tab[data-view="projects"]')
        wait_for("!!document.querySelector('#projectsList') && document.querySelector('#projectsList').innerText.includes('天枢 Nexus')", 15, "projects")
        time.sleep(0.4)
        out["checks"]["projects"] = metrics("projects")
        shot("pwa-v04-14-projects.png")
        ev("""(() => { const i=document.querySelector('#projectSearch'); i.value='太医'; i.dispatchEvent(new Event('input',{bubbles:true})); })()""")
        time.sleep(0.2)
        out["checks"]["projects_search"] = ev("document.querySelector('#projectsList').innerText.includes('太医') && !document.querySelector('#projectsList').innerText.includes('天枢 Nexus')")
        ev("""(() => { const i=document.querySelector('#projectSearch'); i.value=''; i.dispatchEvent(new Event('input',{bubbles:true})); })()""")
        click('[data-action="project-detail"][data-id="PROJ-2026-123"]')
        wait_for("document.querySelector('#view-subpage.active') && document.querySelector('#view-subpage').innerText.includes('docs/28-v0.4-API契约.md')", 15, "project detail")
        time.sleep(0.4)
        shot("pwa-v04-15-project-detail.png")
        out["checks"]["project_detail"] = metrics("project-detail")
        click('#btnBack')
        time.sleep(0.3)

        # devices
        click('.tab[data-view="devices"]')
        wait_for("!!document.querySelector('#view-devices.active') && document.querySelector('#view-devices').innerText.includes('云服务器') && document.querySelector('#view-devices').innerText.includes('P4X')", 20, "devices")
        time.sleep(0.4)
        out["checks"]["devices"] = metrics("devices")
        shot("pwa-v04-16-devices.png")
        click('[data-action="device-open"][data-id="server"]')
        wait_for("document.querySelector('#view-subpage.active') && document.querySelector('#view-subpage').innerText.includes('taiyi-web')", 15, "server panel")
        time.sleep(0.4)
        shot("pwa-v04-17-device-server.png")
        out["checks"]["server_panel"] = metrics("device-server")
        click('[data-action="container-logs"]')
        wait_for("!!document.querySelector('#sheet:not(.hidden)') && document.querySelector('#sheetBody').innerText.includes('health slow')", 10, "container logs")
        time.sleep(0.2)
        shot("pwa-v04-18-container-logs.png")
        click('#sheetClose')
        click('[data-action="container-action-menu"]')
        wait_for("!!document.querySelector('#sheet:not(.hidden)') && document.querySelector('#sheetBody').innerText.includes('重启容器')", 10, "container action menu")
        click('[data-action="container-action-run"][data-act="container_restart"]')
        wait_for("!document.querySelector('#modal').classList.contains('hidden') && document.querySelector('#modalTitle').innerText.includes('重启容器')", 10, "container confirm")
        ev("""(() => { const i=document.querySelector('#modalInput'); i.value='回归测试'; document.querySelector('#modalForm').requestSubmit(); })()""")
        wait_for("!document.querySelector('#modal').classList.contains('hidden') && document.querySelector('#modalTitle').innerText.includes('解锁敏感操作')", 10, "container unlock")
        ev("""(() => { const i=document.querySelector('#modalInput'); i.value='mock-pass'; document.querySelector('#modalForm').requestSubmit(); })()""")
        wait_for("document.querySelector('#modal').classList.contains('hidden')", 10, "container action done")
        out["checks"]["container_action_ok"] = ev("state.elevatedRemaining > 0")
        click('#btnBack')
        time.sleep(0.3)
        click('[data-action="device-open"][data-id="mac"]')
        wait_for("document.querySelector('#view-subpage.active') && document.querySelector('#view-subpage').innerText.includes('MacBook-Pro')", 15, "mac panel")
        time.sleep(0.4)
        shot("pwa-v04-19-device-mac.png")
        out["checks"]["mac_panel"] = metrics("device-mac")
        click('[data-action="browse-source"][data-source="devices-mac"]')
        wait_for("!!document.querySelector('#sheet:not(.hidden)') && document.querySelector('#sheetBody').innerText.includes('~/Projects')", 10, "mac browser roots")
        click('[data-action="browser-goto"]')
        wait_for("document.querySelector('#sheetBody').innerText.includes('notes.md')", 10, "mac browser dir")
        click('[data-action="browser-open-file"]')
        wait_for("document.querySelector('#sheetBody').innerText.includes('Mac device file content.')", 10, "mac browser file")
        out["checks"]["browser_file_open"] = ev("document.querySelector('#sheetBody').innerText.includes('Mac device file content.')")
        shot("pwa-v04-19b-mac-browser-file.png")
        click('#sheetClose')
        click('#btnBack')
        time.sleep(0.3)
        click('[data-action="device-open"][data-id="zero"]')
        wait_for("document.querySelector('#view-subpage.active') && document.querySelector('#view-subpage').innerText.includes('天枢 0.4.8')", 15, "zero panel")
        time.sleep(0.3)
        shot("pwa-v04-20-device-zero.png")
        out["checks"]["zero_panel"] = metrics("device-zero")
        click('#btnBack')
        time.sleep(0.3)

        # ops via bell
        click('#btnMessages')
        wait_for("!!document.querySelector('#view-ops.active') && document.querySelector('#view-ops').innerText.includes('发生了什么')", 15, "ops")
        time.sleep(0.4)
        out["checks"]["ops"] = metrics("ops")
        out["checks"]["ops_six_questions"] = ev("['发生了什么','影响','是否解决','太医操作','是否需要你','如何处理'].every(t=>document.querySelector('#view-ops').innerText.includes(t))")
        out["checks"]["ops_resolve_button"] = ev("!!document.querySelector('[data-action=\"ops-resolve\"]')")
        shot("pwa-v04-21-ops.png")
        click('[data-action="ops-mark-read"][data-kind="incident"]')
        time.sleep(0.2)
        click('[data-action="ops-resolve"]')
        wait_for("!document.querySelector('#modal').classList.contains('hidden') && !!document.querySelector('#modalInput')", 10, "resolve modal")
        time.sleep(0.2)
        shot("pwa-v04-22-ops-resolve-confirm.png")
        ev("""(() => { const i=document.querySelector('#modalInput'); i.value='已确认回滚镜像'; document.querySelector('#modalForm').requestSubmit(); })()""")
        time.sleep(0.6)
        if ev("!document.querySelector('#modal').classList.contains('hidden') && document.querySelector('#modalTitle').innerText.includes('解锁敏感操作')"):
            shot("pwa-v04-22b-ops-unlock.png")
            ev("""(() => { const i=document.querySelector('#modalInput'); i.value='mock-pass'; document.querySelector('#modalForm').requestSubmit(); })()""")
        wait_for("document.querySelector('#modal').classList.contains('hidden')", 10, "resolve done")
        wait_for("document.querySelector('#view-ops').innerText.includes('已解决')", 10, "incident resolved")
        out["checks"]["ops_resolved"] = ev("document.querySelector('#view-ops').innerText.includes('已解决')")
        time.sleep(0.3)

        # settings
        click('#btnSettings')
        wait_for("!!document.querySelector('#view-settings.active') && document.querySelector('#view-settings').innerText.includes('服务状态')", 15, "settings")
        time.sleep(0.4)
        out["checks"]["settings"] = metrics("settings")
        shot("pwa-v04-23-settings.png")
        click('[data-action="set-theme"][data-mode="light"]')
        time.sleep(0.3)
        out["checks"]["light_theme"] = ev("document.documentElement.dataset.theme === 'light'")
        shot("pwa-v04-24-settings-light.png")
        click('[data-action="set-theme"][data-mode="dark"]')
        time.sleep(0.2)

        # collect console errors
        errs = []
        for e in events:
            if e.get("method") == "Runtime.exceptionThrown":
                d = e.get("params", {}).get("exceptionDetails", {})
                errs.append((d.get("text") or "")[:200] + " " + str(d.get("exception", {}).get("description", ""))[:200])
            elif e.get("method") == "Log.entryAdded":
                ent = e.get("params", {}).get("entry", {})
                if ent.get("level") == "error" and "Failed to load resource" not in ent.get("text", ""):
                    errs.append(ent.get("text", "")[:200])
        out["console_errors"] = errs[:30]
        out["checks"]["overflow"] = [(k, v.get("overflow"), v.get("overflowEls")) for k, v in out["checks"].get("metrics", {}).items() if v.get("overflow")]
        out["checks"]["wait_failures"] = out["checks"].get("wait_failures", [])
        out["ok"] = (not out["console_errors"]) and (not out["checks"]["overflow"]) and (not out["checks"]["wait_failures"]) and all(
            out["checks"].get(k) for k in ["dot_memory_filtered", "dot_send_reply", "hermes_send_reply", "model_send_reply", "model_codeblock", "provider_key_not_echoed", "provider_test_ok", "codex_send_reply", "dshmac_send_reply", "tasks_scheduled", "tasks_history", "task_detail_na", "projects_search", "browser_file_open", "container_action_ok", "ops_six_questions", "ops_resolve_button", "ops_resolved", "light_theme"]
        )
    except Exception as exc:
        out["error"] = f"{type(exc).__name__}: {exc}"
    finally:
        try:
            if ws: ws.close()
        except Exception:
            pass
        try:
            proc.terminate(); proc.wait(timeout=5)
        except Exception:
            try: proc.kill()
            except Exception: pass
        try: srv.shutdown()
        except Exception: pass
        shutil.rmtree(profile, ignore_errors=True)
    if results_path:
        Path(results_path).write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding="utf-8")
    return out

def main():
    static_only = "--static" in sys.argv
    print("== 天枢 Nexus v0.4 PWA 检查 ==")
    st = static_checks()
    print(json.dumps(st, ensure_ascii=False, indent=1))
    out = {"static": st}
    visual = None
    if not static_only:
        print("== 无头浏览器检查（本地 mock） ==")
        visual = visual_check(OUT_RESULTS / "pwa_v04_visual.json")
        out["visual"] = visual
        print(json.dumps({k: visual.get(k) for k in ("ok", "shots", "console_errors", "error", "skipped")}, ensure_ascii=False, indent=1))
        print("checks:", json.dumps({k: v for k, v in visual.get("checks", {}).items() if k != "metrics"}, ensure_ascii=False)[:2500])
        print("metrics overflow:", [m for m in visual.get("checks", {}).get("metrics", {}).values() if m.get("overflow")])
    (OUT_RESULTS / "pwa_v04.json").write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding="utf-8")
    ok = bool(st.get("ok")) and (visual is None or bool(visual.get("ok")))
    print("RESULT:", "PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)

if __name__ == "__main__":
    main()
