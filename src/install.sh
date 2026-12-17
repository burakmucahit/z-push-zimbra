#!/usr/bin/env bash
# Z-Push + Zimbra installer (Ubuntu 22.04 / 24.04, Zimbra 10.1 FOSS)
#
#   sudo ./install.sh
#   MAX_DEVICES=80 TZ_NAME=Europe/Istanbul sudo -E ./install.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VENDOR="$HERE/vendor"
[[ -d "$VENDOR" ]] || VENDOR="$HERE/../vendor"

ZPUSH_TAG="2.8.0"
ZPUSH_TGZ="$VENDOR/z-push-$ZPUSH_TAG.tar.gz"
BACKEND_TGZ="$VENDOR/zimbra76.tgz"
BACKEND_SHA="0ba0bebc62299ca4f2aa1f34284c86647119cdce3940d3549e4b0e206aebb358"
ZP=/usr/share/z-push
LIB=/usr/local/lib/z-push
BACKUPS=/var/backups/z-push
PHP_SUPPORTED="8.3 8.4"
PHP_MODULES="fpm cli soap mbstring curl intl xml"
MAX_DEVICES="${MAX_DEVICES:-50}"

die() { echo "ERROR: $*" >&2; exit 1; }
step() { echo "==> $*"; }
z() { su - zimbra -c "$1"; }

[[ $EUID -eq 0 ]] || die "run as root"
. /etc/os-release
case "$ID $VERSION_ID" in
  "ubuntu 22.04"|"ubuntu 24.04") ;;
  *) die "supported systems are Ubuntu 22.04 and 24.04; this server: $ID $VERSION_ID" ;;
esac
[[ -x /opt/zimbra/bin/zmcontrol ]] || die "Zimbra not found"
[[ -f /opt/zimbra/conf/nginx/templates/nginx.conf.web.https.template ]] || die "Zimbra proxy is not installed"
[[ "$MAX_DEVICES" =~ ^[0-9]+$ ]] || die "MAX_DEVICES must be a number"
[[ -f "$BACKEND_TGZ" && -f "$ZPUSH_TGZ" ]] || die "source archives are missing in vendor/"
echo "$BACKEND_SHA  $BACKEND_TGZ" | sha256sum -c --quiet || die "Zimbra backend archive is corrupt"
(cd "$VENDOR" && sha256sum -c --quiet "z-push-$ZPUSH_TAG.sha256") || die "Z-Push archive is corrupt"

HOST="$(z zmhostname)"
TZ_NAME="${TZ_NAME:-Europe/Istanbul}"
[[ "$TZ_NAME" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] \
  && { [[ ! -d /usr/share/zoneinfo ]] || [[ -f "/usr/share/zoneinfo/$TZ_NAME" ]]; } \
  || die "invalid time zone: $TZ_NAME"
echo "Server: $HOST | time zone: $TZ_NAME"

step "Checking PHP"
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
installed=""
for b in /usr/bin/php[0-9].[0-9]; do
  [[ -x "$b" ]] && installed+="${b#/usr/bin/php} "
done
echo "Installed PHP: ${installed:-none}"
PHPV=""
for v in $PHP_SUPPORTED; do
  if [[ " $installed" == *" $v "* ]]; then
    PHPV="$v"
    break
  fi
done
apt-get -y -qq update >/dev/null
if [[ -n "$PHPV" ]]; then
  echo "Using installed PHP $PHPV"
else
  PHPV="$(apt-cache depends php-fpm 2>/dev/null | sed -n 's/.*Depends: php\([0-9]\.[0-9]\)-fpm.*/\1/p' | head -1)"
  if [[ " $PHP_SUPPORTED " != *" $PHPV "* ]]; then
    # Ubuntu 22.04 ships PHP 8.1; Z-Push 2.8 needs 8.3+, available from the ondrej/php PPA
    PHPV="8.3"
    if ! apt-cache policy "php$PHPV-fpm" 2>/dev/null | grep -q 'Candidate: [0-9]'; then
      echo "PHP $PHPV is not in the system repositories; adding the ondrej/php PPA"
      command -v add-apt-repository >/dev/null \
        || apt-get -y -qq install --no-install-recommends software-properties-common >/dev/null \
        || die "could not install software-properties-common"
      LC_ALL=C.UTF-8 add-apt-repository -y ppa:ondrej/php >/dev/null || die "could not add the ondrej/php PPA"
      apt-get -y -qq update >/dev/null
    fi
    apt-cache policy "php$PHPV-fpm" 2>/dev/null | grep -q 'Candidate: [0-9]' \
      || die "no supported PHP found (needed: $PHP_SUPPORTED)"
  fi
  [[ -z "$installed" ]] || echo "Installed versions are not supported; they are left untouched"
  echo "Installing PHP $PHPV"
fi

step "Packages"
missing=()
for m in $PHP_MODULES; do
  dpkg-query -W -f='${db:Status-Status}' "php$PHPV-$m" 2>/dev/null | grep -qx installed || missing+=("php$PHPV-$m")
done
for p in ca-certificates curl python3 logrotate; do
  dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null | grep -qx installed || missing+=("$p")
done
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "To install: ${missing[*]}"
  apt-get -y -qq install --no-install-recommends "${missing[@]}" >/dev/null || die "could not install packages: ${missing[*]}"
else
  echo "Required packages are already installed"
fi
if ! command -v nginx >/dev/null; then
  POLICY=/usr/sbin/policy-rc.d
  [[ -e $POLICY ]] && die "$POLICY already exists; install nginx manually and run again"
  printf '#!/bin/sh\nexit 101\n' >"$POLICY" && chmod 755 "$POLICY"
  rc=0; apt-get -y -qq install nginx >/dev/null || rc=$?
  rm -f "$POLICY"
  [[ $rc -eq 0 ]] || die "could not install nginx"
  rm -f /etc/nginx/sites-enabled/default
fi
PHP="/usr/bin/php$PHPV"
[[ -x "$PHP" && -d "/etc/php/$PHPV/fpm/pool.d" ]] || die "php$PHPV-fpm not found"

step "Z-Push $ZPUSH_TAG files"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
tar -xzf "$ZPUSH_TGZ" -C "$W"
tar -xzf "$BACKEND_TGZ" -C "$W"
NEW="$W/new"
mkdir -p "$NEW/backend/zimbra"
cp -R "$W/z-push-$ZPUSH_TAG/." "$NEW/"
cp -R "$W/zimbra76/." "$NEW/backend/zimbra/"

step "Configuration"
set_define() { # file name php-value
  grep -qE "^[[:space:]]*(//)?[[:space:]]*define\('$2'," "$1" || die "setting not found: $2"
  sed -i -E "0,/^[[:space:]]*(\/\/)?[[:space:]]*define\('$2',.*/s||    define('$2', $3);|" "$1"
}
C="$NEW/config.php"
ZC="$NEW/backend/zimbra/config.php"
set_define "$C" TIMEZONE "'$TZ_NAME'"
set_define "$C" BACKEND_PROVIDER "'BackendZimbra'"
set_define "$C" USE_CUSTOM_REMOTE_IP_HEADER "'HTTP_X_FORWARDED_FOR'"
set_define "$C" LOGAUTHFAIL "true"
# Release 76 ships with the author's own ZIMBRA_URL active; comment out every active one first
sed -i -E "s|^[[:space:]]*define\('ZIMBRA_URL',|//    &|" "$ZC"
set_define "$ZC" ZIMBRA_URL "'https://$HOST'"
if ! grep -qE "^[[:space:]]*define\('ZIMBRA_SSL_VERIFYPEER'" "$ZC"; then
  sed -i -E "0,/^[[:space:]]*define\('ZIMBRA_URL'.*/s||&\n    define('ZIMBRA_SSL_VERIFYPEER', true);\n    define('ZIMBRA_SSL_VERIFYHOST', true);|" "$ZC"
fi
set_define "$ZC" ZIMBRA_DISABLE_URL_OVERRIDE "true"
set_define "$ZC" ZIMBRA_GETMESSAGELIST_USE_REST_API "false"
# Release 76 ships the author's own settings enabled; restore the Release 75 defaults.
sed -i -E "s|^[[:space:]]*define\('ZIMBRA_CUSTOM_AUTH_PAGE',|//    &|" "$ZC"
set_define "$ZC" ZIMBRA_SMART_FOLDERS "true"
set_define "$ZC" ZIMBRA_RETRIES_ON_HOST_CONNECT_ERROR "5"
if [[ ! -f "$NEW/backend/zimbra/vendor/autoload.php" ]]; then
  mkdir -p "$NEW/backend/zimbra/vendor"
  echo '<?php // JSON Machine is not installed' >"$NEW/backend/zimbra/vendor/autoload.php"
fi
for f in "$C" "$ZC"; do "$PHP" -l "$f" >/dev/null || die "broken config file: $f"; done
chown -R root:root "$NEW"
chmod -R u=rwX,go=rX "$NEW"

step "Files"
id zpush >/dev/null 2>&1 || useradd --system --user-group --no-create-home --shell /usr/sbin/nologin zpush
install -d -o zpush -g zpush -m 750 /var/lib/z-push /var/log/z-push
chown -R zpush:zpush /var/lib/z-push /var/log/z-push
if [[ -d "$ZP" ]]; then
  install -d -m 700 "$BACKUPS"
  B="$BACKUPS/$(date +%Y%m%d-%H%M%S)"
  mv "$ZP" "$B"
  echo "previous installation saved to: $B"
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
pm.max_children = $MAX_DEVICES
pm.process_idle_timeout = 60s
request_terminate_timeout = 3700s
php_admin_value[max_execution_time] = 3660
php_admin_value[memory_limit] = 256M
php_admin_value[post_max_size] = 20M
php_admin_value[upload_max_filesize] = 20M
POOL
"php-fpm$PHPV" -t >/dev/null 2>&1 || die "invalid PHP-FPM configuration"
systemctl enable "php$PHPV-fpm" >/dev/null 2>&1
systemctl restart "php$PHPV-fpm"

step "nginx (127.0.0.1:8083 only)"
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
nginx -t >/dev/null 2>&1 || { nginx -t; die "invalid nginx configuration"; }
systemctl enable nginx >/dev/null 2>&1
systemctl reload nginx 2>/dev/null || systemctl restart nginx
systemctl is-active --quiet nginx || die "nginx is not running: journalctl -u nginx"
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

step "Zimbra: exempt Z-Push from the DoS filter"
CURRENT="$(z "zmprov gs $HOST zimbraHttpThrottleSafeIPs" | awk '/^zimbraHttpThrottleSafeIPs:/{print $2}')"
for ip in 127.0.0.1 "$(getent ahostsv4 "$HOST" | awk 'NR==1{print $1}')"; do
  [[ -n "$ip" ]] && ! grep -qxF "$ip" <<<"$CURRENT" && z "zmprov ms $HOST +zimbraHttpThrottleSafeIPs $ip"
done

step "Zimbra proxy integration"
install -d -m 755 "$LIB"
install -m 755 "$HERE/proxy.sh" "$LIB/proxy.sh"
install -m 755 "$HERE/uninstall.sh" "$LIB/uninstall.sh"
"$LIB/proxy.sh"
cat >/etc/cron.d/z-push-proxy <<CRON
*/15 * * * * root $LIB/proxy.sh --check >>/var/log/z-push-proxy.log 2>&1
CRON

step "Verification"
CODE=000
for _ in 1 2 3 4 5 6 7 8 9 10; do
  CODE="$(curl -sk -o /dev/null -w '%{http_code}' -m 10 -X OPTIONS --resolve "$HOST:443:$(getent ahostsv4 "$HOST" | awk 'NR==1{print $1}')" "https://$HOST/Microsoft-Server-ActiveSync" || true)"
  [[ "$CODE" == 401 ]] && break
  sleep 3
done
[[ "$CODE" == 401 ]] || die "ActiveSync URL did not answer as expected (HTTP $CODE); check /var/log/z-push and zmproxy logs"
echo
echo "DONE. On the phone: account type Exchange, server $HOST, user name = full e-mail address."
