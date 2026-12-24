#!/usr/bin/env python3
"""İnceleme kartının "düzelttir" düğmesi: önemli bulgu yoksa notlar gider. Ayrı ATOLYE_EV; gerçek ajan yok.

Kullanım: python kopru/test/inceleme_ilet_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import os
import shutil
import tempfile
from pathlib import Path
from types import SimpleNamespace

G = Path(tempfile.mkdtemp(prefix="atolye-inceleme-"))
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
YOL = Path(__file__).resolve().parent.parent / "atolye_kopru.py"
spec = importlib.util.spec_from_file_location("atolye_kopru", YOL)
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)


def bulgu(onem, baslik):
    return {"onem": onem, "baslik": baslik, "ayrinti": "", "dosya": "a.dart", "satir": 1, "metin": baslik}


async def ilet(bulgular, kayittan=False, plan=False, **kw):
    """Yazana giden metin."""
    giden = []

    async def istek(ws, m):
        giden.append(m["metin"])
    kopru = SimpleNamespace(istek=istek, gecmis=lambda oid, n: [
        {"ev": "inceleme", "durum": "rapor", "ajan": "codex", "karar": "onay", "ozet": "", "bulgular": bulgular,
         "rapor": "yeni", **({"plan": True} if plan else {})}])
    o = SimpleNamespace(id="o1", durum="bosta", k=kopru, yay=lambda *a, **b: None)
    if not kayittan:
        o._inc_son_rapor = {"rapor": {"karar": "onay", "ozet": "", "bulgular": bulgular}, "ajan": "codex",
                            "sayi": 2, "ust": 3, "iletildi": False, "plan": plan, "kimlik": "yeni"}
    await k.Kopru.inceleme_ilet(kopru, o, **kw)
    return giden[0]


async def ana():
    onemli, nota = bulgu("onemli", "çöküyor"), bulgu("not", "ad yanlış")
    for kayittan in (False, True):  # köprü yeniden başladıysa rapor kayıttan okunur
        assert "[not] a.dart:1 — ad yanlış" in await ilet([nota], kayittan)
    m = await ilet([onemli, nota])
    assert "çöküyor" in m and "ad yanlış" not in m, m  # kendiliğinden döngü: yalnız önemliler
    m = await ilet([onemli, nota], notlar=True)
    assert "çöküyor" in m and "ad yanlış" in m, m  # düğme: karttakilerin hepsi
    for kayittan in (False, True):
        assert "planı güncelle" in (await ilet([nota], kayittan, plan=True)).lower()
        assert await ilet([nota], kayittan, rapor="yeni")
        # başka cihazda yenisi yapıldıysa eski kartın düğmesi yenisini göndermez
        for kw in ({"bulgular": []}, {"bulgular": [nota], "rapor": "eski"}):
            try:
                await ilet(kayittan=kayittan, **kw)
            except ValueError:
                continue
            raise SystemExit(f"iletilmemeliydi: {kw}")

try:
    asyncio.run(ana())
    print("tamam")
finally:
    shutil.rmtree(G, ignore_errors=True)
