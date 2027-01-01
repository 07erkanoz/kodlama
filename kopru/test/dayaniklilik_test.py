#!/usr/bin/env python3
"""Veri kaybı ve takılma: bozuk kayıtlar, yarıda kalan işler, dolu depolama, değişen kuyruk, iki kez açılan ajan,
açılırken çöken Codex, boş anahtar, daraltılmış önizleme. Ayrı ATOLYE_EV; gerçek ajan yok.

Kullanım: python kopru/test/dayaniklilik_test.py
"""
from __future__ import annotations

import asyncio
import base64
import importlib.util
import json
import os
import sys
import tempfile
import time
from pathlib import Path
from types import SimpleNamespace

G = Path(tempfile.mkdtemp(prefix="atolye-day-"))
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  PATH=f"{G / 'bin'}:{os.environ['PATH']}")
for x in ("ev/kayit", "kok/a/alt", "kok/b", "bin"):
    (G / x).mkdir(parents=True)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
EV = G / "ev"


def oturum(i, **ek):
    return {"id": i, "ajan": "claude", "cwd": str(G / "kok" / "a"), "baslik": i, **ek}


def anahtar():
    (EV / "token").write_text("")
    t = k.token_al(None)
    assert len(t) >= 24 and k.token_al(None) == t and (EV / "token").stat().st_mode & 0o77 == 0
    assert EV.stat().st_mode & 0o77 == 0


def kayitlar():
    f = EV / "oturumlar.json"
    f.write_text(json.dumps([oturum("o1"), oturum("o2", suruyor=True), oturum("o3", ajan="gelecek")]))
    kp = k.Kopru("t")
    assert set(kp.oturumlar) == {"o1", "o2"}
    son = json.loads((EV / "kayit" / "o2.jsonl").read_text().splitlines()[-1])
    assert son["ev"] == "bitti" and "yarıda" in son["hata"], son
    assert {x["id"] for x in json.loads(f.read_text())} == {"o1", "o2", "o3"}, "tanınmayan ajan silinmez"
    k.Kopru("t")
    assert len((EV / "kayit" / "o2.jsonl").read_text().splitlines()) == 1, "bir kez yazılır"
    # dosya yarım kalmış: yedekten açılır, bozuk dosya saklanır
    kp._yedek_zamani = -1e9
    kp.oturumlari_kaydet()
    f.write_text(f.read_text()[:40])
    kp = k.Kopru("t")
    assert set(kp.oturumlar) == {"o1", "o2"} and kp._kayit_uyarisi and list(EV.glob("oturumlar.json.bozuk-*"))
    # depolama yazılamıyor: iş takılmaz, kullanıcı bir kez uyarılır
    olay = []
    kp.yayinla = olay.append
    kayit = EV / "kayit"
    kayit.rename(EV / "k2")
    o = kp.oturumlar["o1"]
    o.durum = "calisiyor"
    o.yay({"ev": "bitti"})
    o.yay({"ev": "metin", "metin": "x"})
    o.durum_ver("bos")
    (EV / "k2").rename(kayit)
    assert o.durum == "bos" and sum(e.get("ev") == "uyari" for e in olay) == 1
    # yarım yazma: hata olursa eski dosya durur
    k.saglam_yaz(EV / "x.json", "eski")
    os_replace, k.os.replace = os.replace, lambda *a: (_ for _ in ()).throw(OSError("dolu"))
    try:
        k.saglam_yaz(EV / "x.json", "yeni")
    except OSError:
        pass
    k.os.replace = os_replace
    assert (EV / "x.json").read_text() == "eski" and not list(EV.glob(".x.json.*"))


async def kuyruk():
    kp = k.Kopru("t")
    kp.yayinla = lambda *a: None
    kp.kuyruk_kaydet({"gorevler": [{"id": "g1", "ajan": "claude", "metin": "bir", "durum": "bekliyor"}]})

    async def istek(_ws, m):
        if m["op"] == "oturum_ac":  # açılırken kullanıcı ikinci görevi ekler
            await kp.kuyruk_islem("kuyruk_ekle", {"ajan": "claude", "metin": "iki"})
            kp.oturumlar["yeni"] = SimpleNamespace(durum="calisiyor", durdur=lambda: asyncio.sleep(0))
            return {"oturum": {"id": "yeni"}}
        return {}
    kp.istek = istek
    await kp._kuyruk_adim()
    d = kp.kuyruk()["gorevler"]
    assert [(g["metin"], g["durum"]) for g in d] == [("bir", "calisiyor"), ("iki", "bekliyor")], d
    # köprü yeniden başladı: yarım görev "bitti" sayılmaz
    kp2 = k.Kopru("t")
    kp2.oturumlar["yeni"] = SimpleNamespace(durum="bos", son_cevap="", son_metin="")
    g = asyncio.create_task(kp2.kuyruk_dongusu())
    await asyncio.sleep(0.1)
    g.cancel()
    assert kp2.kuyruk()["gorevler"][0]["durum"] == "hata"
    # zamanlayıcı: önce yazılır, bir iş patlarsa öteki çalışır
    t = time.strftime("%H:%M")
    (EV / "zamanlanmis.json").write_text(json.dumps([{"id": "1", "ad": "a", "saat": t}, {"id": "2", "ad": "b", "saat": t}]))
    cagri = []

    async def calistir(is_):
        cagri.append((is_["id"], all(x.get("son") for x in kp.zamanlanmislar())))
        raise RuntimeError("x")
    kp.zaman_calistir = calistir
    await kp._zaman_adim()
    await kp._zaman_adim()
    await asyncio.gather(*kp._zaman_gorevleri)
    assert cagri == [("1", True), ("2", True)], cagri


async def ajanlar():
    # art arda iki mesaj tek süreç açar
    (G / "bin" / "claude").write_text(f"""#!{sys.executable}
import sys, os
if "--help" in sys.argv or "--version" in sys.argv: print("2.9.9 (Claude Code)"); sys.exit()
open("{G}/acilan", "a").write("x")
sys.stdin.read()
""")
    (G / "bin" / "codex").write_text("#!/bin/sh\nsleep 0.3\nexit 3\n")
    for a in ("claude", "codex"):
        (G / "bin" / a).chmod(0o755)
    kp = k.Kopru("t")
    kp.yayinla = lambda *a: None
    o = k.ClaudeOturum(kp, oturum("c1"))
    await asyncio.gather(o.gonder("bir", []), o.gonder("iki", []))
    await asyncio.sleep(0.6)
    assert (G / "acilan").read_text() == "x"
    await o.kapat()
    # açılırken çöken codex: hemen hata, sonsuz bekleyiş yok
    c = k.CodexOturum(kp, oturum("x1", ajan="codex"))
    t0 = time.monotonic()
    try:
        await asyncio.wait_for(c.gonder("selam", []), 10)
        raise AssertionError("hata vermedi")
    except RuntimeError:
        assert time.monotonic() - t0 < 5
    await c.kapat()

    # aynı kilidi iç içe isteyen açılış (OpenCode) kilitlenmez
    class Ust:
        @k.tekil
        async def ac(self):
            return 1

    class Alt(Ust):
        @k.tekil
        async def ac(self):
            return await super().ac() + 1
    assert await asyncio.wait_for(Alt().ac(), 1) == 2


def onizleme():
    kp = k.Kopru("ana")
    (G / "kok/a/alt/s.html").write_text("a")
    (G / "kok/a/.env").write_text("gizli")
    (G / "kok/b/s.txt").write_text("b")
    b = SimpleNamespace(remote_address=("127.0.0.1", 1))

    def al(yol, klasor=str(G / "kok/a"), imza=None):
        kod = base64.urlsafe_b64encode(klasor.encode()).decode().rstrip("=")
        t = f"k.{kod}.{imza or k.onizleme_imzasi(kp.onizleme, klasor)}"
        return kp.http(b, SimpleNamespace(path=f"/s/{t}{yol}", headers={})).status_code
    assert al(f"{G}/kok/a/alt/s.html") == 200
    assert al(f"{G}/kok/a/.env") == 403 and al(f"{G}/kok/b/s.txt") == 403
    assert al(f"{G}/kok/a/../b/s.txt") == 403 and al("/etc/passwd") == 403
    assert al(f"{G}/kok/b/s.txt", str(G / "kok"), "0" * 64) == 403, "imzasız klasör"
    assert al("/etc/passwd", "/etc") == 404, "imzalı olsa da kökün dışı"
    # klasör istenince sunulacak index.html de aynı sınırda kalır
    (G / "kok/a/alt/index.html").write_text("a")
    assert al(f"{G}/kok/a/alt") == 200
    for ad, hedef in (("ic", "kok/b/s.txt"), ("gizli", "kok/a/.env"), ("git", "kok/a/.git/config")):
        (G / hedef).parent.mkdir(parents=True, exist_ok=True)
        (G / hedef).touch()
        (G / "kok/a" / ad).mkdir()
        (G / "kok/a" / ad / "index.html").symlink_to(G / hedef)
        assert al(f"{G}/kok/a/{ad}") == 403, ad
    # göreli yol: denetlenen ile sunulan dosya farklı olmasın
    def goreli(yol, kls=str(G / "kok/a")):
        kod = base64.urlsafe_b64encode(kls.encode()).decode().rstrip("=")
        t = f"k.{kod}.{k.onizleme_imzasi(kp.onizleme, kls)}"
        return kp.http(b, SimpleNamespace(path=f"/dosya?yol={yol}&t={t}", headers={})).status_code
    eski = os.getcwd()
    try:
        os.chdir(G / "kok/a")
        assert goreli("b/s.txt") == 403 and goreli(f"{G}/kok/a/alt/s.html") == 200
    finally:
        os.chdir(eski)
    # .git'e bağlı gizli klasör: imzalı olsa da .git açılmaz
    (G / "kok/a/.tasarim").symlink_to(G / "kok/a/.git")
    assert al(f"{G}/kok/a/.tasarim/config", str(G / "kok/a/.tasarim")) == 403
    (G / "kok/a/.atolye/ekler").mkdir(parents=True)
    (G / "kok/a/.atolye/ekler/r.png").write_text("a")
    assert al(f"{G}/kok/a/.atolye/ekler/r.png", str(G / "kok/a/.atolye/ekler")) == 200


anahtar()
kayitlar()
asyncio.run(kuyruk())
asyncio.run(ajanlar())
onizleme()
print("tamam")
