"""Zero taskd -> Nexus 统一事件总线适配器测试。

运行：
    /opt/hermes/.venv/bin/python -m unittest prototype/tests/test_zero_bus.py -v

覆盖：
- 归一化（事件类型/字段/时间戳/结果交付物）
- 去重（重复全量扫描/二次同步）
- seq 单调与回放（after/limit/agent/task_id）
- 真实 taskd SQLite 格式读取
- FastAPI 路由（/api/zero/tasks、/api/zero/sync、/api/zero/events、鉴权依赖）
- 真实生产 taskd Unix socket（可用时；不可用时 skip 并写明原因，离线夹具仍全跑）
"""
from __future__ import annotations

import asyncio
import json
import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path

PROTOTYPE_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PROTOTYPE_DIR))

from adapters.zero_bus import (  # noqa: E402
    AGENT,
    FixtureSource,
    SqliteZeroSource,
    TaskdSocketSource,
    ZeroBusService,
    ZeroTaskNotFound,
    make_router,
    normalize_event,
    normalize_task,
    replay_events,
    run_sync_loop,
    sync_once,
)

PROD_SOCKET = Path("/opt/data/tianshu-task.sock")


def _task(
    task_id: str,
    state: str,
    title: str,
    created_at: float,
    result_text: str = "",
    error: str | None = None,
    updated_at: float | None = None,
) -> dict:
    return {
        "id": task_id,
        "origin": "voice",
        "device_id": None,
        "conversation_session_id": "tianshu:voice:main",
        "hermes_run_id": f"run_{task_id}",
        "title": title,
        "level": "C",
        "state": state,
        "progress": state,
        "result_text": result_text,
        "error": error,
        "created_at": created_at,
        "updated_at": updated_at or created_at + 5,
        "heartbeat_at": updated_at or created_at + 5,
        "cancel_requested": 0,
        "delivered": 0,
        "speak_pending": 0,
        "idempotency_key": f"idem_{task_id}",
        "origin_utterance_id": None,
        "attempt": 1,
        "session_id": None,
        "prompt": f"夹具提示：{title}",
        "context_snapshot": None,
    }


def _event(seq: int, task_id: str, etype: str, payload: dict, created_at: float) -> dict:
    return {
        "seq": seq,
        "task_id": task_id,
        "type": etype,
        "payload": payload,
        "created_at": created_at,
        "delivered_at": None,
    }


def fixture_tasks() -> list[dict]:
    return [
        _task("task_1001", "done", "夹具任务A", 1700000000.0, result_text="夹具结果A"),
        _task("task_1002", "cancelled", "夹具任务B", 1700000100.0, error="cancelled"),
        _task("task_1003", "failed", "夹具任务C", 1700000200.0, error="boom"),
        _task("task_1004", "running", "夹具任务D", 1700000300.0),
    ]


def fixture_events() -> list[dict]:
    return [
        _event(1, "task_1001", "task.created", {"title": "夹具任务A", "state": "queued", "level": "C", "origin": "voice"}, 1700000000.0),
        _event(2, "task_1001", "task.started", {"task_id": "task_1001", "state": "running", "run_id": "run_1001"}, 1700000000.5),
        _event(3, "task_1001", "task.progress", {"task_id": "task_1001", "state": "running", "progress": "running"}, 1700000001.0),
        _event(4, "task_1001", "task.completed", {"task_id": "task_1001", "state": "done", "result_text": "夹具结果A", "error": None}, 1700000005.0),
        _event(5, "task_1002", "task.created", {"title": "夹具任务B", "state": "queued", "level": "C", "origin": "voice"}, 1700000100.0),
        _event(6, "task_1002", "task.cancel_requested", {"task_id": "task_1002", "state": "running", "origin": "voice"}, 1700000101.0),
        _event(7, "task_1002", "task.stopping", {"task_id": "task_1002", "state": "stopping", "cancel_requested": True}, 1700000101.2),
        _event(8, "task_1002", "task.cancelled", {"task_id": "task_1002", "state": "cancelled", "error": "cancelled"}, 1700000102.0),
        _event(9, "task_1003", "task.created", {"title": "夹具任务C", "state": "queued", "level": "C", "origin": "voice"}, 1700000200.0),
        _event(10, "task_1003", "task.started", {"task_id": "task_1003", "state": "running"}, 1700000200.5),
        _event(11, "task_1003", "task.failed", {"task_id": "task_1003", "state": "failed", "error": "boom"}, 1700000203.0),
        _event(12, "task_1004", "task.created", {"title": "夹具任务D", "state": "queued", "level": "C", "origin": "voice"}, 1700000300.0),
        _event(13, "task_1004", "task.started", {"task_id": "task_1004", "state": "running"}, 1700000300.5),
        _event(14, "task_1004", "task.progress", {"task_id": "task_1004", "state": "running", "progress": "running"}, 1700000301.0),
    ]


EXPECTED_NORMALIZED = 15  # task_1001 的 completed 拆出 deliverable + completed，额外 +1


class ZeroNormalizeTest(unittest.TestCase):
    def test_normalize_event_mapping(self):
        tasks = {t["id"]: t for t in fixture_tasks()}
        events = fixture_events()
        by_type = {}
        for ev in events:
            for nev in normalize_event(ev, tasks.get(ev["task_id"])):
                by_type.setdefault(ev["type"], []).append(nev)

        created = by_type["task.created"][0]
        self.assertEqual(created["type"], "task.created")
        self.assertEqual(created["agent"], AGENT)
        self.assertEqual(created["task_id"], "task_1001")
        self.assertEqual(created["ts"], 1700000000000)
        self.assertEqual(created["data"]["stage"], "排队中")
        self.assertEqual(created["data"]["zero_seq"], 1)
        self.assertEqual(created["data"]["source"], "zero.taskd")

        started = by_type["task.started"][0]
        self.assertEqual(started["type"], "task.stage")
        self.assertEqual(started["data"]["stage"], "执行中")
        self.assertEqual(started["data"]["status"], "running")

        progress = by_type["task.progress"][0]
        self.assertEqual(progress["type"], "task.stage")
        self.assertEqual(progress["data"]["progress"], "running")

        completed = by_type["task.completed"]
        self.assertEqual([e["type"] for e in completed], ["task.deliverable", "task.completed"])
        deliverable, done = completed
        self.assertEqual(deliverable["data"]["name"], "回复")
        self.assertEqual(deliverable["data"]["text"], "夹具结果A")
        self.assertEqual(deliverable["data"]["text_length"], 5)
        self.assertFalse(deliverable["data"]["truncated"])
        self.assertEqual(done["data"]["status"], "completed")
        self.assertEqual(done["data"]["result_length"], 5)
        self.assertEqual(done["data"]["zero_seq"], 4)

        cancelled = by_type["task.cancelled"][0]
        self.assertEqual(cancelled["type"], "task.cancelled")
        self.assertEqual(cancelled["data"]["reason"], "cancelled")
        stopping = by_type["task.stopping"][0]
        self.assertEqual(stopping["type"], "task.stage")
        self.assertEqual(stopping["data"]["stage"], "取消中")

        failed = by_type["task.failed"][0]
        self.assertEqual(failed["type"], "task.failed")
        self.assertEqual(failed["data"]["reason"], "boom")

        # 未知类型降级为 task.stage 且保留原始 payload
        unknown = normalize_event(
            _event(99, "task_1004", "task.weird", {"state": "running", "x": 1}, 1700000400.0),
            tasks["task_1004"],
        )[0]
        self.assertEqual(unknown["type"], "task.stage")
        self.assertTrue(unknown["data"]["unmapped"])
        self.assertEqual(unknown["data"]["zero_payload"]["x"], 1)

    def test_normalize_task(self):
        task = normalize_task(fixture_tasks()[0])
        self.assertEqual(task["id"], "task_1001")
        self.assertEqual(task["agent"], "zero")
        self.assertEqual(task["status"], "completed")
        self.assertEqual(task["stage"], "已完成")
        self.assertEqual(task["result_preview"], "夹具结果A")
        self.assertEqual(task["created_at"], 1700000000000)
        self.assertTrue(task["has_result"])
        self.assertFalse(task["can_stop"])


class ZeroSyncTest(unittest.TestCase):
    def test_sync_dedup_seq_monotonic_and_replay(self):
        with tempfile.TemporaryDirectory() as td:
            db = Path(td) / "events.db"
            src = FixtureSource(fixture_tasks(), fixture_events(), source_key="fixture-sync")
            first = sync_once(source=src, db_path=db, source_key="fixture-sync")
            self.assertTrue(first["ok"], first)
            self.assertEqual(first["fetched_tasks"], 4)
            self.assertEqual(first["fetched_events"], len(fixture_events()))
            self.assertEqual(first["inserted"], EXPECTED_NORMALIZED)
            self.assertEqual(first["skipped"], 0)
            self.assertEqual(first["cursor"], 14)
            seqs = first["inserted_seqs"]
            self.assertEqual(len(seqs), EXPECTED_NORMALIZED)
            self.assertEqual(seqs, sorted(seqs))
            self.assertEqual(len(set(seqs)), len(seqs))

            replay = replay_events(db, after=0, limit=1000)
            self.assertEqual(replay["max_seq"], seqs[-1])
            self.assertEqual(len(replay["events"]), EXPECTED_NORMALIZED)
            replay_seqs = [e["seq"] for e in replay["events"]]
            self.assertEqual(replay_seqs, seqs)
            self.assertTrue(all(a < b for a, b in zip(replay_seqs, replay_seqs[1:])))
            self.assertTrue(all(e["agent"] == "zero" for e in replay["events"]))
            # 事件 data 可完整解析，且包含来源锚点
            self.assertTrue(all(e["data"].get("zero_seq") >= 1 for e in replay["events"]))
            self.assertTrue(any(e["type"] == "task.deliverable" for e in replay["events"]))

            # 重复全量扫描：去重，seq 不再增长
            second = sync_once(source=src, db_path=db, source_key="fixture-sync", full=True)
            self.assertTrue(second["ok"], second)
            self.assertEqual(second["inserted"], 0)
            self.assertEqual(second["skipped"], EXPECTED_NORMALIZED)
            self.assertEqual(second["cursor"], 14)
            self.assertEqual(len(replay_events(db, after=0, limit=1000)["events"]), EXPECTED_NORMALIZED)

            # 新增一条真实格式事件：只增量写入新事件，seq 继续单调递增
            src.events.append(
                _event(15, "task_1004", "task.completed", {"task_id": "task_1004", "state": "done", "result_text": "完成4"}, 1700000305.0)
            )
            third = sync_once(source=src, db_path=db, source_key="fixture-sync")
            self.assertTrue(third["ok"], third)
            self.assertEqual(third["fetched_events"], 1)
            self.assertEqual(third["inserted"], 2)
            self.assertEqual(third["cursor"], 15)
            self.assertEqual(len(third["inserted_seqs"]), 2)
            self.assertTrue(all(s > seqs[-1] for s in third["inserted_seqs"]))
            new_replay = replay_events(db, after=seqs[-1], limit=1000)
            self.assertEqual(len(new_replay["events"]), 2)
            self.assertEqual([e["type"] for e in new_replay["events"]], ["task.deliverable", "task.completed"])
            self.assertEqual(new_replay["max_seq"], third["inserted_seqs"][-1])

            # 回放过滤：task_id / limit / after
            only_d = replay_events(db, after=0, limit=1000, task_id="task_1004")
            self.assertTrue(all(e["task_id"] == "task_1004" for e in only_d["events"]))
            page = replay_events(db, after=0, limit=3)
            self.assertEqual(len(page["events"]), 3)
            self.assertEqual([e["seq"] for e in page["events"]], seqs[:3])

    def test_sqlite_source_real_schema(self):
        with tempfile.TemporaryDirectory() as td:
            taskd_db = Path(td) / "tasks.db"
            con = sqlite3.connect(str(taskd_db))
            con.executescript(
                """
                CREATE TABLE tasks (
                    id TEXT PRIMARY KEY,
                    origin TEXT NOT NULL DEFAULT 'voice',
                    device_id TEXT,
                    conversation_session_id TEXT,
                    hermes_run_id TEXT,
                    title TEXT NOT NULL DEFAULT '',
                    level TEXT NOT NULL DEFAULT 'C',
                    state TEXT NOT NULL DEFAULT 'queued',
                    progress TEXT NOT NULL DEFAULT '',
                    result_text TEXT,
                    error TEXT,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    heartbeat_at REAL,
                    cancel_requested INTEGER NOT NULL DEFAULT 0,
                    delivered INTEGER NOT NULL DEFAULT 0,
                    speak_pending INTEGER NOT NULL DEFAULT 0,
                    idempotency_key TEXT UNIQUE,
                    origin_utterance_id TEXT,
                    attempt INTEGER NOT NULL DEFAULT 1,
                    session_id TEXT,
                    prompt TEXT NOT NULL DEFAULT '',
                    context_snapshot TEXT
                );
                CREATE TABLE task_events (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT,
                    task_id TEXT NOT NULL,
                    type TEXT NOT NULL,
                    payload_json TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    delivered_at REAL
                );
                """
            )
            for task in fixture_tasks():
                cols = list(task.keys())
                con.execute(
                    f"INSERT INTO tasks({','.join(cols)}) VALUES({','.join('?' for _ in cols)})",
                    [task[c] for c in cols],
                )
            for ev in fixture_events():
                con.execute(
                    "INSERT INTO task_events(seq,task_id,type,payload_json,created_at,delivered_at)"
                    " VALUES(?,?,?,?,?,?)",
                    (
                        ev["seq"],
                        ev["task_id"],
                        ev["type"],
                        json.dumps(ev["payload"], ensure_ascii=False),
                        ev["created_at"],
                        ev["delivered_at"],
                    ),
                )
            con.commit()
            con.close()

            src = SqliteZeroSource(taskd_db, source_key="fixture-sqlite")
            self.assertTrue(src.probe()["online"])
            self.assertEqual(len(src.fetch_tasks()), 4)
            sample = src.fetch_events(after_seq=0, limit=2)
            self.assertEqual([e["seq"] for e in sample], [1, 2])
            self.assertIsInstance(sample[0]["payload"], dict)

            bus_db = Path(td) / "events.db"
            res = sync_once(source=src, db_path=bus_db, source_key="fixture-sqlite")
            self.assertTrue(res["ok"], res)
            self.assertEqual(res["inserted"], EXPECTED_NORMALIZED)
            self.assertEqual(res["cursor"], 14)

    def test_service_tasks_detail_and_router(self):
        from fastapi import Depends, FastAPI, HTTPException
        from fastapi.testclient import TestClient

        with tempfile.TemporaryDirectory() as td:
            db = Path(td) / "events.db"
            svc = ZeroBusService(
                source=FixtureSource(fixture_tasks(), fixture_events(), source_key="fixture-router"),
                db_path=db,
                source_key="fixture-router",
            )
            app = FastAPI()
            app.include_router(make_router(service=svc))
            client = TestClient(app)

            r = client.get("/api/zero/tasks")
            self.assertEqual(r.status_code, 200, r.text)
            body = r.json()
            self.assertTrue(body["ok"])
            self.assertEqual(body["count"], 4)
            self.assertEqual(len(body["active"]), 1)
            self.assertEqual(body["active"][0]["id"], "task_1004")
            self.assertEqual(body["states"].get("done"), 1)
            self.assertEqual(body["states"].get("cancelled"), 1)

            detail = client.get("/api/zero/tasks/task_1001")
            self.assertEqual(detail.status_code, 200, detail.text)
            dbody = detail.json()
            self.assertEqual(dbody["task"]["result_text"], "夹具结果A")
            self.assertEqual(dbody["task"]["prompt"], "夹具提示：夹具任务A")
            self.assertEqual(len(dbody["events"]), 5)  # 4 条源事件，completed 拆成 2 条

            missing = client.get("/api/zero/tasks/task_nope")
            self.assertEqual(missing.status_code, 404)

            status_before = client.get("/api/zero/status").json()
            self.assertTrue(status_before["ok"])
            self.assertEqual(status_before["bus"]["events"], 0)

            sync1 = client.post("/api/zero/sync")
            self.assertEqual(sync1.status_code, 200, sync1.text)
            self.assertEqual(sync1.json()["inserted"], EXPECTED_NORMALIZED)
            sync2 = client.post("/api/zero/sync?full=true")
            self.assertEqual(sync2.status_code, 200, sync2.text)
            self.assertEqual(sync2.json()["inserted"], 0)
            self.assertEqual(sync2.json()["skipped"], EXPECTED_NORMALIZED)

            ev = client.get("/api/zero/events?after=0&limit=1000")
            self.assertEqual(ev.status_code, 200, ev.text)
            self.assertEqual(len(ev.json()["events"]), EXPECTED_NORMALIZED)
            only_task = client.get("/api/zero/events?after=0&task_id=task_1002").json()
            self.assertTrue(all(e["task_id"] == "task_1002" for e in only_task["events"]))

            status_after = client.get("/api/zero/status").json()
            self.assertEqual(status_after["bus"]["events"], EXPECTED_NORMALIZED)
            self.assertEqual(status_after["bus"]["seen"], EXPECTED_NORMALIZED)
            self.assertEqual(status_after["bus"]["cursor"], 14)

            # 鉴权依赖：传入 require_auth 风格的依赖时应返回 401
            def deny() -> None:
                raise HTTPException(status_code=401, detail="未登录")

            app2 = FastAPI()
            app2.include_router(make_router(service=svc, auth_dependency=deny))
            c2 = TestClient(app2)
            self.assertEqual(c2.get("/api/zero/tasks").status_code, 401)
            self.assertEqual(c2.post("/api/zero/sync").status_code, 401)

    def test_run_sync_loop_once(self):
        with tempfile.TemporaryDirectory() as td:
            svc = ZeroBusService(
                source=FixtureSource(fixture_tasks(), fixture_events(), source_key="fixture-loop"),
                db_path=Path(td) / "events.db",
                source_key="fixture-loop",
            )

            async def _go():
                results = []
                last = await run_sync_loop(
                    svc,
                    interval=0.01,
                    max_iterations=2,
                    on_result=results.append,
                )
                return last, results

            last, results = asyncio.run(_go())
            self.assertEqual(len(results), 2)
            self.assertEqual(results[0]["inserted"], EXPECTED_NORMALIZED)
            self.assertEqual(results[1]["inserted"], 0)
            self.assertEqual(last["inserted"], 0)


class ZeroRealSourceTest(unittest.TestCase):
    def test_real_taskd_socket_sync(self):
        if not PROD_SOCKET.exists():
            self.skipTest(f"Zero taskd socket unavailable: {PROD_SOCKET} 不存在")
        try:
            src = TaskdSocketSource(PROD_SOCKET, timeout=3.0, source_key="real-socket-test")
            pong = src.ping()
            stats = src.stats()
        except Exception as exc:  # noqa: BLE001
            self.skipTest(
                f"Zero taskd unreachable via {PROD_SOCKET}: {type(exc).__name__}: {exc}"
            )
        self.assertTrue(pong.get("pong"))
        self.assertGreaterEqual(int(stats.get("max_event_seq") or 0), 1)

        with tempfile.TemporaryDirectory() as td:
            db = Path(td) / "events.db"
            res = sync_once(source=src, db_path=db, source_key="real-socket-test")
            self.assertTrue(res["ok"], res)
            self.assertGreaterEqual(res["fetched_tasks"], 1)
            self.assertGreaterEqual(res["fetched_events"], 1)
            self.assertGreaterEqual(res["inserted"], res["fetched_events"])
            self.assertEqual(res["skipped"], 0)
            seqs = res["inserted_seqs"]
            self.assertTrue(all(a < b for a, b in zip(seqs, seqs[1:])))
            replay = replay_events(db, after=0, limit=1000)
            self.assertEqual(len(replay["events"]), res["inserted"])
            self.assertEqual(replay["max_seq"], seqs[-1])

            again = sync_once(source=src, db_path=db, source_key="real-socket-test", full=True)
            self.assertTrue(again["ok"], again)
            self.assertEqual(again["inserted"], 0)
            self.assertEqual(again["skipped"], res["inserted"])
            self.assertEqual(again["cursor"], res["cursor"])
            print(
                f"\n[real] tasks={res['fetched_tasks']} source_events={res['fetched_events']} "
                f"normalized_inserted={res['inserted']} cursor={res['cursor']} "
                f"seq_range={seqs[0]}..{seqs[-1]} stats={stats}",
                file=sys.stderr,
            )


if __name__ == "__main__":
    unittest.main(verbosity=2)
