#!/usr/bin/env bash
# Low-cost public upstream check for Hermes Mobile baseline.
# No credentials, no login, no private data. Run every 3 days.
set -u
ROOT="$(cd "$(dirname "$0")" && pwd)"
DATE="$(date -u +%Y%m%d)"
SNAP="$ROOT/snapshots/$DATE"
PREV="$ROOT/snapshots/latest"
mkdir -p "$SNAP"
UA="Mozilla/5.0 (compatible; NHK-mobile-baseline/1.0)"

fetch() {
  local url="$1" out="$2"
  local code
  code="$(curl -sL --max-time 60 -A "$UA" -w '%{http_code}' "$url" -o "$SNAP/$out" 2>/dev/null || echo 000)"
  if [ "$code" != "200" ]; then
    echo "WARN fetch $out HTTP $code $url" >> "$SNAP/fetch.log"
    # keep a zero-byte/HTML error file out of diffs
    rm -f "$SNAP/$out"
  fi
}

echo "== NHK mobile upstream check $(date -u +%FT%TZ) =="
: > "$SNAP/fetch.log"

# Official docs markdown (stable, clean diffs)
fetch "https://hermesagent.com/docs/user-guide/mobile.md" "docs_mobile.md"
fetch "https://hermesagent.com/docs/user-guide/features/webapp-auth.md" "docs_webapp_auth.md"
fetch "https://hermesagent.com/docs/user-guide/features/tools.md" "docs_tools.md"
fetch "https://hermesagent.com/docs/reference/tools-reference.md" "docs_tools_ref.md"
fetch "https://hermesagent.com/docs/user-guide/features/language-packs.md" "docs_langpacks.md"
fetch "https://hermesagent.com/docs/user-guide/bot-mode.md" "docs_botmode.md"
fetch "https://hermesagent.com/docs/user-guide/sessions.md" "docs_sessions.md"
fetch "https://hermesagent.com/docs/llms.txt" "docs_llms_index.txt"

# Official pages (raw; HTML noisy, use summaries/trigger grep)
fetch "https://hermesagent.com/mobile" "mobile_page.html"

# App Store public metadata (US/CN/HK/TW/SG)
for c in us cn hk tw sg; do
  fetch "https://itunes.apple.com/lookup?id=6807440627&country=$c" "appstore_$c.json"
done

# GitHub releases (public API; 1 core request)
fetch "https://api.github.com/repos/NousResearch/hermes-agent/releases?per_page=20" "releases.json"

# GitHub issues whose title contains Mobile (1 search request; public)
fetch "https://api.github.com/search/issues?q=repo%3ANousResearch%2Fhermes-agent+%22Mobile%22+in%3Atitle+is%3Aissue&sort=created&order=desc&per_page=100" "issues_mobile.json"

# Normalize summaries for meaningful diffs
python3 - "$SNAP" <<'PY'
import json, re, sys, os
snap = sys.argv[1]

def load(name):
    p = os.path.join(snap, name)
    try:
        with open(p, encoding='utf-8') as f:
            return json.load(f)
    except Exception:
        return None

# App Store summary
lines = []
for c in ['us', 'cn', 'hk', 'tw', 'sg']:
    d = load(f'appstore_{c}.json')
    if not isinstance(d, dict):
        lines.append(f'{c}: FETCH_FAIL')
        continue
    rs = d.get('results') or []
    if not rs:
        lines.append(f'{c}: count=0')
        continue
    r = rs[0]
    lines.append(
        f"{c}: count=1 name={r.get('trackName')} version={r.get('version')} "
        f"released={r.get('currentVersionReleaseDate')} minOS={r.get('minimumOsVersion')} "
        f"langs={','.join(r.get('languageCodesISO2A') or [])} "
        f"shots={len(r.get('screenshotUrls') or [])} rating={r.get('averageUserRating')} "
        f"ratings={r.get('userRatingCount')} price={r.get('formattedPrice')} "
        f"notes={r.get('releaseNotes')}"
    )
open(os.path.join(snap, 'appstore_summary.txt'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')

# Issues summary
d = load('issues_mobile.json')
lines = []
if isinstance(d, dict) and 'items' in d:
    lines.append(f"total={d.get('total_count')} fetched={len(d.get('items') or [])}")
    for it in d.get('items') or []:
        lines.append(f"#{it.get('number')} {it.get('state')} {str(it.get('created_at'))[:10]} {it.get('title')}")
else:
    lines.append('FETCH_FAIL')
if lines:
    open(os.path.join(snap, 'issues_mobile.txt'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')

# Releases: mobile-relevant lines
d = load('releases.json')
lines = []
if isinstance(d, list):
    for r in d:
        tag = r.get('tag_name'); date = r.get('published_at')
        body = r.get('body') or ''
        hits = [l.strip() for l in body.split('\n') if re.search(r'mobile|ios|iphone|ipad|dynamic island|live activity|push notif|apns|i18n|localiz', l, re.I)]
        if hits:
            lines.append(f"## {tag} {date}")
            lines.extend(h for h in hits[:40])
else:
    lines.append('FETCH_FAIL')
open(os.path.join(snap, 'releases_mobile.txt'), 'w', encoding='utf-8').write('\n'.join(lines) + '\n')

# /mobile page keyword/text summary (strip tags crudely)
p = os.path.join(snap, 'mobile_page.html')
if os.path.exists(p):
    h = open(p, encoding='utf-8', errors='ignore').read()
    txt = re.sub(r'<script.*?</script>|<style.*?</style>', ' ', h, flags=re.S)
    txt = re.sub(r'<[^>]+>', '\n', txt)
    txt = re.sub(r'\n\s*\n+', '\n', txt)
    open(os.path.join(snap, 'mobile_page.txt'), 'w', encoding='utf-8').write(txt[:200000])
PY

# Diff against previous latest snapshot
CHANGED=0
: > "$SNAP/diff_summary.txt"
if [ -d "$PREV" ]; then
  for f in docs_mobile.md docs_webapp_auth.md docs_tools.md docs_tools_ref.md docs_langpacks.md docs_botmode.md docs_sessions.md docs_llms_index.txt \
           appstore_summary.txt issues_mobile.txt releases_mobile.txt mobile_page.txt; do
    if [ -f "$SNAP/$f" ] && [ -f "$PREV/$f" ]; then
      if ! cmp -s "$PREV/$f" "$SNAP/$f"; then
        diff -u "$PREV/$f" "$SNAP/$f" > "$SNAP/$f.diff" || true
        echo "CHANGED $f ($(wc -l < "$SNAP/$f.diff") diff lines)" | tee -a "$SNAP/diff_summary.txt"
        CHANGED=$((CHANGED+1))
      fi
    elif [ -f "$SNAP/$f" ] && [ ! -f "$PREV/$f" ]; then
      echo "NEW $f" | tee -a "$SNAP/diff_summary.txt"
      CHANGED=$((CHANGED+1))
    fi
  done
else
  echo "BASELINE (no previous snapshot)" | tee -a "$SNAP/diff_summary.txt"
fi

# Keyword triggers in current snapshot
{
  echo "== trigger grep $(date -u +%FT%TZ) =="
  for f in docs_mobile.md docs_webapp_auth.md docs_tools_ref.md docs_langpacks.md; do
    [ -f "$SNAP/$f" ] || continue
    echo "-- $f"
    grep -n -iE 'language|中文|chinese|zh-hans|device access|notification|live activity|dynamic island|search|approval|actionable|share extension|mobile_device|ios 2|mainland|region' "$SNAP/$f" | head -30
  done
  echo "-- appstore_summary.txt"
  cat "$SNAP/appstore_summary.txt" 2>/dev/null || true
  echo "-- releases_mobile.txt"
  cat "$SNAP/releases_mobile.txt" 2>/dev/null | head -60 || true
  echo "-- new issues (first 30 lines, newest first)"
  head -31 "$SNAP/issues_mobile.txt" 2>/dev/null || true
  echo "-- fetch.log"
  cat "$SNAP/fetch.log" 2>/dev/null || true
} > "$SNAP/summary.txt"

ln -sfn "$DATE" "$ROOT/snapshots/latest"
echo "Snapshot: $SNAP"
echo "Changed files: $CHANGED"
cat "$SNAP/diff_summary.txt"
echo "Summary: $SNAP/summary.txt"
