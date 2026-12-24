"""v0.4 模型供应商与普通聊天接口测试（离线假上游）。

运行：
  /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_providers_api.py -v

说明：
- 使用临时 state 目录，替换预置凭据路径为临时假密钥，绝不触碰真实 key。
- 起本地假 OpenAI 兼容上游（/models、/chat/completions SSE）与本地 uvicorn 实例，
  覆盖 providers CRUD、test/sync、key 不外泄、会话、SSE、reasoning_content、stop、失败错误。
"""
from __future__ import annotations

import json
import os
import socket
import sqlite3
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

import httpx

PROTO = Path(__file__).resolve().parents[1]
if str(PROTO) not in sys.path:
    sys.path.insert(0, str(PROTO))

import providers_api  # noqa: E402
from fastapi import FastAPI, HTTPException, Request  # noqa: E402
import uvicorn  # noqa: E402

FAKE_DEEPSEEK_KEY = "fake-deepseek-key-1234"
FAKE_HUNYUAN_KEY = "fake-hunyuan-key-5678"
FAKE_DOUBAO_KEY = "fake-doubao-key-9012"
CUSTOM_KEY = "sk-custom-secret-ABCD"
SYNC_KEY = "sk-sync-secret-EFGH"
FAIL_KEY = "sk-fail-secret-XYZ1"


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


class FakeUpstreamHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, fmt: str, *args: Any) -> None:  # noqa: A003
        return

    def _read_body(self) -> bytes:
        try:
            n = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            n = 0
        return self.rfile.read(n) if n > 0 else b""

    def _json(self, status: int, obj: Any) -> None:
        data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
        self.wfile.flush()

    def _record(self, method: str, body: Any = None) -> None:
        rec = {
            "method": method,
            "path": self.path,
            "auth": self.headers.get("Authorization"),
            "body": body,
        }
        with self.server.records_lock:  # type: ignore[attr-defined]
            self.server.records.append(rec)  # type: ignore[attr-defined]

    def do_GET(self) -> None:  # noqa: N802
        self._record("GET")
        auth = self.headers.get("Authorization") or ""
        if self.path.startswith("/bad/"):
            self._json(500, {"error": {"message": f"models failed auth={auth}"}})
            return
        if not auth.startswith("Bearer "):
            self._json(401, {"error": {"message": "missing key"}})
            return
        self._json(200, {"object": "list", "data": [{"id": "fake-model-a"}, {"id": "fake-model-b"}]})

    def do_POST(self) -> None:  # noqa: N802
        raw = self._read_body()
        try:
            body = json.loads(raw.decode("utf-8")) if raw else None
        except Exception:
            body = None
        self._record("POST", body)
        auth = self.headers.get("Authorization") or ""

        if self.path.startswith("/fail/"):
            self._json(500, {"error": {"message": f"upstream failed; header={auth}"}})
            return

        if not self.path.endswith("/chat/completions"):
            self._json(404, {"error": {"message": "not found"}})
            return

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()

        def emit(payload: Any) -> None:
            line = "data: " + (payload if isinstance(payload, str) else json.dumps(payload, ensure_ascii=False)) + "\n\n"
            self.wfile.write(line.encode("utf-8"))
            self.wfile.flush()

        try:
            if self.path.startswith("/slow/"):
                emit({"choices": [{"delta": {"content": "慢"}}]})
                for i in range(100):
                    time.sleep(0.08)
                    emit({"choices": [{"delta": {"content": str(i)}}]})
                emit("[DONE]")
                return
            emit({"choices": [{"delta": {"reasoning_content": "先想一下"}}]})
            emit({"choices": [{"delta": {"content": "你"}}]})
            emit({"choices": [{"delta": {"content": "好"}}]})
            emit({"choices": [], "usage": {"prompt_tokens": 5, "completion_tokens": 2, "total_tokens": 7}})
            emit("[DONE]")
        except (BrokenPipeError, ConnectionResetError, OSError):
            return


class ProvidersApiTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.tmp = tempfile.TemporaryDirectory(prefix="nexus-providers-test-")
        root = Path(cls.tmp.name)
        cls.root = root
        cls.state_dir = root / "state"
        cls.env_file = root / "fake.env"
        cls.env_file.write_text(f"DEEPSEEK_API_KEY={FAKE_DEEPSEEK_KEY}\n", encoding="utf-8")
        cls.hy_file = root / "hunyuan_key"
        cls.hy_file.write_text(FAKE_HUNYUAN_KEY + "\n", encoding="utf-8")
        cls.ark_file = root / "ark_key"
        cls.ark_file.write_text(FAKE_DOUBAO_KEY + "\n", encoding="utf-8")

        # 保存并隔离真实环境变量与预置凭据路径
        cls._saved_attrs = {
            "ENV_FILE": providers_api.ENV_FILE,
            "PRESET_KEY_FILES": providers_api.PRESET_KEY_FILES,
        }
        cls._saved_env = {k: os.environ.get(k) for k in ("DEEPSEEK_API_KEY", "OPENAI_API_KEY", "XAI_API_KEY")}
        for k in ("DEEPSEEK_API_KEY", "OPENAI_API_KEY", "XAI_API_KEY"):
            os.environ.pop(k, None)
        providers_api.ENV_FILE = cls.env_file
        providers_api.PRESET_KEY_FILES = {"hunyuan": cls.hy_file, "doubao": cls.ark_file}

        # 假上游
        cls.upstream = ThreadingHTTPServer(("127.0.0.1", 0), FakeUpstreamHandler)
        cls.upstream.daemon_threads = True  # type: ignore[attr-defined]
        cls.upstream.records = []  # type: ignore[attr-defined]
        cls.upstream.records_lock = threading.Lock()  # type: ignore[attr-defined]
        cls.up_port = cls.upstream.server_address[1]
        cls.up_base = f"http://127.0.0.1:{cls.up_port}"
        cls.up_thread = threading.Thread(target=cls.upstream.serve_forever, daemon=True)
        cls.up_thread.start()

        async def auth_dep(request: Request) -> None:
            if request.headers.get("x-test-auth") != "ok":
                raise HTTPException(status_code=401, detail="未登录或登录已过期")

        cls.router = providers_api.build_router(
            cls.state_dir,
            auth_dependency=auth_dep,
            auto_refresh=False,
            model_timeout=2.0,
        )
        cls.service = cls.router.providers_service  # type: ignore[attr-defined]

        app = FastAPI()

        @app.get("/healthz")
        async def healthz() -> dict[str, bool]:
            return {"ok": True}

        app.include_router(cls.router)
        cls.app = app
        cls.port = _free_port()
        cls.server = uvicorn.Server(
            uvicorn.Config(app, host="127.0.0.1", port=cls.port, log_level="error", lifespan="off")
        )
        cls.srv_thread = threading.Thread(target=cls.server.run, daemon=True)
        cls.srv_thread.start()
        cls.base = f"http://127.0.0.1:{cls.port}"
        deadline = time.time() + 8
        ready = False
        while time.time() < deadline:
            try:
                r = httpx.get(cls.base + "/healthz", timeout=1.0, trust_env=False)
                if r.status_code == 200:
                    ready = True
                    break
            except Exception:
                time.sleep(0.05)
        if not ready:
            raise RuntimeError("测试 uvicorn 未启动")
        cls.client = httpx.Client(
            base_url=cls.base,
            headers={"X-Test-Auth": "ok"},
            timeout=httpx.Timeout(20.0, connect=3.0),
            trust_env=False,
        )

    @classmethod
    def tearDownClass(cls) -> None:
        try:
            cls.client.close()
        except Exception:
            pass
        cls.server.should_exit = True
        cls.srv_thread.join(timeout=4)
        cls.upstream.shutdown()
        cls.upstream.server_close()
        providers_api.ENV_FILE = cls._saved_attrs["ENV_FILE"]
        providers_api.PRESET_KEY_FILES = cls._saved_attrs["PRESET_KEY_FILES"]
        for k, v in cls._saved_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        cls.tmp.cleanup()

    # ---- helpers ---------------------------------------------------------
    def _create_custom(
        self,
        pid: str,
        *,
        name: str | None = None,
        path: str = "/v1",
        key: str | None = CUSTOM_KEY,
        models: list[str] | None = None,
        selected: str | None = None,
    ) -> dict[str, Any]:
        payload: dict[str, Any] = {
            "id": pid,
            "name": name or f"测试 {pid}",
            "base_url": self.up_base + path,
            "models": ["test-model"] if models is None else models,
        }
        if key is not None:
            payload["api_key"] = key
        if selected is not None:
            payload["selected_model"] = selected
        r = self.client.post("/api/providers", json=payload)
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()["provider"]

    def _create_session(self, pid: str, model: str | None = None, title: str | None = None) -> dict[str, Any]:
        body: dict[str, Any] = {"provider": pid}
        if model is not None:
            body["model"] = model
        if title is not None:
            body["title"] = title
        r = self.client.post("/api/chat/sessions", json=body)
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()["session"]

    def _collect_sse(self, sid: str, body: dict[str, Any]) -> tuple[list[dict[str, Any]], str]:
        events: list[dict[str, Any]] = []
        raw_parts: list[str] = []
        with self.client.stream("POST", f"/api/chat/sessions/{sid}/messages", json=body) as resp:
            self.assertEqual(resp.status_code, 200, f"SSE HTTP {resp.status_code}")
            self.assertTrue(resp.headers.get("content-type", "").startswith("text/event-stream"))
            for line in resp.iter_lines():
                raw_parts.append(line)
                if line.startswith("data:"):
                    events.append(json.loads(line[5:].strip()))
        return events, "\n".join(raw_parts)

    def _last_record(self, method: str = "POST", prefix: str = "") -> dict[str, Any]:
        with self.upstream.records_lock:  # type: ignore[attr-defined]
            recs = list(self.upstream.records)  # type: ignore[attr-defined]
        for rec in reversed(recs):
            if rec["method"] == method and rec["path"].startswith(prefix):
                return rec
        self.fail(f"未找到上游记录 {method} {prefix}")

    # ---- tests -----------------------------------------------------------
    def test_01_list_providers_and_no_key_leak(self) -> None:
        r = self.client.get("/api/providers")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertEqual(data["presets"], ["deepseek", "hunyuan", "doubao", "openai", "grok"])
        providers = {p["id"]: p for p in data["providers"]}
        for pid in data["presets"]:
            self.assertIn(pid, providers)
        ds = providers["deepseek"]
        self.assertEqual(ds["name"], "DeepSeek")
        self.assertEqual(ds["kind"], "openai_compatible")
        self.assertTrue(ds["configured"])
        self.assertEqual(ds["key_source"], "file")
        self.assertEqual(ds["key_hint"], "…1234")
        self.assertFalse(ds["custom"])
        self.assertTrue(ds["enabled"])
        self.assertIn("deepseek-flash", ds["models"])
        self.assertIsNone(ds["test"])
        hy = providers["hunyuan"]
        self.assertTrue(hy["configured"])
        self.assertEqual(hy["key_hint"], "…5678")
        self.assertIn("hy4-flash", hy["models"])
        db = providers["doubao"]
        self.assertTrue(db["configured"])
        self.assertEqual(db["key_hint"], "…9012")
        self.assertTrue(any(m.startswith("doubao-seed-") for m in db["models"]))
        for pid in ("openai", "grok"):
            p = providers[pid]
            self.assertFalse(p["configured"])
            self.assertEqual(p["key_source"], "none")
            self.assertEqual(p["key_hint"], "")
        # 任何 key 明文不得出现（含 key_hint 以外片段）
        self.assertNotIn(FAKE_DEEPSEEK_KEY, r.text)
        self.assertNotIn(FAKE_HUNYUAN_KEY, r.text)
        self.assertNotIn(FAKE_DOUBAO_KEY, r.text)
        for p in data["providers"]:
            self.assertNotIn("api_key", p)
            self.assertEqual(
                set(p.keys()),
                {
                    "id", "name", "kind", "base_url", "configured", "key_source", "key_hint",
                    "models", "selected_model", "enabled", "custom", "test", "note",
                },
            )

    def test_02_create_validate_and_update_custom(self) -> None:
        # 无效输入
        self.assertEqual(self.client.post("/api/providers", json={"name": "x", "base_url": "ftp://a"}).status_code, 400)
        self.assertEqual(
            self.client.post("/api/providers", json={"name": "x", "base_url": "http://u:p@127.0.0.1/v1"}).status_code,
            400,
        )
        self.assertEqual(
            self.client.post("/api/providers", json={"id": "BAD ID", "name": "x", "base_url": self.up_base}).status_code,
            400,
        )
        p = self._create_custom("my-custom", key=CUSTOM_KEY, models=["m1", "m2"], selected="m2")
        self.assertEqual(p["id"], "my-custom")
        self.assertTrue(p["custom"])
        self.assertTrue(p["configured"])
        self.assertEqual(p["key_source"], "stored")
        self.assertEqual(p["key_hint"], "…ABCD")
        self.assertEqual(p["models"], ["m1", "m2"])
        self.assertEqual(p["selected_model"], "m2")
        self.assertNotIn(CUSTOM_KEY, json.dumps(p))
        # 重复 id
        dup = self.client.post(
            "/api/providers",
            json={"id": "my-custom", "name": "dup", "base_url": self.up_base + "/v1"},
        )
        self.assertEqual(dup.status_code, 409)
        # 自动生成 id
        r = self.client.post(
            "/api/providers",
            json={"name": "自动ID", "base_url": self.up_base + "/v1", "models": ["auto-m"]},
        )
        self.assertEqual(r.status_code, 200)
        auto = r.json()["provider"]
        self.assertTrue(auto["id"].startswith("custom-"))
        self.assertEqual(auto["models"], ["auto-m"])
        self.assertFalse(auto["configured"])
        self.assertEqual(auto["key_hint"], "")
        self.assertEqual(self.client.delete(f"/api/providers/{auto['id']}").status_code, 200)

        # PATCH：api_key 省略不改；改名称/模型/选中/禁用
        r = self.client.patch(
            "/api/providers/my-custom",
            json={"name": "改名", "models": ["m2", "m3"], "selected_model": "m3", "enabled": False},
        )
        self.assertEqual(r.status_code, 200, r.text)
        upd = r.json()["provider"]
        self.assertEqual(upd["name"], "改名")
        self.assertEqual(upd["models"], ["m2", "m3"])
        self.assertEqual(upd["selected_model"], "m3")
        self.assertFalse(upd["enabled"])
        self.assertTrue(upd["configured"])
        self.assertEqual(upd["key_hint"], "…ABCD")
        # 空字符串删除 key
        r = self.client.patch("/api/providers/my-custom", json={"api_key": ""})
        upd = r.json()["provider"]
        self.assertFalse(upd["configured"])
        self.assertEqual(upd["key_source"], "none")
        self.assertEqual(upd["key_hint"], "")
        # 重新写入 key
        r = self.client.patch("/api/providers/my-custom", json={"api_key": SYNC_KEY, "enabled": True})
        upd = r.json()["provider"]
        self.assertTrue(upd["configured"])
        self.assertEqual(upd["key_hint"], "…EFGH")
        self.assertNotIn(SYNC_KEY, r.text)
        # 预置供应商 PATCH 名称/模型后仍可读取，且不会把文件 key 写回文件
        r = self.client.patch("/api/providers/deepseek", json={"selected_model": "deepseek-v4-pro"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["provider"]["selected_model"], "deepseek-v4-pro")
        self.assertEqual(r.json()["provider"]["key_source"], "file")
        self.assertNotIn(FAKE_DEEPSEEK_KEY, r.text)
        stored = json.loads((self.state_dir / "providers.json").read_text(encoding="utf-8"))
        self.assertNotIn(FAKE_DEEPSEEK_KEY, json.dumps(stored))
        self.assertNotIn(FAKE_HUNYUAN_KEY, json.dumps(stored))
        # 不存在的供应商
        self.assertEqual(self.client.patch("/api/providers/nope", json={"name": "x"}).status_code, 404)
        # 清理
        self.assertEqual(self.client.delete("/api/providers/my-custom").status_code, 200)

    def test_03_provider_test_sync_and_failure(self) -> None:
        p = self._create_custom("sync-p", path="/v1", key=SYNC_KEY, models=["old-model"])
        self.assertEqual(p["models"], ["old-model"])
        # 真实 test（假上游）
        r = self.client.post("/api/providers/sync-p/test")
        self.assertEqual(r.status_code, 200, r.text)
        res = r.json()
        self.assertTrue(res["ok"])
        self.assertEqual(res["models"], ["fake-model-a", "fake-model-b"])
        self.assertIsNone(res["error"])
        self.assertGreaterEqual(res["latency_ms"], 0)
        self.assertNotIn(SYNC_KEY, r.text)
        rec = self._last_record("GET", "/v1/models")
        self.assertEqual(rec["auth"], f"Bearer {SYNC_KEY}")
        # test 不改 models
        prov = {x["id"]: x for x in self.client.get("/api/providers").json()["providers"]}["sync-p"]
        self.assertEqual(prov["models"], ["old-model"])
        self.assertTrue(prov["test"]["ok"])
        self.assertIsNone(prov["test"]["error"])
        # sync-models 写回 models 并修正 selected_model
        r = self.client.post("/api/providers/sync-p/sync-models")
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(r.json()["models"], ["fake-model-a", "fake-model-b"])
        prov = {x["id"]: x for x in self.client.get("/api/providers").json()["providers"]}["sync-p"]
        self.assertEqual(prov["models"], ["fake-model-a", "fake-model-b"])
        self.assertEqual(prov["selected_model"], "fake-model-a")
        # 无 key
        self._create_custom("nokey-p", key=None)
        r = self.client.post("/api/providers/nokey-p/test")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["ok"], False)
        self.assertEqual(r.json()["error"], "未配置 API Key")
        prov = {x["id"]: x for x in self.client.get("/api/providers").json()["providers"]}["nokey-p"]
        self.assertFalse(prov["test"]["ok"])
        self.assertEqual(prov["test"]["error"], "未配置 API Key")
        # 上游 500 且回显 key：error 必须脱敏，test 状态持久化失败
        self._create_custom("bad-p", path="/bad/v1", key=FAIL_KEY)
        r = self.client.post("/api/providers/bad-p/test")
        self.assertEqual(r.status_code, 200)
        res = r.json()
        self.assertFalse(res["ok"])
        self.assertEqual(res["models"], [])
        self.assertIn("HTTP 500", res["error"])
        self.assertNotIn(FAIL_KEY, r.text)
        prov = {x["id"]: x for x in self.client.get("/api/providers").json()["providers"]}["bad-p"]
        self.assertFalse(prov["test"]["ok"])
        self.assertNotIn(FAIL_KEY, json.dumps(prov))
        stored = json.loads((self.state_dir / "providers.json").read_text(encoding="utf-8"))
        self.assertNotIn(FAIL_KEY, json.dumps(stored["providers"]["bad-p"]["test"]))
        # 不存在 id
        self.assertEqual(self.client.post("/api/providers/nope/test").status_code, 404)
        for pid in ("sync-p", "nokey-p", "bad-p"):
            self.client.delete(f"/api/providers/{pid}")

    def test_04_delete_provider_rules(self) -> None:
        self.assertEqual(self.client.delete("/api/providers/deepseek").status_code, 400)
        self.assertEqual(self.client.delete("/api/providers/no-such").status_code, 404)
        self._create_custom("del-p", key="sk-del-key-1234")
        r = self.client.delete("/api/providers/del-p")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json(), {"ok": True})
        ids = [p["id"] for p in self.client.get("/api/providers").json()["providers"]]
        self.assertNotIn("del-p", ids)
        self.assertEqual(self.client.delete("/api/providers/del-p").status_code, 404)

    def test_05_chat_sessions_crud(self) -> None:
        self._create_custom("chat-p", path="/v1", key=CUSTOM_KEY, models=["cm1", "cm2"], selected="cm2")
        s = self._create_session("chat-p")
        self.assertTrue(s["id"])
        self.assertEqual(s["provider"], "chat-p")
        self.assertEqual(s["title"], "新对话")
        self.assertEqual(s["model"], "cm2")
        self.assertEqual(s["message_count"], 0)
        self.assertGreater(s["created_at"], 1_000_000_000_000)
        s2 = self._create_session("chat-p", model="cm1", title="另一个")
        self.assertEqual(s2["model"], "cm1")
        self.assertEqual(s2["title"], "另一个")
        # 列表过滤
        r = self.client.get("/api/chat/sessions", params={"provider": "chat-p"})
        self.assertEqual(r.status_code, 200)
        sess = r.json()["sessions"]
        self.assertEqual({x["id"] for x in sess}, {s["id"], s2["id"]})
        for x in sess:
            self.assertEqual(x["provider"], "chat-p")
        all_sess = self.client.get("/api/chat/sessions").json()["sessions"]
        self.assertTrue(all("provider" in x for x in all_sess))
        # PATCH 标题/模型
        r = self.client.patch(f"/api/chat/sessions/{s['id']}", json={"title": "改名", "model": "cm1"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["session"]["title"], "改名")
        self.assertEqual(r.json()["session"]["model"], "cm1")
        # GET 会话
        r = self.client.get(f"/api/chat/sessions/{s['id']}")
        self.assertEqual(r.status_code, 200)
        bundle = r.json()
        self.assertEqual(bundle["session"]["id"], s["id"])
        self.assertEqual(bundle["messages"], [])
        self.assertEqual(bundle["usage"], {"input": 0, "output": 0, "total": 0})
        self.assertEqual(self.client.patch(f"/api/chat/sessions/{s['id']}", json={"title": ""}).status_code, 400)
        # DELETE
        self.assertEqual(self.client.delete(f"/api/chat/sessions/{s2['id']}").json(), {"ok": True})
        self.assertEqual(self.client.get(f"/api/chat/sessions/{s2['id']}").status_code, 404)
        self.assertEqual(self.client.delete(f"/api/chat/sessions/{s2['id']}").status_code, 404)
        self.assertEqual(self.client.patch("/api/chat/sessions/nope", json={"title": "x"}).status_code, 404)
        self.assertEqual(self.client.post("/api/chat/sessions", json={"provider": "nope"}).status_code, 404)
        self.assertEqual(self.client.delete(f"/api/chat/sessions/{s['id']}").status_code, 200)
        self.client.delete("/api/providers/chat-p")

    def test_06_chat_sse_success_reasoning_context(self) -> None:
        self._create_custom("stream-p", path="/v1", key=CUSTOM_KEY, models=["sm1"], selected="sm1")
        s = self._create_session("stream-p")
        img_b64 = "iVBORw0KGgo="  # 仅用于验证 base64/data URL 透传
        body = {
            "text": "你好",
            "system": "你是测试助手",
            "images": [{"media_type": "image/png", "data": img_b64}],
            "max_tokens": 16,
        }
        events, raw = self._collect_sse(s["id"], body)
        self.assertNotIn(CUSTOM_KEY, raw)
        types = [e["type"] for e in events]
        self.assertEqual(types[0], "status")
        self.assertEqual(events[0]["stage"], "正在连接 测试 stream-p")
        self.assertIn("delta", types)
        self.assertEqual(types[-1], "done")
        deltas = [e for e in events if e["type"] == "delta"]
        self.assertTrue(any(e.get("reasoning") and e["text"] == "先想一下" for e in deltas))
        plain = "".join(e["text"] for e in deltas if not e.get("reasoning"))
        self.assertEqual(plain, "你好")
        done = events[-1]
        self.assertEqual(done["message"]["role"], "assistant")
        self.assertEqual(done["message"]["content"], "你好")
        self.assertEqual(done["message"]["model"], "sm1")
        self.assertEqual(done["usage"], {"input": 5, "output": 2, "total": 7})
        # 上游请求体：system、图片 data URL、max_tokens、stream=True
        rec = self._last_record("POST", "/v1/chat/completions")
        up_body = rec["body"]
        self.assertEqual(rec["auth"], f"Bearer {CUSTOM_KEY}")
        self.assertTrue(up_body["stream"])
        self.assertEqual(up_body["model"], "sm1")
        self.assertEqual(up_body["max_tokens"], 16)
        self.assertEqual(up_body["messages"][0], {"role": "system", "content": "你是测试助手"})
        last = up_body["messages"][-1]
        self.assertEqual(last["role"], "user")
        self.assertEqual(last["content"][0], {"type": "text", "text": "你好"})
        self.assertEqual(
            last["content"][1],
            {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{img_b64}"}},
        )
        # 持久化消息与 usage
        bundle = self.client.get(f"/api/chat/sessions/{s['id']}").json()
        msgs = bundle["messages"]
        self.assertEqual([m["role"] for m in msgs], ["user", "assistant"])
        self.assertEqual(msgs[0]["content"], "你好")
        self.assertEqual(msgs[1]["content"], "你好")
        self.assertEqual(msgs[1]["usage"], {"input": 5, "output": 2, "total": 7})
        self.assertEqual(bundle["session"]["message_count"], 2)
        self.assertEqual(bundle["usage"], {"input": 5, "output": 2, "total": 7})
        # 第二轮带上上一轮上下文
        events2, raw2 = self._collect_sse(s["id"], {"text": "继续"})
        self.assertEqual(events2[-1]["type"], "done")
        rec2 = self._last_record("POST", "/v1/chat/completions")
        roles = [m["role"] for m in rec2["body"]["messages"]]
        self.assertEqual(roles, ["user", "assistant", "user"])
        self.assertEqual(rec2["body"]["messages"][-1]["content"], "继续")
        self.assertNotIn("max_tokens", rec2["body"])
        # 非法输入
        r = self.client.post(f"/api/chat/sessions/{s['id']}/messages", json={"text": "  "})
        self.assertEqual(r.status_code, 400)
        r = self.client.post(
            f"/api/chat/sessions/{s['id']}/messages",
            json={"text": "x", "images": [{"media_type": "text/plain", "data": "aGk="}]},
        )
        self.assertEqual(r.status_code, 400)
        r = self.client.post(
            f"/api/chat/sessions/{s['id']}/messages",
            json={"text": "x", "images": [{"media_type": "image/png", "data": "!!!notbase64"}]},
        )
        self.assertEqual(r.status_code, 400)
        self.assertEqual(self.client.post("/api/chat/sessions/nope/messages", json={"text": "x"}).status_code, 404)
        self.client.delete(f"/api/chat/sessions/{s['id']}")
        self.client.delete("/api/providers/stream-p")

    def test_07_chat_sse_failure_saves_error_no_reply(self) -> None:
        self._create_custom("fail-p", path="/fail/v1", key=FAIL_KEY, models=["fm1"])
        s = self._create_session("fail-p")
        events, raw = self._collect_sse(s["id"], {"text": "触发失败"})
        self.assertNotIn(FAIL_KEY, raw)
        self.assertNotIn("Bearer " + FAIL_KEY, raw)
        types = [e["type"] for e in events]
        self.assertEqual(types[0], "status")
        self.assertEqual(types[-1], "error")
        self.assertNotIn("done", types)
        self.assertIn("HTTP 500", events[-1]["message"])
        # 不伪造 assistant 可见回复，仅保存 user 消息
        bundle = self.client.get(f"/api/chat/sessions/{s['id']}").json()
        self.assertEqual([m["role"] for m in bundle["messages"]], ["user"])
        self.assertEqual(bundle["messages"][0]["content"], "触发失败")
        self.assertEqual(bundle["session"]["message_count"], 1)
        self.assertEqual(bundle["usage"], {"input": 0, "output": 0, "total": 0})
        # 错误状态确实落库且脱敏
        conn = sqlite3.connect(str(self.state_dir / "chat.db"))
        try:
            rows = conn.execute(
                "SELECT role, content, status, error FROM messages WHERE session_id=? AND role='assistant'",
                (s["id"],),
            ).fetchall()
        finally:
            conn.close()
        self.assertEqual(len(rows), 1)
        role, content, status, error = rows[0]
        self.assertEqual(role, "assistant")
        self.assertEqual(content, "")
        self.assertEqual(status, "error")
        self.assertTrue(error)
        self.assertIn("HTTP 500", error)
        self.assertNotIn(FAIL_KEY, error)
        # 失败后会话仍可继续
        self.client.delete(f"/api/chat/sessions/{s['id']}")
        self.client.delete("/api/providers/fail-p")

    def test_08_chat_no_key_error(self) -> None:
        self._create_custom("nokey-chat", path="/v1", key=None, models=["nm1"])
        s = self._create_session("nokey-chat")
        events, raw = self._collect_sse(s["id"], {"text": "hi"})
        self.assertEqual(events[0]["type"], "status")
        self.assertEqual(events[-1]["type"], "error")
        self.assertEqual(events[-1]["message"], "未配置 API Key")
        self.assertNotIn("done", [e["type"] for e in events])
        bundle = self.client.get(f"/api/chat/sessions/{s['id']}").json()
        self.assertEqual([m["role"] for m in bundle["messages"]], ["user"])
        self.client.delete(f"/api/chat/sessions/{s['id']}")
        self.client.delete("/api/providers/nokey-chat")

    def test_09_chat_stop(self) -> None:
        self._create_custom("slow-p", path="/slow/v1", key=CUSTOM_KEY, models=["slow-m"])
        s = self._create_session("slow-p")
        events: list[dict[str, Any]] = []
        raw_parts: list[str] = []
        first_delta = threading.Event()
        stream_error: list[BaseException] = []

        def consume() -> None:
            try:
                with httpx.Client(
                    base_url=self.base,
                    headers={"X-Test-Auth": "ok"},
                    timeout=httpx.Timeout(10.0, connect=3.0),
                    trust_env=False,
                ) as c:
                    with c.stream("POST", f"/api/chat/sessions/{s['id']}/messages", json={"text": "慢慢说"}) as resp:
                        for line in resp.iter_lines():
                            raw_parts.append(line)
                            if line.startswith("data:"):
                                ev = json.loads(line[5:].strip())
                                events.append(ev)
                                if ev.get("type") == "delta":
                                    first_delta.set()
            except BaseException as exc:  # noqa: BLE001
                stream_error.append(exc)

        t = threading.Thread(target=consume, daemon=True)
        t.start()
        self.assertTrue(first_delta.wait(timeout=5), "未收到首个 delta")
        t0 = time.monotonic()
        r = self.client.post(f"/api/chat/sessions/{s['id']}/stop")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json(), {"ok": True})
        t.join(timeout=4)
        self.assertFalse(t.is_alive(), "stop 后流未在 4s 内结束")
        self.assertLess(time.monotonic() - t0, 3.5)
        self.assertFalse(stream_error, stream_error)
        self.assertTrue(events)
        self.assertEqual(events[-1]["type"] in ("done", "error"), True)
        # 已输出的第一段是真实前缀，不伪造后续 token
        deltas = [e for e in events if e["type"] == "delta"]
        self.assertEqual(deltas[0]["text"], "慢")
        self.assertLess(len(deltas), 10)
        # 无活动流时 stop 仍返回 ok
        self.assertEqual(self.client.post(f"/api/chat/sessions/{s['id']}/stop").json(), {"ok": True})
        # 停止后会话不再标记为生成中，可继续发起（这里只验证不会 409：用失败上游另配）
        self.client.delete(f"/api/chat/sessions/{s['id']}")
        self.client.delete("/api/providers/slow-p")

    def test_10_context_limit_and_truncation(self) -> None:
        prior = [
            {"role": "user" if i % 2 == 0 else "assistant", "content": f"消息{i}"}
            for i in range(30)
        ]
        msgs = self.service.build_upstream_messages(
            system="系统提示",
            prior=prior,
            current_text="当前",
            images=[],
        )
        # system + 最近 23 条历史 + 当前 user = 25
        self.assertEqual(len(msgs), 25)
        self.assertEqual(msgs[0], {"role": "system", "content": "系统提示"})
        self.assertEqual(msgs[1]["content"], "消息7")
        self.assertEqual(msgs[-2]["content"], "消息29")
        self.assertEqual(msgs[-1], {"role": "user", "content": "当前"})
        # token 截断：预算调小后只保留最近内容，单条过长会被截断
        old_tokens = providers_api._CONTEXT_TOKENS
        try:
            providers_api._CONTEXT_TOKENS = 600
            huge_prior = [
                {"role": "user", "content": "旧" * 5000},
                {"role": "assistant", "content": "新" * 50},
            ]
            msgs2 = self.service.build_upstream_messages(
                system="",
                prior=huge_prior,
                current_text="现在" * 2000,
                images=[],
            )
            # 当前消息必须保留但被截断
            self.assertEqual(msgs2[-1]["role"], "user")
            self.assertIn("已截断", msgs2[-1]["content"])
            self.assertLess(len(msgs2[-1]["content"]), 5000)
            # 历史被预算截断，不会把 5000 字全部塞入
            self.assertLessEqual(len(msgs2), 3)
            total = sum(providers_api._estimate_tokens(str(m["content"])) for m in msgs2)
            self.assertLess(total, 5000)
        finally:
            providers_api._CONTEXT_TOKENS = old_tokens

    def test_11_auth_and_state_permissions(self) -> None:
        with httpx.Client(base_url=self.base, timeout=5.0, trust_env=False) as c:
            self.assertEqual(c.get("/api/providers").status_code, 401)
            self.assertEqual(
                c.post("/api/providers", json={"name": "x", "base_url": "http://127.0.0.1/v1"}).status_code,
                401,
            )
            self.assertEqual(c.get("/api/chat/sessions").status_code, 401)
            self.assertEqual(c.post("/api/chat/sessions", json={"provider": "deepseek"}).status_code, 401)
        # providers.json 0600 且不含预置明文 key
        pfile = self.state_dir / "providers.json"
        self.assertTrue(pfile.exists())
        self.assertEqual(pfile.stat().st_mode & 0o777, 0o600)
        text = pfile.read_text(encoding="utf-8")
        self.assertNotIn(FAKE_DEEPSEEK_KEY, text)
        self.assertNotIn(FAKE_HUNYUAN_KEY, text)
        self.assertNotIn(FAKE_DOUBAO_KEY, text)
        # chat.db WAL 模式，messages 含 role/content/ts/model/tokens
        conn = sqlite3.connect(str(self.state_dir / "chat.db"))
        try:
            mode = conn.execute("PRAGMA journal_mode").fetchone()[0]
            self.assertEqual(str(mode).lower(), "wal")
            cols = {r[1] for r in conn.execute("PRAGMA table_info(messages)").fetchall()}
            for col in ("role", "content", "ts", "model", "tokens"):
                self.assertIn(col, cols)
        finally:
            conn.close()

    def test_12_auto_refresh_caches_models(self) -> None:
        # 用独立 state，临时屏蔽预置凭据，避免真实网络请求
        old_env_file = providers_api.ENV_FILE
        old_files = providers_api.PRESET_KEY_FILES
        old_env = {k: os.environ.get(k) for k in ("DEEPSEEK_API_KEY", "OPENAI_API_KEY", "XAI_API_KEY")}
        try:
            providers_api.ENV_FILE = self.root / "empty.env"
            providers_api.PRESET_KEY_FILES = {"hunyuan": self.root / "empty1", "doubao": self.root / "empty2"}
            for k in old_env:
                os.environ.pop(k, None)
            with tempfile.TemporaryDirectory(prefix="nexus-providers-auto-") as td:
                svc = providers_api.ProviderService(td, auto_refresh=True, model_timeout=1.5)
                svc.create_provider({
                    "id": "auto-p",
                    "name": "auto",
                    "base_url": self.up_base + "/v1",
                    "api_key": SYNC_KEY,
                    "models": ["placeholder"],
                })
                listed = svc.list_providers(trigger_refresh=True)
                self.assertEqual({p["id"]: p for p in listed}["auto-p"]["models"], ["placeholder"])
                deadline = time.time() + 3
                updated: dict[str, Any] | None = None
                while time.time() < deadline:
                    cur = {p["id"]: p for p in svc.list_providers(trigger_refresh=False)}
                    if cur["auto-p"]["models"] == ["fake-model-a", "fake-model-b"]:
                        updated = cur["auto-p"]
                        break
                    time.sleep(0.05)
                self.assertIsNotNone(updated, "后台刷新未写入模型缓存")
                assert updated is not None
                self.assertTrue(updated["test"]["ok"])
                self.assertEqual(updated["selected_model"], "fake-model-a")
        finally:
            providers_api.ENV_FILE = old_env_file
            providers_api.PRESET_KEY_FILES = old_files
            for k, v in old_env.items():
                if v is None:
                    os.environ.pop(k, None)
                else:
                    os.environ[k] = v


if __name__ == "__main__":
    unittest.main(verbosity=2)
