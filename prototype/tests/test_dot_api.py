"""dot_api 离线测试：记忆解析、briefing 聚合、路由形状（不调用真实 Hermes）。"""
from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import httpx
from fastapi import FastAPI

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import dot_api as d  # noqa: E402


class TestDotApi(unittest.IsolatedAsyncioTestCase):
    def test_parse_memory_file(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "USER.md"
            p.write_text("第一条事实§第二条事实\n多行\n§\n  §第三条", encoding="utf-8")
            self.assertEqual(d._parse_memory_file(p), ["第一条事实", "第二条事实 多行", "第三条"])

    def test_build_briefing_items_dedup_and_flags(self):
        tasks = {"active": [{"id": "t1", "agent": "hermes", "kind": "session", "title": "跑测试", "stage": "执行中", "updated_at": 10}], "scheduled": [{"id": "j1"}]}
        notifs = {"items": [
            {"id": "n1", "agent": "nexus", "kind": "alert", "title": "磁盘告警", "detail": "90%", "unread": True, "time": 20},
            {"id": "n2", "agent": "nexus", "kind": "info", "title": "已读", "unread": False, "time": 1},
        ]}
        attn = [{"id": "inc1", "kind": "incident", "title": "太医事故", "need_user": True, "target": {"type": "incident", "id": "INC-1"}, "ts": 30}]
        items = d._build_briefing_items(tasks, notifs, attn)
        ids = [i["id"] for i in items]
        self.assertEqual(ids[0], "inc1")
        self.assertIn("notif:n1", ids)
        self.assertNotIn("notif:n2", ids)
        self.assertIn("task:hermes:t1", ids)
        task_item = next(i for i in items if i["id"] == "task:hermes:t1")
        self.assertEqual(task_item["target"]["type"], "task")
        self.assertFalse(task_item["need_user"])
        alert_item = next(i for i in items if i["id"] == "notif:n1")
        self.assertTrue(alert_item["need_user"])
        self.assertEqual(alert_item["severity"], "warning")

    async def test_routes_with_fake_service(self):
        app = FastAPI()

        async def tasks():
            return {"active": [], "scheduled": []}

        async def notifs():
            return {"items": []}

        app.include_router(d.build_router(state_dir=tempfile.mkdtemp(), get_tasks=tasks, get_notifications=notifs))
        svc = app.routes[-1].endpoint.__self__ if False else None  # noqa: F841
        # 直接替换 router 附带 service 的 status/health
        async def fake_status(self):
            return {"online": True, "agent": "hermes", "session_id": "s1", "session_title": "Dot", "memory": {"files": [], "updated_at": None}}

        with mock.patch.object(d.DotService, "status", fake_status):
            async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://t", trust_env=False) as c:
                r = await c.get("/api/dot/status")
                self.assertEqual(r.status_code, 200)
                self.assertEqual(r.json()["session_id"], "s1")
                r = await c.get("/api/dot/memory")
                self.assertEqual(r.status_code, 200)
                self.assertIn("files", r.json())
                r = await c.get("/api/dot/briefing")
                self.assertEqual(r.status_code, 200)
                self.assertEqual(r.json()["summary"]["active_tasks"], 0)
                self.assertEqual(r.json()["items"], [])

    async def test_new_session_offline_error_when_hermes_down(self):
        app = FastAPI()
        app.include_router(d.build_router(state_dir=tempfile.mkdtemp(), hermes_base="http://127.0.0.1:1", api_key="x"))

        async def down(self):
            return False

        with mock.patch.object(d.DotService, "health", down):
            async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://t", trust_env=False) as c:
                r = await c.post("/api/dot/sessions", json={})
                self.assertEqual(r.status_code, 502)
                self.assertIn("不可达", r.json()["detail"])


if __name__ == "__main__":
    unittest.main()
