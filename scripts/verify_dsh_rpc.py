#!/usr/bin/env python3
"""DSH 官方 RPC 增量流真实联调脚本（v0.3.1）。

用法：
    /opt/hermes/.venv/bin/python scripts/verify_dsh_rpc.py \
        --out results/dsh_rpc_v031.txt \
        --nexus-base http://127.0.0.1:3096

会真实创建短 DSH 会话并发送「只回复两个字：收到」，不打印任何口令/token。
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import sys
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import httpx  # noqa: E402

from prototype.adapters.dsh_rpc import (  # noqa: E402
    DshFollow,
    DshRpcClient,
    translate_follow_frame,
)


def _direct_run(base: str, launch_log: str, prompt: str) -> dict:
    async def run():
        async with DshRpcClient(base, launch_log) as client:
            created = await client.rpc("session/create", {"request": {"cwd": "/opt/data/nexus"}})
            sid = created["sessionId"]
            follow = await DshFollow.open(client, sid)
            started = time.monotonic()
            await follow.prompt(uuid.uuid4().hex, prompt)
            raw_sequence = []
            norm_sequence = []
            deltas = []
            first_delta = None
            completed = False
            try:
                async for value in follow.frames(timeout=90):
                    if not isinstance(value, dict):
                        continue
                    if value.get("type") == "event":
                        event = value.get("event") or {}
                        raw_sequence.append(f"event:{event.get('type')}@{event.get('seq')}")
                    elif value.get("type") == "assistant-stream":
                        frame = value.get("frame") or {}
                        if frame.get("type") == "chunk":
                            chunk = frame.get("chunk") or {}
                            raw_sequence.append(f"assistant-stream:chunk:{chunk.get('type')}")
                        else:
                            raw_sequence.append(f"assistant-stream:{frame.get('type')}")
                    for norm in translate_follow_frame(value):
                        norm_sequence.append(norm.get("type"))
                        if norm.get("type") == "delta":
                            if first_delta is None:
                                first_delta = time.monotonic() - started
                            deltas.append(norm.get("text") or "")
                        elif norm.get("type") == "turn_end":
                            completed = True
                    if completed:
                        break
            finally:
                await follow.close()
            return {
                "session_id": sid,
                "raw_sequence": raw_sequence,
                "norm_sequence": norm_sequence,
                "deltas": deltas,
                "first_delta_s": first_delta,
                "elapsed_s": time.monotonic() - started,
                "completed": completed,
                "follow_cursor": follow.cursor,
            }

    return asyncio.run(run())


def _nexus_run(nexus_base: str, pass_file: str, prompt: str) -> dict:
    with httpx.Client(base_url=nexus_base.rstrip("/"), trust_env=False, timeout=httpx.Timeout(120, connect=8)) as c:
        password = Path(pass_file).read_text(encoding="utf-8").strip()
        login = c.post("/api/login", json={"password": password})
        login.raise_for_status()
        csrf = login.json().get("csrf") or ""
        headers = {"X-Nexus-CSRF": csrf}
        created = c.post("/api/agents/dsh/sessions", headers=headers, json={"title": "Nexus RPC verify"})
        created.raise_for_status()
        sid = created.json()["session"]["id"]
        started = time.monotonic()
        sequence = []
        deltas = []
        first_delta = None
        done = False
        statuses = []
        with c.stream(
            "POST",
            f"/api/agents/dsh/sessions/{sid}/message",
            headers={**headers, "Content-Type": "application/json"},
            json={"text": prompt},
        ) as response:
            response.raise_for_status()
            for line in response.iter_lines():
                if not line.startswith("data:"):
                    continue
                try:
                    event = json.loads(line[5:].strip())
                except Exception:
                    continue
                etype = event.get("type")
                if etype == "delta":
                    if first_delta is None:
                        first_delta = time.monotonic() - started
                    deltas.append(event.get("text") or "")
                    sequence.append(f"delta:{event.get('source') or ''}")
                elif etype == "status":
                    statuses.append(event.get("stage") or "")
                    sequence.append(f"status:{event.get('stage')}:{event.get('source') or ''}")
                elif etype == "meta":
                    sequence.append(f"meta:{event.get('transport')}:{event.get('mode')}")
                elif etype == "tool":
                    sequence.append(f"tool:{event.get('phase')}:{event.get('name')}")
                else:
                    sequence.append(str(etype))
                if etype == "done":
                    done = True
                    break
        return {
            "session_id": sid,
            "url": f"POST {nexus_base.rstrip('/')}/api/agents/dsh/sessions/{sid}/message",
            "sequence": sequence,
            "statuses": statuses,
            "deltas": deltas,
            "first_delta_s": first_delta,
            "elapsed_s": time.monotonic() - started,
            "done": done,
        }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", default=os.environ.get("NEXUS_DSH_BASE", "http://127.0.0.1:3080"))
    parser.add_argument("--launch-log", default=os.environ.get("NEXUS_DSH_RPC_LAUNCH_LOG", "/opt/data/cache/dsh-web.log"))
    parser.add_argument("--nexus-base", default=os.environ.get("NEXUS_TEST_BASE", ""))
    parser.add_argument("--pass-file", default=os.environ.get("NEXUS_PASS_FILE", "/opt/data/.nexus_pass"))
    parser.add_argument("--prompt", default="只回复两个字：收到")
    parser.add_argument("--out", default=str(ROOT / "results" / "dsh_rpc_v031.txt"))
    args = parser.parse_args()

    direct = _direct_run(args.base, args.launch_log, args.prompt)
    lines = []
    lines.append("DSH 官方 RPC 增量流实测（Nexus v0.3.1）")
    lines.append(f"generated_at={time.strftime('%Y-%m-%d %H:%M:%S %z')}")
    lines.append(f"DSH_BASE={args.base}")
    lines.append(f"launch_log={args.launch_log}（token 不写入本文件）")
    lines.append("")
    lines.append("[1] 直接调用线上 DSH 官方 RPC")
    lines.append(f"session_id={direct['session_id']}")
    lines.append("auth=GET /connect?token=<redacted>&interactions=none -> 302 + API Cookie")
    lines.append(f"prompt_url=POST {args.base.rstrip('/')}/api/session/prompt")
    lines.append(f"stream_url=WS {args.base.replace('http', 'ws').rstrip('/')}/api/remote.mux endpoint=session/follow")
    lines.append(f"follow_cursor_at_open={direct['follow_cursor']}")
    lines.append(f"elapsed_s={direct['elapsed_s']:.3f}")
    lines.append(f"first_delta_s={direct['first_delta_s']:.3f}" if direct["first_delta_s"] is not None else "first_delta_s=None")
    lines.append(f"delta_count={len(direct['deltas'])}")
    lines.append(f"delta_text={''.join(direct['deltas'])!r}")
    lines.append(f"turn_end={direct['completed']}")
    lines.append("raw_frame_sequence=" + ",".join(direct["raw_sequence"]))
    lines.append("normalized_event_sequence=" + ",".join(direct["norm_sequence"]))
    lines.append("")
    if args.nexus_base:
        nexus = _nexus_run(args.nexus_base, args.pass_file, args.prompt)
        lines.append("[2] 经 Nexus 临时端口副本（/api/agents/dsh/sessions/{sid}/message）")
        lines.append(f"session_id={nexus['session_id']}")
        lines.append(f"url={nexus['url']}")
        lines.append(f"elapsed_s={nexus['elapsed_s']:.3f}")
        lines.append(f"first_delta_s={nexus['first_delta_s']:.3f}" if nexus["first_delta_s"] is not None else "first_delta_s=None")
        lines.append(f"delta_count={len(nexus['deltas'])}")
        lines.append(f"delta_text={''.join(nexus['deltas'])!r}")
        lines.append(f"done={nexus['done']}")
        lines.append("sse_sequence=" + ",".join(nexus["sequence"]))
        lines.append("statuses=" + " | ".join(nexus["statuses"]))
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
