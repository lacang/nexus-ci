#!/usr/bin/env python3
"""天枢 Nexus v0.4 真实接口验收（只读 + 极小真实对话；不执行破坏性动作）。

用法：
  NEXUS_BASE=http://127.0.0.1:3095 /opt/hermes/.venv/bin/python scripts/acceptance_v04.py
  NEXUS_BASE=https://120.53.91.20:8082/nexus /opt/hermes/.venv/bin/python scripts/acceptance_v04.py
输出：results/acceptance_v04.json（不写任何密钥）。
"""
from __future__ import annotations

import asyncio
import json
import os
import sys
import time
from pathlib import Path
from typing import Any

import httpx

ROOT = Path(__file__).resolve().parent.parent
BASE = os.environ.get("NEXUS_BASE", "http://127.0.0.1:3095").rstrip("/")
PASS_FILE = Path(os.environ.get("NEXUS_PASS_FILE", "/opt/data/.nexus_pass"))
OUT = Path(os.environ.get("NEXUS_ACCEPTANCE_OUT", str(ROOT / "results" / "acceptance_v04.json")))
TIMEOUT = float(os.environ.get("NEXUS_ACCEPTANCE_TIMEOUT", "35"))


def _secret_values() -> list[str]:
    vals: list[str] = []
    try:
        for line in Path("/opt/data/.env").read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.startswith("DEEPSEEK_API_KEY=") or line.startswith("OPENAI_API_KEY=") or line.startswith("XAI_API_KEY="):
                v = line.split("=", 1)[1].strip().strip('"').strip("'")
                if len(v) >= 8:
                    vals.append(v)
    except Exception:
        pass
    for f in ("/opt/data/.ark_key", "/opt/data/.hunyuan_key", "/opt/data/.ark_ds4vf_key"):
        try:
            v = Path(f).read_text(encoding="utf-8").strip()
            if len(v) >= 8:
                vals.append(v)
        except Exception:
            pass
    return vals


class Client:
    def __init__(self, base: str):
        self.base = base
        self.c = httpx.AsyncClient(base_url=base, trust_env=False, timeout=TIMEOUT, verify=False, follow_redirects=True)
        self.csrf: str | None = None
        self.cookie: str | None = None
        self.results: dict[str, Any] = {}
        self.fail: list[str] = []
        self.secret_hits: list[str] = []
        self.secrets = _secret_values()

    def check(self, name: str, cond: bool, detail: Any = None):
        self.results[name] = {"ok": bool(cond), "detail": detail}
        if not cond:
            self.fail.append(name)

    async def login(self, password: str):
        r = await self.c.post("/api/login", json={"password": password})
        self.check("login", r.status_code == 200 and r.json().get("ok"), {"status": r.status_code})
        if r.status_code == 200:
            self.csrf = r.json().get("csrf")
            self.cookie = self.c.cookies.get("nexus_session")
        return r

    def _scan(self, name: str, text: str):
        for v in self.secrets:
            if v and v in text:
                self.secret_hits.append(name)

    async def get(self, path: str, timeout: float | None = None, expect: int = 200) -> tuple[Any, int]:
        r = await self.c.get(path, timeout=timeout or TIMEOUT)
        self._scan(path, r.text)
        try:
            data = r.json()
        except Exception:
            data = r.text[:200]
        return data, r.status_code

    async def post(self, path: str, json_body: dict[str, Any] | None = None, timeout: float | None = None) -> tuple[Any, int]:
        headers = {"X-Nexus-CSRF": self.csrf} if self.csrf else {}
        r = await self.c.post(path, json=json_body or {}, headers=headers, timeout=timeout or TIMEOUT)
        self._scan(path, r.text)
        try:
            data = r.json()
        except Exception:
            data = r.text[:200]
        return data, r.status_code

    async def patch(self, path: str, json_body: dict[str, Any], timeout: float | None = None) -> tuple[Any, int]:
        headers = {"X-Nexus-CSRF": self.csrf} if self.csrf else {}
        r = await self.c.patch(path, json=json_body, headers=headers, timeout=timeout or TIMEOUT)
        self._scan(path, r.text)
        try:
            data = r.json()
        except Exception:
            data = r.text[:200]
        return data, r.status_code

    async def delete(self, path: str) -> tuple[Any, int]:
        headers = {"X-Nexus-CSRF": self.csrf} if self.csrf else {}
        r = await self.c.delete(path, headers=headers)
        self._scan(path, r.text)
        try:
            data = r.json()
        except Exception:
            data = r.text[:200]
        return data, r.status_code

    async def stream_chat(self, sid: str, text: str, timeout: float = 90.0) -> list[dict[str, Any]]:
        events: list[dict[str, Any]] = []
        headers = {"X-Nexus-CSRF": self.csrf} if self.csrf else {}
        async with self.c.stream("POST", f"/api/chat/sessions/{sid}/messages", json={"text": text}, headers=headers, timeout=timeout) as r:
            if r.status_code != 200:
                body = await r.aread()
                return [{"type": "http_error", "status": r.status_code, "body": body.decode("utf-8", "replace")[:200]}]
            async for line in r.aiter_lines():
                if not line.startswith("data:"):
                    continue
                try:
                    ev = json.loads(line[5:].strip() or "{}")
                except Exception:
                    continue
                events.append(ev)
        return events


async def main() -> int:
    password = PASS_FILE.read_text(encoding="utf-8").strip()
    cli = Client(BASE)
    t0 = time.time()
    try:
        await cli.login(password)

        # 未鉴权访问新接口必须 401
        anon = httpx.AsyncClient(base_url=BASE, trust_env=False, timeout=15, verify=False, follow_redirects=True)
        unauth = {}
        for p in ("/api/providers", "/api/chat/sessions", "/api/dot/status", "/api/dsh-server/status",
                  "/api/dsh-mac/status", "/api/codex/status", "/api/tasks/v2", "/api/projects/v2",
                  "/api/devices/server/panel", "/api/ops/incidents", "/api/attention", "/api/core/snapshot"):
            try:
                rr = await anon.get(p)
                unauth[p] = rr.status_code
            except Exception:
                unauth[p] = None
        await anon.aclose()
        cli.check("unauth_401", all(v == 401 for v in unauth.values()), unauth)

        # 1) 供应商
        prov, code = await cli.get("/api/providers")
        pend = {p["id"]: p for p in (prov or {}).get("providers", [])} if isinstance(prov, dict) else {}
        cli.check("providers_list", code == 200 and all(k in pend for k in ("deepseek", "hunyuan", "doubao", "openai", "grok")),
                  {k: {"configured": v.get("configured"), "models": len(v.get("models") or [])} for k, v in pend.items()})
        cli.check("providers_configured", all(pend.get(k, {}).get("configured") for k in ("deepseek", "hunyuan", "doubao")), None)
        cli.check("providers_openai_grok_unconfigured", not pend.get("openai", {}).get("configured") and not pend.get("grok", {}).get("configured"), None)
        for pid in ("deepseek", "hunyuan", "doubao"):
            t, c = await cli.post(f"/api/providers/{pid}/test", timeout=30)
            cli.check(f"provider_test_{pid}", c == 200 and bool(t.get("ok")) and len(t.get("models") or []) > 0,
                      {"ok": t.get("ok"), "models": len(t.get("models") or []), "latency_ms": t.get("latency_ms"), "error": t.get("error")})

        # 2) 真实流式对话（混元 + 豆包，极小 prompt）+ 会话独立与模型切换
        for pid, model in (("hunyuan", "hy4-flash"), ("doubao", "doubao-seed-2-2-turbo-261215")):
            cs, cc = await cli.post("/api/chat/sessions", {"provider": pid, "model": model, "title": f"v04-accept-{pid}"})
            sid = (cs.get("session") or {}).get("id") if isinstance(cs, dict) else None
            if cc != 200 or not sid:
                cli.check(f"chat_{pid}", False, {"status": cc, "body": str(cs)[:150]})
                continue
            events = await cli.stream_chat(sid, "只回复：OK")
            deltas = "".join(e.get("text") or "" for e in events if e.get("type") == "delta")
            done = next((e for e in events if e.get("type") == "done"), None)
            err = next((e for e in events if e.get("type") == "error"), None)
            stored, sc = await cli.get(f"/api/chat/sessions/{sid}")
            msgs = (stored or {}).get("messages") if isinstance(stored, dict) else []
            cli.check(f"chat_{pid}", sc == 200 and bool(done) and "OK" in (deltas + str((done or {}).get("message", {}).get("content", ""))),
                      {"events": len(events), "delta_chars": len(deltas), "done_usage": (done or {}).get("usage"), "error": (err or {}).get("message"), "stored_messages": len(msgs)})
            # 切换模型
            other = "hy4" if pid == "hunyuan" else "doubao-seed-2-1-lite-260915"
            pt, pc = await cli.patch(f"/api/chat/sessions/{sid}", {"model": other, "title": "v04-accept-renamed"})
            cli.check(f"chat_{pid}_model_switch", pc == 200 and ((pt.get("session") or {}).get("model") == other), {"status": pc, "model": (pt.get("session") or {}).get("model") if isinstance(pt, dict) else None})
            dd, dc = await cli.delete(f"/api/chat/sessions/{sid}")
            cli.check(f"chat_{pid}_cleanup", dc == 200, {"status": dc})

        # 3) Dot
        import pathlib as _pl
        dot, code = await cli.get("/api/dot/status", timeout=20)
        cli.check("dot_status", code == 200 and bool(dot.get("online")) and bool(dot.get("session_id")),
                  {"online": dot.get("online") if isinstance(dot, dict) else None, "session": (dot or {}).get("session_id")})
        mem, code = await cli.get("/api/dot/memory", timeout=15)
        facts = sum(len(f.get("facts") or []) for f in (mem or {}).get("files", [])) if isinstance(mem, dict) else 0
        cli.check("dot_memory", code == 200 and facts > 0 and [f.get("name") for f in mem.get("files", [])][:2] == ["USER.md", "MEMORY.md"], {"facts": facts})
        br, code = await cli.get("/api/dot/briefing", timeout=25)
        cli.check("dot_briefing", code == 200 and isinstance(br.get("items"), list) and "summary" in br,
                  {"items": len((br or {}).get("items") or []), "summary": (br or {}).get("summary")})

        # 4) DSH Server
        ds, code = await cli.get("/api/dsh-server/status")
        cli.check("dsh_server_status", code == 200 and bool(ds.get("online")), {"online": ds.get("online") if isinstance(ds, dict) else None, "plugin": (ds or {}).get("plugin_version")})
        ws, code = await cli.get("/api/dsh-server/workspaces")
        workspaces = (ws or {}).get("workspaces") or []
        cli.check("dsh_server_workspaces", code == 200 and len(workspaces) > 0, {"count": len(workspaces)})
        dr, code = await cli.get("/api/dsh-server/directories?path=/opt/data/workspace")
        cli.check("dsh_server_directories", code == 200 and len((dr or {}).get("dirs") or []) > 0, {"dirs": len((dr or {}).get("dirs") or []), "files": len((dr or {}).get("files") or [])})
        fl, code = await cli.get("/api/dsh-server/files?path=/opt/data/nexus/README.md")
        cli.check("dsh_server_files", code == 200 and "天枢 Nexus" in (fl or {}).get("content", ""), {"size": (fl or {}).get("size")})
        fd, code = await cli.get("/api/dsh-server/files?path=/opt/data/.env")
        cli.check("dsh_server_file_protected", code in (403, 400), {"status": code})
        md, code = await cli.get("/api/dsh-server/models", timeout=25)
        model_count = (md or {}).get("count") if isinstance(md, dict) else 0
        cli.check("dsh_server_models", code == 200 and (model_count or 0) > 0, {"count": model_count, "default": (md or {}).get("default")})
        sc, code = await cli.get("/api/dsh-server/schedules")
        cli.check("dsh_server_schedules", code == 200 and len((sc or {}).get("items") or []) > 0, {"items": len((sc or {}).get("items") or [])})
        if workspaces:
            try:
                # 优先取已持久化工作区里的会话（usage/config 对休眠或未落盘的新会话可能 404）
                cand_ids = []
                for w in workspaces:
                    for sid in (w.get("session_ids") or [])[:2]:
                        if sid and sid not in cand_ids:
                            cand_ids.append(sid)
                if not cand_ids:
                    sess, _ = await cli.get("/api/agents/dsh/sessions?limit=5")
                    if isinstance(sess, dict):
                        cand_ids = [s.get("id") for s in (sess.get("sessions") or []) if isinstance(s, dict) and s.get("id")][:3]
                cfg_ok = usage_ok = None
                for first_sid in cand_ids:
                    cfg, code = await cli.get(f"/api/dsh-server/sessions/{first_sid}/config")
                    cfg_ok = code == 200 and isinstance((cfg or {}).get("config"), dict)
                    us, ucode = await cli.get(f"/api/dsh-server/usage?sessionId={first_sid}")
                    usage_ok = ucode == 200 and (us or {}).get("usage") is not None
                    if cfg_ok and usage_ok:
                        break
                cli.check("dsh_server_session_config", bool(cfg_ok), {"candidates": len(cand_ids)})
                cli.check("dsh_server_usage", bool(usage_ok), {"candidates": len(cand_ids)})
            except Exception as exc:  # noqa: BLE001
                cli.check("dsh_server_session_extra", False, str(exc)[:120])

        # 5) DSH Mac
        dm, code = await cli.get("/api/dsh-mac/status", timeout=30)
        cli.check("dsh_mac_status", code == 200 and bool(dm.get("online")), {"online": dm.get("online") if isinstance(dm, dict) else None, "bridge": (dm or {}).get("bridge")})
        wm, code = await cli.get("/api/dsh-mac/workspaces", timeout=20)
        cli.check("dsh_mac_workspaces", code == 200 and len((wm or {}).get("workspaces") or []) > 0, {"count": len((wm or {}).get("workspaces") or [])})
        dmr, code = await cli.get("/api/dsh-mac/directories?path=/Users/xuanbo/Projects", timeout=25)
        cli.check("dsh_mac_directories", code == 200 and (dmr or {}).get("path") == "/Users/xuanbo/Projects", {"dirs": len((dmr or {}).get("dirs") or [])})
        tm, code = await cli.get("/api/dsh-mac/tasks", timeout=25)
        mtasks = (tm or {}).get("tasks") or [] if isinstance(tm, dict) else []
        cli.check("dsh_mac_tasks", code == 200 and isinstance(mtasks, list) and len(mtasks) >= 1, {"count": len(mtasks), "sample_status": mtasks[0].get("status") if mtasks else None})
        sm, code = await cli.get("/api/dsh-mac/sessions", timeout=25)
        cli.check("dsh_mac_sessions", code == 200 and len(((sm or {}).get("sessions")) or []) > 0, {"count": len(((sm or {}).get("sessions")) or [])})
        sched, code = await cli.get("/api/dsh-mac/schedules", timeout=25)
        cli.check("dsh_mac_schedules", code == 200 and len((sched or {}).get("items") or []) > 0, {"count": len((sched or {}).get("items") or [])})
        mm, code = await cli.get("/api/dsh-mac/models", timeout=25)
        cli.check("dsh_mac_models", code == 200, {"models": len((mm or {}).get("models") or []), "default": (mm or {}).get("default")})

        # 6) Codex
        cxs, code = await cli.get("/api/codex/status", timeout=30)
        cli.check("codex_status", code == 200 and bool(cxs.get("online")), {"online": cxs.get("online") if isinstance(cxs, dict) else None, "version": (cxs or {}).get("version"), "auth": (cxs or {}).get("auth")})
        cxl, code = await cli.get("/api/codex/sessions", timeout=35)
        cli.check("codex_sessions", code == 200 and isinstance((cxl or {}).get("sessions"), list), {"count": len((cxl or {}).get("sessions") or [])})

        # 7) 任务中心 v2
        tv, code = await cli.get("/api/tasks/v2", timeout=30)
        tasks = (tv or {}).get("tasks") or [] if isinstance(tv, dict) else []
        scheduled = (tv or {}).get("scheduled") or [] if isinstance(tv, dict) else []
        history = (tv or {}).get("history") or [] if isinstance(tv, dict) else []
        agents_seen = sorted(set(t.get("agent") for t in tasks + scheduled + history if t.get("agent")))
        cli.check("tasks_v2", code == 200 and (len(tasks) + len(scheduled) + len(history)) > 0,
                  {"active": len(tasks), "scheduled": len(scheduled), "history": len(history), "agents": agents_seen, "errors": (tv or {}).get("errors")})
        cli.check("tasks_v2_sources", "dsh-mac" in agents_seen, {"agents": agents_seen})
        cli.check("tasks_v2_fields", all(all(k in t for k in ("id", "agent", "device", "title", "stage", "status", "goal", "actions", "completed", "results", "blockers", "consumption", "next_plan", "deliverables", "can_stop")) for t in (tasks[:3] + history[:3])), None)
        if tasks:
            t0item = tasks[0]
            td, code = await cli.get(f"/api/tasks/v2/{t0item['agent']}/{t0item['id']}", timeout=30)
            cli.check("tasks_v2_detail", code == 200 and isinstance((td or {}).get("task"), dict), {"status": code})

        # 8) 工程中心 v2
        pv, code = await cli.get("/api/projects/v2", timeout=20)
        projs = {p["id"]: p for p in ((pv or {}).get("projects") or [])} if isinstance(pv, dict) else {}
        needed = ["nexus", "guanxin", "qintianjian", "taiyi", "life-record"]
        cli.check("projects_v2", code == 200 and all(k in projs for k in needed), {"count": len(projs), "missing": [k for k in needed if k not in projs]})
        bad_evidence = []
        for pid in needed:
            p = projs.get(pid) or {}
            for field in ("goal", "capabilities", "assets", "outcomes", "issues", "next_actions"):
                if field not in p:
                    bad_evidence.append(f"{pid}:{field}")
            for ev in p.get("evidence") or []:
                path = ev.get("path") if isinstance(ev, dict) else None
                if isinstance(path, str) and path.startswith("/") and not Path(path).exists():
                    bad_evidence.append(f"{pid}:{path}")
        cli.check("projects_v2_evidence", not bad_evidence, {"bad": bad_evidence[:10]})
        pd, code = await cli.get("/api/projects/v2/nexus")
        cli.check("projects_v2_detail", code == 200 and isinstance((pd or {}).get("project"), dict), {"status": code})

        # 9) 设备中心
        sp, code = await cli.get("/api/devices/server/panel", timeout=35)
        cli.check("device_server_panel", code == 200 and bool(sp.get("online")) and len(sp.get("containers") or []) > 0 and isinstance(sp.get("metrics", {}).get("memory", {}).get("total"), (int, float)),
                  {"online": sp.get("online") if isinstance(sp, dict) else None, "containers": len((sp or {}).get("containers") or []), "services": len((sp or {}).get("services") or []), "api_health": len((sp or {}).get("api_health") or [])})
        if sp.get("containers"):
            cname = sp["containers"][0].get("name")
            lg, code = await cli.get(f"/api/devices/server/containers/{cname}/logs?tail=20", timeout=25)
            cli.check("device_server_logs", code == 200 and "logs" in (lg or {}), {"container": cname, "chars": len(str((lg or {}).get("logs") or ""))})
        mp, code = await cli.get("/api/devices/mac/panel", timeout=35)
        cli.check("device_mac_panel", code == 200 and bool(mp.get("online")) and bool(mp.get("hostname")),
                  {"online": mp.get("online") if isinstance(mp, dict) else None, "host": (mp or {}).get("hostname"), "projects": len((mp or {}).get("projects") or []), "error": (mp or {}).get("error")})
        if mp.get("online"):
            mf, code = await cli.get("/api/devices/mac/directories?path=/Users/xuanbo/Projects", timeout=25)
            cli.check("device_mac_files", code == 200 and isinstance((mf or {}).get("dirs"), list), {"dirs": len((mf or {}).get("dirs") or [])})
            mf2, code = await cli.get("/api/devices/mac/files?path=/Users/xuanbo/.ssh/config", timeout=20)
            cli.check("device_mac_file_protected", code in (403, 400), {"status": code})
        for dev in ("zero", "mitv", "c152", "p4x"):
            dp, code = await cli.get(f"/api/devices/{dev}/panel", timeout=25)
            ddev = (dp or {}).get("device") if isinstance(dp, dict) else None
            cli.check(f"device_{dev}_panel", code == 200 and isinstance(ddev, dict) and isinstance(ddev.get("capabilities"), list),
                      {"online": (ddev or {}).get("online"), "capabilities": len((ddev or {}).get("capabilities") or [])})

        # 10) 运维 / 消息
        inc, code = await cli.get("/api/ops/incidents", timeout=25)
        incidents = (inc or {}).get("incidents") or [] if isinstance(inc, dict) else []
        openi = [i for i in incidents if i.get("status") != "resolved"]
        cli.check("ops_incidents", code == 200 and len(incidents) > 0 and len((inc or {}).get("workflows") or []) > 0, {"incidents": len(incidents), "open": len(openi), "workflows": len((inc or {}).get("workflows") or [])})
        six_ok = True
        if openi:
            oi = openi[0]
            six_ok = all(oi.get(k) not in (None, "") for k in ("what_happened", "impact")) and all(k in oi for k in ("resolved", "actions", "need_user", "how_to_handle", "target"))
            cli.check("incident_six_answers", six_ok, {k: oi.get(k) for k in ("id", "resolved", "need_user", "how_to_handle")})
        att, code = await cli.get("/api/attention", timeout=25)
        cli.check("attention", code == 200 and isinstance((att or {}).get("items"), list) and (att or {}).get("count") == len((att or {}).get("items") or []),
                  {"count": (att or {}).get("count"), "quiet": (att or {}).get("quiet")})
        nt, code = await cli.get("/api/notifications", timeout=20)
        n_items = (nt or {}).get("items") or []
        has_target = all(isinstance(i.get("target"), dict) for i in n_items[:5]) if n_items else True
        cli.check("notifications_targets", code == 200 and has_target, {"unread": (nt or {}).get("unread"), "items": len(n_items)})

        # 11) 统一快照
        snap, code = await cli.get("/api/core/snapshot", timeout=35)
        keys = ("server_time", "version", "agents", "providers", "dot", "tasks", "projects_summary", "devices_summary", "attention", "notifications_unread")
        cli.check("core_snapshot", code == 200 and all(k in (snap or {}) for k in keys),
                  {"keys_ok": [k for k in keys if k not in (snap or {})] == [], "tasks_active": len(((snap or {}).get("tasks") or {}).get("active") or []),
                   "projects": len((snap or {}).get("projects_summary") or []), "devices": len((snap or {}).get("devices_summary") or [])})

        # 12) 版本
        ver, code = await cli.get("/api/version")
        cli.check("version", code == 200 and bool(ver.get("latest")), {"latest": (ver or {}).get("latest"), "build": (ver or {}).get("build")})

        # 13) 密钥不外泄（扫描全部响应文本）
        cli.check("no_secret_leak", len(cli.secret_hits) == 0, {"hits": cli.secret_hits[:5]})

        # 汇总
        passed = sum(1 for v in cli.results.values() if v["ok"])
        total = len(cli.results)
        out = {
            "module": "acceptance_v04",
            "base": BASE,
            "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
            "elapsed_sec": round(time.time() - t0, 2),
            "pass": len(cli.fail) == 0,
            "passed": passed,
            "total": total,
            "failed": cli.fail,
            "checks": cli.results,
        }
        OUT.parent.mkdir(parents=True, exist_ok=True)
        OUT.write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding="utf-8")
        print(json.dumps({"pass": out["pass"], "passed": passed, "total": total, "failed": cli.fail, "elapsed_sec": out["elapsed_sec"], "out": str(OUT)}, ensure_ascii=False))
        return 0 if out["pass"] else 1
    finally:
        await cli.c.aclose()


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
