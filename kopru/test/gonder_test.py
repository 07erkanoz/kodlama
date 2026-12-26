#!/usr/bin/env python3
"""Mesaj gönderme, görev kuyruğu, hafıza notu, jeton hesabı ve arama. Sahte ajan; gerçek ajan ve ağ yok.
Kullanım: python kopru/test/gonder_test.py"""
from __future__ import annotations

import asyncio
import json
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-gonder-"))
(G / "ev/kayit").mkdir(parents=True)
(G / "kok/p").mkdir(parents=True)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402

GIDEN: list[str] = []


class Sahte(k.ClaudeOturum):
    hata: str | None = None
    bekle = 0.0
    tur_hatasi: str | None = None

    async def gonder(self, metin, ekler):
        await asyncio.sleep(self.bekle)
        if self.hata:
            raise RuntimeError(self.hata)
        GIDEN.append(metin)
        self.tur_basi()
        self.durum_ver("calisiyor")

    async def bitir(self, metin="tamam", hata=None):
        self.yay({"ev": "metin", "metin": metin})
        await self.tur_bitir()
        self.yay({"ev": "bitti", "hata": hata})
        self.durum_ver("bos")

    async def durdur(self):
        await self.bitir(hata="kesildi")


k.SURUCULER["claude"] = Sahte


def kopru():
    kp = k.Kopru("t")
    kp.olaylar = []
    kp.yayinla = kp.olaylar.append
    return kp


async def ac(kp):
    return kp.oturumlar[(await kp.istek(None, {"op": "oturum_ac", "ajan": "claude", "cwd": str(G / "kok/p")}))["oturum"]["id"]]


def kayit(o, ev):
    f = k.EV / "kayit" / f"{o.id}.jsonl"
    return [e for e in map(json.loads, f.read_text().splitlines()) if e["ev"] == ev] if f.exists() else []


async def mesaj():
    kp, ws = kopru(), object()
    o = await ac(kp)

    def yolla(metin, kimlik, **m):
        return kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": metin, "mesaj": kimlik, **m})
    # yanıtı yolda kaybolan mesaj: aynı anda ve sonradan tekrar gelir, bir kez işlenir
    o.bekle = .1
    await asyncio.gather(yolla("bir", "m1"), yolla("bir", "m1", yeniden=True))
    assert (await yolla("bir", "m1", yeniden=True))["tekrar"]
    assert len(GIDEN) == 1 and len(kayit(o, "kullanici")) == 1, GIDEN
    await o.bitir()
    # köprü yeniden başladı: kayıttan tanınır; farklı kimlik yeni mesajdır
    o._gonderimler.clear()
    assert (await yolla("bir", "m1", yeniden=True))["tekrar"] and len(GIDEN) == 1
    await yolla("bir", "m2")
    assert len(GIDEN) == 2
    await o.bitir()
    # sohbete yazıldı ama ajana ulaşmadan köprü kapandı: ikinci kez yazılmaz, ajana gider
    o.yay({"ev": "kullanici", "metin": "yarım", "ekler": [], "mesaj": "m3"})
    n = len(kayit(o, "kullanici"))
    await yolla("yarım", "m3", yeniden=True)
    assert len(GIDEN) == 3 and len(kayit(o, "kullanici")) == n
    await o.bitir()
    # ajan almadı: mesaj sohbetten kalkar, hafıza notu "görüldü" sayılmaz, aynı mesaj yeniden denenebilir
    o.hata, o.bekle = "ajan açılamadı", 0
    k.genel_hafiza_yolu().write_text(k.hafiza_ekle(k.genel_hafiza_bos(), "tercih", "Kısa yaz"))
    onceki = list(o.genel_gorulen)
    try:
        await yolla("dört", "m4")
        raise AssertionError("hata beklenirdi")
    except RuntimeError as e:
        assert "açılamadı" in str(e)
    assert kayit(o, "gonderilemedi")[-1]["mesaj"] == "m4" and o.genel_gorulen == onceki and o.durum == "bos"
    o.hata = None
    assert "tekrar" not in await yolla("dört", "m4", yeniden=True)
    assert GIDEN[-1].endswith("dört") and "Kısa yaz" in GIDEN[-1], GIDEN[-1]
    # tur kapanırken gelen mesaj turun bitmesini bekler
    asil = o._tur_sonu_tara
    o._tur_sonu_tara = lambda: (time.sleep(.3), asil())[1]
    b = asyncio.create_task(o.bitir())
    await asyncio.sleep(.05)
    await yolla("beş", "m5")
    assert b.done(), "yeni mesaj eski turun parçası sayıldı"
    o._tur_sonu_tara = asil
    await o.bitir()


async def hafiza():
    """On ikinci madde de iletilir: sığmayanlar görüldü sayılmaz, sonraki mesajla gider."""
    kp = kopru()
    o = await ac(kp)
    f = kp.hafiza_yolu(o)
    f.parent.mkdir(parents=True, exist_ok=True)
    kp._proje_notu(o)
    f.write_text("## Kararlar\n" + "\n".join(f"- madde {i:02}" for i in range(12)) + "\n")
    notlar = [kp._proje_notu(o) for _ in range(3)]
    f.unlink()
    gorulen = [sum(f"madde {i:02}" in n for n in notlar) for i in range(12)]
    assert gorulen == [1] * 12, (gorulen, notlar)


async def kuyruk():
    async def dongu(**bitis):
        kp = kopru()
        kp.kuyruk_kaydet({"gorevler": []})
        await kp.kuyruk_islem("kuyruk_ekle", {"ajan": "claude", "metin": "iş", "cwd": str(G / "kok/p")})
        await kp._kuyruk_adim()
        g = kp.kuyruk()["gorevler"][0]
        assert g["durum"] == "calisiyor" and "baslatiliyor" not in g, g
        o = kp.oturumlar[g["oturum"]]
        if bitis.get("durdur"):
            await kp.istek(object(), {"op": "durdur", "oturum": o.id})
        elif bitis.get("sessiz"):
            o.durum, o.son_tur = "bos", None
            d = kp.kuyruk()
            d["gorevler"][0]["baslama"] -= 10  # sonucu bilinmeyen için kısa bir süre tanınır
            kp.kuyruk_kaydet(d)
        else:
            await o.bitir(**bitis)
        await kp._kuyruk_adim()
        g = kp.kuyruk()["gorevler"][0]
        return g["durum"], g["sonuc"]
    assert await dongu(metin="yaptım") == ("bitti", "yaptım")
    assert await dongu(hata="kota doldu") == ("hata", "kota doldu")
    assert await dongu(durdur=True) == ("hata", "durduruldu")
    assert (await dongu(sessiz=True))[0] == "hata"
    # köprü başlatırken kapandı: mesaj gitmediyse sıraya döner, gittiyse ikinci kez başlatılmaz
    for gitti, beklenen in ((False, "bekliyor"), (True, "hata")):
        kp = kopru()
        o = await ac(kp)
        if gitti:
            o.yay({"ev": "kullanici", "metin": "iş", "ekler": []})
        kp.kuyruk_kaydet({"gorevler": [{"id": "g", "ajan": "claude", "metin": "iş", "durum": "calisiyor",
                                        "baslatiliyor": True, "oturum": o.id}]})
        await kp._kuyruk_uzlastir()
        assert kp.kuyruk()["gorevler"][0]["durum"] == beklenen
    # disk doluyken döngü ölmez, düzelince çalışır
    kp = kopru()
    kp.kuyruk_kaydet({"gorevler": []})
    asil, sayi, uyku = k.os.replace, [0], asyncio.sleep

    def dolu(*a, **kw):
        sayi[0] += 1
        if sayi[0] < 3:
            raise OSError(28, "dolu")
        return asil(*a, **kw)
    k.os.replace = dolu
    k.asyncio.sleep = lambda s: uyku(0.01 if s >= 1 else s)
    try:
        g = asyncio.create_task(kp.kuyruk_dongusu())
        await uyku(.3)
        assert not g.done() and sayi[0] == 3, sayi
        assert sum(e["ev"] == "uyari" for e in kp.olaylar) == 1, "kullanıcı bir kez uyarılır"
        g.cancel()
    finally:
        k.os.replace, k.asyncio.sleep = asil, uyku


def jeton():
    a = k.acp_jetonlari
    # Antigravity: önbellek ayrı; OpenCode: içinde
    assert a({"inputTokens": 100, "cachedReadTokens": 900, "outputTokens": 10, "totalTokens": 1010}, "agy")["giris"] == 100
    assert a({"inputTokens": 1000, "cachedReadTokens": 900, "outputTokens": 10, "totalTokens": 1010}, "opencode")["giris"] == 100
    assert a({"inputTokens": 100, "cachedReadTokens": 900, "outputTokens": 10}, "agy")["giris"] == 100
    assert "giris" not in {x: v for x, v in a({"inputTokens": 1000, "cachedReadTokens": 900, "outputTokens": 10}, "opencode").items() if v is not None}
    d = k.jetonlari_duzelt
    assert d({"giris": -800, "onbellek_okuma": 900, "cikis": 10}, 1010)["giris"] == 100
    assert d({"giris": 100, "onbellek_okuma": 900, "cikis": 10}, 1010)["giris"] == 100
    assert "giris" not in d({"giris": -800, "onbellek_okuma": 900, "cikis": 10}, 5)


async def arama():
    """52 MB kayıtta arama köprüyü bekletmez; yazdıkça gelen yeni arama eskisini bırakır."""
    kp, ws = kopru(), object()
    dolgu = json.dumps({"ev": "arac_sonuc", "metin": "x" * 4000}, ensure_ascii=False) + "\n"
    for i in range(4):
        o = await ac(kp)
        with open(k.EV / "kayit" / f"{o.id}.jsonl", "w") as f:
            f.write(json.dumps({"ev": "metin", "metin": f"İğne {i}", "zaman": 1}, ensure_ascii=False) + "\n")
            f.write(dolgu * 3200)
            f.write(json.dumps({"ev": "bitti", "jeton": 5}) + "\n")
    en_uzun, dur = 0.0, False

    async def nabiz():
        nonlocal en_uzun
        while not dur:
            t = time.perf_counter()
            await asyncio.sleep(.005)
            en_uzun = max(en_uzun, time.perf_counter() - t - .005)
    n = asyncio.create_task(nabiz())
    t = time.perf_counter()
    ilk = asyncio.create_task(kp.istek(ws, {"op": "ara", "sorgu": "iğ"}))
    await asyncio.sleep(.01)
    r = await kp.istek(ws, {"op": "ara", "sorgu": "iğne"})
    await kp.istek(ws, {"op": "kullanim"})
    sure = time.perf_counter() - t
    dur = True
    await n
    assert len(r["sonuclar"]) == 4 and (await ilk)["sonuclar"] == [] and not kp._arama_no, r
    print(f"  arama + kullanım {sure * 1000:.0f} ms, köprü en çok {en_uzun * 1000:.0f} ms bekledi")
    assert en_uzun < .25


try:
    jeton()
    for f in (mesaj, hafiza, kuyruk, arama):
        asyncio.run(f())
        print("  ✓", f.__name__)
    print("✓ gönderme testi geçti")
finally:
    shutil.rmtree(G, ignore_errors=True)
