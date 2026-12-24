#!/usr/bin/env python3
"""天枢 Nexus · v0.4 模型供应商与普通聊天路由（providers_api.py）

对外接口见 docs/28-v0.4-API契约.md 第 1 节：
- 预置供应商凭据只在服务端读取，API Key 永不回传；key_hint 仅显示末 4 位。
- 用户配置落盘 <state_dir>/providers.json（0600）；聊天 SQLite <state_dir>/chat.db（WAL）。
- 仅访问服务端保存的 base_url，不执行任何 shell，不接受客户端传入上游 URL/Key（新自定义供应商除外，仅存服务端配置）。
- SSE 流式解析 OpenAI 兼容 /chat/completions，支持 reasoning_content、协作式 stop、错误落库不伪造回复。

导出：
    build_router(state_dir, auth_dependency=None, emit_event=None) -> APIRouter
"""
from __future__ import annotations

import asyncio
import base64
import binascii
import json
import os
import re
import sqlite3
import threading
import time
import uuid
from contextlib import contextmanager
from pathlib import Path
from typing import Any, Callable, Iterator
from urllib.parse import urlparse

import httpx
from fastapi import APIRouter, Body, Depends, HTTPException
from fastapi.responses import StreamingResponse

# ---------------------------------------------------------------------------
# 预置供应商与凭据来源（默认固定路径；测试可替换模块级变量）
# ---------------------------------------------------------------------------
ENV_FILE = Path("/opt/data/.env")
PRESET_KEY_FILES: dict[str, Path] = {
    "hunyuan": Path("/opt/data/.hunyuan_key"),
    "doubao": Path("/opt/data/.ark_key"),
}

PRESETS: dict[str, dict[str, Any]] = {
    "deepseek": {
        "name": "DeepSeek",
        "base_url": "https://api.deepseek.com/v1",
        "default_models": ["deepseek-flash", "deepseek-v4-pro"],
        "note": "",
    },
    "hunyuan": {
        "name": "混元 / TokenHub",
        "base_url": "https://tokenhub.tencentmaas.com/v1",
        "default_models": ["hy4-flash", "hy4"],
        "note": "",
    },
    "doubao": {
        "name": "豆包 / 火山方舟",
        "base_url": "https://ark.cn-beijing.volces.com/api/v3",
        "default_models": [
            "doubao-seed-2-2-turbo-261215",
            "doubao-seed-2-1-pro-260915",
            "doubao-seed-2-1-lite-260915",
        ],
        "note": "",
    },
    "openai": {
        "name": "OpenAI",
        "base_url": "https://api.openai.com/v1",
        "default_models": ["gpt-4o-mini", "gpt-4o"],
        "note": "",
    },
    "grok": {
        "name": "Grok（xAI）",
        "base_url": "https://api.x.ai/v1",
        "default_models": ["grok-3-mini", "grok-3"],
        "note": "",
    },
}
PRESET_IDS = ["deepseek", "hunyuan", "doubao", "openai", "grok"]
ID_RE = re.compile(r"^[a-z0-9_-]{2,32}$")
IMAGE_TYPES = {"image/png", "image/jpeg", "image/jpg", "image/webp", "image/gif"}
MAX_IMAGE_BYTES = 5 * 1024 * 1024
MAX_IMAGES = 4
MAX_CONTEXT_MESSAGES_DEFAULT = 24
MAX_CONTEXT_TOKENS_DEFAULT = 12000
MAX_MESSAGE_CHARS = 20000
MODEL_REFRESH_TTL_MS = 10 * 60 * 1000
CACHE_DIR_MODE = 0o700

_CONTEXT_MESSAGES = max(
    1, min(100, int(os.environ.get("NEXUS_CHAT_CONTEXT_MESSAGES", MAX_CONTEXT_MESSAGES_DEFAULT) or MAX_CONTEXT_MESSAGES_DEFAULT))
)
_CONTEXT_TOKENS = max(
    512, int(os.environ.get("NEXUS_CHAT_CONTEXT_TOKENS", MAX_CONTEXT_TOKENS_DEFAULT) or MAX_CONTEXT_TOKENS_DEFAULT)
)


def _now_ms() -> int:
    return int(time.time() * 1000)


def _key_hint(key: str) -> str:
    if not key:
        return ""
    if len(key) < 8:
        return "…"
    return "…" + key[-4:]


def _strip_secrets(text: str, secrets: list[str]) -> str:
    out = str(text)
    for secret in secrets:
        if secret and len(secret) >= 4:
            out = out.replace(secret, "***")
    # 兜底：Authorization/Bearer 形态
    out = re.sub(r"(?i)(bearer\s+)[A-Za-z0-9._\-]{8,}", r"\1***", out)
    return out


def _clip_error(text: str, secrets: list[str] | None = None, limit: int = 260) -> str:
    out = _strip_secrets(str(text).replace("\r", " ").replace("\n", " ").strip(), secrets or [])
    if len(out) > limit:
        out = out[:limit] + "…"
    return out


def _read_env_value(path: Path, name: str) -> str:
    try:
        text = Path(path).read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return ""
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[7:].strip()
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        if k.strip() != name:
            continue
        v = v.strip()
        if len(v) >= 2 and v[0] == v[-1] and v[0] in ('"', "'"):
            v = v[1:-1]
        return v.strip()
    return ""


def _read_file_key(path: Path) -> str:
    try:
        return Path(path).read_text(encoding="utf-8", errors="ignore").strip()
    except Exception:
        return ""


def _estimate_tokens(text: str) -> int:
    if not text:
        return 0
    cjk = 0
    other = 0
    for ch in text:
        if ord(ch) >= 0x2E80:
            cjk += 1
        else:
            other += 1
    return max(1, int(cjk + other / 3.5 + 0.999))


def _trim_text_to_tokens(text: str, budget: int) -> str:
    if _estimate_tokens(text) <= budget:
        return text
    suffix = "…（已截断）"
    lo, hi = 0, len(text)
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if _estimate_tokens(text[:mid] + suffix) <= budget:
            lo = mid
        else:
            hi = mid - 1
    return text[:lo] + suffix


def _validate_base_url(value: Any) -> str:
    if not isinstance(value, str):
        raise HTTPException(status_code=400, detail="base_url 必须为字符串")
    url = value.strip()
    if not url or len(url) > 2048 or any(c.isspace() or ord(c) < 32 for c in url):
        raise HTTPException(status_code=400, detail="base_url 格式无效")
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc or not parsed.hostname:
        raise HTTPException(status_code=400, detail="base_url 必须为 http/https 地址")
    if parsed.username or parsed.password:
        raise HTTPException(status_code=400, detail="base_url 不能包含用户名或密码")
    if parsed.query or parsed.fragment:
        raise HTTPException(status_code=400, detail="base_url 不能包含查询参数或片段")
    return url.rstrip("/")


def _validate_api_key(value: Any) -> str:
    if not isinstance(value, str):
        raise HTTPException(status_code=400, detail="api_key 必须为字符串")
    key = value.strip()
    if len(key) > 4096 or any(ord(c) < 32 for c in key):
        raise HTTPException(status_code=400, detail="api_key 格式无效")
    return key


def _validate_models(value: Any) -> list[str]:
    if not isinstance(value, list):
        raise HTTPException(status_code=400, detail="models 必须为字符串数组")
    if len(value) > 1000:
        raise HTTPException(status_code=400, detail="models 数量过多")
    out: list[str] = []
    seen: set[str] = set()
    for item in value:
        if not isinstance(item, str):
            raise HTTPException(status_code=400, detail="models 必须为字符串数组")
        model = item.strip()
        if not model or len(model) > 200 or any(ord(c) < 32 for c in model):
            raise HTTPException(status_code=400, detail="模型名称无效")
        if model not in seen:
            seen.add(model)
            out.append(model)
    return out


def _validate_name(value: Any) -> str:
    if not isinstance(value, str):
        raise HTTPException(status_code=400, detail="name 必须为字符串")
    name = value.strip()
    if not name or len(name) > 64 or any(ord(c) < 32 for c in name):
        raise HTTPException(status_code=400, detail="name 格式无效")
    return name


def _extract_model_ids(obj: Any) -> list[str]:
    items: list[Any] = []
    if isinstance(obj, list):
        items = obj
    elif isinstance(obj, dict):
        if isinstance(obj.get("data"), list):
            items = obj["data"]
        elif isinstance(obj.get("models"), list):
            items = obj["models"]
    out: list[str] = []
    seen: set[str] = set()
    for item in items:
        mid = ""
        if isinstance(item, str):
            mid = item.strip()
        elif isinstance(item, dict):
            for k in ("id", "model", "name"):
                if isinstance(item.get(k), str) and item[k].strip():
                    mid = item[k].strip()
                    break
        if mid and mid not in seen and len(mid) <= 200:
            seen.add(mid)
            out.append(mid)
    return out


def _parse_usage(obj: Any) -> dict[str, int] | None:
    if not isinstance(obj, dict):
        return None
    inp = obj.get("prompt_tokens", obj.get("input_tokens"))
    out = obj.get("completion_tokens", obj.get("output_tokens"))
    total = obj.get("total_tokens")
    if inp is None and out is None and total is None:
        return None
    try:
        inp_i = int(inp or 0)
        out_i = int(out or 0)
        total_i = int(total) if total is not None else inp_i + out_i
    except (TypeError, ValueError):
        return None
    return {"input": max(0, inp_i), "output": max(0, out_i), "total": max(0, total_i)}


def _sse(obj: dict[str, Any]) -> str:
    return "data: " + json.dumps(obj, ensure_ascii=False) + "\n\n"


class ProviderService:
    """供应商配置 + 聊天会话存储 + SSE 流运行时（单例绑定一个 state_dir）。"""

    def __init__(
        self,
        state_dir: str | Path,
        *,
        auto_refresh: bool = True,
        model_timeout: float = 4.0,
        emit_event: Callable[..., Any] | None = None,
    ) -> None:
        self.state_dir = Path(state_dir)
        self.state_dir.mkdir(parents=True, exist_ok=True, mode=CACHE_DIR_MODE)
        try:
            os.chmod(self.state_dir, CACHE_DIR_MODE)
        except OSError:
            pass
        self.providers_file = self.state_dir / "providers.json"
        self.db_file = self.state_dir / "chat.db"
        self.auto_refresh = auto_refresh
        self.model_timeout = float(model_timeout)
        self.emit_event = emit_event
        self._lock = threading.RLock()
        self._refreshing: set[str] = set()
        self._active: dict[str, dict[str, Any]] = {}
        self._store: dict[str, Any] = self._load_store()
        self._init_db()

    # ---- 配置持久化 ------------------------------------------------------
    def _load_store(self) -> dict[str, Any]:
        try:
            if self.providers_file.exists():
                data = json.loads(self.providers_file.read_text(encoding="utf-8"))
                if isinstance(data, dict) and isinstance(data.get("providers"), dict):
                    return {"version": 1, "providers": data["providers"]}
        except Exception:
            pass
        return {"version": 1, "providers": {}}

    def _persist(self) -> None:
        with self._lock:
            payload = json.dumps(self._store, ensure_ascii=False, indent=2)
            tmp = self.providers_file.with_name(
                f"{self.providers_file.name}.tmp.{os.getpid()}.{uuid.uuid4().hex[:6]}"
            )
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as fh:
                    fh.write(payload)
                    fh.flush()
                    os.fsync(fh.fileno())
                os.replace(tmp, self.providers_file)
                os.chmod(self.providers_file, 0o600)
            finally:
                try:
                    if tmp.exists():
                        tmp.unlink()
                except OSError:
                    pass

    def _record(self, pid: str) -> dict[str, Any] | None:
        rec = self._store["providers"].get(pid)
        return rec if isinstance(rec, dict) else None

    def _preset_key(self, pid: str, rec: dict[str, Any] | None) -> tuple[str, str]:
        if rec and isinstance(rec.get("api_key"), str) and rec["api_key"].strip():
            return rec["api_key"].strip(), "stored"
        if pid == "deepseek":
            key = _read_env_value(ENV_FILE, "DEEPSEEK_API_KEY")
            if key:
                return key, "file"
            env = (os.environ.get("DEEPSEEK_API_KEY") or "").strip()
            if env:
                return env, "env"
            return "", "none"
        if pid in PRESET_KEY_FILES:
            key = _read_file_key(PRESET_KEY_FILES[pid])
            return (key, "file") if key else ("", "none")
        if pid == "openai":
            env = (os.environ.get("OPENAI_API_KEY") or "").strip()
            return (env, "env") if env else ("", "none")
        if pid == "grok":
            env = (os.environ.get("XAI_API_KEY") or "").strip()
            return (env, "env") if env else ("", "none")
        return "", "none"

    def _effective(self, pid: str, *, with_key: bool = False) -> dict[str, Any] | None:
        rec = self._record(pid)
        if pid in PRESETS:
            preset = PRESETS[pid]
            key, source = self._preset_key(pid, rec)
            models = rec.get("models") if rec and isinstance(rec.get("models"), list) else list(preset["default_models"])
            models = [m for m in models if isinstance(m, str) and m.strip()]
            selected = rec.get("selected_model") if rec and isinstance(rec.get("selected_model"), str) else ""
            if not selected:
                selected = models[0] if models else ""
            enabled = rec.get("enabled", True) if rec else True
            name = rec.get("name") if rec and isinstance(rec.get("name"), str) and rec["name"].strip() else preset["name"]
            base_url = rec.get("base_url") if rec and isinstance(rec.get("base_url"), str) and rec["base_url"].strip() else preset["base_url"]
            test = rec.get("test") if rec and isinstance(rec.get("test"), dict) else None
            note = rec.get("note") if rec and isinstance(rec.get("note"), str) else preset.get("note", "")
            info = {
                "id": pid,
                "name": name,
                "kind": "openai_compatible",
                "base_url": base_url,
                "configured": bool(key),
                "key_source": source,
                "key_hint": _key_hint(key),
                "models": models,
                "selected_model": selected,
                "enabled": bool(enabled),
                "custom": False,
                "test": dict(test) if test else None,
                "note": note,
            }
            if with_key:
                info["_api_key"] = key
            return info
        if not rec:
            return None
        key = rec.get("api_key") if isinstance(rec.get("api_key"), str) else ""
        key = key.strip()
        models = rec.get("models") if isinstance(rec.get("models"), list) else []
        models = [m for m in models if isinstance(m, str) and m.strip()]
        selected = rec.get("selected_model") if isinstance(rec.get("selected_model"), str) else ""
        if not selected:
            selected = models[0] if models else ""
        info = {
            "id": pid,
            "name": rec.get("name") if isinstance(rec.get("name"), str) and rec["name"] else pid,
            "kind": "openai_compatible",
            "base_url": rec.get("base_url") if isinstance(rec.get("base_url"), str) else "",
            "configured": bool(key),
            "key_source": "stored" if key else "none",
            "key_hint": _key_hint(key),
            "models": models,
            "selected_model": selected,
            "enabled": bool(rec.get("enabled", True)),
            "custom": True,
            "test": dict(rec["test"]) if isinstance(rec.get("test"), dict) else None,
            "note": rec.get("note") if isinstance(rec.get("note"), str) else "自定义 OpenAI 兼容接口",
        }
        if with_key:
            info["_api_key"] = key
        return info

    def _ids(self) -> list[str]:
        out = list(PRESET_IDS)
        for pid, rec in self._store["providers"].items():
            if pid not in PRESETS and isinstance(rec, dict) and rec.get("custom") is not False:
                out.append(pid)
        return out

    def provider_ids(self) -> list[str]:
        return self._ids()

    def _public(self, info: dict[str, Any]) -> dict[str, Any]:
        info = dict(info)
        info.pop("_api_key", None)
        return info

    def list_providers(self, *, trigger_refresh: bool = True) -> list[dict[str, Any]]:
        result = []
        for pid in self._ids():
            info = self._effective(pid)
            if info:
                result.append(info)
        if trigger_refresh and self.auto_refresh:
            self._maybe_auto_refresh(result)
        return [self._public(p) for p in result]

    def get_provider_public(self, pid: str) -> dict[str, Any] | None:
        info = self._effective(pid)
        return self._public(info) if info else None

    # ---- 模型探测 / 缓存 -------------------------------------------------
    def _fetch_models_sync(self, base_url: str, key: str) -> tuple[bool, int, list[str], str | None]:
        start = time.monotonic()
        url = base_url.rstrip("/") + "/models"
        headers = {"Authorization": f"Bearer {key}", "Accept": "application/json"}
        try:
            with httpx.Client(timeout=self.model_timeout, trust_env=False, follow_redirects=False) as client:
                resp = client.get(url, headers=headers)
            latency = int((time.monotonic() - start) * 1000)
            if resp.status_code != 200:
                detail = _clip_error(resp.text, [key], 180)
                err = f"上游返回 HTTP {resp.status_code}" + (f"：{detail}" if detail else "")
                return False, latency, [], err
            try:
                data = resp.json()
            except Exception:
                return False, latency, [], "上游 /models 响应不是有效 JSON"
            models = _extract_model_ids(data)
            if not models:
                return False, latency, [], "上游 /models 未返回模型"
            return True, latency, models, None
        except httpx.TimeoutException:
            latency = int((time.monotonic() - start) * 1000)
            return False, latency, [], "请求上游 /models 超时"
        except httpx.HTTPError as exc:
            latency = int((time.monotonic() - start) * 1000)
            return False, latency, [], _clip_error(f"连接上游失败：{type(exc).__name__}: {exc}", [key])
        except Exception as exc:  # noqa: BLE001
            latency = int((time.monotonic() - start) * 1000)
            return False, latency, [], _clip_error(f"请求上游失败：{type(exc).__name__}", [key])

    def _save_test_result(
        self,
        pid: str,
        *,
        ok: bool,
        latency_ms: int,
        at: int,
        error: str | None,
        models: list[str] | None = None,
        write_models: bool = False,
    ) -> None:
        with self._lock:
            rec = self._store["providers"].get(pid)
            if pid not in PRESETS and not isinstance(rec, dict):
                return
            if not isinstance(rec, dict):
                rec = {}
                self._store["providers"][pid] = rec
            rec["test"] = {"ok": bool(ok), "latency_ms": int(latency_ms), "at": int(at), "error": error}
            if write_models and models:
                rec["models"] = list(models)
                current = rec.get("selected_model") if isinstance(rec.get("selected_model"), str) else ""
                if not current or current not in models:
                    rec["selected_model"] = models[0]
            self._persist()

    def test_provider(self, pid: str, *, write_models: bool = False) -> dict[str, Any]:
        info = self._effective(pid, with_key=True)
        if info is None:
            raise KeyError(pid)
        # 强制使用服务端保存的 base_url 与 key
        key = info.get("_api_key", "")
        now = _now_ms()
        if not key:
            error = "未配置 API Key"
            self._save_test_result(pid, ok=False, latency_ms=0, at=now, error=error)
            return {"ok": False, "latency_ms": 0, "models": [], "error": error}
        ok, latency_ms, models, error = self._fetch_models_sync(info["base_url"], key)
        if error:
            error = _clip_error(error, [key])
        self._save_test_result(
            pid,
            ok=ok,
            latency_ms=latency_ms,
            at=now,
            error=error,
            models=models,
            write_models=write_models and ok,
        )
        return {"ok": ok, "latency_ms": latency_ms, "models": models if ok else [], "error": error}

    def _maybe_auto_refresh(self, providers: list[dict[str, Any]]) -> None:
        now = _now_ms()
        for p in providers:
            if not p.get("configured") or not p.get("enabled"):
                continue
            test = p.get("test")
            fresh = isinstance(test, dict) and now - int(test.get("at") or 0) < MODEL_REFRESH_TTL_MS
            if fresh:
                continue
            pid = p["id"]
            with self._lock:
                if pid in self._refreshing:
                    continue
                self._refreshing.add(pid)
            t = threading.Thread(target=self._auto_refresh_worker, args=(pid,), daemon=True, name=f"providers-refresh-{pid}")
            t.start()

    def _auto_refresh_worker(self, pid: str) -> None:
        try:
            self.test_provider(pid, write_models=True)
        except Exception:
            pass
        finally:
            with self._lock:
                self._refreshing.discard(pid)

    # ---- 供应商增删改 ----------------------------------------------------
    def create_provider(self, payload: dict[str, Any]) -> dict[str, Any]:
        if not isinstance(payload, dict):
            raise HTTPException(status_code=400, detail="请求体必须为对象")
        name = _validate_name(payload.get("name"))
        base_url = _validate_base_url(payload.get("base_url"))
        raw_key = payload.get("api_key", "")
        api_key = _validate_api_key(raw_key if raw_key is not None else "")
        models = _validate_models(payload.get("models", [])) if payload.get("models") is not None else []
        selected = payload.get("selected_model")
        if selected is not None and not isinstance(selected, str):
            raise HTTPException(status_code=400, detail="selected_model 必须为字符串")
        selected = (selected or "").strip()
        if not selected and models:
            selected = models[0]
        with self._lock:
            pid = payload.get("id")
            if pid is not None:
                if not isinstance(pid, str) or not ID_RE.match(pid):
                    raise HTTPException(status_code=400, detail="id 只能包含小写字母、数字、_、-，长度 2-32")
                if pid in PRESETS or pid in self._store["providers"]:
                    raise HTTPException(status_code=409, detail="供应商 id 已存在")
            else:
                pid = f"custom-{uuid.uuid4().hex[:6]}"
                while pid in self._store["providers"] or pid in PRESETS:
                    pid = f"custom-{uuid.uuid4().hex[:6]}"
            rec: dict[str, Any] = {
                "custom": True,
                "name": name,
                "base_url": base_url,
                "models": models,
                "selected_model": selected,
                "enabled": True,
                "test": None,
                "created_at": _now_ms(),
                "note": "自定义 OpenAI 兼容接口",
            }
            if api_key:
                rec["api_key"] = api_key
            self._store["providers"][pid] = rec
            self._persist()
        info = self._effective(pid)
        assert info is not None
        return self._public(info)

    def update_provider(self, pid: str, payload: dict[str, Any]) -> dict[str, Any]:
        if not isinstance(payload, dict):
            raise HTTPException(status_code=400, detail="请求体必须为对象")
        if pid not in self._ids():
            raise HTTPException(status_code=404, detail="供应商不存在")
        changes: dict[str, Any] = {}
        if "name" in payload:
            changes["name"] = _validate_name(payload["name"])
        if "base_url" in payload:
            changes["base_url"] = _validate_base_url(payload["base_url"])
        if "models" in payload:
            changes["models"] = _validate_models(payload["models"])
        if "selected_model" in payload:
            if not isinstance(payload["selected_model"], str):
                raise HTTPException(status_code=400, detail="selected_model 必须为字符串")
            changes["selected_model"] = payload["selected_model"].strip()
        if "enabled" in payload:
            if type(payload["enabled"]) is not bool:
                raise HTTPException(status_code=400, detail="enabled 必须为布尔值")
            changes["enabled"] = payload["enabled"]
        api_key_change: str | None = None
        if "api_key" in payload:
            api_key_change = _validate_api_key(payload["api_key"])
        reset_test = "base_url" in changes or api_key_change is not None
        with self._lock:
            rec = self._store["providers"].get(pid)
            if pid not in PRESETS and not isinstance(rec, dict):
                raise HTTPException(status_code=404, detail="供应商不存在")
            if not isinstance(rec, dict):
                rec = {}
                self._store["providers"][pid] = rec
            for k, v in changes.items():
                rec[k] = v
            if "models" in changes:
                models = changes["models"]
                current = rec.get("selected_model")
                if not isinstance(current, str) or not current:
                    # 回落到现有有效配置
                    old = self._effective(pid)
                    current = old.get("selected_model") if old else ""
                if (not current or current not in models) and models:
                    rec["selected_model"] = models[0]
                else:
                    rec["selected_model"] = current or ""
            if api_key_change is not None:
                if api_key_change:
                    rec["api_key"] = api_key_change
                else:
                    rec.pop("api_key", None)
            if reset_test:
                rec["test"] = None
            self._persist()
        info = self._effective(pid)
        assert info is not None
        return self._public(info)

    def delete_provider(self, pid: str) -> None:
        with self._lock:
            if pid not in self._ids():
                raise HTTPException(status_code=404, detail="供应商不存在")
            rec = self._store["providers"].get(pid)
            if pid in PRESETS or not isinstance(rec, dict) or rec.get("custom") is not True:
                raise HTTPException(status_code=400, detail="仅允许删除自定义供应商")
            self._store["providers"].pop(pid, None)
            self._persist()

    # ---- 聊天存储 --------------------------------------------------------
    @contextmanager
    def _db(self) -> Iterator[sqlite3.Connection]:
        conn = sqlite3.connect(str(self.db_file), timeout=10.0)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA busy_timeout=5000")
        try:
            yield conn
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()

    def _init_db(self) -> None:
        conn = sqlite3.connect(str(self.db_file), timeout=10.0)
        try:
            conn.execute("PRAGMA journal_mode=WAL")
            conn.execute("PRAGMA synchronous=NORMAL")
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS sessions (
                    id TEXT PRIMARY KEY,
                    provider TEXT NOT NULL,
                    title TEXT NOT NULL,
                    model TEXT NOT NULL DEFAULT '',
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                )
                """
            )
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS messages (
                    id TEXT PRIMARY KEY,
                    session_id TEXT NOT NULL,
                    role TEXT NOT NULL,
                    content TEXT NOT NULL,
                    ts INTEGER NOT NULL,
                    model TEXT,
                    tokens TEXT,
                    status TEXT NOT NULL DEFAULT 'ok',
                    error TEXT
                )
                """
            )
            conn.execute("CREATE INDEX IF NOT EXISTS idx_messages_session ON messages(session_id, ts)")
            conn.commit()
        finally:
            conn.close()
        for path in (self.db_file, Path(str(self.db_file) + "-wal"), Path(str(self.db_file) + "-shm")):
            try:
                if path.exists():
                    os.chmod(path, 0o600)
            except OSError:
                pass

    def _session_row(self, row: sqlite3.Row, message_count: int) -> dict[str, Any]:
        return {
            "id": row["id"],
            "provider": row["provider"],
            "title": row["title"],
            "model": row["model"],
            "created_at": row["created_at"],
            "updated_at": row["updated_at"],
            "message_count": int(message_count),
        }

    def list_sessions(self, provider: str | None = None) -> list[dict[str, Any]]:
        with self._db() as conn:
            if provider:
                rows = conn.execute(
                    """
                    SELECT s.*, (SELECT COUNT(*) FROM messages m WHERE m.session_id=s.id AND m.status!='error') AS message_count
                    FROM sessions s WHERE s.provider=? ORDER BY s.updated_at DESC, s.created_at DESC
                    """,
                    (provider,),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT s.*, (SELECT COUNT(*) FROM messages m WHERE m.session_id=s.id AND m.status!='error') AS message_count
                    FROM sessions s ORDER BY s.updated_at DESC, s.created_at DESC
                    """
                ).fetchall()
        return [self._session_row(r, r["message_count"]) for r in rows]

    def create_session(self, payload: dict[str, Any]) -> dict[str, Any]:
        if not isinstance(payload, dict):
            raise HTTPException(status_code=400, detail="请求体必须为对象")
        provider = payload.get("provider")
        if not isinstance(provider, str) or not provider.strip():
            raise HTTPException(status_code=400, detail="provider 必须为字符串")
        provider = provider.strip()
        info = self._effective(provider)
        if info is None:
            raise HTTPException(status_code=404, detail="供应商不存在")
        title = payload.get("title", "新对话")
        if title is None or (isinstance(title, str) and not title.strip()):
            title = "新对话"
        if not isinstance(title, str) or len(title) > 200 or any(ord(c) < 32 for c in title):
            raise HTTPException(status_code=400, detail="标题格式无效")
        title = title.strip() or "新对话"
        model = payload.get("model")
        if model is not None and not isinstance(model, str):
            raise HTTPException(status_code=400, detail="model 必须为字符串")
        model = (model or "").strip() or info.get("selected_model") or (info["models"][0] if info["models"] else "")
        sid = "s_" + uuid.uuid4().hex[:20]
        now = _now_ms()
        with self._lock, self._db() as conn:
            conn.execute(
                "INSERT INTO sessions (id, provider, title, model, created_at, updated_at) VALUES (?,?,?,?,?,?)",
                (sid, provider, title, model, now, now),
            )
        return {
            "id": sid,
            "provider": provider,
            "title": title,
            "model": model,
            "created_at": now,
            "updated_at": now,
            "message_count": 0,
        }

    def get_session(self, sid: str) -> dict[str, Any] | None:
        with self._db() as conn:
            row = conn.execute(
                """
                SELECT s.*, (SELECT COUNT(*) FROM messages m WHERE m.session_id=s.id AND m.status!='error') AS message_count
                FROM sessions s WHERE s.id=?
                """,
                (sid,),
            ).fetchone()
        return self._session_row(row, row["message_count"]) if row else None

    def get_session_bundle(self, sid: str) -> dict[str, Any] | None:
        with self._db() as conn:
            row = conn.execute(
                """
                SELECT s.*, (SELECT COUNT(*) FROM messages m WHERE m.session_id=s.id AND m.status!='error') AS message_count
                FROM sessions s WHERE s.id=?
                """,
                (sid,),
            ).fetchone()
            if not row:
                return None
            msgs = conn.execute(
                "SELECT * FROM messages WHERE session_id=? AND status!='error' ORDER BY ts ASC, rowid ASC",
                (sid,),
            ).fetchall()
        session = self._session_row(row, row["message_count"])
        messages = [self._message_public(r) for r in msgs]
        usage = {"input": 0, "output": 0, "total": 0}
        for r in msgs:
            if r["role"] != "assistant" or not r["tokens"]:
                continue
            try:
                tok = json.loads(r["tokens"])
            except Exception:
                continue
            if isinstance(tok, dict):
                for k in ("input", "output", "total"):
                    try:
                        usage[k] += int(tok.get(k) or 0)
                    except (TypeError, ValueError):
                        pass
        return {"session": session, "messages": messages, "usage": usage}

    def _message_public(self, row: sqlite3.Row) -> dict[str, Any]:
        d: dict[str, Any] = {"id": row["id"], "role": row["role"], "content": row["content"], "ts": row["ts"]}
        if row["model"]:
            d["model"] = row["model"]
        if row["tokens"]:
            try:
                usage = json.loads(row["tokens"])
                if isinstance(usage, dict):
                    d["usage"] = usage
            except Exception:
                pass
        return d

    def update_session(self, sid: str, payload: dict[str, Any]) -> dict[str, Any]:
        if not isinstance(payload, dict):
            raise HTTPException(status_code=400, detail="请求体必须为对象")
        if self.get_session(sid) is None:
            raise HTTPException(status_code=404, detail="会话不存在")
        fields: dict[str, Any] = {}
        if "title" in payload:
            title = payload["title"]
            if not isinstance(title, str) or not title.strip() or len(title) > 200 or any(ord(c) < 32 for c in title):
                raise HTTPException(status_code=400, detail="标题格式无效")
            fields["title"] = title.strip()
        if "model" in payload:
            model = payload["model"]
            if not isinstance(model, str) or len(model) > 200 or any(ord(c) < 32 for c in model):
                raise HTTPException(status_code=400, detail="model 格式无效")
            fields["model"] = model.strip()
        if fields:
            fields["updated_at"] = _now_ms()
            cols = ", ".join(f"{k}=?" for k in fields)
            with self._lock, self._db() as conn:
                conn.execute(f"UPDATE sessions SET {cols} WHERE id=?", (*fields.values(), sid))
        out = self.get_session(sid)
        assert out is not None
        return out

    def delete_session(self, sid: str) -> None:
        with self._lock, self._db() as conn:
            cur = conn.execute("DELETE FROM sessions WHERE id=?", (sid,))
            if cur.rowcount == 0:
                raise HTTPException(status_code=404, detail="会话不存在")
            conn.execute("DELETE FROM messages WHERE session_id=?", (sid,))

    def recent_messages(self, sid: str, limit: int) -> list[dict[str, Any]]:
        limit = max(0, int(limit))
        if limit == 0:
            return []
        with self._db() as conn:
            rows = conn.execute(
                "SELECT * FROM messages WHERE session_id=? AND status!='error' ORDER BY ts DESC, rowid DESC LIMIT ?",
                (sid, limit),
            ).fetchall()
        return [dict(r) for r in reversed(rows)]

    def add_message(
        self,
        sid: str,
        role: str,
        content: str,
        *,
        model: str | None = None,
        tokens: dict[str, int] | None = None,
        status: str = "ok",
        error: str | None = None,
    ) -> dict[str, Any]:
        mid = "m_" + uuid.uuid4().hex[:20]
        ts = _now_ms()
        tok_json = json.dumps(tokens, ensure_ascii=False) if tokens else None
        with self._lock, self._db() as conn:
            conn.execute(
                "INSERT INTO messages (id, session_id, role, content, ts, model, tokens, status, error) VALUES (?,?,?,?,?,?,?,?,?)",
                (mid, sid, role, content, ts, model, tok_json, status, error),
            )
            conn.execute("UPDATE sessions SET updated_at=? WHERE id=?", (ts, sid))
        out: dict[str, Any] = {"id": mid, "role": role, "content": content, "ts": ts}
        if model:
            out["model"] = model
        if tokens:
            out["usage"] = tokens
        return out

    def add_error_message(self, sid: str, message: str, model: str | None, error: str) -> None:
        """保存失败状态占位（不写入伪造内容，GET 消息列表不可见）。"""
        try:
            self.add_message(sid, "assistant", "", model=model, status="error", error=error)
        except Exception:
            pass

    # ---- 活跃流管理 ------------------------------------------------------
    def reserve_active(self, sid: str, stop_event: asyncio.Event) -> bool:
        if sid in self._active:
            return False
        self._active[sid] = {"stop": stop_event, "task": None}
        return True

    def set_active_task(self, sid: str, task: asyncio.Task[Any]) -> None:
        entry = self._active.get(sid)
        if entry is not None:
            entry["task"] = task

    def release_active(self, sid: str) -> None:
        self._active.pop(sid, None)

    def stop_session(self, sid: str) -> None:
        entry = self._active.get(sid)
        if entry:
            event: asyncio.Event = entry["stop"]
            event.set()
            task = entry.get("task")
            if task is not None and not task.done():
                task.cancel()

    def is_active(self, sid: str) -> bool:
        return sid in self._active

    # ---- 上下文构建 ------------------------------------------------------
    def build_upstream_messages(
        self,
        *,
        system: str | None,
        prior: list[dict[str, Any]],
        current_text: str,
        images: list[dict[str, str]],
    ) -> list[dict[str, Any]]:
        budget = _CONTEXT_TOKENS
        out: list[dict[str, Any]] = []
        if system and system.strip():
            sys_text = system.strip()[:MAX_MESSAGE_CHARS]
            sys_text = _trim_text_to_tokens(sys_text, max(256, budget // 4))
            out.append({"role": "system", "content": sys_text})
            budget -= _estimate_tokens(sys_text)
        selected: list[dict[str, Any]] = []
        for row in reversed(prior[-max(0, _CONTEXT_MESSAGES - 1):]):
            role = row.get("role")
            content = row.get("content") or ""
            if role not in ("user", "assistant", "system") or not isinstance(content, str) or not content.strip():
                continue
            content = content[:MAX_MESSAGE_CHARS]
            cost = _estimate_tokens(content)
            if cost > max(0, budget):
                if selected:
                    break
                content = _trim_text_to_tokens(content, max(128, budget))
                cost = _estimate_tokens(content)
            selected.append({"role": role, "content": content})
            budget -= cost
            if budget <= 0:
                break
        selected.reverse()
        out.extend(selected)

        text = (current_text or "")[:MAX_MESSAGE_CHARS]
        if not text and images:
            text = ""
        available = max(256, budget)
        if text and _estimate_tokens(text) > available:
            text = _trim_text_to_tokens(text, available)
        if images:
            parts: list[dict[str, Any]] = []
            if text:
                parts.append({"type": "text", "text": text})
            for img in images:
                parts.append({
                    "type": "image_url",
                    "image_url": {"url": f"data:{img['media_type']};base64,{img['data']}"},
                })
            out.append({"role": "user", "content": parts})
        else:
            out.append({"role": "user", "content": text})
        return out

    def estimate_payload_tokens(self, messages: list[dict[str, Any]]) -> int:
        total = 0
        for msg in messages:
            content = msg.get("content")
            if isinstance(content, str):
                total += _estimate_tokens(content) + 4
            elif isinstance(content, list):
                for part in content:
                    if isinstance(part, dict):
                        if part.get("type") == "text":
                            total += _estimate_tokens(str(part.get("text") or ""))
                        elif part.get("type") == "image_url":
                            total += 300
                total += 4
        return max(1, total)


def _parse_images(raw: Any) -> list[dict[str, str]]:
    if raw is None:
        return []
    if not isinstance(raw, list):
        raise HTTPException(status_code=400, detail="images 必须为数组")
    if len(raw) > MAX_IMAGES:
        raise HTTPException(status_code=400, detail=f"图片最多 {MAX_IMAGES} 张")
    out: list[dict[str, str]] = []
    for item in raw:
        if not isinstance(item, dict):
            raise HTTPException(status_code=400, detail="图片格式无效")
        media_type = item.get("media_type")
        data = item.get("data")
        if not isinstance(media_type, str) or media_type not in IMAGE_TYPES:
            raise HTTPException(status_code=400, detail="不支持的图片类型")
        if not isinstance(data, str) or not data:
            raise HTTPException(status_code=400, detail="图片数据为空")
        try:
            decoded = base64.b64decode(data, validate=True)
        except (binascii.Error, ValueError):
            raise HTTPException(status_code=400, detail="图片数据不是有效 base64")
        if not decoded or len(decoded) > MAX_IMAGE_BYTES:
            raise HTTPException(status_code=400, detail="图片过大（上限 5MB）")
        out.append({"media_type": media_type, "data": data})
    return out



def levels(pid: str, model: str) -> list[str]:
    # Exact deployment overrides. An endpoint alias does not identify a model family.
    try:
        overrides = json.loads(os.getenv("NEXUS_REASONING_LEVELS", "{}"))
        raw = overrides.get(pid, {}).get(model)
        if isinstance(raw, list):
            return [v for v in ("none", "no_think", "minimal", "low", "medium", "high", "xhigh","max") if v in raw]
    except (ValueError, AttributeError):
        pass
    if pid == "openai" and re.fullmatch(r"(?:o3|o3-mini|o4-mini|gpt-5|gpt-5-mini|gpt-5-nano)(?:-\d{4}-\d{2}-\d{2})?", model):
        return ["low", "medium", "high"]
    if pid == "hunyuan":
        if model in ("hy4-flash","hy4","hy4-preview"):
            return ["no_think","high"]
        if model == "hy3":
            return ["no_think","low","high"]
        if model == "deepseek-v4-pro":
            return ["none","low","high","max"]
        if model in ("glm-5.3","glm-5.3-flash","glm-5.3-flashx","glm-5.4"):
            return ["low","high","max"]
        if model == "glm-5.2":
            return ["none","minimal","low","medium","high","xhigh","max"]
    if pid == "deepseek" and model in ("deepseek-v4-flash","deepseek-v4-pro","deepseek-flash"):
        return ["none","low","high","max"]
    if pid == "doubao" and re.fullmatch(r"doubao-seed-2-[01]-(?:lite|pro|mini)-[0-9]{6}",model):
        return ["minimal","low","medium","high"]
    if pid == "grok" and model == "grok-3-mini":
        return ["low", "high"]
    return []


def short_history(raw):
    if not isinstance(raw, list) or len(raw) > 20:
        raise HTTPException(400, "上下文最多 20 条")
    if any(not isinstance(m, dict) or m.get("role") not in ("user", "assistant") or
           not isinstance(m.get("content"), str) or len(m["content"]) > MAX_MESSAGE_CHARS for m in raw):
        raise HTTPException(400, "上下文格式错误")
    return raw


def catalog():
    root = Path(os.environ.get("HERMES_HOME", "/opt/data"))
    skills = {}
    for folder in [root/"skills",root/".hermes"/"skills"]:
        if not folder.is_dir():
            continue
        for path in folder.rglob("SKILL.md"):
            if path.is_file() and not path.is_symlink() and path.resolve().is_relative_to(folder.resolve()) and path.stat().st_size <= 256000:
                skills[str(path.parent.relative_to(folder))] = path
    connections = set()
    for config in [root/"config.yaml", root/".hermes"/"config.yaml", root/"mcp.json"]:
        if config.is_file() and config.stat().st_size < 2000000:
            try:
                if config.suffix == ".json":
                    obj = json.loads(config.read_text())
                else:
                    import yaml
                    obj = yaml.safe_load(config.read_text())
                for key in ["mcp_servers","mcpServers"]:
                    for name, val in (obj.get(key) or {}).items():
                        if isinstance(val, dict) and val.get("enabled") is not False and not val.get("disabled"):
                            connections.add(str(name))
            except (OSError, ImportError, ValueError, AttributeError):
                continue
    return skills, sorted(connections)


def build_router(
    state_dir: str | Path,
    auth_dependency: Callable[..., Any] | None = None,
    emit_event: Callable[..., Any] | None = None,
    *,
    auto_refresh: bool = True,
    model_timeout: float = 4.0,
) -> APIRouter:
    """构建 providers / chat 路由。auth_dependency=None 时不附加鉴权（离线测试用）。"""
    service = ProviderService(
        state_dir,
        auto_refresh=auto_refresh,
        model_timeout=model_timeout,
        emit_event=emit_event,
    )
    deps = [Depends(auth_dependency)] if auth_dependency is not None else []
    router = APIRouter()
    router.providers_service = service  # type: ignore[attr-defined]

    @router.get("/api/providers/capabilities", dependencies=deps)
    def capabilities():
        return {p["id"]: {m: levels(p["id"], m) for m in p["models"]}
                for p in service.list_providers(trigger_refresh=False)}

    @router.get("/api/nexus/catalog", dependencies=deps)
    def installed():
        skills, connectors = catalog()
        return {"skills": sorted(skills), "connectors": connectors}

    @router.get("/api/nexus/catalog/skill", dependencies=deps)
    def skill_text(name: str):
        path = catalog()[0].get(name)
        if not path:
            raise HTTPException(404, "未找到已安装技能")
        return {"text":path.read_text(encoding="utf8")}

    # ---- providers -------------------------------------------------------
    @router.get("/api/providers", dependencies=deps)
    async def list_providers() -> dict[str, Any]:
        return {"providers": service.list_providers(trigger_refresh=True), "presets": list(PRESET_IDS)}

    @router.post("/api/providers", dependencies=deps)
    async def create_provider(payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        return {"provider": service.create_provider(payload)}

    @router.patch("/api/providers/{pid}", dependencies=deps)
    async def update_provider(pid: str, payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        return {"provider": service.update_provider(pid, payload)}

    @router.delete("/api/providers/{pid}", dependencies=deps)
    async def delete_provider(pid: str) -> dict[str, Any]:
        service.delete_provider(pid)
        return {"ok": True}

    @router.post("/api/providers/{pid}/test", dependencies=deps)
    async def test_provider(pid: str) -> dict[str, Any]:
        if pid not in service.provider_ids():
            raise HTTPException(status_code=404, detail="供应商不存在")
        return await asyncio.to_thread(service.test_provider, pid, write_models=False)

    @router.post("/api/providers/{pid}/sync-models", dependencies=deps)
    async def sync_models(pid: str) -> dict[str, Any]:
        if pid not in service.provider_ids():
            raise HTTPException(status_code=404, detail="供应商不存在")
        return await asyncio.to_thread(service.test_provider, pid, write_models=True)

    # ---- chat sessions ---------------------------------------------------
    @router.get("/api/chat/sessions", dependencies=deps)
    async def list_sessions(provider: str | None = None) -> dict[str, Any]:
        return {"sessions": service.list_sessions(provider)}

    @router.post("/api/chat/sessions", dependencies=deps)
    async def create_session(payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        return {"session": service.create_session(payload)}

    @router.get("/api/chat/sessions/{sid}", dependencies=deps)
    async def get_session(sid: str) -> dict[str, Any]:
        bundle = service.get_session_bundle(sid)
        if bundle is None:
            raise HTTPException(status_code=404, detail="会话不存在")
        return bundle

    @router.patch("/api/chat/sessions/{sid}", dependencies=deps)
    async def update_session(sid: str, payload: dict[str, Any] = Body(...)) -> dict[str, Any]:
        return {"session": service.update_session(sid, payload)}

    @router.delete("/api/chat/sessions/{sid}", dependencies=deps)
    async def delete_session(sid: str) -> dict[str, Any]:
        service.delete_session(sid)
        return {"ok": True}

    @router.post("/api/chat/sessions/{sid}/stop", dependencies=deps)
    async def stop_chat(sid: str) -> dict[str, Any]:
        service.stop_session(sid)
        return {"ok": True}

    @router.post("/api/chat/sessions/{sid}/messages", dependencies=deps)
    async def send_message(sid: str, payload: dict[str, Any] = Body(...)) -> Any:
        session = service.get_session(sid)
        if session is None:
            raise HTTPException(status_code=404, detail="会话不存在")
        if not isinstance(payload, dict):
            raise HTTPException(status_code=400, detail="请求体必须为对象")
        text = payload.get("text", "")
        if text is None:
            text = ""
        if not isinstance(text, str):
            raise HTTPException(status_code=400, detail="text 必须为字符串")
        images = _parse_images(payload.get("images"))
        if not text.strip() and not images:
            raise HTTPException(status_code=400, detail="消息内容不能为空")
        system = payload.get("system")
        if system is not None and not isinstance(system, str):
            raise HTTPException(status_code=400, detail="system 必须为字符串")
        max_tokens = payload.get("max_tokens")
        if max_tokens is not None:
            if isinstance(max_tokens, bool) or not isinstance(max_tokens, int) or not (1 <= max_tokens <= 8192):
                raise HTTPException(status_code=400, detail="max_tokens 必须为 1-8192 的整数")
        provider_id = session["provider"]
        provider = service._effective(provider_id, with_key=True)
        if provider is None:
            raise HTTPException(status_code=404, detail="会话对应的供应商不存在")
        model = session.get("model") or provider.get("selected_model") or ""
        if not model and provider["models"]:
            model = provider["models"][0]

        effort = payload.get("reasoning_effort")
        if effort is not None and effort not in levels(provider_id, model):
            raise HTTPException(400, "当前供应商和模型不支持所选推理强度")
        context = short_history(payload.get("context", []))
        stop_event = asyncio.Event()
        if not service.reserve_active(sid, stop_event):
            raise HTTPException(status_code=409, detail="该会话正在生成中")

        prior = service.recent_messages(sid, max(0, _CONTEXT_MESSAGES - 1))
        service.add_message(sid, "user", text, model=None, status="ok")
        upstream_messages = service.build_upstream_messages(
            system=system,
            prior=prior + context,
            current_text=text,
            images=images,
        )
        key = provider.get("_api_key") or ""
        provider_name = provider.get("name") or provider_id
        base_url = provider.get("base_url") or ""
        headers = {
            "Accept": "text/event-stream",
            "Content-Type": "application/json",
        }
        if key:
            headers["Authorization"] = f"Bearer {key}"

        def _cleanup() -> None:
            service.release_active(sid)

        # 预检失败（无 key / 无模型 / 无 base_url / 禁用）也走 SSE error 并落库
        preflight_error = ""
        if not key:
            preflight_error = "未配置 API Key"
        elif not model:
            preflight_error = "未指定模型"
        elif not base_url:
            preflight_error = "供应商未配置 base_url"
        elif not provider.get("enabled", True):
            preflight_error = "供应商已禁用"

        async def error_stream() -> Any:
            error_msg = preflight_error
            try:
                yield _sse({"type": "status", "stage": f"正在连接 {provider_name}"})
                service.add_error_message(sid, "", model or None, error_msg)
                yield _sse({"type": "error", "message": error_msg})
            finally:
                _cleanup()

        if preflight_error:
            return StreamingResponse(
                error_stream(),
                media_type="text/event-stream",
                headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
            )

        url = base_url.rstrip("/") + "/chat/completions"
        request_body: dict[str, Any] = {
            "model": model,
            "messages": upstream_messages,
            "stream": True,
        }
        if provider_id == "deepseek" and effort == "none":
            request_body["thinking"] = {"type":"disabled"}
        elif effort is not None:
            request_body["reasoning_effort"] = effort
        if max_tokens is not None:
            request_body["max_tokens"] = max_tokens
        input_estimate = service.estimate_payload_tokens(upstream_messages)

        async def chat_stream() -> Any:
            queue: asyncio.Queue[dict[str, Any]] = asyncio.Queue()
            content_parts: list[str] = []
            reasoning_parts: list[str] = []
            usage: dict[str, int] | None = None
            error_msg: str | None = None
            stopped = False
            finished = False

            def finalize_stopped() -> None:
                content = "".join(content_parts)
                if content:
                    use = usage or {
                        "input": input_estimate,
                        "output": _estimate_tokens(content + "".join(reasoning_parts)),
                        "total": 0,
                    }
                    if not use.get("total"):
                        use["total"] = int(use.get("input", 0)) + int(use.get("output", 0))
                    try:
                        msg = service.add_message(sid, "assistant", content, model=model, tokens=use, status="ok")
                    except Exception:
                        msg = {
                            "id": "m_" + uuid.uuid4().hex[:20],
                            "role": "assistant",
                            "content": content,
                            "ts": _now_ms(),
                            "model": model,
                            "usage": use,
                        }
                    queue.put_nowait({"type": "done", "message": msg, "usage": use})
                else:
                    queue.put_nowait({"type": "error", "message": "已停止生成"})

            async def worker() -> None:
                nonlocal usage, error_msg, stopped, finished
                try:
                    if stop_event.is_set():
                        stopped = True
                        finalize_stopped()
                        finished = True
                        return
                    timeout = httpx.Timeout(connect=10.0, read=120.0, write=30.0, pool=10.0)
                    async with httpx.AsyncClient(timeout=timeout, trust_env=False) as client:
                        async with client.stream("POST", url, headers=headers, json=request_body) as resp:
                            if resp.status_code != 200:
                                try:
                                    body = (await resp.aread()).decode("utf-8", errors="replace")
                                except Exception:
                                    body = ""
                                detail = ""
                                try:
                                    parsed = json.loads(body)
                                    if isinstance(parsed, dict):
                                        err_obj = parsed.get("error")
                                        if isinstance(err_obj, dict):
                                            detail = str(err_obj.get("message") or "")
                                        elif isinstance(err_obj, str):
                                            detail = err_obj
                                        elif isinstance(parsed.get("message"), str):
                                            detail = parsed["message"]
                                except Exception:
                                    detail = body
                                detail = _clip_error(detail or body, [key], 180)
                                error_msg = f"上游返回 HTTP {resp.status_code}" + (f"：{detail}" if detail else "")
                                finished = True
                                return
                            data_buf: list[str] = []

                            async def handle_data(data: str) -> bool:
                                """处理一条 SSE data；返回 True 表示流结束（[DONE] 或错误）。"""
                                nonlocal usage, error_msg
                                if data.strip() == "[DONE]":
                                    return True
                                try:
                                    obj = json.loads(data)
                                except Exception:
                                    return False
                                if not isinstance(obj, dict):
                                    return False
                                if obj.get("error"):
                                    err_obj = obj["error"]
                                    if isinstance(err_obj, dict):
                                        detail = str(err_obj.get("message") or err_obj.get("type") or err_obj)
                                    else:
                                        detail = str(err_obj)
                                    error_msg = _clip_error(f"上游返回错误：{detail}", [key])
                                    return True
                                if obj.get("usage"):
                                    parsed_usage = _parse_usage(obj.get("usage"))
                                    if parsed_usage:
                                        usage = parsed_usage
                                choices = obj.get("choices")
                                if not isinstance(choices, list):
                                    return False
                                for choice in choices:
                                    if not isinstance(choice, dict):
                                        continue
                                    delta = choice.get("delta")
                                    if not isinstance(delta, dict):
                                        delta = choice.get("message") if isinstance(choice.get("message"), dict) else {}
                                    rc = delta.get("reasoning_content")
                                    if rc is None:
                                        rc = delta.get("reasoning")
                                    if isinstance(rc, str) and rc:
                                        reasoning_parts.append(rc)
                                        queue.put_nowait({"type": "delta", "text": rc, "reasoning": True})
                                    content = delta.get("content")
                                    if isinstance(content, list):
                                        content = "".join(
                                            str(p.get("text") or "")
                                            for p in content
                                            if isinstance(p, dict) and p.get("type") == "text"
                                        )
                                    if isinstance(content, str) and content:
                                        content_parts.append(content)
                                        queue.put_nowait({"type": "delta", "text": content})
                                return False

                            async for raw_line in resp.aiter_lines():
                                if stop_event.is_set():
                                    stopped = True
                                    finalize_stopped()
                                    finished = True
                                    return
                                line = raw_line.rstrip("\r")
                                if line == "":
                                    if data_buf:
                                        joined = "\n".join(data_buf)
                                        data_buf = []
                                        if await handle_data(joined):
                                            finished = True
                                            return
                                    continue
                                if line.startswith(":"):
                                    continue
                                if line.startswith("data:"):
                                    val = line[5:]
                                    if val.startswith(" "):
                                        val = val[1:]
                                    data_buf.append(val)
                                    # 标准上游每条 data 为独立 JSON；容忍缺少空行的实现
                                    if len(data_buf) == 1:
                                        try:
                                            json.loads(val)
                                        except Exception:
                                            continue
                                        if await handle_data(val):
                                            finished = True
                                            return
                                        data_buf = []
                            if data_buf:
                                joined = "\n".join(data_buf)
                                if await handle_data(joined):
                                    finished = True
                                    return
                    if stop_event.is_set():
                        stopped = True
                        finalize_stopped()
                        finished = True
                    else:
                        finished = True
                except asyncio.CancelledError:
                    if stop_event.is_set():
                        stopped = True
                        finalize_stopped()
                        finished = True
                        return
                    raise
                except httpx.TimeoutException:
                    error_msg = "上游请求超时"
                    finished = True
                except httpx.HTTPError as exc:
                    error_msg = _clip_error(f"连接上游失败：{type(exc).__name__}: {exc}", [key])
                    finished = True
                except Exception as exc:  # noqa: BLE001
                    error_msg = _clip_error(f"上游调用失败：{type(exc).__name__}: {exc}", [key])
                    finished = True
                finally:
                    if finished:
                        if error_msg is not None:
                            service.add_error_message(sid, "", model, error_msg)
                            queue.put_nowait({"type": "error", "message": error_msg})
                        elif not stopped:
                            content = "".join(content_parts)
                            if not content and not reasoning_parts:
                                empty_err = "上游未返回内容"
                                service.add_error_message(sid, "", model, empty_err)
                                queue.put_nowait({"type": "error", "message": empty_err})
                            else:
                                use = usage or {
                                    "input": input_estimate,
                                    "output": _estimate_tokens(content + "".join(reasoning_parts)),
                                    "total": 0,
                                }
                                if not use.get("total"):
                                    use["total"] = int(use.get("input", 0)) + int(use.get("output", 0))
                                try:
                                    msg = service.add_message(sid, "assistant", content, model=model, tokens=use, status="ok")
                                except Exception:
                                    msg = {
                                        "id": "m_" + uuid.uuid4().hex[:20],
                                        "role": "assistant",
                                        "content": content,
                                        "ts": _now_ms(),
                                        "model": model,
                                        "usage": use,
                                    }
                                queue.put_nowait({"type": "done", "message": msg, "usage": use})
                        elif stopped and not queue.qsize():
                            # 兜底（finalize_stopped 已入队时不会走到）
                            queue.put_nowait({"type": "error", "message": "已停止生成"})

            worker_task = asyncio.create_task(worker())
            service.set_active_task(sid, worker_task)
            try:
                yield _sse({"type": "status", "stage": f"正在连接 {provider_name}"})
                while True:
                    try:
                        item = await asyncio.wait_for(queue.get(), timeout=0.1)
                    except asyncio.TimeoutError:
                        if worker_task.done():
                            if queue.empty():
                                if stop_event.is_set():
                                    yield _sse({"type": "error", "message": "已停止生成"})
                                else:
                                    yield _sse({"type": "error", "message": "上游连接中断"})
                                break
                        continue
                    yield _sse(item)
                    if item.get("type") in ("done", "error"):
                        break
            finally:
                if not worker_task.done():
                    worker_task.cancel()
                try:
                    await worker_task
                except BaseException:
                    pass
                _cleanup()

        return StreamingResponse(
            chat_stream(),
            media_type="text/event-stream",
            headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
        )

    return router
