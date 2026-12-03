# z-push-zimbra

Z-Push (ActiveSync) installer for Zimbra.

- Z-Push 2.7.7: https://github.com/Z-Hub/Z-Push
- Zimbra Backend 75: https://sourceforge.net/projects/zimbrabackend/

## Requirements

- Ubuntu 22.04 or 24.04
- Zimbra 10.1 FOSS, single server, proxy in HTTPS mode

## Installation

Only this one file is needed. It is self-contained: Z-Push, the Zimbra Backend and the install
scripts are packed inside it. Cloning the repository is not required. System packages (PHP, nginx)
are installed from the Ubuntu repositories.

```bash
curl -LO https://raw.githubusercontent.com/burakmucahit/z-push-zimbra/main/dist/z-push-install-2.7.7.sh
sudo bash z-push-install-2.7.7.sh
```

The installer checks the installed PHP version, installs missing packages, copies Z-Push to
`/usr/share/z-push` and adds itself to the Zimbra nginx proxy.

| Option | Description |
|---|---|
| `--uninstall` | Remove, keep sync data |
| `--purge` | Remove including sync data and logs |
| `TZ_NAME` | Time zone, default `Europe/Istanbul` |
| `MAX_DEVICES` | Concurrent devices, default 50 |

```bash
sudo MAX_DEVICES=80 bash z-push-install-2.7.7.sh
```

## Phone setup

Account type Exchange, server = Zimbra host name, user name = full e-mail address.

## Administration

- List devices: `sudo -u zpush z-push-admin -a list`
- Logs: `/var/log/z-push/`
- `config.php` is rewritten when the installer runs again; the previous copy is kept in `/var/backups/z-push/`.
- After a Zimbra upgrade the proxy routing is restored within 15 minutes.

## Development

Sources are in `src/`; the installer in `dist/` is generated from them. After a change, rebuild
and commit both:

```bash
./build.sh
```

## License

Z-Push is AGPL-3.0 (see `LICENSE`). Zimbra Backend is GPL v2 (see the file headers in `vendor/zimbra75.tgz`).
