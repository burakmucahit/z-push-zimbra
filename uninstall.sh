#!/usr/bin/env bash
# Z-Push kaldırma
#   uninstall.sh          cihaz eşitleme durumu ve günlükler korunur
#   uninstall.sh --sil    onları da siler
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "root olarak çalıştırın"; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
rm -f /etc/cron.d/z-push-proxy
echo "==> Zimbra proxy"
P="$HERE/proxy.sh"
[[ -x "$P" ]] || P=/usr/local/lib/z-push/proxy.sh
"$P" --geri
echo "==> Servisler ve dosyalar"
rm -f /etc/nginx/sites-enabled/z-push /etc/nginx/sites-available/z-push
if command -v nginx >/dev/null && nginx -t >/dev/null 2>&1; then systemctl reload nginx || true; fi
for pool in /etc/php/*/fpm/pool.d/zpush.conf; do
  [[ -f "$pool" ]] || continue
  v="$(cut -d/ -f4 <<<"$pool")"
  rm -f "$pool"
  systemctl restart "php$v-fpm" || true
done
rm -rf /usr/share/z-push /usr/local/lib/z-push
rm -f /usr/local/sbin/z-push-admin /etc/logrotate.d/z-push
if [[ "${1:-}" == "--sil" ]]; then
  rm -rf /var/lib/z-push /var/log/z-push /var/log/z-push-proxy.log
  userdel zpush >/dev/null 2>&1 || true
fi
echo "Kaldırıldı. PHP ve nginx paketleri ile zimbraHttpThrottleSafeIPs kayıtları bırakıldı."
