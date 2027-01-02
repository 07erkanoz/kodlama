#!/usr/bin/env python3
"""Telefon araçları (kamera, pano, SMS…): doğru telefona gitmesi, gönderme ve aramada her seferinde onay, dosyaların iki
yönde taşınması, aracın ajanlara tanıtılması. Ayrı ATOLYE_EV ile; gerçek telefon yok.

Kullanım: python kopru/test/telefon_araci_test.py
"""
from __future__ import annotations

import asyncio
import base64
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace

GECICI = Path(tempfile.mkdtemp(prefix="atolye-arac-"))
os.environ["ATOLYE_EV"] = str(GECICI / "ev")
os.environ["ATOLYE_KOK"] = str(GECICI / "kok")
(GECICI / "kok").mkdir(parents=True)
(GECICI / "ev").mkdir(parents=True)
KOPRU = Path(__file__).resolve().parent.parent / "atolye_kopru.py"
KOTLIN = KOPRU.parent.parent / "uygulama/android/app/src/main/kotlin/tr/com/lifeos/atolye/TelefonAraclari.kt"
spec = importlib.util.spec_from_file_location("atolye_kopru", KOPRU)
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)


class Ws:
    """Sahte telefon: gelen isteği saklar, verilen yanıtı döndürür."""
    def __init__(self, kp, yanit=None):
        self.kp, self.yanit, self.istekler = kp, yanit or {}, []

    async def send(self, ham):
        e = json.loads(ham)
        assert e["ev"] == "cihaz_istek" and e["islem"] in ("arac", "devam"), e  # devam: "Durdur" engeli kalkar
        if e["islem"] == "arac":
            self.istekler.append(e["arg"])
        self.kp._cihaz_bekleyen[e["rid"]].set_result({"sonuc": {"metin": "tamam", **self.yanit}})


def hata(f, tur, parca):
    try:
        asyncio.run(f)
    except tur as e:
        assert parca in str(e), e
        return
    raise AssertionError(f"hata beklenirdi: {parca}")


def main():
    kp = k.Kopru.__new__(k.Kopru)
    kp._cihaz_bekleyen, kp._kilitler = {}, {}
    kartlar, cevap = [], {"v": "izin"}

    async def kopru_onayi(arac, ozet, girdi, her_zaman_sor=False):
        kartlar.append((arac, ozet, her_zaman_sor))
        return cevap["v"]
    proje = GECICI / "proje"
    proje.mkdir()
    o = SimpleNamespace(id="o1", ajan="opencode", cwd=proje, kopru_onayi=kopru_onayi)
    kp.oturumlar = {"o1": o}

    def iste(**arg):
        return kp.telefon_araci({"ana": "o1", "arg": arg})
    ws = Ws(kp)

    # Telefonun kendi köprüsü: kart yok, izni Android sorar
    k.TELEFON = True
    k.ANDROID_EKRAN[ws] = 1.0
    hata(iste(**{"is": "durum"}), RuntimeError, "güncellemesini")  # araçları bilmeyen eski Atölye
    k.ANDROID_ARACLAR.add(ws)
    eski = Ws(kp)
    k.ANDROID_EKRAN[eski] = 2.0  # sonradan bağlanan ama araçları bilmeyen uygulamaya gitmez
    r = asyncio.run(iste(**{"is": "pano_yaz", "metin": "merhaba", "uydurma": 1}))
    assert r == {"metin": "tamam"} and ws.istekler == [{"is": "pano_yaz", "metin": "merhaba"}] and not eski.istekler
    assert not kartlar
    hata(iste(**{"is": "sil"}), ValueError, "bilinmeyen iş")

    # SMS ve arama: her seferinde sorulur, "hep izin ver" bir sonrakini geçirmez; ret ise telefona gitmez
    for v, gider in (("hep", 1), ("red", 0), ("izin", 1)):
        cevap["v"], ws.istekler = v, []
        f = iste(**{"is": "sms_gonder", "numara": "0555 111 22 33", "metin": "geliyorum"})
        asyncio.run(f) if gider else hata(f, PermissionError, "izin vermedi")
        assert len(ws.istekler) == gider
    assert len(kartlar) == 3 and all(s for _, _, s in kartlar) and "0555 111 22 33" in kartlar[0][1]
    hata(iste(**{"is": "sms_gonder", "numara": "0555"}), ValueError, "metin gerekli")
    asyncio.run(iste(**{"is": "ara", "numara": "112"}))
    assert len(kartlar) == 4

    # Ajan beklemeyi bıraktıysa (ya da süre dolduysa) kart kapanır, sonradan onaylanan iş yapılmaz
    async def suresiz():
        son = k.time.monotonic() + 400
        kp2 = k.Oturum.__new__(k.Oturum)
        kp2.mod, kp2.onaylar, kp2.hep_izin, olaylar = "serbest", {}, set(), []
        kp2.yay = olaylar.append
        k.ISTEK_SONU.set(k.time.monotonic() + 220)
        assert await kp2.kopru_onayi("SMS", "x", {}, her_zaman_sor=True) == "red" and not kp2.onaylar
        k.ISTEK_SONU.set(son)
        g = asyncio.create_task(kp2.kopru_onayi("SMS", "x", {}, her_zaman_sor=True))
        await asyncio.sleep(0.05)
        assert kp2.onaylar
        g.cancel()
        await asyncio.gather(g, return_exceptions=True)
        assert not kp2.onaylar and [x["ev"] for x in olaylar] == ["onay", "onay_kapandi"] * 2
    asyncio.run(suresiz())

    # Yanıt gelmezse: SMS yeniden denenmesin; vazgeçilen iş telefonda da bırakılır
    class Sessiz(Ws):
        async def send(self, ham):
            self.istekler.append(json.loads(ham))
    sessiz = Sessiz(kp)
    k.ANDROID_EKRAN[sessiz] = 9.0
    k.ANDROID_ARACLAR.add(sessiz)
    o._tel = None
    asil, kp.cihaz_istegi = kp.cihaz_istegi, lambda i, a, sure: asil(i, a, sure=0.1)
    hata(iste(**{"is": "sms_gonder", "numara": "0555 111", "metin": "x"}), RuntimeError, "Yeniden deneme")
    hata(iste(**{"is": "konum"}), k.TelefonYanitsiz, "yanıt vermedi")
    del kp.cihaz_istegi
    sessiz.istekler = []

    async def vazgec():
        g = asyncio.create_task(iste(**{"is": "foto"}))
        await asyncio.sleep(0.1)
        g.cancel()
        await asyncio.gather(g, return_exceptions=True)
        await asyncio.sleep(0.1)
    asyncio.run(vazgec())
    assert [x["ev"] for x in sessiz.istekler] == ["cihaz_istek", "cihaz_iptal"] and sessiz.istekler[0]["rid"] == sessiz.istekler[1]["rid"]
    k.ANDROID_EKRAN.pop(sessiz), k.ANDROID_ARACLAR.discard(sessiz)
    o._tel = None

    # Dosya gider: göreli yol projeye göre; adı da taşınır
    (proje / "not.txt").write_text("içerik", encoding="utf-8")
    ws.istekler = []
    asyncio.run(iste(**{"is": "paylas", "dosya": "not.txt"}))
    assert ws.istekler == [{"is": "paylas", "ad": "not.txt", "dosya": base64.b64encode("içerik".encode()).decode()}]
    hata(iste(**{"is": "paylas", "dosya": "yok.txt"}), ValueError, "dosya yok")

    # Fotoğraf gelir: proje/.atolye/ekler'e yazılır, küçüğü resim olarak modele gider; ad klasörden çıkaramaz
    ws.yanit = {"dosya": base64.b64encode(b"TAM").decode(), "ad": "../../foto.jpg", "veri": "S1VD", "tur": "image/jpeg"}
    r = asyncio.run(iste(**{"is": "foto"}))
    yazilan = [f for f in proje.rglob("*") if f.is_file() and f.name != "not.txt"]
    assert len(yazilan) == 1 and yazilan[0].parent == proje / ".atolye" / "ekler" and yazilan[0].read_bytes() == b"TAM"
    assert str(yazilan[0]) in r["metin"] and r["veri"] == "S1VD" and r["tur"] == "image/jpeg"
    # Aynı anda gelen iki dosya birbirini ezmez; .atolye proje dışına bağlıysa yazılmaz
    async def ikili():
        return await asyncio.gather(*(iste(**{"is": "foto"}) for _ in range(6)))
    asyncio.run(ikili())
    assert len(list((proje / ".atolye/ekler").iterdir())) == 7
    dis = GECICI / "dis"
    dis.mkdir()
    (GECICI / "proje2").mkdir()
    (GECICI / "proje2/.atolye").symlink_to(dis)
    o.cwd = GECICI / "proje2"
    hata(iste(**{"is": "foto"}), ValueError, "dışına")
    assert not list(dis.iterdir())
    o.cwd = proje
    ws.yanit = {}

    # Bilgisayarın köprüsü: telefon kontrolüyle aynı izin, sohbet başına bir kez
    k.TELEFON = False
    kartlar.clear()
    asyncio.run(iste(**{"is": "durum"}))
    asyncio.run(iste(**{"is": "konum"}))
    assert len(kartlar) == 1 and o.telefon_izinli

    # İki telefon bağlı: onay hangisi içinse iş ona gider, sonradan bağlanan araya giremez
    k.TELEFON_BILGI[ws] = {"kimlik": "fold", "ad": "Fold"}
    o.telefon_izinli, o._tel = False, None
    kartlar.clear(), ws.istekler.clear()
    tablet = Ws(kp)

    async def araya_giren(arac, ozet, girdi, her_zaman_sor=False):
        kartlar.append((arac, ozet, her_zaman_sor))
        k.ANDROID_EKRAN[tablet] = k.time.monotonic()
        k.ANDROID_ARACLAR.add(tablet)
        k.TELEFON_BILGI[tablet] = {"kimlik": "tab", "ad": "Tablet"}
        return "izin"
    o.kopru_onayi = araya_giren
    asyncio.run(iste(**{"is": "sms_gonder", "numara": "0555", "metin": "x"}))
    assert len(ws.istekler) == 1 and not tablet.istekler and all("· Fold" in x[1] for x in kartlar) and len(kartlar) == 2
    # O telefon yeniden bağlanınca yine ona; büsbütün giderse öteki için yeniden sorulur
    yeni = Ws(kp)
    k.TELEFON_BILGI[yeni] = k.TELEFON_BILGI.pop(ws)
    k.ANDROID_EKRAN[yeni] = k.ANDROID_EKRAN.pop(ws)
    k.ANDROID_ARACLAR.discard(ws), k.ANDROID_ARACLAR.add(yeni)
    asyncio.run(iste(**{"is": "konum"}))
    assert yeni.istekler and not tablet.istekler and len(kartlar) == 2
    k.ANDROID_EKRAN.pop(yeni), k.ANDROID_ARACLAR.discard(yeni)
    asyncio.run(iste(**{"is": "konum"}))
    assert tablet.istekler and len(kartlar) == 3 and "· Tablet" in kartlar[2][1]

    # Araç, telefonu kullanan her sunucuda tanıtılır; işler Android tarafındakilerle aynı
    def araclar(bayrak, telefon):
        y = subprocess.run([sys.executable, str(KOPRU), bayrak, str(GECICI / "ev"), "1", "o1"], capture_output=True, text=True,
                           timeout=60, input='{"id":1,"method":"tools/list"}\n',
                           env={**os.environ, "ATOLYE_TELEFON": "1" if telefon else ""}).stdout
        return {a["name"]: a for a in json.loads(y)["result"]["tools"]}
    assert "telefon_araci" in araclar("--telefon-mcp", False) and "telefon_araci" in araclar("--ekran-mcp", True)
    assert "telefon_araci" not in araclar("--ekran-mcp", False)
    kod = KOTLIN.read_text(encoding="utf-8")
    govde = kod[kod.index("return when (val ne"):kod.index("else -> hata(\"bilinmeyen iş")]
    import re
    android = {x for satir in re.findall(r'^\s+((?:"\w+"(?:, )?)+) ->', govde, re.M) for x in re.findall(r'"(\w+)"', satir)}
    assert android == set(k.TELEFON_ARAC_ISLERI), android ^ set(k.TELEFON_ARAC_ISLERI)
    alanlar = set(re.findall(r'g\.(?:s|n|b|gerek)\("(\w+)"\)', kod))
    assert alanlar <= set(k.TELEFON_ARAC_ALANLARI), alanlar - set(k.TELEFON_ARAC_ALANLARI)
    for x in k.TELEFON_ARAC_ISLERI:
        assert x in k.TELEFON_ARACI and x in k.EN[k.TELEFON_ARACI], x
    print("telefon araçları: tamam")


if __name__ == "__main__":
    main()
