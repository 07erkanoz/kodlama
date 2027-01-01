#!/usr/bin/env python3
"""Öteki makinede yan oturum: iki gerçek köprü süreci, gerçek MCP aktarıcısı, sahte "claude". Bir makinedeki ajan
ötekinde iş başlatır, izler, düzeltir, durdurur; rapor geri gelir. Kapalı makine, kaybolan cevap ve sınırlar.

Kullanım: python kopru/test/komsu_is_test.py
"""
from __future__ import annotations

import asyncio
import json
import os
import shutil
import sys
from pathlib import Path

from websockets.asyncio.client import connect

from komsu_test import G, SAHTE, Hat, Makine


async def main():
    (G / "bin/claude").write_text(SAHTE)
    (G / "bin/claude").chmod(0o755)
    a, b = Makine("ofis"), Makine("evpc")
    hat = Hat(b.port)
    (b.g / "kok/baska").mkdir()
    sira = 0

    async def arac(s, ad, **p) -> str:
        """Ajan [s] sohbetinde aracı çağırır; aracın cevabı."""
        nonlocal sira
        sira += 1
        im = f"{sira:07d}"
        await a.iste("gonder", oturum=s, metin=f"ARAC {ad} " + json.dumps({**p, "z": im}))
        return (await a.bekle(s, f'SONUC{im}"')).split(" ", 1)[1]

    async def uyandir():
        await a.iste("komsu_tasiyici", hedefler={bb["kimlik"]: "?"})
        await a.iste("komsu_tasiyici", hedefler={})

    async def bosalsin(n=0):
        for _ in range(100):
            if (await a.iste("komsu_bilgi"))["bekleyen"] == n:
                return
            await asyncio.sleep(0.1)
        raise AssertionError((await a.iste("komsu_bilgi"))["bekleyen"])

    async def evdekiler():
        return [o for o in (await b.iste("oturumlar"))["oturumlar"] if o.get("ana_oturum")]

    try:
        for m in (a, b):
            m.ac()
        await asyncio.gather(a.baglan(), b.baglan())
        await hat.ac()
        ba, bb = await a.iste("komsu_bilgi"), await b.iste("komsu_bilgi")
        s = await a.sohbet("ana is")
        await a.bekle(s, "GELEN")
        assert "yok (Atölye" in await arac(s, "oturum_baslat", gorev="x", makine="evpc"), "tanışmadan önce"

        for x, bx, y, by, port in ((a, ba, b, bb, hat.port), (b, bb, a, ba, a.port)):
            t = (await y.iste("komsu_anahtar", kimlik=bx["kimlik"], ad=x.ad))["token"]
            await x.iste("komsu_ekle", kimlik=by["kimlik"], ad=y.ad, token=t, ts="127.0.0.1", port=port, adresler=[])
        ek = "@" + bb["kimlik"][:8]

        # --- iş orada, aynı adlı projede, istenen modelle yapılır; raporu gelir
        r = json.loads(await arac(s, "oturum_baslat", gorev="derle\nsonra dene", makine="EVPC", model="haiku", baslik="Derleme"))
        assert r["id"].endswith(ek) and r["makine"] == "evpc" and r["klasor"] == str((b.g / "kok/proje").resolve()), r
        y = await a.bekle(s, "OGRENDIM")
        assert f"YAPILDI<derle> {(b.g / 'kok/proje').resolve()} haiku" in y and r["id"] in y and "Derleme" in y, y
        o, = await evdekiler()
        assert o["ana_oturum"] == f"{s}@{ba['kimlik']}" and o["ana_baslik"].endswith(" · ofis"), o
        assert not [x for x in (await a.iste("oturumlar"))["oturumlar"] if x.get("ana_oturum")], "burada açılmaz"

        # --- listede görünür; durumu okunur; düzeltme yazılır, ikinci rapor gelir
        l = json.loads(await arac(s, "oturumlar"))
        assert l["makineler"] == ["evpc"] and [(x["id"], x["makine"], x["durum"]) for x in l["oturumlar"]] == [
            (r["id"], "evpc", "bos")], l
        d = json.loads(await arac(s, "oturum_durumu", oturum=r["id"]))
        assert "YAPILDI<derle>" in d["son_yanit"] and (d["id"], d["makine"]) == (r["id"], "evpc"), d
        await arac(s, "oturuma_yaz", oturum=r["id"], metin="bir de sunu duzelt")
        assert r["id"] in await a.bekle(s, "GELEN bir de sunu duzelt")
        await arac(s, "oturumu_durdur", oturum=r["id"])

        # --- yalnız işi veren sohbet yönetir
        s2 = await a.sohbet("baska sohbet")
        await a.bekle(s2, "GELEN")
        assert "böyle bir yan oturum yok" in await arac(s2, "oturum_durumu", oturum=r["id"])
        assert json.loads(await arac(s2, "oturumlar"))["oturumlar"] == []

        # --- proje seçimi, yanlış ad, modeller
        r2 = json.loads(await arac(s2, "oturum_baslat", gorev="baskasi", makine="evpc", proje="Baska"))
        assert r2["klasor"] == str((b.g / "kok/baska").resolve()), r2
        await a.bekle(s2, "YAPILDI<baskasi>")
        y = await arac(s2, "oturum_baslat", gorev="x", makine="evpc", proje="olmayan")
        assert "olmayan" in y and "baska" in y and "proje" in y, y
        y = await arac(s2, "oturum_baslat", gorev="x", makine="salon")
        assert "salon" in y and "öteki makineler: evpc" in y, y
        m = json.loads(await arac(s2, "ajan_modelleri", ajan="claude", makine="evpc"))
        assert m["modeller"] and set(m["projeler"]) == {"proje", "baska"}, m
        assert "makine" not in json.loads(await arac(s2, "oturum_baslat", gorev="burada", makine=ba["ad"])), "bu makine"
        await a.bekle(s2, "YAPILDI<burada>")

        # --- aynı makinede: düzeltmeler de ulaşır (aktarıcının her isteği aynı numarayı taşır)
        r = json.loads(await arac(s2, "oturum_baslat", gorev="yakindaki"))
        await a.bekle(s2, "YAPILDI<yakindaki>")
        for x in ("ilk duzeltme", "ikinci duzeltme"):
            await arac(s2, "oturuma_yaz", oturum=r["id"], metin=x)
            await a.bekle(r["id"], "GELEN " + x)
            await a.bekle(s2, "GELEN " + x)

        # --- cevap yolda kayboldu: iş yine bir kez başlar
        hat.kes, once = 1, len(await evdekiler())
        r = json.loads(await arac(s, "oturum_baslat", gorev="tek sefer", makine="evpc"))
        assert "sırada" in r["durum"] and hat.kesilen == 1, r
        await a.iste("komsu_tasiyici", hedefler={bb["kimlik"]: "?"})  # döngüyü uyandırır
        await a.iste("komsu_tasiyici", hedefler={})
        await a.bekle(s, "YAPILDI<tek sefer>")
        for _ in range(50):
            if not (await a.iste("komsu_bilgi"))["bekleyen"]:
                break
            await asyncio.sleep(0.1)
        await asyncio.sleep(1)
        assert len(await evdekiler()) == once + 1
        assert sum("YAPILDI<tek sefer>" in x for x in a.metinler(s)) == 1

        # --- makine kapalı: iş sırada bekler, vazgeçilen çıkar, açılınca kalan başlar
        await b.ayril()
        await asyncio.to_thread(b.kapat)
        r = json.loads(await arac(s, "oturum_baslat", gorev="yavas kapaliyken", makine="evpc"))
        v = json.loads(await arac(s, "oturum_baslat", gorev="vazgecildi", makine="evpc"))
        assert "sırada" in r["durum"] and "sırada" in v["durum"], (r, v)
        assert "bekliyor" in await arac(s, "oturum_durumu", oturum=r["id"])
        assert "bekliyor" not in await arac(s2, "oturum_durumu", oturum=r["id"]), "sıradakini de yalnız veren görür"
        await arac(s2, "oturumu_durdur", oturum=r["id"])
        await arac(s, "oturuma_yaz", oturum=r["id"], metin="ardindan bu")
        l = json.loads(await arac(s, "oturumlar"))
        assert {r["id"], v["id"]} == {x["id"] for x in l["oturumlar"]} and l["ulasilamayan_makineler"] == ["evpc"], l
        await arac(s, "oturumu_durdur", oturum=v["id"])
        assert (await a.iste("komsu_bilgi"))["bekleyen"] == 3  # iş, ardından yazılan, s2'nin (orada reddedilecek) durdurması
        b.ac()
        await b.baglan()
        await a.iste("komsu_tasiyici", hedefler={bb["kimlik"]: "?"})
        await a.iste("komsu_tasiyici", hedefler={})
        await a.bekle(s, "YAPILDI<yavas kapaliyken>")
        await a.bekle(s, "GELEN ardindan bu")  # iş sürerken geldi: turu bitince verilir
        await bosalsin()
        assert not any("başlatılamadı" in x or "çalışıyor" in x for x in a.metinler(s)), a.metinler(s)
        assert not any("YAPILDI<vazgecildi>" in x for x in a.metinler(s))
        assert not [o for o in await evdekiler() if o["baslik"] == "vazgecildi"]

        # --- iş başladı, cevabı kayboldu, hat gitti: durdurma sırada bekler ve orada durdurur
        for tur in range(2):
            hat.kes = 1
            r = json.loads(await arac(s, "oturum_baslat", gorev="durdurulana kadar", makine="evpc"))
            assert "sırada" in r["durum"], r
            if tur:  # kuyruk işi yeniden gönderip cevabını aldıktan sonra hat gider
                await bosalsin()
            hat.kapali = True
            assert "durdurma sırada" in await arac(s, "oturumu_durdur", oturum=r["id"])
            assert (await a.iste("komsu_bilgi"))["bekleyen"] == 1

            async def hal():
                return next(o["durum"] for o in await evdekiler() if o["id"] == r["id"].partition("@")[0])
            assert await hal() == "calisiyor"
            hat.kapali = False
            await uyandir()
            await bosalsin()
            for _ in range(100):
                if await hal() != "calisiyor":
                    break
                await asyncio.sleep(0.1)
            assert await hal() != "calisiyor"

        # --- durdurma işin isteğinden önce varırsa iş hiç başlamaz
        jeton = (await b.iste("komsu_anahtar", kimlik="c" * 32, ad="salon"))["token"]

        async def komsudan(no, **istek):
            async with connect(f"ws://127.0.0.1:{b.port}") as w:
                await w.send(json.dumps({"no": 1, "op": "hello", "token": jeton, "abone": False}))
                await w.recv()
                await w.send(json.dumps({"no": 2, "op": "komsu_istek", "istek": {"is": "yan", "ana": "x", "no": no, **istek}}))
                return json.loads(await w.recv())
        n, oid = len(await evdekiler()), "ab" * 6
        assert "hata" in await komsudan("1", op="yan_durdur", oturum=oid)
        y = await komsudan("2", op="yan_ac", oturum=oid, ajan="claude", gorev="gec kalan", proje="proje")
        assert "durduruldu" in y.get("hata", ""), y
        assert len(await evdekiler()) == n
        y = await komsudan("3", op="yan_ac", oturum="cd" * 6, ajan="claude", gorev="yeni", proje="proje")
        assert y["sonuc"]["id"] == "cd" * 6, y
        await b.bekle("cd" * 6, "YAPILDI<yeni>")
        await komsudan("4", op="yan_durdur", oturum="cd" * 6, vazgecilen=["5"])
        assert (await komsudan("5", op="yan_yaz", oturum="cd" * 6, metin="gec kalan yazi"))["sonuc"] == {"tekrar": True}
        assert "hata" not in await komsudan("6", op="yan_yaz", oturum="cd" * 6, metin="sonraki yazi")
        await b.bekle("cd" * 6, "GELEN sonraki yazi")
        assert not [x for x in b.metinler("cd" * 6) if "gec kalan" in x]

        # --- karşısı kapattıysa iş verilemez
        await b.iste("komsu_ayar", acik=False)
        assert "kapalı" in await arac(s, "oturum_baslat", gorev="x", makine="evpc")
    finally:
        for m in (a, b):
            if m.p and m.p.poll() is None:
                await asyncio.to_thread(m.kapat)


async def vazgecilen():
    """Kutu boşalırken, öncekinin cevabı beklenirken vazgeçilen iş gönderilmez."""
    os.environ.update(ATOLYE_EV=str(G / "tek"), ATOLYE_KOK=str(G / "tek"), HOME=str(G / "tek"), ATOLYE_KIMLIK_YOK="1")
    (G / "tek").mkdir()
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    import atolye_kopru as k
    ko, giden = k.Kopru("t").komsu, []
    for op in ("ilk", "ikinci", "son"):
        ko.kutu.append({"hedef": "x", "zaman": k.simdi(), "istek": {"is": "yan", "op": op, "no": op}})

    async def iste(hedef, istek, sure):
        giden.append(istek["op"])
        ko.kutu = [x for x in ko.kutu if x["istek"]["op"] != "ikinci"]
        return {}
    ko.iste = iste
    assert await ko.bosalt() and giden == ["ilk", "son"] and not ko.kutu, giden


if __name__ == "__main__":
    try:
        asyncio.run(vazgecilen())
        asyncio.run(main())
        print("✓ öteki makinede yan oturum testi geçti")
    finally:
        shutil.rmtree(G, ignore_errors=True)
