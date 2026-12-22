#!/usr/bin/env python3
"""Kullanım sınırlarının iki kaynağı (tur olayı, tam okuma) birbirini ezmesin. Ayrı ATOLYE_EV ile.

Kullanım: python kopru/test/kota_test.py
"""
from __future__ import annotations

import importlib.util
import json
import os
import tempfile
import time
from pathlib import Path

GECICI = Path(tempfile.mkdtemp(prefix="atolye-kota-"))
os.environ.update(ATOLYE_EV=str(GECICI / "ev"), ATOLYE_KOK=str(GECICI / "kok"), HOME=str(GECICI))
(GECICI / "kok").mkdir(parents=True)
(GECICI / "ev").mkdir(parents=True)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)


def main():
    simdi = time.time()
    H, B = int(simdi + 86400), int(simdi + 7200)

    def w(ad, kul, sifir):
        return {"ad": ad, "kullanim": kul, "sifirlanma": sifir}

    tam = [w("5 saat", 59, B), w("hafta", 79, H), w("hafta · Fable", 0, H)]
    olay = [w("5 saat", 60, B + 40), w("hafta", 78, H - 60)]
    b = k.kota_birlestir(tam, olay, False, simdi)
    assert [(x["ad"], x["kullanim"]) for x in b] == [("5 saat", 60), ("hafta", 79), ("hafta · Fable", 0)], b
    # tam okuma: artık olmayan pencere kalkar; yuvarlama farkı geri gitmez
    b = k.kota_birlestir(b, [w("5 saat", 59, B), w("hafta", 80, H)], True, simdi)
    assert [(x["ad"], x["kullanim"]) for x in b] == [("5 saat", 60), ("hafta", 80)], b
    # sıfırlandı (yeni pencere) ya da sağlayıcı sınırı geri aldı: düşen değer geçerli
    assert k.kota_birlestir([w("5 saat", 2, B)], [w("5 saat", 1, B + 18000)], False, simdi)[0]["kullanim"] == 1
    assert k.kota_birlestir([w("hafta", 80, H)], [w("hafta", 10, H)], False, simdi)[0]["kullanim"] == 10
    # süresi geçmiş pencere olayla taşınmaz; sıfırlanma zamanı gelmediyse eskisi durur
    assert len(k.kota_birlestir([w("hafta · X", 5, int(simdi - 5))], olay, False, simdi)) == 2
    assert k.kota_birlestir([w("hafta", 5, H)], [w("hafta", 6, None)], False, simdi)[0]["sifirlanma"] == H

    # Codex: ayrı sınırı olan model ana sınırın üstüne yazmaz
    p = {"primary": {"usedPercent": 3.4, "windowDurationMins": 300, "resetsAt": B}}
    assert k.codex_kota_pencereleri({"limitId": "codex", **p})[0]["ad"] == "5 saat"
    assert k.codex_kota_pencereleri({"limitId": "spark", "limitName": "Spark", **p})[0]["ad"] == "5 saat · Spark"

    # hesap: karması yazılır, kendisi yazılmaz; hesap değişince eski değerler karışmaz
    def hesap(u):
        (GECICI / ".claude.json").write_text(json.dumps({"oauthAccount": {"accountUuid": u, "organizationUuid": "o"}}))
    assert k.kota_hesabi("claude") is None
    hesap("gizli-kimlik")
    kopru = k.Kopru.__new__(k.Kopru)
    kopru.kotalar, olaylar = {}, []
    kopru.yayinla, kopru._kota_bildirimi = olaylar.append, lambda *a: None
    kopru.kota_ver("claude", [dict(x) for x in tam], tam=True)
    kopru.kota_ver("claude", [dict(x) for x in olay])
    assert [x["kullanim"] for x in kopru.kotalar["claude"]] == [60, 79, 0]
    h = {x["hesap"] for x in kopru.kotalar["claude"]}
    assert len(h) == 1 and "gizli" not in (GECICI / "ev" / "kotalar.json").read_text()
    assert olaylar[-1]["pencereler"] == kopru.kotalar["claude"], "olay da birleşik değeri taşır"
    hesap("baska")
    kopru.kota_ver("claude", [w("hafta", 78, H)])
    assert [(x["ad"], x["kullanim"]) for x in kopru.kotalar["claude"]] == [("hafta", 78)]
    print("tamam")


if __name__ == "__main__":
    main()
