#!/usr/bin/env python3
"""Nexus Codex 适配器（v0.3.1 可行性原型，最小可用）。

真实链路（2026-12-24 实测）：
  SSH 到 Codex 主机（默认 root@120.53.91.20）后启动
  `codex app-server --listen stdio://`，通过官方 JSON-RPC 2.0（JSONL）
  使用该主机上已登录的 ChatGPT 会话执行只读沙箱轮次。

协议依据：
  https://learn.chatgpt.com/docs/app-server
  https://github.com/openai/codex/tree/main/codex-rs/app-server

约束：
- 不读取、不记录、不输出任何凭据值；登录态由远端 Codex 自己管理。
- 默认 `sandbox=read-only`、`approval_policy=never`、`cwd=/tmp`。
- 本模块只做标准库 JSON-RPC 通信，不依赖 Nexus server，可直接单测。
- 方法调用按单连接串行设计：同一实例不要并发调用 send_message/stop。
  未实现历史消息回放与并发停止（见 docs/21-Codex接入可行性验证.md）。
"""
from __future__ import annotations

import itertools
import json
import os
import queue
import re
import shlex
import subprocess
import threading
import time
from collections import deque
from dataclasses import dataclass
from typing import Any, Callable

_EMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+")
_SECRET_RE = re.compile(
    r"(?i)(sk-[A-Za-z0-9_\-]{8,}|ark-[A-Za-z0-9_\-]{8,}|Bearer\s+\S+)"
)


def sanitize(text: Any, limit: int = 300) -> str:
    """去掉可能的邮箱/令牌形态，截断后用于错误与状态文本（不进入结果 JSON 的字段除外）。"""
    s = str(text or "")
    s = _EMAIL_RE.sub("<email>", s)
    s = _SECRET_RE.sub("<redacted>", s)
    s = " ".join(s.split())
    return s[:limit]


class CodexAdapterError(RuntimeError):
    """Codex 上游不可用、协议错误或轮次失败；消息不含凭据。"""


class CodexTimeout(CodexAdapterError):
    """等待 app-server 响应/轮次结束超时。"""


@dataclass
class CodexSettings:
    # 远端 Codex 主机（默认是已实测的 VPS）。
    ssh_key: str = "/opt/data/.ssh/id_vault"
    ssh_target: str = "root@120.53.91.20"
    remote_bin: str = "/usr/local/bin/codex"
    proxy: str | None = "http://127.0.0.1:7893"
    cwd: str = "/tmp"
    sandbox: str = "read-only"
    approval_policy: str = "never"
    ephemeral: bool = False
    connect_timeout: float = 15.0
    request_timeout: float = 45.0
    turn_timeout: float = 240.0
    # 测试/本地直连覆盖：给出完整 argv 时不再走 SSH。
    local_command: list[str] | None = None
    client_name: str = "nexus-codex-adapter"
    client_version: str = "0.3.1"


def _tool_name(item: dict[str, Any]) -> str:
    t = str(item.get("type") or "tool")
    if t == "commandExecution":
        cmd = item.get("command")
        return f"exec:{sanitize(cmd, 80)}" if isinstance(cmd, str) else "exec"
    if t == "mcpToolCall":
        return f"mcp:{item.get('server') or '?'}/{item.get('tool') or '?'}"
    if t == "fileChange":
        return "apply_patch"
    if t == "webSearch":
        return "web_search"
    return t


def _turn_error(err: Any) -> str:
    if isinstance(err, dict):
        msg = err.get("message") or err.get("codexErrorInfo") or err
    else:
        msg = err
    return sanitize(msg, 240)


class CodexAdapter:
    """Nexus 统一适配器契约的 Codex 最小实现（app-server JSON-RPC over SSH）。"""

    def __init__(self, settings: CodexSettings | None = None):
        self.settings = settings or CodexSettings()
        self._proc: subprocess.Popen[str] | None = None
        self._q: queue.Queue[dict[str, Any] | None] | None = None
        self._stderr: deque[str] = deque(maxlen=40)
        self._raw_nonjson: deque[str] = deque(maxlen=10)
        self._ids = itertools.count(1)
        self._initialized = False
        self._server_info: dict[str, Any] = {}
        self._on_notification: Callable[[dict[str, Any]], None] | None = None
        self._active_turns: dict[str, str] = {}

    # ------------------------------------------------------------------
    # 连接 / 停止
    # ------------------------------------------------------------------
    def _env_prefix(self) -> str:
        if not self.settings.proxy:
            return ""
        p = shlex.quote(self.settings.proxy)
        return (
            f"env HTTPS_PROXY={p} HTTP_PROXY={p} ALL_PROXY={p} "
            "NO_PROXY=127.0.0.1,localhost "
        )

    def _ssh_argv(self, remote_cmd: str) -> list[str]:
        s = self.settings
        return [
            "ssh",
            "-i",
            s.ssh_key,
            "-o",
            "BatchMode=yes",
            "-o",
            "StrictHostKeyChecking=no",
            "-o",
            f"ConnectTimeout={max(1, int(s.connect_timeout))}",
            s.ssh_target,
            remote_cmd,
        ]

    def _appserver_argv(self) -> list[str]:
        s = self.settings
        if s.local_command:
            return list(s.local_command)
        remote = (
            f"{self._env_prefix()}{shlex.quote(s.remote_bin)} "
            "app-server --listen stdio://"
        )
        return self._ssh_argv(remote)

    def _stderr_tail(self) -> str:
        return sanitize(" | ".join(list(self._stderr)[-2:]), 260)

    def _read_stdout(self, proc: subprocess.Popen[str], q: queue.Queue[dict[str, Any] | None]) -> None:
        try:
            for line in proc.stdout:  # type: ignore[union-attr]
                line = line.strip()
                if not line:
                    continue
                try:
                    msg = json.loads(line)
                except json.JSONDecodeError:
                    self._raw_nonjson.append(sanitize(line, 160))
                    continue
                if isinstance(msg, dict):
                    q.put(msg)
        finally:
            q.put(None)

    def _read_stderr(self, proc: subprocess.Popen[str]) -> None:
        try:
            for line in proc.stderr:  # type: ignore[union-attr]
                line = line.strip()
                if line:
                    self._stderr.append(sanitize(line, 240))
        except Exception:  # noqa: BLE001 - 读线程退出不影响主流程
            return

    def _start(self) -> None:
        if self._proc is not None and self._proc.poll() is None:
            return
        argv = self._appserver_argv()
        try:
            proc = subprocess.Popen(
                argv,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
                errors="replace",
                bufsize=1,
                env=os.environ.copy(),
            )
        except OSError as exc:
            raise CodexAdapterError(
                f"无法启动 Codex app-server（{type(exc).__name__}）"
            ) from exc
        q: queue.Queue[dict[str, Any] | None] = queue.Queue()
        self._proc = proc
        self._q = q
        self._initialized = False
        self._server_info = {}
        self._stderr.clear()
        self._raw_nonjson.clear()
        threading.Thread(target=self._read_stdout, args=(proc, q), daemon=True).start()
        threading.Thread(target=self._read_stderr, args=(proc,), daemon=True).start()

    def close(self) -> None:
        proc, self._proc = self._proc, None
        self._initialized = False
        self._active_turns.clear()
        if proc is None:
            return
        try:
            if proc.stdin:
                proc.stdin.close()
        except Exception:  # noqa: BLE001
            pass
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            try:
                proc.terminate()
                proc.wait(timeout=3)
            except Exception:  # noqa: BLE001
                try:
                    proc.kill()
                except Exception:  # noqa: BLE001
                    pass
        for stream in (proc.stdout, proc.stderr):
            try:
                if stream:
                    stream.close()
            except Exception:  # noqa: BLE001
                pass

    # ------------------------------------------------------------------
    # JSON-RPC 基础
    # ------------------------------------------------------------------
    def _send(self, obj: dict[str, Any]) -> None:
        proc = self._proc
        if proc is None or proc.poll() is not None or proc.stdin is None:
            raise CodexAdapterError(f"app-server 未运行：{self._stderr_tail()}")
        try:
            proc.stdin.write(json.dumps(obj, ensure_ascii=False) + "\n")
            proc.stdin.flush()
        except (BrokenPipeError, OSError) as exc:
            raise CodexAdapterError(
                f"app-server 写入失败（{type(exc).__name__}）：{self._stderr_tail()}"
            ) from exc

    def _recv(self, timeout: float) -> dict[str, Any]:
        if self._q is None:
            raise CodexAdapterError("app-server 尚未启动")
        if timeout <= 0:
            raise CodexTimeout("等待 Codex app-server 响应超时")
        try:
            msg = self._q.get(timeout=timeout)
        except queue.Empty as exc:
            raise CodexTimeout("等待 Codex app-server 响应超时") from exc
        if msg is None:
            raise CodexAdapterError(
                f"app-server 已关闭连接：{self._stderr_tail()}"
            )
        return msg

    def _handle_incoming(
        self,
        msg: dict[str, Any],
        handler: Callable[[dict[str, Any]], None] | None,
    ) -> None:
        if "method" in msg and "id" in msg:
            # 服务端请求（审批/用户输入等）。本适配器不交互，默认拒绝/返回不支持，
            # 避免客户端无限挂起；只读沙箱下正常不会触发。
            method = str(msg.get("method") or "")
            if method.endswith("requestApproval"):
                self._send({"id": msg["id"], "result": {"decision": "decline"}})
            else:
                self._send(
                    {
                        "id": msg["id"],
                        "error": {
                            "code": -32601,
                            "message": "nexus codex adapter does not handle server requests",
                        },
                    }
                )
            return
        if "method" in msg:
            cb = handler if handler is not None else self._on_notification
            if cb is not None:
                cb(msg)

    def _request(
        self,
        method: str,
        params: dict[str, Any] | None = None,
        timeout: float | None = None,
        handler: Callable[[dict[str, Any]], None] | None = None,
    ) -> dict[str, Any]:
        req_id = next(self._ids)
        self._send({"method": method, "id": req_id, "params": params or {}})
        deadline = time.time() + (timeout if timeout is not None else self.settings.request_timeout)
        while True:
            msg = self._recv(deadline - time.time())
            if "method" in msg:
                self._handle_incoming(msg, handler)
                continue
            if str(msg.get("id")) != str(req_id):
                continue
            if "error" in msg:
                err = msg.get("error")
                if isinstance(err, dict):
                    text = err.get("message") or err
                else:
                    text = err
                raise CodexAdapterError(f"{method} 失败：{sanitize(text, 240)}")
            result = msg.get("result")
            return result if isinstance(result, dict) else {}

    def _notify(self, method: str, params: dict[str, Any] | None = None) -> None:
        self._send({"method": method, "params": params or {}})

    def _ensure_started(self) -> None:
        self._start()
        if self._initialized:
            return
        info = self._request(
            "initialize",
            {
                "clientInfo": {
                    "name": self.settings.client_name,
                    "title": "Nexus Codex Adapter",
                    "version": self.settings.client_version,
                },
                "capabilities": {"experimentalApi": False},
            },
            timeout=self.settings.request_timeout,
        )
        self._server_info = info
        self._notify("initialized", {})
        self._initialized = True

    # ------------------------------------------------------------------
    # 统一契约能力
    # ------------------------------------------------------------------
    def server_info(self) -> dict[str, Any]:
        """启动 app-server 并完成 initialize/initialized 握手（不调用模型）。"""
        self._ensure_started()
        return dict(self._server_info)

    def health(self, timeout: float | None = None) -> dict[str, Any]:
        """健康检查。远端走 SSH 轻量命令；本地/测试命令则启动 app-server 握手。"""
        started = time.time()
        s = self.settings
        if s.local_command:
            try:
                self._ensure_started()
                return {
                    "id": "codex",
                    "status": "online",
                    "version": None,
                    "auth": "local-test",
                    "latency_ms": int((time.time() - started) * 1000),
                    "detail": sanitize(self._server_info.get("userAgent") or "local app-server"),
                }
            except Exception as exc:  # noqa: BLE001
                return {
                    "id": "codex",
                    "status": "offline",
                    "version": None,
                    "auth": "unknown",
                    "latency_ms": int((time.time() - started) * 1000),
                    "detail": sanitize(type(exc).__name__ + ": " + str(exc)),
                }
        timeout = timeout or max(20.0, s.connect_timeout + 10.0)
        cmd = (
            f"{shlex.quote(s.remote_bin)} --version 2>&1; echo '---'; "
            f"{shlex.quote(s.remote_bin)} login status 2>&1"
        )
        try:
            res = subprocess.run(
                self._ssh_argv(cmd),
                capture_output=True,
                text=True,
                timeout=timeout,
                encoding="utf-8",
                errors="replace",
            )
        except subprocess.TimeoutExpired:
            return {
                "id": "codex",
                "status": "offline",
                "version": None,
                "auth": "unknown",
                "latency_ms": int((time.time() - started) * 1000),
                "detail": "ssh_timeout",
            }
        except OSError as exc:
            return {
                "id": "codex",
                "status": "offline",
                "version": None,
                "auth": "unknown",
                "latency_ms": int((time.time() - started) * 1000),
                "detail": f"ssh_error:{type(exc).__name__}",
            }
        latency = int((time.time() - started) * 1000)
        out = res.stdout or ""
        ver_m = re.search(r"codex-cli\s+([0-9A-Za-z._-]+)", out)
        version = ver_m.group(1) if ver_m else None
        login_part = out.split("---", 1)[1] if "---" in out else ""
        low = login_part.lower()
        if "logged in using chatgpt" in low:
            auth = "chatgpt"
        elif "api key" in low:
            auth = "api_key"
        elif "not logged in" in low:
            auth = "not_logged_in"
        elif version:
            auth = "unknown"
        else:
            auth = "unknown"
        if res.returncode == 0 and version:
            return {
                "id": "codex",
                "status": "online",
                "version": version,
                "auth": auth,
                "latency_ms": latency,
                "detail": "codex app-server ssh target reachable"
                + ("" if s.proxy else " (proxy disabled)"),
            }
        return {
            "id": "codex",
            "status": "offline",
            "version": version,
            "auth": auth,
            "latency_ms": latency,
            "detail": sanitize(
                (res.stderr or out or f"ssh_rc={res.returncode}"),
                200,
            ),
        }

    def list_sessions(self, limit: int = 20) -> list[dict[str, Any]]:
        """列出 Codex app-server 可见线程（不含凭据，不触发模型调用）。"""
        self._ensure_started()
        res = self._request(
            "thread/list",
            {
                "limit": max(1, min(int(limit), 100)),
                "sortKey": "updated_at",
                "sourceKinds": ["cli", "vscode", "appServer", "exec"],
            },
            timeout=self.settings.request_timeout,
        )
        out: list[dict[str, Any]] = []
        for th in res.get("data") or []:
            if not isinstance(th, dict) or not th.get("id"):
                continue
            status = th.get("status")
            status_type = status.get("type") if isinstance(status, dict) else None
            out.append(
                {
                    "id": th.get("id"),
                    "title": th.get("name")
                    or (sanitize(th.get("preview"), 80) if th.get("preview") else None)
                    or "Codex 会话",
                    "agent": "codex",
                    "live": status_type == "active",
                    "archived": False,
                    "created_at": th.get("createdAt"),
                    "updated_at": th.get("updatedAt"),
                    "message_count": None,
                    "tool_count": None,
                    "tokens": None,
                    "cwd": th.get("cwd"),
                    "model": th.get("model"),
                    "model_provider": th.get("modelProvider"),
                    "ephemeral": bool(th.get("ephemeral")),
                    "status": status_type,
                }
            )
        return out

    def create_session(self, title: str | None = None) -> dict[str, Any]:
        """通过 thread/start 新建线程，可选 thread/name/set 命名。"""
        self._ensure_started()
        s = self.settings
        res = self._request(
            "thread/start",
            {
                "cwd": s.cwd,
                "sandbox": s.sandbox,
                "approvalPolicy": s.approval_policy,
                "ephemeral": bool(s.ephemeral),
            },
            timeout=self.settings.request_timeout,
        )
        thread = res.get("thread") or {}
        sid = thread.get("id")
        if not isinstance(sid, str) or not sid:
            raise CodexAdapterError("thread/start 未返回 thread.id")
        title_applied = False
        if title:
            try:
                self._request(
                    "thread/name/set",
                    {"threadId": sid, "name": title},
                    timeout=min(15.0, self.settings.request_timeout),
                )
                title_applied = True
            except CodexAdapterError:
                # 命名失败不影响会话本身，明确记录未生效，不伪造标题。
                title_applied = False
        return {
            "id": sid,
            "title": title if title_applied else (thread.get("name") or title or "Codex 会话"),
            "title_applied": title_applied,
            "agent": "codex",
            "live": True,
            "cwd": thread.get("cwd") or s.cwd,
            "model": thread.get("model"),
            "model_provider": thread.get("modelProvider"),
            "ephemeral": bool(thread.get("ephemeral", s.ephemeral)),
        }

    def send_message(
        self,
        session_id: str,
        text: str,
        emit: Callable[[dict[str, Any]], None] | None = None,
        timeout: float | None = None,
    ) -> dict[str, Any]:
        """调用 turn/start，流式收集真实事件直到 turn/completed。

        emit 收到 Nexus 归一事件：delta / tool / error / done。
        返回 {text, session_id, turn_id, status, terminal_event, usage}。
        """
        if not isinstance(text, str) or not text.strip():
            raise ValueError("text 不能为空")
        self._ensure_started()
        total_timeout = timeout if timeout is not None else self.settings.turn_timeout
        deadline = time.time() + total_timeout
        deltas: list[str] = []
        completed_messages: list[dict[str, Any]] = []
        tool_events: list[dict[str, Any]] = []
        errors: list[str] = []
        state: dict[str, Any] = {
            "turn_id": None,
            "status": None,
            "done": False,
            "terminal_event": None,
            "idle_at": None,
            "usage": None,
        }

        def emit_event(ev: dict[str, Any]) -> None:
            if emit is not None:
                emit(ev)

        def handler(msg: dict[str, Any]) -> None:
            method = msg.get("method")
            params = msg.get("params") or {}
            if not isinstance(params, dict):
                return
            tid = params.get("threadId")
            if tid is not None and tid != session_id:
                return
            if method == "item/agentMessage/delta":
                delta = params.get("delta")
                if isinstance(delta, str) and delta:
                    deltas.append(delta)
                    emit_event({"type": "delta", "text": delta})
            elif method == "item/started":
                item = params.get("item") or {}
                if isinstance(item, dict) and item.get("type") in (
                    "commandExecution",
                    "mcpToolCall",
                    "fileChange",
                    "webSearch",
                    "dynamicToolCall",
                ):
                    name = _tool_name(item)
                    tool_events.append({"phase": "started", "name": name})
                    emit_event({"type": "tool", "phase": "started", "name": name})
            elif method == "item/completed":
                item = params.get("item") or {}
                if not isinstance(item, dict):
                    return
                itype = item.get("type")
                if itype == "agentMessage":
                    completed_messages.append(
                        {
                            "id": item.get("id"),
                            "text": item.get("text") if isinstance(item.get("text"), str) else "",
                            "phase": item.get("phase"),
                        }
                    )
                elif itype in (
                    "commandExecution",
                    "mcpToolCall",
                    "fileChange",
                    "webSearch",
                    "dynamicToolCall",
                ):
                    name = _tool_name(item)
                    tool_events.append({"phase": "completed", "name": name})
                    emit_event({"type": "tool", "phase": "completed", "name": name})
            elif method == "turn/started":
                turn = params.get("turn") or {}
                if isinstance(turn, dict) and turn.get("id"):
                    state["turn_id"] = turn.get("id")
            elif method == "turn/completed":
                turn = params.get("turn") or {}
                if isinstance(turn, dict):
                    state["turn_id"] = turn.get("id") or state["turn_id"]
                    state["status"] = turn.get("status") or "unknown"
                    if turn.get("error"):
                        errors.append(_turn_error(turn.get("error")))
                state["done"] = True
                state["terminal_event"] = "turn/completed"
            elif method == "error":
                will_retry = bool(params.get("willRetry"))
                msg_text = sanitize(
                    params.get("message") or params.get("error") or "codex error",
                    240,
                )
                errors.append(msg_text)
                if not will_retry:
                    emit_event({"type": "error", "message": msg_text})
            elif method == "thread/tokenUsage/updated":
                usage = params.get("tokenUsage")
                if isinstance(usage, dict):
                    state["usage"] = usage.get("total") or usage
            elif method == "thread/status/changed":
                status = params.get("status") or {}
                if isinstance(status, dict) and status.get("type") == "idle":
                    state["idle_at"] = time.time()

        self._active_turns.setdefault(session_id, "")
        try:
            res = self._request(
                "turn/start",
                {
                    "threadId": session_id,
                    "input": [{"type": "text", "text": text}],
                },
                timeout=self.settings.request_timeout,
                handler=handler,
            )
            turn = res.get("turn") or {}
            if isinstance(turn, dict) and turn.get("id"):
                state["turn_id"] = turn.get("id")
            if state["turn_id"]:
                self._active_turns[session_id] = state["turn_id"]
            while not state["done"]:
                # 兼容 0.173 在个别情况下不发 turn/completed、只发 thread/status idle：
                # 仅当已有完成的 agentMessage 且 idle 后已静默 5 秒，才以真实 idle 作为结束信号，
                # 并在结果里明确标记 terminal_event，绝不伪造文本或状态。
                if (
                    state["idle_at"] is not None
                    and completed_messages
                    and time.time() - state["idle_at"] > 5.0
                ):
                    state["status"] = "completed"
                    state["terminal_event"] = "thread/status/changed:idle"
                    state["done"] = True
                    break
                remaining = deadline - time.time()
                if remaining <= 0:
                    raise CodexTimeout(f"等待 Codex 轮次结束超时（{int(total_timeout)}s）")
                msg = self._recv(remaining)
                if "method" in msg:
                    self._handle_incoming(msg, handler)
        except Exception as exc:
            if not isinstance(exc, CodexTimeout):
                emit_event({"type": "error", "message": sanitize(str(exc), 240)})
            raise
        finally:
            self._active_turns.pop(session_id, None)

        texts = [m["text"] for m in completed_messages if m.get("text")]
        if texts:
            finals = [
                m["text"]
                for m in completed_messages
                if m.get("phase") == "final_answer" and m.get("text")
            ]
            final_text = finals[-1] if finals else texts[-1]
        else:
            final_text = "".join(deltas)
        status = state["status"] or "unknown"
        if status != "completed":
            detail = "; ".join(errors) if errors else f"turn status={status}"
            emit_event({"type": "error", "message": sanitize(detail, 240)})
            raise CodexAdapterError(f"Codex 轮次未成功：{sanitize(detail, 240)}")
        result = {
            "text": final_text,
            "session_id": session_id,
            "turn_id": state["turn_id"],
            "status": status,
            "terminal_event": state["terminal_event"],
            "usage": state["usage"],
        }
        emit_event(
            {
                "type": "done",
                "text": final_text,
                "session_id": session_id,
                "turn_id": state["turn_id"],
            }
        )
        return result

    def stop(self, session_id: str) -> dict[str, Any]:
        """中断当前轮次（turn/interrupt）。需与 send_message 串行使用。"""
        self._ensure_started()
        turn_id = self._active_turns.get(session_id)
        if not turn_id:
            raise CodexAdapterError("该会话没有记录到进行中的 turn_id，无法中断")
        self._request(
            "turn/interrupt",
            {"threadId": session_id, "turnId": turn_id},
            timeout=min(20.0, self.settings.request_timeout),
        )
        return {"ok": True}
