#!/usr/bin/env python3
"""Telefonu bilgisayardaki ajanlara açma: öğe yazısının bulunması, ödeme yasağı, gönder/sil onayı, isteklerin
telefona yönlenmesi (bilgisayar ekranına gitmemesi), Durdur. Ayrı ATOLYE_EV ile; gerçek telefon yok.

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

AGAC = """[1] FrameLayout (540,1200)
[2] TextView "Ali" (300,150) tıklanır
[3] EditText "Mesaj" (450,2200) yazı alanı
[4] ImageButton (1000,2200) tıklanır
[5] ImageView "Gönder" (1000,2200)
[6] Button "Satın al" (540,1800) tıklanır
[7] Button "Ödemeyi onayla" (540,1900) tıklanır
[8] Button "Sil" (540,1600) tıklanır
[9] TextView "Silinen mesajlar" (540,1500)
[10] Button "Ara" (100,100) tıklanır"""


def main():
    y = k.telefon_oge_yazisi
    assert y(AGAC, no=2) == "Ali"
    assert y(AGAC, no=4) == "Gönder", "yazısız düğme: içindeki yazı"
    assert y(AGAC, no=99) == ""
    assert y(AGAC, x=1010, y=2190) == "Gönder" and y(AGAC, x=200, y=900) == ""
    O, N = k.ODEME_DESENI, k.ONAYLI_DESENI
    for m in ("Satın al", "Ödemeyi onayla", "Öde", "Pay now", "Buy", "Place order", "Sipariş ver", "Abone ol"):
        assert O.search(m), m
    for m in ("Ödeme yöntemleri", "Ödemeler", "Sepet", "Ara", "Payments", "Ali"):
        assert not O.search(m), m
    for m in ("Gönder", "Sil", "Send", "Delete", "Paylaş", "Yayınla"):
        assert N.search(m), m
    for m in ("Silinen mesajlar", "Gönderildi", "Ara", "Mesaj", "Gönderen"):
        assert not N.search(m), m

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

    async def kopru_onayi(baslik, metin, ek):
        kartlar.append(metin)
        return "izin"

    async def durdur():
        o.durum = "bekliyor"
    o = SimpleNamespace(id="o1", ajan="codex", durum="calisiyor", kopru_onayi=kopru_onayi, durdur=durdur,
                        yay=lambda *a, **kw: None)
    kp.oturumlar = {"o1": o}
    k.ANDROID_EKRAN["ws"] = 1.0
    k.EKRAN = SimpleNamespace(iste=lambda *a, **kw: (_ for _ in ()).throw(AssertionError("bilgisayar ekranına gitti")))

    async def iste(op, **m):
        return await kp.ekran_istegi(op, {"ana": "o1", "hedef": "telefon", **m})
    r = asyncio.run(iste("ekran_ogeleri"))
    assert "Gönder" in r["metin"] and len(kartlar) == 1 and "telefon" in kartlar[0], (r, kartlar)
    assert o._tel_agac == AGAC
    # ödeme: dokunulmaz, telefona istek gitmez
    once = len(istekler)
    for no in (6, 7):
        try:
            asyncio.run(iste("ekran_eylem", eylem="tikla", oge=no))
            raise AssertionError("ödemeye dokunuldu")
        except PermissionError as e:
            assert "ödeme" in str(e)
    assert len(istekler) == once
    # gönder: telefonda onay; evet → dokunur
    asyncio.run(iste("ekran_eylem", eylem="tikla", oge=4))
    assert ("onay", istekler[once][1]) == istekler[once] and "Gönder" in istekler[once][1]["metin"]
    assert istekler[once + 1][0] == "oge" and istekler[once + 1][1]["no"] == 4
    # sil: hayır → dokunmaz
    onay_cevabi["deger"] = False
    once = len(istekler)
    try:
        asyncio.run(iste("ekran_eylem", eylem="tikla", oge=8))
        raise AssertionError("onaysız silindi")
    except PermissionError:
        pass
    assert [i[0] for i in istekler[once:]] == ["onay"]
    # toplu adımlarda da denetlenir
    try:
        asyncio.run(iste("ekran_toplu", adimlar=[{"eylem": "yaz", "oge": 3, "metin": "selam"},
                                                  {"eylem": "tikla", "oge": 7}]))
        raise AssertionError("toplu ödeme")
    except PermissionError:
        pass
    # sıradan dokunuş: onaysız
    once = len(istekler)
    asyncio.run(iste("ekran_eylem", eylem="tikla", oge=2))
    assert [i[0] for i in istekler[once:]][0] == "oge"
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
