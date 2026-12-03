#!/usr/bin/env bash
# Zimbra proxy ActiveSync yönlendirmesi
#   proxy.sh            uygula
#   proxy.sh --denetle  eksikse uygula, tamsa sessizce çık (cron)
#   proxy.sh --geri     özgün bloğu geri koy
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "root olarak çalıştırın"; exit 1; }
MODE="${1:-}"
T=/opt/zimbra/conf/nginx/templates
SAVE=/var/lib/zpush-proxy
install -d -m 700 "$SAVE"
exec 9>/run/z-push-proxy.lock
flock -w 300 9 || { echo "HATA: başka bir proxy.sh hâlâ çalışıyor"; exit 1; }

OUT="$(python3 -I - "$MODE" "$SAVE" "$T/nginx.conf.web.https.default.template" "$T/nginx.conf.web.https.template" <<'PY'
import re, sys
from pathlib import Path

mode, save, files = sys.argv[1], Path(sys.argv[2]), sys.argv[3:]
MARK = "# ZPUSH"
NEW = """    location ^~ /Microsoft-Server-ActiveSync
    {
        # ZPUSH
        proxy_pass              http://127.0.0.1:8083;
        proxy_http_version      1.1;
        proxy_set_header        Host $http_host;
        proxy_set_header        X-Forwarded-For $remote_addr;
        proxy_set_header        Connection "";
        proxy_read_timeout      3660s;
        proxy_send_timeout      3660s;
        proxy_buffering         off;
        client_max_body_size    20m;
    }
"""
BLOCK = re.compile(r"(?m)^    location \^~ /Microsoft-Server-ActiveSync[ \t]*\n    \{\n.*?^    \}\n", re.S)

plan = []
for name in files:
    path = Path(name)
    text = path.read_text()
    found = BLOCK.findall(text)
    if len(found) != 1:
        raise SystemExit(f"HATA: {path.name} içinde tam bir ActiveSync bloğu bekleniyordu, {len(found)} bulundu")
    plan.append((path, text, found[0]))

for path, text, block in plan:
    orig = save / (path.name + ".blok")
    if mode == "--geri":
        if MARK not in block:
            continue
        replacement = orig.read_text()
    else:
        if MARK in block:
            continue
        orig.write_text(block)
        replacement = NEW
    with open(path, "w") as f:
        f.write(BLOCK.sub(lambda m: replacement, text, count=1))
    print("güncellendi:", path.name)
PY
)"
if [[ -z "$OUT" ]]; then
  [[ "$MODE" == "--denetle" ]] || echo "proxy şablonları zaten güncel"
  exit 0
fi
date '+%F %T'
echo "$OUT"
echo "==> Zimbra proxy yeniden başlatılıyor"
su - zimbra -c 'zmproxyctl restart' 9>&-
sleep 3
su - zimbra -c 'zmproxyctl status' 9>&-
