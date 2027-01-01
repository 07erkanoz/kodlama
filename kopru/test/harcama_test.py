#!/usr/bin/env python3
"""İnceleme sınırı raporla sıfırlanmaz, aynı fark ikinci kez incelenmez; Yankı aynı işi iki kez başlatmaz; harcama
ait olduğu işte toplanır, bilinmeyen sıfır sayılmaz. Sahte ajan; gerçek ajan ve ağ yok.
Kullanım: python kopru/test/harcama_test.py"""
from __future__ import annotations

import asyncio
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-harcama-"))
(G / "ev/kayit").mkdir(parents=True)
(G / "kok/p").mkdir(parents=True)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402

P = G / "kok/p"
GIDEN: list[tuple[str, str]] = []


class Sahte(k.ClaudeOturum):
    async def gonder(self, metin, ekler):
        GIDEN.append((self.id, metin))
        self.tur_basi()
        self.durum_ver("calisiyor")
        if self.incelenen:
            asyncio.get_running_loop().call_soon(lambda: asyncio.ensure_future(self.bitir(
                "KARAR: DÜZELT\nÖZET: x\n- [ÖNEMLİ] a.py:1 | hata\n  Ayrıntı: y")))

    async def bitir(self, metin="tamam", hata=None, **ek):
        if self.durum != "calisiyor":
            return
        self.son_cevap = metin
        self.yay({"ev": "metin", "metin": metin})
        await self.tur_bitir()
        self.yay({"ev": "bitti", "hata": hata, **ek})
        self.durum_ver("bos")


k.SURUCULER.update(claude=Sahte, codex=Sahte)


async def bekle(sart, sure=10):
    bitis = time.monotonic() + sure
    while not sart():
        assert time.monotonic() < bitis, "beklenen olmadı"
        await asyncio.sleep(0.02)


async def inceleme(kp):
    git = lambda *a: subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *a], cwd=P, check=True,
                                    capture_output=True)
    git("init", "-q")
    (P / "a.py").write_text("1\n")
    git("add", "-A")
    git("commit", "-qm", "ilk")
    o = kp.oturumlar[(await kp.istek(None, {"op": "oturum_ac", "ajan": "claude", "cwd": str(P)}))["oturum"]["id"]]
    o.inceleme = {"ajan": "codex", "bicim": "rapor", "tur": 2}
    ws = object()
    incelenen = lambda: sum(1 for i, m in GIDEN if i == o.inceleyen)

    async def tur(metin, yaz, **ek):
        await kp.istek(ek.pop("ws", None), {"op": "gonder", "oturum": o.id, "metin": metin, **ek})
        assert o._inc_once is not None and o._inc_once.done(), "önceki hâl ajan başlamadan alınır"
        if yaz:
            (P / "a.py").write_text(yaz)
        n = incelenen()
        await o.bitir()
        await asyncio.sleep(.6)
        await bekle(lambda: not kp.inceleme_suruyor(o))  # raporu da işlenmiş olsun
        return incelenen() - n
    assert await tur("HEDEF", "2\n", ws=ws) == 1 and o._inc_sayac == 1
    # yan oturumun raporu: sayaç ve kullanıcının isteği korunur; sınırda durur
    yan = Sahte(kp, {"id": "yan1", "ajan": "claude", "cwd": str(P), "ana_oturum": o.id, "baslik": "yan"})
    kp.oturumlar["yan1"] = yan
    yan.bildirilen = {str(P / "a.py")}
    uzun = "bas " + "u" * 20000 + " ORTA " + "u" * 15000 + " SON"
    yan.yay({"ev": "metin", "metin": uzun})
    rapor = kp.yan_raporu(yan)
    assert uzun in rapor and "a.py" in rapor and "yan1" not in rapor, "rapor kırpılmadan, bir kerede gider"
    yan.durum = "calisiyor"
    assert len((await kp.yan_yap(o.id, {"op": "yan_durum", "oturum": "yan1"}))["son_yanit"]) == 1500
    yan.durum = "bos"
    assert (await kp.yan_yap(o.id, {"op": "yan_durum", "oturum": "yan1"}))["son_yanit"] == uzun
    yan.son_cevap = "u" * 50000 + "SON"
    tasan = kp.yan_raporu(yan)
    assert len(tasan) < 40500 and "SON" in tasan and "yan1" in tasan, "taşkın çıktı kısalır"
    o.raporlar = [rapor]
    await kp.raporlari_ilet(o)
    assert o._inc_sayac == 1 and o._inc_istek == "HEDEF" and GIDEN[-1][0] == o.id
    (P / "a.py").write_text("3\n")
    await o.bitir()
    await bekle(lambda: o._inc_sayac == 2)
    await bekle(lambda: kp.oturumlar[o.inceleyen].durum == "bos")
    assert "HEDEF" in [m for i, m in GIDEN if i == o.inceleyen][-1]
    assert await tur("rapor", "4\n", _rapor=True) == 0 and o._inc_sayac == 2, "sınır raporla aşılmaz"
    # kullanıcı yazınca baştan; aynı fark ikinci kez incelenmez
    (P / "a.py").write_text("1\n")
    assert await tur("yeni iş", "5\n", ws=ws) == 1 and o._inc_sayac == 1
    (P / "a.py").write_text("1\n")
    assert await tur("yine", "5\n", ws=ws) == 0
    # başka sohbetin verdiği iş yenidir
    o.raporlar = [{"metin": "şunu yap", "kimden": "yan1", "cevap": True, "zincir": 1}]
    o._inc_sayac = 2
    await kp.raporlari_ilet(o)
    assert o._inc_sayac == 0 and o._inc_istek == "şunu yap"
    await o.bitir()
    await asyncio.sleep(.7)
    for x in list(kp.oturumlar.values()):
        await x.kapat()
    kp.oturumlar.clear()


async def yanki(kp):
    ana = k.CodexOturum(kp, {"id": "y1", "ajan": "codex", "cwd": str(P), "yanki": True})
    baslayan = []

    class Isci(k.Yardimci, Sahte):
        def __init__(self):
            Sahte.__init__(self, kp, {"id": "y1", "ajan": "claude", "cwd": str(P)})
            self._yardimci_kur(ana)

        async def gonder(self, metin, ekler):
            if metin == "patla":
                raise RuntimeError("x")
            baslayan.append(metin)
    y = Isci()
    a = asyncio.create_task(y.sor("raporu  Yaz"))
    await asyncio.sleep(0.01)
    b = asyncio.create_task(y.sor("Raporu yaz"))
    await asyncio.sleep(0.01)
    try:
        await y.sor("başka iş")
        raise AssertionError
    except RuntimeError:
        pass
    y._bekle.set_result((None, "bitti"))
    assert await a == await b == "bitti" and baslayan == ["raporu  Yaz"]
    for _ in range(2):  # başlayamayan iş sonrakini kilitlemez
        try:
            await asyncio.wait_for(y.sor("patla"), 1)
        except RuntimeError as e:
            assert str(e) == "x"


async def harcama(kp):
    z = time.time()

    def kayit(oid, *olaylar, **v):
        kp.oturumlar[oid] = Sahte(kp, {"id": oid, "ajan": "claude", "cwd": str(P), "baslik": oid, "guncelleme": z, **v})
        (G / "ev/kayit" / f"{oid}.jsonl").write_text("".join(json.dumps({"zaman": z, **e}) + "\n" for e in olaylar))
    b = lambda j=None, **e: {"ev": "bitti", "jeton": j, **e}
    kayit("ana", b(100, maliyet=.5), b(40, hata="patladı"), b(30), b(None, hata=k._t("durduruldu")), b(7, ayrinti={"ozet": 5}))
    kayit("yan", b(20), ana_oturum="ana")
    kayit("inc", b(10), incelenen="yan")
    kayit("gem", b(None, dogrudan=True), {"ev": "kullanim", "jeton": 9, "kaynak": "gemini", "rol": "yanki"}, ajan="codex")
    await kp.istek(None, {"op": "ses_kullanim", "oturum": "gem", "jeton": 50, "sure": 1000, "jetonlar": {"giris": 40, "cikis": 10}})
    r = kp.kullanim()
    ana, gem = r["isler"]
    t = ana["turler"]
    assert ana["id"] == "ana" and ana["jeton"] == 207 and ana["bilinmeyen"] == 1 and ana["maliyet"] == .5, ana
    assert {x: t[x]["jeton"] for x in t} == {"ana": 142, "yeniden": 30, "yan": 20, "inceleme": 10, "ozet": 5}, t
    assert t["ana"]["bilinmeyen"] == 1
    assert gem["maliyet"] is None and {x: v["jeton"] for x, v in gem["turler"].items()} == {"yanki": 9, "ses": 50}
    g = r["gunler"][0]
    assert g["claude"]["jeton"] == 207 and g["claude"]["bilinmeyen"] == 1 and g["gemini"]["jeton"] == 59 and "codex" not in g
    # yalnız eklenen satırlar okunur; silinen sohbetin harcaması toplamda kalır
    with open(G / "ev/kayit/ana.jsonl", "a") as f:
        f.write(json.dumps({"zaman": z, **b(1000)}) + "\n" + '{"ev": "bitti", "yarım')
    assert kp.kullanim()["isler"][0]["jeton"] == 1207
    await kp.istek(None, {"op": "oturum_sil", "oturum": "ana"})
    r = kp.kullanim()
    assert r["gunler"][0]["claude"]["jeton"] == 1207, r["gunler"]
    assert any(x["id"] == "" and x["jeton"] == 1177 for x in r["isler"]), r["isler"]
    assert "patladı" not in (G / "ev/harcama_silinen.jsonl").read_text()


async def main():
    kp = k.Kopru("t")
    for ad, is_ in (("inceleme", inceleme), ("yankı", yanki), ("harcama", harcama)):
        await is_(kp)
        print("✓", ad)
    shutil.rmtree(G)


asyncio.run(main())
