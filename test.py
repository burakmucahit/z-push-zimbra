#!/usr/bin/env python3
"""ActiveSync eşitleme denemesi.

ZP_USER=kullanici@alan ZP_PASS=... [ZP_SUBJECT=konu] python3 -I test.py sunucu.adi
"""
import base64, os, sys, urllib.request, urllib.error

HOST = sys.argv[1]
USER, PASS = os.environ["ZP_USER"], os.environ["ZP_PASS"]
SUBJECT = os.environ.get("ZP_SUBJECT")
URL = f"https://{HOST}/Microsoft-Server-ActiveSync"
RESULTS = []


def check(name, ok, detail=""):
    RESULTS.append(bool(ok))
    print(("GEÇTİ " if ok else "KALDI ") + name + ("" if ok else f"  -> {detail}"))


def call(method, cmd=None, body=None, password=PASS, policy=None):
    url = URL
    if cmd:
        url += f"?Cmd={cmd}&User={urllib.request.quote(USER)}&DeviceId=ZPUSHTEST&DeviceType=SmartPhone"
    req = urllib.request.Request(url, data=body, method=method)
    req.add_header("Authorization", "Basic " + base64.b64encode(f"{USER}:{password}".encode()).decode())
    req.add_header("User-Agent", "zpush-test/1.0")
    req.add_header("MS-ASProtocolVersion", "14.0")
    if policy is not None:
        req.add_header("X-MS-PolicyKey", policy)
    if body is not None:
        req.add_header("Content-Type", "application/vnd.ms-sync.wbxml")
    try:
        r = urllib.request.urlopen(req, timeout=90)
        return r.status, dict(r.headers), r.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read()


def enc(tree):
    out, page = bytearray(b"\x03\x01\x6a\x00"), [0]

    def node(n):
        (cp, tag), content = n
        if cp != page[0]:
            out.extend((0x00, cp))
            page[0] = cp
        if content is None:
            out.append(tag)
            return
        out.append(tag | 0x40)
        if isinstance(content, str):
            out.extend(b"\x03" + content.encode() + b"\x00")
        else:
            for c in content:
                node(c)
        out.append(0x01)

    node(tree)
    return bytes(out)


def dec(data):
    """[(yol, metin)] listesi; yol = ((kod sayfası, etiket), ...)"""
    i, page, stack, found = 4, 0, [], []

    def mb(i):
        v = 0
        while True:
            b = data[i]
            i += 1
            v = (v << 7) | (b & 0x7F)
            if not b & 0x80:
                return v, i

    while i < len(data):
        b = data[i]
        i += 1
        if b == 0x00:
            page = data[i]
            i += 1
        elif b == 0x01:
            stack.pop()
        elif b == 0x03:
            j = data.index(0, i)
            found.append((tuple(stack), data[i:j].decode("utf-8", "replace")))
            i = j + 1
        elif b == 0xC3:
            n, i = mb(i)
            found.append((tuple(stack), data[i:i + n].decode("utf-8", "replace")))
            i += n
        else:
            if b & 0x40:
                stack.append((page, b & 0x3F))
    return found


def values(found, tag):
    return [v for path, v in found if path and path[-1] == tag]


code, headers, _ = call("OPTIONS", password=PASS + "-yanlis")
check("yanlış parola reddediliyor", code == 401, code)
code, headers, _ = call("OPTIONS")
versions = next((v for k, v in headers.items() if k.lower() == "ms-asprotocolversions"), "")
check("giriş ve ActiveSync sürümleri", code == 200 and "14" in versions, (code, versions))

def provision(inner, key):
    tree = ((14, 0x05), [((14, 0x06), [((14, 0x07), inner)])])
    code, _, body = call("POST", "Provision", enc(tree), policy=key)
    return code, dec(body) if code == 200 else []


code, f = provision([((14, 0x08), "MS-EAS-Provisioning-WBXML")], "0")
keys = values(f, (14, 0x09))
check("ilke isteği", code == 200 and keys, (code, f))
key = keys[0] if keys else "0"
code, f = provision([((14, 0x08), "MS-EAS-Provisioning-WBXML"), ((14, 0x09), key), ((14, 0x0B), "1")], key)
keys = values(f, (14, 0x09))
check("ilke onayı", code == 200 and keys, (code, f))
key = keys[0] if keys else key

code, _, body = call("POST", "FolderSync", enc(((7, 0x16), [((7, 0x12), "0")])), policy=key)
f = dec(body) if code == 200 else []
ids = values(f, (7, 0x08))
names = values(f, (7, 0x07))
types = values(f, (7, 0x0A))
check("klasör eşitleme", code == 200 and values(f, (7, 0x0C)) and ids, (code, f[:10]))
print("   klasörler:", ", ".join(names))
inbox = next((i for i, t in zip(ids, types) if t == "2"), None)
check("gelen kutusu bulundu", inbox, list(zip(names, types)))

def sync(sync_key, fetch):
    col = [((0, 0x0B), sync_key), ((0, 0x12), inbox)]
    if fetch:
        col += [((0, 0x13), None), ((0, 0x15), "25")]
    code, _, body = call("POST", "Sync", enc(((0, 0x05), [((0, 0x1C), [((0, 0x0F), col)])])), policy=key)
    return code, dec(body) if code == 200 and body else []


if inbox:
    code, f = sync("0", False)
    sk = values(f, (0, 0x0B))
    check("gelen kutusu eşitleme başlatma", code == 200 and sk, (code, f))
    if sk:
        code, f = sync(sk[0], True)
        text = [v for _, v in f]
        check("gelen kutusu içeriği", code == 200 and values(f, (0, 0x0B)), (code, f[:10]))
        if SUBJECT:
            check("gönderilen e-posta ActiveSync ile geliyor", any(SUBJECT in v for v in text), text[:20])

print(f"\n{sum(RESULTS)}/{len(RESULTS)} geçti")
sys.exit(0 if all(RESULTS) else 1)
