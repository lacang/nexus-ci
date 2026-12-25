#!/usr/bin/env python3
"""离线单测：工程中心 v2 + 任务中心 v2。

运行：
  cd /opt/data/nexus && /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_projects_tasks_api.py -v
不访问网络、不修改生产 3095、不打印任何凭据。
"""
from __future__ import annotations

import json
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

NEXUS = Path(__file__).resolve().parents[2]
PROTO = NEXUS / "prototype"
sys.path.insert(0, str(PROTO))

import projects_tasks_api as api  # noqa: E402
from fastapi import Depends, FastAPI, HTTPException  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

TARGET_IDS = {"nexus", "guanxin", "qintianjian", "taiyi", "life-record"}
AUTO_IDS = {"hermes-workbench", "creator-intel", "personal-ip", "nipo", "adv-msp", "commentator-guard", "artex", "hermes-evolution", "photovault"}
PROJECT_KEYS = {
    "id", "name", "aliases", "status", "stage", "priority", "updated", "goal",
    "capabilities", "assets", "outcomes", "issues", "next_actions", "evidence",
    "secondary", "source",
}


def _make_events_db(path: Path) -> None:
    con = sqlite3.connect(path)
    con.execute(
        """CREATE TABLE task_events (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            ts INTEGER NOT NULL,
            type TEXT NOT NULL,
            agent TEXT NOT NULL,
            task_id TEXT NOT NULL,
            data TEXT NOT NULL
        )"""
    )
    rows = [
        # Hermes active task h1：goal 来自 task.created，工具/交付物来自事件
        (1, 1700000000000, "task.created", "hermes", "h1", json.dumps({
            "title": "Hermes 会话", "goal": "整理工程档案", "stage": "任务进行中",
            "status": "running", "started_at": 1700000000000,
        }, ensure_ascii=False)),
        (2, 1700000001000, "task.tool", "hermes", "h1", json.dumps({
            "phase": "started", "name": "bash", "detail": "ls /opt/data/nexus",
        }, ensure_ascii=False)),
        (3, 1700000005000, "task.tool", "hermes", "h1", json.dumps({
            "phase": "completed", "name": "bash", "detail": "exit 0",
        }, ensure_ascii=False)),
        (4, 1700000009000, "task.deliverable", "hermes", "h1", json.dumps({
            "name": "报告", "text": "内容", "url": "https://example.test/r",
        }, ensure_ascii=False)),
        # DSH active task d1：失败原因进入 blockers
        (5, 1700000010000, "task.created", "dsh", "d1", json.dumps({
            "title": "DSH 会话", "stage": "执行中", "status": "running",
            "started_at": 1700000000000,
        }, ensure_ascii=False)),
        (6, 1700000020000, "task.failed", "dsh", "d1", json.dumps({
            "title": "DSH 会话", "reason": "等待审批", "evidence": "approval",
        }, ensure_ascii=False)),
        # Zero 仅存在事件库中的历史任务 z1（用于事件回放与详情合成）
        (7, 1700000030000, "task.created", "zero", "z1", json.dumps({
            "title": "Zero 语音任务", "stage": "排队中", "status": "queued",
            "started_at": 1700000030000,
        }, ensure_ascii=False)),
        (8, 1700000040000, "task.stage", "zero", "z1", json.dumps({
            "stage": "执行中", "status": "running",
        }, ensure_ascii=False)),
        (9, 1700000050000, "task.deliverable", "zero", "z1", json.dumps({
            "name": "回复", "text": "已完成只读检查",
        }, ensure_ascii=False)),
        (10, 1700000060000, "task.completed", "zero", "z1", json.dumps({
            "title": "Zero 语音任务", "stage": "已完成", "status": "completed",
        }, ensure_ascii=False)),
    ]
    con.executemany(
        "insert into task_events(seq,ts,type,agent,task_id,data) values (?,?,?,?,?,?)",
        rows,
    )
    con.commit()
    con.close()


class _Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.db_path = Path(self.tmp.name) / "events.db"
        _make_events_db(self.db_path)
        self._old_db = api.EVENTS_DB
        api.EVENTS_DB = self.db_path

    def tearDown(self):
        api.EVENTS_DB = self._old_db
        self.tmp.cleanup()

    @staticmethod
    def _client(router) -> TestClient:
        app = FastAPI()
        app.include_router(router)
        return TestClient(app)


class ProjectsDataTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        raw = json.loads((NEXUS / "prototype/data/projects_v2.json").read_text(encoding="utf-8"))
        cls.projects = raw["projects"]
        cls.by_id = {p["id"]: p for p in cls.projects}

    def test_target_projects_present_with_aliases(self):
        self.assertTrue(TARGET_IDS.issubset(self.by_id.keys()))
        expected = {
            "nexus": "PROJ-2026-123",
            "guanxin": "PROJ-2026-003",
            "qintianjian": "PROJ-2026-002",
            "life-record": "PROJ-2026-122",
        }
        for slug, alias in expected.items():
            self.assertIn(alias, self.by_id[slug]["aliases"], slug)
        self.assertIn("太医", self.by_id["taiyi"]["aliases"])

    def test_five_targets_seven_dimensions_non_empty_and_evidence_exists(self):
        for pid in sorted(TARGET_IDS):
            p = self.by_id[pid]
            self.assertIsInstance(p.get("goal"), str, pid)
            self.assertTrue(p["goal"].strip(), pid)
            self.assertIsInstance(p.get("stage"), str, pid)
            self.assertTrue(p["stage"].strip(), pid)
            for dim in ("capabilities", "assets", "outcomes", "issues", "next_actions"):
                items = p.get(dim)
                self.assertIsInstance(items, list, f"{pid}.{dim}")
                self.assertGreater(len(items), 0, f"{pid}.{dim}")
                for i, item in enumerate(items):
                    self.assertIsInstance(item, dict, f"{pid}.{dim}[{i}]")
                    ev = item.get("evidence")
                    self.assertIsInstance(ev, str, f"{pid}.{dim}[{i}].evidence")
                    self.assertTrue(Path(ev).exists(), f"missing evidence {pid}.{dim}[{i}]: {ev}")
            self.assertGreater(len(p.get("evidence") or []), 0, pid)
            for i, ev in enumerate(p["evidence"]):
                self.assertTrue(Path(ev["path"]).exists(), f"missing top evidence {pid}.{i}: {ev['path']}")
            self.assertIsInstance(p.get("secondary"), dict, pid)
            for key in ("docs", "sessions", "git", "updated_at"):
                self.assertIn(key, p["secondary"], f"{pid}.secondary.{key}")

    def test_all_projects_structured_and_missing_evidence_empty(self):
        self.assertGreaterEqual(len(self.projects), 14)
        ids = [p["id"] for p in self.projects]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertTrue(AUTO_IDS.issubset(set(ids)))
        for p in self.projects:
            self.assertTrue(PROJECT_KEYS.issubset(set(p.keys())), p.get("id"))
            self.assertTrue(p.get("goal"), p["id"])
            self.assertTrue(p.get("stage"), p["id"])
            self.assertTrue(p.get("updated"), p["id"])
            self.assertGreater(len(p.get("assets") or []), 0, p["id"])
            self.assertGreater(len(p.get("evidence") or []), 0, p["id"])
            for ev in p["evidence"]:
                self.assertTrue(Path(ev["path"]).exists(), f"{p['id']}: {ev['path']}")
            for doc in (p.get("secondary") or {}).get("docs") or []:
                self.assertTrue(Path(doc["path"]).exists(), f"{p['id']} doc: {doc['path']}")
            if p["id"] in AUTO_IDS:
                titles = [i.get("title") for i in p.get("issues") or []]
                self.assertIn("缺少结构化工程档案", titles, p["id"])
                self.assertEqual(p.get("capabilities"), [], p["id"])

    def test_build_script_check_passes(self):
        proc = subprocess.run(
            [sys.executable, str(NEXUS / "scripts/build_projects_v2.py"), "--check"],
            cwd=str(NEXUS), capture_output=True, text=True, timeout=30,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("all evidence paths exist", proc.stdout)

    def test_runtime_missing_evidence_marked(self):
        with tempfile.TemporaryDirectory() as td:
            fake = Path(td) / "projects.json"
            fake.write_text(json.dumps({"projects": [{
                "id": "x", "name": "X", "aliases": [], "status": "s", "stage": "s",
                "priority": "P1", "updated": "2026-01-01", "goal": "g",
                "capabilities": [], "assets": [], "outcomes": [], "issues": [],
                "next_actions": [], "evidence": [{"label": "missing", "path": "/no/such/file"}],
                "secondary": {"docs": [], "sessions": [], "git": [], "updated_at": None}, "source": "test",
            }]}, ensure_ascii=False), encoding="utf-8")
            old = api.DATA_FILE
            api.DATA_FILE = fake
            try:
                loaded = api.load_projects()
            finally:
                api.DATA_FILE = old
            self.assertEqual(loaded[0]["missing_evidence"], ["/no/such/file"])
            self.assertTrue(loaded[0]["evidence"][0].get("missing"))


class ProjectRoutesTest(_Base):
    def test_list_and_detail_and_alias(self):
        async def fake_tasks():
            return {
                "active": [{"id": "nx1", "agent": "hermes", "title": "天枢 Nexus v0.4 集成", "can_stop": True}],
                "scheduled": [],
                "history": [],
                "errors": {},
            }

        c = self._client(api.build_router(get_tasks=fake_tasks))
        r = c.get("/api/projects/v2")
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertIn("projects", body)
        self.assertIsInstance(body["fetched_at"], int)
        self.assertTrue(TARGET_IDS.issubset({p["id"] for p in body["projects"]}))
        for p in body["projects"]:
            self.assertEqual(p.get("missing_evidence"), [], p["id"])

        d = c.get("/api/projects/v2/nexus")
        self.assertEqual(d.status_code, 200)
        jd = d.json()
        self.assertEqual(jd["project"]["id"], "nexus")
        self.assertIn("天枢 Nexus", jd["project_md"])
        self.assertIsInstance(jd["related_sessions"], list)
        self.assertIsInstance(jd["related_tasks"], list)
        self.assertEqual(len(jd["related_tasks"]), 1)
        self.assertEqual(jd["related_tasks"][0]["id"], "nx1")
        self.assertEqual(jd["related_tasks"][0]["device"], "server")

        alias = c.get("/api/projects/v2/PROJ-2026-123")
        self.assertEqual(alias.status_code, 200)
        self.assertEqual(alias.json()["project"]["id"], "nexus")

        nf = c.get("/api/projects/v2/no-such-project")
        self.assertEqual(nf.status_code, 404)

    def test_auth_dependency_enforced(self):
        async def deny():
            raise HTTPException(status_code=401, detail="need login")

        c = self._client(api.build_router(auth_dependency=deny))
        self.assertEqual(c.get("/api/projects/v2").status_code, 401)
        self.assertEqual(c.get("/api/tasks/v2").status_code, 401)


class TasksRoutesTest(_Base):
    def _mock_sources(self):
        async def get_tasks():
            return {
                "active": [
                    {
                        "id": "h1", "agent": "hermes", "kind": "session", "title": "Hermes 会话",
                        "status": "running", "stage": "任务进行中", "started_at": 1700000000000,
                        "updated_at": 1700000009000, "can_stop": True,
                    },
                    {
                        "id": "d1", "agent": "dsh", "kind": "session", "title": "DSH 会话",
                        "status": "running", "stage": "执行中",
                        "started_at": 1700000000000, "finished_at": 1700000065000,
                        "tokens": 250, "cost_usd": 0.02, "can_stop": True,
                    },
                ],
                "scheduled": [
                    {
                        "id": "j1", "agent": "hermes", "kind": "job", "title": "定时任务",
                        "status": "enabled", "stage": "调度中", "can_stop": False,
                    },
                ],
                "history": [
                    {
                        "id": "hist1", "agent": "dsh", "kind": "session", "title": "历史会话",
                        "state": "已完成", "can_stop": False,
                    },
                ],
                "errors": {"hermes": None, "dsh": None},
            }

        def mac_tasks():
            return [{
                "id": "m1", "agent": "dsh-mac", "title": "Mac 构建", "status": "running",
                "started_at": 1700000000000, "finished_at": 1700000012000, "can_stop": True,
            }]

        async def codex_tasks():
            return [{
                "id": "c1", "agent": "codex", "title": "Codex 轮次", "status": "running",
                "tokens": 123, "can_stop": True, "progress": 80,
            }]

        return get_tasks, mac_tasks, codex_tasks

    def test_list_normalizes_active_scheduled_history_and_new_sources(self):
        gt, mt, ct = self._mock_sources()
        c = self._client(api.build_router(get_tasks=gt, mac_tasks=mt, codex_tasks=ct))
        r = c.get("/api/tasks/v2")
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertEqual(set(body.keys()), {"tasks", "scheduled", "history", "errors", "fetched_at"})
        self.assertEqual(body["errors"], {})
        tasks = {t["id"]: t for t in body["tasks"]}
        self.assertEqual(set(tasks.keys()), {"h1", "d1", "m1", "c1"})
        for t in list(tasks.values()) + body["scheduled"] + body["history"]:
            self.assertEqual(list(t.keys()), api.TASK_FIELDS)
            self.assertNotIn("progress", t)

        h1 = tasks["h1"]
        self.assertEqual(h1["agent"], "hermes")
        self.assertEqual(h1["device"], "server")
        self.assertEqual(h1["goal"], "整理工程档案")
        self.assertEqual(h1["stage"], "任务进行中")
        self.assertEqual(len(h1["actions"]), 2)
        self.assertEqual(h1["actions"][0]["name"], "bash")
        self.assertEqual(h1["actions"][0]["status"], "started")
        self.assertEqual(h1["actions"][0]["detail"], "ls /opt/data/nexus")
        self.assertEqual(h1["actions"][1]["status"], "completed")
        self.assertEqual(h1["deliverables"], [{"name": "报告", "text": "内容", "url": "https://example.test/r"}])
        self.assertIsNone(h1["consumption"])
        self.assertIsNone(h1["next_plan"])
        self.assertIsNone(h1["elapsed_sec"])
        self.assertTrue(h1["can_stop"])

        d1 = tasks["d1"]
        self.assertEqual(d1["device"], "server")
        self.assertEqual(d1["goal"], "DSH 会话")
        self.assertEqual(d1["blockers"], ["等待审批"])
        self.assertEqual(d1["elapsed_sec"], 65)
        self.assertEqual(d1["consumption"], {"tokens": 250, "cost_usd": 0.02, "source": "server._tasks_cached"})
        self.assertIsNone(d1["next_plan"])
        self.assertTrue(d1["can_stop"])

        m1 = tasks["m1"]
        self.assertEqual(m1["agent"], "dsh-mac")
        self.assertEqual(m1["device"], "mac")
        self.assertEqual(m1["elapsed_sec"], 12)
        self.assertEqual(m1["source"], "dsh_mac_api")
        self.assertIsNone(m1["consumption"])

        c1 = tasks["c1"]
        self.assertEqual(c1["agent"], "codex")
        self.assertEqual(c1["device"], "codex-host")
        self.assertEqual(c1["consumption"], {"tokens": 123, "source": "codex_api"})
        self.assertEqual(c1["can_stop"], True)
        self.assertIsNone(c1["next_plan"])

        j1 = body["scheduled"][0]
        self.assertEqual(j1["id"], "j1")
        self.assertEqual(j1["kind"], "job")
        self.assertEqual(j1["device"], "server")
        self.assertFalse(j1["can_stop"])
        self.assertEqual(j1["goal"], "定时任务")

        hist1 = body["history"][0]
        self.assertEqual(hist1["id"], "hist1")
        self.assertEqual(hist1["status"], "已完成")
        self.assertEqual(hist1["device"], "server")

    def test_empty_and_unavailable_sources(self):
        c = self._client(api.build_router())
        r = c.get("/api/tasks/v2")
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertEqual(body["tasks"], [])
        self.assertEqual(body["scheduled"], [])
        self.assertEqual(body["history"], [])
        self.assertEqual(body["errors"], {})

        async def broken_tasks():
            raise RuntimeError("upstream down")

        async def empty_mac():
            return None

        async def empty_codex():
            return []

        c2 = self._client(api.build_router(get_tasks=broken_tasks, mac_tasks=empty_mac, codex_tasks=empty_codex))
        r2 = c2.get("/api/tasks/v2")
        self.assertEqual(r2.status_code, 200)
        b2 = r2.json()
        self.assertEqual(b2["tasks"], [])
        self.assertIn("tasks", b2["errors"])
        self.assertIn("RuntimeError", b2["errors"]["tasks"])

        async def empty_dict():
            return {}

        c3 = self._client(api.build_router(get_tasks=empty_dict))
        self.assertEqual(c3.get("/api/tasks/v2").json()["tasks"], [])

    def test_unknown_fields_not_fabricated(self):
        async def get_tasks():
            return {"active": [
                {"id": "x1", "agent": "zero", "title": "Zero 任务", "progress": 42, "foo": "bar"},
                {"id": "x2", "agent": "custom-agent", "title": "未知智能体"},
            ]}

        c = self._client(api.build_router(get_tasks=get_tasks))
        body = c.get("/api/tasks/v2").json()
        x1 = next(t for t in body["tasks"] if t["id"] == "x1")
        self.assertEqual(list(x1.keys()), api.TASK_FIELDS)
        self.assertEqual(x1["device"], "zero")
        self.assertEqual(x1["goal"], "Zero 任务")
        self.assertIsNone(x1["stage"])
        self.assertIsNone(x1["status"])
        self.assertIsNone(x1["consumption"])
        self.assertIsNone(x1["next_plan"])
        self.assertIsNone(x1["elapsed_sec"])
        self.assertEqual(x1["actions"], [])
        self.assertEqual(x1["completed"], [])
        self.assertEqual(x1["results"], [])
        self.assertEqual(x1["blockers"], [])
        self.assertEqual(x1["deliverables"], [])
        self.assertFalse(x1["can_stop"])
        self.assertNotIn("progress", x1)
        self.assertNotIn("foo", x1)
        x2 = next(t for t in body["tasks"] if t["id"] == "x2")
        self.assertIsNone(x2["device"])

    def test_detail_event_replay_and_synthesis(self):
        gt, mt, ct = self._mock_sources()
        c = self._client(api.build_router(get_tasks=gt, mac_tasks=mt, codex_tasks=ct))

        r = c.get("/api/tasks/v2/hermes/h1")
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertEqual(body["task"]["id"], "h1")
        self.assertEqual(body["task"]["goal"], "整理工程档案")
        self.assertEqual(body["task"]["agent"], "hermes")
        evs = body["events"]
        self.assertGreaterEqual(len(evs), 4)
        self.assertEqual(evs, sorted(evs, key=lambda e: e["seq"]))
        for ev in evs:
            self.assertEqual(set(ev.keys()), {"seq", "ts", "type", "data"})
        self.assertEqual([e["type"] for e in evs][:4], ["task.created", "task.tool", "task.tool", "task.deliverable"])

        # 不在 get_tasks 中，但事件库有记录 -> 用事件合成任务
        z = c.get("/api/tasks/v2/zero/z1")
        self.assertEqual(z.status_code, 200)
        jz = z.json()
        self.assertEqual(jz["task"]["id"], "z1")
        self.assertEqual(jz["task"]["agent"], "zero")
        self.assertEqual(jz["task"]["device"], "zero")
        self.assertEqual(jz["task"]["goal"], "Zero 语音任务")
        self.assertEqual(jz["task"]["status"], "completed")
        self.assertEqual(jz["task"]["deliverables"], [{"name": "回复", "text": "已完成只读检查"}])
        self.assertEqual(jz["task"]["elapsed_sec"], 30)
        self.assertEqual(len(jz["events"]), 4)

        nf = c.get("/api/tasks/v2/zero/none")
        self.assertEqual(nf.status_code, 404)

    def test_detail_callback_merge_and_errors(self):
        async def detail(agent, tid):
            if tid == "detail1":
                return {
                    "agent": agent, "id": tid, "title": "详情任务",
                    "protocol": {
                        "goal": "来自详情", "stage": "执行中",
                        "started_at": 1700000000000,
                        "deliverables": [{"name": "回复", "text": "hi"}],
                        "completed": [{"label": "步骤1"}],
                    },
                    "timeline": [{"type": "assistant", "label": "回复"}],
                }
            return None

        async def get_tasks():
            return {"active": [], "scheduled": [], "history": []}

        c = self._client(api.build_router(get_tasks=get_tasks, get_task_detail=detail))
        r = c.get("/api/tasks/v2/dsh/detail1")
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertEqual(body["task"]["id"], "detail1")
        self.assertEqual(body["task"]["agent"], "dsh")
        self.assertEqual(body["task"]["title"], "详情任务")
        self.assertEqual(body["task"]["goal"], "来自详情")
        self.assertEqual(body["task"]["stage"], "执行中")
        self.assertEqual(body["task"]["completed"], ["步骤1"])
        self.assertEqual(body["task"]["deliverables"], [{"name": "回复", "text": "hi"}])
        self.assertEqual(body["task"]["device"], "server")
        self.assertEqual(body["timeline"], [{"type": "assistant", "label": "回复"}])

        miss = c.get("/api/tasks/v2/dsh/missing")
        self.assertEqual(miss.status_code, 404)

        async def broken_detail(agent, tid):
            raise RuntimeError("detail failed")

        c2 = self._client(api.build_router(get_tasks=get_tasks, get_task_detail=broken_detail))
        miss2 = c2.get("/api/tasks/v2/dsh/missing")
        self.assertEqual(miss2.status_code, 404)


class TaskTimeNormalizationTest(_Base):
    ISO_MS = 1798189037533  # 2026-12-25T16:57:17.532933+08:00

    def test_to_epoch_ms_variants(self):
        self.assertEqual(api._to_epoch_ms("2026-12-25T16:57:17.532933+08:00"), self.ISO_MS)
        self.assertEqual(api._to_epoch_ms("2026-12-25T08:57:17Z"), 1798189037000)
        self.assertEqual(api._to_epoch_ms("2026-12-25T08:57:17z"), 1798189037000)
        self.assertEqual(api._to_epoch_ms("2026-12-25T16:57:17+0800"), 1798189037000)
        self.assertEqual(api._to_epoch_ms("2026-12-25 08:57:17"), 1798189037000)
        self.assertEqual(api._to_epoch_ms("2026-12-25T16:57:17.5+08:00"), 1798189037500)
        self.assertEqual(api._to_epoch_ms("2026-12-25T16:57:17.532933999+08:00"), self.ISO_MS)
        self.assertEqual(api._to_epoch_ms(1700000000000), 1700000000000)
        self.assertEqual(api._to_epoch_ms(1700000000123.0), 1700000000123)
        self.assertEqual(api._to_epoch_ms(1700000000), 1700000000000)
        self.assertEqual(api._to_epoch_ms(1700000000.5), 1700000000500)
        self.assertEqual(api._to_epoch_ms("1700000000000"), 1700000000000)
        self.assertEqual(api._to_epoch_ms("1700000000"), 1700000000000)
        self.assertEqual(api._to_epoch_ms(" 1700000000.5 "), 1700000000500)
        for bad in (None, True, False, "", "   ", "not-a-time", "NaN", "inf", [], {}, object()):
            self.assertIsNone(api._to_epoch_ms(bad), repr(bad))

    def test_normalize_task_iso_strings_and_actions_to_ms(self):
        task = api._normalize_task({
            "id": "iso1", "agent": "hermes", "title": "定时任务",
            "started_at": "2026-12-25T16:57:17.532933+08:00",
            "updated_at": "2026-12-25T08:57:20Z",
            "finished_at": "2026-12-25T16:57:27.532933+08:00",
            "actions": [{"ts": "2026-12-25T16:57:18+08:00", "name": "bash"}],
        }, container="scheduled")
        self.assertEqual(task["started_at"], self.ISO_MS)
        self.assertEqual(task["updated_at"], 1798189040000)
        self.assertEqual(task["finished_at"], self.ISO_MS + 10000)
        self.assertEqual(task["elapsed_sec"], 10)
        self.assertEqual(task["actions"][0]["ts"], 1798189038000)

    def test_normalize_task_missing_and_invalid_times(self):
        task = api._normalize_task({
            "id": "bad1", "agent": "hermes", "title": "坏时间",
            "started_at": "not-a-time", "updated_at": None,
            "finished_at": "also bad", "actions": [{"ts": "bad", "name": "bash"}],
        }, container="history")
        self.assertIsNone(task["started_at"])
        self.assertIsNone(task["updated_at"])
        self.assertIsNone(task["finished_at"])
        self.assertIsNone(task["elapsed_sec"])
        self.assertIsNone(task["actions"][0]["ts"])

    def test_tasks_v2_response_has_only_int_or_null_times(self):
        async def get_tasks():
            return {
                "active": [{
                    "id": "a1", "agent": "hermes", "title": "A",
                    "started_at": "2026-12-25T16:57:17.532933+08:00",
                    "updated_at": "2026-12-25T08:57:20Z",
                    "actions": [{"ts": "2026-12-25T16:57:18+08:00", "name": "bash"}],
                }],
                "scheduled": [
                    {
                        "id": "s1", "agent": "hermes", "kind": "job", "title": "定时",
                        "created_at": "2026-12-25T16:57:17.532933+08:00",
                        "last_run_at": "2026-12-25T16:57:17.532933+08:00",
                    },
                    {
                        "id": "s2", "agent": "hermes", "kind": "job", "title": "坏时间定时",
                        "started_at": "bad-time", "updated_at": 1700000000,
                    },
                ],
                "history": [{
                    "id": "h1", "agent": "hermes", "title": "历史",
                    "started_at": 1700000000000, "finished_at": "1700000065000",
                }],
            }

        c = self._client(api.build_router(get_tasks=get_tasks))
        body = c.get("/api/tasks/v2").json()
        self.assertIsInstance(body["fetched_at"], int)
        for task in body["tasks"] + body["scheduled"] + body["history"]:
            for key in ("started_at", "updated_at", "finished_at"):
                value = task[key]
                self.assertTrue(
                    value is None or (isinstance(value, int) and not isinstance(value, bool)),
                    f"{task['id']}.{key}={value!r}",
                )
            self.assertTrue(task["elapsed_sec"] is None or isinstance(task["elapsed_sec"], int))
            for action in task["actions"]:
                self.assertTrue(action["ts"] is None or isinstance(action["ts"], int))
        scheduled = {t["id"]: t for t in body["scheduled"]}
        self.assertEqual(scheduled["s1"]["started_at"], self.ISO_MS)
        self.assertIsNone(scheduled["s2"]["started_at"])
        self.assertEqual(scheduled["s2"]["updated_at"], 1700000000000)
        history = body["history"][0]
        self.assertEqual(history["finished_at"], 1700000065000)
        self.assertEqual(history["elapsed_sec"], 65)

    def test_detail_events_and_timeline_times_are_ms(self):
        con = sqlite3.connect(self.db_path)
        con.execute(
            "insert into task_events(seq,ts,type,agent,task_id,data) values (?,?,?,?,?,?)",
            (101, "2026-12-25T16:57:18.250000+08:00", "task.tool", "dsh", "d1",
             json.dumps({"phase": "started", "name": "bash"})),
        )
        con.commit()
        con.close()

        async def detail(agent, tid):
            return {
                "agent": agent, "id": tid, "title": "详情",
                "timeline": [
                    {"type": "assistant", "label": "回复", "ts": "2026-12-25T16:57:17.532933+08:00"},
                    {"type": "note", "label": "无时间"},
                    {"type": "tool", "label": "秒值", "ts": 1700000000},
                ],
            }

        async def get_tasks():
            return {
                "active": [{
                    "id": "d1", "agent": "dsh", "title": "详情",
                    "started_at": "2026-12-25T16:57:17.532933+08:00",
                    "finished_at": "not-a-time",
                }],
                "scheduled": [], "history": [],
            }

        c = self._client(api.build_router(get_tasks=get_tasks, get_task_detail=detail))
        body = c.get("/api/tasks/v2/dsh/d1").json()
        self.assertEqual(body["task"]["started_at"], self.ISO_MS)
        self.assertIsNone(body["task"]["finished_at"])
        for ev in body["events"]:
            self.assertTrue(ev["ts"] is None or isinstance(ev["ts"], int), repr(ev["ts"]))
        self.assertEqual(body["events"][-1]["ts"], 1798189038250)
        timeline = body["timeline"]
        self.assertEqual(timeline[0]["ts"], self.ISO_MS)
        self.assertNotIn("ts", timeline[1])
        self.assertEqual(timeline[2]["ts"], 1700000000000)


if __name__ == "__main__":
    unittest.main()
