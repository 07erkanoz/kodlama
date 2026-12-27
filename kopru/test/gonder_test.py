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
    # köprü yeniden başladı: defterden tanınır; farklı kimlik yeni mesajdır
    kp.defter._hepsi.clear()
    assert (await yolla("bir", "m1"))["tekrar"] and len(GIDEN) == 1
    await yolla("bir", "m2")
    assert len(GIDEN) == 2
    await o.bitir()
    # sohbete yazıldı ama ajana ulaşmadan köprü kapandı: ikinci kez yazılmaz, ajana gider
    kp.defter.yaz(o.id, "m3", "bekliyor")
    o.yay({"ev": "kullanici", "metin": "yarım", "ekler": [], "mesaj": "m3"})
    kp.defter._hepsi.clear()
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


async def kesinti():
    """Köprü üç ayrı anda kapanır; aynı kimlik hep tek iş üretir. Araya giren olay teslim kanıtı sayılmaz."""
    async def dene(ad, an, uyari=0, defter=True):
        kp, ws = kopru(), object()
        o = await ac(kp)
        n = len(GIDEN)
        if an != "bekliyor":
            await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": ad, "mesaj": ad})
        else:
            o.yay({"ev": "kullanici", "metin": ad, "ekler": [], "mesaj": ad})
        if defter:
            kp.defter.yaz(o.id, ad, an)
        else:
            kp.defter.sil(o.id)
            o.durum_ver("bos")
        for i in range(uyari):
            o.yay({"ev": "uyari", "metin": f"uyarı {i}"})
        # yeni köprü: bellekte hiçbir şey yok
        k2 = kopru()
        k2.oturumlar[o.id] = o2 = Sahte(k2, o.veri())
        r = [await k2.istek(ws, {"op": "gonder", "oturum": o.id, "metin": ad, "mesaj": ad, "yeniden": True})
             for _ in range(2)]
        return len(GIDEN) - n, r, len(kayit(o2, "kullanici")), len(kayit(o2, "uyari")) - uyari
    # ajana verilmeden: bir kez verilir, bir kez yazılır (araya 5.002 olay girse de)
    for uyari in (0, 1, 5002):
        is_, r, yazilan, not_ = await dene(f"önce{uyari}", "bekliyor", uyari)
        assert (is_, yazilan, not_) == (1, 1, 0) and "tekrar" not in r[0] and r[1]["tekrar"], (uyari, is_, r, yazilan)
    # ajan aldı, daha hiç çıktı yok
    is_, r, yazilan, not_ = await dene("aldı", "iletildi")
    assert (is_, yazilan, not_) == (1, 1, 0) and r[0] == {"tekrar": True}, (is_, r)
    # tam verilirken: bilinmez, yinelenmez, kullanıcıya bir kez söylenir
    is_, r, yazilan, not_ = await dene("arada", "gidiyor", 1)
    assert (is_, yazilan, not_) == (1, 1, 1) and r[0]["belirsiz"], (is_, r, not_)
    # defteri olmayan eski köprünün mesajı: uyarı "gitti" demek değildir
    is_, r, yazilan, not_ = await dene("eski", "iletildi", 1, defter=False)
    assert (is_, yazilan, not_) == (1, 1, 1) and r[0]["belirsiz"], (is_, r, not_)
    # köprü tam verirken kapatıldı: "gönderilemedi" denmez
    kp = kopru()
    o = await ac(kp)
    o.bekle = 5
    g = asyncio.ensure_future(kp.istek(object(), {"op": "gonder", "oturum": o.id, "metin": "x", "mesaj": "kes"}))
    while not (kp.defter.bak(o.id, "kes") or {}).get("hal") == "gidiyor":
        await asyncio.sleep(.01)
    o._gonderimler["kes"].cancel()
    await asyncio.wait({g})
    assert kp.defter.bak(o.id, "kes")["hal"] == "gidiyor" and not kayit(o, "gonderilemedi")
    # yarım kalmış satır defteri bozmaz; uzun defter kısalır, sonu kalır
    f = kp.defter.yol(o.id)
    f.write_bytes(f.read_bytes() + b'\n{"mesaj": "yar')
    kp.defter._hepsi.clear()
    kp.defter.yaz(o.id, "yeni", "iletildi")
    kp.defter._hepsi.clear()
    assert [kp.defter.bak(o.id, x)["hal"] for x in ("kes", "yeni")] == ["gidiyor", "iletildi"]
    f.write_text("".join(json.dumps({"mesaj": f"m{i}", "hal": "bitti"}) + "\n" for i in range(2100)))
    kp.defter._hepsi.clear()
    assert kp.defter.bak(o.id, "m2099") and not kp.defter.bak(o.id, "m1") and len(f.read_text().splitlines()) == 500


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
    # köprü kapandı: görevin kendi mesajına bakılır, arada kaç olay olduğu fark etmez
    for hal, basliyordu, beklenen in ((None, True, "bekliyor"), ("bekliyor", True, "bekliyor"), ("olmadi", True, "bekliyor"),
                                      ("gidiyor", True, "hata"), ("iletildi", True, "hata"), ("iletildi", False, "hata"),
                                      ("bitti", True, "bitti"), ("bitti", False, "bitti")):
        for ara in (0, 201, 5002) if hal in ("bekliyor", "iletildi") else (0,):
            kp = kopru()
            o = await ac(kp)
            o.yay({"ev": "kullanici", "metin": "önceki iş", "ekler": []})  # başka bir mesaj yanıltmasın
            if hal:
                kp.defter.yaz(o.id, "d1", hal)
            for i in range(ara):
                o.yay({"ev": "arac", "aid": str(i), "ad": "Bash", "ozet": "x"})
            o.son_cevap = "sonuç"
            kp.kuyruk_kaydet({"gorevler": [{"id": "g", "ajan": "claude", "metin": "iş", "durum": "calisiyor", "deneme": "d1",
                                            **({"baslatiliyor": True} if basliyordu else {}), "oturum": o.id}]})
            await kp._kuyruk_uzlastir()
            g = kp.kuyruk()["gorevler"][0]
            assert g["durum"] == beklenen and (hal != "bitti" or g["sonuc"] == "sonuç"), (hal, basliyordu, ara, g)
    # 0.69'un kimliksiz görevi: mesaj 201 olayın gerisinde de olsa bulunur
    kp = kopru()
    o = await ac(kp)
    o.yay({"ev": "kullanici", "metin": "iş", "ekler": []})
    for i in range(201):
        o.yay({"ev": "arac", "aid": str(i), "ad": "Bash", "ozet": "x"})
    kp.kuyruk_kaydet({"gorevler": [{"id": "g", "ajan": "claude", "metin": "iş", "durum": "calisiyor",
                                    "baslatiliyor": True, "oturum": o.id}]})
    await kp._kuyruk_uzlastir()
    assert kp.kuyruk()["gorevler"][0]["durum"] == "hata"
    # sırasına dönen görev aynı kimlikle, aynı sohbette bir kez çalışır; biten görevin sonucu deftere yazılır
    kp = kopru()
    o = await ac(kp)
    kp.kuyruk_kaydet({"gorevler": [{"id": "g", "ajan": "claude", "metin": "tek iş", "durum": "calisiyor", "deneme": "d2",
                                    "mod": "otomatik", "baslatiliyor": True, "oturum": o.id}]})
    kp.defter.yaz(o.id, "d2", "bekliyor")
    o.yay({"ev": "kullanici", "metin": "tek iş", "ekler": [], "mesaj": "d2"})
    await kp._kuyruk_uzlastir()
    n = len(GIDEN)
    await kp._kuyruk_adim()
    assert len(GIDEN) == n + 1 and len(kayit(o, "kullanici")) == 1, kayit(o, "kullanici")
    await o.bitir(hata="kota doldu")
    assert kp.defter.bak(o.id, "d2")["hal"] == "bitti" and kp.defter.bak(o.id, "d2")["hata"] == "kota doldu"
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


async def ulasmayan():
    """Ajanın almadığı mesaj aramada, sohbetler arası okumada ve raporda yok; yeniden gidince bir kez var."""
    kp, ws = kopru(), object()
    o, diger = await ac(kp), await ac(kp)

    def gorunen():
        return (len(kp.ara("zürafa")), sum(e["ev"] == "kullanici" for e in kp._iletiler(o.id)),
                sum(len(x["alintilar"]) for x in kp.sohbet_ara(diger.id, "zürafa")), "zürafa" in kp.sohbet_oku(o, "zürafa"))
    o.hata = "ajan açılamadı"
    for _ in range(2):
        try:
            await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "Zürafa çiz", "mesaj": "z1"})
            raise AssertionError("hata beklenirdi")
        except RuntimeError:
            pass
        assert gorunen()[:3] == (0, 0, 0), gorunen()
    o.hata = None
    await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "Zürafa çiz", "mesaj": "z1", "yeniden": True})
    assert gorunen()[:3] == (1, 1, 1), gorunen()
    assert "Zürafa çiz" in kp.sohbet_oku(o, "zürafa")
    await o.bitir("ZÜRAFA hazır")
    assert [(x["ev"], x["parca"][x["konum"]:x["konum"] + 6]) for x in kp.ara("zürafa")] == [
        ("metin", "ZÜRAFA"), ("kullanici", "Zürafa")]
    # köprü yeniden açılır, dizin yarım kalmış, kayıt değişmiş ya da dizin silinmiş: sonuç aynı
    f = kp.dizin.yol(o.id)
    for boz in (lambda: None, lambda: f.write_bytes(f.read_bytes()[:-9]), lambda: f.write_bytes(b"bozuk"), f.unlink,
                lambda: f.write_bytes(f.read_bytes().replace("hazır".encode(), b"baska"))):
        kp.dizin = k.AramaDizini()
        boz()
        assert len(kp.ara("zürafa")) == 2 and len(kp.ara("hazır")) == 1, boz
    f.unlink()
    assert len(kp.ara("zürafa")) == 2
    # yer ve tür alanları metin sanılmaz
    assert kp.ara("k\tz1") == [] and all("k" in x["parca"].lower() for x in kp.ara("k ")), kp.ara("k ")
    # dizin yazılamıyor (disk dolu): arama yine çalışır
    kp.dizin = k.AramaDizini()
    kp.dizin._kaldigi_yer = lambda *a: (_ for _ in ()).throw(OSError(28, "dolu"))
    assert len(kp.ara("zürafa")) == 2
    await kp.istek(ws, {"op": "oturum_sil", "oturum": o.id})
    assert not f.exists() and not kp.defter.yol(o.id).exists() and kp.ara("zürafa") == []


async def metin_aramasi():
    """Rapordaki örnek: 48 sohbet × 900 satır Türkçe metin (~52 MB), eşleşme yok."""
    for o in list((k.EV / "kayit").glob("*.jsonl")):
        o.unlink()
    kp, ws = kopru(), object()
    kp.oturumlar.clear()
    cumle = "Köprü İstanbul'daki ışıkları açıp günlük raporu hazırladı, sonra değişiklikleri gözden geçirdi. "
    satir = "".join(json.dumps({"oturum": "x", "zaman": 1.5, "ev": "metin", "anahtar": f"{i:032}",
                                "metin": f"{i} " + cumle * 10}, ensure_ascii=False) + "\n" for i in range(900))
    for _ in range(48):
        o = await ac(kp)
        (k.EV / "kayit" / f"{o.id}.jsonl").write_text(satir)

    async def olc(is_):
        en_uzun, dur = 0.0, False

        async def nabiz():
            nonlocal en_uzun
            while not dur:
                t = time.perf_counter()
                await asyncio.sleep(.01)
                en_uzun = max(en_uzun, time.perf_counter() - t)
        n = asyncio.create_task(nabiz())
        await asyncio.sleep(.03)
        t = time.perf_counter()
        r = await is_()
        sure = time.perf_counter() - t
        dur = True
        await n
        return r["sonuclar"], sure * 1000, en_uzun * 1000
    ara = lambda q: lambda: kp.istek(ws, {"op": "ara", "sorgu": q})
    _, ilk, ilk_ara = await olc(ara("olmayankelime"))
    sicak = [await olc(ara("olmayankelime")) for _ in range(5)]
    sure, nabiz = sorted(x[1] for x in sicak)[2], max(x[2] for x in sicak)
    r, bulunan, _ = await olc(ara("ışıkları"))
    kp.dizin = k.AramaDizini()
    _, acilis, _ = await olc(ara("olmayankelime"))
    print(f"  52 MB metin: ilk arama {ilk:.0f} ms (köprü en çok {ilk_ara:.0f} ms), sonrakiler {sure:.0f} ms ({nabiz:.0f} ms), "
          f"eşleşen {bulunan:.0f} ms, köprü yeniden açılınca {acilis:.0f} ms")
    assert len(r) == 60 and not sicak[0][0], len(r)
    assert sure < 400, sure  # hedef 200 ms; yüklü makinede pay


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
    for f in (mesaj, kesinti, hafiza, kuyruk, ulasmayan, arama, metin_aramasi):
        asyncio.run(f())
        print("  ✓", f.__name__)
    print("✓ gönderme testi geçti")
finally:
    shutil.rmtree(G, ignore_errors=True)
