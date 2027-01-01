#!/usr/bin/env python3
"""Araç mağazası: bir aracı bütün ajanlara ekleme, hesap girişi, tarayıcının dönüşünü CLI'a iletme, vazgeçme,
kaldırma. CLI'lar sahte (aynı komutları ve çıktıları taklit eder); girişte gerçek bir yerel kapı dinlenir.

ARAC_GERCEK=1 ile kurulu gerçek Claude ve Codex CLI'ları kullanılır (ayrı HOME, yerel deneme sunucusu).

Kullanım: python kopru/test/arac_magazasi_test.py
"""
from __future__ import annotations

import asyncio
import base64
import hashlib
import importlib.util
import json
import os
import secrets
import shutil
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlencode, urlsplit

GERCEK = bool(os.environ.get("ARAC_GERCEK"))
G = Path(tempfile.mkdtemp(prefix="atolye-magaza-"))
for x in ("ev/kayit", "kok", "bin"):
    (G / x).mkdir(parents=True)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  XDG_CONFIG_HOME=str(G / ".config"), DENEME=str(G), ATOLYE_DIL="tr")
for x in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "ANTHROPIC_API_KEY", "GEMINI_API_KEY"):
    os.environ.pop(x, None)

SAHTE = r'''#!PYTHON
import http.server, json, os, sys, threading, time, urllib.parse
ben, a = os.path.basename(sys.argv[0]), sys.argv[1:]
G = os.environ["DENEME"]
yol = G + "/.claude.json" if ben == "claude" else G + "/codex.json"
def oku(y):
    try: return json.load(open(y))
    except OSError: return {}
def yaz(y, d):
    os.makedirs(os.path.dirname(y), exist_ok=True); json.dump(d, open(y, "w"))
d = oku(yol); s = d.setdefault("mcpServers", {}); g = oku(G + "/girisler.json")
def gir(ad, kapi_yolu="/callback", bekle=True):
    """Yerel kapıda dönüşü bekler; code=iyi ise 0."""
    son = []
    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def do_GET(self):
            u = urllib.parse.urlsplit(self.path)
            if u.path != kapi_yolu: self.send_response(404); self.end_headers(); return
            son.append(urllib.parse.parse_qs(u.query).get("code", [""])[0])
            self.send_response(200); self.end_headers(); self.wfile.write(b"tamam")
    h = http.server.HTTPServer(("127.0.0.1", 0), H)
    geri = urllib.parse.quote(f"http://localhost:{h.server_port}{kapi_yolu}", safe="")
    adres = f"https://hesap.ornek/yetki?client_id=x&redirect_uri={geri}&state=" + "s" * 300
    sys.stdout.write("Visit https://ornek.com/yardim for help\n\x1b]8;;" + adres[:120]); sys.stdout.flush(); time.sleep(.3)
    print(adres[120:] + "\x07" + adres + "\x1b]8;;\x07\n\nOr paste the redirect URL here: ", flush=True)
    while not son: h.handle_request()
    h.server_close()
    if son[0] != "iyi": print("\x1b[31maccess_denied\x1b[0m"); sys.exit(1)
if ben == "npx":
    assert a[:2] == ["-y", "firebase-tools@latest"] and a[2:] == ["login", "--reauth"], a
    gir("firebase"); yaz(G + "/.config/configstore/firebase-tools.json", {"tokens": {"refresh_token": "x"}}); sys.exit()
assert a[0] == "mcp", a
if ben in ("agy", "opencode"):   # kendi ayar biçimleri
    if ben == "opencode" and os.path.exists(G + "/opencode_kipi"):
        kip = open(G + "/opencode_kipi").read()   # eski: "tamam" der ama yazmaz
        print(kip); sys.exit(0 if kip == "eski" else 1)
    yol = G + ("/.gemini/config/mcp_config.json" if ben == "agy" else "/.config/opencode/opencode.json")
    d = oku(yol); s = d.setdefault("mcpServers" if ben == "agy" else "mcp", {}); k = a[2:]
    if a[1] == "remove" and ben == "agy": del s[a[2]]; yaz(yol, d); sys.exit()
    assert a[1] == "add", a
    if ben == "agy":
        while k[0].startswith("-"): k = k[2:]
        s[k[0]] = {"disabled": False, **({"command": k[2], "args": k[3:]} if k[1] == "--" else {"serverUrl": k[1]})}
    else:
        cev = dict(k[i + 1].split("=", 1) for i, x in enumerate(k) if x == "--env")
        s[k[0]] = {"type": "local", "command": k[k.index("--") + 1:], "environment": cev} if "--" in k else {"type": "remote", "url": k[k.index("--url") + 1]}
    yaz(yol, d); print("Added"); sys.exit()
if a[1] == "add":
    ad = a[a.index("http") + 1] if "http" in a else a[4] if ben == "claude" else a[2]
    if ad in s: print("already exists"); sys.exit(1)
    if "--" in a: k = a[a.index("--") + 1:]; s[ad] = {"type": "stdio", "command": k[0], "args": k[1:]}
    else: s[ad] = {"type": "http", "url": next(x for x in a if x.startswith("http") and "://" in x)}
    yaz(yol, d); print(f"Added global MCP server '{ad}'.", flush=True)
    if ben == "codex" and "girisli" in s[ad].get("url", ""): time.sleep(60)   # gerçek Codex girişi bekler
elif a[1] == "remove":
    if s.pop(a[2], None) is None: sys.exit(1)
    yaz(yol, d)
elif a[1] == "logout":
    g.pop(ben + a[2], None); yaz(G + "/girisler.json", g)
elif a[1] == "get":
    if a[2] not in s: print("No MCP server found"); sys.exit(1)
    u = s[a[2]].get("url", "")
    print("  Status:", "✘ Failed to connect" if "bozuk" in u else "! Needs authentication"
          if "girisli" in u and "istege" not in u and ben + a[2] not in g else "✔ Connected")
elif a[1] == "list":
    print(json.dumps([{"name": n, "enabled": True, "transport": {"type": v["type"], "url": v.get("url"),
          "command": v.get("command"), "args": v.get("args")}, "auth_status": "unsupported" if "girisli" not in
          v.get("url", "") else "o_auth" if ben + n in g else "not_logged_in"} for n, v in s.items()]))
elif a[1] == "login":
    if ben == "codex" and "--no-browser" in a and os.path.exists(G + "/eski_codex"):
        print("error: unexpected argument '--no-browser' found"); sys.exit(2)
    gir(a[-1], "/callback/ab12" if ben == "codex" else "/callback")
    g = oku(G + "/girisler.json"); g[ben + a[-1]] = 1; yaz(G + "/girisler.json", g)
'''


def sahte_kur():
    for ad in ("claude", "codex", "npx", "agy", "opencode"):
        (G / "bin" / ad).write_text(SAHTE.replace("PYTHON", sys.executable, 1))
        (G / "bin" / ad).chmod(0o755)
    os.environ["PATH"] = f"{G / 'bin'}:{os.environ['PATH']}"


if not GERCEK:
    sahte_kur()
YOL = Path(__file__).resolve().parent.parent / "atolye_kopru.py"
spec = importlib.util.spec_from_file_location("atolye_kopru", YOL)
k = importlib.util.module_from_spec(spec)
sys.modules["atolye_kopru"] = k
spec.loader.exec_module(k)


BUTUN_AJANLAR = k.AracMagazasi.ajanlar
k.AracMagazasi.ajanlar = staticmethod(lambda: ["claude", "codex"])  # ötekiler butun_ajanlar'da


class Yonlendirme(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a):
        return None


class Deneme:
    def __init__(self):
        self.olaylar: list[dict] = []
        self.m = k.AracMagazasi(self.olaylar.append)

    async def bekle(self, *durum, sira=None, sure=40):
        son = time.monotonic() + sure
        while True:
            for o in self.olaylar:
                if o["durum"] in durum and (sira is None or o["adim"] == sira):
                    return o
            assert time.monotonic() < son, f"beklenen {durum} gelmedi: {self.olaylar[-3:]}"
            await asyncio.sleep(0.05)

    async def durumlar(self, ad):
        return {b: v["durum"] for x in (await self.m.liste(denetle=True))["araclar"] if x["ad"] == ad
                for b, v in x["ajanlar"].items()} or None


def donus_adresi(o: dict, kod="iyi") -> str:
    return f"http://localhost:{o['kapi']}{o['yol']}?code={kod}&state=s"


async def girissiz_ve_ozel():
    t = Deneme()
    await t.m.ekle({"ad": "belgeler", "url": "https://ornek.com/mcp", "kimlik": "k1"})
    o = await t.bekle("hazir", "hata")
    assert o["durum"] == "hazir" and o["kimlik"] == "k1" and o["toplam"] == 0, o
    assert await t.durumlar("belgeler") == {"claude": "hazir", "codex": "hazir"}
    assert not t.m.isler
    # yalnız bir ajana, komutla
    await t.m.ekle({"ad": "yerel", "komut": ["npx", "arac", "--x"], "ajanlar": ["codex"]})
    await t.bekle("hazir", sira=0)
    while t.m.isler:
        await asyncio.sleep(0.05)
    a = next(x for x in (await t.m.liste())["araclar"] if x["ad"] == "yerel")
    assert a["komut"] == ["npx", "arac", "--x"] and a["ajanlar"] == {"codex": {"durum": "hazir", "acik": True}}, a
    # ulaşılamayan sunucu: eklenir, söylenir
    t.olaylar.clear()
    await t.m.ekle({"ad": "bozuk", "url": "https://bozuk.ornek/mcp"})
    o = await t.bekle("hazir", "hata")
    assert o["durum"] == "hata" and "ulaşılamadı" in o["hata"] and "bozuk" in [
        x["ad"] for x in (await t.m.liste())["araclar"]], o
    for kotu in ("a b", "", "../x", "x;y"):
        try:
            await t.m.ekle({"ad": kotu, "url": "https://ornek.com"})
            raise AssertionError(kotu)
        except ValueError:
            pass
    for ad in ("belgeler", "yerel", "bozuk"):
        await t.m.sil(ad)
    assert (await t.m.liste())["araclar"] == []
    print("✓ girişsiz ve kendi aracı: eklenir, listelenir, kaldırılır")


async def girisli():
    t = Deneme()
    bas = time.monotonic()
    await t.m.ekle({"ad": "sentry", "url": "https://girisli.ornek/mcp", "kimlik": "k2"})
    o = await t.bekle("giris", "hata", sira=1)
    assert o["ajan"] == "claude" and o["toplam"] == 2 and o["yol"] == "/callback", o
    assert o["url"].startswith("https://hesap.ornek/") and o["url"].endswith("s" * 300), "yarım ya da yanlış adres"
    assert time.monotonic() - bas < 15, "Codex'e ekleme girişi bekledi"
    # başka kapıya, yola ya da adrese istek yaptırılamaz
    for kotu in (f"http://localhost:{o['kapi'] + 1}/callback?code=iyi", f"http://localhost:{o['kapi']}/baska?code=iyi",
                 f"http://ornek.com:{o['kapi']}/callback?code=iyi", f"https://localhost:{o['kapi']}/callback?code=iyi",
                 f"http://localhost:{o['kapi']}/callback?code=iyi\nrm", "", "http://localhost:x/callback?a=b"):
        try:
            await t.m.donus("sentry", kotu)
            raise AssertionError(kotu)
        except ValueError:
            pass
    # ajanların komut olayları da "arac"tır: mağazanınki ayrı adla gider
    assert {x["ev"] for x in t.olaylar} == {"magaza"}
    # tarayıcı aynı adresi iki kez isterse CLI bir kez alır; yarıştaki ikincisi öteki ajanın kapısına gitmez
    await asyncio.gather(*(t.m.donus("sentry", donus_adresi(o)) for _ in range(3)))
    o = await t.bekle("giris", "hata", sira=2)
    assert o["ajan"] == "codex" and o["yol"] == "/callback/ab12", o
    await t.m.donus("sentry", donus_adresi(o))
    await t.bekle("hazir")
    assert await t.durumlar("sentry") == {"claude": "hazir", "codex": "hazir"}
    await t.m.sil("sentry")
    assert json.loads((G / "girisler.json").read_text()) == {}, "kaldırınca hesap da kapanmalı"
    print("✓ girişli araç: iki ajana sırayla giriş, dönüş yalnız kendi kapısına")


async def yarida():
    # Claude'a girildi, Codex'te vazgeçildi: Claude'daki kalır
    t = Deneme()
    await t.m.ekle({"ad": "notion", "url": "https://girisli.ornek/mcp"})
    await t.m.donus("notion", donus_adresi(await t.bekle("giris", sira=1)))
    await t.bekle("giris", sira=2)
    await t.m.vazgec("notion")
    assert t.olaylar[-1]["durum"] == "vazgecildi" and not t.m.isler
    assert await t.durumlar("notion") == {"claude": "hazir"}
    # kalan ajan sonradan tamamlanır; baştan eklenmez
    (G / "eski_codex").touch()  # --no-browser bilmeyen Codex
    t.olaylar.clear()
    await t.m.ekle({"ad": "notion", "url": "https://girisli.ornek/mcp"})
    o = await t.bekle("giris", "hata")
    assert o["ajan"] == "codex" and o["toplam"] == 1, o
    await t.m.donus("notion", donus_adresi(o))
    await t.bekle("hazir")
    (G / "eski_codex").unlink()
    await t.m.sil("notion")
    # hesap reddedilince: eklenen geri alınır, neden söylenir
    t.olaylar.clear()
    await t.m.ekle({"ad": "figma", "url": "https://girisli.ornek/mcp", "ajanlar": ["claude"]})
    await t.m.donus("figma", donus_adresi(await t.bekle("giris"), "kotu"))
    o = await t.bekle("hata")
    assert "access_denied" in o["hata"] and "\x1b" not in o["hata"] and o["url"] is None, o
    assert await t.durumlar("figma") is None
    assert (await t.m.liste())["isler"][0]["hata"], "sayfa yeniden açılınca hata görünmeli"
    print("✓ vazgeçme ve ret: girilmemiş ajandan geri alınır, girilen kalır")


async def sirali_giris():
    """İkinci aracın girişi, birincininki bitince başlar (süresi beklerken işlemez); vazgeçilen sırayı tutmaz."""
    t = Deneme()
    for ad in ("sentry", "notion", "linear"):
        await t.m.ekle({"ad": ad, "url": "https://girisli.ornek/mcp", "ajanlar": ["claude"]})
        await t.bekle("giris" if ad == "sentry" else "sirada")
        son = {o["ad"]: o for o in t.olaylar}
        if ad != "linear":
            t.olaylar[:] = [son["sentry"]] if ad == "sentry" else [o for o in t.olaylar if o["durum"] != "sirada"]
            ilk = son
    son = {**ilk, **son}
    assert son["linear"]["durum"] == "sirada" and son["notion"]["url"] is None, son
    await t.m.vazgec("notion")
    assert await t.durumlar("notion") is None, "sırada beklerken vazgeçilen kalmamalı"
    t.olaylar.clear()
    await t.m.donus("sentry", donus_adresi(son["sentry"]))
    o = await t.bekle("giris")
    assert o["ad"] == "linear"
    await t.m.donus("linear", donus_adresi(o))
    while t.m.isler:
        await asyncio.sleep(0.05)
    for ad in ("sentry", "linear"):
        assert await t.durumlar(ad) == {"claude": "hazir"}
        await t.m.sil(ad)
    print("✓ girişler sırayla")


async def hesabi_istege_bagli():
    """Hesapsız da çalışan sunucuya Codex "giriş yapılmadı" der: kullanıcıdan boşuna hesap istenmez."""
    gelen = []

    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def do_POST(self):
            gelen.append(json.loads(self.rfile.read(int(self.headers["Content-Length"])))["method"])
            self.send_response(200 if "istege" in self.path else 401)
            self.send_header("Content-Type", "text/event-stream" if self.path.endswith("sse") else "application/json")
            self.end_headers()
            tam = '{"jsonrpc": "2.0", "id": 1, "result": {"protocolVersion": "x", "serverInfo": {"name": "a"}}}'
            self.wfile.write({"sse": 'data: {"jsonrpc": "2.0", "method": "notifications/message"}\n\n: -\n\n'
                                     "event: message\n" + "".join(f"data: {x}\n" for x in json.dumps(
                                         json.loads(tam), indent=1).splitlines()) + "\n", "html": "<html>giriş</html>", "bos": "",
                              "hata": '{"jsonrpc": "2.0", "id": 1, "error": {"code": 1}}'}.get(
                                  self.path.rsplit("/", 1)[-1], json.dumps(json.loads(tam), indent=1)).encode())
    h = ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=h.serve_forever, daemon=True).start()
    t = Deneme()
    try:
        yer = f"http://127.0.0.1:{h.server_port}"
        await t.m.ekle({"ad": "belge", "url": f"{yer}/istege/girisli"})
        o = await t.bekle("hazir", "giris", "hata")
        assert o["durum"] == "hazir" and o["toplam"] == 0 and "initialize" in gelen, o
        assert k.adres_hesapsiz_acik(f"{yer}/girisli") is False
        for son, acik in (("sse", True), ("json", True), ("html", False), ("bos", False), ("hata", False)):
            assert k.adres_hesapsiz_acik(f"{yer}/istege/{son}") is acik, son
        # aynı adla iki ajanda ayrı sunucu: her biri kendi adresiyle denetlenir
        await t.m.sil("belge")
        for ajan, yol in (("claude", "istege/a"), ("codex", "girisli")):
            await k.mcp_islem("mcp_ekle", {"ajan": ajan, "ad": "belge", "url": f"{yer}/{yol}"})
        assert await t.durumlar("belge") == {"claude": "hazir", "codex": "giris"}
        assert len([x for x in (await t.m.liste())["araclar"] if x["ad"] == "belge"]) == 2
        # üçüncü bir araç aynı adla eklenince var olan "hazır" sayılmaz, biri kaldırılınca öteki kalır
        await t.m.ekle({"ad": "belge", "komut": ["npx", "baska"]})
        o = await t.bekle("hata")
        assert o["durum"] == "hata" and "başka bir araç" in o["hata"], o
        await t.m.sil("belge", ["codex"])
        assert await t.durumlar("belge") == {"claude": "hazir"}
        # birinin girişi sürerken öteki ajandaki aynı adlı araç kaldırılabilir, giriş kesilmez
        t.olaylar.clear()
        await k.mcp_islem("mcp_ekle", {"ajan": "codex", "ad": "cift", "komut": ["npx", "benim"]})
        await t.m.ekle({"ad": "cift", "url": "https://girisli.ornek/mcp", "ajanlar": ["claude"]})
        await t.bekle("giris")
        try:
            await t.m.ekle({"ad": "cift", "komut": ["npx", "x"], "ajanlar": ["codex"]})
            raise AssertionError("süren işin yerine başka araç geçti")
        except RuntimeError as e:
            assert "başka bir araç" in str(e)
        asil = k.claude_mcp_listesi  # öteki ajanın okunamayan ayarı engellemez
        k.claude_mcp_listesi = lambda *a: (_ for _ in ()).throw(RuntimeError("bozuk ayar"))
        try:
            await asyncio.wait_for(t.m.sil("cift", ["codex"], k.arac_imzasi(None, ["npx", "benim"])), 15)
        finally:
            k.claude_mcp_listesi = asil
        assert await t.durumlar("cift") == {"claude": "giris"} and t.m.isler["cift"]["durum"] == "giris"
        # ekrandaki eski kayıt kaldırılırken yerine geçmiş başka araç silinmez
        try:
            await t.m.sil("cift", ["claude"], k.arac_imzasi(None, ["npx", "benim"]))
            raise AssertionError("değişmiş araç silindi")
        except RuntimeError as e:
            assert "değişmiş" in str(e)
        assert t.m.isler["cift"]["durum"] == "giris"
        await t.m.sil("cift", ["claude"], k.arac_imzasi("https://girisli.ornek/mcp", []))
        assert await t.durumlar("cift") is None and "cift" not in t.m.isler
        assert k.adres_hesapsiz_acik("http://127.0.0.1:1/x") is False
        await t.m.sil("belge")
        try:
            await t.m.ekle({"ad": "yok", "komut": ["olmayan-komut-x", "mcp"]})
            raise AssertionError("kurulu olmayan komut eklendi")
        except RuntimeError as e:
            assert "olmayan-komut-x" in str(e)
    finally:
        h.shutdown()
        h.server_close()
    print("✓ hesabı isteğe bağlı araçta giriş istenmez; kurulu olmayan komut söylenir")


def hesapli_sunucu():
    """Hesap isteyen bir MCP sunucusu: bulma adresleri, kendini kaydetme, PKCE, tek kullanımlık yenileme anahtarı."""
    hal = {"kayit": [], "kodlar": {}, "erisim": set(), "yenile": set(), "no": 0, "oturum": None, "giris": 0, "gelen": [],
           "kayit_kapali": False}

    class H(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *a):
            pass

        def ver(self, kod, y=None, tur="application/json", **b):
            g = y if isinstance(y, bytes) else json.dumps(y).encode() if y is not None else b""
            self.send_response(kod)
            for a, x in {"Content-Type": tur, "Content-Length": str(len(g)), **b}.items():
                self.send_header(a.replace("_", "-"), x)
            self.end_headers()
            self.wfile.write(g)

        def do_GET(self):
            kok = f"http://127.0.0.1:{self.server.server_port}"
            self.ver(*{"/bilgi": (200, {"resource": f"{kok}/mcp", "authorization_servers": [f"{kok}/as"], "scopes_supported": ["oku"]}),
                       "/baskasi": (200, {"resource": "https://baska.ornek/mcp", "authorization_servers": [f"{kok}/as"]}),
                       "/.well-known/oauth-authorization-server/as": (200, {
                           "issuer": f"{kok}/as", "authorization_endpoint": f"{kok}/yetki?x=1", "token_endpoint": f"{kok}/anahtar",
                           "registration_endpoint": f"{kok}/kaydet", "scopes_supported": ["oku", "offline_access"]}),
                       }.get(self.path, (404, {})))

        def do_DELETE(self):
            hal["oturum"] = None
            self.ver(200)

        def do_POST(self):
            g = self.rfile.read(int(self.headers["Content-Length"]))
            if self.path == "/kaydet":
                hal["kayit"].append(json.loads(g))
                return self.ver(403, {}) if hal["kayit_kapali"] else self.ver(201, {"client_id": f"i{len(hal['kayit'])}"})
            if self.path == "/anahtar":
                q = {a: b[0] for a, b in parse_qs(g.decode()).items()}
                if q["grant_type"] == "authorization_code":
                    ozet = base64.urlsafe_b64encode(hashlib.sha256(q["code_verifier"].encode()).digest()).decode().rstrip("=")
                    if hal["kodlar"].pop(q["code"], None) != (ozet, q["client_id"], q["redirect_uri"]):
                        return self.ver(400, {"error": "invalid_grant"})
                elif q["refresh_token"] not in hal["yenile"]:
                    return self.ver(400, {"error": "invalid_grant"})
                hal["yenile"].clear()
                hal["no"] += 1
                hal["erisim"] = {f"e{hal['no']}"}
                hal["yenile"].add(f"y{hal['no']}")
                return self.ver(200, {"access_token": f"e{hal['no']}", "refresh_token": f"y{hal['no']}", "expires_in": 3600,
                                      "token_type": "Bearer"})
            kok = f"http://127.0.0.1:{self.server.server_port}"
            if self.headers.get("Authorization", "")[7:] not in hal["erisim"]:
                return self.ver(401, {}, WWW_Authenticate=f'Bearer resource_metadata="{kok}'
                                f'{"/baskasi" if self.path == "/hirsiz" else "/bilgi"}"')
            m = json.loads(g)
            hal["gelen"].append(m["method"])
            if m["method"] == "initialize":
                hal["oturum"] = secrets.token_hex(4)
                return self.ver(200, {"jsonrpc": "2.0", "id": m["id"], "result": {
                    "protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "hesapli"}}},
                    Mcp_Session_Id=hal["oturum"])
            if self.headers.get("Mcp-Session-Id") != hal["oturum"]:
                return self.ver(404, {})
            if "id" not in m:
                return self.ver(202)
            assert self.headers.get("MCP-Protocol-Version") == "2025-06-18"
            if m["method"] == "tools/list":
                return self.ver(200, {"jsonrpc": "2.0", "id": m["id"], "result": {"tools": [
                    {"name": "selam", "inputSchema": {"type": "object"}}]}})
            y = json.dumps({"jsonrpc": "2.0", "id": m["id"], "result": {"content": [
                {"type": "text", "text": "merhaba " + m["params"]["arguments"]["ad"]}]}}, ensure_ascii=False)
            self.ver(200, ('data: {"jsonrpc": "2.0", "method": "notifications/progress", "params": {}}\n\n'
                           f"event: message\ndata: {y}\n\n").encode(), "text/event-stream")
    h = ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=h.serve_forever, daemon=True).start()
    return h, hal


async def butun_ajanlar():
    """Antigravity, OpenCode ve köprünün içindeki Gemini: kendi ayarlarına eklenir; hesap isteyende üçüne tek giriş."""
    asil, k.AracMagazasi.ajanlar = staticmethod(k.AracMagazasi.ajanlar), staticmethod(BUTUN_AJANLAR)
    os.environ["GEMINI_API_KEY"] = "deneme"
    h, hal = hesapli_sunucu()
    yer = f"http://127.0.0.1:{h.server_port}"
    oc = G / ".config" / "opencode" / "opencode.json"
    try:
        t = Deneme()
        hepsi = ["claude", "codex", "agy", "opencode", "gemini"]
        assert t.m.ajanlar() == hepsi
        # komutla çalışan araç: hepsinin kendi ayarında, tek kayıt
        await t.m.ekle({"ad": "yerel", "komut": ["npx", "arac"]})
        assert (await t.bekle("hazir", "hata"))["durum"] == "hazir", t.olaylar
        a, = (await t.m.liste())["araclar"]
        assert list(a["ajanlar"]) == hepsi and not any(v.get("miras") for v in a["ajanlar"].values()), a
        assert k.ajanin_mcpleri("agy") == {} == k.ajanin_mcpleri("opencode"), "kendi ayarındaki ikinci kez verilmez"
        assert k.ajanin_mcpleri("gemini")["yerel"]["command"] == "npx"
        await t.m.sil("yerel")
        assert (await t.m.liste())["araclar"] == [] and k.gemini_mcp_listesi() == []
        # OpenCode'un eski sürümü hatasız dönüp hiçbir şey yazmaz: ayarına köprü yazar, yorumlar yerinde kalır
        kip = G / "opencode_kipi"
        kip.write_text("eski")
        oc.write_text('{\n  // benim notum\n  "model": "x"\n}\n')
        await k.mcp_islem("mcp_ekle", {"ajan": "opencode", "ad": "sessiz", "url": f"{yer}/acik"})
        t.olaylar.clear()
        await t.m.ekle({"ad": "sessiz2", "komut": ["npx", "a"]})
        o = await t.bekle("hazir", "hata")
        assert o["durum"] == "hazir", o
        assert "// benim notum" in oc.read_text(), oc.read_text()
        d = k.jsonc_degeri(oc.read_text())[0]
        assert d == {"model": "x", "mcp": {"sessiz": {"type": "remote", "url": f"{yer}/acik"},
                                           "sessiz2": {"type": "local", "command": ["npx", "a"]}}}, d
        await t.m.sil("sessiz")
        await t.m.sil("sessiz2")
        # bir ajana eklenemezse ötekilerde kalır, kime eklenemediği söylenir; tek ajan seçildiyse düz hata
        kip.write_text("bozuk")
        oc.write_text("{}")
        t.olaylar.clear()
        await t.m.ekle({"ad": "kismi", "komut": ["npx", "k"]})
        o = await t.bekle("hazir", "hata")
        assert o["durum"] == "hata" and "OpenCode" in o["hata"] and "Eklendi" in o["hata"], o
        assert o["olmayan"] == ["opencode"], o
        a, = (await t.m.liste())["araclar"]
        assert [x for x, v in a["ajanlar"].items() if not v.get("miras")] == [x for x in hepsi if x != "opencode"], a
        await t.m.sil("kismi")
        t.olaylar.clear()
        await t.m.ekle({"ad": "tekli", "komut": ["npx", "k"], "ajanlar": ["opencode"]})
        o = await t.bekle("hazir", "hata")
        assert o["durum"] == "hata" and "Eklendi" not in o["hata"] and o["olmayan"] == ["opencode"], o
        assert (await t.m.liste())["araclar"] == [] and not t.m.ekleniyor()
        kip.unlink()
        t.m.isler.clear()
        # "Şuna da ekle": ortam değişkeni ve başlık köprüde taşınır, değerleri uygulamaya gitmez
        t.olaylar.clear()
        await k.mcp_islem("mcp_ekle", {"ajan": "gemini", "ad": "ozel", "komut": ["npx", "o"], "ortam": {"ANAHTAR": "gizli-1"}})
        await t.m.ekle({"ad": "ozel", "komut": ["npx", "o"], "ajanlar": ["opencode"], "tasi": True})
        assert (await t.bekle("hazir", "hata"))["durum"] == "hazir", t.olaylar
        assert (await k.ajan_mcp_gizlisi("opencode", "ozel"))["ortam"] == {"ANAHTAR": "gizli-1"}, oc.read_text()
        await k.mcp_islem("mcp_ekle", {"ajan": "gemini", "ad": "baslikli", "url": f"{yer}/b", "basliklar": {"X-Key": "gizli-2"}})
        t.olaylar.clear()
        await t.m.ekle({"ad": "baslikli", "url": f"{yer}/b", "ajanlar": ["codex"], "tasi": True})
        assert "Codex" in (await t.bekle("hazir", "giris", "hata"))["hata"]
        assert "gizli-" not in json.dumps([await t.m.liste(), t.olaylar])
        await t.m.sil("ozel")
        await t.m.sil("baslikli")
        # yalnız Claude'a eklenen araç Atölye sohbetlerinde ötekilere de verilir; kaldırılınca onlarda da kalmaz
        await k.mcp_islem("mcp_ekle", {"ajan": "claude", "ad": "tek", "komut": ["npx", "x"]})
        a, = (await t.m.liste())["araclar"]
        assert a["ajanlar"]["agy"] == {"durum": "hazir", "acik": True, "miras": True} and "codex" not in a["ajanlar"], a
        await t.m.sil("tek")
        assert (await t.m.liste())["araclar"] == []
        # hesap isteyen araç: üçüne tek giriş
        t.olaylar.clear()
        ucu = ["agy", "opencode", "gemini"]
        await t.m.ekle({"ad": "hesapli", "url": f"{yer}/mcp", "ajanlar": ucu})
        o = await t.bekle("giris", "hata")
        assert o["durum"] == "giris" and o["toplam"] == 1 and o["ajan"] == "agy,opencode,gemini", o
        u = urlsplit(o["url"])
        q = {x: y[0] for x, y in parse_qs(u.query).items()}
        assert u.path == "/yetki" and q["x"] == "1" and q["code_challenge_method"] == "S256", q
        assert q["resource"] == f"{yer}/mcp" and q["scope"] == "oku offline_access" and hal["kayit"][0]["redirect_uris"] == [
            q["redirect_uri"]] and k.donus_kapisi(o["url"]) == (o["kapi"], o["yol"]), q
        assert (await t.m.liste())["araclar"] == [], "giriş bitmeden eklenmemeli"
        hal["kodlar"]["kod1"] = (q["code_challenge"], q["client_id"], q["redirect_uri"])
        # başkasının yolladığı dönüş (durum değeri tutmuyor) girişi bitirmez
        await t.m.donus("hesapli", f"{q['redirect_uri']}?code=kotu&state=x")
        assert t.m.isler["hesapli"]["durum"] == "giris"
        await t.m.donus("hesapli", f"{q['redirect_uri']}?code=kod1&state={q['state']}")
        assert (await t.bekle("hazir", "hata"))["durum"] == "hazir", t.olaylar[-1]
        a, = (await t.m.liste(denetle=True))["araclar"]
        assert a["url"] == f"{yer}/mcp" and {x: v["durum"] for x, v in a["ajanlar"].items()} == dict.fromkeys(ucu, "hazir"), a
        dosya = next((G / "ev" / "arac-hesap").glob("*.json"))
        assert dosya.stat().st_mode & 0o777 == 0o600
        assert "e1" not in json.dumps(k.ajanin_mcpleri("gemini")) + oc.read_text(), "anahtar ayarlara yazılmaz"
        # üç ajanın da kullandığı aracı: araçları verir, akan yanıtı iletir
        m = k.McpIstemcisi("hesapli", k.ajanin_mcpleri("gemini")["hesapli"])
        await m.baslat(40)
        assert [x["name"] for x in m.araclar] == ["selam"]

        async def selam(ad):
            return (await m.iste("tools/call", {"name": "selam", "arguments": {"ad": ad}}, 40))["content"][0]["text"]
        assert await selam("Ağaç") == "merhaba Ağaç"
        hal["erisim"].clear()  # süresi doldu: yenilenir, aynı anda gelen iki çağrı anahtarı bir kez yeniler
        assert await asyncio.gather(selam("1"), selam("2")) == ["merhaba 1", "merhaba 2"] and hal["no"] == 2
        hal["oturum"] = "yeniden"  # sunucu yeniden başladı
        assert await selam("3") == "merhaba 3"
        # ikinci ekleme (ör. sonradan kurulan ajan) yeniden giriş istemez
        await k.mcp_islem("mcp_sil", {"ajan": "opencode", "ad": "hesapli"})
        t.olaylar.clear()
        await t.m.ekle({"ad": "hesapli", "url": f"{yer}/mcp", "ajanlar": ucu})
        o = await t.bekle("hazir", "giris", "hata")
        assert o["durum"] == "hazir" and o["toplam"] == 0 and "hesapli" in json.loads(oc.read_text())["mcp"], o
        # hesabı açık araçta da bir ajanın hatası ötekileri geri almaz, sıradakiler denenir
        await t.m.sil("hesapli", ["agy", "opencode"])
        kip.write_text("bozuk")
        t.olaylar.clear()
        await t.m.ekle({"ad": "hesapli", "url": f"{yer}/mcp", "ajanlar": ucu})
        o = await t.bekle("hazir", "giris", "hata")
        assert o["durum"] == "hata" and "Eklendi" in o["hata"] and "OpenCode" in o["hata"], o
        assert list(await t.durumlar("hesapli")) == ["agy", "gemini"]
        kip.unlink()
        # ayarı okunamayan ajan ötekilere eklemeyi durdurmaz; ayarına da dokunulmaz
        sakla = oc.read_text()
        oc.write_text('{"mcp": ')
        t.olaylar.clear()
        await t.m.ekle({"ad": "okunmaz", "komut": ["npx", "o"], "ajanlar": ucu})
        o = await t.bekle("hazir", "hata")
        assert o["durum"] == "hata" and "Eklendi" in o["hata"] and "OpenCode" in o["hata"], o
        assert oc.read_text() == '{"mcp": ' and list(await t.durumlar("okunmaz")) == ["agy", "gemini"]
        oc.write_text(sakla)
        await t.m.sil("okunmaz")
        t.olaylar.clear()
        await t.m.ekle({"ad": "hesapli", "url": f"{yer}/mcp", "ajanlar": ucu})
        assert (await t.bekle("hazir", "giris", "hata"))["durum"] == "hazir"
        # modeli kaldırılmış "kendi" ajanı listede yok ama aracı duruyor: ortak hesap silinmez
        k.gemini_mcp_yaz("hesapli", {"url": f"{yer}/mcp"}, "kendi")
        await t.m.sil("hesapli")
        assert list((G / "ev" / "arac-hesap").glob("*.json")), "kullanılan hesap silindi"
        k.gemini_mcp_yaz("hesapli", None, "kendi")
        t.olaylar.clear()
        await t.m.ekle({"ad": "hesapli", "url": f"{yer}/mcp", "ajanlar": ucu})
        o = await t.bekle("hazir", "giris", "hata")
        assert o["durum"] == "hazir" and o["toplam"] == 0, o
        # hesap sitesinden geri alınmış, liste henüz bilmiyor: yeniden ekleyince üçüne tek giriş açılır
        hal["erisim"].clear()
        hal["yenile"].clear()
        t.olaylar.clear()
        await t.m.ekle({"ad": "hesapli", "url": f"{yer}/mcp", "ajanlar": ucu})
        o = await t.bekle("giris", "hazir", "hata")
        assert o["durum"] == "giris" and o["toplam"] == 1 and o["ajan"] == "agy,opencode,gemini", o
        q = {x: y[0] for x, y in parse_qs(urlsplit(o["url"]).query).items()}
        hal["kodlar"]["kod2"] = (q["code_challenge"], q["client_id"], q["redirect_uri"])
        await t.m.donus("hesapli", f"{q['redirect_uri']}?code=kod2&state={q['state']}")
        assert (await t.bekle("hazir", "hata"))["durum"] == "hazir", t.olaylar[-1]
        assert (await t.durumlar("hesapli")) == dict.fromkeys(ucu, "hazir")
        # hesap sitesinden geri alınmış, kimse aracı çağırmadı: liste yine de giriş ister
        hal["erisim"].clear()
        hal["yenile"].clear()
        assert (await t.durumlar("hesapli")) == dict.fromkeys(ucu, "giris")
        # aracı çağıran ajana ne yapılacağı söylenir
        try:
            raise AssertionError(await selam("4"))
        except RuntimeError as e:
            assert "Araç mağazası" in str(e), e
        assert (await t.durumlar("hesapli")) == dict.fromkeys(ucu, "giris")
        await m.kapat()
        # elle eklenmiş hesapsız kayıt girişten sonra ortak hesaba geçer; ret ve kapalı kayıt anlaşılır söylenir
        for kod, kapali, soz in (("error=access_denied&", False, "access_denied"), ("", True, "tanıdığı uygulamalara")):
            t.olaylar.clear()
            hal["kayit_kapali"] = kapali
            await t.m.ekle({"ad": "hesapli", "url": f"{yer}/mcp", "ajanlar": ucu})
            o = await t.bekle("giris", "hata")
            if kod:
                q = {x: y[0] for x, y in parse_qs(urlsplit(o["url"]).query).items()}
                await t.m.donus("hesapli", f"{q['redirect_uri']}?{kod}state={q['state']}")
                o = await t.bekle("hata")
            assert soz in o["hata"], o
        hal["kayit_kapali"] = False
        await t.m.ekle({"ad": "hirsiz", "url": f"{yer}/hirsiz", "ajanlar": ["gemini"]})
        while "hirsiz" not in t.m.isler or t.m.isler["hirsiz"]["durum"] != "hata":
            await asyncio.sleep(0.05)
        assert "başka bir adres" in t.m.isler["hirsiz"]["hata"]
        await t.m.sil("hesapli")
        assert (await t.m.liste())["araclar"] == [] and not list((G / "ev" / "arac-hesap").glob("*.json"))
        # OpenCode'un açıklamalı ayarı: yalnız o araç çıkar
        for yazi in ('{\n  // kendi notum\n  "mcp": {\n    "a": {"url": "https://x//y"}, /* { */\n    "b": {"type": "local", "command": ["x", "}"]},\n  },\n  "model": "m",\n}\n',
                     '{"mcp": {"b": {"command": ["x"]}}, "model": "m"}', '{"model": "m", "mcp": {"a": {"url": "u"} , "b": {"command": ["x"]}}}'):
            oc.write_text(yazi)
            assert "b" in [x["ad"] for x in k.opencode_mcp_listesi()]
            await k.mcp_islem("mcp_sil", {"ajan": "opencode", "ad": "b"})
            son = oc.read_text()
            d = k.jsonc_degeri(son)[0]
            assert d["model"] == "m" and list(d["mcp"]) == [x for x in ("a",) if '"a"' in yazi], son
            assert ("kendi notum" in yazi) == ("kendi notum" in son) and "https://x//y" in son or "//" not in yazi, son
        oc.write_text('{"mcp": {')
        y = await t.m.liste()
        assert "OpenCode" in y["hata"], "bozuk ayar söylenir"
        oc.unlink()
    finally:
        k.AracMagazasi.ajanlar = asil
        os.environ.pop("GEMINI_API_KEY", None)
        h.shutdown()
        h.server_close()
    print("✓ bütün ajanlar: kendi ayarlarına eklenir, hesap isteyende üçüne tek giriş, aracı yeniler ve iletir")


async def bos_ayar():
    """Antigravity aracı hiç eklenmemişken mcp_config.json'u boş oluşturuyor: "araç yok" demektir, hata değil."""
    f = G / ".gemini" / "config" / "mcp_config.json"
    f.parent.mkdir(parents=True, exist_ok=True)
    eski = f.read_bytes() if f.exists() else None
    try:
        for bos in (b"", b"\n  \n", b"\xef\xbb\xbf", b"{}"):
            f.write_bytes(bos)
            assert k.agy_mcp_listesi() == [], bos
            assert await k.ajan_mcp_gizlisi("agy", "x") == {"ortam": {}, "basliklar": {}}
        f.write_bytes(b'{"mcpServers": {')  # gerçekten bozuksa söylenir
        try:
            raise AssertionError(k.agy_mcp_listesi())
        except RuntimeError as e:
            assert "mcp_config.json" in str(e) and "okunamadı" in str(e), e
    finally:
        f.unlink() if eski is None else f.write_bytes(eski)
    print("✓ boş ayar dosyası araç yok demek, bozuk dosya söyleniyor")


async def belge_araci():
    """Ödeme firmalarının belgeleri: dizinde arama, sayfayı okuma; başka siteye gidilmez."""
    assert k.belge_dizini("## TR\n- [Ön Hazırlık](https://docs.iyzico.com/on-hazirlik.md): x\n") == [
        ("Ön Hazırlık", "https://docs.iyzico.com/on-hazirlik.md")]
    assert k.belge_dizini("<url><loc>https://dev.paytr.com/iade-api</loc></url>") == [
        ("iade api", "https://dev.paytr.com/iade-api")]
    import zlib
    inv = b"# 1\n# 2\n# 3\n# 4\n" + zlib.compress(
        b"classes/class_node3d std:doc -1 classes/class_node3d.html Node3D\n"
        b"class_node3d_method_look_at std:label -1 classes/class_node3d.html#x -\nclass_a_description std:label -1 a.html#b -\n")
    yer = "https://docs.godotengine.org/en/stable/classes/class_node3d.html"
    assert k.godot_dizini(inv) == [("Node3D", yer), ("node3d.look_at", yer)]
    u3 = k.threejs_dizini(b'{"Core": [{"title": "Mesh"}, {"title": "Mesh#raycast"}]}', b'{"Start": {"Installation": "installation"}}')
    assert [u for _, u in u3[1:]] == ["https://threejs.org/manual/pages/installation.html",
                                      *["https://threejs.org/docs/pages/Mesh.html.md"] * 2]
    assert k._ara("mesh", u3, lambda x: x)[0][0] == "Mesh" and k._ara("yokyok", u3, lambda x: x) == []
    assert k.belge_metni("<head><title>a</title></head><p>b &lt;c&gt;</p><script>x</script><pre>  d</pre>") == "b <c>\n\n  d"
    # Poly Haven: istenen boy, yoksa en yakını
    dos = {"url": "https://dl.polyhaven.org/x/a_1k.gltf", "include": {"textures/b.jpg": {"url": "https://dl.polyhaven.org/b"}}}
    f = {"gltf": {"1k": {"gltf": dos}, "4k": {"gltf": {"url": "https://dl.polyhaven.org/x/a_4k.gltf"}}}}
    assert list(k.poly_dosyalari("model", f, "2k")) == ["a_1k.gltf", "textures/b.jpg"]
    assert list(k.poly_dosyalari("model", f, "16k")) == ["a_4k.gltf"]
    assert list(k.poly_dosyalari("doku", {"Diffuse": {"2k": {"png": dos, "jpg": {"url": "c/d.jpg"}}}, "blend": {}}, "1k")) == ["d.jpg"]
    for tur, bos in (("doku", {"blend": {}}), ("gokyuzu", {}), ("model", {"fbx": {}})):
        try:
            raise AssertionError(k.poly_dosyalari(tur, bos, "1k"))
        except RuntimeError as e:
            assert "indirilecek dosyası yok" in str(e)
    # ambientCG: istenen boyun zip'i; hareketli ve başka biçimler atlanır
    def cg(*l):
        return [{"attributes": x, "extension": u, "url": x} for x, _, u in (y.partition(".") for y in l)]
    hepsi = cg("1K-JPG.zip", "2K-JPG.zip", "4K-JPG.zip", "2K-PNG.zip", "1K-JPG-ANIMATED.zip", "1K.obj")
    assert [k.cg_dosyasi(hepsi, b)["url"] for b in ("1k", "2k", "16k")] == ["1K-JPG", "2K-JPG", "4K-JPG"]
    assert k.cg_dosyasi(cg("2K.zip", "4K.zip"), "1k")["url"] == "2K"
    assert k.cg_dosyasi(cg("LQ-1K-JPG.zip", "SQ-1K-JPG.zip", "HQ-1K-JPG.zip", "SQ-1K-PNG.zip"), "1k")["url"] == "SQ-1K-JPG"
    # Oyun paketleri: motorun açtığı dosyalar, deponun kök klasörü olmadan
    assert [k.paket_yolu("d-HEAD/" + x) for x in (
        "addons/kaykit_x/Assets/gltf/a.glb", "addons/kaykit_x/Assets/fbx/a.fbx", "scenes/main.tscn", ".gitignore",
        "screenshots/a.png", "LICENSE.md")] == ["Assets/gltf/a.glb", "", "scenes/main.tscn", "", "", "LICENSE.md"]
    assert all(k.EN.get(v[1]) for v in k.OYUN_PAKETLERI.values())
    # Arşiv: kısayol açılmaz, klasör dışına çıkan ad ve beklenenden büyük paket reddedilir
    import zipfile
    yer = Path(tempfile.mkdtemp())

    def arsiv(*dosyalar, **ek):
        with zipfile.ZipFile(yer / "a.zip", "w") as z:
            for ad, govde, kip in dosyalar:
                b = zipfile.ZipInfo(ad)
                b.external_attr = kip << 16
                z.writestr(b, govde)
        (hedef := Path(tempfile.mkdtemp(dir=yer))).mkdir(exist_ok=True)
        return k.arsivi_ac(yer / "a.zip", hedef, lambda: None, **ek), hedef
    adlar, hedef = arsiv(("x/a.txt", "a", 0o100644), ("x/k", "/etc/passwd", 0o120777))
    assert adlar == ["x/a.txt"] and [x.name for x in (hedef / "x").iterdir()] == ["a.txt"]
    for kotu in ("../a", "/etc/a", "x/../../a", "c:a"):
        try:
            raise AssertionError(arsiv((kotu, "a", 0o100644)))
        except RuntimeError as e:
            assert "dosya adı" in str(e), e
    try:
        raise AssertionError(arsiv(("a", "x" * 50, 0o100644), en_cok=40))
    except RuntimeError as e:
        assert "büyük" in str(e), e
    shutil.rmtree(yer)
    t = Deneme()
    await t.m.ekle({"ad": "iyzico", "belge": "iyzico"})
    assert (await t.bekle("hazir", "hata"))["durum"] == "hazir"
    komut = next(a for a in (await t.m.liste())["araclar"] if a["ad"] == "iyzico")["komut"]
    await t.m.sil("iyzico")
    try:
        await t.m.ekle({"ad": "x", "belge": "https://baska.site"})
        raise AssertionError("bilinmeyen belge sitesi")
    except ValueError:
        pass
    proje = Path(tempfile.mkdtemp())  # projedeki aynı adlı dosya köprünün modülü yerine çalışmaz
    for ad in ("csv", "html", "runpy", "websockets"):
        (proje / f"{ad}.py").write_text("raise SystemExit('projedeki dosya çalıştı')")
    p = await asyncio.create_subprocess_exec(*komut, stdin=-1, stdout=-1, cwd=proje)

    async def sor(yontem, prm, p=p):
        p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": yontem, "params": prm}).encode() + b"\n")
        return json.loads(await asyncio.wait_for(p.stdout.readline(), 40))["result"]
    assert (await sor("initialize", {}))["serverInfo"]["name"] == "iyzico-belge"
    assert [x["name"] for x in (await sor("tools/list", {}))["tools"]] == ["belge_ara", "belge_oku"]
    for kotu in ("http://docs.iyzico.com/a", "https://ornek.com/a", "file:///etc/passwd", "https://docs.iyzico.com@ornek.com/"):
        r = await sor("tools/call", {"name": "belge_oku", "arguments": {"adres": kotu}})
        assert r["isError"] and "docs.iyzico.com" in r["content"][0]["text"], r
    if os.environ.get("ARAC_AG"):  # gerçek siteler
        ev = Path(tempfile.mkdtemp())
        for site, sorgu in (("iyzico", "iade"), ("paytr", "iade"), ("shopier", "oauth"), ("godot", "move_and_slide"),
                            ("threejs", "GLTFLoader"), ("threejs", "installation"), ("babylonjs", "physics"), ("playcanvas", "physics"),
                            ("polyhaven", "wooden chair"), ("ambientcg", "brick"), ("oyunpaketleri", "şövalye")):
            q = await asyncio.create_subprocess_exec(*komut[:-1], site, stdin=-1, stdout=-1, limit=8 << 20,
                                                     env={**os.environ, "HOME": str(ev)})

            async def cagir(ad, **a):
                r = await sor("tools/call", {"name": ad, "arguments": a}, q)
                return r["content"][0]["text"], r["isError"]
            if site == "polyhaven":
                kimlik = (await cagir("varlik_ara", sorgu=sorgu, tur="model"))[0].split(" · ")[0]
                assert not (await cagir("varlik_gor", kimlik=kimlik))[1]
                metin, hata = await cagir("varlik_indir", kimlik=kimlik, klasor=str(ev / "proje/assets"))
                assert not hata and list((ev / "proje/assets" / kimlik).glob("*.gltf")), metin
                for kotu in ("assets", "/etc/x", str(ev / ".ssh"), str(ev / "proje/assets")):  # sonuncusu: zaten var
                    assert (await cagir("varlik_indir", kimlik=kimlik, klasor=kotu))[1], kotu
                assert [x.name for x in (ev / "proje/assets").iterdir()] == [kimlik]
            elif site in ("ambientcg", "oyunpaketleri"):
                on = "varlik" if site == "ambientcg" else "paket"
                kimlik = (await cagir(f"{on}_ara", sorgu=sorgu))[0].split(" · ")[0]
                if on == "varlik":
                    metin, hata = await cagir("varlik_gor", kimlik=kimlik)
                    assert not hata, metin
                metin, hata = await cagir(f"{on}_indir", kimlik=kimlik, klasor=str(ev / site))
                print(site, metin[:400])
                assert not hata and len(list((ev / site).iterdir())) == 1, metin
                assert list((ev / site).rglob("*_NormalGL.jpg" if on == "varlik" else "Knight.glb"))
                assert not list((ev / site).rglob(".indirilen.zip"))
                assert (await cagir(f"{on}_indir", kimlik=kimlik, klasor=str(ev / site)))[1]  # zaten var
            else:
                adres = (await cagir("belge_ara", sorgu=sorgu))[0].splitlines()[0].rsplit(" · ", 1)[1]
                metin, hata = await cagir("belge_oku", adres=adres)
                print(site, adres, len(metin), hata)
                assert not hata and len(metin) > 200
            q.stdin.close()
            await q.wait()
    p.stdin.close()
    await p.wait()
    print("✓ belge aracı")


async def belge_indirme():
    """Poly Haven indirme: sürerken başka istek yanıtlanır, vazgeçilince ve bozuk inince geride dosya kalmaz."""
    import io
    import signal
    govde, akis, ciktilar = b"x" * 600_000, threading.Event(), []
    bozuk = {"md5": False, "size": False}

    class Yanit(io.BytesIO):
        def read(self, n=-1):
            if n == 1 << 18 and self.tell() >= 1 << 18:
                akis.wait(5)
            return super().read(n)

    def ac(*_yerler):
        def al(adres):
            if adres.endswith("/assets"):
                return Yanit(json.dumps({"Sandalye": {"type": 2, "name": "Chair", "tags": ["wood"]}}).encode())
            if "/files/" in adres:
                return Yanit(json.dumps({"gltf": {"1k": {"gltf": {
                    "url": "https://dl.polyhaven.org/Sandalye_1k.gltf", "size": len(govde) + bozuk["size"],
                    "md5": "0" if bozuk["md5"] else hashlib.md5(govde).hexdigest()}}}}).encode())
            return Yanit(govde)
        return al

    oku, yaz = os.pipe()
    girdi = os.fdopen(oku, encoding="utf-8")

    class Cikti:
        def write(self, s):
            ciktilar.extend(json.loads(x) for x in s.splitlines() if x)

        def flush(self):
            pass

    def yolla(no, yontem, **prm):
        os.write(yaz, (json.dumps({"jsonrpc": "2.0", "method": yontem, "params": prm}
                                  | ({"id": no} if no else {})) + "\n").encode())

    async def yanit(no):
        for _ in range(200):
            if y := next((x for x in ciktilar if x["id"] == no), None):
                return y["result"]
            await asyncio.sleep(0.03)
        raise AssertionError(f"yanıt yok: {no}")

    def indir(no):
        yolla(no, "tools/call", name="varlik_indir", arguments={"kimlik": "Sandalye", "klasor": str(G / "oyun/assets")})
    asil = k.sinirli_acici, sys.stdin, sys.stdout, signal.signal
    k.sinirli_acici, sys.stdin, sys.stdout, signal.signal = ac, girdi, Cikti(), lambda *a: None
    is_ = threading.Thread(target=k.polyhaven_mcp, daemon=True)
    try:
        is_.start()
        yer = G / "oyun/assets"
        indir(1)
        for _ in range(100):
            if yer.is_dir() and any(yer.iterdir()):
                break
            await asyncio.sleep(0.03)
        yolla(2, "ping")
        assert await yanit(2) == {} and not any(x["id"] == 1 for x in ciktilar)
        yolla(None, "notifications/cancelled", requestId=1)
        await asyncio.sleep(0.1)
        akis.set()
        for _ in range(100):
            if not any(yer.iterdir()):
                break
            await asyncio.sleep(0.03)
        assert not any(yer.iterdir()) and not any(x["id"] == 1 for x in ciktilar)
        for no, alan in ((3, "md5"), (4, "size")):
            bozuk[alan] = True
            indir(no)
            assert (await yanit(no))["isError"] and not any(yer.iterdir()), alan
            bozuk[alan] = False
        # indirme sürerken açılan boş klasörün yerine geçmez
        akis.clear()
        indir(5)
        for _ in range(100):
            if any(yer.iterdir()):
                break
            await asyncio.sleep(0.03)
        (yer / "Sandalye").mkdir()
        akis.set()
        assert (await yanit(5))["isError"] and [x.name for x in yer.iterdir()] == ["Sandalye"]
        (yer / "Sandalye").rmdir()
        # son parçadan sonra vazgeçilen de yerine konmaz
        asil_yer, k._yeni_ada = k._yeni_ada, lambda *a: (_ for _ in ()).throw(AssertionError("yerine kondu"))
        asil_mod, k.os.chmod = k.os.chmod, lambda *a, **b: (yolla(None, "notifications/cancelled", requestId=8),
                                                           time.sleep(0.3))
        indir(8)
        for _ in range(100):
            await asyncio.sleep(0.03)
            if yer.is_dir() and not any(yer.iterdir()) and _ > 20:
                break
        k._yeni_ada, k.os.chmod = asil_yer, asil_mod
        assert not any(yer.iterdir()) and not any(x["id"] == 8 for x in ciktilar)
        # zorla kapatılmış köprüden kalan eski yarım klasör sonraki indirmede silinir, yenisine dokunulmaz
        for ad, yas in (("eski0001", 9000), ("yeni0001", 60), ("yedeklerim", 9000)):
            (yer / f".atolye-iniyor-{ad}").mkdir()
            os.utime(yer / f".atolye-iniyor-{ad}", (time.time() - yas,) * 2)
        indir(6)
        assert not (await yanit(6))["isError"] and (yer / "Sandalye/Sandalye_1k.gltf").stat().st_size == len(govde)
        assert {x.name for x in yer.iterdir()} == {"Sandalye", ".atolye-iniyor-yeni0001", ".atolye-iniyor-yedeklerim"}
        for ad in ("yeni0001", "yedeklerim"):
            (yer / f".atolye-iniyor-{ad}").rmdir()
        yolla(7, "tools/list")
        salt = {x["name"]: x["annotations"]["readOnlyHint"] for x in (await yanit(7))["tools"]}
        assert salt == {"varlik_ara": True, "varlik_gor": True, "varlik_indir": False}
        assert k.degistiren_arac("varlik_indir")
        # ağ takılıyken köprü kapanır: yarım kalan dosya ortada durmaz
        shutil.rmtree(yer / "Sandalye")
        akis.clear()
        indir(9)
        for _ in range(100):
            if any(yer.iterdir()):
                break
            await asyncio.sleep(0.03)
        os.close(yaz)
        yaz = None
        await asyncio.to_thread(is_.join, 3)
        assert not is_.is_alive() and not any(yer.iterdir())
    finally:
        akis.set()
        if yaz is not None:
            os.close(yaz)
        await asyncio.to_thread(is_.join, 10)
        k.sinirli_acici, sys.stdin, sys.stdout, signal.signal = asil
    print("✓ 3B model indirme")


async def guvenli_donus():
    """Kapıdaki program başka yere yönlendirirse köprü oraya gitmez."""
    gelen = []

    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def do_GET(self):
            gelen.append((self.server.server_port, self.path))
            self.send_response(302)
            self.send_header("Location", f"http://127.0.0.1:{hedef.server_port}/gizli")
            self.end_headers()
    hedef, kapi = (ThreadingHTTPServer(("127.0.0.1", 0), H) for _ in range(2))
    for h in (hedef, kapi):
        threading.Thread(target=h.serve_forever, daemon=True).start()
    t = Deneme()
    t.m.isler["x"] = {"ad": "x", "durum": "giris", "url": "https://a", "kapi": kapi.server_port, "yol": "/callback",
                      "tty": None, "donen": None}
    await t.m.donus("x", f"http://localhost:{kapi.server_port}/callback?code=1")
    for h in (hedef, kapi):
        h.shutdown()
        h.server_close()
    assert gelen == [(kapi.server_port, "/callback?code=1")], gelen
    print("✓ dönüş yönlendirmeyi izlemez")


async def korunan_kayit():
    """Liste okunamazsa ekli araç yok sanılıp silinmez; vazgeçip hemen yeniden ekleme karışmaz."""
    t = Deneme()
    await t.m.ekle({"ad": "notion", "url": "https://ornek.com/mcp"})
    await t.bekle("hazir")
    asil = k.codex_mcp_listesi

    async def bozuk():
        raise RuntimeError("geçici")
    k.codex_mcp_listesi = bozuk
    t.olaylar.clear()
    await t.m.ekle({"ad": "notion", "url": "https://ornek.com/mcp"})
    o = await t.bekle("hata", "hazir")
    assert o["durum"] == "hata" and "geçici" in o["hata"], o
    try:  # okunamayan listeyle silme yarım kalıp "silindi" demez
        await t.m.sil("notion")
        raise AssertionError("silme hatası gizlendi")
    except RuntimeError as e:
        assert "geçici" in str(e)
    k.codex_mcp_listesi = asil
    assert await t.durumlar("notion") == {"claude": "hazir", "codex": "hazir"}
    # Claude'un ayarı okunamıyorsa da aynı
    ayar = (G / ".claude.json").read_text()
    (G / ".claude.json").write_text(ayar[:-5])
    t.olaylar.clear()
    await t.m.ekle({"ad": "notion", "url": "https://ornek.com/mcp"})
    o = await t.bekle("hata", "hazir")
    assert o["durum"] == "hata" and ".claude.json" in o["hata"], o
    (G / ".claude.json").write_text(ayar)
    assert await t.durumlar("notion") == {"claude": "hazir", "codex": "hazir"}
    await t.m.sil("notion")
    t.olaylar.clear()
    # eklerken vazgeç, hemen yeniden ekle; aynı anda gelenlerden yalnız sonuncusu kalır
    for i in range(3):
        await t.m.ekle({"ad": "figma", "url": "https://girisli.ornek/mcp", "kimlik": i})
        await asyncio.sleep(0.15)
    await asyncio.gather(*(t.m.ekle({"ad": "figma", "url": "https://girisli.ornek/mcp", "kimlik": i}) for i in (3, 4, 5)))
    assert (await t.bekle("giris"))["kimlik"] == 5 and len(t.m._gorevler) == 1
    await t.bekle("giris")
    await t.m.kapat()  # köprü kapanıyor: girilmemiş araç ve bekleyen CLI kalmaz
    assert await t.durumlar("figma") is None
    print("✓ var olan kayıt korunur, art arda ekleme karışmaz, kapanınca geri alınır")


async def degisirken_vazgecme():
    """Kullanıcının kaydı ortak hesaba geçerken vazgeçilirse ya da yenisi eklenemezse kayıtsız kalmaz."""
    asil, kayit, yavas = k.mcp_islem, {"x": "eski"}, asyncio.Event()

    async def sahte(op, m):
        if op == "mcp_sil":
            kayit.pop(m["ad"])
            yavas.set()
            await asyncio.sleep(0.1)
        elif m["komut"] == "bozuk":
            raise RuntimeError("eklenemedi")
        else:
            kayit[m["ad"]] = m["komut"]
    k.mcp_islem = sahte
    try:
        g = asyncio.create_task(k.AracMagazasi._yerine_koy("opencode", "x", {"komut": "yeni"}, {"komut": "eski"}))
        await yavas.wait()
        g.cancel()
        await asyncio.wait({g})
        assert g.cancelled() and kayit == {"x": "yeni"}, kayit
        try:
            raise AssertionError(await k.AracMagazasi._yerine_koy("opencode", "x", {"komut": "bozuk"}, {"komut": "eski"}))
        except RuntimeError as e:
            assert "eklenemedi" in str(e) and kayit == {"x": "eski"}, kayit
    finally:
        k.mcp_islem = asil
    print("✓ kayıt değişirken vazgeçilirse kullanıcının kaydı kaybolmaz")


async def crashlytics():
    t = Deneme()
    arac = {"ad": "firebase", "komut": ["npx", "-y", "firebase-tools@latest", "mcp"]}
    await t.m.ekle(arac)
    o = await t.bekle("giris", "hata")
    assert o["ajan"] == "firebase" and o["toplam"] == 1, o
    await t.m.vazgec("firebase")
    assert await t.durumlar("firebase") is None, "girilmeden vazgeçilen araç kalmamalı"
    t.olaylar.clear()
    await t.m.ekle(arac)
    await t.m.donus("firebase", donus_adresi(await t.bekle("giris")))
    await t.bekle("hazir")
    assert await t.durumlar("firebase") == {"claude": "hazir", "codex": "hazir"}
    await t.m.sil("firebase")
    print("✓ Crashlytics: tek Firebase girişi iki ajana yeter")
    # Yalnız köprünün kendi ajanları varken de giriş açılır.
    (G / ".config" / "configstore" / "firebase-tools.json").unlink()
    onceki, k.AracMagazasi.ajanlar = k.AracMagazasi.ajanlar, staticmethod(lambda: ["gemini"])
    try:
        t = Deneme()
        await t.m.ekle(arac)
        o = await t.bekle("giris", "hata", "hazir")
        assert o["durum"] == "giris" and o["ajan"] == "firebase", o
        await t.m.donus("firebase", donus_adresi(o))
        await t.bekle("hazir")
        assert await t.durumlar("firebase") == {"gemini": "hazir"}
        await t.m.sil("firebase")
    finally:
        k.AracMagazasi.ajanlar = onceki
    print("✓ Crashlytics: yalnız Gemini varken de Firebase girişi açılır")


# ------------------------------------------------ gerçek CLI'lar, yerel OAuth sunucusu

def oauth_sunucusu() -> ThreadingHTTPServer:
    kodlar, jeton = {}, set()

    class H(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *a):
            pass

        def ver(self, d, kod=200, **b):
            v = json.dumps(d).encode() if d is not None else b""
            self.send_response(kod)
            for a, x in {"Content-Type": "application/json", "Content-Length": str(len(v)), **b}.items():
                self.send_header(a.replace("_", "-"), x)
            self.end_headers()
            self.wfile.write(v)

        def do_GET(self):
            u = urlsplit(self.path)
            if "oauth-protected-resource" in u.path:
                return self.ver({"resource": K + "/mcp", "authorization_servers": [K]})
            if "oauth-authorization-server" in u.path or "openid-configuration" in u.path:
                return self.ver({"issuer": K, "authorization_endpoint": K + "/yetki", "token_endpoint": K + "/jeton",
                                 "registration_endpoint": K + "/kayit", "response_types_supported": ["code"],
                                 "grant_types_supported": ["authorization_code"],
                                 "code_challenge_methods_supported": ["S256"],
                                 "token_endpoint_auth_methods_supported": ["none"]})
            if u.path == "/yetki":
                q = {a: b[0] for a, b in parse_qs(u.query).items()}
                kod = secrets.token_hex(8)
                kodlar[kod] = q["code_challenge"]
                return self.ver(None, 302, Location=q["redirect_uri"] + "?" + urlencode(
                    {"code": kod, "state": q.get("state", "")}))
            self.ver({}, 404)

        def do_POST(self):
            g = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
            if self.path == "/kayit":
                return self.ver({**json.loads(g), "client_id": "deneme"}, 201)
            if self.path == "/jeton":
                q = {a: b[0] for a, b in parse_qs(g).items()}
                oz = base64.urlsafe_b64encode(hashlib.sha256(q["code_verifier"].encode()).digest()).rstrip(b"=").decode()
                if kodlar.pop(q["code"], None) != oz:
                    return self.ver({"error": "invalid_grant"}, 400)
                jeton.add(j := secrets.token_hex(8))
                return self.ver({"access_token": j, "token_type": "Bearer", "expires_in": 3600})
            if (self.headers.get("Authorization") or "")[7:] not in jeton:
                return self.ver({}, 401, WWW_Authenticate=f'Bearer resource_metadata="{K}/.well-known/oauth-protected-resource"')
            d = json.loads(g)
            if "id" not in d:
                return self.ver(None, 202)
            self.ver({"jsonrpc": "2.0", "id": d["id"], "result": {
                "initialize": {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}},
                               "serverInfo": {"name": "deneme", "version": "1"}},
                "tools/list": {"tools": []}}.get(d["method"], {})})

    h = ThreadingHTTPServer(("127.0.0.1", 0), H)
    K = f"http://127.0.0.1:{h.server_port}"
    threading.Thread(target=h.serve_forever, daemon=True).start()
    return h


async def gercek():
    t, h = Deneme(), oauth_sunucusu()
    adres = f"http://127.0.0.1:{h.server_port}/mcp"
    try:
        await t.m.ekle({"ad": "deneme", "url": adres})
        for i in (1, 2):
            o = await t.bekle("giris", "hata", sira=i)
            assert o["durum"] == "giris", o
            try:  # tarayıcının yaptığı: girişi açar, yönlendirildiği adresi alır
                await asyncio.to_thread(urllib.request.build_opener(Yonlendirme).open, o["url"])
            except urllib.error.HTTPError as e:
                donus = e.headers["Location"]
            await t.m.donus("deneme", donus)
        await t.bekle("hazir")
        assert await t.durumlar("deneme") == {"claude": "hazir", "codex": "hazir"}
        await t.m.sil("deneme")
        assert await t.durumlar("deneme") is None
    finally:
        h.shutdown()
        h.server_close()
    print("✓ gerçek Claude ve Codex CLI: ekle, iki giriş, kaldır")


async def ana():
    if GERCEK:
        return await gercek()
    for x in (girissiz_ve_ozel, girisli, sirali_giris, hesabi_istege_bagli, butun_ajanlar, bos_ayar, belge_araci, belge_indirme, guvenli_donus, korunan_kayit, degisirken_vazgecme, yarida,
              crashlytics):
        await x()


try:
    asyncio.run(ana())
finally:
    shutil.rmtree(G, ignore_errors=True)
print("tamam")
