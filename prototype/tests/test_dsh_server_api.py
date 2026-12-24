"""dsh_server_api 离线测试：归一化、路径保护、错误处理（不触达真实 DSH）。"""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

import httpx
from fastapi import FastAPI, HTTPException

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import dsh_server_api as m  # noqa: E402


class FakeClient:
    def __init__(self):
        self.calls = []

    async def get_json(self, path, params=None, timeout=15.0):
        self.calls.append(("GET", path, params))
        if path == "/m/api/bootstrap":
            return {"ok": True, "plugin": {"version": "3.5.0"}, "features": ["schedules", "bulk"]}
        if path == "/m/api/workspaces":
            return {"ok": True, "workspaces": [{"id": "w1", "path": "/opt/data/workspace", "title": "workspace", "sessionIds": ["s1"]}]}
        if path == "/m/api/sessions":
            return {"ok": True, "sessions": [{"id": "s1"}, {"id": "s2"}]}
        if path == "/m/api/directories":
            return {"ok": True, "path": params.get("path"), "dirs": ["00_Inbox", ".ssh", "src"], "files": [],
                    "fileEntries": [{"name": "README.md", "size": 12, "mtimeMs": 1000, "mime": "text/markdown"},
                                    {"name": ".env", "size": 3, "mtimeMs": 1, "mime": "text/plain"}]}
        if path == "/m/api/catalog":
            return {"ok": True, "models": [
                {"provider": "ark", "id": "m1", "name": "模型一", "reasoning": {"efforts": [{"id": "off"}], "defaultEffort": "off"}},
                {"provider": "tokenhub", "id": "m2", "name": "m2"},
            ], "defaults": {"provider": "ark", "model": "m1", "reasoningEffort": "off"}}
        if path == "/m/api/schedules":
            return {"ok": True, "items": [{"id": "sc1", "title": "日报", "status": "active", "running": False,
                                           "timing": {"kind": "rrule", "rrule": "DTSTART:20260101T000000Z\nRRULE:FREQ=DAILY"},
                                           "nextAt": "2026-01-02T00:00:00Z", "lastDelivery": {"deliveredAt": "2026-01-01T00:00:00Z"}}]}
        if path == "/m/api/session-config":
            return {"ok": True, "sessionId": "s1", "config": {"provider": "ark", "model": "m1"}}
        if path == "/m/api/usage":
            return {"ok": True, "usage": {"inputTokens": 10, "outputTokens": 5}}
        raise HTTPException(404, "not-found")

    async def post_json(self, path, body, timeout=20.0):
        self.calls.append(("POST", path, body))
        if path == "/m/api/session-config":
            return {"ok": True, "sessionId": body["sessionId"], "config": {"provider": body.get("provider") or "ark", "model": body.get("model") or "m1"}}
        raise HTTPException(404, "not-found")

    async def get_bytes(self, path, params=None, max_bytes=1_048_576):
        self.calls.append(("BYTES", path, params))
        if params.get("path") == "/opt/data/workspace/README.md":
            return "# 标题\n内容".encode(), {"content-type": "text/markdown; charset=utf-8"}, 200
        if params.get("path") == "/opt/data/workspace/bin.dat":
            return b"\x00\x01\x02", {"content-type": "application/octet-stream"}, 200
        raise HTTPException(404, "file-not-found")


class TestDshServerApi(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.fake = FakeClient()
        self.app = FastAPI()
        self.app.include_router(m.build_router(client=self.fake))
        self.transport = httpx.ASGITransport(app=self.app)

    async def get(self, path):
        async with httpx.AsyncClient(transport=self.transport, base_url="http://t", trust_env=False) as c:
            return await c.get(path)

    async def post(self, path, body):
        async with httpx.AsyncClient(transport=self.transport, base_url="http://t", trust_env=False) as c:
            return await c.post(path, json=body)

    async def test_status_and_workspaces(self):
        r = await self.get("/api/dsh-server/status")
        self.assertEqual(r.status_code, 200)
        d = r.json()
        self.assertTrue(d["online"])
        self.assertEqual(d["plugin_version"], "3.5.0")
        self.assertEqual(d["workspaces_count"], 1)
        self.assertEqual(d["sessions_count"], 2)
        r = await self.get("/api/dsh-server/workspaces")
        self.assertEqual(r.json()["workspaces"][0]["session_ids"], ["s1"])

    async def test_directories_filters_secrets(self):
        r = await self.get("/api/dsh-server/directories?path=/opt/data/workspace")
        self.assertEqual(r.status_code, 200)
        d = r.json()
        names = [x["name"] for x in d["dirs"]]
        self.assertEqual(names, ["00_Inbox", "src"])
        self.assertEqual([f["name"] for f in d["files"]], ["README.md"])
        self.assertEqual(d["files"][0]["size"], 12)
        self.assertEqual(d["parent"], "/opt/data")

    async def test_path_protection(self):
        for p in ["/opt/data/.env", "/opt/data/.ssh/id_vault", "/opt/data/.dsh/credentials.yaml", "/opt/data/workspace/.env", "/opt/data/.credentials.md"]:
            r = await self.get(f"/api/dsh-server/files?path={p}")
            self.assertEqual(r.status_code, 403, p)
        r = await self.get("/api/dsh-server/files?path=/opt/data/workspace/README.md")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["content"], "# 标题\n内容")
        r = await self.get("/api/dsh-server/files?path=/opt/data/workspace/bin.dat")
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["detail"], "binary_or_too_large")
        r = await self.get("/api/dsh-server/files?path=/opt/data/workspace/nope.txt")
        self.assertEqual(r.status_code, 404)

    async def test_models(self):
        r = await self.get("/api/dsh-server/models")
        d = r.json()
        self.assertEqual(d["default"]["provider"], "ark")
        self.assertEqual(d["count"], 2)
        groups = {g["provider"]: g["models"] for g in d["groups"]}
        self.assertEqual(groups["ark"][0]["reasoning"]["efforts"], ["off"])
        self.assertEqual(groups["tokenhub"][0]["id"], "m2")

    async def test_session_config_and_usage_and_schedules(self):
        r = await self.get("/api/dsh-server/sessions/s1/config")
        self.assertEqual(r.json()["config"]["model"], "m1")
        r = await self.post("/api/dsh-server/sessions/s1/config", {"provider": "ark", "model": "m1"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(self.fake.calls[-1][1], "/m/api/session-config")
        r = await self.post("/api/dsh-server/sessions/s1/config", {"provider": "ark"})
        self.assertEqual(r.status_code, 400)
        r = await self.post("/api/dsh-server/sessions/s1/config", {})
        self.assertEqual(r.status_code, 400)
        r = await self.get("/api/dsh-server/usage?sessionId=s1")
        self.assertEqual(r.json()["usage"]["inputTokens"], 10)
        r = await self.get("/api/dsh-server/schedules")
        item = r.json()["items"][0]
        self.assertEqual(item["schedule"], "RRULE:FREQ=DAILY")
        self.assertEqual(item["last_run_at"], "2026-01-01T00:00:00Z")

    async def test_secret_path_helper(self):
        self.assertTrue(m._is_secret_path("/opt/data/.env"))
        self.assertTrue(m._is_secret_path("/opt/data/.hunyuan_key"))
        self.assertFalse(m._is_secret_path("/opt/data/nexus/README.md"))
        self.assertTrue(m._bad_name(".env"))
        self.assertFalse(m._bad_name("README.md"))


if __name__ == "__main__":
    unittest.main()
