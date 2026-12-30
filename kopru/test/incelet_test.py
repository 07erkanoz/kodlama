#!/usr/bin/env python3
"""Düğmeyle inceletme: istenen ajan inceler, sohbetin otomatik inceleme ayarı değişmez; inceleyen başlayamazsa ya da
hata verirse kartta bir kez söylenir ve başka bir ajanla yeniden inceletilebilir. Sahte ajanlar; ağ yok.
Kullanım: python kopru/test/incelet_test.py"""
from __future__ import annotations

import asyncio
import os
import subprocess
import sys
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-incelet-")).resolve()
(G / "ev/kayit").mkdir(parents=True)
(G / "kok/p").mkdir(parents=True)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402

P = G / "kok/p"
ACILAN: list[tuple[str, str | None, str | None]] = []
SURSUN = asyncio.Event()  # kapalıyken inceleyen raporunu yazmaz


async def bekle(sart, sure=30):
    for _ in range(int(sure / .02)):
        if sart():
            return
        await asyncio.sleep(.02)
    raise AssertionError("beklenen olmadı")


class Sahte(k.ClaudeOturum):
    async def gonder(self, metin, ekler):
        ACILAN.append((self.ajan, self.model, self.mod))
        if self.ajan == "codex":
            raise RuntimeError("codex: giriş yok")
        self.durum_ver("calisiyor")
        asyncio.get_running_loop().call_soon(lambda: asyncio.ensure_future(self.bitir()))

    async def bitir(self):
        await SURSUN.wait()
        self.son_cevap = "" if self.ajan == "opencode" else "KARAR: ONAY\nÖZET: iyi"
        await self.tur_bitir()
        self.yay({"ev": "bitti", "hata": "abonelik bitti" if self.ajan == "opencode" else None})
        self.durum_ver("bos")


async def ana():
    SURSUN.set()
    k.SURUCULER.update({a: Sahte for a in k.SURUCULER})
    git = lambda *a: subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *a], cwd=P, check=True,
                                    capture_output=True)
    git("init", "-q")
    (P / "a.py").write_text("1\n")
    git("add", "-A")
    git("commit", "-qm", "ilk")
    (P / "a.py").write_text("2\n")
    kp = k.Kopru("t")
    olaylar = []
    asil = kp.yayinla
    kp.yayinla = lambda e: (olaylar.append(e), asil(e))
    o = kp.oturumlar[(await kp.istek(None, {"op": "oturum_ac", "ajan": "claude", "cwd": str(P)}))["oturum"]["id"]]

    async def incelet(ajan):
        n = len(olaylar)
        await kp.istek(object(), {"op": "incelet", "oturum": o.id, "inceleme": {"ajan": ajan, "bicim": "oto", "tur": 3}})
        await bekle(lambda: any(e.get("ev") == "inceleme" and e["durum"] in ("rapor", "hata") for e in olaylar[n:])
                    and not kp.inceleme_suruyor(o))
        await asyncio.sleep(.3)  # ikinci bir hata kartı gelirse görülsün
        return [(e["durum"], e["ajan"], e.get("hata") or "") for e in olaylar[n:] if e.get("ev") == "inceleme"]
    # her ajan inceleyebilir; kendisi de (ayrı, temiz oturum)
    for ajan in ("agy", "claude", "gemini"):
        r = await incelet(ajan)
        assert [x[:2] for x in r[:2]] == [("basladi", ajan), ("rapor", ajan)], r
        assert ACILAN[-1] == (ajan, None, "inceleme") and kp.oturumlar[o.inceleyen] is not o
    assert o.inceleme is None  # düğme otomatik incelemeyi açmaz
    # başlayamayan ve hata veren inceleyen: kart bir kez kapanır, sonraki ajan yine inceler
    for ajan, neden in (("codex", "giriş yok"), ("opencode", "abonelik bitti")):
        r = await incelet(ajan)
        assert [x[0] for x in r] == ["basladi", "hata"] and neden in r[1][2], r
    assert [x[0] for x in await incelet("agy")][:2] == ["basladi", "rapor"]
    # yapılamayan inceleme düzeltme hakkından düşmez; düğmeyle her inceleme yeni, temiz bir oturumda
    n = o._inc_sayac
    await incelet("codex")
    assert o._inc_sayac == n
    await incelet("agy")
    ilk = o.inceleyen
    await incelet("agy")
    assert o._inc_sayac == n + 2 and o.inceleyen != ilk and ilk not in kp.oturumlar
    # çift dokunuş: biri inceler, öteki açıkça reddedilir; ikinci kart çıkmaz
    n = len(olaylar)
    SURSUN.clear()
    m = {"op": "incelet", "oturum": o.id, "inceleme": {"ajan": "claude"}}
    r = await asyncio.gather(kp.istek(object(), dict(m)), kp.istek(object(), dict(m)), return_exceptions=True)
    assert sorted(isinstance(x, RuntimeError) for x in r) == [False, True], r
    SURSUN.set()
    await bekle(lambda: not kp.inceleme_suruyor(o))
    assert [e["durum"] for e in olaylar[n:] if e.get("ev") == "inceleme"].count("basladi") == 1
    assert not kp.inceleme_suruyor(o)
    # biten incelemenin raporu karta yazılana kadar yenisi başlamaz
    r = kp.oturumlar[o.inceleyen]
    r._inc_ayar = {"sayi": 1}
    kp.yayinla({"ev": "bitti", "oturum": r.id, "hata": None})
    assert r.durum == "bos" and kp.inceleme_suruyor(o)
    await bekle(lambda: not kp.inceleme_suruyor(o))
    # ajanın kendi istediği incelemeden sonraki düzeltmeler de düğmenin farkında olsun
    o._inc_son, o._inc_arac_son = {"fark": "eski", "dosyalar": []}, {"karar": "onay", "acik": 0, "notlar": 0,
                                                                     "ajan": "agy", "model": None, "sayi": 1, "ust": 3}
    await kp.tur_incele(o, {"hata": None})
    assert o._inc_son is None
    # yeni tur başlayınca eski fark incelenmez
    o._inc_son = {"fark": "eski", "dosyalar": []}
    o.tur_basi()
    assert o._inc_son is None
    # hatayı turunun sonu da bildirirse ikinci kart çıkmaz
    r = kp.oturumlar[o.inceleyen]
    r._inc_ayar = {"sayi": 1}
    n = len(olaylar)
    for _ in range(2):
        await kp.inceleme_bitti(r, {"hata": "x"})
    assert len([e for e in olaylar[n:] if e.get("ev") == "inceleme"]) == 1
    # ajan söylenmezse (eski uygulama): girişi olmayan ya da kurulu olmayan seçilmez
    kurulu, girisli = {"claude", "codex", "agy"}, {"claude", "agy", "opencode"}
    k.shutil.which, k.giris_var = (lambda a: a if a in kurulu else None), girisli.__contains__
    kp.giris_sorunlari.clear()
    assert [kp.inceleyen_sec(a) for a in ("claude", "codex")] == ["agy", "claude"]
    kp.giris_sorunlari["agy"] = ("süresi doldu", 0)
    assert kp.inceleyen_sec("claude") == "claude"
    print("incelet: tamam")


asyncio.run(ana())
