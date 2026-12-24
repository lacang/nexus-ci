"""v0.3.1 UX 增强功能测试：附件托管 / 交付物预览 / 会话重命名归档。

运行：
  /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_ux_features.py -v

测试在临时目录、临时端口启动真实的 server.app + features_api.router（--lifespan off，
避免触发生产探针），不读写生产 .state，不调用上游模型。
"""
from __future__ import annotations

import base64
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

import httpx

PROTO = Path(__file__).resolve().parents[1]
PYTHON = os.environ.get("NEXUS_TEST_PYTHON", "/opt/hermes/.venv/bin/python")
PASSWORD = "ux-test-pass-2026"

WRAPPER = """import sys
sys.path.insert(0, {proto!r})
import server
import features_api
server.app.include_router(features_api.init_features(server.STATE))
app = server.app
"""


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


class UxFeaturesTest(unittest.TestCase):
    max_file = 4096
    session_quota = 5000

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="nexus-ux-test-")
        root = Path(cls.tmp.name)
        cls.root = root
        cls.state = root / "state"
        cls.pass_file = root / "pass"
        cls.pass_file.write_text(PASSWORD + "\n", encoding="utf-8")
        (root / "app.py").write_text(WRAPPER.format(proto=str(PROTO)), encoding="utf-8")
        cls.port = _free_port()
        env = os.environ.copy()
        env.update({
            "NEXUS_STATE_DIR": str(cls.state),
            "NEXUS_PASS_FILE": str(cls.pass_file),
            "NEXUS_ATTACH_MAX_BYTES": str(cls.max_file),
            "NEXUS_ATTACH_MAX_SESSION_BYTES": str(cls.session_quota),
            # 指向不可达端口，防止意外触达真实上游
            "NEXUS_DSH_BASE": "http://127.0.0.1:9",
            "NEXUS_HERMES_BASE": "http://127.0.0.1:9",
        })
        cls.proc = subprocess.Popen(
            [PYTHON, "-m", "uvicorn", "app:app", "--host", "127.0.0.1", "--port", str(cls.port), "--lifespan", "off"],
            cwd=str(root), env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )
        cls.base = f"http://127.0.0.1:{cls.port}"
        deadline = time.time() + 15
        last_err = ""
        while time.time() < deadline:
            if cls.proc.poll() is not None:
                out = cls.proc.stdout.read() if cls.proc.stdout else ""
                raise RuntimeError(f"测试服务提前退出：\n{out}")
            try:
                r = httpx.get(cls.base + "/healthz", timeout=1.5, trust_env=False)
                if r.status_code == 200:
                    break
            except Exception as exc:  # noqa: BLE001
                last_err = str(exc)
            time.sleep(0.2)
        else:
            out = cls.proc.stdout.read() if cls.proc.stdout else ""
            raise RuntimeError(f"测试服务未就绪：{last_err}\n{out}")
        cls.client = httpx.Client(base_url=cls.base, timeout=20, trust_env=False)
        r = cls.client.post("/api/login", json={"password": PASSWORD})
        if r.status_code != 200:
            raise RuntimeError(f"登录失败：{r.status_code} {r.text[:200]}")
        cls.csrf = r.json().get("csrf", "")
        cls.hdr = {"X-Nexus-CSRF": cls.csrf}
        assert cls.csrf

    @classmethod
    def tearDownClass(cls):
        try:
            cls.client.close()
        except Exception:
            pass
        if getattr(cls, "proc", None) is not None:
            cls.proc.terminate()
            try:
                cls.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                cls.proc.kill()
                cls.proc.wait(timeout=5)
        cls.tmp.cleanup()

    def _upload(self, agent, sid, name, data, content_type="text/plain", extra=None):
        files = {"file": (name, data, content_type)}
        return self.client.post(
            f"/api/agents/{agent}/sessions/{sid}/attachments",
            headers=self.hdr, files=files, data=extra or {},
        )

    # ---- 鉴权与 CSRF ----
    def test_01_auth_and_csrf(self):
        with httpx.Client(base_url=self.base, timeout=10, trust_env=False) as anon:
            self.assertEqual(anon.get("/api/sessions/overlay").status_code, 401)
            self.assertEqual(anon.get("/api/agents/hermes/sessions/s1/attachments").status_code, 401)
            self.assertEqual(anon.post("/api/agents/hermes/sessions/s1/attachments", files={"file": ("a.txt", b"x", "text/plain")}).status_code, 401)
            self.assertEqual(anon.patch("/api/agents/hermes/sessions/s1/overlay", json={"title": "x"}).status_code, 401)
        # 已登录但缺 CSRF 头的写请求必须 403
        with httpx.Client(base_url=self.base, timeout=10, trust_env=False) as c2:
            r = c2.post("/api/login", json={"password": PASSWORD})
            self.assertEqual(r.status_code, 200)
            r = c2.post("/api/agents/hermes/sessions/s1/attachments", files={"file": ("a.txt", b"x", "text/plain")})
            self.assertEqual(r.status_code, 403)
            self.assertEqual(r.json().get("error"), "csrf_failed")
            r = c2.patch("/api/agents/hermes/sessions/s1/overlay", json={"title": "x"})
            self.assertEqual(r.status_code, 403)

    # ---- 附件：上传 / 白名单 / 路径安全 / 大小 ----
    def test_02_upload_markdown_and_security(self):
        sid = "sess-upload-1"
        raw = b"# \xe4\xba\xa4\xe4\xbb\x98\xe7\x89\xa9\n<script>alert(1)</script>\n"
        r = self._upload("hermes", sid, "notes.md", raw, "text/markdown")
        self.assertEqual(r.status_code, 200, r.text)
        a = r.json()["attachment"]
        self.assertEqual(a["name"], "notes.md")
        self.assertEqual(a["kind"], "markdown")
        self.assertTrue(a["media_type"].startswith("text/markdown"))
        self.assertEqual(a["size"], len(raw))
        self.assertEqual(a["id"].__len__(), 32)
        sp = Path(a["server_path"])
        self.assertTrue(sp.is_file())
        self.assertTrue(str(sp.resolve()).startswith(str((self.state / "attachments").resolve())))
        self.assertEqual(sp.name, a["id"] + ".md")
        self.assertEqual(sp.read_bytes(), raw)
        self.assertEqual(sp.stat().st_mode & 0o777, 0o600)
        meta = sp.parent / "_meta.json"
        self.assertTrue(meta.is_file())
        self.assertEqual(meta.stat().st_mode & 0o777, 0o600)
        self.assertIn(a["ref"], json.dumps(a, ensure_ascii=False))
        self.assertIn(a["id"], a["ref"])

        # 路径遍历文件名：只保留 basename，落盘名仍为随机 id
        r = self._upload("hermes", sid, "../../evil.txt", b"safe content", "text/plain")
        self.assertEqual(r.status_code, 200, r.text)
        evil = r.json()["attachment"]
        self.assertEqual(evil["name"], "evil.txt")
        self.assertFalse((self.root / "evil.txt").exists())
        self.assertFalse((self.state / "evil.txt").exists())
        self.assertEqual(Path(evil["server_path"]).name, evil["id"] + ".txt")

        # 非法类型拒绝
        for bad in ("x.html", "x.svg", "x.js", "x.exe", "x.sh", "x.py", "noext"):
            r = self._upload("hermes", sid, bad, b"<script>alert(1)</script>", "text/html")
            self.assertEqual(r.status_code, 415, f"{bad} 应被拒绝: {r.status_code} {r.text}")
            self.assertEqual(r.json().get("error"), "unsupported_type")
        # 空文件
        r = self._upload("hermes", sid, "empty.txt", b"", "text/plain")
        self.assertEqual(r.status_code, 400)
        # 单文件超限（max=4096）
        r = self._upload("hermes", "sess-big", "big.txt", b"a" * (self.max_file + 1), "text/plain")
        self.assertEqual(r.status_code, 413)
        self.assertEqual(r.json().get("error"), "file_too_large")
        # 会话总量限制（quota=5000）：先传 4000 成功，再传 2000 超总量
        r = self._upload("hermes", sid, "quota1.txt", b"b" * 4000, "text/plain")
        self.assertEqual(r.status_code, 200, r.text)
        r = self._upload("hermes", sid, "quota2.txt", b"c" * 2000, "text/plain")
        self.assertEqual(r.status_code, 413)
        self.assertEqual(r.json().get("error"), "session_quota_exceeded")
        # 非法 agent / 空名称
        r = self._upload("Bad Agent", sid, "a.txt", b"x", "text/plain")
        self.assertEqual(r.status_code, 400)

    def test_03_base64_text_json_and_preview(self):
        sid = "sess-preview-1"
        payload = {"键": "值", "list": [1, 2, 3]}
        b64 = base64.b64encode(json.dumps(payload, ensure_ascii=False).encode()).decode()
        r = self.client.post(
            f"/api/agents/dsh/sessions/{sid}/attachments", headers=self.hdr,
            json={"name": "config.json", "data": b64},
        )
        self.assertEqual(r.status_code, 200, r.text)
        a = r.json()["attachment"]
        self.assertEqual(a["kind"], "json")
        self.assertEqual(a["media_type"].split(";")[0], "application/json")

        r = self.client.get(f"/api/agents/dsh/sessions/{sid}/attachments/{a['id']}/preview")
        self.assertEqual(r.status_code, 200)
        p = r.json()
        self.assertEqual(p["kind"], "json")
        self.assertIn("键", p["text"])
        self.assertEqual(p["truncated"], False)

        # data URL 前缀 + 文本预览
        b64b = base64.b64encode("hello 文本".encode()).decode()
        r = self.client.post(
            f"/api/agents/dsh/sessions/{sid}/attachments", headers=self.hdr,
            json={"name": "hello.txt", "data": "data:text/plain;base64," + b64b},
        )
        self.assertEqual(r.status_code, 200, r.text)
        t = r.json()["attachment"]
        r = self.client.get(f"/api/agents/dsh/sessions/{sid}/attachments/{t['id']}/preview")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["kind"], "text")
        self.assertEqual(r.json()["text"], "hello 文本")

        # 非法 base64
        r = self.client.post(
            f"/api/agents/dsh/sessions/{sid}/attachments", headers=self.hdr,
            json={"name": "bad.txt", "data": "!!!not-base64!!!"},
        )
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json().get("error"), "invalid_base64")

        # 图片：预览返回 inline url，inline 下载是 image/*，普通下载是 attachment
        png = bytes.fromhex(
            "89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c489"
            "0000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082"
        )
        r = self._upload("dsh", sid, "pixel.png", png, "image/png")
        self.assertEqual(r.status_code, 200, r.text)
        im = r.json()["attachment"]
        self.assertEqual(im["kind"], "image")
        r = self.client.get(f"/api/agents/dsh/sessions/{sid}/attachments/{im['id']}/preview")
        self.assertEqual(r.status_code, 200)
        pv = r.json()
        self.assertEqual(pv["kind"], "image")
        self.assertFalse(pv["url"].startswith("/"))
        self.assertTrue(pv["url"].endswith("/download?inline=1"))
        r = self.client.get("/" + pv["url"])
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.headers.get("content-type"), "image/png")
        self.assertIn("inline", r.headers.get("content-disposition", ""))
        self.assertEqual(r.content, png)
        r = self.client.get(hf := f"/api/agents/dsh/sessions/{sid}/attachments/{im['id']}/download")
        self.assertEqual(r.status_code, 200)
        self.assertIn("attachment", r.headers.get("content-disposition", ""))
        self.assertEqual(r.headers.get("x-content-type-options"), "nosniff")
        self.assertIn("sandbox", r.headers.get("content-security-policy", ""))
        self.assertEqual(r.content, png)

        # 列表
        r = self.client.get(f"/api/agents/dsh/sessions/{sid}/attachments")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertEqual(data["count"], 3)
        self.assertEqual(data["total_bytes"], len(base64.b64decode(b64)) + len("hello 文本".encode()) + len(png))
        self.assertIn(".json", data["allowed_extensions"])

        # 删除最后一个
        r = self.client.delete(f"/api/agents/dsh/sessions/{sid}/attachments/{im['id']}", headers=self.hdr)
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.json()["ok"])
        self.assertFalse(Path(im["server_path"]).exists())
        r = self.client.get(f"/api/agents/dsh/sessions/{sid}/attachments/{im['id']}/preview")
        self.assertEqual(r.status_code, 404)
        r = self.client.get(f"/api/agents/dsh/sessions/{sid}/attachments")
        self.assertEqual(r.json()["count"], 2)

    def test_04_session_isolation_and_download_auth(self):
        sid_a, sid_b = "sess-iso-A", "sess-iso-B"
        r = self._upload("hermes", sid_a, "secret.txt", b"only for A", "text/plain")
        self.assertEqual(r.status_code, 200, r.text)
        aid = r.json()["attachment"]["id"]
        # 同智能体不同会话不可读取/删除/预览
        self.assertEqual(self.client.get(f"/api/agents/hermes/sessions/{sid_b}/attachments/{aid}/download").status_code, 404)
        self.assertEqual(self.client.get(f"/api/agents/hermes/sessions/{sid_b}/attachments/{aid}/preview").status_code, 404)
        self.assertEqual(self.client.delete(f"/api/agents/hermes/sessions/{sid_b}/attachments/{aid}", headers=self.hdr).status_code, 404)
        # 跨智能体不可读取
        self.assertEqual(self.client.get(f"/api/agents/dsh/sessions/{sid_a}/attachments/{aid}/download").status_code, 404)
        # B 会话列表为空
        r = self.client.get(f"/api/agents/hermes/sessions/{sid_b}/attachments")
        self.assertEqual(r.json()["count"], 0)
        # 未登录不可下载
        with httpx.Client(base_url=self.base, timeout=10, trust_env=False) as anon:
            self.assertEqual(anon.get(f"/api/agents/hermes/sessions/{sid_a}/attachments/{aid}/download").status_code, 401)
        # 正确会话可下载
        r = self.client.get(f"/api/agents/hermes/sessions/{sid_a}/attachments/{aid}/download")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.content, b"only for A")
        # 路径/ID 非法
        r = self.client.get(f"/api/agents/hermes/sessions/{sid_a}/attachments/../../etc/download")
        self.assertIn(r.status_code, (404, 405, 400))

    # ---- 会话本地覆盖层 ----
    def test_05_overlay_rename_archive_sort_unarchive(self):
        sid1, sid2 = "sess-overlay-alpha", "sess-overlay-beta"
        # 重命名（自动 trim）
        r = self.client.patch(f"/api/agents/hermes/sessions/{sid1}/overlay", headers=self.hdr, json={"title": "  重命名后的会话  "})
        self.assertEqual(r.status_code, 200, r.text)
        ov = r.json()["overlay"]
        self.assertEqual(ov["title"], "重命名后的会话")
        self.assertEqual(ov["archived"], False)
        self.assertIsNone(ov["archived_at"])

        # 归档
        r = self.client.patch(f"/api/agents/hermes/sessions/{sid1}/overlay", headers=self.hdr, json={"archived": True})
        self.assertEqual(r.status_code, 200)
        ov = r.json()["overlay"]
        self.assertTrue(ov["archived"])
        self.assertIsInstance(ov["archived_at"], int)
        self.assertEqual(ov["title"], "重命名后的会话")  # 重命名保留

        # 归档过滤：archived=true 包含，archived=false 不含
        r = self.client.get("/api/sessions/overlay", params={"agent": "hermes", "archived": "true"})
        self.assertEqual(r.status_code, 200)
        ids = [x["session_id"] for x in r.json()["items"]]
        self.assertIn(sid1, ids)
        r = self.client.get("/api/sessions/overlay", params={"agent": "hermes", "archived": "false"})
        self.assertNotIn(sid1, [x["session_id"] for x in r.json()["items"]])

        # 取消归档（不删除记录）
        r = self.client.patch(f"/api/agents/hermes/sessions/{sid1}/overlay", headers=self.hdr, json={"archived": False})
        self.assertEqual(r.status_code, 200)
        ov = r.json()["overlay"]
        self.assertFalse(ov["archived"])
        self.assertIsNone(ov["archived_at"])
        self.assertEqual(ov["title"], "重命名后的会话")

        # 第二个会话 + 排序（updated_at 倒序）
        time.sleep(0.01)
        r = self.client.patch(f"/api/agents/hermes/sessions/{sid2}/overlay", headers=self.hdr, json={"title": "Beta 会话"})
        self.assertEqual(r.status_code, 200)
        r = self.client.get("/api/sessions/overlay", params={"agent": "hermes"})
        items = r.json()["items"]
        self.assertGreaterEqual(len(items), 2)
        self.assertEqual(items[0]["session_id"], sid2)
        self.assertEqual(items[1]["session_id"], sid1)
        self.assertEqual(set(r.json().keys()), {"items", "count", "source"})

        # 便捷接口：POST rename / archive / unarchive
        r = self.client.post(f"/api/agents/dsh/sessions/sess-alias/rename", headers=self.hdr, json={"title": "别名重命名"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["overlay"]["title"], "别名重命名")
        r = self.client.post(f"/api/agents/dsh/sessions/sess-alias/archive", headers=self.hdr)
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.json()["overlay"]["archived"])
        r = self.client.post(f"/api/agents/dsh/sessions/sess-alias/unarchive", headers=self.hdr)
        self.assertEqual(r.status_code, 200)
        self.assertFalse(r.json()["overlay"]["archived"])

        # 校验错误
        self.assertEqual(self.client.patch(f"/api/agents/hermes/sessions/{sid1}/overlay", headers=self.hdr, json={"title": "   "}).status_code, 400)
        self.assertEqual(self.client.patch(f"/api/agents/hermes/sessions/{sid1}/overlay", headers=self.hdr, json={"title": "x" * 81}).status_code, 400)
        self.assertEqual(self.client.patch(f"/api/agents/hermes/sessions/{sid1}/overlay", headers=self.hdr, json={"archived": "yes"}).status_code, 400)
        self.assertEqual(self.client.patch(f"/api/agents/hermes/sessions/{sid1}/overlay", headers=self.hdr, json={}).status_code, 400)
        self.assertEqual(self.client.patch("/api/agents/Bad!/sessions/s1/overlay", headers=self.hdr, json={"title": "x"}).status_code, 400)

        # 持久化文件：权限 600，包含覆盖层记录，未创建/修改任何上游文件
        f = self.state / "session_overlay.json"
        self.assertTrue(f.is_file())
        self.assertEqual(f.stat().st_mode & 0o777, 0o600)
        raw = json.loads(f.read_text(encoding="utf-8"))
        self.assertIn(f"hermes:{sid1}", raw["sessions"])
        self.assertEqual(raw["sessions"][f"hermes:{sid1}"]["title"], "重命名后的会话")
        # 归档会话记录仍在磁盘（未被丢弃）
        self.assertIn(f"hermes:{sid1}", raw["sessions"])

        # 删除覆盖层
        r = self.client.delete(f"/api/agents/hermes/sessions/{sid1}/overlay", headers=self.hdr)
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.json()["removed"])
        r = self.client.get("/api/sessions/overlay", params={"agent": "hermes"})
        self.assertNotIn(sid1, [x["session_id"] for x in r.json()["items"]])

    # ---- 前端静态资源已接线（v0.4 新 PWA；旧 DOM 已重构）----
    def test_06_frontend_hooks_served(self):
        r = self.client.get("/")
        self.assertEqual(r.status_code, 200)
        html = r.text
        self.assertIn('id="attachInput"', html)
        self.assertIn('id="engineBtn"', html)
        self.assertIn('id="dotStatus"', html)
        self.assertIn(".md", html)
        r = self.client.get("/static/app.js")
        self.assertEqual(r.status_code, 200)
        js = r.text
        for marker in ("uploadAttachment", "openAttachmentPreview", "createModelSession", "createDotSession",
                       "createCodexSession", "attentionCardHtml", "devicePanelPath", "connectEvents"):
            self.assertIn(marker, js, f"app.js 缺少 {marker}")
        r = self.client.get("/static/styles.css")
        self.assertEqual(r.status_code, 200)
        self.assertIn(".preview-pane", r.text)
        self.assertIn(".attach-preview", r.text)


if __name__ == "__main__":
    unittest.main(verbosity=2)
