#!/usr/bin/env python3
"""Telefonu bilgisayardaki ajanlara açma: isteklerin telefona yönlenmesi (bilgisayar ekranına gitmemesi), eski
uygulamanın reddi, Durdur. Ödeme ve gönderme denetimi telefondadır (DokunusKuraliTest.kt). Ayrı ATOLYE_EV ile; gerçek telefon yok.

Kullanım: python kopru/test/telefon_ajan_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import os
import tempfile
from pathlib import Path
from types import SimpleNamespace

GECICI = Path(tempfile.mkdtemp(prefix="atolye-telefon-"))
os.environ["ATOLYE_EV"] = str(GECICI / "ev")
os.environ["ATOLYE_KOK"] = str(GECICI / "kok")
(GECICI / "kok").mkdir(parents=True)
(GECICI / "ev").mkdir(parents=True)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)

AGAC = '[1] FrameLayout (540,1200)\n[2] TextView "Ali" (300,150) tıklanır'


def main():
    # yönlendirme ve güvenlik: sahte telefon
    istekler, onay_cevabi = [], {"deger": True}

    async def cihaz(islem, arg, sure=30):
        istekler.append((islem, arg))
        if islem == "agac" or islem == "sakin_agac":
            return {"sonuc": AGAC}
        if islem == "onay":
            return {"sonuc": onay_cevabi["deger"]}
        return {"sonuc": True}

    kp = k.Kopru.__new__(k.Kopru)
    kp.cihaz_istegi = cihaz
    kartlar = []

    async def kopru_onayi(baslik, metin, ek, her_zaman_sor=False):
        kartlar.append(metin)
        return "izin"

    async def durdur():
        o.durum = "bekliyor"
    o = SimpleNamespace(id="o1", ajan="codex", durum="calisiyor", kopru_onayi=kopru_onayi, durdur=durdur,
                        yay=lambda *a, **kw: None, hep_izin=set())
    kp.oturumlar = {"o1": o}
    k.ANDROID_EKRAN["ws"] = 1.0
    k.EKRAN = SimpleNamespace(iste=lambda *a, **kw: (_ for _ in ()).throw(AssertionError("bilgisayar ekranına gitti")))

    async def iste(op, **m):
        return await kp.ekran_istegi(op, {"ana": "o1", "hedef": "telefon", **m})
    r = asyncio.run(iste("ekran_ogeleri"))
    assert "Ali" in r["metin"] and len(kartlar) == 1 and "telefon" in kartlar[0], (r, kartlar)
    assert ("devam", {}) in istekler, "izin verilince telefondaki engel kalkar"
    # Eylemler telefonun kendi cihaz_istegi yolundan geçer: denetimi bilmeyen eski uygulamada çalışmaz
    kp.cihaz_istegi = k.Kopru.cihaz_istegi.__get__(kp)
    try:
        asyncio.run(iste("ekran_eylem", eylem="tikla", oge=2))
        raise AssertionError("eski uygulamada dokundu")
    except RuntimeError as e:
        assert "güncellemesini" in str(e)
    kp.cihaz_istegi = cihaz
    asyncio.run(iste("ekran_eylem", eylem="tikla", oge=2))

    # Durdur toplu adımın ortasında: kalanlar yapılmaz
    async def durdur_ortada():
        yapilan = []

        async def yavas(islem, arg, sure=30):
            if islem in ("oge", "dokun"):
                yapilan.append(islem)
                if len(yapilan) == 3:
                    await kp.ekran_durdur(telefon=True)
            return {"sonuc": AGAC}
        kp.cihaz_istegi = yavas
        try:
            await iste("ekran_toplu", adimlar=[{"eylem": "tikla", "oge": 2}] * 10)
            raise AssertionError("durmadı")
        except (RuntimeError, PermissionError) as e:
            assert "durdurdu" in str(e)
        assert len(yapilan) == 3, yapilan
        kp.cihaz_istegi = cihaz
    asyncio.run(durdur_ortada())
    assert o._ekran_durduruldu
    o.telefon_izinli = True
    # Bağlantı kopukken telefonda basılan Durdur: haberi hatayla gelir, izin geri alınır
    class Ws:
        async def send(self, ham):
            rid = k.json.loads(ham)["rid"]
            kp._cihaz_bekleyen[rid].set_result({"hata": k.TELEFON_DURDU + "x"})
    ws = Ws()
    k.ANDROID_EKRAN.clear()
    k.ANDROID_EKRAN[ws] = 1.0
    k.ANDROID_DENETIM.add(ws)
    kp._cihaz_bekleyen, kp._kilitler = {}, {}
    kp.cihaz_istegi = k.Kopru.cihaz_istegi.__get__(kp)
    try:
        asyncio.run(iste("ekran_eylem", eylem="tikla", oge=2))
        raise AssertionError("durdurulmuşken dokundu")
    except PermissionError:
        assert not o.telefon_izinli
    kp.cihaz_istegi = cihaz
    o.telefon_izinli = True
    kartlar[:] = kartlar[:1]
    # Durdur (telefonun şeridi): izin geri alınır, çalışan ajan durur; sonraki istekte yeniden sorulur
    o.durum = "calisiyor"
    asyncio.run(kp.ekran_durdur(telefon=True))
    assert not o.telefon_izinli and o.durum == "bekliyor"
    asyncio.run(iste("ekran_ogeleri"))
    assert len(kartlar) == 2
    # telefon bağlı değilken: anlaşılır hata (beklemeyi kısalt)
    k.ANDROID_EKRAN.clear()
    eski_uyku = asyncio.sleep

    async def hizli(_s):
        await eski_uyku(0)
    k.asyncio.sleep = hizli
    try:
        asyncio.run(iste("ekran_ogeleri"))
        raise AssertionError("bağlı değilken çalıştı")
    except RuntimeError as e:
        assert "Bu telefonu ajanlara aç" in str(e)
    finally:
        k.asyncio.sleep = eski_uyku
    # MCP tanımı: telefon bir kez açılmadıysa verilmez
    ot = SimpleNamespace(sunucu=None, istemci=None, k=SimpleNamespace(port=8765), id="o1")
    assert k.telefon_mcp_tanimi(ot) == {}
    k.TELEFON_AJAN_DOSYASI.touch()
    t = k.telefon_mcp_tanimi(ot)
    assert "--telefon-mcp" in t["telefon"]["args"], t
    print("✓ telefon ajan testi geçti")


if __name__ == "__main__":
    main()
