# z-push-zimbra

Zimbra için Z-Push (ActiveSync) kurulum paketi.

- Z-Push 2.7.7: https://github.com/Z-Hub/Z-Push
- Zimbra Backend 75: https://sourceforge.net/projects/zimbrabackend/

## Gereksinimler

- Ubuntu 22.04 veya 24.04
- Zimbra 10.1 FOSS, tek sunucu, proxy HTTPS modunda

## Kurulum

```bash
sudo bash z-push-kurulum-2.7.7.sh
```

Dosya: [dist/z-push-kurulum-2.7.7.sh](dist/z-push-kurulum-2.7.7.sh)

| Seçenek | Açıklama |
|---|---|
| `--kaldir` | Kaldırır, eşitleme verisi kalır |
| `--sil` | Eşitleme verisi ve günlüklerle birlikte kaldırır |
| `TZ_NAME` | Saat dilimi, varsayılan `Europe/Istanbul` |
| `MAX_CIHAZ` | Eş zamanlı cihaz sayısı, varsayılan 50 |

```bash
sudo MAX_CIHAZ=80 bash z-push-kurulum-2.7.7.sh
```

## Telefon ayarı

Hesap türü Exchange, sunucu Zimbra adresi, kullanıcı adı tam e-posta adresi.

## Yönetim

- Cihaz listesi: `sudo -u zpush z-push-admin -a list`
- Günlükler: `/var/log/z-push/`

## Paketi yeniden üretme

```bash
./paketle.sh
```

## Lisans

Z-Push AGPL-3.0 (bkz. `LICENSE`). Zimbra Backend GPL v2 (`vendor/zimbra75.tgz` içindeki dosya başlıkları).
