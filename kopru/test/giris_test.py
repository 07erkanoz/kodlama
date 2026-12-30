"""Ajan girişi: ikinci kez başlatılan giriş, durdurulan ilkinin sonucuyla karışmaz; kod kabul edilmezse nedeni söylenir.
Sahte `claude` komutuyla; hiçbir hesaba bağlanmaz."""
import asyncio
import importlib.util
import os
import shutil
import sys
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-giris-"))
for ad in ("ev", "kok", "home", "bin"):
    (G / ad).mkdir()
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G / "home"), ATOLYE_KIMLIK_YOK="1",
                  CLAUDE_CONFIG_DIR=str(G / "home/.claude"), PATH=f"{G / 'bin'}:{os.environ['PATH']}")
(G / "bin/claude").write_text(f"""#!{sys.executable}
import os, signal, sys, time
def dur(*_):
    time.sleep(.4)  # gerçek CLI gibi hemen kapanmaz
    sys.exit(143)
signal.signal(signal.SIGTERM, dur)
print("Opening browser to sign in…\\n\\nIf the browser didn't open, visit:\\nhttps://ornek.test/oauth?n=" + str(os.getpid()), flush=True)
print("Paste code here if prompted > ", end="", flush=True)
kod = sys.stdin.readline().strip()
if kod != "dogru#kod":
    print("Couldn't log in: That code wasn't accepted. It may be incomplete, expired, already used.", flush=True)
    sys.exit(1)
os.makedirs(os.environ["CLAUDE_CONFIG_DIR"], exist_ok=True)
open(os.environ["CLAUDE_CONFIG_DIR"] + "/.credentials.json", "w").write('{{"claudeAiOauth": {{"accessToken": "x", "refreshToken": "y"}}}}')
""")
(G / "bin/claude").chmod(0o755)
yol = Path(__file__).resolve().parents[1] / "atolye_kopru.py"
spec = importlib.util.spec_from_file_location("atolye_kopru", yol)
k = importlib.util.module_from_spec(spec)
sys.modules["atolye_kopru"] = k
spec.loader.exec_module(k)


async def bekle(kosul, sn=8):
    for _ in range(int(sn / .05)):
        if kosul():
            return
        await asyncio.sleep(.05)
    raise AssertionError("süre doldu")


async def main():
    kp = k.Kopru("t")
    olay = []
    kp.yayinla = lambda e, *a, **kw: olay.append(e) if e.get("ev") == "giris" else None
    tur = lambda: [e["tur"] for e in olay]  # noqa: E731

    await kp.giris_baslat("claude")
    await bekle(lambda: "kod_iste" in tur())
    ilk = kp.giris_durum()["url"]
    olay.clear()
    # "Giriş yap"a yeniden basıldı: ilkinin "iptal edildi"si yeni girişin sonucu sanılmaz
    await kp.giris_baslat("claude")
    await bekle(lambda: "kod_iste" in tur())
    await asyncio.sleep(.8)
    assert tur() == ["basladi", "url", "kod_iste"], tur()
    d = kp.giris_durum()
    assert d["calisiyor"] and d["url"] != ilk and d["kod_iste"]
    await kp.giris_kod_gonder("eski#kod")
    await bekle(lambda: "bitti" in tur())
    assert not olay[-1]["basarili"] and "Kod kabul edilmedi" in olay[-1]["hata"], olay[-1]
    assert not kp.giris_durum()["calisiyor"] and kp.giris_durum()["hata"] == olay[-1]["hata"]
    olay.clear()
    await kp.giris_baslat("claude")
    await bekle(lambda: "kod_iste" in tur())
    await kp.giris_kod_gonder("  dogru#kod \n")
    await bekle(lambda: "bitti" in tur())
    assert olay[-1]["basarili"], olay[-1]
    # iki cihaz: kod ve iptal yalnız kendi denemesine gider
    await kp.giris_baslat("claude", None, "telefon")
    await bekle(lambda: kp.giris_durum()["kod_iste"])
    eski = kp._giris
    olay.clear()
    await kp.giris_baslat("claude", None, "tablet")
    await bekle(lambda: "kod_iste" in tur())
    assert all(e["kimlik"] == "tablet" for e in olay if e["tur"] != "basladi"), olay
    assert kp.giris_durum()["kimlik"] == "tablet"
    try:
        await kp.giris_kod_gonder("dogru#kod", "telefon")
        raise SystemExit("eski kod yeni girişe gitti")
    except ValueError:
        pass
    await kp.istek(None, {"op": "giris_iptal", "kimlik": "telefon"})
    await kp.istek(None, {"op": "giris_iptal"})  # eski uygulama: kimliği yok
    eski["bitti"] = False
    kp._giris_zaman_asimi(eski)  # eskinin süresi dolunca yenisi durmaz
    await asyncio.sleep(.6)
    assert kp.giris_durum()["calisiyor"]
    await kp.giris_kod_gonder("dogru#kod", "tablet")
    await bekle(lambda: "bitti" in tur())
    assert olay[-1]["basarili"], olay[-1]
    # başlarken vazgeçildi: ortada süreç kalmaz
    await asyncio.gather(kp.istek(None, {"op": "giris_baslat", "ajan": "claude", "kimlik": "x"}),
                         kp.istek(None, {"op": "giris_iptal", "kimlik": "x"}))
    await bekle(lambda: not kp.giris_durum()["calisiyor"])
    # kullanıcı vazgeçti: sonuç yine bildirilir
    olay.clear()
    await kp.giris_baslat("claude")
    await bekle(lambda: "kod_iste" in tur())
    kp.giris_iptal()
    await bekle(lambda: "bitti" in tur())
    assert not olay[-1]["basarili"]
    print("giriş: tamam")


try:
    asyncio.run(main())
finally:
    shutil.rmtree(G, ignore_errors=True)
