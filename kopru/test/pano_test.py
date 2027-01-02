#!/usr/bin/env python3
"""İş panosu: kart ekleme, başlatma, sıra, düzenleme, geri alma; ajanın pano aracı ve ajanlara giden not. Sahte ajan.
Kullanım: python kopru/test/pano_test.py"""
from __future__ import annotations

import asyncio
import os
import shutil
import sys
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-pano-"))
(G / "ev/kayit").mkdir(parents=True)
for p in ("p", "q"):
    (G / "kok" / p).mkdir(parents=True)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402

GIDEN: list[tuple[str, str]] = []
P, Q = str(G / "kok/p"), str(G / "kok/q")


def sahte(taban):
    class Sahte(taban):
        async def gonder(self, metin, ekler, **_):
            GIDEN.append((self.ajan, metin))
            self.sid = self.sid or "s"
            self.tur_basi()
            self.durum_ver("calisiyor")

        async def bitir(self, metin="tamam", hata=None):
            self.yay({"ev": "metin", "metin": metin})
            await self.tur_bitir()
            self.yay({"ev": "bitti", "hata": hata})
            self.durum_ver("bos")
            await asyncio.sleep(0)
            if self._bitis_isi:
                await asyncio.wait({self._bitis_isi}, timeout=5)

        async def durdur(self):
            await self.bitir(hata="kesildi")

        async def kapat(self, tam=True):
            pass
    return Sahte


ASIL = dict(k.SURUCULER)
for ad in ("claude", "codex"):
    k.SURUCULER[ad] = sahte(ASIL[ad])


def kopru(temiz=True):
    if temiz:
        (G / "ev/kuyruk.json").unlink(missing_ok=True)
        (G / "ev/oturumlar.json").unlink(missing_ok=True)
    kp = k.Kopru("t")
    kp.port = 1
    return kp


async def ac(kp, ajan="claude", cwd=P, **ek):
    return kp.oturumlar[(await kp.istek(None, {"op": "oturum_ac", "ajan": ajan, "cwd": cwd, **ek}))["oturum"]["id"]]


async def ekle(kp, metin, cwd=P, **ek):
    return (await kp.istek(None, {"op": "kuyruk_ekle", "pano": True, "metin": metin, "cwd": cwd, **ek}))["kuyruk"]["gorevler"][-1]


def kart(kp, g):
    return next(x for x in kp.kuyruk()["gorevler"] if x["id"] == g["id"])


async def hata(is_, soz):
    try:
        await is_
    except Exception as e:
        assert soz in str(e), (soz, str(e))
        return
    raise AssertionError(f"hata bekleniyordu: {soz}")


async def kartlar():
    kp = kopru()
    await ac(kp, "codex", model="m1", effort="high")  # projenin olağan ajanı ve modeli
    a = await ekle(kp, "Kapanışı düzelt\nayrıntı")
    b = await ekle(kp, "Kupon alanı", ajan="claude", baslik="Kupon")
    assert a["durum"] == "yapilacak" and a["ajan"] == "codex" and b["ajan"] == "claude", (a, b)
    await kp._kuyruk_adim()
    assert not GIDEN, "kart kendiliğinden başlamaz"
    await hata(ekle(kp, " "), "gerekli")
    await hata(ekle(kp, "x", cwd="/etc"), "")
    # başlat: duraklatılmış kuyrukta ve sıra doluyken de hemen başlar
    await kp.istek(None, {"op": "kuyruk_ayar", "duraklat": True})
    await kp.istek(None, {"op": "kuyruk_baslat", "id": a["id"]})
    await kp._kuyruk_adim()
    x = kart(kp, a)
    o = kp.oturumlar[x["oturum"]]
    assert x["durum"] == "calisiyor" and (o.ajan, o.model, o.effort, o.baslik) == ("codex", "m1", "high", "Kapanışı düzelt"), x
    assert GIDEN[-1][1].endswith("Kapanışı düzelt\nayrıntı"), GIDEN[-1]
    await hata(kp.istek(None, {"op": "kuyruk_duzenle", "id": a["id"], "metin": "y"}), "çalışıyor")
    await kp.istek(None, {"op": "kuyruk_baslat", "id": b["id"]})
    await kp._kuyruk_adim()
    assert kart(kp, b)["durum"] == "calisiyor" and "Kupon\n\nKupon alanı" not in GIDEN[-1][1]
    # duraklatılmışken de biten iş görülür
    await o.bitir("Zamanlayıcı kapanmıyordu, düzeltildi.")
    await kp._kuyruk_adim()
    assert kart(kp, a)["durum"] == "bitti" and kart(kp, a)["sonuc"].startswith("Zamanlayıcı")
    # hata veren iş sohbette sürdürülüp bitince kart düzelir; bitmiş iş sonraki hatayla bozulmaz
    o = kp.oturumlar[kart(kp, b)["oturum"]]
    await o.bitir(hata="kota doldu")
    await kp._kuyruk_adim()
    assert kart(kp, b)["durum"] == "hata"
    for son, hali in (({"metin": "oldu"}, ("bitti", "oldu")), ({"hata": "ağ"}, ("bitti", "oldu"))):
        await kp.istek(None, {"op": "gonder", "oturum": o.id, "metin": "devam"})
        await o.bitir(**son)
        assert (kart(kp, b)["durum"], kart(kp, b)["sonuc"]) == hali, kart(kp, b)
    # yeniden yap: yeni sohbet
    await kp.istek(None, {"op": "kuyruk_baslat", "id": b["id"]})
    await kp._kuyruk_adim()
    assert kart(kp, b)["oturum"] != o.id and kart(kp, b)["durum"] == "calisiyor" and "sonuc" not in kart(kp, b)


async def sira():
    kp = kopru()
    GIDEN.clear()
    a, b, c = [await ekle(kp, m, ajan="claude") for m in ("bir", "iki", "üç")]
    d = await ekle(kp, "dört", cwd=Q, ajan="claude")
    await kp.istek(None, {"op": "kuyruk_duzenle", "id": c["id"], "oncelik": True, "ajan": "codex", "baslik": " Üçüncü "})
    assert kart(kp, c)["baslik"] == "Üçüncü" and kart(kp, c)["metin"] == "üç"
    await hata(kp.istek(None, {"op": "kuyruk_duzenle", "id": c["id"], "metin": " "}), "gerekli")
    await kp.istek(None, {"op": "kuyruk_ayar", "duraklat": True})
    await kp.istek(None, {"op": "kuyruk_sirala", "idler": [a["id"], b["id"], c["id"]]})
    assert kp.kuyruk()["duraklat"] is False and kart(kp, d)["durum"] == "yapilacak"
    await kp.istek(None, {"op": "kuyruk_cikar", "id": b["id"]})
    for beklenen in (c, a):  # öncelikli önce; biri bitmeden öteki başlamaz
        await kp._kuyruk_adim()
        await kp._kuyruk_adim()
        calisan = [g for g in kp.kuyruk()["gorevler"] if g["durum"] == "calisiyor"]
        assert [g["id"] for g in calisan] == [beklenen["id"]], calisan
        await kp.oturumlar[calisan[0]["oturum"]].bitir()
    await kp._kuyruk_adim()
    assert [kart(kp, x)["durum"] for x in (a, b, c, d)] == ["bitti", "yapilacak", "bitti", "yapilacak"]
    assert [x[0] for x in GIDEN] == ["codex", "claude"]
    # temizlemek yapılacakları silmez; silinen kart yerine geri gelir
    await kp.istek(None, {"op": "kuyruk_temizle", "idler": [a["id"]]})
    assert [g["id"] for g in kp.kuyruk()["gorevler"]] == [b["id"], c["id"], d["id"]]
    eski = kart(kp, c)
    await kp.istek(None, {"op": "kuyruk_sil", "id": c["id"]})
    for _ in range(2):
        await kp.istek(None, {"op": "kuyruk_geri", "gorev": {**eski, "yabanci": 1}, "yer": 1})
    assert [g["id"] for g in kp.kuyruk()["gorevler"]] == [b["id"], c["id"], d["id"]] and "yabanci" not in kart(kp, c)
    await kp.istek(None, {"op": "kuyruk_temizle"})
    assert [g["id"] for g in kp.kuyruk()["gorevler"]] == [b["id"], d["id"]]


async def dongu():
    """Başlat'a basınca sıra beş saniye beklenmez."""
    kp = kopru()
    is_ = asyncio.create_task(kp.kuyruk_dongusu())
    await asyncio.sleep(.1)
    a = await ekle(kp, "hemen", ajan="claude")
    await kp.istek(None, {"op": "kuyruk_baslat", "id": a["id"]})
    for _ in range(40):
        await asyncio.sleep(.05)
        if kart(kp, a)["durum"] == "calisiyor" and "baslatiliyor" not in kart(kp, a):
            break
    else:
        raise AssertionError(kart(kp, a))
    await kp.oturumlar[kart(kp, a)["oturum"]].bitir()
    await asyncio.sleep(.5)
    assert kart(kp, a)["durum"] == "bitti"
    is_.cancel()


async def arac():
    kp = kopru()
    o, y = await ac(kp), await ac(kp, "codex")
    baska = await ac(kp, cwd=Q)

    async def pano(x, **m):
        return (await kp.istek(None, {"op": "yan_pano", "ana": x.id, **m}))["metin"]
    assert "yok" in await pano(o)
    r = await pano(o, islem="ekle", baslik="Resimleri küçült", metin="assets klasöründekiler 4 MB")
    g = kp.kuyruk()["gorevler"][0]
    assert g["ekleyen"] == "claude" and g["durum"] == "yapilacak" and g["cwd"] == P and g["id"] in r and g["kaynak"] == o.id
    assert "zaten" in await pano(y, islem="ekle", baslik="resimleri  KÜÇÜLT")
    assert len(kp.kuyruk()["gorevler"]) == 1
    assert "Resimleri" in await pano(y, islem="liste") and "yok" in await pano(baska)
    assert "Resimleri" in await pano(baska, hepsi=True)
    # ajan kartı başlatamaz: böyle bir işlem yok
    await hata(pano(o, islem="baslat", id=g["id"]), "bilinmeyen")
    # alınan kartı başka ajan alamaz, bitiremez
    for x in (o, y):
        await kp.istek(None, {"op": "gonder", "oturum": x.id, "metin": "panodakileri yap"})
    assert "4 MB" in await pano(o, islem="al", id=g["id"])
    await hata(pano(y, islem="al", id=g["id"]), "Claude")
    await hata(pano(y, islem="bitir", id=g["id"]), "Claude")
    await hata(pano(y, islem="birak", id=g["id"]), "Claude")
    await hata(kp.istek(None, {"op": "kuyruk_baslat", "id": g["id"]}), "çalışıyor")
    # sohbette alınan kart sıradaki işi bekletmez
    s = await ekle(kp, "sıradaki", ajan="claude")
    await kp.istek(None, {"op": "kuyruk_sirala"})
    await kp._kuyruk_adim()
    assert kart(kp, s)["durum"] == "calisiyor" and kart(kp, g)["durum"] == "calisiyor"
    await pano(o, islem="bitir", id=g["id"], sonuc="12 resim küçüldü")
    await o.bitir("hepsi tamam")
    assert (kart(kp, g)["durum"], kart(kp, g)["sonuc"]) == ("bitti", "12 resim küçüldü")
    await hata(pano(y, islem="al", id=g["id"]), "bitmiş")
    # kartın kendi sohbeti sonucunu yazarsa tur bitene kadar çalışıyor görünür
    so = kp.oturumlar[kart(kp, s)["oturum"]]
    await pano(so, islem="bitir", id=s["id"], sonuc="kısa sonuç")
    assert kart(kp, s)["durum"] == "calisiyor"
    await so.bitir("uzun uzun anlatım")
    await kp._kuyruk_adim()
    assert (kart(kp, s)["durum"], kart(kp, s)["sonuc"]) == ("bitti", "kısa sonuç")
    # aldığı işi bitirdiğini söylemeden durursa kart bitti sayılmaz; köprü yeniden açılınca da
    for yol in ("tur", "kopru", "silindi"):
        u = await ekle(kp, f"yarım {yol}", ajan="codex")
        if y.durum != "calisiyor":
            await kp.istek(None, {"op": "gonder", "oturum": y.id, "metin": "sürdür"})
        await pano(y, islem="al", id=u["id"])
        if yol == "tur":
            await y.bitir()
            await kp._kuyruk_adim()
        elif yol == "kopru":
            await kp._kuyruk_uzlastir()
        else:
            kp.oturumlar.pop(y.id)
            await kp._kuyruk_adim()
        assert kart(kp, u)["durum"] == "yapilacak" and "oturum" not in kart(kp, u), (yol, kart(kp, u))
    # kullanıcı alınmış kartı silerse sohbet durmaz
    u = await ekle(kp, "silinecek")
    await kp.istek(None, {"op": "gonder", "oturum": o.id, "metin": "yap"})
    await pano(o, islem="al", id=u["id"])
    await kp.istek(None, {"op": "kuyruk_sil", "id": u["id"]})
    assert o.durum == "calisiyor"
    for i in range(30):
        await pano(baska, islem="ekle", baslik=f"iş {i}")
    await hata(pano(baska, islem="ekle", baslik="fazla"), "birikti")


async def baslarken():
    """Başlatma proje güveni sorusunda beklerken: öteki işler sürer; silinen (geri alınsa da) iş sonradan başlamaz."""
    kp = kopru()
    GIDEN.clear()
    kapi, asil = asyncio.Event(), kp.istek

    async def istek(ws, m):
        if m.get("op") == "gonder" and "bekleyen" in m["metin"]:
            await kapi.wait()
        return await asil(ws, m)
    kp.istek = istek
    a, b = await ekle(kp, "bekleyen", ajan="claude"), await ekle(kp, "öteki", ajan="codex")
    for g in (a, b):
        await kp.istek(None, {"op": "kuyruk_baslat", "id": g["id"]})
    await kp._kuyruk_adim(bekle=False)
    await asyncio.sleep(.2)
    assert [x[0] for x in GIDEN] == ["codex"], GIDEN
    o = kp.oturumlar[kart(kp, a)["oturum"]]
    o.durum_ver("calisiyor")  # soru açık
    eski = kart(kp, a)
    await kp.istek(None, {"op": "kuyruk_sil", "id": a["id"]})
    assert o._durdur_istendi
    await kp.istek(None, {"op": "kuyruk_geri", "gorev": eski, "yer": 0})
    durdu = []

    async def durdur():
        durdu.append(1)
    o.durdur = durdur
    o.durum_ver("bos")
    kapi.set()
    await asyncio.sleep(.2)
    assert durdu and kart(kp, a)["durum"] == "yapilacak" and not kp._kuyruk_isleri, kart(kp, a)
    await kp.oturumlar[kart(kp, b)["oturum"]].bitir()
    await kp._kuyruk_adim()
    # duraklatılmış kuyrukta bekleyen iş, başka kart sıraya konunca başlamaz
    c, d = await ekle(kp, "c", ajan="claude"), await ekle(kp, "d", ajan="claude")
    await kp.istek(None, {"op": "kuyruk_sirala", "idler": [c["id"]]})
    await kp.istek(None, {"op": "kuyruk_ayar", "duraklat": True})
    await kp.istek(None, {"op": "kuyruk_sirala", "idler": [d["id"]]})
    assert kp.kuyruk()["duraklat"] is True and kart(kp, d)["durum"] == "bekliyor"
    await kp.istek(None, {"op": "kuyruk_cikar", "id": d["id"]})
    # ayarlardaki kuyrukta taşıma: arada duran başlamamış kart atlanır
    e = await ekle(kp, "e", ajan="claude")
    await kp.istek(None, {"op": "kuyruk_sirala", "idler": [e["id"]]})
    await kp.istek(None, {"op": "kuyruk_tasi", "id": e["id"], "yon": "yukari"})
    sira = [g["id"] for g in kp.kuyruk()["gorevler"] if g["durum"] == "bekliyor"]
    assert sira == [e["id"], c["id"]], sira
    # köprü kapanınca yarım kalan başlatma: yeri değişince eski yerdeki sohbette başlamaz
    q = kp.kuyruk()
    next(g for g in q["gorevler"] if g["id"] == d["id"]).update(oturum=o.id, deneme="eski")
    kp.kuyruk_kaydet(q)
    await kp.istek(None, {"op": "kuyruk_duzenle", "id": d["id"], "cwd": Q})
    assert "oturum" not in kart(kp, d) and "deneme" not in kart(kp, d)
    # düzenle ve başlat tek istekte
    await kp.istek(None, {"op": "kuyruk_duzenle", "id": d["id"], "metin": "yeni metin", "baslat": True})
    assert (kart(kp, d)["metin"], kart(kp, d)["durum"], kart(kp, d)["hemen"]) == ("yeni metin", "bekliyor", True)
    # panodan gelmeyen eski kuyruk geçmişi budanmaz; pano kartları yüzde durur
    q = kp.kuyruk()
    for i in range(k.Kopru.PANO_BITEN + 5):
        for pano in (None, True):
            q["gorevler"].append({"id": f"{pano}{i}", "ajan": "claude", "metin": "x", "cwd": P, "durum": "bitti",
                                  "bitis": i + 1, "pano": pano})
    kp.kuyruk_kaydet(q)
    await kp.istek(None, {"op": "kuyruk_ayar", "paralel": 2})
    kalan = [g["id"] for g in kp.kuyruk()["gorevler"]]
    assert "None0" in kalan and "True0" not in kalan and "True104" in kalan
    await kp.istek(None, {"op": "kuyruk_geri", "gorev": {**q["gorevler"][-1], "id": "eski", "bitis": 0}, "yer": 0})
    assert any(g["id"] == "eski" for g in kp.kuyruk()["gorevler"]), "geri alınan kart hemen silinmez"
    # başka sohbetin bitmiş kartının sonucuna ajan dokunamaz
    y = await ac(kp, "codex")
    for islem in ("bitir", "birak"):
        await hata(kp.istek(None, {"op": "yan_pano", "ana": y.id, "islem": islem, "id": "True104"}), "sende değil")


async def not_():
    """Altı ajan da panodan haberli: kalıcı talimat, araç tanımı ve yeni sohbetin başındaki kart listesi."""
    kp = kopru()
    await ekle(kp, "Açılışı ölç", ajan="claude")
    await ekle(kp, "Öteki proje", cwd=Q, ajan="claude")
    for ajan, sinif in ASIL.items():
        o = sinif(kp, {"id": f"n{ajan}", "ajan": ajan, "cwd": P, "mod": "otomatik"})
        kp.oturumlar[o.id] = o
        assert k._t(k.PANO_NOTU) in k.atolye_notu(o), ajan
        assert "oturumlar" in k.oturum_mcp_tanimi(o), ajan
        n = kp.hafiza_notu(o)
        assert "Açılışı ölç" in n and "Öteki" not in n, (ajan, n)
        assert "Açılışı ölç" not in kp.hafiza_notu(o), "not her mesajda yinelenmez"
    yan = ASIL["codex"](kp, {"id": "yan", "ajan": "codex", "cwd": P, "mod": "otomatik", "ana_oturum": "nclaude"})
    assert "Açılışı" not in kp.hafiza_notu(yan), "aracı olmayan yan oturuma söylenmez"
    assert "pano" in [a["name"] for a in k.yeni_araclar()] and "pano" in k.YENI_ARAC_ISLEMI and "pano" in k.YETENEKLER


async def alt_klasor():
    kp = kopru()
    (G / "kok/p/.git").mkdir(exist_ok=True)
    (G / "kok/p/.git/HEAD").write_text("ref: refs/heads/main\n")
    (G / "kok/p/ic").mkdir(exist_ok=True)
    await ekle(kp, "depo işi", ajan="claude")
    o = await ac(kp, cwd=P + "/ic")
    assert "depo işi" in (await kp.istek(None, {"op": "yan_pano", "ana": o.id}))["metin"]


async def main():
    await kartlar()
    await sira()
    await dongu()
    await arac()
    await baslarken()
    await not_()
    await alt_klasor()
    print("pano testleri geçti")


try:
    asyncio.run(main())
finally:
    shutil.rmtree(G, ignore_errors=True)
