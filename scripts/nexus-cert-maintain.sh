#!/usr/bin/env bash
# 维护天枢 Nexus 的两张证书：Let's Encrypt 公网 IP 短期证书 + Tailscale ts.net 证书
set -u
mkdir -p /var/lib/nexus-cert /etc/nginx/certs
LOG=/var/lib/nexus-cert/maintain.log
OUT=/var/lib/nexus-cert/status.json
ok=1; msg=""
# 1) certbot renew（shortlived IP 证书，renew_before_expiry=2 days）
if ! /opt/certbot-venv/bin/certbot renew --quiet --deploy-hook "systemctl reload nginx" >>"$LOG" 2>&1; then ok=0; msg="$msg certbot-renew-failed"; fi
# 2) Tailscale 证书（nginx 直接使用副本）
if /usr/local/bin/tailscale cert --cert-file /etc/nginx/certs/nexus-tailnet.new.crt --key-file /etc/nginx/certs/nexus-tailnet.new.key vm-0-16-ubuntu.tail914eaa.ts.net >>"$LOG" 2>&1; then
  mv /etc/nginx/certs/nexus-tailnet.new.crt /etc/nginx/certs/nexus-tailnet.crt
  mv /etc/nginx/certs/nexus-tailnet.new.key /etc/nginx/certs/nexus-tailnet.key
  chmod 600 /etc/nginx/certs/nexus-tailnet.key
  if nginx -t >>"$LOG" 2>&1; then systemctl reload nginx >>"$LOG" 2>&1; else ok=0; msg="$msg nginx-test-failed"; fi
else
  ok=0; msg="$msg tailscale-cert-failed"
fi
python3 - "$ok" "$msg" <<'PY'
import json, ssl, sys, time, os, subprocess
ok = sys.argv[1] == "1"; msg = sys.argv[2].strip()
def info(path, host):
    try:
        st = os.stat(path); data = ssl._ssl._test_decode_cert(path)
        return {"path": path, "host": host, "not_after": data.get("notAfter"), "not_before": data.get("notBefore"), "mtime": int(st.st_mtime)}
    except Exception as e:
        return {"path": path, "host": host, "error": str(e)}
out = {
    "checked_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
    "ok": ok, "errors": msg,
    "certs": [info("/etc/letsencrypt/live/nexus-ip/fullchain.pem", "120.53.91.20"),
              info("/etc/nginx/certs/nexus-tailnet.crt", "vm-0-16-ubuntu.tail914eaa.ts.net")],
}
open("/var/lib/nexus-cert/status.json", "w").write(json.dumps(out, ensure_ascii=False))
PY
exit 0
