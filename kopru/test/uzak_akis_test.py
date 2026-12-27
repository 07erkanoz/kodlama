#!/usr/bin/env python3
"""Uzak masaüstünün hattı: LifeOS dışındaki bilgisayarların kesintisiz görüntüsü, girdi sırası,
kopunca bırakılan düğmeler ve yavaş istemcide biriken olaylar. Sahte ekran; masaüstüne dokunulmaz.
Kullanım: python kopru/test/uzak_akis_test.py"""
from __future__ import annotations

import asyncio
import base64
import json
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-uakis-"))
(G / "ev/kayit").mkdir(parents=True)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402

VERI = base64.b64encode(os.urandom(12_000)).decode()


class Ekran:
    """Her istekte değişen (hareketli) ya da duran ekran."""

    def __init__(self):
        self.girdi, self.no, self.duruyor, self.istek = [], 0, False, 0

    async def iste(self, m):
        if m["op"] == "canli_girdi":
            self.girdi += m["olaylar"]
            return {}
        self.istek += 1
        await asyncio.sleep(.01)
        if self.duruyor and m.get("son"):
            return {"im": m["son"], "ayni": True}
        self.no += 1
        return {"im": f"y{self.no}", "genislik": m["en"], "yukseklik": 90, "tam": not m.get("son"),
                "parcalar": [[0, 0, VERI]]}

    async def kapat(self):
        pass


def kopru():
    kp = k.Kopru("t")
    k.EKRAN = Ekran()
    k.lifeos_ekrani = lambda: None
    k.ekran_destegi = lambda: "portal"
    k.ekran_ayari = lambda: {"acik": True}
    return kp


async def goruntu():
    kp, gidis = kopru(), .05  # tek yön
    iste = lambda op, **m: kp.canli_masaustu("canli_masaustu_" + op, m)

    async def uzak(op, **m):
        await asyncio.sleep(gidis)
        y = await iste(op, **m)
        await asyncio.sleep(gidis)
        return y
    son, n, bas = None, 0, time.monotonic()
    while time.monotonic() - bas < 2:
        son = (await uzak("kare", parca=True, son=son, bekle=1000))["im"]
        n += 1
    tek = n / 2
    gelen, dur = [], time.monotonic() + 2

    async def bilet(yolda):
        while time.monotonic() < dur:
            y = await uzak("akis_al", id="a", al=max(gelen, default=0), en=1280)
            if y.get("s"):
                gelen.append(y["s"])
    biletler = [asyncio.create_task(bilet(i)) for i in range(12)]  # başlatmanın yanıtını beklemezler
    assert (await uzak("akis_baslat", id="a", en=1280, kalite="oto", hiz=4_000_000)) == {"tamam": True}
    await asyncio.sleep(2)
    akis_hizi = len(gelen) / 2
    print(f"  100 ms gidiş dönüş: tek istek {tek:.0f} kare/sn, akış {akis_hizi:.0f} kare/sn")
    assert akis_hizi > tek * 2 and sorted(gelen) == list(range(1, len(gelen) + 1)), (tek, akis_hizi)
    # duran ekran: işlemci boşuna harcanmaz, bir şeye basılınca hemen bakılır; durunca bekleyen kalmaz
    k.EKRAN.duruyor = True
    await asyncio.sleep(.3)
    for b in biletler:  # giden istemcinin istekleri yer tutmaz
        b.cancel()
    b = asyncio.create_task(iste("akis_al", id="a", al=max(gelen)))
    await asyncio.sleep(3)
    once = k.EKRAN.istek
    await asyncio.sleep(1)
    assert k.EKRAN.istek - once < 16, k.EKRAN.istek - once
    k.EKRAN.duruyor, t0 = False, time.monotonic()
    await iste("girdi", olaylar=[["tus", "a"]])
    y = await asyncio.wait_for(b, 1)
    assert time.monotonic() - t0 < .1 and y["tur"] == "parca"
    k.EKRAN.duruyor = True
    b = asyncio.create_task(iste("akis_al", id="a", al=y["s"], bas=True))
    y = await asyncio.wait_for(b, 1)
    assert y["tam"] is True, "istenirse bütün ekran yeniden"
    b = asyncio.create_task(iste("akis_al", id="a", al=y["s"]))
    await asyncio.sleep(.1)
    await iste("akis_dur", id="a")
    assert (await asyncio.wait_for(b, 1))["tur"] == "bitti" and not kp._genel_akislar


def hat():
    # 100 KB/sn, 100 ms: yola çıkan veri hattın taşıdığını aşmaz, görüntü bayatlamaz
    an = [0.0]
    h = k.HatOlcusu(400_000, lambda: an[0])
    bosalma, yolda, yas = 0.0, [], []
    for i in range(1, 1200):
        an[0] += .033
        while yolda and yolda[0][1] + .05 <= an[0]:
            no, varis, cikis = yolda.pop(0)
            h.alindi(no)
            yas.append(varis - cikis)
        if h.yer_var():
            bosalma = max(bosalma, an[0]) + 9000 / 100_000
            yolda.append((i, bosalma + .05, an[0]))
            h.gitti(i, 9000)
    assert max(yas[len(yas) // 2:]) < .5 and 50_000 < h.hiz < 200_000, (max(yas[len(yas) // 2:]), h.hiz)


async def girdi():
    kp, ws = kopru(), object()
    E = k.EKRAN
    g = lambda *o, hat=ws, **m: kp.canli_masaustu("canli_masaustu_girdi", {"olaylar": [list(x) for x in o], **m}, hat)
    assert (await g(("bas", "sol"), akis="a", sira=1)) == {"sira": 1}
    assert (await g(("bas", "sol"), akis="a", sira=1)) == {"sira": 1}  # yinelenen paket ikinci kez basmaz
    await g(("tasi", .1, .1), akis="a", sira=2)
    assert E.girdi == [["bas", "sol"], ["tasi", .1, .1]]
    await kp._canli_birak(ws)  # telefon koptu
    assert E.girdi[-1] == ["birak", "sol"]
    # yeni hat: yanıtı gelmeyen 2 yeniden gelir, işlenmez; 3 işlenir
    yeni, n = object(), len(E.girdi)
    await g(("tasi", .1, .1), akis="a", sira=2, hat=yeni)
    await g(("yaz", "x"), akis="a", sira=3, hat=yeni)
    assert E.girdi[n:] == [["yaz", "x"]]
    # eski hattın geç anlaşılan kopuşu, yeni hatta basılı düğmeyi bırakmaz
    await g(("bas", "sol"), akis="a", sira=4, hat=yeni)
    await kp._canli_birak(ws)
    assert E.girdi[-1] == ["bas", "sol"]
    # ses çıkmazsa bırakılır, "tut" dedikçe durur
    kp.GIRDI_SESSIZ = .3
    await g(("birak", "sol"), ("bas", "sag"), akis="b", sira=1)
    for i in range(3):
        await asyncio.sleep(.2)
        await g(("tut",), akis="b", sira=2 + i)
    assert E.girdi[-1] == ["tut"]
    await asyncio.sleep(.5)
    assert E.girdi[-1] == ["birak", "sag"]
    await g(("bas", "sag"))  # eski uygulama numara vermez: hepsi işlenir, kopunca yine bırakılır
    await g(("tasi", .2, .2))
    await kp._canli_birak(ws)
    assert E.girdi[-1] == ["birak", "sag"]
    # uygulanamayan paket: ikinci gelişinde başarı denmez, yeniden de denenmez; ilkinin hatası döner
    async def red(*o, **m):
        try:
            return await g(*o, **m)
        except (RuntimeError, ValueError) as e:
            return str(e)
    asil, denenen = kp._canli_is, []

    async def bozuk(ad, m, ws):
        denenen.append(m)
        raise RuntimeError("ekran yok")
    kp._canli_is = bozuk
    assert [await red(("bas", "sol"), akis="d", sira=1) for _ in range(2)] == ["ekran yok"] * 2 and len(denenen) == 1
    # basılmış olabilir: bırakılacaklarda durur; bırakılamayan da bırakılmış sayılmaz
    assert kp._canli_girdi["d"]["basili"] == {"sol"}
    kp._canli_is = asil
    await g(("bas", "sag"), akis="d", sira=2)
    kp._canli_is = bozuk
    assert await red(("birak", "sag"), akis="d", sira=3) == "ekran yok" and kp._canli_girdi["d"]["basili"] == {"sol", "sag"}
    kp._canli_is = asil
    assert (await g(("bas", "sag"), akis="d", sira=2)) == {"sira": 2}  # yanıtı kaybolan başarı
    n = len(E.girdi)
    await kp._canli_birak(ws)
    assert E.girdi[n:] == [["birak", "sag"], ["birak", "sol"]], E.girdi[n:]
    await g(("birak", "sag"), akis="d", sira=4)  # gecikmiş bırakma zararsız
    assert not kp._canli_girdi["d"]["basili"]
    # iş sürerken kesildi: işlenip işlenmediği bilinmez, yinelenmez; uygulama gittiyse düğme bırakılır
    basladi = asyncio.Event()

    async def takili(ad, m, ws):
        basladi.set()
        await asyncio.sleep(30)
    kp._canli_is = takili
    t = asyncio.ensure_future(g(("bas", "sol"), akis="d", sira=5))
    await basladi.wait()
    await kp._canli_birak(ws)
    kp._canli_is = asil
    t.cancel()
    await asyncio.wait({t})
    assert "bilinmiyor" in await red(("bas", "sol"), akis="d", sira=5, hat=yeni)
    await asyncio.sleep(.05)
    assert E.girdi[-1] == ["birak", "sol"], E.girdi[-3:]
    # yeri çoktan unutulmuş çok eski paket de başarı sayılmaz
    await g(("tut",), akis="d", sira=900, hat=yeni)
    assert "bilinmiyor" in await red(("bas", "sol"), akis="d", sira=6, hat=yeni)
    # art arda paketler sırayla
    E.girdi.clear()
    await asyncio.gather(*[g(("yaz", str(i)), akis="c", sira=i) for i in range(1, 40)])
    assert [x[1] for x in E.girdi] == [str(i) for i in range(1, 40)]


class Hat:
    def __init__(self, bekle=0.0):
        self.gelen, self.bekle, self.acik, self.kapandi = [], bekle, asyncio.Event(), None
        self.acik.set()

    async def send(self, v):
        await self.acik.wait()
        self.gelen.append(json.loads(v))

    async def close(self, kod=1000, neden=""):
        self.kapandi = kod


async def olaylar():
    kp, hizli, yavas = kopru(), Hat(), Hat()
    kp.istemciler |= {hizli, yavas}
    yavas.acik.clear()
    gorev = len(asyncio.all_tasks())
    for i in range(400):
        kp.yayinla({"ev": "parca", "oturum": "x", "metin": "y" * 30_000, "i": i})
        if i % 100 == 0:
            kp.yayinla({"ev": "metin", "oturum": "x", "i": i})
        await asyncio.sleep(0)
    assert len(asyncio.all_tasks()) - gorev <= 2, "olay başına iş birikmez"
    assert kp._yazicilar[yavas]["boy"] < kp.YAZICI_SINIRI
    yavas.acik.set()
    await asyncio.sleep(.3)
    assert [e["i"] for e in hizli.gelen if e["ev"] == "metin"] == [0, 100, 200, 300]
    assert [e["i"] for e in yavas.gelen if e["ev"] == "metin"] == [0, 100, 200, 300], "kalıcı olay düşmez"
    s = [e["sira"] for e in yavas.gelen]
    assert s == sorted(s) and yavas.kapandi is None and len(yavas.gelen) < len(hizli.gelen)
    # ara parçaları atmak da yetmiyorsa hat yenilenir: uygulama kaçanları baştan ister
    yavas.acik.clear()
    for i in range(400):
        kp.yayinla({"ev": "arac_sonuc", "oturum": "x", "cikti": "y" * 30_000})
        await asyncio.sleep(0)
    await asyncio.sleep(.05)
    assert yavas.kapandi == 1013 and yavas not in kp.istemciler and hizli in kp.istemciler


async def main():
    for ad, is_ in (("görüntü", goruntu), ("girdi", girdi), ("olaylar", olaylar)):
        await is_()
        print("✓", ad)
    shutil.rmtree(G)


hat()
print("✓ hat ölçüsü")
asyncio.run(main())
