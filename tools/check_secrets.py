#!/usr/bin/env python3
"""Nexus-HermesKit 敏感信息 / 异常文件扫描器（Python3 标准库）。

只读扫描仓库工作树；输出只包含文件、行号、类型与脱敏摘要，**绝不输出命中值**。
覆盖：
  - token 模式：GitHub token、OpenAI 风格 sk-、AWS AKIA、JWT、私钥头、Authorization/Bearer 长令牌、URL 内嵌凭据
  - 可疑凭据赋值（password/token/secret/api_key 等 = 非占位符字面量）
  - 禁止入仓文件：.env、.p12/.mobileprovision/.ipa、私钥/证书等
  - 大文件、意外二进制文件（普通图片/字体白名单）
  - 真实邮箱/手机号（仅 warning；合成/官方公开地址默认白名单）

用法：
  python3 tools/check_secrets.py --root .
  python3 tools/check_secrets.py --json
  python3 tools/check_secrets.py --allowlist tools/secrets_allowlist.json --max-file-bytes 2097152
"""
from __future__ import annotations

import argparse
import fnmatch
import json
import os
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

SKIP_DIRS = {
    ".git", ".build", "build", "DerivedData", "Pods", "Carthage", "node_modules",
    "__pycache__", ".swiftpm", ".mypy_cache", ".pytest_cache", "venv", ".venv",
}
DEFAULT_MAX_FILE_BYTES = 2 * 1024 * 1024  # 2 MiB
BINARY_SAMPLE = 8192

# Files that are always allowed as binary (normal app assets/fonts). They are still size checked.
ALLOWED_BINARY_EXT = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".heif", ".ico", ".icns",
    ".ttf", ".otf", ".woff", ".woff2",
}
FORBIDDEN_EXT = {
    ".env", ".p12", ".pfx", ".mobileprovision", ".ipa", ".pem", ".key", ".cer", ".crt",
    ".der", ".p8", ".keystore", ".jks", ".pkcs12",
}
FORBIDDEN_BASENAMES = {
    "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", ".netrc", ".npmrc", ".pypirc",
    "credentials", "credentials.json",
}
ALLOWED_ENV_TEMPLATES = {".env.example", ".env.sample", ".env.template"}
IMAGE_OR_ASSET_DIR_NAMES = {"Assets.xcassets"}

TOKEN_PATTERNS = [
    ("github_token", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b")),
    ("github_fine_grained", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}\b")),
    ("openai_style_key", re.compile(r"\bsk-[A-Za-z0-9_-]{20,}\b")),
    ("aws_access_key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("jwt", re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b")),
    ("private_key", re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")),
    ("bearer_token", re.compile(r"(?i)\bBearer\s+([A-Za-z0-9._~+/=-]{20,})")),
    ("url_credentials", re.compile(r"https?://[^/\s:@]+:[^/\s@]+@[^\s/]+")),
]

ASSIGNMENT_KEY = (
    r"(?:password|passwd|pwd|token|secret|api[_-]?key|apikey|access[_-]?key|"
    r"private[_-]?key|client[_-]?secret|session[_-]?token|refresh[_-]?token|auth[_-]?token)"
)
ASSIGNMENT_RE = re.compile(
    r"""(?ix)
    ["']?([A-Za-z0-9_.-]*""" + ASSIGNMENT_KEY + r"""[A-Za-z0-9_.-]*)["']?
    \s*[:=]\s*
    (?:
        "([^"\n]{12,})" |
        '([^'\n]{12,})'
    )
    """
)
# Unquoted KEY=value (shell/ENV style) or YAML `key: value` for credential-looking names.
UNQUOTED_ASSIGN_RE = re.compile(
    r"""^\s*(?:export\s+)?([A-Z0-9_]*(?:PASSWORD|PASSWD|TOKEN|SECRET|API_KEY|APIKEY|ACCESS_KEY|PRIVATE_KEY|CLIENT_SECRET)[A-Z0-9_]*)\s*=\s*([^\s#;'"]{8,})\s*$""",
    re.M,
)

EMAIL_RE = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")
PHONE_RE = re.compile(r"(?<![\w])(?:\+?86[- ]?)?1[3-9]\d{9}(?![\w])")
PHONE_CONTEXT_RE = re.compile(r"(?i)(手机|电话|phone|mobile|tel|whatsapp|sms|联系方式)")

PLACEHOLDER_SUBSTRINGS = (
    "fixture", "synthetic", "dummy", "example", "sample", "placeholder", "redacted",
    "mock", "fake", "not-real", "notreal", "changeme", "your_", "your-", "test",
    "custom-secret", "sync-secret", "fail-secret", "abcdefgh", "xxxxxx",
    "-secret", "_secret", "-token", "_token", "-access", "_access", "-refresh", "_refresh",
    "loopback", "definitely", "wrong", "smoke", "-password", "_password", "-pass", "_pass",
)
PLACEHOLDER_VALUES = {
    "***", "...", "…", "redacted", "[redacted]", "<redacted>", "«redacted»", "none",
    "null", "nil", "true", "false", "undefined", "password", "secret", "token",
}
DEFAULT_EMAIL_ALLOW = {
    "git@github.com", "support@nousresearch.com", "security@nousresearch.com",
    "privacy@nousresearch.com", "a@b.com", "user@example.com", "owner@example.com",
    "test@example.com",
}
DEFAULT_EMAIL_DOMAIN_ALLOW = {
    "example.com", "example.org", "example.net", "example.test", "relay.example.test",
    "b.com", "b.co", "test", "localhost",
}
DEFAULT_ALLOW_VALUES = {
    "fixture-token", "synthetic-token", "synthetic-key", "synthetic-real-key",
    "synthetic-revealed", "sk-abcdefgh1234", "top-secret", "secret-token", "secret-ticket",
}


def utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def is_placeholder(value: str) -> bool:
    v = value.strip().strip("'\"`")
    if not v:
        return True
    lower = v.lower()
    if lower in PLACEHOLDER_VALUES or lower in DEFAULT_ALLOW_VALUES:
        return True
    if any(tok in lower for tok in PLACEHOLDER_SUBSTRINGS):
        return True
    if "_" in v and re.fullmatch(r"[A-Z][A-Z0-9_]{3,}", v):
        return True  # ENV var/key name, not a secret value
    if v.endswith("="):
        return True
    if v.startswith(("$", "${", "{{", "<", "«redacted", "%(", "os.environ", "process.env", "getenv(")):
        return True
    if v.endswith(">") and v.startswith("<"):
        return True
    if re.fullmatch(r"[xX*.<>{}\[\]_\-/$]+", v):
        return True
    if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*\([^)]*\)", v):  # function call expression
        return True
    return False


class Allowlist:
    def __init__(self, data: dict | None):
        data = data or {}
        self.paths = [str(x) for x in (data.get("paths") or [])]
        self.values = {str(x) for x in (data.get("values") or [])}
        self.patterns = []
        for p in data.get("patterns") or []:
            try:
                self.patterns.append(re.compile(str(p)))
            except re.error:
                pass
        self.emails = {str(x).lower() for x in (data.get("emails") or [])}
        self.domains = {str(x).lower().lstrip("@") for x in (data.get("domains") or [])}
        self.phones = {str(x) for x in (data.get("phones") or [])}

    def path_allowed(self, rel_path: str) -> bool:
        for pat in self.paths:
            if fnmatch.fnmatch(rel_path, pat):
                return True
            if "/" not in pat and fnmatch.fnmatch(os.path.basename(rel_path), pat):
                return True
        return False

    def value_allowed(self, value: str) -> bool:
        if value in self.values or value.strip() in self.values:
            return True
        if is_placeholder(value):
            return True
        return any(rx.search(value) for rx in self.patterns)

    def email_allowed(self, email: str) -> bool:
        low = email.lower()
        if low in self.emails or low in DEFAULT_EMAIL_ALLOW:
            return True
        local, _, domain = low.partition("@")
        if local in {"user", "owner", "test", "a", "noreply", "no-reply", "example"}:
            return True
        return domain in self.domains or domain in DEFAULT_EMAIL_DOMAIN_ALLOW

    def phone_allowed(self, phone: str) -> bool:
        return phone in self.phones


def is_binary(data: bytes) -> bool:
    if b"\x00" in data[:BINARY_SAMPLE]:
        return True
    sample = data[:BINARY_SAMPLE]
    if not sample:
        return False
    # Heuristic: many non-text control bytes.
    control = sum(1 for b in sample if b < 9 or (13 < b < 32))
    return control / len(sample) > 0.15


def forbidden_file(rel_path: str):
    name = os.path.basename(rel_path)
    lower = name.lower()
    ext = os.path.splitext(lower)[1]
    if lower == ".env":
        return "forbidden_file:env"
    if lower.startswith(".env.") and lower not in ALLOWED_ENV_TEMPLATES:
        return "forbidden_file:env"
    if lower in FORBIDDEN_BASENAMES:
        return "forbidden_file:credential_file"
    if ext in FORBIDDEN_EXT:
        return f"forbidden_file:{ext.lstrip('.')}"
    return None



def assignment_key_ignored(key: str, line: str) -> bool:
    low = key.lower()
    if low.endswith((
        "_file", "_path", "_header", "_type", "_url", "_uri", "_name", "_id", "_env", "_var",
        "_count", "_re", "_regex", "header", "file", "path", "url", "uri", "name", "count",
        "present", "type",
    )):
        return True
    if low in {"token_type", "token_file", "token_header", "access_token_type", "refresh_token_type"}:
        return True
    if low.endswith("tokens") and low not in {"access_tokens", "refresh_tokens"}:
        return True
    stripped = line.lstrip()
    if stripped.startswith("case ") and " = \"" in line:
        return True
    if "re.compile" in line or "Regex(" in line or "NSRegularExpression" in line:
        return True
    if "startswith(" in line or "endswith(" in line or " in os.environ" in line:
        return True
    return False


def scan_file(path: Path, rel_path: str, root: Path, allowlist: Allowlist, max_bytes: int):
    findings = []
    errors = []
    try:
        size = path.stat().st_size
    except OSError as exc:
        return findings, [f"{rel_path}: cannot stat file ({type(exc).__name__})"]

    forbidden = forbidden_file(rel_path)
    if forbidden:
        findings.append({"severity": "error", "type": forbidden, "path": rel_path, "line": None})
        return findings, errors

    if size > max_bytes:
        findings.append({"severity": "error", "type": "large_file", "path": rel_path, "line": None,
                         "detail": f"size={size} > max_file_bytes={max_bytes}"})
        return findings, errors

    try:
        raw = path.read_bytes()
    except OSError as exc:
        return findings, [f"{rel_path}: cannot read file ({type(exc).__name__})"]

    binary = is_binary(raw)
    ext = os.path.splitext(rel_path.lower())[1]
    if binary:
        if ext not in ALLOWED_BINARY_EXT:
            findings.append({"severity": "warning", "type": "unexpected_binary", "path": rel_path,
                             "line": None, "detail": f"size={size}"})
        return findings, errors

    text = raw.decode("utf-8", "replace")
    lines = text.splitlines()

    def line_of(pos: int) -> int:
        return text.count("\n", 0, pos) + 1

    # Token patterns
    for kind, rx in TOKEN_PATTERNS:
        for m in rx.finditer(text):
            value = m.group(1) if m.lastindex else m.group(0)
            if kind == "url_credentials":
                host = value.rsplit("@", 1)[-1]
                if any(x in host for x in ("example", "test", "localhost", "127.0.0.1", "0.0.0.0", "[::1]")) or "user:pass@" in value:
                    continue
            if allowlist.value_allowed(value):
                continue
            findings.append({"severity": "error", "type": kind, "path": rel_path,
                             "line": line_of(m.start())})

    # Credential-looking assignments (quoted values only)
    for m in ASSIGNMENT_RE.finditer(text):
        key = m.group(1)
        value = next((g for g in m.groups()[1:] if g is not None), "")
        line_no = line_of(m.start())
        line_text = lines[line_no - 1] if 0 < line_no <= len(lines) else ""
        if assignment_key_ignored(key, line_text):
            continue
        if isinstance(value, str) and ("/" in value or "\\" in value) and " " not in value:
            continue  # path-like value, not a secret
        if allowlist.value_allowed(value):
            continue
        findings.append({"severity": "error", "type": "credential_assignment", "path": rel_path,
                         "line": line_no})

    # Unquoted shell/ENV style assignments
    for m in UNQUOTED_ASSIGN_RE.finditer(text):
        key = m.group(1)
        value = m.group(2)
        line_no = line_of(m.start())
        line_text = lines[line_no - 1] if 0 < line_no <= len(lines) else ""
        if assignment_key_ignored(key, line_text):
            continue
        if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_.]*", value) and not re.search(r"\d", value):
            continue  # variable/reference, not a literal
        if "(" in value or ")" in value:
            continue  # function call expression
        if allowlist.value_allowed(value):
            continue
        findings.append({"severity": "error", "type": "credential_assignment", "path": rel_path,
                         "line": line_of(m.start())})

    # Emails (warnings)
    for m in EMAIL_RE.finditer(text):
        email = m.group(0)
        if allowlist.email_allowed(email):
            continue
        # Ignore email-like text inside URLs with userinfo (already covered by url_credentials).
        start = m.start()
        prefix = text[max(0, start - 12):start]
        if "://" in prefix and ":" in prefix:
            continue
        findings.append({"severity": "warning", "type": "email_address", "path": rel_path,
                         "line": line_of(start)})

    # Phone numbers (warnings; require context or +86/separators to cut false positives)
    for m in PHONE_RE.finditer(text):
        phone = m.group(0)
        if allowlist.phone_allowed(phone) or "0000000000" in phone:
            continue
        line_start = text.rfind("\n", 0, m.start()) + 1
        line_end = text.find("\n", m.end())
        if line_end == -1:
            line_end = len(text)
        context_line = text[line_start:line_end]
        has_context = bool(PHONE_CONTEXT_RE.search(context_line))
        formatted = bool(re.search(r"[-\s]", phone) or phone.startswith("+86"))
        if not (has_context or formatted):
            continue
        findings.append({"severity": "warning", "type": "phone_number", "path": rel_path,
                         "line": line_of(m.start())})
    return findings, errors


def run(root: Path, allowlist: Allowlist, max_bytes: int) -> dict:
    findings = []
    errors = []
    files_scanned = 0
    bytes_scanned = 0
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for name in sorted(filenames):
            path = Path(dirpath) / name
            try:
                rel = str(path.relative_to(root)).replace(os.sep, "/")
            except ValueError:
                continue
            if allowlist.path_allowed(rel):
                continue
            if path.is_symlink():
                continue
            try:
                if path.stat().st_size > 0:
                    bytes_scanned += path.stat().st_size
            except OSError:
                continue
            files_scanned += 1
            file_findings, file_errors = scan_file(path, rel, root, allowlist, max_bytes)
            findings.extend(file_findings)
            errors.extend(file_errors)

    # Stable ordering; de-dupe by (path, line, type)
    seen = set()
    unique = []
    for f in sorted(findings, key=lambda x: (x["path"], x["line"] or 0, x["type"])):
        key = (f["path"], f["line"], f["type"])
        if key in seen:
            continue
        seen.add(key)
        unique.append(f)

    error_count = sum(1 for f in unique if f["severity"] == "error")
    warning_count = sum(1 for f in unique if f["severity"] == "warning")
    by_type = {}
    for f in unique:
        by_type[f["type"]] = by_type.get(f["type"], 0) + 1
    errors.extend(e for e in [] if e)  # file-read errors are kept separately below
    all_errors = list(dict.fromkeys(errors))
    ok = error_count == 0 and not all_errors
    return {
        "ok": ok,
        "exit_code": 0 if ok else 1,
        "checked_at": utc_now(),
        "root": str(root),
        "max_file_bytes": max_bytes,
        "files_scanned": files_scanned,
        "bytes_scanned": bytes_scanned,
        "findings": unique,
        "errors": all_errors,
        "summary": {
            "errors": error_count,
            "warnings": warning_count,
            "by_type": by_type,
        },
    }


def render_text(result: dict) -> str:
    s = result["summary"]
    lines = [
        f"{'OK' if result['ok'] else 'FAIL'} secrets check: files={result['files_scanned']} "
        f"errors={s['errors']} warnings={s['warnings']} "
        f"max_file_bytes={result['max_file_bytes']}",
    ]
    if s["by_type"]:
        lines.append("types: " + ", ".join(f"{k}={v}" for k, v in sorted(s["by_type"].items())))
    for f in result["findings"][:200]:
        loc = f"{f['path']}:{f['line']}" if f.get("line") else f["path"]
        lines.append(f"  [{f['severity']}] {f['type']} {loc}")
    if len(result["findings"]) > 200:
        lines.append(f"  ... ({len(result['findings']) - 200} more)")
    for e in result["errors"][:50]:
        lines.append(f"  [!] {e}")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    default_root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description="Nexus-HermesKit secret/abnormal file scanner (read-only)")
    parser.add_argument("--root", default=str(default_root), help="repository root")
    parser.add_argument("--json", action="store_true", help="print JSON")
    parser.add_argument("--allowlist", default=None, help="optional allowlist JSON")
    parser.add_argument("--max-file-bytes", type=int, default=DEFAULT_MAX_FILE_BYTES,
                        help="flag files larger than this (default 2 MiB)")
    args = parser.parse_args(argv)
    root = Path(args.root).resolve()
    if not root.is_dir():
        print(f"ERROR: root is not a directory: {root}", file=sys.stderr)
        return 1
    allow_data = None
    if args.allowlist:
        ap = Path(args.allowlist)
        if not ap.is_absolute():
            ap = root / ap
        try:
            allow_data = json.loads(ap.read_text(encoding="utf-8"))
            if not isinstance(allow_data, dict):
                raise ValueError("allowlist must be a JSON object")
        except (OSError, ValueError) as exc:
            print(f"ERROR: cannot read allowlist {ap}: {exc}", file=sys.stderr)
            return 1
    allowlist = Allowlist(allow_data)
    result = run(root, allowlist, max(1, args.max_file_bytes))
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(render_text(result))
    return int(result["exit_code"])


if __name__ == "__main__":
    sys.exit(main())
