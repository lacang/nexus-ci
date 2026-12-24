"""v0.4 设备中心 + 太医运维/消息 离线单元测试。

运行（仓库根目录）：
  /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_device_ops_api.py

全程离线：SSH/本机命令全部 mock，太医 DB 用临时 SQLite；不访问真实上游，
不执行任何重启/停止/结案动作，只覆盖只读数据、need_confirm/拒绝路径与安全校验。
"""
from __future__ import annotations

import asyncio
import base64
import json
import os
import shlex
import sqlite3
import stat
import subprocess
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse
from fastapi.testclient import TestClient

PROTO = Path(__file__).resolve().parents[1]
if str(PROTO) not in sys.path:
    sys.path.insert(0, str(PROTO))

import device_ops_api as d  # noqa: E402


SERVER_OUT = """__HOST__
vm-0-16
__OS__
Ubuntu 24.04 LTS
__KERNEL__
6.8.0-test
__UPTIME__
12345.67
__CORES__
4
__LOAD__
0.50 0.40 0.30 1/100 12345
__STAT1__
cpu  100 0 100 800 0 0 0 0 0 0
__STAT2__
cpu  150 0 150 850 0 0 0 0 0 0
__MEM__
MemTotal:       8000000 kB
MemAvailable:   3000000 kB
__DF__
Filesystem 1B-blocks Used Available Use% Mounted on
/dev/vda2 1000 400 600 40% /
__STORAGE__
Filesystem 1B-blocks Used Available Use% Mounted on
/dev/vda2 1000 400 600 40% /
/dev/vdb 2000 500 1500 25% /opt/data
__NET__
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0
  eth0: 1000 10 0 0 0 0 0 0 2000 20 0 0 0 0 0 0
__DOCKERPS__
taiyi-web|img:1|Up 2 hours|running|127.0.0.1:8788->8080/tcp
hermes-gateway|hermes:1|Up 3 hours|running|127.0.0.1:9119->9119/tcp
__IMAGES__
repo/one|latest|100MB|abc123
__SERVICES__
nginx.service loaded active running A high performance web server
unrelated.service loaded inactive dead Something else
taiyi-web.service loaded active running Taiyi web
__CRON_ROOT__
*/5 * * * * /bin/bash /opt/guard.sh >/dev/null 2>&1
# comment line
__CRON_HERMES__
@reboot /usr/bin/python3 /opt/foo.py
__PS__
101 python3 /opt/taiyi/bin/taiyi executor
102 node dsh web --port 3080
103 python -m uvicorn server:app --port 3095
104 /bin/sh hermes gateway run
__CERT__
{"checked_at":"2026-12-24T01:00:00+0800","ok":true,"errors":"","certs":[{"host":"example"}]}
__BACKUPS__
BDIR|/opt/hermes-agent/data/backups
BITEM|1798000000|1234|/opt/hermes-agent/data/backups/a.tar.gz
BNODIR|/opt/data/backups
BNODIR|/opt/nexus-backups
BNODIR|/var/backups
__HTTP__
http://127.0.0.1:8788/ 200 0.010
https://127.0.0.1:18443/health 200 0.020
http://127.0.0.1:9119/v1/health 302 0.005
http://172.17.0.2:3080/ 401 0.300
__END__
"""

MAC_OUT = """__HOST__
MacBook-Pro
__OS__
15.8.4
__MODEL__
MacBookPro12,1
__BOOT__
{ sec = 1797990975, usec = 0 } Wed Dec 23 09:56:15 2026
__CORES__
4
__LOAD__
{ 1.20 1.10 1.00 }
__MEMSIZE__
8589934592
__VMSTAT__
Mach Virtual Memory Statistics: (page size of 4096 bytes)
Pages free: 1000.
Pages active: 100.
Pages inactive: 2000.
Pages speculative: 100.
__DF__
Filesystem 1024-blocks Used Available Capacity iused ifree %iused Mounted on
/dev/disk1s4s1 118153176 11125264 19841492 36% 1 2 0% /
__NET__
Name Mtu Network Address Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll
lo0 16384 <Link#1> 10 0 100 10 0 100 0
en0 1500 <Link#5> ac:bc 1885 0 17385051 1306 0 6204275 0
__DSHCLI__
0.3.0-rc.4
__DSHRUN__
22180
__BRIDGEHEALTH__
{"ok": true, "who": "mac"}
__BRIDGEPLIST__
/Users/xuanbo/Library/LaunchAgents/com.dsh.bridge.plist
__LAUNCH__
22134 -15 com.dsh.bridge
- 0 com.dsh.tunnel
__CODEXV__
codex-cli 0.179.0
__CODEXAUTH__
Logged in using ChatGPT
__PS__
22200 42.6 1.7 /Applications/DeepSeek Harness.app/Contents/MacOS/DeepSeek Harness
187 25.7 0.6 /System/Library/WindowServer
999 1.0 0.1 head
__ROOTS__
YES|/Users/xuanbo/Projects
NO|/Users/xuanbo/Documents/deepseek-harness-default-workspace
YES|/Users/xuanbo/WorkBuddy
__PROJECTS__
/Users/xuanbo/Projects/freefall|main|8fc22dd Freefall 0.3.0
__END__
"""


def _make_db(path: Path, incidents: list[dict], actions: list[dict] | None = None, workflows: list[dict] | None = None) -> None:
    if path.exists():
        path.unlink()
    con = sqlite3.connect(str(path))
    con.executescript(
        """
        create table incidents(
          id text, fingerprint text, rule_id text, title text, severity text, status text,
          root_cause text, runbook text, evidence_path text, action_id text,
          first_seen real, last_seen real, resolved_at real, resolution text,
          attempts integer, max_attempts integer, recurrence integer, last_error text,
          updated_at real, origin text, real_impact integer, classification_note text,
          incident_type text, actor_type text, operator_status text, evidence_sources text
        );
        create table actions(
          id integer primary key autoincrement, incident_id text, fingerprint text, ts real,
          action_id text, status text, detail text, verify_json text, rollback_status text
        );
        create table workflows(
          name text, status text, blocked_reason text, next_action text, meta text, updated_at real
        );
        """
    )
    for row in incidents:
        base = {
            "fingerprint": "rule:x", "rule_id": "x", "evidence_path": None, "action_id": None,
            "attempts": 0, "max_attempts": 1, "recurrence": 0, "last_error": None,
            "origin": "production", "real_impact": 1, "classification_note": None,
            "incident_type": "real_production", "actor_type": "system",
            "operator_status": None, "evidence_sources": None, "resolved_at": None,
            "resolution": None, "runbook": "runbook",
        }
        base.update(row)
        cols = list(base.keys())
        con.execute(
            f"insert into incidents({','.join(cols)}) values({','.join('?' for _ in cols)})",
            [base[c] for c in cols],
        )
    for row in actions or []:
        con.execute(
            "insert into actions(incident_id, ts, action_id, status, detail) values(?,?,?,?,?)",
            (row.get("incident_id"), row.get("ts", 1.0), row.get("action_id"), row.get("status"), row.get("detail", "")),
        )
    for row in workflows or []:
        con.execute(
            "insert into workflows(name, status, blocked_reason, next_action, updated_at) values(?,?,?,?,?)",
            (row.get("name"), row.get("status"), row.get("blocked_reason"), row.get("next_action"), row.get("updated_at", 1.0)),
        )
    con.commit()
    con.close()


class DeviceOpsTest(unittest.TestCase):
    def setUp(self):
        d.clear_caches()
        self.addCleanup(d.clear_caches)
        self.tmp = tempfile.TemporaryDirectory(prefix="nexus-deviceops-test-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.state = self.root / "state"
        self.state.mkdir()
        self.db_path = self.root / "taiyi.db"
        self.readme = self.root / "zero-readme.md"
        self.patches = [
            patch.object(d, "STATE_DIR", self.state),
            patch.object(d, "ACTIONS_FILE", self.state / "device_actions.json"),
            patch.object(d, "AUDIT_FILE", self.state / "audit.jsonl"),
            patch.object(d, "TAIYI_DB", self.db_path),
            patch.object(d, "ZERO_README", self.readme),
        ]
        for p in self.patches:
            p.start()
            self.addCleanup(p.stop)

        # 全局默认 mock：任何漏网的探测都不会碰真实 SSH/命令
        self.ssh_server = AsyncMock(return_value=(255, "", "offline-mock"))
        self.ssh_mac = AsyncMock(return_value=(255, "", "offline-mock"))
        self.run_cmd = AsyncMock(return_value=(1, "", "offline-mock"))
        for name, mock_obj in (("ssh_server", self.ssh_server), ("ssh_mac", self.ssh_mac), ("run_cmd", self.run_cmd)):
            p = patch.object(d, name, mock_obj)
            p.start()
            self.addCleanup(p.stop)

    def client(self, provider=None, auth=None) -> TestClient:
        app = FastAPI()
        app.include_router(d.build_router(auth_dependency=auth, notifications_provider=provider))
        return TestClient(app)

    # ------------------------------------------------------------------ 云服务器
    def test_server_panel_parse_and_cache(self):
        self.ssh_server.return_value = (0, SERVER_OUT, "")
        c = self.client()
        r = c.get("/api/devices/server/panel")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertTrue(data["online"])
        self.assertEqual(data["hostname"], "vm-0-16")
        self.assertEqual(data["os"], "Ubuntu 24.04 LTS")
        self.assertEqual(data["kernel"], "6.8.0-test")
        self.assertEqual(data["uptime_sec"], 12345)
        self.assertEqual(data["metrics"]["cpu"]["cores"], 4)
        self.assertAlmostEqual(data["metrics"]["cpu"]["usage_pct"], 66.7, places=1)
        self.assertEqual(data["metrics"]["cpu"]["load"], [0.5, 0.4, 0.3])
        self.assertEqual(data["metrics"]["memory"]["total"], 8000000 * 1024)
        self.assertEqual(data["metrics"]["memory"]["available"], 3000000 * 1024)
        self.assertEqual(data["metrics"]["disk"]["pct"], 40)
        self.assertEqual(data["metrics"]["network"]["rx_bytes"], 1000)
        self.assertEqual(data["metrics"]["network"]["tx_bytes"], 2000)
        self.assertEqual([i["name"] for i in data["metrics"]["network"]["interfaces"]], ["eth0"])
        self.assertEqual([x["name"] for x in data["containers"]], ["taiyi-web", "hermes-gateway"])
        self.assertEqual(data["images"][0]["repo"], "repo/one")
        svc_names = [s["name"] for s in data["services"]]
        self.assertIn("nginx.service", svc_names)
        self.assertIn("taiyi-web.service", svc_names)
        self.assertNotIn("unrelated.service", svc_names)
        self.assertEqual(
            data["cron"],
            [
                {"user": "root", "schedule": "*/5 * * * *", "command": "/bin/bash /opt/guard.sh >/dev/null 2>&1"},
                {"user": "hermes", "schedule": "@reboot", "command": "/usr/bin/python3 /opt/foo.py"},
            ],
        )
        agents = {a["name"]: a for a in data["agents"]}
        self.assertEqual(agents["hermes"]["status"], "running")
        self.assertEqual(agents["dsh"]["pid"], 102)
        self.assertEqual(agents["taiyi"]["pid"], 101)
        health = {h["name"]: h for h in data["api_health"]}
        self.assertTrue(health["taiyi-web"]["ok"])
        self.assertEqual(health["dsh-web"]["status"], 401)
        self.assertTrue(health["dsh-web"]["ok"])
        self.assertEqual(health["hermes-api"]["status"], 302)
        self.assertEqual(len(data["storage"]), 2)
        self.assertEqual(data["backups"][0]["path"], "/opt/hermes-agent/data/backups/a.tar.gz")
        self.assertEqual(data["backups"][0]["size"], 1234)
        self.assertEqual(data["actions_allowed"], ["taiyi-web"])
        self.assertTrue(data["certificates"]["ok"])
        self.assertEqual(data["certificates"]["count"], 1)
        self.assertIsInstance(data["fetched_at"], int)
        self.assertIn("SSH", data["source"])

        # 10-20s 缓存：第二次不再走 SSH
        self.assertEqual(self.ssh_server.await_count, 1)
        r2 = c.get("/api/devices/server/panel")
        self.assertEqual(r2.status_code, 200)
        self.assertEqual(self.ssh_server.await_count, 1)
        # 清缓存后重新探测
        d.clear_caches()
        c.get("/api/devices/server/panel")
        self.assertEqual(self.ssh_server.await_count, 2)

    def test_server_panel_failure_degrades(self):
        self.ssh_server.return_value = (255, "", "Connection timed out")
        c = self.client()
        r = c.get("/api/devices/server/panel")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertFalse(data["online"])
        self.assertIn("timed out", data["error"])
        self.assertEqual(data["containers"], [])
        self.assertIsNone(data["metrics"]["cpu"]["cores"])
        self.assertEqual(data["actions_allowed"], ["taiyi-web"])

        d.clear_caches()
        self.ssh_server.side_effect = RuntimeError("boom")
        r2 = c.get("/api/devices/server/panel")
        self.assertEqual(r2.status_code, 200)
        self.assertFalse(r2.json()["online"])
        self.assertIn("RuntimeError", r2.json()["error"])

    def test_container_logs(self):
        self.ssh_server.return_value = (0, "line1\nline2\n", "")
        c = self.client()
        r = c.get("/api/devices/server/containers/taiyi-web/logs?tail=50")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json(), {"name": "taiyi-web", "logs": "line1\nline2\n"})
        cmd = self.ssh_server.await_args.args[0]
        self.assertIn("docker logs --tail 50 taiyi-web", cmd)

        self.ssh_server.reset_mock()
        r = c.get("/api/devices/server/containers/bad name!/logs")
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["error"], "invalid_container_name")
        self.assertEqual(self.ssh_server.await_count, 0)

        self.ssh_server.return_value = (255, "", "Cannot connect")
        r = c.get("/api/devices/server/containers/taiyi-web/logs")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["logs"], "")
        self.assertIn("Cannot connect", r.json()["error"])
        self.assertIn("--tail 100", self.ssh_server.await_args.args[0])

    def test_server_action_need_confirm_whitelist_and_audit(self):
        c = self.client()
        r = c.post("/api/devices/server/action", json={"action": "container_restart", "target": "taiyi-web"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json(), {"ok": False, "need_confirm": True})
        self.assertEqual(self.ssh_server.await_count, 0)
        self.assertFalse(d.AUDIT_FILE.exists())

        r = c.post("/api/devices/server/action", json={"action": "container_stop", "target": "taiyi-web", "confirm": False})
        self.assertEqual(r.json(), {"ok": False, "need_confirm": True})
        self.assertEqual(self.ssh_server.await_count, 0)

        # 未在白名单的容器：拒绝 + 审计，不执行
        r = c.post("/api/devices/server/action", json={"action": "container_restart", "target": "hermes-gateway", "confirm": True})
        self.assertEqual(r.status_code, 403)
        self.assertEqual(r.json()["error"], "target_not_allowed")
        self.assertEqual(self.ssh_server.await_count, 0)
        self.assertTrue(d.AUDIT_FILE.exists())
        self.assertEqual(stat.S_IMODE(d.AUDIT_FILE.stat().st_mode), 0o600)
        recs = [json.loads(x) for x in d.AUDIT_FILE.read_text(encoding="utf-8").splitlines() if x.strip()]
        self.assertEqual(recs[-1]["actor"], "nexus")
        self.assertEqual(recs[-1]["action"], "container_restart")
        self.assertEqual(recs[-1]["target"], "hermes-gateway")
        self.assertTrue(recs[-1]["result"].startswith("rejected"))
        self.assertIsInstance(recs[-1]["ts"], int)

        # 非法动作/容器名
        r = c.post("/api/devices/server/action", json={"action": "exec", "target": "taiyi-web", "confirm": True})
        self.assertEqual(r.status_code, 400)
        r = c.post("/api/devices/server/action", json={"action": "container_restart", "target": "taiyi-web; rm -rf /", "confirm": True})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(self.ssh_server.await_count, 0)

        # 白名单文件可配置
        d.ACTIONS_FILE.write_text(json.dumps({"server": ["allowed-one"], "mac": ["bridge_restart"]}), encoding="utf-8")
        self.assertEqual(d._server_actions_allowed(), ["allowed-one"])
        r = c.post("/api/devices/server/action", json={"action": "container_restart", "target": "taiyi-web", "confirm": True})
        self.assertEqual(r.status_code, 403)
        self.assertEqual(self.ssh_server.await_count, 0)

    def test_audit_helper_0600(self):
        d._audit_action("unit_action", "unit_target", "ok")
        self.assertTrue(d.AUDIT_FILE.exists())
        self.assertEqual(stat.S_IMODE(d.AUDIT_FILE.stat().st_mode), 0o600)
        rec = json.loads(d.AUDIT_FILE.read_text(encoding="utf-8").strip())
        self.assertEqual(set(rec.keys()), {"ts", "actor", "action", "target", "result"})
        self.assertEqual(rec["actor"], "nexus")

    # ------------------------------------------------------------------ 太医 incidents / attention / resolve
    def test_incidents_mapping_need_user_and_degradation(self):
        _make_db(
            self.db_path,
            incidents=[
                {
                    "id": "INC-OPEN-1", "title": "小米电视离线", "severity": "high", "status": "open",
                    "root_cause": "设备 last_seen 过期", "runbook": "先恢复在线再取证",
                    "operator_status": "unknown", "incident_type": "real_production",
                    "fingerprint": "rule:tv_offline:device:xiaomi_tv",
                    "first_seen": 100.0, "last_seen": 200.0, "updated_at": 210.0,
                },
                {
                    "id": "INC-OPEN-AUTO", "title": "服务挂了", "severity": "medium", "status": "open",
                    "root_cause": "进程退出", "runbook": "自动重启",
                    "operator_status": None, "incident_type": "real_production",
                    "action_id": "restart_x", "attempts": 0, "max_attempts": 3,
                    "last_seen": 300.0, "updated_at": 310.0,
                },
                {
                    "id": "INC-OPEN-MAX", "title": "重试耗尽", "severity": "high", "status": "open",
                    "root_cause": "反复失败", "runbook": "人工处理",
                    "operator_status": None, "incident_type": "real_production",
                    "action_id": "restart_x", "attempts": 2, "max_attempts": 2,
                    "last_seen": 320.0, "updated_at": 330.0,
                },
                {
                    "id": "INC-RES-1", "title": "已恢复", "severity": "low", "status": "resolved",
                    "root_cause": "瞬时网络", "runbook": "无",
                    "resolution": "检查恢复正常，自动结案", "resolved_at": 500.0,
                    "operator_status": "unknown", "last_seen": 400.0, "updated_at": 500.0,
                },
            ],
            actions=[
                {"incident_id": "INC-OPEN-AUTO", "ts": 301.0, "action_id": "restart_x", "status": "success", "detail": ""},
                {"incident_id": "INC-OPEN-MAX", "ts": 321.0, "action_id": "restart_x", "status": "failed", "detail": "verify_failed"},
            ],
            workflows=[
                {"name": "wf_blocked", "status": "blocked", "blocked_reason": "等待授权", "next_action": "等用户确认", "updated_at": 600.0},
                {"name": "wf_active", "status": "active", "blocked_reason": None, "next_action": "继续", "updated_at": 610.0},
            ],
        )
        c = self.client()
        r = c.get("/api/ops/incidents")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertFalse(data["quiet"])
        self.assertIn("太医", data["source"])
        self.assertIsInstance(data["fetched_at"], int)
        by_id = {i["id"]: i for i in data["incidents"]}

        inc = by_id["INC-OPEN-1"]
        self.assertEqual(inc["what_happened"], "小米电视离线")
        self.assertEqual(inc["title"], "小米电视离线")
        self.assertEqual(inc["impact"], "设备 last_seen 过期")
        self.assertFalse(inc["resolved"])
        self.assertIsNone(inc["resolved_at"])
        self.assertIsNone(inc["resolution"])
        self.assertEqual(inc["actions"], [])
        self.assertTrue(inc["need_user"])
        self.assertIn("operator_status=unknown", inc["need_user_reason"])
        self.assertIn("无自动修复动作", inc["need_user_reason"])
        self.assertEqual(inc["how_to_handle"], "先恢复在线再取证")
        self.assertEqual(inc["target"], {"type": "incident", "id": "INC-OPEN-1"})
        self.assertEqual(inc["related"], {"device": "xiaomi_tv"})
        self.assertEqual(inc["timestamps"], {"first_seen": 100.0, "last_seen": 200.0, "updated_at": 210.0})
        self.assertEqual(inc["source"], "taiyi")

        auto = by_id["INC-OPEN-AUTO"]
        self.assertFalse(auto["need_user"])
        self.assertIn("自动处理中", auto["need_user_reason"])
        self.assertEqual(len(auto["actions"]), 1)
        self.assertEqual(auto["actions"][0]["action_id"], "restart_x")
        self.assertEqual(auto["actions"][0]["status"], "success")
        self.assertEqual(set(auto["actions"][0].keys()), {"ts", "action_id", "status", "detail"})

        mx = by_id["INC-OPEN-MAX"]
        self.assertTrue(mx["need_user"])
        self.assertIn("上限", mx["need_user_reason"])

        res = by_id["INC-RES-1"]
        self.assertTrue(res["resolved"])
        self.assertEqual(res["resolved_at"], 500.0)
        self.assertEqual(res["resolution"], "检查恢复正常，自动结案")
        self.assertFalse(res["need_user"])

        self.assertEqual([w["name"] for w in data["workflows"]], ["wf_active", "wf_blocked"])
        self.assertEqual(data["workflows"][1]["blocked_reason"], "等待授权")

        # 空库：quiet=true
        d.clear_caches()
        _make_db(self.db_path, incidents=[])
        r = self.client().get("/api/ops/incidents")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["incidents"], [])
        self.assertEqual(r.json()["workflows"], [])
        self.assertTrue(r.json()["quiet"])
        self.assertNotIn("error", r.json())

        # 缺失/损坏库：降级不 500
        d.clear_caches()
        self.db_path.unlink()
        r = self.client().get("/api/ops/incidents")
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.json()["quiet"])
        self.assertIn("error", r.json())
        d.clear_caches()
        self.db_path.write_text("not a sqlite database", encoding="utf-8")
        r = self.client().get("/api/ops/incidents")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["incidents"], [])
        self.assertIn("error", r.json())

    def test_resolve_reject_paths_never_execute(self):
        _make_db(
            self.db_path,
            incidents=[
                {"id": "INC-OPEN-1", "title": "A", "severity": "high", "status": "open"},
                {"id": "INC-RES-1", "title": "B", "severity": "low", "status": "resolved",
                 "resolution": "done", "resolved_at": 10.0},
            ],
        )
        c = self.client()
        # 未确认 -> 400
        r = c.post("/api/ops/incidents/INC-OPEN-1/resolve", json={"note": "处理说明"})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json(), {"ok": False, "need_confirm": True})
        self.assertEqual(self.ssh_server.await_count, 0)

        # 缺 note -> 400
        r = c.post("/api/ops/incidents/INC-OPEN-1/resolve", json={"confirm": True, "note": "  "})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["error"], "note_required")
        self.assertEqual(self.ssh_server.await_count, 0)

        # 不存在 -> 404
        r = c.post("/api/ops/incidents/INC-NOT-EXIST/resolve", json={"confirm": True, "note": "x"})
        self.assertEqual(r.status_code, 404)
        self.assertEqual(r.json()["error"], "incident_not_found")
        self.assertEqual(self.ssh_server.await_count, 0)

        # 已解决 -> 409
        r = c.post("/api/ops/incidents/INC-RES-1/resolve", json={"confirm": True, "note": "x"})
        self.assertEqual(r.status_code, 409)
        self.assertEqual(r.json()["error"], "incident_already_resolved")
        self.assertEqual(self.ssh_server.await_count, 0)

        # 非法 id -> 400
        r = c.post("/api/ops/incidents/bad%20id!/resolve", json={"confirm": True, "note": "x"})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(self.ssh_server.await_count, 0)

        # DB 缺失 -> 503（仍不执行）
        d.clear_caches()
        self.db_path.unlink()
        r = c.post("/api/ops/incidents/INC-OPEN-1/resolve", json={"confirm": True, "note": "x"})
        self.assertEqual(r.status_code, 503)
        self.assertEqual(self.ssh_server.await_count, 0)
        self.assertFalse(d.AUDIT_FILE.exists())

        # 命令转义（不执行）
        note = "a; rm -rf / 'quoted' $(id)"
        cmd = d._build_resolve_command("INC-OPEN-1", note)
        self.assertIn("incident resolve " + shlex.quote("INC-OPEN-1"), cmd)
        self.assertIn("--note " + shlex.quote(note), cmd)

    def test_attention_merges_taiyi_and_notifications_provider(self):
        _make_db(
            self.db_path,
            incidents=[{
                "id": "INC-OPEN-1", "title": "电视离线", "severity": "high", "status": "open",
                "root_cause": "设备离线", "runbook": "恢复后取证", "operator_status": "unknown",
                "last_seen": 200.0, "updated_at": 210.0,
            }],
            workflows=[{
                "name": "maintenance_window", "status": "blocked",
                "blocked_reason": "等待维护窗口授权", "next_action": "等待用户确认", "updated_at": 300.0,
            }],
        )

        async def provider():
            return {
                "items": [
                    {"id": "n1", "agent": "dsh", "kind": "alert", "title": "DSH 离线",
                     "detail": "不可达", "time": 1700000000000, "unread": True},
                    {"id": "n2", "agent": "dsh", "kind": "info", "title": "恢复",
                     "detail": "ok", "time": 1700000001000, "unread": False},
                    {"id": "n3", "agent": "hermes", "kind": "info", "title": "未读消息",
                     "detail": "hi", "time": 1700000002000, "unread": True,
                     "target": {"type": "task", "id": "t1"}},
                    {"id": "n4", "agent": "unknown-agent", "kind": "message", "title": "普通消息",
                     "detail": "d", "time": 1700000003000, "unread": True},
                    "not-a-dict",
                ]
            }

        c = self.client(provider=provider)
        r = c.get("/api/attention")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertEqual(data["count"], len(data["items"]))
        self.assertFalse(data["quiet"])
        ids = [i["id"] for i in data["items"]]
        self.assertIn("INC-OPEN-1", ids)
        self.assertIn("taiyi-workflow-maintenance_window", ids)
        self.assertIn("n1", ids)
        self.assertNotIn("n2", ids)  # 已读 info 不进入 attention
        self.assertIn("n3", ids)
        self.assertIn("n4", ids)

        inc = next(i for i in data["items"] if i["id"] == "INC-OPEN-1")
        self.assertEqual(inc["source"], "taiyi")
        self.assertEqual(inc["kind"], "incident")
        self.assertEqual(inc["title"], "电视离线")
        self.assertEqual(inc["what"], "电视离线")
        self.assertEqual(inc["impact"], "设备离线")
        self.assertFalse(inc["resolved"])
        self.assertEqual(inc["taiyi_actions"], [])
        self.assertTrue(inc["need_user"])
        self.assertEqual(inc["how_to_handle"], "恢复后取证")
        self.assertEqual(inc["target"], {"type": "incident", "id": "INC-OPEN-1"})
        self.assertEqual(inc["ts"], 200000)
        for key in ("id", "source", "kind", "severity", "title", "what", "impact", "resolved",
                    "taiyi_actions", "need_user", "how_to_handle", "target", "ts"):
            self.assertIn(key, inc)

        wf = next(i for i in data["items"] if i["id"] == "taiyi-workflow-maintenance_window")
        self.assertEqual(wf["source"], "taiyi")
        self.assertEqual(wf["kind"], "task")
        self.assertTrue(wf["need_user"])
        self.assertEqual(wf["target"], {"type": "workflow", "id": "maintenance_window"})

        n1 = next(i for i in data["items"] if i["id"] == "n1")
        self.assertEqual(n1["source"], "dsh")
        self.assertEqual(n1["kind"], "alert")
        self.assertTrue(n1["need_user"])
        self.assertEqual(n1["target"], {"type": "alert", "id": "n1"})
        n3 = next(i for i in data["items"] if i["id"] == "n3")
        self.assertEqual(n3["target"], {"type": "task", "id": "t1"})
        n4 = next(i for i in data["items"] if i["id"] == "n4")
        self.assertEqual(n4["source"], "nexus")

        # 排序：need_user 优先
        flags = [i["need_user"] for i in data["items"]]
        self.assertEqual(flags, sorted(flags, reverse=True))

        # provider 抛异常：仍返回太医项，不 500
        async def broken():
            raise RuntimeError("provider down")

        d.clear_caches()
        r = self.client(provider=broken).get("/api/attention")
        self.assertEqual(r.status_code, 200)
        self.assertGreaterEqual(r.json()["count"], 2)

        # 空事项 -> quiet=true（无 open 事故、无 blocked 工作流、provider 空）
        d.clear_caches()
        _make_db(self.db_path, incidents=[], workflows=[])

        async def empty_provider():
            return {"items": []}

        r = self.client(provider=empty_provider).get("/api/attention")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["items"], [])
        self.assertEqual(r.json()["count"], 0)
        self.assertTrue(r.json()["quiet"])

    # ------------------------------------------------------------------ 其他设备
    def test_device_panels_zero_mitv_c152_p4x(self):
        self.readme.write_text("# 天枢 0.4.8 · Cardputer Zero\n", encoding="utf-8")
        now = int(__import__("time").time())
        ts_json = json.dumps({"Peer": {"k": {"HostName": "cardputer-zero", "DNSName": "cardputer-zero.tail",
                                              "Online": True, "TailscaleIPs": ["100.1.2.3"], "OS": "linux"}}})

        async def zero_ssh(cmd, timeout=6.5):
            if "tailscale" in cmd:
                return 0, ts_json, ""
            return 0, str(now), ""

        self.ssh_server.side_effect = zero_ssh
        c = self.client()
        r = c.get("/api/devices/zero/panel")
        self.assertEqual(r.status_code, 200)
        dev = r.json()["device"]
        self.assertEqual(dev["id"], "zero")
        self.assertTrue(dev["online"])
        self.assertEqual(dev["status"], "online")
        self.assertIn("0.4.8", dev["summary"])
        caps = {x["name"]: x for x in dev["capabilities"]}
        self.assertTrue(caps["tailscale"]["available"])
        self.assertTrue(caps["cloud_bridge_heartbeat"]["available"])
        self.assertFalse(caps["voice_call"]["available"])
        self.assertIn("reason", caps["voice_call"])
        self.assertIn("source", dev)
        self.assertIsInstance(dev["fetched_at"], int)

        # 离线降级
        d.clear_caches()
        self.ssh_server.side_effect = None
        self.ssh_server.return_value = (255, "", "ssh timeout")
        dev = self.client().get("/api/devices/zero/panel").json()["device"]
        self.assertFalse(dev["online"])
        self.assertEqual(dev["status"], "offline")
        self.assertTrue(all(not x["available"] for x in dev["capabilities"]))

        # MiTV 在线 / 超时离线
        d.clear_caches()
        self.run_cmd.return_value = (0, json.dumps({"ok": True, "action": "status", "result": {"volume": 10}}) + "\n", "")
        dev = self.client().get("/api/devices/mitv/panel").json()["device"]
        self.assertTrue(dev["online"])
        self.assertTrue(all(x["available"] for x in dev["capabilities"]))
        d.clear_caches()
        self.run_cmd.return_value = (124, "", "timeout")
        dev = self.client().get("/api/devices/mitv/panel").json()["device"]
        self.assertFalse(dev["online"])
        self.assertIn("超时", dev["summary"])
        self.assertTrue(all((not x["available"]) and x.get("reason") for x in dev["capabilities"]))

        # C152 在线/故障/离线
        d.clear_caches()
        self.ssh_server.return_value = (0, "active\n---\n200", "")
        dev = self.client().get("/api/devices/c152/panel").json()["device"]
        self.assertTrue(dev["online"])
        caps = {x["name"]: x for x in dev["capabilities"]}
        self.assertTrue(caps["bridge_service"]["available"])
        self.assertTrue(caps["internal_health"]["available"])
        self.assertFalse(caps["device_link"]["available"])
        self.assertTrue(caps["device_link"].get("reason"))
        d.clear_caches()
        self.ssh_server.return_value = (0, "active\n---\n000", "")
        dev = self.client().get("/api/devices/c152/panel").json()["device"]
        self.assertFalse(dev["online"])
        self.assertEqual(dev["status"], "fault")
        d.clear_caches()
        self.ssh_server.return_value = (0, "inactive\n---\n000", "")
        dev = self.client().get("/api/devices/c152/panel").json()["device"]
        self.assertEqual(dev["status"], "offline")

        # P4X：未部署，不伪造在线，能力全部给原因
        dev = self.client().get("/api/devices/p4x/panel").json()["device"]
        self.assertFalse(dev["online"])
        self.assertEqual(dev["status"], "unavailable")
        self.assertTrue(dev["capabilities"])
        self.assertTrue(all((not x["available"]) and x.get("reason") for x in dev["capabilities"]))
        self.assertIn("06_Operations", dev["source"] + json.dumps(dev["detail"], ensure_ascii=False))

        # 未知设备 404
        r = self.client().get("/api/devices/unknown/panel")
        self.assertEqual(r.status_code, 404)

    # ------------------------------------------------------------------ Mac
    def test_mac_panel_parse_and_failure(self):
        self.ssh_mac.return_value = (0, MAC_OUT, "")
        c = self.client()
        r = c.get("/api/devices/mac/panel")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertTrue(data["online"])
        self.assertEqual(data["hostname"], "MacBook-Pro")
        self.assertEqual(data["os"], "macOS 15.8.4")
        self.assertEqual(data["model"], "MacBookPro12,1")
        self.assertIsInstance(data["uptime_sec"], int)
        self.assertEqual(data["metrics"]["cpu_load"], [1.2, 1.1, 1.0])
        self.assertEqual(data["metrics"]["memory"]["total"], 8589934592)
        self.assertEqual(data["metrics"]["memory"]["available"], 3100 * 4096)
        self.assertEqual(data["metrics"]["disk"]["total"], 118153176 * 1024)
        self.assertEqual(data["metrics"]["disk"]["pct"], 36)
        self.assertEqual(data["metrics"]["network"]["rx_bytes"], 17385051)
        self.assertEqual(data["metrics"]["network"]["tx_bytes"], 6204275)
        self.assertEqual([i["name"] for i in data["metrics"]["network"]["interfaces"]], ["en0"])
        self.assertEqual(data["projects"][0]["name"], "freefall")
        self.assertEqual(data["projects"][0]["branch"], "main")
        self.assertIn("8fc22dd", data["projects"][0]["last_commit"])
        self.assertTrue(data["dsh"]["running"])
        self.assertEqual(data["dsh"]["version"], "0.3.0-rc.4")
        self.assertTrue(data["dsh"]["bridge_ok"])
        self.assertEqual(data["codex"]["version"], "codex-cli 0.179.0")
        self.assertEqual(data["codex"]["auth"], "logged_in:ChatGPT")
        names = [p["name"] for p in data["processes"]]
        self.assertIn("DeepSeek Harness", names)
        self.assertNotIn("head", names)
        self.assertEqual(data["processes"][0]["pid"], 22200)
        services = {s["label"]: s["status"] for s in data["services"]}
        self.assertIn("com.dsh.bridge", services)
        self.assertIn("running", services["com.dsh.bridge"])
        self.assertIn("com.dsh.tunnel", services)
        self.assertEqual(data["files_roots"], ["/Users/xuanbo/Projects", "/Users/xuanbo/WorkBuddy"])
        caps = {x["name"]: x for x in data["capabilities"]}
        self.assertTrue(caps["system_metrics"]["available"])
        self.assertTrue(caps["files"]["available"])
        self.assertFalse(caps["files:deepseek-harness-workspace"]["available"])
        self.assertIn("reason", caps["files:deepseek-harness-workspace"])
        self.assertTrue(caps["dsh"]["available"])
        self.assertTrue(caps["dsh_bridge"]["available"])
        self.assertTrue(caps["codex"]["available"])
        self.assertTrue(caps["bridge_restart"]["available"])
        self.assertEqual(data["actions_allowed"], ["bridge_restart"])

        d.clear_caches()
        self.ssh_mac.return_value = (255, "", "Connection refused")
        data = self.client().get("/api/devices/mac/panel").json()
        self.assertFalse(data["online"])
        self.assertIn("Connection refused", data["error"])
        self.assertEqual(data["projects"], [])
        self.assertEqual(data["actions_allowed"], ["bridge_restart"])

    def test_mac_action_and_file_endpoint_validation(self):
        c = self.client()
        r = c.post("/api/devices/mac/action", json={"action": "bridge_restart"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json(), {"ok": False, "need_confirm": True})
        self.assertEqual(self.ssh_mac.await_count, 0)
        self.assertFalse(d.AUDIT_FILE.exists())

        r = c.post("/api/devices/mac/action", json={"action": "shutdown", "confirm": True})
        self.assertEqual(r.status_code, 403)
        self.assertEqual(self.ssh_mac.await_count, 0)

        # Mac 不可达：503 不 500
        self.ssh_mac.return_value = (255, "", "ssh: connect timed out")
        r = c.get("/api/devices/mac/directories")
        self.assertEqual(r.status_code, 503)
        self.assertEqual(r.json()["error"], "mac_unreachable")

        r = c.get("/api/devices/mac/files")
        self.assertEqual(r.status_code, 400)
        r = c.get("/api/devices/mac/files/download")
        self.assertEqual(r.status_code, 400)
        self.ssh_mac.reset_mock()

        # 上传参数校验
        r = c.post("/api/devices/mac/files/upload", json={"name": "../evil.txt", "content_base64": "aGk="})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["error"], "invalid_name")
        r = c.post("/api/devices/mac/files/upload", json={"name": ".hidden", "content_base64": "aGk="})
        self.assertEqual(r.status_code, 400)
        r = c.post("/api/devices/mac/files/upload", json={"name": "a.txt", "content_base64": "@@@"})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["error"], "invalid_base64")
        self.assertEqual(self.ssh_mac.await_count, 0)

    def test_mac_file_error_mapping_and_success_io(self):
        c = self.client()

        async def fake_op(op, payload):
            if op == "list":
                return {"ok": False, "error": "hidden_not_allowed", "detail": "隐藏"}
            if op == "read":
                if payload.get("path") == "missing":
                    return {"ok": False, "error": "not_found", "detail": "不存在"}
                if payload.get("path") == "binary":
                    return {"ok": False, "error": "binary_or_too_large"}
                if payload.get("path") == "outside":
                    return {"ok": False, "error": "outside_roots", "detail": "越界"}
                return {"ok": True, "path": "/Users/xuanbo/Projects/a.txt", "name": "a.txt",
                        "size": 2, "mime": "text/plain", "content": "hi", "truncated": False}
            if op == "download":
                return {"ok": True, "path": "/Users/xuanbo/Projects/a.bin", "name": "a.bin",
                        "size": 5, "mime": "application/octet-stream",
                        "content_base64": base64.b64encode(b"hello").decode()}
            if op == "upload":
                return {"ok": True, "path": "/Users/xuanbo/Downloads/nexus-inbox/a.txt", "size": 2}
            return {"ok": False, "error": "unknown_op"}

        with patch.object(d, "_run_mac_file_op", AsyncMock(side_effect=fake_op)):
            self.assertEqual(c.get("/api/devices/mac/directories").status_code, 403)
            r = c.get("/api/devices/mac/files", params={"path": "missing"})
            self.assertEqual(r.status_code, 404)
            r = c.get("/api/devices/mac/files", params={"path": "binary"})
            self.assertEqual(r.status_code, 400)
            self.assertEqual(r.json(), {"error": "binary_or_too_large"})
            r = c.get("/api/devices/mac/files", params={"path": "outside"})
            self.assertEqual(r.status_code, 403)
            r = c.get("/api/devices/mac/files", params={"path": "ok"})
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["content"], "hi")
            self.assertEqual(r.json()["encoding"], "utf-8")
            r = c.get("/api/devices/mac/files/download", params={"path": "ok"})
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.content, b"hello")
            self.assertIn("application/octet-stream", r.headers.get("content-type", ""))
            self.assertIn("a.bin", r.headers.get("content-disposition", ""))
            r = c.post("/api/devices/mac/files/upload", json={"name": "a.txt", "content_base64": base64.b64encode(b"hi").decode()})
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["ok"], True)
            self.assertEqual(r.json()["size"], 2)

    def test_mac_file_helper_path_security_local(self):
        """在本机用 HOME 指向临时目录直接测试远端 Python 文件助手的路径安全规则。"""
        home = self.root / "home"
        (home / "Projects" / "proj").mkdir(parents=True)
        (home / "Projects" / "proj" / "hello.txt").write_text("hi", encoding="utf-8")
        (home / "Projects" / "proj" / ".secret").write_text("s", encoding="utf-8")
        (home / "Projects" / "proj" / "bin.dat").write_bytes(b"\x00\x01\x02")
        (home / "Projects" / "proj" / "big.txt").write_bytes(b"a" * 1_000_001)
        (home / ".ssh").mkdir()
        (home / ".ssh" / "config").write_text("Host x", encoding="utf-8")
        (home / "outside.txt").write_text("outside", encoding="utf-8")
        outside_dir = home / "outside_dir"
        outside_dir.mkdir()
        os.symlink(home / "outside.txt", home / "Projects" / "proj" / "escape.txt")
        os.symlink(outside_dir, home / "Projects" / "proj" / "linkdir")
        os.symlink(home / "Projects" / "proj", home / "Projects" / "linkproj")

        def call(op: str, **payload):
            b64 = base64.b64encode(json.dumps({"op": op, **payload}).encode("utf-8")).decode("ascii")
            env = os.environ.copy()
            env["HOME"] = str(home)
            p = subprocess.run([sys.executable, "-c", d._MAC_FILE_HELPER, b64],
                               capture_output=True, text=True, env=env, timeout=10)
            self.assertEqual(p.returncode, 0, p.stderr)
            return json.loads(p.stdout)

        # 列举：跳过隐藏文件、符号链接（含逃逸目录）
        res = call("list")
        self.assertTrue(res["ok"])
        self.assertEqual(res["path"], str(home / "Projects"))
        self.assertEqual([x["name"] for x in res["dirs"]], ["proj"])
        self.assertEqual(res["files"], [])
        res = call("list", path=str(home / "Projects" / "proj"))
        self.assertTrue(res["ok"])
        self.assertEqual([f["name"] for f in res["files"]], ["big.txt", "bin.dat", "hello.txt"])
        self.assertEqual(res["parent"], str(home / "Projects"))

        # 读取正常文本
        res = call("read", path=str(home / "Projects" / "proj" / "hello.txt"))
        self.assertTrue(res["ok"])
        self.assertEqual(res["content"], "hi")
        self.assertFalse(res["truncated"])

        # 隐藏/敏感/越界/符号链接逃逸/.. 全部拒绝
        res = call("read", path=str(home / "Projects" / "proj" / ".secret"))
        self.assertEqual(res["error"], "hidden_not_allowed")
        res = call("read", path=str(home / ".ssh" / "config"))
        self.assertEqual(res["error"], "sensitive_not_allowed")
        res = call("read", path=str(home / "outside.txt"))
        self.assertEqual(res["error"], "outside_roots")
        res = call("read", path=str(home / "Projects" / "proj" / "escape.txt"))
        self.assertEqual(res["error"], "outside_roots")
        res = call("read", path=str(home / "Projects" / ".." / "outside.txt"))
        self.assertEqual(res["error"], "bad_path")
        res = call("read", path="relative.txt")
        self.assertEqual(res["error"], "bad_path")

        # 二进制/超大拒绝
        res = call("read", path=str(home / "Projects" / "proj" / "bin.dat"))
        self.assertEqual(res["error"], "binary_or_too_large")
        res = call("read", path=str(home / "Projects" / "proj" / "big.txt"))
        self.assertEqual(res["error"], "binary_or_too_large")

        # 上传：拒绝路径穿越/隐藏名，正常写入 0600 到 Downloads/nexus-inbox
        res = call("upload", name="../evil.txt", content_base64=base64.b64encode(b"x").decode())
        self.assertEqual(res["error"], "invalid_name")
        res = call("upload", name=".env", content_base64=base64.b64encode(b"x").decode())
        self.assertEqual(res["error"], "invalid_name")
        res = call("upload", name="a.txt", content_base64="@@@")
        self.assertEqual(res["error"], "invalid_base64")
        res = call("upload", name="note.txt", content_base64=base64.b64encode(b"data").decode())
        self.assertTrue(res["ok"])
        target = Path(res["path"])
        self.assertEqual(target.parent, home / "Downloads" / "nexus-inbox")
        self.assertEqual(target.read_bytes(), b"data")
        self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o600)

        # 下载（白名单根 + 刚上传的 nexus-inbox 文件均可下载；根外仍拒绝）
        res = call("download", path=str(home / "Projects" / "proj" / "hello.txt"))
        self.assertTrue(res["ok"])
        self.assertEqual(base64.b64decode(res["content_base64"]), b"hi")
        res = call("download", path=str(target))
        self.assertTrue(res["ok"])
        self.assertEqual(base64.b64decode(res["content_base64"]), b"data")
        res = call("download", path=str(home / "outside.txt"))
        self.assertEqual(res["error"], "outside_roots")

    def test_elevation_guard_reuses_server_unlock_when_enabled(self):
        _make_db(self.db_path, incidents=[{"id": "INC-OPEN-1", "title": "A", "severity": "high", "status": "open"}])
        calls = []

        def require_elevated(request):
            calls.append(1)
            return JSONResponse({"error": "elevation_required", "detail": "需解锁"}, status_code=403)

        fake_server = types.SimpleNamespace(_require_elevated=require_elevated)
        c = self.client()
        with patch.dict(sys.modules, {"server": fake_server}):
            r = c.post("/api/devices/server/action", json={"action": "container_restart", "target": "taiyi-web", "confirm": True})
            self.assertEqual(r.status_code, 403)
            self.assertEqual(r.json()["error"], "elevation_required")
            self.assertEqual(self.ssh_server.await_count, 0)
            r = c.post("/api/devices/mac/action", json={"action": "bridge_restart", "confirm": True})
            self.assertEqual(r.status_code, 403)
            self.assertEqual(self.ssh_mac.await_count, 0)
            r = c.post("/api/ops/incidents/INC-OPEN-1/resolve", json={"confirm": True, "note": "x"})
            self.assertEqual(r.status_code, 403)
            self.assertEqual(self.ssh_server.await_count, 0)
        self.assertEqual(len(calls), 3)
        self.assertFalse(d.AUDIT_FILE.exists() and any(
            "eligible" in x for x in d.AUDIT_FILE.read_text(encoding="utf-8").splitlines()))

    # ------------------------------------------------------------------ 鉴权
    def test_auth_dependency_applies(self):
        def deny(request: Request):
            raise HTTPException(status_code=401, detail="未登录")

        c = self.client(auth=deny)
        for method, path in (
            ("GET", "/api/devices/server/panel"),
            ("GET", "/api/devices/mac/panel"),
            ("GET", "/api/devices/zero/panel"),
            ("GET", "/api/ops/incidents"),
            ("GET", "/api/attention"),
            ("POST", "/api/devices/server/action"),
            ("POST", "/api/ops/incidents/INC-1/resolve"),
        ):
            r = c.request(method, path, json={"confirm": True})
            self.assertEqual(r.status_code, 401, path)
        self.assertEqual(self.ssh_server.await_count, 0)
        self.assertEqual(self.ssh_mac.await_count, 0)

        def allow(request: Request):
            return None

        self.ssh_server.return_value = (0, SERVER_OUT, "")
        c2 = self.client(auth=allow)
        r = c2.get("/api/devices/server/panel")
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.json()["online"])


class ServerPanelNoRealUploadTest(unittest.TestCase):
    """防止测试误触真实路径：模块路径解析不依赖 cwd。"""

    def test_paths_relative_to_module(self):
        expected = Path(d.__file__).resolve().parent
        self.assertEqual(d.BASE_DIR, expected)
        self.assertEqual(d.STATE_DIR, expected / ".state")
        self.assertEqual(d.AUDIT_FILE, expected / ".state" / "audit.jsonl")


if __name__ == "__main__":
    unittest.main()
