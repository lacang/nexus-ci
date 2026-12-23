"""天枢 Nexus 契约冒烟测试（不发模型消息）。
运行：NEXUS_TEST_BASE=http://127.0.0.1:3095/ /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_contract.py -v
需要登录口令文件 /opt/data/.nexus_pass（可用 NEXUS_PASS_FILE 覆盖）。
"""
import os
import unittest
import httpx

BASE = os.environ.get("NEXUS_TEST_BASE", "http://127.0.0.1:3095/").rstrip("/")
PASS_FILE = os.environ.get("NEXUS_PASS_FILE", "/opt/data/.nexus_pass")


def _client():
    return httpx.Client(base_url=BASE, timeout=httpx.Timeout(30, connect=8), trust_env=False)


class NexusContract(unittest.TestCase):
    def test_requires_auth(self):
        with _client() as c:
            self.assertEqual(c.get("/api/agents").status_code, 401)
            self.assertEqual(c.get("/api/tasks").status_code, 401)
            self.assertEqual(c.get("/api/devices").status_code, 401)

    def test_login_and_core_endpoints(self):
        pw = open(PASS_FILE).read().strip()
        with _client() as c:
            r = c.post("/api/login", json={"password": pw})
            self.assertEqual(r.status_code, 200)
            self.assertIn("httponly", r.headers.get("set-cookie", "").lower())
            self.assertEqual(c.get("/api/agents").status_code, 200)
            agents = {a["id"]: a for a in c.get("/api/agents").json()["agents"]}
            self.assertIn("hermes", agents)
            self.assertIn("dsh", agents)
            self.assertIn(agents["codex"]["status"], ("online", "unavailable", "offline"))
            tasks = c.get("/api/tasks").json()
            self.assertIn("active", tasks)
            self.assertIn("scheduled", tasks)
            dev = c.get("/api/devices").json()
            self.assertGreaterEqual(len(dev["devices"]), 4)
            ops = c.get("/api/ops").json()
            self.assertIn("host", ops)
            self.assertIn("usage", ops)
            notes = c.get("/api/notifications").json()
            self.assertIn("items", notes)
            self.assertIn("unread", notes)

    def test_session_listing_and_logout(self):
        pw = open(PASS_FILE).read().strip()
        with _client() as c:
            login = c.post("/api/login", json={"password": pw})
            csrf = login.json().get("csrf", "")
            self.assertTrue(csrf)
            hdr = {"X-Nexus-CSRF": csrf}
            for agent in ("hermes", "dsh"):
                r = c.get(f"/api/agents/{agent}/sessions")
                self.assertEqual(r.status_code, 200, f"{agent} sessions failed")
                self.assertIsInstance(r.json().get("sessions"), list)
            self.assertEqual(c.get("/api/projects").status_code, 200)
            self.assertEqual(c.get("/api/aiops").status_code, 200)
            self.assertEqual(c.get("/api/certificates").status_code, 200)
            self.assertEqual(c.get("/api/version").status_code, 200)
            self.assertEqual(c.get("/api/events/history?limit=5").status_code, 200)
            self.assertIn("events", c.get("/api/events/history?limit=5").json())
            self.assertEqual(c.post("/api/security/unlock", json={"password": pw}).status_code, 403)
            self.assertEqual(c.post("/api/security/unlock", headers=hdr, json={"password": pw}).status_code, 200)
            self.assertEqual(c.post("/api/logout", headers=hdr).status_code, 200)
            self.assertEqual(c.get("/api/agents").status_code, 401)


if __name__ == "__main__":
    unittest.main(verbosity=2)
