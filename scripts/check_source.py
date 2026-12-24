#!/usr/bin/env python3
"""检查 Nexus 的 AltStore/SideStore source JSON 兼容性与发布一致性。

用法:
  scripts/check_source.py [runs/source.json 路径] [--online] [--verify-sha] [--json]

默认检查 releases/source.json；--online 额外检查 URL 可达与线上 source 是否与本地一致。
退出码: 0=无 error（可有 warning），1=存在 error。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path

EXPECTED_BUNDLE_ID = "com.tianshu.nexus"
EXPECTED_SOURCE_URL = "https://120.53.91.20:8082/nexus/releases/source.json"
HEX_COLOR = re.compile(r"^#?[0-9A-Fa-f]{6}$")
SHA256 = re.compile(r"^[0-9a-fA-F]{64}$")
OS_VERSION = re.compile(r"^\d+(\.\d+){0,2}$")
HTTP_URL = re.compile(r"^https?://", re.I)


class Report:
    def __init__(self) -> None:
        self.items: list[dict] = []

    def add(self, level: str, check: str, message: str, path: str = "") -> None:
        self.items.append({"level": level, "check": check, "path": path, "message": message})

    def error(self, check: str, message: str, path: str = "") -> None:
        self.add("error", check, message, path)

    def warn(self, check: str, message: str, path: str = "") -> None:
        self.add("warn", check, message, path)

    def info(self, check: str, message: str, path: str = "") -> None:
        self.add("info", check, message, path)

    @property
    def errors(self) -> list[dict]:
        return [x for x in self.items if x["level"] == "error"]

    @property
    def warnings(self) -> list[dict]:
        return [x for x in self.items if x["level"] == "warn"]


def is_iso8601(value: object) -> bool:
    if not isinstance(value, str) or not value.strip():
        return False
    text = value.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        datetime.fromisoformat(text)
    except ValueError:
        return False
    # SideStore 的 ISO8601DateFormatter 接受完整日期时间+时区或仅日期。
    if "T" in text and not re.search(r"(Z|[+-]\d\d:?\d\d)$", value.strip()):
        return False
    return True


def check_url(value: object, report: Report, check: str, path: str, required_https: bool = True) -> bool:
    if not isinstance(value, str) or not value.strip():
        report.error(check, "URL 为空", path)
        return False
    if not HTTP_URL.match(value):
        report.error(check, f"不是 http(s) URL: {value!r}", path)
        return False
    if required_https and not value.lower().startswith("https://"):
        report.error(check, f"必须使用 HTTPS: {value!r}", path)
        return False
    return True


def check_source(source: object, report: Report) -> None:
    if not isinstance(source, dict):
        report.error("source", "顶层必须是 JSON 对象")
        return

    name = source.get("name")
    if not isinstance(name, str) or not name.strip():
        report.error("source.name", "name 必填且为非空字符串", "name")

    # SideStore 用 source.version 判断是否启用 v2 权限校验；不填默认 1。
    version = source.get("version", 1)
    if not isinstance(version, int) or isinstance(version, bool) or version < 1:
        report.error("source.version", "version 若存在必须为正整数", "version")
        version = 1
    else:
        report.info("source.version", f"source 格式版本 = {version}（不填时 SideStore 按 1 处理）", "version")
    if version >= 2:
        report.warn(
            "source.version",
            "version>=2 会启用 SideStore 权限核对；需保证 apps[].appPermissions 与 IPA Info.plist/entitlements 完全一致",
            "version",
        )

    for key in ("identifier", "subtitle", "description", "website", "headerURL"):
        if key in source and source[key] is not None and not isinstance(source[key], str):
            report.error(f"source.{key}", f"{key} 必须是字符串", key)

    if isinstance(source.get("description"), str) is False and "description" in source:
        pass

    # AltStore 官方字段名是 description；SideStore 解码映射为 localizedDescription。
    if "identifier" in source and (not isinstance(source["identifier"], str) or not source["identifier"].strip()):
        report.warn("source.identifier", "identifier 为空；SideStore 会回退为来源 URL 归一化值", "identifier")
    if "headerURL" in source:
        if source.get("headerURL") == "":
            report.error(
                "source.headerURL",
                "headerURL 为空字符串会被当作 URL 解码，存在整源解析失败风险；应省略该字段（SideStore 回退到 iconURL）",
                "headerURL",
            )
        else:
            check_url(source.get("headerURL"), report, "source.headerURL", "headerURL")
    if not isinstance(source.get("tintColor"), str) or not HEX_COLOR.match(source.get("tintColor", "")):
        report.warn("source.tintColor", "tintColor 建议为 6 位十六进制（如 #5eead4）；不合法会被 SideStore 判为解码错误", "tintColor")

    for key in ("iconURL",):
        if key in source:
            check_url(source.get(key), report, f"source.{key}", key)
    if "iconURL" not in source:
        report.warn("source.iconURL", "未设置 iconURL，将回退到首个 App 的 iconURL", "iconURL")

    if "website" in source:
        check_url(source.get("website"), report, "source.website", "website")

    apps = source.get("apps")
    if not isinstance(apps, list) or not apps:
        report.error("source.apps", "apps 必填且为非空数组", "apps")
        apps = []

    bundle_ids: list[str] = []
    for i, app in enumerate(apps):
        p = f"apps[{i}]"
        if not isinstance(app, dict):
            report.error("app", "app 必须是对象", p)
            continue
        bid = app.get("bundleIdentifier")
        if not isinstance(bid, str) or not bid:
            report.error("app.bundleIdentifier", "bundleIdentifier 必填", f"{p}.bundleIdentifier")
        else:
            bundle_ids.append(bid)
            if bid != EXPECTED_BUNDLE_ID:
                report.error(
                    "app.bundleIdentifier",
                    f"Bundle ID 必须稳定为 {EXPECTED_BUNDLE_ID}，实际为 {bid!r}",
                    f"{p}.bundleIdentifier",
                )
        for key in ("name", "developerName", "localizedDescription"):
            if not isinstance(app.get(key), str) or not app.get(key, "").strip():
                report.error(f"app.{key}", f"{key} 必填且非空", f"{p}.{key}")
        if "subtitle" in app and not isinstance(app["subtitle"], str):
            report.warn("app.subtitle", "subtitle 应为字符串", f"{p}.subtitle")
        check_url(app.get("iconURL"), report, "app.iconURL", f"{p}.iconURL")
        if "tintColor" in app and (not isinstance(app["tintColor"], str) or not HEX_COLOR.match(app["tintColor"])):
            report.error("app.tintColor", "tintColor 必须是 6 位十六进制", f"{p}.tintColor")
        if "marketplaceID" in app and app.get("marketplaceID") is not None:
            report.error(
                "app.marketplaceID",
                "非公证 App 不得包含 marketplaceID：SideStore 非 MARKETPLACE 构建会拒收整个源（FetchSourceOperation guard app.marketplaceID == nil）",
                f"{p}.marketplaceID",
            )
        if "appPermissions" in app:
            perms = app["appPermissions"]
            if not isinstance(perms, dict):
                report.error("app.appPermissions", "appPermissions 必须是对象", f"{p}.appPermissions")
            else:
                ents = perms.get("entitlements", [])
                if not isinstance(ents, list) or any(not isinstance(x, str) for x in ents):
                    report.error("app.appPermissions.entitlements", "entitlements 必须是字符串数组", f"{p}.appPermissions.entitlements")
                priv = perms.get("privacy", {})
                if not isinstance(priv, dict) or any(not isinstance(k, str) or not isinstance(v, str) or not v for k, v in priv.items()):
                    report.error("app.appPermissions.privacy", "privacy 必须是 字段名→非空 UsageDescription 的字典", f"{p}.appPermissions.privacy")

        versions = app.get("versions")
        if not isinstance(versions, list):
            report.error("app.versions", "versions 必填且为数组", f"{p}.versions")
            versions = []
        if not versions:
            report.warn(
                "app.versions",
                "versions 为空：源可解析，但 SideStore 中该 App 暂无可安装版本（IPA 待构建/发布；不得填伪造条目）",
                f"{p}.versions",
            )
        seen_ids: set[tuple[str, str]] = set()
        for j, ver in enumerate(versions):
            vp = f"{p}.versions[{j}]"
            if not isinstance(ver, dict):
                report.error("version", "version 条目必须是对象", vp)
                continue
            v = ver.get("version")
            b = ver.get("buildVersion")
            if not isinstance(v, str) or not v.strip():
                report.error("version.version", "version 必填", f"{vp}.version")
            if not isinstance(b, str) or not b.strip():
                report.error(
                    "version.buildVersion",
                    "buildVersion 必填（AltStore Source 规范；SideStore 的 versionID 为 version|buildVersion）",
                    f"{vp}.buildVersion",
                )
            else:
                vid = (str(v or ""), b)
                if vid in seen_ids:
                    report.error("version.buildVersion", f"重复版本标识 {vid}", vp)
                seen_ids.add(vid)
            if not isinstance(ver.get("date"), str) or not is_iso8601(ver.get("date")):
                report.error("version.date", "date 必须是 ISO8601（完整时间需带时区，或仅日期）", f"{vp}.date")
            check_url(ver.get("downloadURL"), report, "version.downloadURL", f"{vp}.downloadURL")
            size = ver.get("size")
            if not isinstance(size, int) or isinstance(size, bool) or size <= 0:
                report.error("version.size", "size 必须为正整数（字节）", f"{vp}.size")
            min_os = ver.get("minOSVersion")
            if not isinstance(min_os, str) or not OS_VERSION.match(min_os):
                report.error("version.minOSVersion", "minOSVersion 必填且形如 16.0", f"{vp}.minOSVersion")
            elif min_os != "16.0":
                report.warn("version.minOSVersion", f"minOSVersion={min_os}，当前工程基线为 16.0", f"{vp}.minOSVersion")
            sha = ver.get("sha256")
            if not isinstance(sha, str) or not SHA256.match(sha):
                report.error("version.sha256", "sha256 必须为 64 位十六进制（SideStore 支持并在安装时校验）", f"{vp}.sha256")
            if "localizedDescription" in ver and not isinstance(ver["localizedDescription"], str):
                report.error("version.localizedDescription", "localizedDescription 应为字符串", f"{vp}.localizedDescription")

    if len(set(bundle_ids)) != len(bundle_ids):
        report.error("app.bundleIdentifier", "同一 source 内 bundleIdentifier 不得重复", "apps")

    featured = source.get("featuredApps")
    if featured is not None:
        if not isinstance(featured, list) or any(not isinstance(x, str) for x in featured):
            report.error("source.featuredApps", "featuredApps 必须是字符串数组", "featuredApps")
        else:
            for fid in featured:
                if fid not in bundle_ids:
                    report.warn("source.featuredApps", f"featuredApps 引用了不存在的 bundleIdentifier: {fid}", "featuredApps")

    news = source.get("news", [])
    if not isinstance(news, list):
        report.error("source.news", "news 必须是数组", "news")
        news = []
    news_ids: set[str] = set()
    for i, item in enumerate(news):
        np = f"news[{i}]"
        if not isinstance(item, dict):
            report.error("news", "news 条目必须是对象", np)
            continue
        for key in ("title", "identifier", "caption"):
            if not isinstance(item.get(key), str) or not item.get(key, "").strip():
                report.error(f"news.{key}", f"{key} 必填且非空", f"{np}.{key}")
        nid = item.get("identifier")
        if isinstance(nid, str):
            if nid in news_ids:
                report.error("news.identifier", f"news identifier 重复: {nid}", f"{np}.identifier")
            news_ids.add(nid)
        if not is_iso8601(item.get("date")):
            report.error("news.date", "date 必须是 ISO8601", f"{np}.date")
        if "tintColor" in item and (not isinstance(item["tintColor"], str) or not HEX_COLOR.match(item["tintColor"])):
            report.error("news.tintColor", "tintColor 必须是 6 位十六进制", f"{np}.tintColor")
        if "appID" in item and item["appID"] not in bundle_ids:
            report.warn("news.appID", f"appID 未匹配本 source 中的 App: {item['appID']}", f"{np}.appID")
        if "imageURL" in item and item["imageURL"] not in (None, ""):
            check_url(item["imageURL"], report, "news.imageURL", f"{np}.imageURL")
        if "url" in item and item["url"] not in (None, ""):
            check_url(item["url"], report, "news.url", f"{np}.url")


def check_version_json(source: dict, source_path: Path, report: Report) -> None:
    vpath = source_path.parent / "version.json"
    if not vpath.exists():
        report.warn("version.json", "缺少 version.json（/api/version 依赖它）", str(vpath))
        return
    try:
        vj = json.loads(vpath.read_text(encoding="utf-8"))
    except Exception as exc:
        report.error("version.json", f"解析失败: {exc}", str(vpath))
        return
    apps = source.get("apps") if isinstance(source, dict) else []
    versions = []
    if isinstance(apps, list) and apps and isinstance(apps[0], dict):
        versions = apps[0].get("versions") or []
    if vj.get("available") is True and not versions:
        report.error("version.json", "available=true 但 source.json 无任何版本，属于虚假发布状态", str(vpath))
    history = vj.get("history") or []
    src_versions = {(v.get("version"), v.get("sha256")) for v in versions if isinstance(v, dict)}
    hist_versions = {(h.get("version"), h.get("sha256")) for h in history if isinstance(h, dict)}
    if versions and history and src_versions != hist_versions:
        report.warn("version.json", "history 与 source.json 的 versions 不完全一致", str(vpath))
    if versions:
        top = versions[0]
        if vj.get("latest") != top.get("version"):
            report.warn("version.json", f"latest={vj.get('latest')!r} 与 source 最新版本 {top.get('version')!r} 不一致", str(vpath))
        if vj.get("sha256") != top.get("sha256"):
            report.warn("version.json", "顶层 sha256 与 source 最新版本不一致", str(vpath))
    else:
        report.info("version.json", f"latest={vj.get('latest')!r}, current={vj.get('current')!r}, available={vj.get('available')!r}（IPA 待构建）", str(vpath))


def fetch(url: str, method: str = "HEAD", timeout: int = 20) -> tuple[int, dict, bytes]:
    req = urllib.request.Request(url, method=method, headers={"User-Agent": "nexus-source-check/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, dict(resp.headers), resp.read(1 << 20)
    except urllib.error.HTTPError as exc:
        if method == "HEAD" and exc.code in (403, 405):
            req = urllib.request.Request(url, headers={"User-Agent": "nexus-source-check/1.0", "Range": "bytes=0-0"})
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.status, dict(resp.headers), resp.read(1024)
        return exc.code, dict(exc.headers or {}), b""
    except Exception as exc:
        return 0, {}, str(exc).encode()


def check_online(source: dict, source_path: Path, report: Report, expected_source_url: str, verify_sha: bool) -> None:
    urls: list[tuple[str, str]] = []
    if isinstance(source.get("iconURL"), str):
        urls.append(("source.iconURL", source["iconURL"]))
    if isinstance(source.get("headerURL"), str) and source["headerURL"]:
        urls.append(("source.headerURL", source["headerURL"]))
    if isinstance(source.get("website"), str):
        urls.append(("source.website", source["website"]))
    apps = source.get("apps") if isinstance(source.get("apps"), list) else []
    for i, app in enumerate(apps):
        if not isinstance(app, dict):
            continue
        if isinstance(app.get("iconURL"), str):
            urls.append((f"apps[{i}].iconURL", app["iconURL"]))
        versions = app.get("versions") if isinstance(app.get("versions"), list) else []
        for j, ver in enumerate(versions):
            if not isinstance(ver, dict):
                continue
            if isinstance(ver.get("downloadURL"), str):
                urls.append((f"apps[{i}].versions[{j}].downloadURL", ver["downloadURL"]))
    for label, url in urls:
        status, headers, body = fetch(url)
        if status == 0:
            report.error("online", f"不可达: {url} ({body.decode('utf-8', 'replace')[:120]})", label)
            continue
        if status >= 400:
            report.error("online", f"HTTP {status}: {url}", label)
            continue
        report.info("online", f"HTTP {status}: {url}", label)
        if label.endswith("iconURL") or label.endswith("headerURL"):
            ctype = (headers.get("Content-Type") or headers.get("content-type") or "").lower()
            if ctype and not ctype.startswith("image/"):
                report.warn("online", f"Content-Type 非 image/*: {ctype} ({url})", label)
        if label.endswith("downloadURL"):
            expected_size = None
            m = re.search(r"versions\[(\d+)\]\.downloadURL$", label)
            if m:
                j = int(m.group(1))
                v = (apps[0].get("versions") or [])[j] if apps and isinstance(apps[0], dict) else {}
                if isinstance(v, dict) and isinstance(v.get("size"), int):
                    expected_size = v["size"]
            cl = headers.get("Content-Length") or headers.get("content-length")
            if expected_size and cl and cl.isdigit() and int(cl) != expected_size:
                report.error("online", f"Content-Length={cl} 与 source size={expected_size} 不一致", label)
            if verify_sha:
                m2 = re.search(r"versions\[(\d+)\]", label)
                sha_expected = None
                if m2 and apps and isinstance(apps[0], dict):
                    arr = apps[0].get("versions") or []
                    idx = int(m2.group(1))
                    if idx < len(arr) and isinstance(arr[idx], dict):
                        sha_expected = arr[idx].get("sha256")
                if sha_expected:
                    h = hashlib.sha256()
                    with urllib.request.urlopen(url, timeout=120) as resp:
                        while chunk := resp.read(1 << 20):
                            h.update(chunk)
                    if h.hexdigest() != str(sha_expected).lower():
                        report.error("online", f"远端 IPA SHA-256 不匹配: {h.hexdigest()} != {sha_expected}", label)
                    else:
                        report.info("online", f"SHA-256 校验通过: {h.hexdigest()}", label)
    # 线上 source 与本地一致性
    status, _, body = fetch(expected_source_url, method="GET")
    if status == 0 or status >= 400:
        report.error("online.source", f"线上 source 不可达: {expected_source_url} (HTTP {status})", "source.url")
    else:
        try:
            remote = json.loads(body.decode("utf-8"))
        except Exception as exc:
            report.error("online.source", f"线上 source 不是有效 JSON: {exc}", "source.url")
        else:
            # 线上 source 已由 fetch() 完整读取（上限 1MiB）
            try:
                with urllib.request.urlopen(urllib.request.Request(expected_source_url, headers={"User-Agent": "nexus-source-check/1.0"}), timeout=30) as resp:
                    remote = json.loads(resp.read().decode("utf-8"))
                local = json.loads(source_path.read_text(encoding="utf-8"))
                if remote != local:
                    report.error("online.source", "线上 source.json 与本地文件不一致（部署未同步或缓存）", "source.url")
                else:
                    report.info("online.source", f"线上 source.json 与本地一致: {expected_source_url}", "source.url")
            except Exception as exc:
                report.error("online.source", f"线上 source 比对失败: {exc}", "source.url")


def main() -> int:
    parser = argparse.ArgumentParser(description="检查 Nexus 的 SideStore/AltStore source JSON")
    parser.add_argument("source", nargs="?", default=None, help="source.json 路径（默认 releases/source.json）")
    parser.add_argument("--online", action="store_true", help="检查 URL 可达及线上 source 与本地一致")
    parser.add_argument("--verify-sha", action="store_true", help="配合 --online 下载 IPA 并校验 SHA-256（大文件）")
    parser.add_argument("--source-url", default=EXPECTED_SOURCE_URL, help="线上 source URL")
    parser.add_argument("--json", action="store_true", help="以 JSON 输出结果")
    args = parser.parse_args()

    repo = Path(__file__).resolve().parent.parent
    path = Path(args.source).resolve() if args.source else repo / "releases" / "source.json"
    report = Report()
    try:
        source = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        report.error("file", f"文件不存在: {path}", str(path))
        source = None
    except Exception as exc:
        report.error("file", f"JSON 解析失败: {exc}", str(path))
        source = None

    if source is not None:
        check_source(source, report)
        if isinstance(source, dict):
            check_version_json(source, path, report)
            if args.online:
                check_online(source, path, report, args.source_url, args.verify_sha)

    result = {
        "path": str(path),
        "ok": not report.errors,
        "errors": len(report.errors),
        "warnings": len(report.warnings),
        "items": report.items,
    }
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        for item in report.items:
            loc = f" [{item['path']}]" if item.get("path") else ""
            print(f"{item['level'].upper():5} {item['check']}{loc}: {item['message']}")
        print(f"\n{'OK' if result['ok'] else 'FAILED'}: errors={result['errors']} warnings={result['warnings']} ({path})")
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
