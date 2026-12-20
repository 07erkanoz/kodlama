#!/usr/bin/env python3
"""diyagram_goster: denetim, HTML üretimi, dosya ve önizleme kartı. Ayrı ATOLYE_EV ile çalışır.

Kullanım: python kopru/test/diyagram_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import tempfile
from pathlib import Path

GECICI = Path(tempfile.mkdtemp(prefix="atolye-diyagram-"))
os.environ["ATOLYE_EV"] = str(GECICI / "ev")
os.environ["ATOLYE_KOK"] = str(GECICI / "kok")
(GECICI / "kok").mkdir(parents=True)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)


def hata_verir(veri, parca: str):
    try:
        k.diyagram_verisi(veri)
    except ValueError as h:
        assert parca in str(h), (parca, str(h))
        return
    raise AssertionError(f"hata beklenirdi: {veri}")


def denetim():
    hata_verir("{bozuk", "JSON değil")
    hata_verir([], "nesne olmalı")
    hata_verir({"tur": "pasta", "kutular": [{"id": 1}]}, "bilinmeyen diyagram türü")
    hata_verir({"kutular": []}, "kutular boş")
    hata_verir({"kutular": [{"ad": "x"}]}, "id")
    hata_verir({"kutular": [{"id": "a"}, {"id": "a"}]}, "aynı id")
    hata_verir({"kutular": [{"id": "a"}], "baglar": [{"kaynak": "a", "hedef": "yok"}]}, "olmayan bir kutu")
    hata_verir({"kutular": [{"id": i} for i in range(151)]}, "çok kutu")
    v = k.diyagram_verisi(json.dumps({"kutular": [{"id": 1, "ad": "Bir"}], "zararli": "<x>"}))
    assert v["tur"] == "mimari" and "zararli" not in v and v["dil"] in k.DILLER, v
    print("✓ denetim")


def html():
    v = k.diyagram_verisi({"tur": "sira", "baslik": "</script><script>alert(1)</script>",
                           "kutular": [{"id": "a", "ad": "A B"}, {"id": "b"}], "baglar": [{"kaynak": "a", "hedef": "b"}]})
    h = k.diyagram_html(v)
    assert "/*VERI*/" not in h and h.count("</script>") == 1, "veri betik etiketini kapatmamalı"
    assert " " not in h
    bas = h.index("const VERI = ") + len("const VERI = ")
    son = h.index(";\n", bas)
    geri = json.loads(h[bas:son].replace("<\\/", "</"))
    assert geri["baslik"].startswith("</script>") and geri["kutular"][0]["ad"] == "A B", geri
    print("✓ HTML (betik kaçışı)")


class Oturum:
    def __init__(self):
        self.id, self.cwd, self.olaylar = "ot-1", str(GECICI / "kok"), []

    def yay(self, e):
        self.olaylar.append(e)


class Kopru:
    diyagram_goster = k.Kopru.diyagram_goster
    tasarim_goster = k.Kopru.tasarim_goster


async def arac():
    o, kp = Oturum(), Kopru()
    veri = {"tur": "akis", "kutular": [{"id": "a", "ad": "Başla"}, {"id": "b", "ad": "Bitir"}],
            "baglar": [{"kaynak": "a", "hedef": "b"}]}
    s = await kp.diyagram_goster(o, veri, "Giriş akışı", "")
    kart = [e for e in o.olaylar if e.get("ev") == "onizleme"]
    assert len(kart) == 1 and "önizleme kartı" in s["metin"], (o.olaylar, s)
    yol = Path(kart[0]["yollar"][0])
    assert yol.name == "giris-akisi.html" and yol.is_file(), yol
    assert k.teslim_yolu(yol) and k._sunulur(yol) == yol.resolve(), "dosya HTTP ile sunulabilmeli"
    vy = yol.parent / "veri" / "giris-akisi.json"
    html = yol.read_text(encoding="utf-8")
    assert '"veri/giris-akisi.json"' in html and json.loads(vy.read_text(encoding="utf-8"))["kutular"][0]["ad"] == "Başla"
    damga = yol.stat().st_mtime_ns
    veri["kutular"].append({"id": "c", "ad": "Yeni"})
    s = await kp.diyagram_goster(o, veri, "Giriş akışı", "")
    assert len([e for e in o.olaylar if e.get("ev") == "onizleme"]) == 1, "aynı ad yeni kart açmamalı"
    assert "güncellendi" in s["metin"]
    assert len(json.loads(vy.read_text(encoding="utf-8"))["kutular"]) == 3, "güncelleme veri dosyasına yazılmalı"
    assert yol.stat().st_mtime_ns == damga, "HTML değişmemeli: önizleme yeniden yüklenmesin, sayfa dönüşsün"
    await kp.diyagram_goster(o, veri, "", "ikinci")
    assert len([e for e in o.olaylar if e.get("ev") == "onizleme"]) == 2
    b = k.onizleme_bilgisi(str(yol))
    assert len(b["kardesler"]) == 2, "oturumun diyagramları önizlemede gezilebilmeli (veri klasörü sayılmaz)"
    print("✓ araç (kart, güncelleme, kardeşler)")


def mcp_tanimi():
    src = (Path(__file__).resolve().parent.parent / "atolye_kopru.py").read_text(encoding="utf-8")
    assert '"diyagram_goster": "yan_diyagram"' in src and 'if op == "yan_diyagram":' in src
    print("✓ MCP aracı bağlı")


if __name__ == "__main__":
    denetim()
    html()
    asyncio.run(arac())
    mcp_tanimi()
    print("✓ diyagram testi geçti")
