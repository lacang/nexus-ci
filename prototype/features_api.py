#!/usr/bin/env python3
"""天枢 Nexus · v0.3.1 增强功能路由（附件托管 / 交付物预览 / 会话本地覆盖层）

设计约束：
- 不修改 server.py；由主程序 `app.include_router(router)` 接入。
- 复用 server.py 已有的 Cookie 鉴权与 CSRF 中间件（/api/* 写操作要求 X-Nexus-CSRF）；
  本模块不读取、不复制任何上游凭据。
- 附件落盘在 NEXUS_STATE_DIR/attachments，文件名由服务端随机生成，用户文件名只作元数据；
  永不执行、不内联 HTML/SVG/脚本，只按扩展名白名单返回固定 Content-Type。
- 会话重命名/归档写入 NEXUS_STATE_DIR/session_overlay.json，不改上游会话数据。
"""
from __future__ import annotations

import base64
import binascii
import hashlib
import hmac
import json
import os
import re
import threading
import time
import uuid
from pathlib import Path
from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import FileResponse, JSONResponse

ROOT = Path(__file__).resolve().parent
DEFAULT_STATE = Path(os.environ.get("NEXUS_STATE_DIR", str(ROOT / ".state")))
STATE_DIR = DEFAULT_STATE

COOKIE = "nexus_session"


def _verify_cookie(cookie: str | None) -> bool:
    """复用 server.py 的签名 Cookie 格式（HMAC-SHA256，密钥在 STATE/secret）。"""
    if not cookie or "." not in cookie:
        return False
    exp_s, mac = cookie.split(".", 1)
    try:
        exp = int(exp_s)
    except ValueError:
        return False
    if exp < time.time():
        return False
    try:
        secret = (STATE_DIR / "secret").read_text(encoding="utf-8").strip()
    except Exception:
        return False
    if not secret:
        return False
    expected = hmac.new(secret.encode(), f"nexus:{exp}".encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(mac, expected)


async def require_auth(request: Request) -> None:
    if not _verify_cookie(request.cookies.get(COOKIE)):
        raise HTTPException(status_code=401, detail="未登录或登录已过期")


router = APIRouter(tags=["ux-features"], dependencies=[Depends(require_auth)])

_LOCK = threading.RLock()
_AGENT_RE = re.compile(r"^[a-z][a-z0-9_-]{0,31}$")
_ID_RE = re.compile(r"^[a-f0-9]{32}$")

# 允许的扩展名白名单 -> (固定 Content-Type, 预览类别, 落盘扩展名)
ALLOWED_TYPES: dict[str, tuple[str, str, str]] = {
    ".png": ("image/png", "image", ".png"),
    ".jpg": ("image/jpeg", "image", ".jpg"),
    ".jpeg": ("image/jpeg", "image", ".jpg"),
    ".webp": ("image/webp", "image", ".webp"),
    ".gif": ("image/gif", "image", ".gif"),
    ".txt": ("text/plain; charset=utf-8", "text", ".txt"),
    ".log": ("text/plain; charset=utf-8", "text", ".txt"),
    ".csv": ("text/csv; charset=utf-8", "text", ".csv"),
    ".md": ("text/markdown; charset=utf-8", "markdown", ".md"),
    ".markdown": ("text/markdown; charset=utf-8", "markdown", ".md"),
    ".json": ("application/json; charset=utf-8", "json", ".json"),
    ".pdf": ("application/pdf", "binary", ".pdf"),
}

DEFAULT_MAX_BYTES = 10 * 1024 * 1024
DEFAULT_SESSION_QUOTA = 100 * 1024 * 1024
PREVIEW_MAX_BYTES = 256 * 1024
MAX_META_NAME = 180
MAX_OVERLAY_TITLE = 80
MAX_SID_LEN = 300
SENTINEL = object()


def init_features(state_dir: str | Path | None = None) -> APIRouter:
    """初始化功能目录（可选）。返回 APIRouter，主程序 include_router 即可。

    调用前需已设置 NEXUS_STATE_DIR 或显式传入 state_dir；默认与 server.py 的 STATE 同目录。
    """
    global STATE_DIR
    if state_dir is not None:
        STATE_DIR = Path(state_dir)
    else:
        STATE_DIR = Path(os.environ.get("NEXUS_STATE_DIR", str(ROOT / ".state")))
    _ensure_state_dirs()
    return router


def _ensure_state_dirs() -> None:
    try:
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        os.chmod(STATE_DIR, 0o700)
        att = STATE_DIR / "attachments"
        att.mkdir(parents=True, exist_ok=True)
        os.chmod(att, 0o700)
    except Exception:
        pass


def _now_ms() -> int:
    return int(time.time() * 1000)


def _err(status: int, code: str, detail: str) -> JSONResponse:
    return JSONResponse({"error": code, "detail": detail}, status_code=status)


def _max_bytes() -> int:
    try:
        v = int(os.environ.get("NEXUS_ATTACH_MAX_BYTES", str(DEFAULT_MAX_BYTES)))
        return max(1, v)
    except Exception:
        return DEFAULT_MAX_BYTES


def _session_quota() -> int:
    try:
        v = int(os.environ.get("NEXUS_ATTACH_MAX_SESSION_BYTES", str(DEFAULT_SESSION_QUOTA)))
        return max(1, v)
    except Exception:
        return DEFAULT_SESSION_QUOTA


def _valid_agent(agent: str) -> bool:
    return bool(agent and _AGENT_RE.match(agent))


def _valid_sid(sid: str) -> bool:
    if not sid or len(sid) > MAX_SID_LEN:
        return False
    return all(ord(ch) >= 32 and ch != "\x7f" for ch in sid)


def _session_key(agent: str, sid: str) -> str:
    return hashlib.sha256(f"{agent}\x00{sid}".encode("utf-8")).hexdigest()[:32]


def _attachments_root() -> Path:
    root = STATE_DIR / "attachments"
    root.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(root, 0o700)
    except Exception:
        pass
    return root


def _session_dir(agent: str, sid: str, create: bool = False) -> Path:
    d = _attachments_root() / _session_key(agent, sid)
    if create:
        d.mkdir(parents=True, exist_ok=True)
        try:
            os.chmod(d, 0o700)
        except Exception:
            pass
    return d


def _meta_path(agent: str, sid: str) -> Path:
    return _session_dir(agent, sid) / "_meta.json"


def _read_meta(agent: str, sid: str) -> dict[str, Any]:
    p = _meta_path(agent, sid)
    empty = {"agent": agent, "session_id": sid, "items": []}
    try:
        if not p.exists():
            return empty
        data = json.loads(p.read_text(encoding="utf-8"))
        if not isinstance(data, dict) or not isinstance(data.get("items"), list):
            return empty
        data["agent"] = agent
        data["session_id"] = sid
        return data
    except Exception:
        return empty


def _write_meta(agent: str, sid: str, meta: dict[str, Any]) -> None:
    d = _session_dir(agent, sid, create=True)
    p = d / "_meta.json"
    tmp = d / f"_meta.{uuid.uuid4().hex[:8]}.tmp"
    tmp.write_text(json.dumps(meta, ensure_ascii=False, indent=1), encoding="utf-8")
    os.chmod(tmp, 0o600)
    os.replace(tmp, p)
    try:
        os.chmod(p, 0o600)
    except Exception:
        pass


def sanitize_filename(raw: Any) -> str:
    """只保留 basename 与可打印字符；永不用于落盘路径。"""
    name = str(raw or "").replace("\\", "/").split("/")[-1]
    name = "".join(ch for ch in name if ord(ch) >= 32 and ch != "\x7f")
    name = name.strip().strip(".").strip()
    if not name:
        name = "file"
    if len(name) > MAX_META_NAME:
        stem = Path(name).stem[:MAX_META_NAME - 8]
        suffix = Path(name).suffix[:8]
        name = stem + suffix
    return name


def _download_url(agent: str, sid: str, aid: str) -> str:
    from urllib.parse import quote

    # 相对路径：兼容反向代理子路径（如 /nexus/），前端与 iOS 客户端均按当前 base 拼接
    return (
        f"api/agents/{quote(agent, safe='')}/sessions/{quote(sid, safe='')}"
        f"/attachments/{aid}/download"
    )


def _public_item(item: dict[str, Any]) -> dict[str, Any]:
    out = dict(item)
    out["download_url"] = _download_url(item["agent"], item["session_id"], item["id"])
    out["preview_url"] = _download_url(item["agent"], item["session_id"], item["id"]).rsplit("/download", 1)[0] + "/preview"
    # 供上游智能体（同机 Hermes/DSH）在消息里转交/读取
    out["ref"] = (
        f"[附件] {item['name']} ({item['kind']}, {item['size']} bytes, id={item['id']}) "
        f"本地路径: {item.get('server_path', '')}"
    )
    return out


def _session_bytes(meta: dict[str, Any]) -> int:
    total = 0
    for it in meta.get("items", []):
        try:
            total += int(it.get("size") or 0)
        except Exception:
            pass
    return total


def _store_bytes(agent: str, sid: str, raw_name: Any, data: bytes) -> JSONResponse | dict[str, Any]:
    if not _valid_agent(agent) or not _valid_sid(sid):
        return _err(400, "invalid_target", "智能体或会话标识不合法")
    name = sanitize_filename(raw_name)
    ext = Path(name).suffix.lower()
    if ext not in ALLOWED_TYPES:
        allowed = ", ".join(sorted(ALLOWED_TYPES))
        return _err(415, "unsupported_type", f"不支持的文件类型（{ext or '无扩展名'}），允许：{allowed}")
    media_type, kind, safe_ext = ALLOWED_TYPES[ext]
    limit = _max_bytes()
    if len(data) == 0:
        return _err(400, "empty_file", "文件内容为空")
    if len(data) > limit:
        return _err(413, "file_too_large", f"单个附件不能超过 {limit // 1024}KB")
    with _LOCK:
        _ensure_state_dirs()
        meta = _read_meta(agent, sid)
        if _session_bytes(meta) + len(data) > _session_quota():
            return _err(413, "session_quota_exceeded", "当前会话附件总量已达上限")
        aid = uuid.uuid4().hex
        d = _session_dir(agent, sid, create=True)
        stored_name = f"{aid}{safe_ext}"
        dest = d / stored_name
        dest.write_bytes(data)
        try:
            os.chmod(dest, 0o600)
        except Exception:
            pass
        item = {
            "id": aid,
            "name": name,
            "media_type": media_type,
            "kind": kind,
            "size": len(data),
            "sha256": hashlib.sha256(data).hexdigest(),
            "created_at": _now_ms(),
            "agent": agent,
            "session_id": sid,
            "stored_name": stored_name,
            "server_path": str(dest.resolve()),
        }
        meta["items"].append(item)
        _write_meta(agent, sid, meta)
        return _public_item(item)


def _find_item(agent: str, sid: str, aid: str) -> tuple[dict[str, Any], dict[str, Any], Path] | None:
    if not _valid_agent(agent) or not _valid_sid(sid) or not _ID_RE.match(aid or ""):
        return None
    with _LOCK:
        meta = _read_meta(agent, sid)
        for it in meta.get("items", []):
            if it.get("id") == aid:
                stored = Path(str(it.get("stored_name") or ""))
                if stored.name != str(it.get("stored_name")) or not stored.name:
                    return None
                root = _attachments_root().resolve()
                path = (_session_dir(agent, sid) / stored.name).resolve()
                try:
                    path.relative_to(root)
                except ValueError:
                    return None
                if not path.is_file():
                    return None
                return it, meta, path
    return None


# ---------------------------------------------------------------------------
# 附件 API
# ---------------------------------------------------------------------------
@router.get("/api/agents/{agent}/sessions/{sid}/attachments")
async def list_attachments(agent: str, sid: str):
    if not _valid_agent(agent) or not _valid_sid(sid):
        return _err(400, "invalid_target", "智能体或会话标识不合法")
    with _LOCK:
        meta = _read_meta(agent, sid)
    items = sorted(
        (_public_item(it) for it in meta.get("items", []) if isinstance(it, dict)),
        key=lambda x: x.get("created_at") or 0,
        reverse=True,
    )
    return {
        "agent": agent,
        "session_id": sid,
        "items": items,
        "count": len(items),
        "total_bytes": sum(int(x.get("size") or 0) for x in items),
        "max_file_bytes": _max_bytes(),
        "allowed_extensions": sorted(ALLOWED_TYPES.keys()),
    }


def _content_disposition_ascii(name: str) -> str:
    safe = re.sub(r"[^A-Za-z0-9._-]", "_", name) or "file"
    return safe[:120]


@router.post("/api/agents/{agent}/sessions/{sid}/attachments")
async def upload_attachment(agent: str, sid: str, request: Request):
    if not _valid_agent(agent) or not _valid_sid(sid):
        return _err(400, "invalid_target", "智能体或会话标识不合法")
    if not request.cookies.get("nexus_session"):
        return _err(401, "unauthorized", "未登录或登录已过期")
    ctype = (request.headers.get("content-type") or "").split(";")[0].strip().lower()
    limit = _max_bytes()
    raw_name: Any = ""
    try:
        if ctype == "multipart/form-data":
            clen = request.headers.get("content-length")
            if clen and clen.isdigit() and int(clen) > limit + 1024 * 1024:
                return _err(413, "file_too_large", f"单个附件不能超过 {limit // 1024}KB")
            form = await request.form()
            field = form.get("file")
            if field is None:
                return _err(400, "missing_file", "缺少 multipart 字段 file")
            if isinstance(field, str):
                return _err(400, "missing_file", "file 字段必须是文件")
            raw_name = form.get("name") or getattr(field, "filename", "") or "file"
            data = await field.read(limit + 1)
            if len(data) > limit:
                return _err(413, "file_too_large", f"单个附件不能超过 {limit // 1024}KB")
            result = _store_bytes(agent, sid, raw_name, data)
        elif ctype == "application/json":
            clen = request.headers.get("content-length")
            if clen and clen.isdigit() and int(clen) > limit * 2 + 65536:
                return _err(413, "file_too_large", f"单个附件不能超过 {limit // 1024}KB")
            try:
                body = await request.json()
            except Exception:
                return _err(400, "invalid_json", "请求体不是合法 JSON")
            if not isinstance(body, dict):
                return _err(400, "invalid_json", "请求体必须是 JSON 对象")
            raw_name = body.get("name") or body.get("filename") or ""
            b64 = body.get("data") or body.get("content") or body.get("file")
            if not isinstance(b64, str) or not b64.strip():
                return _err(400, "missing_file", "缺少 base64 字段 data")
            s = b64.strip()
            if s.startswith("data:") and "," in s:
                s = s.split(",", 1)[1]
            s = re.sub(r"\s+", "", s)
            if len(s) > (limit * 4) // 3 + 64:
                return _err(413, "file_too_large", f"单个附件不能超过 {limit // 1024}KB")
            try:
                data = base64.b64decode(s, validate=True)
            except (binascii.Error, ValueError):
                return _err(400, "invalid_base64", "data 不是合法 base64")
            result = _store_bytes(agent, sid, raw_name, data)
        else:
            return _err(415, "unsupported_content_type", "请使用 multipart/form-data（file 字段）或 application/json（data/name 字段）")
    except Exception as exc:  # noqa: BLE001
        return _err(500, "upload_failed", f"附件保存失败：{type(exc).__name__}")
    if isinstance(result, JSONResponse):
        return result
    return {"ok": True, "attachment": result}


@router.get("/api/agents/{agent}/sessions/{sid}/attachments/{aid}/download")
async def download_attachment(agent: str, sid: str, aid: str, inline: bool = False):
    found = _find_item(agent, sid, aid)
    if not found:
        return _err(404, "not_found", "附件不存在或不属于该会话")
    item, _meta, path = found
    if inline and item.get("kind") == "image":
        ascii_name = _content_disposition_ascii(item.get("name") or "image")
        headers = {
            "Content-Disposition": f'inline; filename="{ascii_name}"',
            "Cache-Control": "private, no-store",
            "X-Content-Type-Options": "nosniff",
        }
        return FileResponse(path, media_type=item.get("media_type") or "application/octet-stream", headers=headers)
    headers = {
        "Content-Security-Policy": "default-src 'none'; sandbox",
        "X-Content-Type-Options": "nosniff",
        "Cache-Control": "private, no-store",
    }
    return FileResponse(
        path,
        media_type=item.get("media_type") or "application/octet-stream",
        filename=item.get("name") or "download",
        headers=headers,
    )


@router.get("/api/agents/{agent}/sessions/{sid}/attachments/{aid}/preview")
async def preview_attachment(agent: str, sid: str, aid: str):
    found = _find_item(agent, sid, aid)
    if not found:
        return _err(404, "not_found", "附件不存在或不属于该会话")
    item, _meta, path = found
    kind = item.get("kind")
    base = {
        "ok": True,
        "id": item.get("id"),
        "name": item.get("name"),
        "media_type": item.get("media_type"),
        "size": item.get("size"),
        "kind": kind,
        "created_at": item.get("created_at"),
        "download_url": _public_item(item)["download_url"],
    }
    if kind == "image":
        base["url"] = base["download_url"] + "?inline=1"
        return base
    if kind in ("text", "markdown", "json"):
        try:
            with open(path, "rb") as f:
                raw = f.read(PREVIEW_MAX_BYTES + 4096)
        except Exception:
            return _err(500, "read_failed", "附件读取失败")
        truncated = len(raw) > PREVIEW_MAX_BYTES
        text = raw[:PREVIEW_MAX_BYTES].decode("utf-8", "replace")
        base["text"] = text
        base["truncated"] = truncated
        return base
    base["note"] = "此类型不支持在线预览，请下载查看"
    return base


@router.delete("/api/agents/{agent}/sessions/{sid}/attachments/{aid}")
async def delete_attachment(agent: str, sid: str, aid: str, request: Request):
    if not request.cookies.get("nexus_session"):
        return _err(401, "unauthorized", "未登录或登录已过期")
    with _LOCK:
        if not _valid_agent(agent) or not _valid_sid(sid) or not _ID_RE.match(aid or ""):
            return _err(404, "not_found", "附件不存在或不属于该会话")
        meta = _read_meta(agent, sid)
        target = None
        for it in meta.get("items", []):
            if it.get("id") == aid:
                target = it
                break
        if target is None:
            return _err(404, "not_found", "附件不存在或不属于该会话")
        stored = Path(str(target.get("stored_name") or ""))
        path = (_session_dir(agent, sid) / stored.name).resolve()
        try:
            path.relative_to(_attachments_root().resolve())
        except ValueError:
            return _err(400, "invalid_path", "附件路径异常")
        try:
            if path.is_file():
                path.unlink()
        except Exception:
            return _err(500, "delete_failed", "附件文件删除失败")
        meta["items"] = [it for it in meta.get("items", []) if it.get("id") != aid]
        _write_meta(agent, sid, meta)
    return {"ok": True, "deleted": aid}


# ---------------------------------------------------------------------------
# 会话本地覆盖层（重命名 / 归档 / 取消归档）
# ---------------------------------------------------------------------------
def _overlay_path() -> Path:
    return STATE_DIR / "session_overlay.json"


def _load_overlay() -> dict[str, Any]:
    p = _overlay_path()
    empty = {"version": 1, "sessions": {}}
    try:
        if not p.exists():
            return empty
        data = json.loads(p.read_text(encoding="utf-8"))
        if not isinstance(data, dict) or not isinstance(data.get("sessions"), dict):
            return empty
        return data
    except Exception:
        return empty


def _save_overlay(data: dict[str, Any]) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    p = _overlay_path()
    tmp = STATE_DIR / f".session_overlay.{uuid.uuid4().hex[:8]}.tmp"
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
    os.chmod(tmp, 0o600)
    os.replace(tmp, p)
    try:
        os.chmod(p, 0o600)
    except Exception:
        pass


def _overlay_key(agent: str, sid: str) -> str:
    return f"{agent}:{sid}"


def _overlay_public(entry: dict[str, Any]) -> dict[str, Any]:
    return {
        "agent": entry.get("agent"),
        "session_id": entry.get("session_id"),
        "title": entry.get("title"),
        "archived": bool(entry.get("archived", False)),
        "archived_set": bool(entry.get("archived_set", entry.get("archived", False))),
        "updated_at": entry.get("updated_at"),
        "renamed_at": entry.get("renamed_at"),
        "archived_at": entry.get("archived_at"),
    }


def _apply_overlay(agent: str, sid: str, title: Any = SENTINEL, archived: Any = SENTINEL) -> JSONResponse | dict[str, Any]:
    if not _valid_agent(agent) or not _valid_sid(sid):
        return _err(400, "invalid_target", "智能体或会话标识不合法")
    if title is SENTINEL and archived is SENTINEL:
        return _err(400, "empty_update", "至少提供 title 或 archived 之一")
    updates: dict[str, Any] = {}
    if title is not SENTINEL:
        if not isinstance(title, str):
            return _err(400, "invalid_title", "title 必须是字符串")
        t = title.strip()
        if not t:
            return _err(400, "invalid_title", "title 不能为空")
        if len(t) > MAX_OVERLAY_TITLE:
            return _err(400, "title_too_long", f"会话标题不能超过 {MAX_OVERLAY_TITLE} 字")
        if any(ord(ch) < 32 for ch in t):
            return _err(400, "invalid_title", "title 含控制字符")
        updates["title"] = t
    if archived is not SENTINEL:
        if not isinstance(archived, bool):
            return _err(400, "invalid_archived", "archived 必须是布尔值")
        updates["archived"] = archived
    with _LOCK:
        data = _load_overlay()
        key = _overlay_key(agent, sid)
        entry = data["sessions"].get(key)
        if not isinstance(entry, dict):
            entry = {"agent": agent, "session_id": sid, "title": None, "archived": False, "archived_set": False, "updated_at": _now_ms()}
        now = _now_ms()
        if "title" in updates:
            entry["title"] = updates["title"]
            entry["renamed_at"] = now
        if "archived" in updates:
            entry["archived"] = updates["archived"]
            entry["archived_set"] = True
            entry["archived_at"] = now if updates["archived"] else None
        entry["agent"] = agent
        entry["session_id"] = sid
        entry["updated_at"] = now
        data.setdefault("version", 1)
        data["sessions"][key] = entry
        _save_overlay(data)
        pub = _overlay_public(entry)
    return {"ok": True, "overlay": pub}


@router.get("/api/sessions/overlay")
async def list_overlay(agent: str | None = None, archived: bool | None = None):
    with _LOCK:
        data = _load_overlay()
    items = []
    for entry in data.get("sessions", {}).values():
        if not isinstance(entry, dict):
            continue
        pub = _overlay_public(entry)
        if agent and pub.get("agent") != agent:
            continue
        if archived is not None and bool(pub.get("archived")) is not archived:
            continue
        items.append(pub)
    items.sort(key=lambda x: x.get("updated_at") or 0, reverse=True)
    return {"items": items, "count": len(items), "source": "local_overlay"}


@router.patch("/api/agents/{agent}/sessions/{sid}/overlay")
async def patch_overlay(agent: str, sid: str, request: Request):
    if not _valid_agent(agent) or not _valid_sid(sid):
        return _err(400, "invalid_target", "智能体或会话标识不合法")
    try:
        body = await request.json()
    except Exception:
        return _err(400, "invalid_json", "请求体不是合法 JSON")
    if not isinstance(body, dict):
        return _err(400, "invalid_json", "请求体必须是 JSON 对象")
    title = body["title"] if "title" in body else SENTINEL
    archived = body["archived"] if "archived" in body else SENTINEL
    return _apply_overlay(agent, sid, title=title, archived=archived)


@router.post("/api/agents/{agent}/sessions/{sid}/rename")
async def rename_session(agent: str, sid: str, request: Request):
    if not _valid_agent(agent) or not _valid_sid(sid):
        return _err(400, "invalid_target", "智能体或会话标识不合法")
    try:
        body = await request.json()
    except Exception:
        body = {}
    if not isinstance(body, dict):
        body = {}
    return _apply_overlay(agent, sid, title=body.get("title", SENTINEL))


@router.post("/api/agents/{agent}/sessions/{sid}/archive")
async def archive_session(agent: str, sid: str):
    return _apply_overlay(agent, sid, archived=True)


@router.post("/api/agents/{agent}/sessions/{sid}/unarchive")
async def unarchive_session(agent: str, sid: str):
    return _apply_overlay(agent, sid, archived=False)


@router.delete("/api/agents/{agent}/sessions/{sid}/overlay")
async def delete_overlay(agent: str, sid: str):
    if not _valid_agent(agent) or not _valid_sid(sid):
        return _err(400, "invalid_target", "智能体或会话标识不合法")
    with _LOCK:
        data = _load_overlay()
        key = _overlay_key(agent, sid)
        existed = key in data.get("sessions", {})
        if existed:
            del data["sessions"][key]
            _save_overlay(data)
    return {"ok": True, "removed": existed}


# 模块导入时按当前 NEXUS_STATE_DIR 准备目录；不写任何业务数据。
_ensure_state_dirs()
