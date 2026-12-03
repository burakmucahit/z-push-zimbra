#!/usr/bin/env bash
# Z-Push + Zimbra kurulumu (Ubuntu 22.04 / 24.04, Zimbra 10.1 FOSS)
#
#   sudo ./install.sh
#   MAX_CIHAZ=80 TZ_NAME=Europe/Istanbul sudo -E ./install.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

ZPUSH_TAG="2.7.7"
ZPUSH_TGZ="$HERE/vendor/z-push-$ZPUSH_TAG.tar.gz"
BACKEND_TGZ="$HERE/vendor/zimbra75.tgz"
BACKEND_SHA="e090080b70bf1b722833b50e04a5f12c1a3421a2eeb667638d02b7fc37059ebf"
ZP=/usr/share/z-push
LIB=/usr/local/lib/z-push
BACKUPS=/var/backups/z-push
PHP_UYGUN="8.3 8.2 8.1 7.4"
PHP_MODULLER="fpm cli soap mbstring curl intl xml"
MAX_CIHAZ="${MAX_CIHAZ:-50}"

die() { echo "HATA: $*" >&2; exit 1; }
step() { echo "==> $*"; }
z() { su - zimbra -c "$1"; }

[[ $EUID -eq 0 ]] || die "root olarak çalıştırın"
. /etc/os-release
case "$ID $VERSION_ID" in
  "ubuntu 22.04"|"ubuntu 24.04") ;;
  *) die "desteklenen sistem Ubuntu 22.04 veya 24.04; bu sunucu: $ID $VERSION_ID" ;;
esac
[[ -x /opt/zimbra/bin/zmcontrol ]] || die "Zimbra bulunamadı"
[[ -f /opt/zimbra/conf/nginx/templates/nginx.conf.web.https.template ]] || die "Zimbra proxy kurulu değil"
[[ "$MAX_CIHAZ" =~ ^[0-9]+$ ]] || die "MAX_CIHAZ sayı olmalı"
[[ -f "$BACKEND_TGZ" && -f "$ZPUSH_TGZ" ]] || die "vendor/ içinde kaynak arşivleri eksik"
echo "$BACKEND_SHA  $BACKEND_TGZ" | sha256sum -c --quiet || die "Zimbra backend arşivi bozuk"
(cd "$HERE/vendor" && sha256sum -c --quiet "z-push-$ZPUSH_TAG.sha256") || die "Z-Push arşivi bozuk"

HOST="$(z zmhostname)"
TZ_NAME="${TZ_NAME:-Europe/Istanbul}"
[[ "$TZ_NAME" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] \
  && { [[ ! -d /usr/share/zoneinfo ]] || [[ -f "/usr/share/zoneinfo/$TZ_NAME" ]]; } \
  || die "geçersiz saat dilimi: $TZ_NAME"
echo "Sunucu: $HOST | saat dilimi: $TZ_NAME"

step "PHP denetimi"
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
kurulu=""
for b in /usr/bin/php[0-9].[0-9]; do
  [[ -x "$b" ]] && kurulu+="${b#/usr/bin/php} "
done
echo "Sunucuda kurulu PHP: ${kurulu:-yok}"
PHPV=""
for v in $PHP_UYGUN; do
  if [[ " $kurulu" == *" $v "* ]]; then
    PHPV="$v"
    break
  fi
done
apt-get -y -qq update >/dev/null
if [[ -n "$PHPV" ]]; then
  echo "Kurulu PHP $PHPV kullanılacak"
else
  PHPV="$(apt-cache depends php-fpm 2>/dev/null | sed -n 's/.*Depends: php\([0-9]\.[0-9]\)-fpm.*/\1/p' | head -1)"
  [[ " $PHP_UYGUN " == *" $PHPV "* ]] || die "uygun PHP bulunamadı (gerekli: $PHP_UYGUN)"
  [[ -z "$kurulu" ]] || echo "Kurulu sürümler uygun değil; onlara dokunulmayacak"
  echo "PHP $PHPV kurulacak"
fi

step "Paketler"
eksik=()
for m in $PHP_MODULLER; do
  dpkg-query -W -f='${db:Status-Status}' "php$PHPV-$m" 2>/dev/null | grep -qx installed || eksik+=("php$PHPV-$m")
done
for p in ca-certificates curl python3 logrotate; do
  dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null | grep -qx installed || eksik+=("$p")
done
if [[ ${#eksik[@]} -gt 0 ]]; then
  echo "Kurulacak: ${eksik[*]}"
  apt-get -y -qq install --no-install-recommends "${eksik[@]}" >/dev/null || die "paketler kurulamadı: ${eksik[*]}"
else
  echo "Gerekli paketler zaten kurulu"
fi
if ! command -v nginx >/dev/null; then
  POLICY=/usr/sbin/policy-rc.d
  [[ -e $POLICY ]] && die "$POLICY zaten var; nginx'i elle kurup tekrar çalıştırın"
  printf '#!/bin/sh\nexit 101\n' >"$POLICY" && chmod 755 "$POLICY"
  rc=0; apt-get -y -qq install nginx >/dev/null || rc=$?
  rm -f "$POLICY"
  [[ $rc -eq 0 ]] || die "nginx kurulamadı"
  rm -f /etc/nginx/sites-enabled/default
fi
PHP="/usr/bin/php$PHPV"
[[ -x "$PHP" && -d "/etc/php/$PHPV/fpm/pool.d" ]] || die "php$PHPV-fpm bulunamadı"

step "Z-Push $ZPUSH_TAG dosyaları"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
tar -xzf "$ZPUSH_TGZ" -C "$W"
tar -xzf "$BACKEND_TGZ" -C "$W"
NEW="$W/new"
mkdir -p "$NEW/backend/zimbra"
cp -R "$W/z-push-$ZPUSH_TAG/." "$NEW/"
cp -R "$W/zimbra75/." "$NEW/backend/zimbra/"

step "Ayarlar"
set_define() { # dosya ad PHP-değeri
  grep -qE "^[[:space:]]*(//)?[[:space:]]*define\('$2'," "$1" || die "ayar bulunamadı: $2"
  sed -i -E "0,/^[[:space:]]*(\/\/)?[[:space:]]*define\('$2',.*/s||    define('$2', $3);|" "$1"
}
C="$NEW/config.php"
ZC="$NEW/backend/zimbra/config.php"
set_define "$C" TIMEZONE "'$TZ_NAME'"
set_define "$C" BACKEND_PROVIDER "'BackendZimbra'"
set_define "$C" USE_CUSTOM_REMOTE_IP_HEADER "'HTTP_X_FORWARDED_FOR'"
set_define "$C" LOGAUTHFAIL "true"
set_define "$ZC" ZIMBRA_URL "'https://$HOST'"
if ! grep -qE "^[[:space:]]*define\('ZIMBRA_SSL_VERIFYPEER'" "$ZC"; then
  sed -i -E "0,/^[[:space:]]*define\('ZIMBRA_URL'.*/s||&\n    define('ZIMBRA_SSL_VERIFYPEER', true);\n    define('ZIMBRA_SSL_VERIFYHOST', true);|" "$ZC"
fi
set_define "$ZC" ZIMBRA_DISABLE_URL_OVERRIDE "true"
set_define "$ZC" ZIMBRA_GETMESSAGELIST_USE_REST_API "false"
if [[ ! -f "$NEW/backend/zimbra/vendor/autoload.php" ]]; then
  mkdir -p "$NEW/backend/zimbra/vendor"
  echo '<?php // JSON Machine kurulu degil' >"$NEW/backend/zimbra/vendor/autoload.php"
fi
for f in "$C" "$ZC"; do "$PHP" -l "$f" >/dev/null || die "ayar dosyası bozuk: $f"; done
chown -R root:root "$NEW"
chmod -R u=rwX,go=rX "$NEW"

step "Dosyalar"
id zpush >/dev/null 2>&1 || useradd --system --user-group --no-create-home --shell /usr/sbin/nologin zpush
install -d -o zpush -g zpush -m 750 /var/lib/z-push /var/log/z-push
chown -R zpush:zpush /var/lib/z-push /var/log/z-push
if [[ -d "$ZP" ]]; then
  install -d -m 700 "$BACKUPS"
  B="$BACKUPS/$(date +%Y%m%d-%H%M%S)"
  mv "$ZP" "$B"
  echo "önceki kurulum yedeklendi: $B"
fi
mv "$NEW" "$ZP"
runuser -u zpush -- "$PHP" "$ZP/z-push-admin.php" -a fixstates >/dev/null
rm -f /usr/local/sbin/z-push-admin
printf '#!/bin/sh\nexec %s %s/z-push-admin.php "$@"\n' "$PHP" "$ZP" >/usr/local/sbin/z-push-admin
chmod 755 /usr/local/sbin/z-push-admin
for pool in /etc/php/*/fpm/pool.d/zpush.conf; do
  [[ -f "$pool" && "$pool" != "/etc/php/$PHPV/fpm/pool.d/zpush.conf" ]] || continue
  v="$(cut -d/ -f4 <<<"$pool")"
  rm -f "$pool"
  systemctl restart "php$v-fpm" || true
done

step "PHP-FPM"
cat >"/etc/php/$PHPV/fpm/pool.d/zpush.conf" <<POOL
[zpush]
user = zpush
group = zpush
listen = /run/php/zpush.sock
listen.owner = www-data
listen.group = www-data
listen.mode = 0660
pm = ondemand
pm.max_children = $MAX_CIHAZ
pm.process_idle_timeout = 60s
request_terminate_timeout = 3700s
php_admin_value[max_execution_time] = 3660
php_admin_value[memory_limit] = 256M
php_admin_value[post_max_size] = 20M
php_admin_value[upload_max_filesize] = 20M
POOL
"php-fpm$PHPV" -t >/dev/null 2>&1 || die "PHP-FPM ayarı geçersiz"
systemctl enable "php$PHPV-fpm" >/dev/null 2>&1
systemctl restart "php$PHPV-fpm"

step "nginx (yalnızca 127.0.0.1:8083)"
cat >/etc/nginx/sites-available/z-push <<'NGINX'
server {
    listen 127.0.0.1:8083;
    server_name _;
    location /Microsoft-Server-ActiveSync {
        client_max_body_size 20m;
        client_body_buffer_size 128k;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME /usr/share/z-push/index.php;
        fastcgi_param HTTP_PROXY "";
        fastcgi_pass unix:/run/php/zpush.sock;
        fastcgi_read_timeout 3660s;
    }
    location / {
        return 404;
    }
}
NGINX
ln -sfn /etc/nginx/sites-available/z-push /etc/nginx/sites-enabled/z-push
nginx -t >/dev/null 2>&1 || { nginx -t; die "nginx ayarı geçersiz"; }
systemctl enable nginx >/dev/null 2>&1
systemctl reload nginx 2>/dev/null || systemctl restart nginx
systemctl is-active --quiet nginx || die "nginx çalışmıyor: journalctl -u nginx"
cat >/etc/logrotate.d/z-push <<'ROT'
/var/log/z-push/*.log {
    weekly
    rotate 8
    compress
    missingok
    notifempty
    su zpush zpush
    create 640 zpush zpush
}
ROT

step "Zimbra: Z-Push isteklerini DoS filtresinden muaf tut"
CURRENT="$(z "zmprov gs $HOST zimbraHttpThrottleSafeIPs" | awk '/^zimbraHttpThrottleSafeIPs:/{print $2}')"
for ip in 127.0.0.1 "$(getent ahostsv4 "$HOST" | awk 'NR==1{print $1}')"; do
  [[ -n "$ip" ]] && ! grep -qxF "$ip" <<<"$CURRENT" && z "zmprov ms $HOST +zimbraHttpThrottleSafeIPs $ip"
done

step "Zimbra proxy entegrasyonu"
install -d -m 755 "$LIB"
install -m 755 "$HERE/proxy.sh" "$LIB/proxy.sh"
install -m 755 "$HERE/uninstall.sh" "$LIB/uninstall.sh"
"$LIB/proxy.sh"
cat >/etc/cron.d/z-push-proxy <<CRON
*/15 * * * * root $LIB/proxy.sh --denetle >>/var/log/z-push-proxy.log 2>&1
CRON

step "Denetim"
CODE=000
for _ in 1 2 3 4 5 6 7 8 9 10; do
  CODE="$(curl -sk -o /dev/null -w '%{http_code}' -m 10 -X OPTIONS --resolve "$HOST:443:$(getent ahostsv4 "$HOST" | awk 'NR==1{print $1}')" "https://$HOST/Microsoft-Server-ActiveSync" || true)"
  [[ "$CODE" == 401 ]] && break
  sleep 3
done
[[ "$CODE" == 401 ]] || die "ActiveSync adresi beklenen yanıtı vermedi (HTTP $CODE); /var/log/z-push ve zmproxy günlüklerine bakın"
echo
echo "HAZIR. Telefonda: hesap türü Exchange, sunucu $HOST, kullanıcı adı tam e-posta adresi."
