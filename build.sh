#!/usr/bin/env bash
# Builds dist/z-push-install-<version>.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TAG="2.8.0"
COMMIT="e1751a201c2583ac3a40828df94338dac3995ff7"
SRC="$HERE/vendor/z-push-$TAG.tar.gz"
OUT="$HERE/dist/z-push-install-$TAG.sh"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT

if [[ ! -f "$SRC" ]]; then
  echo "==> Fetching Z-Push $TAG from the official repository"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$TAG" https://github.com/Z-Hub/Z-Push.git "$W/repo"
  [[ "$(git -C "$W/repo" rev-parse HEAD)" == "$COMMIT" ]] || { echo "ERROR: unexpected commit"; exit 1; }
  cp -R "$W/repo/src" "$W/z-push-$TAG"
  cp "$W/repo/LICENSE" "$W/z-push-$TAG/LICENSE"
  tar -C "$W" --owner=0 --group=0 --no-xattrs -czf "$SRC" "z-push-$TAG"
  (cd "$HERE/vendor" && sha256sum "z-push-$TAG.tar.gz" >"z-push-$TAG.sha256")
fi

mkdir -p "$W/p/vendor" "$HERE/dist"
cp "$HERE/src/install.sh" "$HERE/src/proxy.sh" "$HERE/src/uninstall.sh" "$HERE/src/test.py" "$HERE/README.md" "$HERE/LICENSE" "$W/p/"
cp "$SRC" "$HERE/vendor/z-push-$TAG.sha256" "$HERE/vendor/zimbra76.tgz" "$W/p/vendor/"
chmod 755 "$W/p/"*.sh
tar -C "$W/p" --owner=0 --group=0 --no-xattrs -czf "$W/payload.tar.gz" .
SUM="$(sha256sum "$W/payload.tar.gz" | cut -d' ' -f1)"
cat >"$OUT" <<HEADER
#!/usr/bin/env bash
# Z-Push $TAG + Zimbra single-file installer.
#   sudo bash $(basename "$OUT")             install or update
#   sudo bash $(basename "$OUT") --uninstall  remove (keeps sync state)
#   sudo bash $(basename "$OUT") --purge      remove including sync state and logs
set -euo pipefail
case "\${1:-}" in
  ""|--uninstall|--purge) ;;
  *) echo "usage: sudo bash \$0 [--uninstall|--purge]"; exit 1 ;;
esac
[[ \$EUID -eq 0 ]] || { echo "run as root: sudo bash \$0"; exit 1; }
D="\$(mktemp -d)"
trap 'rm -rf "\$D"' EXIT
START="\$(awk '/^__ARCHIVE__\$/{print NR+1; exit}' "\$0")"
tail -n "+\$START" "\$0" >"\$D/payload.tar.gz"
echo "$SUM  \$D/payload.tar.gz" | sha256sum -c --quiet || { echo "ERROR: package is corrupt (copy it again)"; exit 1; }
tar -xzf "\$D/payload.tar.gz" -C "\$D"
case "\${1:-}" in
  "") bash "\$D/install.sh" ;;
  --uninstall) bash "\$D/uninstall.sh" ;;
  --purge) bash "\$D/uninstall.sh" --purge ;;
esac
exit 0
__ARCHIVE__
HEADER
cat "$W/payload.tar.gz" >>"$OUT"
chmod 755 "$OUT"
echo "DONE: $OUT ($(du -h "$OUT" | cut -f1))"
echo "SHA-256: $(sha256sum "$OUT" | cut -d' ' -f1)"
