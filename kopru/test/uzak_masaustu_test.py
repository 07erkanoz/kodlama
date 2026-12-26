#!/usr/bin/env python3
"""Uzak masaüstünün köprü yanı, gerçek ekran olmadan: LifeOS dışındaki bilgisayarların parça parça görüntüsü ve
girdileri, "Durdur", dosya alıp verme. Ayrı ATOLYE_EV ve HOME; ekran, pano ve klavye sahtedir.

Kullanım: python kopru/test/uzak_masaustu_test.py
"""
from __future__ import annotations

import asyncio
import base64
import importlib.util
import io
import json
import os
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-uzak-"))
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  XDG_CONFIG_HOME=str(G / ".config"))
(G / "ev").mkdir()
s = importlib.util.spec_from_file_location("kopru", Path(__file__).resolve().parents[1] / "atolye_kopru.py")
k = importlib.util.module_from_spec(s)
s.loader.exec_module(k)


def parcalar():
    from PIL import Image, ImageDraw
    c = k.CanliParca()
    im = Image.effect_noise((1920, 1080), 60).convert("RGB")
    y = c.kare(im, {"en": 960, "kalite": 50})
    assert y["tam"] and (y["genislik"], y["yukseklik"]) == (960, 540), y["im"]
    ekran = Image.open(io.BytesIO(base64.b64decode(y["parcalar"][0][2])))
    # İmleç kadar bir değişiklik: küçük bir parça, eldekinin üstüne konunca doğru yer
    im2 = im.copy()
    ImageDraw.Draw(im2).rectangle((1000, 600, 1040, 640), fill=(255, 0, 0))
    y2 = c.kare(im2, {"en": 960, "kalite": 50, "son": y["im"]})
    assert not y2["tam"] and len(json.dumps(y2)) < len(json.dumps(y)) / 5
    for sol, ust, veri in y2["parcalar"]:
        ekran.paste(Image.open(io.BytesIO(base64.b64decode(veri))), (sol, ust))
    r, g, b = ekran.getpixel((510, 310))
    assert r > 200 and g < 60 and b < 60, (r, g, b)
    # Durulunca kaba kalan yerler bir kez netleşir, sonra hiçbir şey gitmez
    c.eldeki[y2["im"]]["zaman"] -= 1
    y3 = c.kare(im2, {"en": 960, "kalite": 50, "son": y2["im"]})
    assert y3["tam"] and y3["im"] != y2["im"]
    assert c.kare(im2, {"en": 960, "kalite": 50, "son": y3["im"]}) == {"im": y3["im"], "ayni": True}
    print("✓ parçalar: ilk tam, değişen küçük, durunca net, sonra hiç")


def girdiler():
    oldu = []

    def yap(ad):
        return lambda *a: oldu.append((ad, *a))
    ortak = (yap("tasi"), yap("dugme"), yap("teker"), yap("tus"), yap("yaz"))
    k.canli_olaylari([["tasi", 2, .5], ["bas", "sol"], ["birak", "sol"], ["teker", 99, 0], ["tus", "ctrl++"],
                      ["yaz", "ğ"], ["tut"]], *ortak)
    assert oldu == [("tasi", 1.0, .5), ("dugme", "sol", True), ("dugme", "sol", False), ("teker", 20, 0),
                    ("tus", "ctrl+plus"), ("yaz", "ğ")], oldu
    oldu.clear()
    try:
        k.canli_olaylari([["bas", "sol"], ["olmaz"], ["yaz", "x"], ["birak", "sol"]], *ortak)
        raise AssertionError("bilinmeyen olay geçti")
    except ValueError:
        assert oldu == [("dugme", "sol", True), ("dugme", "sol", False)], oldu  # basılı kalmadı
    print("✓ girdiler: sınır, kısayol, hatada bırakma")


class Yardimci:
    def __init__(self):
        self.gelen = []

    async def iste(self, m):
        self.gelen.append(m)
        return {"tamam": True, "genislik": 1920, "im": "y1-960", "parcalar": [], "tam": True} \
            if m["op"] == "canli_kare" and not m.get("son") else {"tamam": True, "im": "y1-960", "ayni": True}

    async def kapat(self):
        pass


async def genel():
    y = k.EKRAN = Yardimci()
    k.lifeos_ekrani = lambda: None
    k.ekran_destegi = lambda: "windows"
    o = object.__new__(k.Kopru)
    o.oturumlar, o._ws_cihaz, o._genel_akislar, o._canli_girdi = {}, {}, {}, {}
    o._girdi_kilidi = asyncio.Lock()

    async def hata(op, **m):
        try:
            await o.canli_masaustu("canli_masaustu_" + op, m)
        except k.AyrintiliHata as e:
            return e.ayrinti
        raise AssertionError(op)

    k.ekran_ayari = lambda: {"acik": False}
    assert (await hata("kare", parca=True)) == {"lifeos_kapali": True}
    k.ekran_ayari = lambda: {"acik": True}
    d = await o.canli_masaustu("canli_masaustu_durum", {})
    assert d["video"] is False
    assert (await o.canli_masaustu("canli_masaustu_kare", {"parca": True}))["im"] == "y1-960"
    assert (await o.canli_masaustu("canli_masaustu_kare", {"parca": True, "son": "y1-960", "bekle": 150})) == {
        "im": "y1-960", "ayni": True}
    await o.canli_masaustu("canli_masaustu_girdi", {"olaylar": [["tasi", .1, .2]]})
    assert y.gelen[-1] == {"op": "canli_girdi", "olaylar": [["tasi", .1, .2]]}
    # Bilgisayarın başındaki kişi durdurdu: izleyen açıkça yeniden bağlanana dek görüntü yok
    o._genel_durduruldu = True
    assert (await hata("kare", parca=True)) == {"durduruldu": True}
    await o.canli_masaustu("canli_masaustu_durum", {"yeniden": True})
    assert (await o.canli_masaustu("canli_masaustu_kare", {"parca": True}))["im"]
    # Masaüstü olmayan makinede sunulmaz
    k.ekran_destegi = lambda: None
    assert not [x for x in k.yetenekler() if x.startswith("canli_")] and "dosya_parcasi" in k.yetenekler()
    print("✓ LifeOS dışı: kapalıyken sorar, görüntü, girdi, Durdur, masaüstü yoksa gizli")


async def dosyalar():
    o = object.__new__(k.Kopru)
    veri = os.urandom(300_000)

    async def gonder(ad, bol=100_000, kimlik="dosya-12345678"):
        p = [veri[i:i + bol] for i in range(0, len(veri), bol)]
        for i, x in enumerate(p):
            y = await o.dosya_parcasi({"id": kimlik, "ad": ad, "sira": i, "veri": base64.b64encode(x).decode(),
                                       "son": i == len(p) - 1})
        return Path(y["yol"])
    a, b = await gonder("Rapor ğ.pdf"), await gonder("Rapor ğ.pdf")
    assert a.read_bytes() == veri and a.name == "Rapor ğ.pdf" and b.name == "Rapor ğ (1).pdf", (a, b)
    assert G in a.parents
    c = await gonder("../../.ssh/authorized_keys")
    assert c.parent == a.parent, c  # klasörden dışarı çıkamaz
    for m in ({"id": "../../x12345", "sira": 0}, {"id": "dosya-hicyok1", "sira": 3, "veri": ""}):
        try:
            await o.dosya_parcasi(m)
            raise AssertionError(m)
        except ValueError:
            pass
    # Bilgisayarda kopyalanan dosya telefona: teslim klasöründen, gizli olanlar verilmez
    gizli = G / ".ssh" / "id_ed25519"
    gizli.parent.mkdir()
    gizli.write_text("x")
    y = o.panodaki_dosyalar([str(a), str(gizli), str(G / "ev" / "token"), "/yok"])
    assert [x["ad"] for x in y] == ["Rapor ğ.pdf"], y
    assert k.teslim_yolu(y[0]["yol"]) and Path(y[0]["yol"]).read_bytes() == veri
    print("✓ dosyalar: ad çakışması, dışarı çıkamama, yarım kalan, gizliler")


if __name__ == "__main__":
    parcalar()
    girdiler()
    asyncio.run(genel())
    asyncio.run(dosyalar())
    print("tamam")
