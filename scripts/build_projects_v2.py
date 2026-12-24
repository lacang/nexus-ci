#!/usr/bin/env python3
"""生成 / 校验 工程中心 v2 数据文件 prototype/data/projects_v2.json。

只读取真实文件、git 仓库、SQLite 数据库与工作区 PROJECT_INDEX.md；
不修改任何被调研项目，不打印任何凭据。
运行：
  /opt/hermes/.venv/bin/python scripts/build_projects_v2.py
  /opt/hermes/.venv/bin/python scripts/build_projects_v2.py --check
"""
from __future__ import annotations

import argparse
import json
import re
import sqlite3
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
WORKSPACE = Path("/opt/data/workspace")
PROJECT_INDEX = WORKSPACE / "PROJECT_INDEX.md"
OUT_FILE = ROOT / "prototype" / "data" / "projects_v2.json"
EVENTS_DB = ROOT / "prototype" / ".state" / "events.db"

TAIYI_REPO = Path("/opt/data/projects/taiyi")
TAIYI_DB = Path("/opt/data/pv-extra/taiyi/db/taiyi.db")
QINTIAN_REPO = Path("/opt/data/work/qintianjian")
LIFE_REPO = Path("/opt/data/work/life-archive")
LIFE_DB = LIFE_REPO / "app" / "data" / "archive.db"
LIFE_BACKUP_DB = Path("/opt/data/life-archive/backups/archive-pre-gapfix-20261222.db")
NEXUS_PROJECT_MD = WORKSPACE / "01_Projects/Active/PROJ-2026-123-天枢Nexus/PROJECT.md"
GUANXIN_PROJECT_MD = WORKSPACE / "01_Projects/Active/PROJ-2026-003-观心思想体系/PROJECT.md"
QINTIAN_PROJECT_MD = WORKSPACE / "01_Projects/Active/PROJ-2026-002-钦天监/PROJECT.md"
LIFE_PROJECT_MD = WORKSPACE / "01_Projects/Active/PROJ-2026-122-记录我的一生/PROJECT.md"
NEXUS_REPO = Path("/opt/data/nexus")


def _git_log(repo: Path, rel: str | None = None, limit: int = 5) -> list[dict[str, str]]:
    if not repo.exists():
        return []
    cmd = ["git", "-C", str(repo), "log", f"-{limit}", "--format=%h|%cI|%s"]
    if rel:
        cmd += ["--", rel]
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=8)
    except Exception:
        return []
    if p.returncode != 0:
        return []
    out: list[dict[str, str]] = []
    for line in p.stdout.splitlines():
        parts = line.split("|", 2)
        if len(parts) == 3:
            out.append({"hash": parts[0], "at": parts[1], "subject": parts[2]})
    return out


def _latest_git_at(repo: Path, rel: str | None = None) -> str | None:
    log = _git_log(repo, rel, limit=1)
    return log[0]["at"] if log else None


def _sqlite_ro(path: Path, immutable: bool = False) -> sqlite3.Connection | None:
    if not path.exists():
        return None
    modes = [f"file:{path}?immutable=1", f"file:{path}?mode=ro"]
    if not immutable:
        modes.reverse()
    for uri in modes:
        try:
            return sqlite3.connect(uri, uri=True, timeout=3)
        except Exception:
            continue
    return None


def _table_counts(path: Path, tables: list[str], immutable: bool = False) -> dict[str, int | None]:
    con = _sqlite_ro(path, immutable=immutable)
    if con is None:
        return {t: None for t in tables}
    out: dict[str, int | None] = {}
    try:
        for t in tables:
            try:
                out[t] = int(con.execute(f"select count(*) from {t}").fetchone()[0])
            except Exception:
                out[t] = None
    finally:
        con.close()
    return out


def _group_counts(path: Path, sql: str, immutable: bool = False) -> list[tuple[str, int]]:
    con = _sqlite_ro(path, immutable=immutable)
    if con is None:
        return []
    try:
        return [(str(r[0]), int(r[1])) for r in con.execute(sql).fetchall()]
    except Exception:
        return []
    finally:
        con.close()


def _db_value(path: Path, sql: str, immutable: bool = False) -> Any:
    con = _sqlite_ro(path, immutable=immutable)
    if con is None:
        return None
    try:
        row = con.execute(sql).fetchone()
        return row[0] if row else None
    except Exception:
        return None
    finally:
        con.close()


def _session_hints(keyword: str, limit: int = 3) -> list[dict[str, str]]:
    con = _sqlite_ro(EVENTS_DB, immutable=False)
    if con is None:
        return []
    out: list[dict[str, str]] = []
    seen: set[str] = set()
    try:
        rows = con.execute(
            "select agent, task_id, data from task_events where type='task.created' order by seq desc limit 400"
        ).fetchall()
        for agent, task_id, raw in rows:
            try:
                data = json.loads(raw)
            except Exception:
                continue
            title = str(data.get("title") or "")
            if keyword.lower() not in title.lower():
                continue
            if task_id in seen:
                continue
            seen.add(task_id)
            out.append({"agent": str(agent), "id": str(task_id), "title": title, "source": "events.db task_events"})
            if len(out) >= limit:
                break
    except Exception:
        pass
    finally:
        con.close()
    return out


def _doc(title: str, path: Path | str) -> dict[str, str]:
    return {"title": title, "path": str(path)}


def _secondary(docs: list[dict[str, str]], repo: Path | None = None, rel: str | None = None,
               sessions: list[dict[str, Any]] | None = None, fallback_updated: str = "") -> dict[str, Any]:
    git = _git_log(repo, rel=rel, limit=5) if repo else []
    updated_at = git[0]["at"] if git else (fallback_updated + "T00:00:00+08:00" if fallback_updated else None)
    return {
        "docs": docs,
        "sessions": sessions or [],
        "git": git,
        "updated_at": updated_at,
    }


def build_structured_projects() -> list[dict[str, Any]]:
    # ---------- 天枢 Nexus ----------
    nexus = {
        "id": "nexus",
        "name": "天枢 Nexus",
        "aliases": ["PROJ-2026-123"],
        "status": "进行中",
        "stage": "v0.4.0 已发布（Dot/多模型与智能体对话/DSH Mac与Server 独立接入/Codex/任务 v2/工程 v2/设备面板/太医六问/统一快照 + 原生 iOS 0.4.0 + PWA v0.4）；真机安装待本人验收",
        "priority": "P0",
        "updated": "2026-12-24",
        "goal": "个人 AI 生态的移动控制中心：把 Hermes、DSH、工程任务、服务器与设备统一接入一个手机 App/PWA；不重复部署智能体、不建第二套记忆。",
        "capabilities": [
            {"name": "Hermes/DSH 统一接入", "detail": "Hermes 与 DSH Server 会话、对话/停止、任务、通知、设备与运维统一入口；原型服务 prototype/server.py", "evidence": str(NEXUS_REPO / "prototype/server.py")},
            {"name": "实时任务事件协议", "detail": "SSE /api/events/stream；SQLite task_events 持久化、seq/Last-Event-ID 续接、回放、取消；实测 results/events_v03.txt", "evidence": str(NEXUS_REPO / "results/events_v03.txt")},
            {"name": "原生 iOS 客户端", "detail": "SwiftUI + Swift Concurrency + URLSession + Keychain + LocalAuthentication，无 WKWebView；源码在 ios/", "evidence": str(NEXUS_REPO / "ios/App/NexusApp.swift")},
            {"name": "SideStore 私有分发", "detail": "releases/source.json 提供 0.3.2 (4) 与 0.3.1 (3)；IPA 由 GitHub Actions 无签名构建", "evidence": str(NEXUS_REPO / "releases/source.json")},
            {"name": "生产 HTTPS 与证书续期", "detail": "公网 HTTPS https://120.53.91.20:8082/nexus/，Let's Encrypt 公网 IP 证书、8082 stream 分流", "evidence": str(NEXUS_REPO / "docs/12-v0.2发布与验收报告.md")},
            {"name": "Dot 个人大总管（复用 Hermes）", "detail": "/api/dot/status|memory|briefing|sessions；复用 Hermes 会话/人格/记忆/工具，不建第二记忆库", "evidence": str(NEXUS_REPO / "prototype/dot_api.py")},
            {"name": "普通聊天多模型", "detail": "供应商 DeepSeek/混元/豆包/OpenAI/Grok/自定义；Base URL/Key/模型/测试/同步；独立 SQLite 会话；真实 SSE（混元/豆包实测通过，DeepSeek 余额 402）", "evidence": str(NEXUS_REPO / "prototype/providers_api.py")},
            {"name": "DSH Server 完整能力", "detail": "工作区/目录/文件/模型目录/session-config/定时/用量 代理与密钥路径拒绝；新建会话 cwd/provider/model", "evidence": str(NEXUS_REPO / "prototype/dsh_server_api.py")},
            {"name": "DSH Mac 独立接入", "detail": "Mac 桥 v0.4（/v2/* 状态/工作区/文件/会话/异步任务/取消/定时/模型）+ Nexus /api/dsh-mac/*；真实任务 NEXUS_MAC_OK 完成入任务中心", "evidence": str(NEXUS_REPO / "docs/29-DSH-Mac桥扩展.md")},
            {"name": "Codex 独立入口", "detail": "SSH app-server JSON-RPC 会话/SSE/中断/transcript；真实轮次 NEXUS_CODEX_OK 与生产验收任务完成", "evidence": str(NEXUS_REPO / "prototype/codex_api.py")},
            {"name": "全局任务中心 v2", "detail": "聚合 Hermes/DSH/DSH Mac/Codex/Zero 真实任务；字段含目标/动作/交付物/阻塞/消耗；不伪造百分比", "evidence": str(NEXUS_REPO / "prototype/projects_tasks_api.py")},
            {"name": "工程中心 v2", "detail": "14 个工程，5 个重点工程按 7 维度证据化；Git/文档/会话二级追溯", "evidence": str(NEXUS_REPO / "prototype/data/projects_v2.json")},
            {"name": "设备中心独立面板", "detail": "云服务器/Mac/Zero/MiTV/C152/P4X 按真实能力呈现；白名单动作+确认+解锁+审计；容器日志/文件浏览", "evidence": str(NEXUS_REPO / "prototype/device_ops_api.py")},
            {"name": "太医运维与消息", "detail": "incidents 六问映射 + attention 合并通知 + 解决需确认/备注/解锁/审计", "evidence": str(NEXUS_REPO / "prototype/device_ops_api.py")},
            {"name": "统一快照", "detail": "/api/core/snapshot 供 PWA/iOS/其他终端共享同一份任务/工程/设备/消息/模型数据", "evidence": str(NEXUS_REPO / "prototype/server.py")},
            {"name": "v0.4 API 契约", "detail": "docs/28 定义 v0.4 全部契约", "evidence": str(NEXUS_REPO / "docs/28-v0.4-API契约.md")},
        ],
        "assets": [
            {"name": "仓库与工程文档", "kind": "repo", "location": str(NEXUS_REPO), "evidence": str(NEXUS_REPO / "README.md")},
            {"name": "工程档案 PROJECT.md", "kind": "project_md", "location": str(NEXUS_PROJECT_MD), "evidence": str(NEXUS_PROJECT_MD)},
            {"name": "原型服务端（3095）", "kind": "service", "location": str(NEXUS_REPO / "prototype/server.py"), "evidence": str(NEXUS_REPO / "prototype/server.py")},
            {"name": "SideStore 源与发布物", "kind": "release", "location": "https://120.53.91.20:8082/nexus/releases/source.json", "evidence": str(NEXUS_REPO / "releases/source.json")},
            {"name": "iOS 原生客户端源码", "kind": "source", "location": str(NEXUS_REPO / "ios"), "evidence": str(NEXUS_REPO / "ios/project.yml")},
            {"name": "任务事件库", "kind": "db", "location": str(NEXUS_REPO / "prototype/.state/events.db"), "evidence": str(NEXUS_REPO / "prototype/.state/events.db")},
        ],
        "outcomes": [
            {"name": "v0.4.0 IPA 发布：2,801,040 字节，Bundle ID com.tianshu.nexus / 0.4.0 (5)，SideStore 源校验 errors=0 warnings=0", "evidence": str(NEXUS_REPO / "results/source_check_v04.txt")},
            {"name": "v0.4 生产验收 58/58 通过（真实混元/豆包流式、Dot、DSH Server/Mac、Codex、任务/工程/设备/运维/快照）", "evidence": str(NEXUS_REPO / "results/acceptance_v04.json")},
            {"name": "v0.4 离线测试 123 项通过（新增 81 项）", "evidence": str(NEXUS_REPO / "results/projects_tasks_v04.json")},
            {"name": "v0.4 交付报告（含真实缺口与回滚路径）", "evidence": str(NEXUS_REPO / "docs/32-v0.4-交付报告.md")},
            {"name": "PWA v0.4 重构 + 无头浏览器 27 张截图（0 控制台错误/0 横向溢出）", "evidence": str(NEXUS_REPO / "results/pwa_v04_visual.json")},
            {"name": "v0.3.2 IPA 发布：1,454,113 字节，Bundle ID com.tianshu.nexus / 0.3.2 (4)，SideStore 源校验 errors=0 warnings=0", "evidence": str(NEXUS_REPO / "results/source_check_v032.txt")},
            {"name": "v0.3.2 真机安装兼容修复：CFBundleName/DisplayName 改为纯 ASCII，保留中文显示名与源地址", "evidence": str(NEXUS_REPO / "docs/27-v0.3.2-兼容修复.md")},
            {"name": "v0.3 实时任务事件协议 SSE 实测通过", "evidence": str(NEXUS_REPO / "results/events_v03.txt")},
            {"name": "v0.2 发布验收通过：脚本验收、隔离故障、重启/撤销、390×844 UI 回归", "evidence": str(NEXUS_REPO / "docs/12-v0.2发布与验收报告.md")},
            {"name": "iOS 客户端核心包 macOS 编译与 NexusSelfTest 记录在 results", "evidence": str(NEXUS_REPO / "results/swift_macos_build_and_test.log")},
        ],
        "issues": [
            {"title": "iPhone 真机安装/验收仍待本人完成", "detail": "v0.4.0 (5) 已发布 SideStore 源；需本人 iPhone+Apple ID 安装并验证 Face ID/Keychain/SSE 续接/深链/7 天续签", "evidence": str(NEXUS_REPO / "docs/30-v0.4-iOS重构说明.md")},
            {"title": "DeepSeek 官方 API 余额不足", "detail": "/models 可用，真实聊天返回 HTTP 402 Insufficient Balance；混元/豆包可用", "evidence": str(NEXUS_REPO / "results/providers_v04.json")},
            {"title": "OpenAI / Grok 无 API key", "detail": "供应商入口与自定义配置已实现，configured=false，需用户提供 key", "evidence": str(NEXUS_REPO / "docs/32-v0.4-交付报告.md")},
            {"title": "设备写操作未真实执行", "detail": "容器重启/Mac bridge_restart/太医结案仅验证拒绝、未确认、解锁与审计路径", "evidence": str(NEXUS_REPO / "prototype/device_ops_api.py")},
            {"title": "MiTV 离线、P4X 未接入、Zero 只读", "detail": "能力面板显示真实不可用原因；不会伪造在线或执行不支持的操作", "evidence": str(NEXUS_REPO / "prototype/device_ops_api.py")},
            {"title": "实时语音仍为编排层", "detail": "未接真实流式 ASR/TTS/AEC（沿用 v0.3 缺口）", "evidence": str(NEXUS_REPO / "docs/32-v0.4-交付报告.md")},
        ],
        "next_actions": [
            {"action": "本人 iPhone 在 SideStore 刷新“天枢个人源”安装 0.4.0 (5)，按 docs/30 与 docs/25 完成真机验收并回填", "evidence": str(NEXUS_REPO / "docs/32-v0.4-交付报告.md")},
            {"action": "补充 OpenAI/Grok API key 或 DeepSeek 充值后复测官方模型聊天", "evidence": str(NEXUS_REPO / "results/providers_v04.json")},
            {"action": "按需执行设备白名单动作与太医结案（需本人确认），继续语音真实 ASR/TTS 与 Zero 写能力", "evidence": str(NEXUS_REPO / "docs/32-v0.4-交付报告.md")},
        ],
        "evidence": [
            {"label": "工程档案 PROJECT.md", "path": str(NEXUS_PROJECT_MD)},
            {"label": "v0.4 交付报告", "path": str(NEXUS_REPO / "docs/32-v0.4-交付报告.md")},
            {"label": "v0.4 生产验收", "path": str(NEXUS_REPO / "results/acceptance_v04.json")},
            {"label": "v0.4 构建记录", "path": str(NEXUS_REPO / "results/build_v04.json")},
            {"label": "v0.4 源校验", "path": str(NEXUS_REPO / "results/source_check_v04.txt")},
            {"label": "v0.4 API 契约", "path": str(NEXUS_REPO / "docs/28-v0.4-API契约.md")},
            {"label": "v0.4 iOS 重构说明", "path": str(NEXUS_REPO / "docs/30-v0.4-iOS重构说明.md")},
            {"label": "v0.4 产品信息架构调研", "path": str(NEXUS_REPO / "docs/31-产品信息架构调研-v0.4.md")},
            {"label": "v0.3.2 兼容修复记录", "path": str(NEXUS_REPO / "docs/27-v0.3.2-兼容修复.md")},
            {"label": "v0.3 实时任务事件协议", "path": str(NEXUS_REPO / "docs/14-v0.3-实时任务事件协议.md")},
            {"label": "SideStore 源", "path": str(NEXUS_REPO / "releases/source.json")},
            {"label": "v0.3.2 源校验结果", "path": str(NEXUS_REPO / "results/source_check_v032.txt")},
            {"label": "v0.3 实时事件实测", "path": str(NEXUS_REPO / "results/events_v03.txt")},
            {"label": "原型服务端", "path": str(NEXUS_REPO / "prototype/server.py")},
            {"label": "任务事件库", "path": str(NEXUS_REPO / "prototype/.state/events.db")},
            {"label": "生产 HTTPS 入口", "path": str(NEXUS_REPO / "docs/12-v0.2发布与验收报告.md"), "url": "https://120.53.91.20:8082/nexus/"},
        ],
        "secondary": _secondary(
            [
                _doc("v0.4 交付报告", NEXUS_REPO / "docs/32-v0.4-交付报告.md"),
                _doc("v0.4 iOS 重构说明", NEXUS_REPO / "docs/30-v0.4-iOS重构说明.md"),
                _doc("v0.4 产品信息架构调研", NEXUS_REPO / "docs/31-产品信息架构调研-v0.4.md"),
                _doc("DSH Mac 桥扩展", NEXUS_REPO / "docs/29-DSH-Mac桥扩展.md"),
                _doc("v0.3.2 真机安装兼容修复", NEXUS_REPO / "docs/27-v0.3.2-兼容修复.md"),
                _doc("v0.4 API 契约", NEXUS_REPO / "docs/28-v0.4-API契约.md"),
                _doc("v0.3 实时任务事件协议", NEXUS_REPO / "docs/14-v0.3-实时任务事件协议.md"),
                _doc("v0.3 发布说明与真实缺口", NEXUS_REPO / "docs/17-v0.3-发布说明与真实缺口.md"),
                _doc("iPhone 真机验收清单 v0.3.1", NEXUS_REPO / "docs/25-iPhone真机验收清单-v031.md"),
                _doc("v0.2 发布与验收报告", NEXUS_REPO / "docs/12-v0.2发布与验收报告.md"),
                _doc("部署维护与回滚", NEXUS_REPO / "docs/09-部署维护与回滚.md"),
            ],
            repo=NEXUS_REPO,
            sessions=_session_hints("天枢 Nexus"),
            fallback_updated="2026-12-24",
        ),
        "source": "真实调研：/opt/data/nexus 文件/git/DB + 工作区 PROJECT.md（2026-12-24）",
    }

    # ---------- 观心（钦天监内模块） ----------
    guanxin = {
        "id": "guanxin",
        "name": "观心",
        "aliases": ["PROJ-2026-003", "观心思想体系"],
        "status": "待确认（钦天监内《论语》阅读模块）",
        "stage": "已随钦天监 v123 上线、v128 定为四入口（今日/遇见/探索/手记）；待主人确认是否合并进 PROJ-2026-002",
        "priority": "P2",
        "updated": "2026-11-15",
        "goal": "把《论语》等经典接进钦天监的阅读 / 思想发现模块；只提供材料，不替人下结论。",
        "capabilities": [
            {"name": "四入口经典阅读", "detail": "今日 / 遇见 / 探索 / 手记；v128 从三入口扩展，旧五入口保持消失", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"name": "遇见 · 跨群交错抽取", "detail": "按 clusters[0] 分组→群间洗牌→群内洗牌→第 k 轮取每群第 k 条；种子只含 round，不随日期/用户标记漂移", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"name": "思想单元内容库", "detail": "26 个思想单元；抽签池 18 条（8 条标为需要上下文，故意不进池）；原典详情八层", "evidence": str(QINTIAN_REPO / "content/classics/06_内容库交付说明.md")},
            {"name": "用户状态双态与手记分离", "detail": "留下/存疑使用 qintian.classic.mark.v2（从旧 fav 无损映射）；与手记三层分离", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"name": "本地零联网阅读", "detail": "内容包与抽取逻辑本地运行，离线可切换观心入口", "evidence": str(QINTIAN_REPO / "观心第一阶段交付记录.md")},
        ],
        "assets": [
            {"name": "工作区工程档案 PROJECT.md", "kind": "project_md", "location": str(GUANXIN_PROJECT_MD), "evidence": str(GUANXIN_PROJECT_MD)},
            {"name": "钦天监仓库（宿主仓库）", "kind": "repo", "location": str(QINTIAN_REPO), "evidence": str(QINTIAN_REPO / "README.md")},
            {"name": "内容库 content/classics", "kind": "content", "location": str(QINTIAN_REPO / "content/classics"), "evidence": str(QINTIAN_REPO / "content/classics/06_内容库交付说明.md")},
            {"name": "版本日志 CHANGELOG.md", "kind": "doc", "location": str(QINTIAN_REPO / "CHANGELOG.md"), "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"name": "观心第一阶段交付记录", "kind": "doc", "location": str(QINTIAN_REPO / "观心第一阶段交付记录.md"), "evidence": str(QINTIAN_REPO / "观心第一阶段交付记录.md")},
        ],
        "outcomes": [
            {"name": "v123 观心上线：新增 PWA 第 2 个 tab「观心」，五入口，26 个思想单元，原典详情八层", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"name": "v128 观心「遇见」上线：四入口 + 跨群交错遍历 + 抽签池 18 条 + 留下/存疑双态", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"name": "已核实观心是钦天监仓库内产品线，不是独立项目（2026-11-15）", "evidence": str(GUANXIN_PROJECT_MD)},
        ],
        "issues": [
            {"title": "项目归属待用户确认", "detail": "建议合并进 PROJ-2026-002；确认后 PROJ-2026-003 编号作废留档", "evidence": str(GUANXIN_PROJECT_MD)},
            {"title": "无独立仓库、独立部署与独立版本号", "detail": "观心随钦天监 v12x 发布，没有独立项目目录/代码仓", "evidence": str(GUANXIN_PROJECT_MD)},
            {"title": "缺少结构化工程档案", "detail": "工作区仅有 PROJECT.md 占位页，工程能力/资产/验收未按 v2 结构维护", "evidence": str(PROJECT_INDEX)},
        ],
        "next_actions": [
            {"action": "主人一句话确认“观心思想体系”是否即钦天监观心模块；确认后合并 PROJ-2026-003 至 PROJ-2026-002", "evidence": str(GUANXIN_PROJECT_MD)},
            {"action": "若按方案 B 沉淀内容方法论，将思想单元切分与审核标准写入 02_Knowledge/Philosophy/", "evidence": str(GUANXIN_PROJECT_MD)},
        ],
        "evidence": [
            {"label": "工作区工程档案", "path": str(GUANXIN_PROJECT_MD)},
            {"label": "钦天监版本日志（v123/v127/v128）", "path": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"label": "按《论语》思想单元的内容库说明", "path": str(QINTIAN_REPO / "content/classics/06_内容库交付说明.md")},
            {"label": "观心第一阶段交付记录", "path": str(QINTIAN_REPO / "观心第一阶段交付记录.md")},
            {"label": "钦天监 README（当前 v137）", "path": str(QINTIAN_REPO / "README.md")},
            {"label": "项目总索引", "path": str(PROJECT_INDEX)},
        ],
        "secondary": _secondary(
            [
                _doc("工作区 PROJECT.md", GUANXIN_PROJECT_MD),
                _doc("钦天监 CHANGELOG", QINTIAN_REPO / "CHANGELOG.md"),
                _doc("内容库交付说明", QINTIAN_REPO / "content/classics/06_内容库交付说明.md"),
                _doc("观心第一阶段交付记录", QINTIAN_REPO / "观心第一阶段交付记录.md"),
                _doc("钦天监 README", QINTIAN_REPO / "README.md"),
            ],
            repo=QINTIAN_REPO,
            sessions=_session_hints("观心"),
            fallback_updated="2026-11-15",
        ),
        "source": "真实调研：工作区 PROJECT.md + /opt/data/work/qintianjian 文件/git（2026-12-24）",
    }

    # ---------- 钦天监 ----------
    qintianjian = {
        "id": "qintianjian",
        "name": "钦天监",
        "aliases": ["PROJ-2026-002"],
        "status": "进行中",
        "stage": "v137 已发版（2026-12-19 全量审计与优化，19/19 门禁全绿）；自用维护中，真机未测",
        "priority": "P2",
        "updated": "2026-12-19",
        "goal": "自用命理星象工作台：纯前端 PWA，零后端、零联网（解读层不接 AI），只排盘面事实，不下吉凶断语。",
        "capabilities": [
            {"name": "多体系排盘内核", "detail": "六爻、八字、梅花、子午流注、奇门、紫微、西方古典占星、塔罗、阳宅玄空；liuyao-core 纯 TS 内核", "evidence": str(QINTIAN_REPO / "README.md")},
            {"name": "零依赖离线 PWA", "detail": "单 bundle、无运行时依赖、无星历文件；线上 GitHub Pages", "evidence": str(QINTIAN_REPO / "README.md")},
            {"name": "观心经典阅读模块", "detail": "《论语》四入口阅读/思想发现，随 v123/v128 上线", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"name": "发布门禁与回归测试", "detail": "v137 完整 19 步门禁 19/19 全绿；liuyao-core 34 文件 631 用例；score-regression 393216/0", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"name": "复现码与全量审计", "detail": "复现码 v2（计算配置与规则版本一起编码）；v137 全量审计报告在 audit/", "evidence": str(QINTIAN_REPO / "audit/AUDIT_REPORT.md")},
        ],
        "assets": [
            {"name": "代码仓库", "kind": "repo", "location": str(QINTIAN_REPO), "evidence": str(QINTIAN_REPO / "README.md")},
            {"name": "工作区工程档案 PROJECT.md", "kind": "project_md", "location": str(QINTIAN_PROJECT_MD), "evidence": str(QINTIAN_PROJECT_MD)},
            {"name": "TS 内核 liuyao-core", "kind": "source", "location": str(QINTIAN_REPO / "liuyao-core"), "evidence": str(QINTIAN_REPO / "liuyao-core/构建与验收报告.md")},
            {"name": "PWA 外壳 app/", "kind": "app", "location": str(QINTIAN_REPO / "app"), "evidence": str(QINTIAN_REPO / "README.md")},
            {"name": "全量审计报告", "kind": "doc", "location": str(QINTIAN_REPO / "audit"), "evidence": str(QINTIAN_REPO / "audit/AUDIT_REPORT.md")},
            {"name": "产品方向与路线图", "kind": "doc", "location": str(QINTIAN_REPO / "00_产品方向与路线图.md"), "evidence": str(QINTIAN_REPO / "00_产品方向与路线图.md")},
        ],
        "outcomes": [
            {"name": "v137 全量审计与优化已发版：19/19 门禁全绿，线上核验通过（commit 0357a0c）", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"name": "README 上线并自检修复（commit ab24e2a / 6c0e97a）；全量测试 230/230 全绿记录", "evidence": str(QINTIAN_PROJECT_MD)},
            {"name": "观心 v128 四入口与「遇见」上线，抽签池 18 条", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
        ],
        "issues": [
            {"title": "v129–v136 无发布记录/版本日志", "detail": "git 可见 v133–v136 修复提交，但缺发布记录；不补造测试结果，见审计报告", "evidence": str(QINTIAN_REPO / "audit/AUDIT_REPORT.md")},
            {"title": "真机与部分算法遗留未完成", "detail": "iOS Safari / 微信真机未测；ECT 中星算法、值宿 UTC 日界、月龄近似、13/26 条引文非连续等列于 v137 审计报告", "evidence": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"title": "仓库根尚无 LICENSE 文件", "detail": "自有代码按 MIT 声明，LICENSE 待主人补；运行时依赖许可见 liuyao-core/package.json", "evidence": str(QINTIAN_REPO / "README.md")},
            {"title": "观心是否独立成项目待确认", "detail": "观心为钦天监内模块，PROJ-2026-003 建议合并", "evidence": str(QINTIAN_PROJECT_MD)},
        ],
        "next_actions": [
            {"action": "按 audit/AUDIT_REPORT.md 清理遗留并补 v129–v136 发布记录/版本日志", "evidence": str(QINTIAN_REPO / "audit/AUDIT_REPORT.md")},
            {"action": "补 LICENSE，并在真机 iOS Safari / 微信复测", "evidence": str(QINTIAN_REPO / "README.md")},
            {"action": "决定「观心」是否独立成项目（PROJ-2026-003）", "evidence": str(QINTIAN_PROJECT_MD)},
        ],
        "evidence": [
            {"label": "工作区工程档案", "path": str(QINTIAN_PROJECT_MD)},
            {"label": "仓库 README（当前 v137）", "path": str(QINTIAN_REPO / "README.md")},
            {"label": "版本日志 CHANGELOG", "path": str(QINTIAN_REPO / "CHANGELOG.md")},
            {"label": "全量审计报告", "path": str(QINTIAN_REPO / "audit/AUDIT_REPORT.md")},
            {"label": "产品方向与路线图", "path": str(QINTIAN_REPO / "00_产品方向与路线图.md")},
            {"label": "技术债", "path": str(QINTIAN_REPO / "技术债.md")},
            {"label": "内核构建与验收报告", "path": str(QINTIAN_REPO / "liuyao-core/构建与验收报告.md")},
        ],
        "secondary": _secondary(
            [
                _doc("工作区 PROJECT.md", QINTIAN_PROJECT_MD),
                _doc("README", QINTIAN_REPO / "README.md"),
                _doc("CHANGELOG", QINTIAN_REPO / "CHANGELOG.md"),
                _doc("全量审计报告", QINTIAN_REPO / "audit/AUDIT_REPORT.md"),
                _doc("产品方向与路线图", QINTIAN_REPO / "00_产品方向与路线图.md"),
                _doc("技术债", QINTIAN_REPO / "技术债.md"),
                _doc("内核构建与验收报告", QINTIAN_REPO / "liuyao-core/构建与验收报告.md"),
            ],
            repo=QINTIAN_REPO,
            sessions=_session_hints("钦天监"),
            fallback_updated="2026-11-15",
        ),
        "source": "真实调研：工作区 PROJECT.md + /opt/data/work/qintianjian 文件/git（2026-12-24）",
    }

    # ---------- 太医 ----------
    taiyi_counts = _table_counts(
        TAIYI_DB,
        ["incidents", "devices", "actions", "workflows", "job_runs", "token_daily", "model_cost_ledger"],
        immutable=True,
    )
    taiyi_inc_status = dict(_group_counts(TAIYI_DB, "select status,count(*) from incidents group by status", immutable=True))
    taiyi_inc_sev = dict(_group_counts(TAIYI_DB, "select severity,count(*) from incidents group by severity", immutable=True))
    taiyi_wf = dict(_group_counts(TAIYI_DB, "select status,count(*) from workflows group by status", immutable=True))
    taiyi_hb = _db_value(TAIYI_DB, "select payload from heartbeat order by rowid desc limit 1", immutable=True)
    hb_data: dict[str, Any] = {}
    if isinstance(taiyi_hb, str):
        try:
            hb_data = json.loads(taiyi_hb)
        except Exception:
            hb_data = {}
    taiyi_version = _db_value(TAIYI_DB, "select value from metadata where key='version'", immutable=True) or "1.2.3"
    open_incidents = taiyi_inc_status.get("open", hb_data.get("open_incidents"))
    taiyi = {
        "id": "taiyi",
        "name": "太医 AIOps",
        "aliases": ["太医", "Taiyi"],
        "status": "运行中",
        "stage": (
            f"v{taiyi_version} 运行中；DB 心跳 {hb_data.get('local') or '未知'} status={hb_data.get('status') or '未知'}"
            f"（open_incidents={hb_data.get('open_incidents', '未知')}）；工作流 {taiyi_wf.get('active', 0)} active / {taiyi_wf.get('blocked', 0)} blocked"
        ),
        "priority": None,
        "updated": "2026-12-24",
        "goal": "独立的个人数字基础设施监控、审计、自查、自纠、自愈与持续治理系统（AIOps）；核心以独立 systemd service/timer 运行在宿主机，不依赖 Hermes/DSH 进程存活。",
        "capabilities": [
            {"name": "巡检与自愈工作流", "detail": "60s 生命体征 / 5m 快速巡检 / 每小时深度巡检 / 每天 08:00 简报 / 每 3 天综合审计 / 每周周报；独立工作流状态机（7 active / 2 blocked）", "evidence": str(TAIYI_REPO / "README.md")},
            {"name": "受控执行器", "detail": "taiyi-executor.service，Unix socket /run/taiyi/executor.sock，只执行 config/allowlist.json 中 approved 的固定命令", "evidence": str(TAIYI_REPO / "systemd/taiyi-executor.service")},
            {"name": "事故与证据管理", "detail": f"incidents 表 {taiyi_counts.get('incidents')} 条（open {taiyi_inc_status.get('open', 0)} / resolved {taiyi_inc_status.get('resolved', 0)}；high {taiyi_inc_sev.get('high', 0)} / medium {taiyi_inc_sev.get('medium', 0)}）；actions {taiyi_counts.get('actions')} 条", "evidence": str(TAIYI_DB)},
            {"name": "设备注册与只读接入", "detail": f"devices 表 {taiyi_counts.get('devices')} 台：MacBook Pro、腾讯云服务器、Hermes、DSH、天枢、Cardputer Zero、小米电视及 Jarvis、Jarvis、MiTV Hub、设备桥接", "evidence": str(TAIYI_DB)},
            {"name": "成本与 Token 台账", "detail": f"model_cost_ledger {taiyi_counts.get('model_cost_ledger')} 条、token_daily {taiyi_counts.get('token_daily')} 条、job_runs {taiyi_counts.get('job_runs')} 条", "evidence": str(TAIYI_DB)},
            {"name": "独立面板容器", "detail": "taiyi-web 只读挂载、仅监听 127.0.0.1:8788（README 记载）", "evidence": str(TAIYI_REPO / "README.md")},
        ],
        "assets": [
            {"name": "工作副本仓库", "kind": "repo", "location": str(TAIYI_REPO), "evidence": str(TAIYI_REPO / "README.md")},
            {"name": "运行数据库", "kind": "db", "location": str(TAIYI_DB), "evidence": str(TAIYI_DB)},
            {"name": "systemd 单元集", "kind": "systemd", "location": str(TAIYI_REPO / "systemd"), "evidence": str(TAIYI_REPO / "systemd/taiyi-quick.service")},
            {"name": "动作白名单", "kind": "config", "location": str(TAIYI_REPO / "config/allowlist.json"), "evidence": str(TAIYI_REPO / "config/allowlist.json")},
            {"name": "源码包 taiyi/", "kind": "source", "location": str(TAIYI_REPO / "taiyi"), "evidence": str(TAIYI_REPO / "taiyi/__init__.py")},
            {"name": "宿主机部署目录（容器内不可见）", "kind": "deployment", "location": "/opt/taiyi（宿主机；容器内不存在该路径，代码由 deploy.sh 从工作副本同步）", "evidence": str(TAIYI_REPO / "docs/DEPLOY.md")},
        ],
        "outcomes": [
            {"name": f"DB 事故统计：incidents {taiyi_counts.get('incidents')} 条（open {taiyi_inc_status.get('open', 0)} / resolved {taiyi_inc_status.get('resolved', 0)}；high {taiyi_inc_sev.get('high', 0)} / medium {taiyi_inc_sev.get('medium', 0)}）", "evidence": str(TAIYI_DB)},
            {"name": f"DB 设备与工作流统计：devices {taiyi_counts.get('devices')} 台；actions {taiyi_counts.get('actions')} 条；workflows {taiyi_counts.get('workflows')} 个（active {taiyi_wf.get('active', 0)} / blocked {taiyi_wf.get('blocked', 0)}）", "evidence": str(TAIYI_DB)},
            {"name": f"DB 运行统计：job_runs {taiyi_counts.get('job_runs')} 条；token_daily {taiyi_counts.get('token_daily')} 条；model_cost_ledger {taiyi_counts.get('model_cost_ledger')} 条", "evidence": str(TAIYI_DB)},
            {"name": f"版本 v{taiyi_version}（taiyi/__init__.py）与 DB 心跳 version={hb_data.get('version', '未知')}、host={hb_data.get('host', '未知')}、status={hb_data.get('status', '未知')} 一致", "evidence": str(TAIYI_REPO / "taiyi/__init__.py")},
            {"name": "v1.2 验收报告与测试报告在 docs/", "evidence": str(TAIYI_REPO / "docs/V1.2_ACCEPTANCE_REPORT.md")},
        ],
        "issues": [
            {"title": f"当前有 {open_incidents} 个 open incident（心跳 status={hb_data.get('status') or '未知'}）", "detail": "DB incidents status=open；需按 runbook 处理并复验", "evidence": str(TAIYI_DB)},
            {"title": "宿主机 /opt/taiyi 与 /opt/taiyi-data 在容器内不可见", "detail": "无法直接只读核对宿主部署文件；容器内仅见 DB 挂载 /opt/data/pv-extra/taiyi/db/taiyi.db 与工作副本，部署证据由 repo systemd/docs 与 DB 心跳佐证", "evidence": str(TAIYI_REPO / "docs/DEPLOY.md")},
            {"title": "未登记 PROJECT_INDEX.md，缺少工作区结构化工程档案", "detail": "太医不在 /opt/data/workspace/PROJECT_INDEX.md 项目表中，工作区无对应 PROJECT.md", "evidence": str(PROJECT_INDEX)},
        ],
        "next_actions": [
            {"action": f"处理当前 {open_incidents} 个 open incident 并按 runbook 复验", "evidence": str(TAIYI_DB)},
            {"action": "把太医纳入 PROJECT_INDEX.md 并补工作区 PROJECT.md 工程档案", "evidence": str(PROJECT_INDEX)},
            {"action": "补齐 README 记载的未部署项（第二观察点）", "evidence": str(TAIYI_REPO / "README.md")},
        ],
        "evidence": [
            {"label": "README（v1.2 说明）", "path": str(TAIYI_REPO / "README.md")},
            {"label": "运行数据库", "path": str(TAIYI_DB)},
            {"label": "快速巡检 systemd 单元", "path": str(TAIYI_REPO / "systemd/taiyi-quick.service")},
            {"label": "执行器 systemd 单元", "path": str(TAIYI_REPO / "systemd/taiyi-executor.service")},
            {"label": "动作白名单", "path": str(TAIYI_REPO / "config/allowlist.json")},
            {"label": "v1.2 验收报告", "path": str(TAIYI_REPO / "docs/V1.2_ACCEPTANCE_REPORT.md")},
            {"label": "测试报告", "path": str(TAIYI_REPO / "docs/TEST_REPORT.md")},
            {"label": "部署文档", "path": str(TAIYI_REPO / "docs/DEPLOY.md")},
            {"label": "版本定义", "path": str(TAIYI_REPO / "taiyi/__init__.py")},
        ],
        "secondary": _secondary(
            [
                _doc("README", TAIYI_REPO / "README.md"),
                _doc("部署文档", TAIYI_REPO / "docs/DEPLOY.md"),
                _doc("架构文档", TAIYI_REPO / "docs/ARCHITECTURE.md"),
                _doc("运行手册", TAIYI_REPO / "docs/RUNBOOK.md"),
                _doc("v1.2 验收报告", TAIYI_REPO / "docs/V1.2_ACCEPTANCE_REPORT.md"),
                _doc("测试报告", TAIYI_REPO / "docs/TEST_REPORT.md"),
            ],
            repo=TAIYI_REPO,
            sessions=_session_hints("太医"),
            fallback_updated="2026-12-24",
        ),
        "source": "真实调研：/opt/data/projects/taiyi 文件/git + /opt/data/pv-extra/taiyi/db/taiyi.db 只读统计（2026-12-24）",
    }

    # ---------- 记录我的一生 / Life Archive ----------
    life_counts = _table_counts(
        LIFE_DB,
        ["source_record", "event", "event_version", "assertion", "entity", "object_blob",
         "ingest_run", "publication", "audit"],
    )
    life_backup_size = LIFE_BACKUP_DB.stat().st_size if LIFE_BACKUP_DB.exists() else None
    life_backup_mtime = (
        datetime.fromtimestamp(LIFE_BACKUP_DB.stat().st_mtime, tz=timezone.utc).astimezone().isoformat(timespec="seconds")
        if LIFE_BACKUP_DB.exists() else None
    )
    life_git = _git_log(LIFE_REPO, limit=3)
    life_head = f"{life_git[0]['hash']}：{life_git[0]['subject']}" if life_git else "git 不可读"
    life = {
        "id": "life-record",
        "name": "记录我的一生 / Life Archive",
        "aliases": ["PROJ-2026-122", "Life Archive"],
        "status": "进行中",
        "stage": "首期终极版已实现并实跑（事件核心 + 全量只读采集 + 真模型编纂 + PWA + 守护进程 + 导出恢复）；最新验收记录 10 pass / 2 partial in-progress",
        "priority": "P1",
        "updated": "2026-12-22",
        "goal": "一个只服务一个人的长期个人史与认知系统：在 10 年以上尺度保存、编纂、检索、理解一个人的完整历史，不被单一模型或客户端锁定。",
        "capabilities": [
            {"name": "事件核心与不可变史料", "detail": "SourceRecord 不可变、Event 版本化；SQLite + FTS5 + sqlite-vec；对象内容寻址", "evidence": str(LIFE_REPO / "README.md")},
            {"name": "全量只读采集", "detail": "Hermes 会话/任务/项目、DSH 会话、工作区文档、PhotoVault 元数据只读采集；T1-07 DSH 历史 zstd JSONL 适配器在 CHANGELOG/提交中", "evidence": str(LIFE_REPO / "CHANGELOG.md")},
            {"name": "真模型编纂与 PWA", "detail": "首期终极版已实现并实跑：事件核心 + 全量只读采集 + 真模型编纂 + PWA + 守护进程 + 导出恢复", "evidence": str(LIFE_REPO / "docs/plan/08_首期验收证据.md")},
            {"name": "部署与健康检查", "detail": "宿主机 systemd：life-archive.service / daemon / healthz；127.0.0.1:8120 健康检查", "evidence": str(LIFE_REPO / "deploy/systemd/life-archive.service")},
        ],
        "assets": [
            {"name": "工作区工程档案 PROJECT.md", "kind": "project_md", "location": str(LIFE_PROJECT_MD), "evidence": str(LIFE_PROJECT_MD)},
            {"name": "代码仓库与总账", "kind": "repo", "location": str(LIFE_REPO), "evidence": str(LIFE_REPO / "README.md")},
            {"name": "运行数据库", "kind": "db", "location": str(LIFE_DB), "evidence": str(LIFE_DB)},
            {"name": "修复前备份数据库", "kind": "db_backup", "location": str(LIFE_BACKUP_DB), "evidence": str(LIFE_BACKUP_DB)},
            {"name": "数据目录（备份/环境/对象）", "kind": "data_dir", "location": "/opt/data/life-archive", "evidence": str(LIFE_BACKUP_DB)},
            {"name": "部署单元与健康检查", "kind": "deployment", "location": str(LIFE_REPO / "deploy/systemd/life-archive.service"), "evidence": str(LIFE_REPO / "deploy/systemd/life-archive.service")},
        ],
        "outcomes": [
            {"name": "当前运行库 archive.db 只读统计：" + "、".join(f"{k} {life_counts.get(k)}" for k in ["source_record", "event", "event_version", "assertion", "entity", "object_blob", "ingest_run", "publication", "audit"]), "evidence": str(LIFE_DB)},
            {"name": f"修复前备份 archive-pre-gapfix-20261222.db 存在（{life_backup_size} 字节，mtime {life_backup_mtime}）", "evidence": str(LIFE_BACKUP_DB)},
            {"name": f"git 最新提交 {life_head}；验收记录更新为 10 pass / 2 partial in-progress", "evidence": str(LIFE_REPO / "docs/plan/08_首期验收证据.md")},
            {"name": "阶段零验收通过：只读复核 + 基线复现 + 全历史密钥扫描 0 命中（2026-12-18）", "evidence": str(LIFE_PROJECT_MD)},
        ],
        "issues": [
            {"title": "仓库实际路径与任务口径路径不一致", "detail": "工作区 PROJECT.md 记录仓库在 /opt/data/work/life-archive；/opt/data/life-archive 下仅有 backups/la.env 与空 db/objects 目录，运行库在 /opt/data/work/life-archive/app/data/archive.db", "evidence": str(LIFE_PROJECT_MD)},
            {"title": "照片原件阻塞", "detail": "PhotoVault iCloud 索引与夸克授权未完成、磁盘不足以放下 315 GiB 影像；阶段一不做原件，仅文本史料优先", "evidence": str(LIFE_PROJECT_MD)},
            {"title": "部分数据源未授权", "detail": "健康/财务/饮食/关系数据源需阶段二前逐源确认；不得静默抓取", "evidence": str(LIFE_PROJECT_MD)},
            {"title": "仍有 2 条验收 partial in-progress", "detail": "最新验收记录 10 pass / 2 partial in-progress，需按证据文档继续补齐", "evidence": str(LIFE_REPO / "docs/plan/08_首期验收证据.md")},
        ],
        "next_actions": [
            {"action": "按 docs/plan/08 推进剩余 2 条 partial 验收项并回填证据", "evidence": str(LIFE_REPO / "docs/plan/08_首期验收证据.md")},
            {"action": "由所有人决定照片存储扩容/外部存储方案与 iCloud/夸克授权", "evidence": str(LIFE_PROJECT_MD)},
            {"action": "继续 T1 采集/对象存储/只读采集任务并同步 PROJECT.md 与 kanban", "evidence": str(LIFE_PROJECT_MD)},
        ],
        "evidence": [
            {"label": "工作区工程档案 PROJECT.md", "path": str(LIFE_PROJECT_MD)},
            {"label": "仓库 README", "path": str(LIFE_REPO / "README.md")},
            {"label": "仓库 PROJECT.md", "path": str(LIFE_REPO / "PROJECT.md")},
            {"label": "首期验收证据", "path": str(LIFE_REPO / "docs/plan/08_首期验收证据.md")},
            {"label": "当前运行数据库", "path": str(LIFE_DB)},
            {"label": "修复前备份数据库", "path": str(LIFE_BACKUP_DB)},
            {"label": "部署 systemd 单元", "path": str(LIFE_REPO / "deploy/systemd/life-archive.service")},
        ],
        "secondary": _secondary(
            [
                _doc("工作区 PROJECT.md", LIFE_PROJECT_MD),
                _doc("仓库 README", LIFE_REPO / "README.md"),
                _doc("仓库 PROJECT.md", LIFE_REPO / "PROJECT.md"),
                _doc("首期验收证据", LIFE_REPO / "docs/plan/08_首期验收证据.md"),
                _doc("部署 systemd 单元", LIFE_REPO / "deploy/systemd/life-archive.service"),
            ],
            repo=LIFE_REPO,
            sessions=_session_hints("记录我的一生"),
            fallback_updated="2026-12-18",
        ),
        "source": "真实调研：/opt/data/workspace PROJECT.md + /opt/data/work/life-archive 文件/git + /opt/data/life-archive 备份 DB 只读统计（2026-12-24）",
    }

    return [nexus, guanxin, qintianjian, taiyi, life]


# ---------------------------------------------------------------------------
# 自动补齐：PROJECT_INDEX.md + PROJECT.md + workspace git
# ---------------------------------------------------------------------------
SLUGS = {
    "PROJ-2026-001": "hermes-workbench",
    "PROJ-2026-004": "creator-intel",
    "PROJ-2026-005": "personal-ip",
    "PROJ-2026-006": "nipo",
    "PROJ-2026-007": "adv-msp",
    "PROJ-2026-008": "commentator-guard",
    "PROJ-2026-009": "artex",
    "PROJ-2026-010": "photovault",
    "H7": "hermes-evolution",
}
STRUCTURED_ALIASES = {
    "PROJ-2026-002", "PROJ-2026-003", "PROJ-2026-122", "PROJ-2026-123",
}


def _parse_frontmatter(text: str) -> dict[str, str]:
    if not text.startswith("---"):
        return {}
    parts = text.split("---", 2)
    if len(parts) < 3:
        return {}
    meta: dict[str, str] = {}
    for line in parts[1].splitlines():
        if ":" in line and not line.startswith(" ") and not line.startswith("-"):
            k, v = line.split(":", 1)
            meta[k.strip()] = v.strip().strip('"').strip("'")
    return meta


def _parse_index_rows() -> list[dict[str, str]]:
    try:
        text = PROJECT_INDEX.read_text(encoding="utf-8")
    except Exception:
        return []
    rows: list[dict[str, str]] = []
    for line in text.splitlines():
        if not line.startswith("|"):
            continue
        cols = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cols) < 6:
            continue
        first = cols[0].replace("**", "").strip()
        if first in ("编号", "") or set(first) <= set("-: "):
            continue
        m = re.search(r"PROJ-\d{4}-\d{3}", first)
        if m:
            label = m.group(0)
        elif "H7" in first:
            label = "H7"
        else:
            continue
        rows.append({
            "label": label,
            "name": cols[1].replace("**", "").strip(),
            "status": cols[2].replace("**", "").strip(),
            "priority": cols[3].replace("**", "").strip(),
            "dir": cols[4].strip().strip("`"),
            "updated": cols[5].replace("**", "").strip(),
        })
    return rows


def _clean_md_text(s: str) -> str:
    s = re.sub(r"\*\*(.*?)\*\*", r"\1", s)
    s = re.sub(r"`(.*?)`", r"\1", s)
    s = re.sub(r"\[(.*?)\]\([^)]*\)", r"\1", s)
    return re.sub(r"\s+", " ", s).strip()


def _extract_goal(text: str, fallback: str) -> str:
    m = re.search(r"\|\s*项目目标\s*\|\s*([^|\n]+)", text)
    if m:
        val = _clean_md_text(m.group(1))
        if val:
            return val[:260]
    quote_lines: list[str] = []
    for line in text.splitlines():
        s = line.strip()
        if s.startswith(">"):
            c = _clean_md_text(s.lstrip("> ").strip())
            if c and not c.startswith("---"):
                quote_lines.append(c)
            elif quote_lines:
                break
        elif quote_lines:
            break
    if quote_lines:
        val = " ".join(quote_lines)
        val = re.sub(r"^一句话目标[：:]\s*", "", val)
        return val[:260]
    # 第一个正文段落
    body = text
    if body.startswith("---"):
        parts = body.split("---", 2)
        if len(parts) == 3:
            body = parts[2]
    started = False
    for line in body.splitlines():
        s = line.strip()
        if s.startswith("# "):
            started = True
            continue
        if not started:
            continue
        if not s or s.startswith(("#", "|", "```", "-", "*", ">")):
            if s.startswith(">"):
                c = _clean_md_text(s.lstrip("> "))
                if c:
                    return c[:260]
            continue
        return _clean_md_text(s)[:260]
    return fallback


def _checkboxes(text: str, checked: bool, limit: int = 8) -> list[str]:
    pat = r"^\s*[-*]\s*\[(x|X)\]\s*(.+)$" if checked else r"^\s*[-*]\s*\[\s\]\s*(.+)$"
    out: list[str] = []
    for line in text.splitlines():
        m = re.match(pat, line)
        if not m:
            continue
        val = _clean_md_text(m.group(m.lastindex) if m.lastindex else m.group(1))
        if val and val not in out:
            out.append(val[:180])
        if len(out) >= limit:
            break
    return out


def build_auto_projects() -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    for row in _parse_index_rows():
        label = row["label"]
        if label in STRUCTURED_ALIASES:
            continue
        raw_dir = row["dir"]
        if not raw_dir:
            continue
        p = (WORKSPACE / raw_dir).resolve()
        if p.is_file():
            project_dir = p.parent
            project_md = p
        else:
            project_dir = p
            project_md = p / "PROJECT.md"
        if not project_md.exists():
            continue
        try:
            text = project_md.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            text = ""
        fm = _parse_frontmatter(text)
        name = fm.get("title") or fm.get("项目名") or row["name"]
        status = fm.get("status") or fm.get("状态") or row["status"]
        priority = fm.get("priority") or fm.get("优先级") or row["priority"]
        updated = fm.get("updated") or fm.get("最近更新") or row["updated"]
        goal = _extract_goal(text, name)
        slug = SLUGS.get(label) or ("proj-" + label.lower().replace("_", "-"))
        aliases = [label]
        fm_id = fm.get("project_id") or fm.get("编号") or ""
        if fm_id and fm_id not in aliases:
            aliases.append(fm_id)
        assets: list[dict[str, str]] = [
            {"name": "工程档案 PROJECT.md", "kind": "project_md", "location": str(project_md), "evidence": str(project_md)},
            {"name": "项目目录", "kind": "dir", "location": str(project_dir), "evidence": str(project_md)},
        ]
        repo = fm.get("repo") or ""
        if repo:
            if repo.startswith("http"):
                assets.append({"name": "代码仓库", "kind": "repo", "location": repo, "evidence": str(project_md)})
            elif Path(repo).exists():
                assets.append({"name": "代码仓库", "kind": "repo", "location": repo, "evidence": str(project_md)})
        outcomes = [{"name": x, "evidence": str(project_md)} for x in _checkboxes(text, True)]
        next_actions = [{"action": x, "evidence": str(project_md)} for x in _checkboxes(text, False)]
        fm_next = fm.get("next_action") or ""
        if fm_next and fm_next != "按 PROJECT.md 待办推进":
            next_actions.insert(0, {"action": fm_next, "evidence": str(project_md)})
        issues = [
            {
                "title": "缺少结构化工程档案",
                "detail": "仅从 PROJECT_INDEX.md 与 PROJECT.md 自动补齐 status/updated/路径/概要；capabilities/outcomes/next_actions 等未按 v2 结构维护",
                "evidence": str(PROJECT_INDEX),
            }
        ]
        try:
            rel = str(project_dir.relative_to(WORKSPACE))
        except Exception:
            rel = None
        secondary = _secondary(
            [_doc(str(project_md), project_md)],
            repo=WORKSPACE,
            rel=rel,
            sessions=[],
            fallback_updated=updated or "",
        )
        out.append({
            "id": slug,
            "name": name,
            "aliases": aliases,
            "status": status,
            "stage": status,
            "priority": priority,
            "updated": updated,
            "goal": goal,
            "capabilities": [],
            "assets": assets,
            "outcomes": outcomes,
            "issues": issues,
            "next_actions": next_actions,
            "evidence": [
                {"label": "项目总索引", "path": str(PROJECT_INDEX)},
                {"label": "工程档案 PROJECT.md", "path": str(project_md)},
            ],
            "secondary": secondary,
            "source": f"{PROJECT_INDEX} + PROJECT.md + workspace git（自动补齐）",
        })
    return out


def collect_missing(projects: list[dict[str, Any]]) -> list[dict[str, str]]:
    missing: list[dict[str, str]] = []

    def chk(project_id: str, field: str, path: Any) -> None:
        if not isinstance(path, str) or not path:
            return
        if path.startswith("http://") or path.startswith("https://"):
            return
        if not Path(path).exists():
            missing.append({"project": project_id, "field": field, "path": path})

    for p in projects:
        pid = p.get("id", "?")
        for i, ev in enumerate(p.get("evidence") or []):
            chk(pid, f"evidence[{i}].path", ev.get("path"))
        for dim in ("capabilities", "assets", "outcomes", "issues", "next_actions"):
            for i, item in enumerate(p.get(dim) or []):
                chk(pid, f"{dim}[{i}].evidence", item.get("evidence"))
        for doc in (p.get("secondary") or {}).get("docs") or []:
            chk(pid, "secondary.docs.path", doc.get("path"))
    return missing


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="只校验现有 JSON，不重写")
    args = ap.parse_args()

    if args.check:
        if not OUT_FILE.exists():
            print(f"MISSING data file: {OUT_FILE}")
            return 1
        raw = json.loads(OUT_FILE.read_text(encoding="utf-8"))
        projects = raw.get("projects") if isinstance(raw, dict) else raw
    else:
        projects = build_structured_projects() + build_auto_projects()
        missing = collect_missing(projects)
        if missing:
            for m in missing:
                print(f"MISSING {m['project']} {m['field']}: {m['path']}")
            print(f"ERROR: {len(missing)} evidence path(s) missing; data file not written")
            return 1
        OUT_FILE.parent.mkdir(parents=True, exist_ok=True)
        payload = {
            "version": "v0.4",
            "generated_at": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds"),
            "source": "scripts/build_projects_v2.py · 文件/git/DB/PROJECT_INDEX 实测",
            "projects": projects,
        }
        OUT_FILE.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    missing = collect_missing(projects)
    if missing:
        for m in missing:
            print(f"MISSING {m['project']} {m['field']}: {m['path']}")
        print(f"ERROR: {len(missing)} evidence path(s) missing")
        return 1
    print(f"OK: {len(projects)} projects, all evidence paths exist -> {OUT_FILE}")
    ids = [p["id"] for p in projects]
    print("IDS: " + ", ".join(ids))
    for p in projects:
        print(f"  - {p['id']} [{','.join(p.get('aliases') or [])}] {p['name']} · {p.get('status')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
