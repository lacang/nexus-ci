#!/bin/bash
set -uo pipefail
LOG="$PWD/build-shell.log"
mkdir -p "$PWD/previews083"
WORK=$(mktemp -d)
cp -R App Assets.xcassets NexusCore Modules Widgets project.yml "$WORK/"
cd "$WORK"
python3 - <<'PY'
from pathlib import Path
import re
p=Path('project.yml'); s=p.read_text()
s=re.sub(r'    preBuildScripts:\n(?:      .*\n)+?(?=    info:)', '', s)
assert 'preBuildScripts' not in s
p.write_text(s)
PY
xcodegen generate >/dev/null
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
allp=[x for r,l in d.items() if "iOS-26" in r for x in l if "iPhone" in x["name"]]
for want in ["iPhone 16 Pro","iPhone 16","iPhone 17 Pro","iPhone 16 Pro Max"]:
    for x in allp:
        if x["name"]==want:
            print(x["udid"]); sys.exit(0)
print(allp[0]["udid"] if allp else "")
')
echo "SIM_UDID=$UDID"
test -n "$UDID"
xcrun simctl boot "$UDID" || true
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim CODE_SIGNING_ALLOWED=NO STRING_CATALOG_GENERATE_SYMBOLS=NO build > "$LOG" 2>&1
RC=$?
tail -150 "$LOG"
echo "BUILD_RC=$RC"
exit $RC
