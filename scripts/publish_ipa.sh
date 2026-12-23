#!/usr/bin/env bash
# 发布/回滚一个 Nexus 无签名 IPA 到 Nexus 自己的 SideStore 源与版本接口。
# 用法：scripts/publish_ipa.sh <ipa文件> <版本号> [更新日志文本] [--rollback [回滚原因]] [--build N]
# 例：  scripts/publish_ipa.sh ~/Nexus-0.3.1-unsigned.ipa 0.3.1 "v0.3.1 构建 2"
# 回滚：scripts/publish_ipa.sh releases/Nexus-0.3.1-unsigned.ipa 0.3.1 --rollback "回滚原因"
# 说明：脚本会校验 IPA 内 Payload/*.app/Info.plist 的 Bundle ID（默认 com.tianshu.nexus）、
#       CFBundleShortVersionString、CFBundleVersion 与 arm64 可执行文件，并从 IPA 读取 buildVersion；
#       --build 或 NEXUS_BUILD_VERSION 可额外指定并校验 build number。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REL="$ROOT/releases"
mkdir -p "$REL"
IPA="${1:?ipa file required}"; VER="${2:?version required}"
shift 2
NOTES=""; ROLLBACK=""; BUILD="${NEXUS_BUILD_VERSION:-}"
while [ $# -gt 0 ]; do
  case "$1" in
    --rollback)
      ROLLBACK=1
      if [ $# -gt 1 ] && [[ "$2" != --* ]] && [ -z "$NOTES" ]; then NOTES="$2"; shift; fi
      ;;
    --build)
      BUILD="${2:?build number required}"; shift ;;
    --build=*)
      BUILD="${1#--build=}" ;;
    -h|--help)
      sed -n '2,9p' "$0"; exit 0 ;;
    -*)
      echo "未知参数: $1" >&2; exit 2 ;;
    *)
      if [ -z "$NOTES" ]; then NOTES="$1"; else echo "多余参数: $1" >&2; exit 2; fi ;;
  esac
  shift
done
BASE="${NEXUS_PUBLIC_BASE:-https://120.53.91.20:8082/nexus}"
EXPECTED_BID="${NEXUS_BUNDLE_ID:-com.tianshu.nexus}"
PY="${NEXUS_PYTHON:-/opt/hermes/.venv/bin/python}"
[ -x "$PY" ] || PY=python3
NAME="Nexus-${VER}-unsigned.ipa"
test -f "$IPA" || { echo "IPA 不存在: $IPA" >&2; exit 1; }
"$PY" - "$REL" "$IPA" "$VER" "$NAME" "$BASE" "$NOTES" "$ROLLBACK" "$BUILD" "$EXPECTED_BID" <<'PY'
import hashlib, json, os, plistlib, re, shutil, sys, time, zipfile
from datetime import datetime, timezone

rel, src_ipa, ver, name, base, notes, rollback, build_hint, expected_bid = sys.argv[1:10]
rel = os.path.abspath(rel)
rollback = bool(rollback)
dest = os.path.join(rel, name)
ipa_path = dest if rollback else src_ipa
if not os.path.isfile(ipa_path):
    sys.exit(f"IPA 不存在: {ipa_path}")

def fail(msg):
    sys.exit(f"发布中止: {msg}")

# 1) 校验 IPA 结构与二进制架构，避免把错误/伪造包写进 source.json
try:
    zf = zipfile.ZipFile(ipa_path)
except Exception as exc:
    fail(f"不是有效 zip/IPA: {exc}")
with zf:
    names = zf.namelist()
    plist_candidates = [n for n in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n)]
    if len(plist_candidates) != 1:
        fail(f"IPA 内应恰有一个 Payload/*.app/Info.plist，实际 {plist_candidates}")
    plist_name = plist_candidates[0]
    app_dir = plist_name.split("/")[1]
    try:
        info = plistlib.loads(zf.read(plist_name))
    except Exception as exc:
        fail(f"Info.plist 解析失败: {exc}")
    bid = str(info.get("CFBundleIdentifier", ""))
    if bid != expected_bid:
        fail(f"CFBundleIdentifier={bid!r}，要求 {expected_bid!r}")
    # 防回归：Apple 开发者门户 appIdName 不接受非 ASCII（SideSign.DeveloperPortalError 10）
    for key in ("CFBundleName", "CFBundleDisplayName"):
        val = info.get(key)
        if not isinstance(val, str) or not val.strip():
            fail(f"Info.plist 缺少 {key}")
        if any(ord(ch) > 127 for ch in val):
            fail(f"{key}={val!r} 含非 ASCII 字符，iOS 开发者门户会拒绝注册应用名称")
    if str(info.get("CFBundleShortVersionString", "")) != ver:
        fail(f"CFBundleShortVersionString={info.get('CFBundleShortVersionString')!r} 与版本参数 {ver!r} 不一致")
    build = str(info.get("CFBundleVersion", "")).strip()
    if not build:
        fail("Info.plist 缺少 CFBundleVersion")
    if build_hint and build != str(build_hint).strip():
        fail(f"CFBundleVersion={build!r} 与指定 build {build_hint!r} 不一致")
    exe = str(info.get("CFBundleExecutable", "Nexus"))
    exe_path = f"Payload/{app_dir}/{exe}"
    if exe_path not in names:
        fail(f"IPA 缺少可执行文件 {exe_path}")
    with zf.open(exe_path) as ef:
        head = ef.read(4096)
    arm64 = False
    if len(head) >= 8:
        magic = head[:4]
        if magic in (b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf"):
            cputype = int.from_bytes(head[4:8], "little" if magic == b"\xcf\xfa\xed\xfe" else "big")
            arm64 = cputype == 0x0100000C
        elif magic in (b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"):
            endian = "big" if magic == b"\xca\xfe\xba\xbe" else "little"
            nfat = int.from_bytes(head[4:8], endian)
            for i in range(min(nfat, 16)):
                off = 8 + i * 20
                if off + 4 <= len(head):
                    cputype = int.from_bytes(head[off:off+4], endian)
                    if cputype == 0x0100000C:
                        arm64 = True
                        break
    if not arm64:
        fail(f"可执行文件 {exe_path} 不是 arm64 Mach-O（未识别 magic={head[:4].hex()}）")

# 2) 计算大小与 SHA-256（不信任调用方传入的值）
h = hashlib.sha256()
with open(ipa_path, "rb") as f:
    for chunk in iter(lambda: f.read(1 << 20), b""):
        h.update(chunk)
sha = h.hexdigest()
size = os.path.getsize(ipa_path)
if not rollback:
    tmp = dest + ".tmp"
    shutil.copyfile(ipa_path, tmp)
    os.replace(tmp, dest)
if not os.path.isfile(dest):
    fail(f"发布目录缺少 {name}")
# 发布文件与校验来源必须一致
h2 = hashlib.sha256()
with open(dest, "rb") as f:
    for chunk in iter(lambda: f.read(1 << 20), b""):
        h2.update(chunk)
if h2.hexdigest() != sha or os.path.getsize(dest) != size:
    fail("复制后的 IPA 与源文件不一致（磁盘/IO 异常）")

now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
ipa_url = f"{base}/releases/{name}"
source_path = os.path.join(rel, "source.json")
try:
    source = json.load(open(source_path, encoding="utf-8"))
    if not isinstance(source, dict) or not isinstance(source.get("apps"), list):
        raise ValueError("source.json 结构无效")
except Exception as exc:
    if os.path.exists(source_path):
        # 已有 source.json 损坏时拒绝覆盖，避免丢失版本历史
        fail(f"现有 source.json 无法解析，拒绝覆盖: {exc}")
    source = {
        "version": 1,
        "name": "天枢个人源",
        "identifier": "com.tianshu.nexus.source",
        "subtitle": "天枢 Nexus 原生客户端私有分发",
        "description": "个人自用；无签名 IPA，由 SideStore 使用本人 Apple ID 重签安装。",
        "iconURL": f"{base}/static/icons/icon-512.png",
        "website": "https://120.53.91.20:8082/nexus/",
        "tintColor": "#5eead4",
        "featuredApps": [expected_bid],
        "apps": [{
            "name": "天枢 Nexus",
            "bundleIdentifier": expected_bid,
            "developerName": "Tianshu",
            "subtitle": "个人智能体统一控制中心",
            "localizedDescription": "原生 SwiftUI 客户端：智能体、对话、任务、工程、设备、太医运维与消息。",
            "iconURL": f"{base}/static/icons/icon-512.png",
            "tintColor": "#5eead4",
            "versions": [],
        }],
        "news": [],
    }
source.setdefault("version", 1)
if "headerURL" in source and source.get("headerURL") == "":
    source.pop("headerURL", None)

apps = source["apps"]
app = next((a for a in apps if isinstance(a, dict) and a.get("bundleIdentifier") == expected_bid), None)
if app is None:
    fail(f"source.json apps[] 中找不到 bundleIdentifier={expected_bid}")
if app.get("marketplaceID") is not None:
    fail("source.json 中存在 marketplaceID；SideStore 非公证源会拒收，先移除")

old_versions = app.get("versions") if isinstance(app.get("versions"), list) else []
old_match = None
for v in old_versions:
    if isinstance(v, dict) and v.get("version") == ver and (
        not v.get("buildVersion") or str(v.get("buildVersion")) == build
    ):
        old_match = v
        break
entry = {
    "version": ver,
    "buildVersion": build,
    "date": now,
    "localizedDescription": notes or ("回滚" if rollback else "更新"),
    "downloadURL": ipa_url,
    "size": int(size),
    "minOSVersion": "16.0",
    "sha256": sha,
}
if rollback and old_match is not None:
    # 回滚到已存在版本时保留原发布时间/说明，仅刷新校验字段
    entry["date"] = old_match.get("date") or now
    if not notes:
        entry["localizedDescription"] = old_match.get("localizedDescription") or "回滚"
versions = []
for v in old_versions:
    if not isinstance(v, dict):
        continue
    # 同一 version 只保留本次发布的 build（SideStore versionID=version|buildVersion，避免同版本重复条目指向同一文件）
    if v.get("version") == ver:
        continue
    versions.append(v)
versions.insert(0, entry)
app["versions"] = versions

# news 保留历史，按时间倒序；仅追加本条
news_item = {
    "title": f"天枢 Nexus {ver}" + ("（回滚）" if rollback else ""),
    "identifier": f"nexus-{ver}-{build}-{int(time.time())}",
    "caption": notes or "",
    "date": now,
    "tintColor": "#5eead4",
    "appID": expected_bid,
}
old_news = source.get("news") if isinstance(source.get("news"), list) else []
if any(isinstance(n, dict) and n.get("identifier") == news_item["identifier"] for n in old_news):
    old_news = [n for n in old_news if isinstance(n, dict) and n.get("identifier") != news_item["identifier"]]
source["news"] = sorted([n for n in old_news if isinstance(n, dict)] + [news_item], key=lambda n: str(n.get("date", "")), reverse=True)

tmp_source = source_path + ".tmp"
with open(tmp_source, "w", encoding="utf-8") as f:
    json.dump(source, f, ensure_ascii=False, indent=2); f.write("\n")
os.replace(tmp_source, source_path)

version = {
    "latest": ver,
    "current": ver,
    "build": build,
    "available": not rollback,
    "min_ios": "16.0",
    "published_at": now,
    "ipa_url": ipa_url if not rollback else None,
    "sha256": sha,
    "notes": [notes] if notes else [],
    "history": [{
        "version": v.get("version"),
        "buildVersion": v.get("buildVersion"),
        "date": v.get("date"),
        "sha256": v.get("sha256"),
        "downloadURL": v.get("downloadURL"),
    } for v in versions],
    "source_url": f"{base}/releases/source.json",
}
tmp_ver = os.path.join(rel, "version.json") + ".tmp"
with open(tmp_ver, "w", encoding="utf-8") as f:
    json.dump(version, f, ensure_ascii=False, indent=2); f.write("\n")
os.replace(tmp_ver, os.path.join(rel, "version.json"))
print(json.dumps({"version": ver, "buildVersion": build, "sha256": sha, "size": int(size), "ipa_url": ipa_url, "source_url": version["source_url"]}, ensure_ascii=False))
PY
