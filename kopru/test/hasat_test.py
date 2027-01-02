#!/usr/bin/env python3
"""Kota hasadı: fırsat kararı (haftalık / 5 saatlik pencere, eşikler, dolu pencere, agy aileleri), kuyrukta
hasat görevinin yalnız fırsatta başlaması. Ayrı ATOLYE_EV ile çalışır, ajan çalıştırmaz.

Kullanım: python kopru/test/hasat_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import os
import tempfile
import time
from pathlib import Path

GECICI = Path(tempfile.mkdtemp(prefix="atolye-hasat-"))
os.environ["ATOLYE_EV"] = str(GECICI / "ev")
os.environ["ATOLYE_KOK"] = str(GECICI / "kok")
(GECICI / "kok").mkdir(parents=True)
(GECICI / "ev").mkdir(parents=True)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
A = dict(k.HASAT_VARSAYILAN)
T = 1_800_000_000
S = 3600


def w(ad, kullanim, saat):
    return {"ad": ad, "kullanim": kullanim, "sifirlanma": T + int(saat * S) if saat is not None else None}


def main():
    f = k.hasat_firsati
    # haftalık: 18 saatte sıfırlanacak, %33 boş → fırsat
    r = f([w("5 saat", 31, 2), w("hafta", 67, 18)], A, T)
    assert r and r["pencere"] == "hafta" and r["bos"] == 33 and r["kalan"] == 18 * S, r
    assert f([w("5 saat", 31, 2), w("hafta", 67, 30)], A, T) is None, "24 saatten uzak"
    assert f([w("5 saat", 31, 2), w("hafta", 90, 5)], A, T) is None, "boş kısım %15'ten az"
    assert f([w("5 saat", 100, 2), w("hafta", 50, 5)], A, T) is None, "dolu pencere"
    assert f([w("5 saat", 96, 2), w("hafta", 50, 5)], A, T) is None, "5 saatlik neredeyse dolu"
    assert f([w("5 saat", 10, 1), w("hafta", 50, 100)], A, T) is None, "5 saatlik varsayılanda kapalı"
    assert f([w("hafta", 50, -1)], A, T) is None and f([w("hafta", 50, None)], A, T) is None
    assert f([], A, T) is None and f(None, A, T) is None
    # 5 saatlik açıkken: haftalık tavanın altındaysa
    B = {**A, "bes_saat": True}
    r = f([w("5 saat", 20, 1), w("hafta", 50, 100)], B, T)
    assert r and r["pencere"] == "5 saat" and r["bos"] == 80, r
    assert f([w("5 saat", 20, 1), w("hafta", 80, 100)], B, T) is None, "haftalık tavan"
    assert f([w("5 saat", 20, 3), w("hafta", 50, 100)], B, T) is None, "90 dk'dan uzak"
    # ikisi de uygunsa en yakın sıfırlanan
    r = f([w("5 saat", 20, 1), w("hafta", 50, 10)], B, T)
    assert r["pencere"] == "5 saat", r
    # agy: aileler ayrı; Gemini'nin 5 saatliği dolmak üzereyken Gemini haftalığı hasat edilmez, Claude/GPT edilir
    agy = [w("5 saat · Gemini", 97, 1), w("hafta · Gemini", 40, 10),
           w("5 saat · Claude/GPT", 0, None), w("hafta · Claude/GPT", 30, 20)]
    r = f(agy, A, T)
    assert r and r["pencere"] == "hafta · Claude/GPT", r
    assert k.sure_metni(18 * S) == "18 saat" and k.sure_metni(2 * S + 600) == "2 saat 10 dk" and k.sure_metni(30) == "1 dk"

    # ayar: kaydet/oku, sınırlar
    kp = k.Kopru.__new__(k.Kopru)
    kp.kotalar = {}
    kp.yayinla = lambda *a, **kw: None
    sonuc = asyncio.run(kp.kuyruk_islem("hasat_ayar", {"hafta_saat": 500, "hafta_bos": 0, "bes_saat": 1}))
    assert sonuc["hasat"]["hafta_saat"] == 168 and sonuc["hasat"]["hafta_bos"] == 1 and sonuc["hasat"]["bes_saat"] is True
    (k.EV / "hasat.json").unlink()

    # kuyruk: hasat görevi fırsat yokken başlamaz, fırsatta başlar; normal görev hep başlar
    baslayan = []

    async def istek(_ws, m):
        if m["op"] == "oturum_ac":
            baslayan.append(m["ajan"])
            return {"oturum": {"id": f"o{len(baslayan)}"}}
        return {}

    async def bildir(*a, **kw):
        return False
    kp.istek, kp.bildir, kp.oturumlar = istek, bildir, {}
    kp._kuyruk_baslayan, kp._kuyruk_isleri = set(), set()
    asyncio.run(kp.kuyruk_islem("kuyruk_ekle", {"ajan": "claude", "metin": "hasat işi", "hasat": True,
                                                  "yedek_ajan": "codex"}))
    simdi = time.time()
    kp.kotalar = {"claude": [{"ad": "hafta", "kullanim": 50, "sifirlanma": simdi + 100 * S, "okundu": simdi}],
                  "codex": [{"ad": "hafta", "kullanim": 50, "sifirlanma": simdi + 100 * S, "okundu": simdi}]}
    asyncio.run(kp._kuyruk_adim())
    g = kp.kuyruk()["gorevler"][0]
    assert not baslayan and g["durum"] == "bekliyor" and g["not"] == "hasat", g
    # eski kota bilgisiyle karar verilmez
    kp.kotalar["codex"] = [{"ad": "hafta", "kullanim": 50, "sifirlanma": simdi + 5 * S, "okundu": simdi - 2 * S}]
    asyncio.run(kp._kuyruk_adim())
    assert not baslayan
    # yedek ajanın (Codex) haftalığı 5 saatte sıfırlanacak: ona devredilir
    kp.kotalar["codex"][0]["okundu"] = simdi
    asyncio.run(kp._kuyruk_adim())
    g = kp.kuyruk()["gorevler"][0]
    assert baslayan == ["codex"] and g["durum"] == "calisiyor" and g.get("devredildi"), (baslayan, g)
    assert g["hasat_firsat"]["pencere"] == "hafta"
    l = asyncio.run(kp.kuyruk_islem("kuyruk_listesi", {}))
    assert "codex" in l["firsatlar"] and "claude" not in l["firsatlar"], l["firsatlar"]
    print("✓ hasat testi geçti")


if __name__ == "__main__":
    main()
