#!/usr/bin/env python3
"""Nexus-HermesKit unified official-upstream check (public data only).

Watches, in one low-cost run (<=20 HTTP attempts):
  - NousResearch/hermes-agent: stable/canary Release, main HEAD, key protocol-file commits
  - NousResearch/hermes-official-plugins: main HEAD and hermes-mobile-app-connector version/schema
  - plugin-catalog pin for the mobile connector
  - App Store US version for id6807440627
  - official Mobile / Webapp Auth docs (content hash + line diff)
  - NousResearch org repositories (new repo / iOS-Swift client source detection)
  - GitHub Security Advisories for hermes-agent

Use --json for machine output. No private API, no user data, no secrets printed.
Optional GitHub token is read from /opt/data/.github_token into process memory only.
"""

from __future__ import annotations

import argparse
import copy
import difflib
import hashlib
import json
import os
import re
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent
STATE_PATH = ROOT / "state.json"
SNAPSHOT_DIR = ROOT / "snapshots"
CACHE_DIR = ROOT / "cache"
RUN_LOG = ROOT / "runs.jsonl"
BASELINE_PATH = ROOT / "BASELINE.md"
TOKEN_PATH = Path("/opt/data/.github_token")

MAX_REQUESTS = 20
REQUEST_TIMEOUT = 15
MAX_ATTEMPTS = 2
RETRY_HTTP = {429, 500, 502, 503, 504}
UA = "NHK-upstream-check/1.0 (public upstream monitoring; no credentials in logs)"

HERMES_REPO = "NousResearch/hermes-agent"
PLUGINS_REPO = "NousResearch/hermes-official-plugins"

PROTOCOL_FILES = [
    "gateway/session_contract.py",
    "gateway/session_controls.py",
    "tui_gateway/contracts/canonical_sessions.py",
    "tui_gateway/contracts/events.py",
    "hermes_cli/web_server_chat.py",
    "hermes_cli/dashboard_auth/routes.py",
]

DOCS = {
    "mobile": "https://hermesagent.com/docs/user-guide/mobile.md",
    "webapp_auth": "https://hermesagent.com/docs/user-guide/features/webapp-auth.md",
}
APP_STORE_URL = "https://itunes.apple.com/lookup?id=6807440627&country=us"
MOBILE_CATALOG_URL = (
    "https://raw.githubusercontent.com/NousResearch/hermes-agent/main/"
    "plugin-catalog/hermes-mobile-app-connector.yaml"
)
PLUGIN_YAML_URL = (
    "https://raw.githubusercontent.com/NousResearch/hermes-official-plugins/main/"
    "hermes-mobile-app-connector/plugin.yaml"
)
PLUGIN_OPENAPI_URL = (
    "https://raw.githubusercontent.com/NousResearch/hermes-official-plugins/main/"
    "hermes-mobile-app-connector/openapi.yaml"
)

IOS_REPO_RE = re.compile(
    r"\b(ios|iphone|ipad|swift|swiftui|xcodeproj|xcworkspace|android|mobile[ -]?(app|client)|"
    r"hermes[ -]?mobile)\b",
    re.I,
)
MOBILE_RELEASE_RE = re.compile(
    r"mobile|ios|iphone|ipad|live activity|dynamic island|push notif|apns|fcm|"
    r"notification|connector|device access|webapp auth|native oauth|oauth",
    re.I,
)


def now_utc() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def stamp_compact() -> str:
    return datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def atomic_write(path: Path, text: str, mode: int = 0o644) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + f".tmp.{os.getpid()}")
    tmp.write_text(text, encoding="utf-8")
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def load_token() -> tuple[str, str]:
    """Return (token, source) without ever logging or echoing the value."""
    try:
        if TOKEN_PATH.is_file():
            value = TOKEN_PATH.read_text(encoding="utf-8").strip()
            if value:
                return value, "file"
    except OSError:
        pass
    for key in ("GH_TOKEN", "GITHUB_TOKEN"):
        value = (os.environ.get(key) or "").strip()
        if value:
            return value, "env"
    return "", "none"


class Budget:
    def __init__(self, limit: int):
        self.limit = limit
        self.total = 0
        self.api = 0
        self.raw = 0
        self.retries = 0
        self.by_source: dict[str, int] = {}
        self.errors: list[str] = []

    @property
    def remaining(self) -> int:
        return max(0, self.limit - self.total)

    def take(self, source: str, *, api: bool, retry: bool = False) -> bool:
        if self.total >= self.limit:
            return False
        self.total += 1
        if api:
            self.api += 1
        else:
            self.raw += 1
        if retry:
            self.retries += 1
        self.by_source[source] = self.by_source.get(source, 0) + 1
        return True


class Fetcher:
    def __init__(self, budget: Budget, token: str):
        self.budget = budget
        self.token = token
        self.token_source = "none" if not token else "loaded"
        self.errors: list[str] = []

    def _headers(self, *, api: bool) -> dict[str, str]:
        headers = {"User-Agent": UA, "Accept": "*/*"}
        if api:
            headers["Accept"] = "application/vnd.github+json"
            headers["X-GitHub-Api-Version"] = "2022-11-28"
            if self.token:
                headers["Authorization"] = f"Bearer {self.token}"
        return headers

    def get(self, url: str, *, source: str, api: bool, timeout: int = REQUEST_TIMEOUT):
        """Return (ok, data_or_error). data is bytes when binary else str."""
        last_err = ""
        for attempt in range(MAX_ATTEMPTS):
            if not self.budget.take(source, api=api, retry=attempt > 0):
                last_err = "budget_exhausted"
                break
            req = urllib.request.Request(url, headers=self._headers(api=api))
            try:
                with urllib.request.urlopen(req, timeout=timeout) as resp:
                    raw = resp.read()
                    return True, raw
            except urllib.error.HTTPError as exc:
                code = exc.code
                last_err = f"HTTP {code}"
                if code in RETRY_HTTP and attempt + 1 < MAX_ATTEMPTS and self.budget.remaining > 0:
                    time.sleep(1.2 if attempt == 0 else 2.5)
                    continue
                break
            except (urllib.error.URLError, TimeoutError, socket.timeout, OSError) as exc:
                last_err = type(exc).__name__
                if attempt + 1 < MAX_ATTEMPTS and self.budget.remaining > 0:
                    time.sleep(1.2 if attempt == 0 else 2.5)
                    continue
                break
        msg = f"{source}: {last_err}"
        self.errors.append(msg)
        return False, last_err


def json_load(raw: bytes):
    return json.loads(raw.decode("utf-8", "replace"))


def first_line(text: str, limit: int = 160) -> str:
    line = (text or "").strip().splitlines()[0] if (text or "").strip() else ""
    return line[:limit]


def commit_summary(obj: dict) -> dict:
    commit = obj.get("commit") or {}
    committer = commit.get("committer") or {}
    author = commit.get("author") or {}
    message = commit.get("message") or ""
    return {
        "sha": obj.get("sha", ""),
        "date": committer.get("date") or author.get("date") or "",
        "message": first_line(message),
    }


def parse_kv_yaml(text: str, keys: list[str]) -> dict:
    out: dict = {}
    for line in text.splitlines():
        m = re.match(r"^\s*([A-Za-z0-9_]+):\s*(.*?)\s*$", line)
        if not m:
            continue
        key, val = m.group(1), m.group(2)
        if key not in keys:
            continue
        if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
            val = val[1:-1]
        if key == "default":
            out[key] = val.lower() == "true"
        else:
            out[key] = val
    return out


def fetch_main_head(f: Fetcher, repo: str) -> dict | None:
    url = f"https://api.github.com/repos/{repo}/commits?sha=main&per_page=1"
    ok, raw = f.get(url, source=f"{repo}:head", api=True)
    if not ok:
        return None
    try:
        data = json_load(raw)
        if isinstance(data, list) and data:
            return commit_summary(data[0])
    except Exception:
        f.errors.append(f"{repo}:head parse_error")
    return None


def fetch_path_commit(f: Fetcher, repo: str, path: str) -> dict | None:
    url = (
        f"https://api.github.com/repos/{repo}/commits?sha=main&path="
        f"{urllib.parse.quote(path, safe='/')}&per_page=1"
    )
    ok, raw = f.get(url, source=f"{repo}:file:{path}", api=True)
    if not ok:
        return None
    try:
        data = json_load(raw)
        if isinstance(data, list) and data:
            return commit_summary(data[0])
    except Exception:
        f.errors.append(f"{repo}:file:{path} parse_error")
    return None


def fetch_releases(f: Fetcher) -> dict | None:
    url = f"https://api.github.com/repos/{HERMES_REPO}/releases?per_page=10"
    ok, raw = f.get(url, source="hermes-agent:releases", api=True)
    if not ok:
        return None
    try:
        data = json_load(raw)
        if not isinstance(data, list):
            return None
        stable = next((r for r in data if not str(r.get("tag_name", "")).startswith("canary.")), None)
        canary = next((r for r in data if str(r.get("tag_name", "")).startswith("canary.")), None)

        def pick(r):
            if not r:
                return None
            body = r.get("body") or ""
            lines = []
            for line in body.splitlines():
                s = line.strip()
                if s and MOBILE_RELEASE_RE.search(s):
                    lines.append(s[:240])
                if len(lines) >= 8:
                    break
            return {
                "tag": r.get("tag_name") or "",
                "name": r.get("name") or "",
                "published_at": r.get("published_at") or "",
                "mobile_lines": lines,
            }

        return {"stable": pick(stable), "canary": pick(canary)}
    except Exception:
        f.errors.append("hermes-agent:releases parse_error")
        return None


def fetch_org_repos(f: Fetcher) -> dict | None:
    url = "https://api.github.com/orgs/NousResearch/repos?per_page=100&sort=created&direction=desc"
    ok, raw = f.get(url, source="org:repos", api=True)
    if not ok:
        return None
    try:
        data = json_load(raw)
        if not isinstance(data, list):
            return None
        repos = []
        for r in data:
            name = str(r.get("name") or "")
            desc = str(r.get("description") or "")
            repos.append({
                "name": name,
                "description": desc[:240],
                "html_url": str(r.get("html_url") or ""),
                "archived": bool(r.get("archived")),
                "created_at": str(r.get("created_at") or ""),
                "language": r.get("language") or "",
            })
        candidates = [r for r in repos if IOS_REPO_RE.search(f"{r['name']} {r['description']}")]
        return {"repos": repos, "ios_candidates": candidates}
    except Exception:
        f.errors.append("org:repos parse_error")
        return None


def fetch_advisories(f: Fetcher) -> list | None:
    url = f"https://api.github.com/repos/{HERMES_REPO}/security-advisories?per_page=10"
    ok, raw = f.get(url, source="hermes-agent:advisories", api=True)
    if not ok:
        return None
    try:
        data = json_load(raw)
        if not isinstance(data, list):
            return None
        out = []
        for a in data:
            vulns = a.get("vulnerabilities") or []
            ranges = []
            for v in vulns:
                r = v.get("vulnerable_version_range")
                if r:
                    ranges.append(str(r))
            out.append({
                "ghsa_id": str(a.get("ghsa_id") or ""),
                "severity": str(a.get("severity") or ""),
                "published_at": str(a.get("published_at") or ""),
                "summary": str(a.get("summary") or ""),
                "cve_id": a.get("cve_id") or "",
                "vulnerable_version_range": ranges,
            })
        out.sort(key=lambda x: x["ghsa_id"])
        return out
    except Exception:
        f.errors.append("hermes-agent:advisories parse_error")
        return None


def fetch_catalog(f: Fetcher) -> dict | None:
    ok, raw = f.get(MOBILE_CATALOG_URL, source="hermes-agent:catalog", api=False)
    if not ok:
        return None
    try:
        text = raw.decode("utf-8", "replace")
        parsed = parse_kv_yaml(
            text,
            ["sha", "version", "requires_hermes", "default", "tier", "subdir", "name"],
        )
        parsed["raw_sha256"] = sha256_bytes(raw)
        return parsed
    except Exception:
        f.errors.append("hermes-agent:catalog parse_error")
        return None


def fetch_connector(f: Fetcher) -> dict | None:
    out: dict = {}
    ok, raw = f.get(PLUGIN_YAML_URL, source="plugins:connector/plugin.yaml", api=False)
    if ok:
        text = raw.decode("utf-8", "replace")
        parsed = parse_kv_yaml(text, ["version", "requires_hermes", "manifest_version", "name"])
        parsed["plugin_yaml_sha256"] = sha256_bytes(raw)
        out.update(parsed)
    else:
        out["plugin_yaml_error"] = True

    ok2, raw2 = f.get(PLUGIN_OPENAPI_URL, source="plugins:connector/openapi.yaml", api=False)
    if ok2:
        text2 = raw2.decode("utf-8", "replace")
        m = re.search(r"^\s*version:\s*['\"]?([^'\"\n]+)", text2, re.M)
        out["openapi_version"] = (m.group(1).strip() if m else "")
        out["openapi_sha256"] = sha256_bytes(raw2)
    else:
        out["openapi_error"] = True
    return out


def fetch_app_store(f: Fetcher) -> dict | None:
    ok, raw = f.get(APP_STORE_URL, source="appstore:us", api=False)
    if not ok:
        return None
    try:
        data = json_load(raw)
        results = data.get("results") or []
        if not results:
            return {"result_count": 0}
        r = results[0]
        return {
            "result_count": len(results),
            "name": r.get("trackName") or "",
            "bundle_id": r.get("bundleId") or "",
            "version": r.get("version") or "",
            "released": r.get("currentVersionReleaseDate") or "",
            "min_os": r.get("minimumOsVersion") or "",
            "languages": r.get("languageCodesISO2A") or [],
            "price": r.get("formattedPrice") or "",
        }
    except Exception:
        f.errors.append("appstore:us parse_error")
        return None


def fetch_doc(f: Fetcher, key: str, url: str) -> tuple[str | None, bytes | None]:
    ok, raw = f.get(url, source=f"docs:{key}", api=False)
    if not ok:
        return None, None
    text = raw.decode("utf-8", "replace")
    return text, raw


def summarize_doc_diff(old: str, new: str, max_samples: int = 6) -> dict:
    diff_lines = list(
        difflib.unified_diff(
            old.splitlines(), new.splitlines(), fromfile="previous", tofile="current", n=0, lineterm=""
        )
    )
    added = sum(1 for l in diff_lines if l.startswith("+") and not l.startswith("+++"))
    removed = sum(1 for l in diff_lines if l.startswith("-") and not l.startswith("---"))
    samples = [
        l[:220] for l in diff_lines if (l.startswith("+") or l.startswith("-"))
        and not l.startswith("+++") and not l.startswith("---")
    ][:max_samples]
    return {
        "added": added,
        "removed": removed,
        "samples": samples,
        "diff_text": "\n".join(diff_lines),
    }


def fetch_compare(f: Fetcher, old_sha: str, new_sha: str) -> list[dict] | None:
    if not old_sha or not new_sha or old_sha == new_sha:
        return None
    url = f"https://api.github.com/repos/{HERMES_REPO}/compare/{old_sha}...{new_sha}"
    ok, raw = f.get(url, source="hermes-agent:compare", api=True, timeout=20)
    if not ok:
        return None
    try:
        data = json_load(raw)
        files = []
        for fobj in (data.get("files") or [])[:40]:
            files.append({
                "filename": fobj.get("filename") or "",
                "status": fobj.get("status") or "",
                "additions": fobj.get("additions") or 0,
                "deletions": fobj.get("deletions") or 0,
            })
        return files
    except Exception:
        f.errors.append("hermes-agent:compare parse_error")
        return None


def as_dict(x):
    return x if isinstance(x, dict) else {}


def tag_of(release) -> str:
    return str(as_dict(release).get("tag") or "")


def compare_states(old: dict, new: dict, compare_files: list[dict] | None) -> list[dict]:
    """Return semantic change records from old data to new data."""
    changes: list[dict] = []

    def add(category: str, severity: str, title: str, detail: str = "", **extra):
        rec = {"category": category, "severity": severity, "title": title, "detail": detail}
        rec.update(extra)
        changes.append(rec)

    oh = as_dict(as_dict(old.get("hermes_agent")).get("head"))
    nh = as_dict(as_dict(new.get("hermes_agent")).get("head"))
    if oh.get("sha") and nh.get("sha") and oh["sha"] != nh["sha"]:
        detail = f"{oh['sha'][:12]} -> {nh['sha'][:12]} | {nh.get('message', '')}"
        if compare_files:
            detail += " | files: " + ", ".join(
                f"{x['filename']} (+{x['additions']}/-{x['deletions']})" for x in compare_files[:12]
            )
        add("commit", "low", "hermes-agent main HEAD 变化", detail,
            old=oh["sha"], new=nh["sha"], files=compare_files or [])

    # protocol-file commits
    opf = as_dict(as_dict(old.get("hermes_agent")).get("protocol_files"))
    npf = as_dict(as_dict(new.get("hermes_agent")).get("protocol_files"))
    for path in PROTOCOL_FILES:
        o, n = as_dict(opf.get(path)), as_dict(npf.get(path))
        if o.get("sha") and n.get("sha") and o["sha"] != n["sha"]:
            add("protocol", "high", f"协议文件变化：{path}",
                f"{o['sha'][:12]} -> {n['sha'][:12]} | {n.get('message', '')}",
                path=path, old=o["sha"], new=n["sha"])

    # releases
    ors = as_dict(as_dict(old.get("hermes_agent")).get("releases"))
    nrs = as_dict(as_dict(new.get("hermes_agent")).get("releases"))
    ost, nst = as_dict(ors.get("stable")), as_dict(nrs.get("stable"))
    if tag_of(ost) and tag_of(nst) and tag_of(ost) != tag_of(nst):
        lines = nst.get("mobile_lines") or []
        detail = f"{tag_of(ost)} -> {tag_of(nst)} ({nst.get('published_at', '')})"
        if lines:
            detail += " | mobile: " + " / ".join(lines[:4])
        add("release", "high", f"hermes-agent 稳定版 Release 变化：{tag_of(ost)} -> {tag_of(nst)}",
            detail, old=tag_of(ost), new=tag_of(nst), mobile_lines=lines)
    oc, nc = as_dict(ors.get("canary")), as_dict(nrs.get("canary"))
    if tag_of(oc) and tag_of(nc) and tag_of(oc) != tag_of(nc):
        add("release-canary", "low", f"hermes-agent canary 变化：{tag_of(oc)} -> {tag_of(nc)}",
            f"{tag_of(oc)} -> {tag_of(nc)} ({nc.get('published_at', '')})",
            old=tag_of(oc), new=tag_of(nc))

    # official plugins
    oph = as_dict(as_dict(old.get("official_plugins")).get("head"))
    nph = as_dict(as_dict(new.get("official_plugins")).get("head"))
    if oph.get("sha") and nph.get("sha") and oph["sha"] != nph["sha"]:
        add("plugin-commit", "low", "hermes-official-plugins main HEAD 变化",
            f"{oph['sha'][:12]} -> {nph['sha'][:12]} | {nph.get('message', '')}",
            old=oph["sha"], new=nph["sha"])

    oc = as_dict(as_dict(old.get("official_plugins")).get("connector"))
    nc = as_dict(as_dict(new.get("official_plugins")).get("connector"))
    if oc.get("version") and nc.get("version") and oc["version"] != nc["version"]:
        add("connector", "high", "hermes-mobile-app-connector 版本变化",
            f"{oc['version']} -> {nc['version']} (requires_hermes {nc.get('requires_hermes', '?')})",
            old=oc["version"], new=nc["version"])
    elif oc.get("version") and nc.get("version") and (
        oc.get("requires_hermes") != nc.get("requires_hermes")
    ):
        add("connector", "high", "connector requires_hermes 变化",
            f"{oc.get('requires_hermes')} -> {nc.get('requires_hermes')}",
            old=oc.get("requires_hermes"), new=nc.get("requires_hermes"))
    elif oc.get("plugin_yaml_sha256") and nc.get("plugin_yaml_sha256") and (
        oc["plugin_yaml_sha256"] != nc["plugin_yaml_sha256"]
    ):
        add("connector", "medium", "connector plugin.yaml 变化", "版本号未变但插件清单内容变化")
    if oc.get("openapi_sha256") and nc.get("openapi_sha256") and (
        oc["openapi_sha256"] != nc["openapi_sha256"]
    ):
        add("connector", "high", "connector openapi.yaml 协议契约变化",
            "openapi 内容变化；需复核配对/设备路由与 schema",
            old=oc.get("openapi_version"), new=nc.get("openapi_version"))

    # catalog
    ocat = as_dict(old.get("catalog_mobile"))
    ncat = as_dict(new.get("catalog_mobile"))
    if ocat.get("raw_sha256") and ncat.get("raw_sha256") and ocat["raw_sha256"] != ncat["raw_sha256"]:
        fields = []
        for k in ("version", "sha", "requires_hermes", "default"):
            if ocat.get(k) != ncat.get(k):
                fields.append(f"{k}: {ocat.get(k)} -> {ncat.get(k)}")
        add("catalog", "high" if any(k in ("sha", "version", "requires_hermes") for k in fields) else "medium",
            "移动 connector 插件目录条目变化", "; ".join(fields) or "描述/元数据变化")

    # app store
    oa = as_dict(old.get("app_store"))
    na = as_dict(new.get("app_store"))
    for key, label, sev in (
        ("version", "版本", "medium"),
        ("released", "发布日期", "low"),
        ("min_os", "最低 iOS", "medium"),
        ("languages", "语言列表", "medium"),
    ):
        if oa.get(key) != na.get(key) and (oa.get(key) or na.get(key)):
            add("appstore", sev, f"App Store {label}变化", f"{oa.get(key)} -> {na.get(key)}",
                old=oa.get(key), new=na.get(key))

    # docs
    od = as_dict(old.get("docs"))
    nd = as_dict(new.get("docs"))
    for key in DOCS:
        o, n = as_dict(od.get(key)), as_dict(nd.get(key))
        if o.get("sha256") and n.get("sha256") and o["sha256"] != n["sha256"]:
            add("docs", "medium", f"官方文档变化：{key}",
                f"行数 {o.get('lines')} -> {n.get('lines')}；内容哈希变化",
                doc=key, old_sha=o["sha256"], new_sha=n["sha256"])

    # org repos
    oo = as_dict(old.get("org"))
    no = as_dict(new.get("org"))
    old_names = {r.get("name") for r in (oo.get("repos") or []) if isinstance(r, dict)}
    new_repos = [r for r in (no.get("repos") or []) if isinstance(r, dict) and r.get("name") not in old_names]
    for r in new_repos[:20]:
        is_ios = bool(IOS_REPO_RE.search(f"{r.get('name')} {r.get('description')}"))
        add("repo", "high" if is_ios else "low",
            ("疑似 iOS/Swift 客户端新仓库！" if is_ios else "NousResearch 新仓库") + f"：{r.get('name')}",
            (r.get("description") or "")[:200], repo=r.get("name"), html_url=r.get("html_url"),
            ios_candidate=is_ios)
    old_cand = {r.get("name") for r in (oo.get("ios_candidates") or []) if isinstance(r, dict)}
    new_cand = [r for r in (no.get("ios_candidates") or [])
                if isinstance(r, dict) and r.get("name") not in old_cand]
    old_new_names = {r.get("name") for r in new_repos}
    for r in new_cand:
        if r.get("name") in old_new_names:
            continue  # already reported when the repo is new
        add("repo", "high", f"仓库新命中 iOS/Swift/移动客户端关键词：{r.get('name')}",
            (r.get("description") or "")[:200], repo=r.get("name"), html_url=r.get("html_url"),
            ios_candidate=True)

    # advisories
    old_adv = {a.get("ghsa_id") for a in (old.get("advisories") or []) if isinstance(a, dict)}
    for a in (new.get("advisories") or []):
        if isinstance(a, dict) and a.get("ghsa_id") not in old_adv:
            sev = str(a.get("severity") or "").lower()
            add("advisory", "high" if sev in ("high", "critical") else "medium",
                f"新安全公告：{a.get('ghsa_id')} ({a.get('severity')})",
                f"{a.get('summary')} | range: {', '.join(a.get('vulnerable_version_range') or [])}",
                advisory=a)

    return changes


def build_impact_and_tasks(changes: list[dict]) -> tuple[list[str], list[str]]:
    impact: list[str] = []
    tasks: list[str] = []
    cats = {c["category"] for c in changes}
    ios = any(c.get("ios_candidate") or "iOS/Swift 客户端" in c["title"] for c in changes)

    if ios:
        impact.append("高优先级：组织内出现疑似 iOS/Swift/移动客户端源码仓库，可能改变 M1“iOS 源码是否公开”的结论。")
        tasks.append("P0：立即复核新仓库的源码/许可证/协议，评估是否可替代闭源客户端假设，并出一页差异报告。")
    if "protocol" in cats:
        impact.append("关键协议文件有新提交：可能涉及 session 权威、事件、鉴权路由或能力清单变化，M3 通信实现需按新契约复核。")
        tasks.append("候选：对比协议文件 commit diff，更新 M3 协议规范/类型定义并跑协议兼容回归。")
    if "release" in cats:
        impact.append("hermes-agent 稳定版 Release 变化：可能包含移动端修复、最低版本或能力变化，需对照 M0 基线与 connector 要求。")
        tasks.append("候选：阅读新 Release Notes 的移动端/协议条目，更新 M0 版本基线并生成兼容影响报告。")
    if "connector" in cats or "catalog" in cats:
        impact.append("移动 connector/目录条目变化：推送/设备协议或最低 Hermes 版本可能变化，影响 M3/M5 与旧 App 兼容。")
        tasks.append("候选：复核 connector 版本/requires_hermes/openapi 与 catalog pin，重跑配对、推送和设备队列回归。")
    if "appstore" in cats:
        impact.append("App Store 版本/最低 iOS/语言变化：影响客户端协议假设、UX 矩阵与真机清单。")
        tasks.append("候选：检查新版本 Release Notes 与 App Store 元数据，安排新版本真机冒烟。")
    if "docs" in cats:
        impact.append("官方 Mobile/Webapp Auth 文档变化：可能改变接入、登录、推送或 Device Access 的公开契约。")
        tasks.append("候选：审查文档 diff，更新 M1 功能矩阵/鉴权说明与真机验证清单。")
    if "advisory" in cats:
        impact.append("出现新的安全公告：需评估受影响版本与移动/网关攻击面，不自动升级生产。")
        tasks.append("候选：确认生产版本是否受影响，评估缓解/升级建议（需用户批准后才执行变更）。")
    if "repo" in cats and not ios:
        impact.append("组织内出现新仓库（非明显 iOS 客户端）：记录并观察用途。")
        tasks.append("低优先级：确认新仓库性质，判断是否纳入上游跟踪清单。")
    if "commit" in cats and not (cats & {"protocol", "release", "connector", "catalog", "docs"}):
        impact.append("hermes-agent main HEAD 有新提交，但未触及已跟踪协议/文档/插件文件。")
        tasks.append("仅记录；若提交说明涉及移动端/协议，再人工复核。")
    if "plugin-commit" in cats and "connector" not in cats and "catalog" not in cats:
        impact.append("hermes-official-plugins main HEAD 有新提交，但 connector 文件未变化；可能是其他插件变更。")
        tasks.append("低优先级：记录并观察，无需移动端动作。")
    if "release-canary" in cats and "release" not in cats:
        impact.append("canary Release 变化（预发布），关注后续稳定版。")
        tasks.append("观察，无需立即动作。")
    if not changes:
        impact.append("无实质变化。")
    # dedupe preserve order
    seen = set()
    impact = [x for x in impact if not (x in seen or seen.add(x))]
    tasks = [x for x in tasks if not (x in seen or seen.add(x))]
    return impact, tasks


def priority_of(changes: list[dict]) -> str:
    if any(c.get("severity") == "high" for c in changes):
        return "high"
    if any(c.get("severity") == "medium" for c in changes):
        return "medium"
    if changes:
        return "low"
    return "none"


def render_baseline_md(data: dict, meta: dict) -> str:
    ha = as_dict(data.get("hermes_agent"))
    head = as_dict(ha.get("head"))
    releases = as_dict(ha.get("releases"))
    stable = as_dict(releases.get("stable"))
    canary = as_dict(releases.get("canary"))
    pf = as_dict(ha.get("protocol_files"))
    cat = as_dict(data.get("catalog_mobile"))
    op = as_dict(data.get("official_plugins"))
    conn = as_dict(op.get("connector"))
    app = as_dict(data.get("app_store"))
    docs = as_dict(data.get("docs"))
    org = as_dict(data.get("org"))
    advs = data.get("advisories") or []
    lines = [
        "# 上游巡检基线报告（Nexus-HermesKit）",
        "",
        f"- 基线时间：{meta.get('baseline_at', '')}",
        f"- 脚本：`tracking/check_upstream.py`（v1）",
        f"- 本次请求：{meta.get('requests', {}).get('total', '?')} / {MAX_REQUESTS}（API {meta.get('requests', {}).get('api', '?')} / raw {meta.get('requests', {}).get('raw', '?')}，重试 {meta.get('requests', {}).get('retries', 0)}）",
        f"- 耗时：{meta.get('duration_ms', '?')} ms；GitHub token：{'已加载（不打印）' if meta.get('token_loaded') else '未使用'}",
        "",
        "## 关键值",
        "",
        f"- hermes-agent main HEAD：`{head.get('sha', '?')}`（{head.get('date', '?')}，{head.get('message', '')}）",
        f"- 稳定 Release：`{stable.get('tag', '?')}`（{stable.get('published_at', '?')}）",
        f"- canary Release：`{canary.get('tag', '?')}`（{canary.get('published_at', '?')}）",
        f"- hermes-official-plugins main HEAD：`{as_dict(op.get('head')).get('sha', '?')}`",
        f"- connector：版本 `{conn.get('version', '?')}`，requires_hermes `{conn.get('requires_hermes', '?')}`，openapi `{conn.get('openapi_version', '?')}`",
        f"- catalog pin：sha `{cat.get('sha', '?')}`，version `{cat.get('version', '?')}`，default `{cat.get('default', '?')}`，requires_hermes `{cat.get('requires_hermes', '?')}`",
        f"- App Store US：`{app.get('name', '?')}`，version `{app.get('version', '?')}`，released `{app.get('released', '?')}`，minOS `{app.get('min_os', '?')}`，languages `{app.get('languages', [])}`，bundle `{app.get('bundle_id', '?')}`",
        f"- 官方文档：mobile `{as_dict(docs.get('mobile')).get('sha256', '?')[:16]}`（{as_dict(docs.get('mobile')).get('lines', '?')} 行）；webapp_auth `{as_dict(docs.get('webapp_auth')).get('sha256', '?')[:16]}`（{as_dict(docs.get('webapp_auth')).get('lines', '?')} 行）",
        f"- 组织仓库：本页 {len(org.get('repos') or [])} 个；iOS/Swift 候选 {len(org.get('ios_candidates') or [])} 个",
        f"- 安全公告：{len(advs)} 条",
        "",
        "## 关键协议文件 commit",
        "",
        "| 文件 | commit | 日期 | 说明 |",
        "|---|---|---|---|",
    ]
    for path in PROTOCOL_FILES:
        c = as_dict(pf.get(path))
        lines.append(f"| `{path}` | `{str(c.get('sha', '?'))[:12]}` | {c.get('date', '?')} | {c.get('message', '')} |")
    lines += [
        "",
        "## 安全公告",
        "",
    ]
    if advs:
        lines += ["| GHSA | 级别 | 发布 | 范围 | 摘要 |", "|---|---|---|---|---|"]
        for a in advs:
            lines.append(f"| {a.get('ghsa_id')} | {a.get('severity')} | {a.get('published_at')} | {', '.join(a.get('vulnerable_version_range') or [])} | {a.get('summary')} |")
    else:
        lines.append("无（或本次抓取失败，见 fetch_errors）。")
    if meta.get("fetch_errors"):
        lines += ["", "## 抓取错误", ""] + [f"- {e}" for e in meta["fetch_errors"]]
    lines += [
        "",
        "## 基线状态文件",
        "",
        "- `tracking/state.json`：最近一次确认的稳定状态（仅实质变化时更新）。",
        "- `tracking/snapshots/`：基线/变化快照（JSON）。",
        "- `tracking/cache/`：文档最近内容缓存（用于生成行级 diff；公开文档）。",
        "- `tracking/runs.jsonl`：每次运行日志（无 token、无正文）。",
        "- 下次运行若全部相同，只输出一行 `NO_CHANGE`；有变化时输出影响与候选任务。",
    ]
    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Nexus-HermesKit official upstream check")
    parser.add_argument("--json", action="store_true", help="print one JSON object")
    parser.add_argument("--max-requests", type=int, default=MAX_REQUESTS, help="hard request cap (default 20)")
    args = parser.parse_args()

    started = time.monotonic()
    checked_at = now_utc()
    budget = Budget(min(max(1, args.max_requests), MAX_REQUESTS))
    token, _token_source = load_token()
    f = Fetcher(budget, token)

    old_state = None
    if STATE_PATH.is_file():
        try:
            old_state = json.loads(STATE_PATH.read_text(encoding="utf-8"))
        except Exception:
            old_state = None
    old_data = as_dict((old_state or {}).get("data")) if old_state else {}
    new_data = copy.deepcopy(old_data)
    fetched_sources: list[str] = []

    # --- hermes-agent -------------------------------------------------------
    head = fetch_main_head(f, HERMES_REPO)
    if head is not None:
        new_data.setdefault("hermes_agent", {})["head"] = head
        fetched_sources.append("hermes_agent.head")

    releases = fetch_releases(f)
    if releases is not None:
        new_data.setdefault("hermes_agent", {})["releases"] = releases
        fetched_sources.append("hermes_agent.releases")

    pf = as_dict(as_dict(new_data.get("hermes_agent")).get("protocol_files"))
    for path in PROTOCOL_FILES:
        c = fetch_path_commit(f, HERMES_REPO, path)
        if c is not None:
            pf[path] = c
            fetched_sources.append(f"protocol:{path}")
    new_data.setdefault("hermes_agent", {})["protocol_files"] = pf

    catalog = fetch_catalog(f)
    if catalog is not None:
        new_data["catalog_mobile"] = catalog
        fetched_sources.append("catalog_mobile")

    # --- plugins ------------------------------------------------------------
    ph = fetch_main_head(f, PLUGINS_REPO)
    new_data.setdefault("official_plugins", {})
    if ph is not None:
        new_data["official_plugins"]["head"] = ph
        fetched_sources.append("plugins.head")
    conn = fetch_connector(f)
    if conn:
        # Merge only successfully fetched fields over previous connector state.
        prev = as_dict(new_data["official_plugins"].get("connector"))
        merged = copy.deepcopy(prev)
        for k, v in conn.items():
            if k != "plugin_yaml_error" and k != "openapi_error":
                merged[k] = v
        new_data["official_plugins"]["connector"] = merged
        fetched_sources.append("connector")

    # --- org / advisories ---------------------------------------------------
    org = fetch_org_repos(f)
    if org is not None:
        new_data["org"] = org
        fetched_sources.append("org")
    advs = fetch_advisories(f)
    if advs is not None:
        new_data["advisories"] = advs
        fetched_sources.append("advisories")

    # --- App Store ----------------------------------------------------------
    app = fetch_app_store(f)
    if app is not None:
        new_data["app_store"] = app
        fetched_sources.append("app_store")

    # --- docs (content + diff against cache) --------------------------------
    doc_diffs: dict[str, dict] = {}
    new_data.setdefault("docs", {})
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    for key, url in DOCS.items():
        text, raw = fetch_doc(f, key, url)
        if text is None or raw is None:
            continue
        old_text = None
        cache_file = CACHE_DIR / f"{key}.md"
        if cache_file.is_file():
            try:
                old_text = cache_file.read_text(encoding="utf-8")
            except OSError:
                old_text = None
        prev_hash = as_dict(as_dict(old_data.get("docs")).get(key)).get("sha256")
        new_hash = sha256_bytes(raw)
        if old_text is not None and new_hash != prev_hash:
            d = summarize_doc_diff(old_text, text)
            doc_diffs[key] = d
        cache_file.write_text(text, encoding="utf-8")
        new_data["docs"][key] = {"sha256": new_hash, "lines": len(text.splitlines())}
        fetched_sources.append(f"docs:{key}")

    # --- compare old->new HEAD (only when changed and budget remains) --------
    compare_files = None
    old_head = as_dict(as_dict(old_data.get("hermes_agent")).get("head"))
    new_head = as_dict(as_dict(new_data.get("hermes_agent")).get("head"))
    if old_head.get("sha") and new_head.get("sha") and old_head["sha"] != new_head["sha"] and budget.remaining > 0:
        compare_files = fetch_compare(f, old_head["sha"], new_head["sha"])

    # --- change detection ----------------------------------------------------
    baseline = old_state is None
    changes = [] if baseline else compare_states(old_data, new_data, compare_files)
    impact, tasks = build_impact_and_tasks(changes)
    priority = "none" if baseline else priority_of(changes)
    status = "baseline" if baseline else ("changed" if changes else "no_change")

    duration_ms = int((time.monotonic() - started) * 1000)
    request_meta = {
        "total": budget.total,
        "api": budget.api,
        "raw": budget.raw,
        "retries": budget.retries,
        "budget": budget.limit,
        "by_source": budget.by_source,
    }

    # Snapshot: baseline or changed only (no-change runs append to runs.jsonl only).
    snapshot_path = None
    if status in ("baseline", "changed"):
        ts = stamp_compact()
        snap = {
            "schema": 1,
            "checked_at": checked_at,
            "status": status,
            "priority": priority,
            "changes": changes,
            "impact": impact,
            "candidate_tasks": tasks,
            "requests": request_meta,
            "data": new_data,
        }
        if doc_diffs:
            snap["doc_diffs"] = {k: {kk: vv for kk, vv in v.items() if kk != "diff_text"} for k, v in doc_diffs.items()}
        SNAPSHOT_DIR.mkdir(parents=True, exist_ok=True)
        snap_path = SNAPSHOT_DIR / f"{ts}_{status}.json"
        atomic_write(snap_path, json.dumps(snap, ensure_ascii=False, indent=2) + "\n")
        snapshot_path = str(snap_path)
        # Save full doc diffs beside the snapshot.
        for key, d in doc_diffs.items():
            if d.get("diff_text"):
                atomic_write(SNAPSHOT_DIR / f"{ts}_docs_{key}.diff", d["diff_text"] + "\n")

        state = {
            "schema": 1,
            "baseline_at": (old_state or {}).get("baseline_at") or checked_at,
            "updated_at": checked_at,
            "data": new_data,
        }
        atomic_write(STATE_PATH, json.dumps(state, ensure_ascii=False, indent=2) + "\n")
        if baseline:
            meta_for_md = {
                "baseline_at": checked_at,
                "requests": request_meta,
                "duration_ms": duration_ms,
                "token_loaded": bool(token),
                "fetch_errors": f.errors,
            }
            atomic_write(BASELINE_PATH, render_baseline_md(new_data, meta_for_md))

    # Log every run (no bodies, no tokens).
    run_entry = {
        "checked_at": checked_at,
        "status": status,
        "priority": priority,
        "changes": len(changes),
        "requests": budget.total,
        "duration_ms": duration_ms,
        "errors": f.errors,
        "snapshot": snapshot_path,
    }
    with RUN_LOG.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(run_entry, ensure_ascii=False) + "\n")

    # One-line summary for no-change and JSON.
    stable_tag = tag_of(as_dict(as_dict(new_data.get("hermes_agent")).get("releases")).get("stable")) or "?"
    summary_bits = [
        f"hermes-agent={str(as_dict(as_dict(new_data.get('hermes_agent')).get('head')).get('sha', '?'))[:8]}",
        f"stable={stable_tag}",
        f"connector={as_dict(as_dict(new_data.get('official_plugins')).get('connector')).get('version', '?')}",
        f"app={as_dict(new_data.get('app_store')).get('version', '?')}",
    ]
    one_line = f"NO_CHANGE {checked_at} " + " ".join(summary_bits) + \
        f" requests={budget.total}/{budget.limit} ({budget.api} api/{budget.raw} raw) ms={duration_ms}" + \
        (f" fetch_errors={len(f.errors)}" if f.errors else "")
    if status == "no_change":
        if args.json:
            out = {
                "schema": 1,
                "checked_at": checked_at,
                "status": status,
                "priority": priority,
                "summary": one_line,
                "changes": [],
                "impact": impact,
                "candidate_tasks": [],
                "requests": request_meta,
                "duration_ms": duration_ms,
                "snapshot": None,
                "fetch_errors": f.errors,
                "current": {
                    "hermes_agent_head": new_head.get("sha"),
                    "stable_release": stable_tag,
                    "connector_version": as_dict(as_dict(new_data.get("official_plugins")).get("connector")).get("version"),
                    "app_store_version": as_dict(new_data.get("app_store")).get("version"),
                },
            }
            print(json.dumps(out, ensure_ascii=False))
        else:
            print(one_line)
        return 0

    if args.json:
        out = {
            "schema": 1,
            "checked_at": checked_at,
            "status": status,
            "priority": priority,
            "summary": one_line if status == "no_change" else f"{status.upper()} {checked_at} " + " ".join(summary_bits),
            "changes": changes,
            "impact": impact,
            "candidate_tasks": tasks,
            "requests": request_meta,
            "duration_ms": duration_ms,
            "snapshot": snapshot_path,
            "fetch_errors": f.errors,
            "current": {
                "hermes_agent_head": new_head.get("sha"),
                "stable_release": stable_tag,
                "connector_version": as_dict(as_dict(new_data.get("official_plugins")).get("connector")).get("version"),
                "app_store_version": as_dict(new_data.get("app_store")).get("version"),
            },
        }
        print(json.dumps(out, ensure_ascii=False))
        return 0

    # Human output
    if status == "baseline":
        print(f"BASELINE {checked_at} " + " ".join(summary_bits) +
              f" requests={budget.total}/{budget.limit} ({budget.api} api/{budget.raw} raw) ms={duration_ms}")
        print(f"Baseline written: {STATE_PATH} and {BASELINE_PATH}")
        print(f"Snapshot: {snapshot_path}")
        if f.errors:
            print("Fetch errors: " + "; ".join(f.errors))
        return 0

    print(f"CHANGED {checked_at} priority={priority} changes={len(changes)} " + " ".join(summary_bits) +
          f" requests={budget.total}/{budget.limit} ms={duration_ms}")
    for c in changes:
        print(f"- [{c['severity']}] {c['title']}: {c['detail'][:500]}")
    if doc_diffs:
        for key, d in doc_diffs.items():
            print(f"- [docs] {key} diff: +{d['added']}/-{d['removed']}")
            for s in d["samples"][:4]:
                print(f"    {s[:200]}")
    print("Impact:")
    for x in impact:
        print(f"- {x}")
    print("Candidate tasks:")
    for x in tasks:
        print(f"- {x}")
    if snapshot_path:
        print(f"Snapshot: {snapshot_path}")
    if f.errors:
        print("Fetch errors: " + "; ".join(f.errors))
    return 0


if __name__ == "__main__":
    sys.exit(main())
