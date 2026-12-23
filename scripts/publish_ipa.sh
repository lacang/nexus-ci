#!/usr/bin/env bash
# 发布/回滚一个 Nexus 无签名 IPA 到 Nexus 自己的 SideStore 源与版本接口。
# 用法：scripts/publish_ipa.sh <ipa文件> <版本号> [更新日志文本] [--rollback]
# 例：  scripts/publish_ipa.sh ~/Nexus-0.3.0-unsigned.ipa 0.3.0 "首个原生版本"
# 回滚：scripts/publish_ipa.sh releases/Nexus-0.3.0-unsigned.ipa 0.3.0 --rollback "回滚原因"
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REL="$ROOT/releases"
mkdir -p "$REL"
IPA="${1:?ipa file required}"; VER="${2:?version required}"
NOTES="${3:-}"; ROLLBACK=""
if [ "${3:-}" = "--rollback" ]; then NOTES="${4:-回滚}"; ROLLBACK=1; fi
BASE="${NEXUS_PUBLIC_BASE:-https://120.53.91.20:8082/nexus}"
test -f "$IPA" || { echo "IPA 不存在: $IPA" >&2; exit 1; }
NAME="Nexus-${VER}-unsigned.ipa"
if [ -z "$ROLLBACK" ]; then cp -f "$IPA" "$REL/$NAME"; fi
test -f "$REL/$NAME" || { echo "发布目录缺少 $NAME" >&2; exit 1; }
SHA=$(shasum -a 256 "$REL/$NAME" | awk '{print $1}')
SIZE=$(stat -f%z "$REL/$NAME" 2>/dev/null || stat -c%s "$REL/$NAME")
/opt/hermes/.venv/bin/python - "$REL" "$VER" "$NAME" "$SHA" "$SIZE" "$BASE" "$NOTES" "$ROLLBACK" <<'PY'
import json, sys, time, os
from datetime import datetime, timezone
rel, ver, name, sha, size, base, notes, rollback = sys.argv[1:9]
rel = os.path.abspath(rel)
ipa_url = f"{base}/releases/{name}"
now = datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")
source_path = os.path.join(rel, "source.json")
try:
    source = json.load(open(source_path, encoding="utf-8"))
except Exception:
    source = {
        "name": "天枢个人源",
        "identifier": "com.tianshu.nexus.source",
        "subtitle": "天枢 Nexus 原生客户端私有分发",
        "description": "个人自用；无签名 IPA，由 SideStore 使用本人 Apple ID 重签安装。",
        "iconURL": f"{base}/static/icons/icon-512.png",
        "headerURL": "",
        "website": "https://120.53.91.20:8082/nexus/",
        "tintColor": "#5eead4",
        "featuredApps": ["com.tianshu.nexus"],
        "apps": [{"name": "天枢 Nexus", "bundleIdentifier": "com.tianshu.nexus", "developerName": "Tianshu",
                  "subtitle": "个人智能体统一控制中心", "localizedDescription": "原生 SwiftUI 客户端：智能体、对话、任务、工程、设备、太医运维与消息。",
                  "iconURL": f"{base}/static/icons/icon-512.png", "tintColor": "#5eead4", "versions": []}],
        "news": [],
    }
app = source["apps"][0]
versions = [v for v in app.get("versions", []) if v.get("version") != ver]
versions.insert(0, {"version": ver, "date": now, "localizedDescription": notes or "更新", "downloadURL": ipa_url,
                    "size": int(size), "minOSVersion": "16.0", "sha256": sha})
app["versions"] = versions
source["news"] = [{"title": f"天枢 Nexus {ver}" + ("（回滚）" if rollback else ""), "identifier": f"nexus-{ver}-{int(time.time())}",
                   "caption": notes or "", "date": now, "tintColor": "#5eead4", "appID": "com.tianshu.nexus"}]
json.dump(source, open(source_path, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
version = {"latest": ver, "current": ver, "available": not bool(rollback), "min_ios": "16.0", "published_at": now,
           "ipa_url": ipa_url if not rollback else None, "sha256": sha, "notes": [notes] if notes else [],
           "history": [{"version": v["version"], "date": v["date"], "sha256": v.get("sha256"), "downloadURL": v.get("downloadURL")} for v in versions],
           "source_url": f"{base}/releases/source.json"}
json.dump(version, open(os.path.join(rel, "version.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=2)
print(json.dumps({"version": ver, "sha256": sha, "size": int(size), "ipa_url": ipa_url, "source_url": version["source_url"]}, ensure_ascii=False))
PY
