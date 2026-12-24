#!/usr/bin/env python3
"""dsh_mac_api 离线单测（httpx.MockTransport 假桥，不访问真实 Mac）。"""
import asyncio
import base64
import json
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from urllib.parse import parse_qs

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import httpx
from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient

from dsh_mac_api import BridgeError, build_router, get_task, list_tasks

TOKEN = "test-secret-token-xyz"


class FakeBridge:
    """可在测试线程/事件循环线程共享的假桥状态。"""

    def __init__(self):
        self.lock = threading.RLock()
        self.calls = []
        self.tasks = {}
        self.task_scripts = {}
        self.upload = None
        self.fail = None
        self.status = {
            "online": True, "host": "MacBook-Pro", "os": "macOS 15.8.4",
            "bridge": {"ok": True, "version": "0.4.0"},
            "dsh": {"running": True, "version": "0.3.0-rc.4",
                    "cli_path": "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh",
                    "profile": "desktop"},
            "codex": {"version": "0.179.0", "auth": "configured"},
            "workspaces_count": 3,
            "capabilities": [{"name": "tasks", "available": True, "detail": "ok"}],
            "fetched_at": 1700000000000,
        }
        self.workspaces = [
            {"path": "/Users/xuanbo/Projects", "title": "Projects", "exists": True},
            {"path": "/Users/xuanbo/Documents/deepseek-harness-default-workspace",
             "title": "deepseek-harness-default-workspace", "exists": False},
            {"path": "/Users/xuanbo/WorkBuddy", "title": "WorkBuddy", "exists": True},
        ]
        self.sessions = [
            {"id": "session-1", "title": "测试会话", "updated_at": 1700000001000,
             "created_at": 1700000000000, "cwd": "/Users/xuanbo/Documents/deepseek-harness/default-workspace",
             "source": "dsh"},
        ]
        self.models = {"models": [{"id": "deepseek-v4-1-flash-261214",
                                   "name": "deepseek-v4-1-flash", "provider": "volcengine"}],
                       "default": "deepseek-v4-1-flash-261214"}
        self.schedules = {"items": [{"name": "com.dsh.bridge", "source": "launchd",
                                     "schedule": "KeepAlive", "status": "running",
                                     "last_exit": 0,
                                     "path": "/Users/xuanbo/Library/LaunchAgents/com.dsh.bridge.plist"}]}
        self._get_counts = {}

    def add_scripted_task(self, tid, responses, cancel_response=None):
        """responses: 每次 GET /v2/tasks/{id} 依次返回的 {task, events}。"""
        with self.lock:
            self.tasks[tid] = {
                "id": tid, "title": "脚本任务", "prompt": "只输出：MAC_OK",
                "status": "queued", "created_at": 1700000000000,
                "started_at": None, "finished_at": None,
                "cwd": "/Users/xuanbo/Documents/deepseek-harness/default-workspace",
                "exit_code": None, "output_excerpt": "", "error": None,
            }
            self.task_scripts[tid] = {
                "responses": list(responses),
                "cancel": cancel_response,
                "get_count": 0,
            }

    def _auth_ok(self, request):
        return request.headers.get("authorization") == "Bearer " + TOKEN

    def handler(self, request: httpx.Request) -> httpx.Response:
        path = request.url.path
        # 去掉 base_url 的 /dshmac 前缀
        if path.startswith("/dshmac"):
            path = path[len("/dshmac"):]
        with self.lock:
            self.calls.append((request.method, path, parse_qs(request.url.query.decode())))
            if self.fail is not None:
                exc = self.fail
                if isinstance(exc, Exception):
                    raise exc
                return httpx.Response(exc, json={"error": "forced"})
            if not self._auth_ok(request):
                return httpx.Response(401, json={"error": "unauthorized"})
            if request.method == "GET" and path == "/health":
                return httpx.Response(200, json={"ok": True, "who": "mac"})
            if request.method == "GET" and path == "/v2/status":
                return httpx.Response(200, json=self.status)
            if request.method == "GET" and path == "/v2/workspaces":
                return httpx.Response(200, json={"workspaces": self.workspaces})
            if request.method == "GET" and path == "/v2/sessions":
                return httpx.Response(200, json={"sessions": self.sessions})
            if request.method == "GET" and path == "/v2/models":
                return httpx.Response(200, json=self.models)
            if request.method == "GET" and path == "/v2/schedules":
                return httpx.Response(200, json=self.schedules)
            if request.method == "GET" and path == "/v2/directories":
                q = parse_qs(request.url.query.decode())
                p = (q.get("path") or [""])[0]
                if ".ssh" in p or ".." in p:
                    return httpx.Response(403, json={"error": "forbidden"})
                return httpx.Response(200, json={
                    "path": p or "/Users/xuanbo/Projects",
                    "dirs": [{"name": "freefall", "path": "/Users/xuanbo/Projects/freefall"}],
                    "files": [],
                })
            if request.method == "GET" and path == "/v2/files":
                q = parse_qs(request.url.query.decode())
                p = (q.get("path") or [""])[0]
                if p.endswith("binary.bin") or p.endswith("big.txt"):
                    return httpx.Response(400, json={"error": "binary_or_too_large"})
                if p.endswith("missing.txt"):
                    return httpx.Response(404, json={"error": "not_found"})
                return httpx.Response(200, json={
                    "path": p, "name": p.rsplit("/", 1)[-1], "size": 5,
                    "mime": "text/plain; charset=utf-8", "content": "hello",
                    "encoding": "utf-8", "truncated": False,
                })
            if request.method == "GET" and path == "/v2/files/download":
                return httpx.Response(200, content=b"\x00\x01PNGDATA",
                                      headers={"Content-Type": "application/octet-stream",
                                               "Content-Disposition": "attachment; filename*=UTF-8''a.png"})
            if request.method == "POST" and path == "/v2/files/upload":
                body = json.loads(request.content.decode() or "{}")
                self.upload = body
                if body.get("name") == "big.bin":
                    return httpx.Response(413, json={"error": "too_large"})
                raw = base64.b64decode(body.get("content_base64") or "")
                return httpx.Response(200, json={"ok": True,
                                                 "path": "/Users/xuanbo/Downloads/nexus-inbox/" + str(body.get("name")),
                                                 "size": len(raw)})
            if request.method == "GET" and path == "/v2/tasks":
                with self.lock:
                    tasks = list(self.tasks.values())
                return httpx.Response(200, json={"tasks": tasks})
            if request.method == "POST" and path == "/v2/tasks":
                body = json.loads(request.content.decode() or "{}")
                tid = "t-new-1"
                with self.lock:
                    self.tasks[tid] = {
                        "id": tid, "title": (body.get("prompt") or "").splitlines()[0][:80],
                        "prompt": body.get("prompt"), "status": "queued",
                        "created_at": 1700000002000, "started_at": None,
                        "finished_at": None,
                        "cwd": body.get("cwd") or "/Users/xuanbo/Documents/deepseek-harness/default-workspace",
                        "exit_code": None, "output_excerpt": "", "error": None,
                    }
                    self.task_scripts[tid] = {
                        "responses": [
                            {"task": {**self.tasks[tid], "status": "running", "started_at": 1700000002100},
                             "events": [{"seq": 1, "ts": 1700000002200, "type": "status",
                                         "text": "turn_start",
                                         "data": {"type": "status", "phase": "turn_start", "turn": 1}}]},
                            {"task": {**self.tasks[tid], "status": "completed", "finished_at": 1700000003000,
                                      "exit_code": 0, "output_excerpt": "MAC_OK"},
                             "events": [{"seq": 2, "ts": 1700000002300, "type": "final",
                                         "text": "MAC_OK",
                                         "data": {"type": "final", "text": "MAC_OK"}}]},
                        ],
                        "cancel": None, "get_count": 0,
                    }
                return httpx.Response(200, json={"task": self.tasks[tid]})
            if request.method == "POST" and path.startswith("/v2/tasks/") and path.endswith("/cancel"):
                tid = path.split("/")[3]
                with self.lock:
                    script = self.task_scripts.get(tid)
                    task = self.tasks.get(tid)
                    if task is None:
                        return httpx.Response(404, json={"error": "not_found"})
                    if script and script.get("cancel") is not None:
                        resp = script["cancel"]
                        if isinstance(resp, dict):
                            return httpx.Response(200, json=resp)
                    if task.get("status") in ("completed", "failed", "cancelled"):
                        return httpx.Response(200, json={"ok": False, "detail": task.get("status")})
                    task["status"] = "cancelled"
                    task["finished_at"] = 1700000009000
                    if script is not None:
                        script["responses"] = [{"task": dict(task), "events": []}]
                    return httpx.Response(200, json={"ok": True})
            if request.method == "GET" and path.startswith("/v2/tasks/"):
                tid = path.split("/")[3]
                with self.lock:
                    script = self.task_scripts.get(tid)
                    task = self.tasks.get(tid)
                    if task is None or script is None:
                        return httpx.Response(404, json={"error": "not_found"})
                    idx = min(script["get_count"], len(script["responses"]) - 1)
                    resp = script["responses"][idx]
                    script["get_count"] += 1
                return httpx.Response(200, json=resp)
        return httpx.Response(404, json={"error": "not_found"})


def make_client(bridge, *, token=TOKEN, auth_dependency=None, emit_event=None,
                poll_interval=0.01, max_poll_seconds=5.0, default_auth=False):
    tmp = tempfile.NamedTemporaryFile("w", delete=False)
    tmp.write(token)
    tmp.close()
    if auth_dependency is None and not default_auth:
        async def test_auth(x_test_auth: str = Header(None)):
            if x_test_auth != "ok":
                raise HTTPException(status_code=401, detail="未登录")
        auth_dependency = test_auth
    router = build_router(
        base_url="http://172.17.0.1/dshmac",
        token_file=tmp.name,
        auth_dependency=auth_dependency,
        emit_event=emit_event,
        transport=httpx.MockTransport(bridge.handler),
        poll_interval=poll_interval,
        max_poll_seconds=max_poll_seconds,
    )
    app = FastAPI()
    app.include_router(router)
    return TestClient(app, headers={"X-Test-Auth": "ok"}), tmp.name


def wait_until(pred, timeout=3.0, step=0.02):
    end = time.time() + timeout
    while time.time() < end:
        if pred():
            return True
        time.sleep(step)
    return pred()


class DshMacApiTests(unittest.TestCase):
    def setUp(self):
        self.bridge = FakeBridge()
        self.tmp_files = []

    def tearDown(self):
        for p in self.tmp_files:
            try:
                Path(p).unlink()
            except Exception:
                pass

    def make(self, **kw):
        client, token_file = make_client(self.bridge, **kw)
        self.tmp_files.append(token_file)
        return client

    # ---------- 鉴权 ----------
    def test_auth_required(self):
        client = self.make()
        with client:
            r = client.get("/api/dsh-mac/status", headers={"X-Test-Auth": ""})
            self.assertEqual(r.status_code, 401)
            r = client.get("/api/dsh-mac/status", headers={"X-Test-Auth": "ok"})
            self.assertEqual(r.status_code, 200)

    def test_default_cookie_auth_rejects_anonymous(self):
        # 不注入自定义鉴权依赖，走模块自带的签名 Cookie 校验
        client, token_file = make_client(self.bridge, default_auth=True)
        self.tmp_files.append(token_file)
        with client:
            r = client.get("/api/dsh-mac/status", headers={"X-Test-Auth": "ok"})
            self.assertEqual(r.status_code, 401)

    # ---------- 路径越界/隐藏文件 ----------
    def test_path_traversal_and_hidden_rejected(self):
        client = self.make()
        with client:
            before = len(self.bridge.calls)
            r = client.get("/api/dsh-mac/directories",
                           params={"path": "/Users/xuanbo/Projects/../../.ssh"})
            self.assertEqual(r.status_code, 403)
            self.assertEqual(r.json()["error"], "forbidden_path")
            r = client.get("/api/dsh-mac/files",
                           params={"path": "/Users/xuanbo/Projects/.env"})
            self.assertEqual(r.status_code, 403)
            r = client.get("/api/dsh-mac/files", params={"path": "/Users/xuanbo/.dsh/token"})
            self.assertEqual(r.status_code, 403)
            # 本地校验直接拒绝，未打到桥
            self.assertEqual(len(self.bridge.calls), before)

    def test_upload_name_rejected(self):
        client = self.make()
        with client:
            for name in ("../evil", ".hidden", "a/b", ""):
                r = client.post("/api/dsh-mac/files/upload",
                                json={"name": name, "content_base64": "eA=="})
                self.assertEqual(r.status_code, 400)
                self.assertEqual(r.json()["error"], "invalid_name")
            self.assertIsNone(self.bridge.upload)

    # ---------- 状态/基础代理 ----------
    def test_status_ok(self):
        client = self.make()
        with client:
            r = client.get("/api/dsh-mac/status")
            self.assertEqual(r.status_code, 200)
            d = r.json()
            self.assertTrue(d["online"])
            self.assertEqual(d["host"], "MacBook-Pro")
            self.assertEqual(d["bridge"]["version"], "0.4.0")
            self.assertEqual(d["dsh"]["version"], "0.3.0-rc.4")
            self.assertEqual(d["codex"]["version"], "0.179.0")
            self.assertEqual(d["capabilities"][0]["name"], "tasks")
            self.assertEqual(d["fetched_at"], 1700000000000)

    def test_status_offline(self):
        self.bridge.fail = httpx.ConnectError("refused")
        client = self.make()
        with client:
            r = client.get("/api/dsh-mac/status")
            self.assertEqual(r.status_code, 200)
            d = r.json()
            self.assertFalse(d["online"])
            self.assertEqual(d["error"], "bridge_unavailable")
            self.assertEqual(d["capabilities"], [])
            self.assertNotIn(TOKEN, json.dumps(d))

    def test_token_missing(self):
        client, token_file = make_client(self.bridge, token="")
        self.tmp_files.append(token_file)
        with client:
            r = client.get("/api/dsh-mac/status")
            self.assertEqual(r.status_code, 200)
            self.assertFalse(r.json()["online"])
            self.assertEqual(r.json()["error"], "bridge_token_missing")
            r = client.get("/api/dsh-mac/workspaces")
            self.assertEqual(r.status_code, 503)
            self.assertEqual(r.json()["error"], "bridge_token_missing")

    def test_workspaces_directories_files_sessions_models_schedules(self):
        client = self.make()
        with client:
            r = client.get("/api/dsh-mac/workspaces")
            self.assertEqual(r.status_code, 200)
            self.assertEqual(len(r.json()["workspaces"]), 3)
            self.assertFalse(r.json()["workspaces"][1]["exists"])

            r = client.get("/api/dsh-mac/directories", params={"path": "/Users/xuanbo/Projects"})
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["dirs"][0]["name"], "freefall")

            r = client.get("/api/dsh-mac/files", params={"path": "/Users/xuanbo/Projects/a.txt"})
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["content"], "hello")

            # 桥返回 binary_or_too_large 时透传 400 {error}
            r = client.get("/api/dsh-mac/files", params={"path": "/Users/xuanbo/Projects/big.txt"})
            self.assertEqual(r.status_code, 400)
            self.assertEqual(r.json()["error"], "binary_or_too_large")
            r = client.get("/api/dsh-mac/files", params={"path": "/Users/xuanbo/Projects/missing.txt"})
            self.assertEqual(r.status_code, 404)
            self.assertEqual(r.json()["error"], "not_found")

            r = client.get("/api/dsh-mac/sessions", params={"limit": 5})
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["sessions"][0]["id"], "session-1")
            r = client.get("/api/dsh-mac/models")
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["models"][0]["provider"], "volcengine")
            r = client.get("/api/dsh-mac/schedules")
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["items"][0]["source"], "launchd")

    def test_files_download_upload_proxy(self):
        client = self.make()
        with client:
            r = client.get("/api/dsh-mac/files/download",
                           params={"path": "/Users/xuanbo/Projects/a.png"})
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.content, b"\x00\x01PNGDATA")
            self.assertIn("attachment", r.headers.get("content-disposition", ""))

            payload = {"name": "note.txt", "content_base64": base64.b64encode(b"abc").decode()}
            r = client.post("/api/dsh-mac/files/upload", json=payload)
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json(), {"ok": True,
                                        "path": "/Users/xuanbo/Downloads/nexus-inbox/note.txt",
                                        "size": 3})
            self.assertEqual(self.bridge.upload["name"], "note.txt")
            r = client.post("/api/dsh-mac/files/upload",
                            json={"name": "big.bin", "content_base64": "eA=="})
            self.assertEqual(r.status_code, 413)
            self.assertEqual(r.json()["error"], "too_large")

    # ---------- 任务生命周期 + 事件 ----------
    def test_task_lifecycle_events(self):
        events = []

        async def emit(etype, agent, task_id, data):
            events.append({"type": etype, "agent": agent, "task_id": task_id, "data": data})

        self.bridge.add_scripted_task("t1", [
            {"task": {"id": "t1", "title": "输出 MAC_OK", "prompt": "只输出：MAC_OK",
                      "status": "running", "created_at": 1700000000000,
                      "started_at": 1700000000100, "finished_at": None,
                      "cwd": "/Users/xuanbo/Documents/deepseek-harness/default-workspace",
                      "exit_code": None, "output_excerpt": "", "error": None},
             "events": [
                 {"seq": 1, "ts": 1700000000200, "type": "session", "text": "session",
                  "data": {"type": "session", "sessionId": "session-x", "cwd": "/Users/xuanbo/Projects"}},
                 {"seq": 2, "ts": 1700000000300, "type": "status", "text": "turn_start",
                  "data": {"type": "status", "phase": "turn_start", "turn": 1}},
                 {"seq": 3, "ts": 1700000000400, "type": "tool_call", "text": "bash",
                  "data": {"type": "tool_call", "callId": "c1", "tool": "bash",
                           "input": {"command": "pwd"}}},
                 {"seq": 4, "ts": 1700000000500, "type": "tool_result", "text": "completed",
                  "data": {"type": "tool_result", "callId": "c1", "status": "completed",
                           "result": "/tmp"}},
                 {"seq": 5, "ts": 1700000000600, "type": "final", "text": "MAC_OK",
                  "data": {"type": "final", "text": "MAC_OK", "reason": {"kind": "completed"}}},
             ]},
            {"task": {"id": "t1", "title": "输出 MAC_OK", "prompt": "只输出：MAC_OK",
                      "status": "completed", "created_at": 1700000000000,
                      "started_at": 1700000000100, "finished_at": 1700000000700,
                      "cwd": "/Users/xuanbo/Documents/deepseek-harness/default-workspace",
                      "exit_code": 0, "output_excerpt": "MAC_OK", "error": None},
             "events": []},
        ])
        client = self.make(emit_event=emit)
        with client:
            r = client.get("/api/dsh-mac/tasks/t1")
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["task"]["id"], "t1")
            self.assertEqual(r.json()["events"][0]["seq"], 1)

            r = client.post("/api/dsh-mac/tasks",
                            json={"prompt": "只输出：MAC_OK", "timeout": 120})
            self.assertEqual(r.status_code, 200)
            new_task = r.json()["task"]
            self.assertEqual(new_task["id"], "t-new-1")
            self.assertTrue(wait_until(lambda: any(e["type"] == "task.completed" for e in events)))
            # 等待后台轮询把创建任务的 final/completed 写齐
            types = [e["type"] for e in events]
            self.assertEqual(types[0], "task.created")
            self.assertIn("task.stage", types)
            self.assertIn("task.completed", types)
            self.assertIn("task.deliverable", types)
            self.assertTrue(all(e["agent"] == "dsh-mac" for e in events))
            self.assertTrue(all(e["task_id"] == "t-new-1" for e in events))
            self.assertEqual(events[0]["data"]["device"], "mac")
            self.assertEqual(events[0]["data"]["source"], "nexus-dsh-mac")
            self.assertNotIn(TOKEN, json.dumps(events))

        # 直接对脚本任务触发轮询（通过取消接口的启动路径不可用，改用 get_task/list_tasks 验证）
        client2 = self.make(emit_event=emit)
        with client2:
            # t1 未被轮询；通过 cancel 不会启动 poller（task 已终态），这里直接调用模块级 helper
            pass
        tasks = asyncio.run(list_tasks())
        self.assertEqual(tasks[0]["id"], "t1")
        detail = asyncio.run(get_task("t1"))
        self.assertEqual(detail["task"]["status"], "completed")
        self.assertIn("events", detail)

    def test_task_events_from_bridge_emitted_by_poller(self):
        # 用 FakeBridge 预置 t1 脚本，通过创建接口返回 t-new-1 的脚本覆盖已经覆盖；
        # 这里单独验证 t1 的事件映射：先让 bridge 任务列表接口返回 t1，再用一个已存在
        # 的 t1 轮询入口（通过 create 返回 t1）触发。
        events = []

        async def emit(etype, agent, task_id, data):
            events.append({"type": etype, "agent": agent, "task_id": task_id, "data": data})

        bridge = FakeBridge()
        bridge.add_scripted_task("t1", [
            {"task": {"id": "t1", "title": "输出 MAC_OK", "prompt": "只输出：MAC_OK",
                      "status": "running", "created_at": 1700000000000,
                      "started_at": 1700000000100, "finished_at": None,
                      "cwd": "/Users/xuanbo/Documents/deepseek-harness/default-workspace",
                      "exit_code": None, "output_excerpt": "", "error": None},
             "events": [
                 {"seq": 1, "ts": 1700000000200, "type": "session", "text": "session",
                  "data": {"type": "session", "sessionId": "session-x", "cwd": "/Users/xuanbo/Projects"}},
                 {"seq": 2, "ts": 1700000000300, "type": "status", "text": "turn_start",
                  "data": {"type": "status", "phase": "turn_start", "turn": 1}},
                 {"seq": 3, "ts": 1700000000400, "type": "tool_call", "text": "bash",
                  "data": {"type": "tool_call", "callId": "c1", "tool": "bash",
                           "input": {"command": "pwd"}}},
                 {"seq": 4, "ts": 1700000000500, "type": "tool_result", "text": "completed",
                  "data": {"type": "tool_result", "callId": "c1", "status": "completed",
                           "result": "/tmp"}},
                 {"seq": 5, "ts": 1700000000600, "type": "final", "text": "MAC_OK",
                  "data": {"type": "final", "text": "MAC_OK"}},
             ]},
            {"task": {"id": "t1", "title": "输出 MAC_OK", "prompt": "只输出：MAC_OK",
                      "status": "completed", "created_at": 1700000000000,
                      "started_at": 1700000000100, "finished_at": 1700000000700,
                      "cwd": "/Users/xuanbo/Documents/deepseek-harness/default-workspace",
                      "exit_code": 0, "output_excerpt": "MAC_OK", "error": None},
             "events": []},
        ])
        # 让 POST /v2/tasks 返回已有的 t1，触发 poller 观察脚本
        orig_handler = bridge.handler

        def handler(request):
            if request.method == "POST" and request.url.path.endswith("/v2/tasks"):
                with bridge.lock:
                    bridge.calls.append(("POST", "/v2/tasks", []))
                    return httpx.Response(200, json={"task": dict(bridge.tasks["t1"])})
            return orig_handler(request)
        bridge.handler = handler

        client, token_file = make_client(bridge, emit_event=emit)
        self.tmp_files.append(token_file)
        with client:
            r = client.post("/api/dsh-mac/tasks", json={"prompt": "只输出：MAC_OK"})
            self.assertEqual(r.status_code, 200)
            self.assertTrue(wait_until(lambda: any(e["type"] == "task.completed" for e in events)))
        types = [e["type"] for e in events]
        self.assertEqual(types[0], "task.created")
        self.assertIn("task.stage", types)
        self.assertIn("task.tool", types)
        self.assertIn("task.deliverable", types)
        self.assertIn("task.completed", types)
        tool_phases = [e["data"]["phase"] for e in events if e["type"] == "task.tool"]
        self.assertEqual(tool_phases, ["started", "completed"])
        self.assertEqual(events[-1]["data"]["stage"], "已完成")
        self.assertNotIn(TOKEN, json.dumps(events))

    def test_task_failed_and_cancelled_events(self):
        for mode, expected in (("failed", "task.failed"), ("cancelled", "task.cancelled")):
            events = []

            async def emit(etype, agent, task_id, data, _events=events):
                _events.append({"type": etype, "agent": agent, "task_id": task_id, "data": data})

            bridge = FakeBridge()
            tid = "t-" + mode
            if mode == "failed":
                bridge.add_scripted_task(tid, [
                    {"task": {"id": tid, "title": "失败任务", "prompt": "x",
                              "status": "failed", "created_at": 1700000000000,
                              "started_at": 1700000000100, "finished_at": 1700000000200,
                              "cwd": "/Users/xuanbo/Projects", "exit_code": 1,
                              "output_excerpt": "", "error": "boom"},
                     "events": [{"seq": 1, "ts": 1700000000150, "type": "error", "text": "boom",
                                 "data": {"type": "error", "message": "boom"}}]},
                ])
                orig = bridge.handler

                def handler(request, _tid=tid, _orig=orig):
                    if request.method == "POST" and request.url.path.endswith("/v2/tasks"):
                        with bridge.lock:
                            bridge.calls.append(("POST", "/v2/tasks", []))
                            return httpx.Response(200, json={"task": dict(bridge.tasks[_tid])})
                    return _orig(request)
                bridge.handler = handler
                client, token_file = make_client(bridge, emit_event=emit)
                self.tmp_files.append(token_file)
                with client:
                    r = client.post("/api/dsh-mac/tasks", json={"prompt": "x"})
                    self.assertEqual(r.status_code, 200)
                    self.assertTrue(wait_until(lambda: any(e["type"] == expected for e in events)))
                ev = [e for e in events if e["type"] == expected][0]
                self.assertEqual(ev["data"]["reason"], "boom")
                self.assertEqual(ev["data"]["title"], "失败任务")
            else:
                bridge.add_scripted_task(tid, [
                    {"task": {"id": tid, "title": "取消任务", "prompt": "x",
                              "status": "running", "created_at": 1700000000000,
                              "started_at": 1700000000100, "finished_at": None,
                              "cwd": "/Users/xuanbo/Projects", "exit_code": None,
                              "output_excerpt": "", "error": None}, "events": []},
                    {"task": {"id": tid, "title": "取消任务", "prompt": "x",
                              "status": "cancelled", "created_at": 1700000000000,
                              "started_at": 1700000000100, "finished_at": 1700000000200,
                              "cwd": "/Users/xuanbo/Projects", "exit_code": -15,
                              "output_excerpt": "", "error": None}, "events": []},
                ])
                orig = bridge.handler

                def handler(request, _tid=tid, _orig=orig):
                    if request.method == "POST" and request.url.path.endswith("/v2/tasks"):
                        with bridge.lock:
                            bridge.calls.append(("POST", "/v2/tasks", []))
                            return httpx.Response(200, json={"task": dict(bridge.tasks[_tid])})
                    return _orig(request)
                bridge.handler = handler
                client, token_file = make_client(bridge, emit_event=emit, poll_interval=0.05)
                self.tmp_files.append(token_file)
                with client:
                    r = client.post("/api/dsh-mac/tasks", json={"prompt": "x"})
                    self.assertEqual(r.status_code, 200)
                    r = client.post("/api/dsh-mac/tasks/t-cancelled/cancel")
                    self.assertEqual(r.status_code, 200)
                    self.assertTrue(r.json()["ok"])
                    self.assertTrue(wait_until(lambda: any(e["type"] == expected for e in events)))
                ev = [e for e in events if e["type"] == expected][0]
                self.assertEqual(ev["data"]["reason"], "user_cancelled")
                self.assertEqual(ev["data"]["source"], "nexus")

    # ---------- SSE ----------
    def test_sse_stream(self):
        self.bridge.add_scripted_task("t-sse", [
            {"task": {"id": "t-sse", "title": "SSE", "prompt": "x", "status": "running",
                      "created_at": 1, "started_at": 2, "finished_at": None,
                      "cwd": "/Users/xuanbo/Projects", "exit_code": None,
                      "output_excerpt": "", "error": None},
             "events": [{"seq": 1, "ts": 10, "type": "status", "text": "turn_start",
                         "data": {"type": "status", "phase": "turn_start", "turn": 1}},
                        {"seq": 2, "ts": 11, "type": "final", "text": "MAC_OK",
                         "data": {"type": "final", "text": "MAC_OK"}}]},
            {"task": {"id": "t-sse", "title": "SSE", "prompt": "x", "status": "completed",
                      "created_at": 1, "started_at": 2, "finished_at": 3,
                      "cwd": "/Users/xuanbo/Projects", "exit_code": 0,
                      "output_excerpt": "MAC_OK", "error": None},
             "events": []},
        ])
        client = self.make(poll_interval=0.01)
        with client:
            r = client.get("/api/dsh-mac/tasks/t-sse/stream", params={"after": 0})
            self.assertEqual(r.status_code, 200)
            self.assertTrue(r.headers["content-type"].startswith("text/event-stream"))
            body = r.text
            self.assertIn('"type": "event"', body)
            self.assertIn('"type": "done"', body)
            self.assertIn("MAC_OK", body)
            self.assertIn('"seq": 1', body)
        # 不存在的任务：SSE 返回 error 事件
        bridge = FakeBridge()
        client2, token_file = make_client(bridge, poll_interval=0.01)
        self.tmp_files.append(token_file)
        with client2:
            r = client2.get("/api/dsh-mac/tasks/t-missing/stream")
            self.assertEqual(r.status_code, 200)
            self.assertIn('"type": "error"', r.text)

    # ---------- 错误 ----------
    def test_bridge_errors(self):
        orig = self.bridge.handler

        def handler(request):
            if request.url.path.endswith("/v2/files") and "missing" in request.url.query.decode():
                return httpx.Response(404, json={"error": "not_found"})
            if request.url.path.endswith("/v2/models"):
                return httpx.Response(401, json={"error": "unauthorized"})
            if request.url.path.endswith("/v2/schedules"):
                raise httpx.ConnectError("refused")
            if request.url.path.endswith("/v2/files/upload"):
                return httpx.Response(413, json={"error": "too_large"})
            return orig(request)
        self.bridge.handler = handler
        client = self.make()
        with client:
            r = client.post("/api/dsh-mac/tasks", json={"prompt": ""})
            self.assertEqual(r.status_code, 400)
            self.assertEqual(r.json()["error"], "empty_prompt")
            r = client.post("/api/dsh-mac/tasks", json={"prompt": "x", "cwd": "/Users/xuanbo/.ssh"})
            self.assertEqual(r.status_code, 403)
            r = client.get("/api/dsh-mac/models")
            self.assertEqual(r.status_code, 502)
            self.assertEqual(r.json()["error"], "bridge_auth_failed")
            self.assertNotIn(TOKEN, r.text)
            r = client.get("/api/dsh-mac/schedules")
            self.assertEqual(r.status_code, 502)
            self.assertEqual(r.json()["error"], "bridge_unavailable")
            r = client.get("/api/dsh-mac/tasks/bad id")
            self.assertEqual(r.status_code, 400)
            self.assertEqual(r.json()["error"], "bad_task_id")

    def test_status_forced_error(self):
        self.bridge.fail = httpx.ConnectTimeout("timeout")
        client = self.make()
        with client:
            r = client.get("/api/dsh-mac/status")
            self.assertEqual(r.status_code, 200)
            self.assertFalse(r.json()["online"])
            self.assertEqual(r.json()["error"], "bridge_timeout")


if __name__ == "__main__":
    unittest.main()
