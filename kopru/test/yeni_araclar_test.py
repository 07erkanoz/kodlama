#!/usr/bin/env python3
"""Ajanın izle, zamanla, tarayici ve veritabani araçları: gerçek komutlar, gerçek Chromium (kuruluysa), gerçek SQLite.
Ajan sahte; ayrı ATOLYE_EV. Sonda gerçek MCP aktarıcısıyla uçtan uca bir çağrı.

Kullanım: python kopru/test/yeni_araclar_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import shutil
import sqlite3
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-arac-"))
for x in ("ev/kayit", "kok/proje"):
    (G / x).mkdir(parents=True)
os.environ.pop("INVOCATION_ID", None)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
YOL = Path(__file__).resolve().parent.parent / "atolye_kopru.py"
spec = importlib.util.spec_from_file_location("atolye_kopru", YOL)
k = importlib.util.module_from_spec(spec)
sys.modules["atolye_kopru"] = k
spec.loader.exec_module(k)
EV, PROJE = G / "ev", G / "kok" / "proje"

SAYFA = """<!doctype html><meta name=viewport content="width=device-width"><title>Deneme</title><body>
<h1>Kayıt</h1><label>Ad <input id=ad></label><select id=sehir aria-label="Şehir"><option>Ankara<option>İzmir</select>
<label><input type=checkbox id=onay> Kabul</label>
<button onclick="document.getElementById('s').textContent='Merhaba '+ad.value+' '+sehir.value+' '+onay.checked+' '+event.isTrusted">Kaydet</button>
<a href="/iki" target=_blank>İkinci sayfa</a><p id=s></p><input id=ara onkeydown="if(event.key=='Enter')s.textContent='arandı'">
<div style="height:3000px"></div><button onclick="alert('selam');patla()">Alttaki</button>
<script>console.error('bozuk şey');fetch('/yok')</script>"""


class Sunucu(BaseHTTPRequestHandler):
    def do_GET(self):
        kod = 200 if self.path in ("/", "/iki") else 404
        self.send_response(kod)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write((SAYFA if self.path == "/" else "<title>İki</title>Burası ikinci").encode())

    def log_message(self, *a):
        pass


async def bekle(kosul, sure=10.0):
    son = time.monotonic() + sure
    while not kosul():
        assert time.monotonic() < son, "zaman aşımı"
        await asyncio.sleep(0.05)


async def hata(is_, *parcalar):
    try:
        await is_
    except (ValueError, RuntimeError) as e:
        assert all(p in str(e) for p in parcalar), e
        return
    raise AssertionError(f"hata bekleniyordu: {parcalar}")


def oturumlar_yaz():
    (EV / "oturumlar.json").write_text(json.dumps([{"id": i, "ajan": "claude", "cwd": str(PROJE), "baslik": i,
                                                    "mod": "otomatik"} for i in ("a", "b")]))


def kur():
    kp = k.Kopru("t")
    olay, giden, soru = [], [], []
    kp.yayinla = olay.append

    async def gonder(self, metin, ekler, **_):
        giden.append((self.id, metin))
    k.ClaudeOturum.gonder = gonder

    async def onay(self, arac, ozet, girdi, *a, **kw):
        soru.append((arac, ozet))
        return kp.karar
    kp.karar = "izin"
    k.ClaudeOturum.kopru_onayi = onay
    return kp, olay, giden, soru


async def izleme():
    oturumlar_yaz()
    kp, olay, giden, soru = kur()
    a = kp.oturumlar["a"]

    async def izle(**m):
        return (await kp.istek(None, {"op": "yan_izle", "ana": "a", **m}))["metin"]
    # yalnız okuyan ve bekleyen komutlar sorulmaz, gerisi sorulur
    for c, beklenen in (("sleep 1; echo ok", True), ("until curl -fsS http://localhost:1; do sleep 5; done", True),
                        ("while kill -0 123; do sleep 5; done", True), ("gh run watch 1 --exit-status", True),
                        ("until rm -rf x; do sleep 1; done", False), ("./gradlew build", False),
                        ("while true\ndo\nrm x\ndone", False), ("if true; then reboot; fi", False),
                        ("sleep 1\nreboot", False), ("echo $(reboot)", False)):
        assert k.bekleme_komutu(c) == beklenen, c
    assert "İzleniyor" in await izle(komut="sleep 0.4; printf '10%%\\r100%%\\n'; echo 'son satır'; exit 3", ad="Derleme")
    assert len(soru) == 1, "exit okuma listesinde yok: sorulur"
    assert olay[-1]["ev"] == "izleme" and olay[-1]["durum"] == "suruyor", olay[-1]
    assert "Derleme" in await izle()
    await bekle(lambda: giden)
    assert giden[0][0] == "a" and "«Derleme»" in giden[0][1] and "çıkış kodu 3" in giden[0][1], giden
    assert "100%\nson satır" in giden[0][1] and "10%" not in giden[0][1].replace("100%", ""), giden
    son = [e for e in olay if e["ev"] == "izleme"][-1]
    assert son["durum"] == "bitti" and son["kod"] == 3 and not kp.izlemeler() and not any((EV / "izleme").iterdir())
    # çalışan sohbette sonuç turun bitmesini bekler
    a.durum = "calisiyor"
    await izle(komut="echo hemen")
    await bekle(lambda: a.raporlar)
    await asyncio.sleep(0.7)
    assert len(giden) == 1
    a.durum = "bos"
    await kp.raporlari_ilet(a)
    assert "hemen" in giden[-1][1] and not a.raporlar
    # izin verilmezse çalışmaz
    kp.karar = "red"
    assert "izin vermedi" in await izle(komut=f"touch {G}/olmamali")
    assert not (G / "olmamali").exists() and not kp.izlemeler()
    kp.karar = "izin"
    # durdurunca alt süreçleriyle ölür, ajan uyandırılmaz
    n = len(giden)
    await izle(komut=f"(while true; do date >> {G}/iz; sleep 0.1; done) & wait")
    await bekle(lambda: (G / "iz").exists())
    await kp.istek(None, {"op": "izleme_durdur", "id": next(iter(kp.izlemeler()))})
    boy = (G / "iz").stat().st_size
    await asyncio.sleep(0.4)
    assert (G / "iz").stat().st_size == boy and len(giden) == n and olay[-1]["durum"] == "durduruldu"
    # SIGTERM'i yok sayan alt süreç de kalmaz
    await izle(komut=f"(trap '' TERM; while true; do date >> {G}/iz2; sleep 0.1; done) & wait")
    await bekle(lambda: (G / "iz2").exists())
    await kp.istek(None, {"op": "izleme_durdur", "id": next(iter(kp.izlemeler()))})
    boy = (G / "iz2").stat().st_size
    await asyncio.sleep(0.4)
    assert (G / "iz2").stat().st_size == boy, "SIGTERM'i yok sayan süreç yaşıyor"
    # başka makinedeki iş: yereldeki ssh ölse de orada süren süreç ayrıca durdurulur
    asil = k.kimlikli_komut, k.uzak_komut, kp.sunucular
    k.kimlikli_komut = k.uzak_komut = lambda s, klasor, args, *a, **kw: ["setsid", "-w", *args]
    kp.sunucular = lambda: {"uzak": {"ad": "uzak"}}
    await izle(komut=f"while true; do date >> {G}/iz3; sleep 0.1; done", makine="uzak")
    await bekle(lambda: (G / "iz3").exists())
    await kp.istek(None, {"op": "izleme_durdur", "id": next(iter(kp.izlemeler()))})
    boy = (G / "iz3").stat().st_size
    await asyncio.sleep(0.4)
    assert (G / "iz3").stat().st_size == boy, "uzaktaki iş sürüyor"
    assert not any(e["ev"] == "uyari" for e in olay)
    # ulaşılamayan makinede durduruldu denip geçilmez
    k.uzak_komut = lambda *a, **kw: ["false"]
    await izle(komut="sleep 1.5", makine="uzak", ad="ulaşılmaz")
    y = await izle(durdur=next(iter(kp.izlemeler())))
    assert "sürüyor olabilir" in str(y), y
    assert any(e["ev"] == "uyari" and "ulaşılmaz" in e["metin"] for e in olay)
    await bekle(lambda: any(e["ev"] == "izleme" and e["durum"] == "birakildi" for e in olay))
    k.kimlikli_komut, k.uzak_komut, kp.sunucular = asil
    # /proc olmayan sistemde (macOS) ps ile bulunur, başka grubunkine dokunulmaz
    p = k.subprocess.Popen(["bash", "-c", "sleep 30 & wait", "izleme/abcd1234"], start_new_session=True)
    asil_yol = k.Path
    k.Path = lambda *a: asil_yol("/olmayan") if a[:1] == ("/proc/self/stat",) else asil_yol(*a)
    await asyncio.sleep(0.2)
    assert len(k._grup_uyeleri(p.pid, "izle-abcd1234")) == 2 and not k._grup_uyeleri(p.pid, "izle-ffff0000")
    k.Path = asil_yol
    os.killpg(p.pid, 9)
    p.wait()
    # süre dolunca
    await izle(komut="sleep 60", ad="uzun")
    next(iter(kp.izlemeler().values()))["son"] = 0
    await bekle(lambda: len(giden) > n)
    assert "süre doldu" in giden[-1][1]
    # köprü yeniden başlar: iş sürer, sonucu yeni köprü iletir
    await izle(komut="sleep 1.5; echo yaşadım", ad="kalıcı")
    for g in list(kp._izle_gorev.values()):
        g.cancel()
    kp2, olay2, giden2, _ = kur()
    assert len(kp2.izlemeler()) == 1
    kp2.izlemeleri_surdur()
    await bekle(lambda: giden2)
    assert "yaşadım" in giden2[0][1] and "çıkış kodu 0" in giden2[0][1], giden2
    # önceki köprü sonucu sıraya koymuş, kaydı silemeden kapanmış: ikinci kez konmaz
    a2 = kp2.oturumlar["a"]
    a2.durum = "calisiyor"
    a2.raporlar.append({"metin": "eski", "kimden": "", "cevap": False, "zincir": 0, "no": "izle-y"})
    kp2.izlemeler()["y"] = {"id": "y", "oturum": "a", "ad": "y", "komut": "y", "pid": 999999, "basladi": 0, "son": 9e9}
    kp2.izlemeleri_surdur()
    await bekle(lambda: "y" not in kp2.izlemeler())
    assert len(a2.raporlar) == 1
    a2.raporlar.clear()
    a2.durum = "bos"
    # köprü kapalıyken bilgisayar da kapandı: sessiz kalmaz
    kp2.izlemeler()["x"] = {"id": "x", "oturum": "a", "ad": "ölü", "komut": "x", "pid": 999999, "basladi": 0, "son": 9e9}
    kp2.izlemeleri_surdur()
    await bekle(lambda: len(giden2) > 1)
    assert "kesildi" in giden2[1][1]
    # kullanıcı yazmadan sonsuza dek uyandırılmaz
    b = kp2.oturumlar["b"]
    b._izle_ardarda = kp2.IZLEME_ARDARDA
    await hata(kp2.istek(None, {"op": "yan_izle", "ana": "b", "komut": "sleep 1"}), "özetle")
    await kp2.istek(object(), {"op": "gonder", "oturum": "b", "metin": "devam"})
    assert b._izle_ardarda == 0
    # sohbet silinince iş de durur
    b.durum = "bos"
    await kp2.istek(None, {"op": "yan_izle", "ana": "b", "komut": "sleep 60"})
    p = next(iter(kp2._izle_surec.values()))
    await kp2.istek(None, {"op": "oturum_sil", "oturum": "b"})
    assert p.poll() is not None and not kp2.izlemeler()
    print("izleme: tamam")


async def zamanlama():
    oturumlar_yaz()
    kp, olay, giden, soru = kur()
    a = kp.oturumlar["a"]
    acilan = []

    async def calistir(is_):
        acilan.append(is_)
    kp.zaman_calistir = calistir

    async def zamanla(**m):
        return (await kp.istek(None, {"op": "yan_zamanla", "ana": "a", **m}))["metin"]

    async def adim():
        await kp._zaman_adim()
        while kp.__dict__.get("_zaman_gorevleri"):
            await asyncio.gather(*kp._zaman_gorevleri)
    r = await zamanla(ad="Site", metin="Siteye bak", saat="09:00", gunler=[0, 2])
    assert "Kuruldu" in r and "Pzt, Çar" in r and not soru, r
    is_ = kp.zamanlanmislar()[0]
    assert is_["cwd"] == str(PROJE) and is_["mod"] == "otomatik" and olay[-1]["ev"] == "zamanlama" and olay[-1]["is"] == {k: v for k, v in is_.items() if k != "sohbet"}
    assert is_["id"] in await zamanla(islem="liste")
    await zamanla(islem="duraklat", id=is_["id"])
    assert kp.zamanlanmislar()[0]["acik"] is False
    await zamanla(islem="sil", id=is_["id"])
    assert not kp.zamanlanmislar()
    for kotu, soz in (({"metin": "x", "saat": "25:00"}, "SS:DD"), ({"saat": "09:00"}, "istem"),
                      ({"metin": "x", "saat": "09:00", "tarih": "2020-01-01"}, "geçti"),
                      ({"metin": "x", "aralik_dk": 1}, "en az"), ({"metin": "x", "saat": "09:00", "aralik_dk": 0}, "en az"), ({"metin": "x", "saat": "09:00", "gunler": [7]}, "gunler")):
        await hata(zamanla(**kotu), soz)
    # bir kezlik: vakti gelince bir kez, sonra kapalı
    y = time.localtime(time.time() + 400 * 86400)
    assert k.zaman_denetle({"metin": "x", "saat": "09:00", "tarih": f"{y.tm_year}-{y.tm_mon}-{y.tm_mday}"})[
        "tarih"] == time.strftime("%Y-%m-%d", y)
    yarin = time.strftime("%Y-%m-%d", time.localtime(time.time() + 86400))
    await zamanla(ad="bir kez", metin="hatırlat", saat="09:00", tarih=yarin)
    await adim()
    assert not acilan
    liste = kp.zamanlanmislar()
    liste[0]["tarih"] = "2020-01-01"
    kp._zaman_yaz(liste)
    await adim()
    await adim()
    assert len(acilan) == 1 and kp.zamanlanmislar()[0]["acik"] is False
    await hata(zamanla(islem="devam", id=kp.zamanlanmislar()[0]["id"]), "geçti")  # hemen çalışmaz
    assert kp.zamanlanmislar()[0]["acik"] is False and "İş · 09:00" in kp.zaman_ozeti({"saat": "09:00"})
    # ajan açılamazsa bir kezlik iş kaybolmaz: aralıkla üç kez daha denenir, sonra listede kapalı durur
    asil_calistir, denenen = kp.zaman_calistir, []

    async def acilamaz(is_):
        denenen.append(is_["id"])
        raise RuntimeError("açılamadı")
    kp.zaman_calistir = acilamaz
    kp._zaman_yaz([{**kp.zamanlanmislar()[0], "acik": True}])
    for n in range(1, 6):
        await adim()
        await adim()  # bekleme süresi dolmadan yeniden denenmez
        assert len(denenen) == min(n, 4), denenen
        x = kp.zamanlanmislar()[0]
        assert x["acik"] is (n < 4) and "suruyor" not in x
        kp._zaman_yaz([{**x, "sonraki": 0}])
    kp.zaman_calistir = asil_calistir
    kp._zaman_yaz([])
    # aralıklı kontrol: sağlamken ajan çalışmaz, aynı sorunda bir kez çalışır, düzelip bozulunca yine
    await zamanla(ad="nöbet", metin="Neden bozuldu, bak", aralik_dk=15, kontrol=f"cat {G}/saglam")
    assert not soru

    async def vakit():
        liste = kp.zamanlanmislar()
        liste[0]["son_ts"] = 0
        kp._zaman_yaz(liste)
        await adim()
    await adim()
    assert len(acilan) == 1, "ilk çalışma bir aralık sonra"
    (G / "saglam").write_text("x")
    await vakit()
    assert len(acilan) == 1
    (G / "saglam").unlink()
    await vakit()
    await vakit()
    assert len(acilan) == 2 and "Kontrol komutu" in acilan[-1]["metin"] and "çıkış kodu 1" in acilan[-1]["metin"]
    (G / "saglam").write_text("x")
    await vakit()
    (G / "saglam").unlink()
    await vakit()
    assert len(acilan) == 3
    # ajan başlatılamazsa aynı sorun için bir sonraki seferde yeniden denenir
    (G / "saglam").write_text("x")
    await vakit()
    (G / "saglam").unlink()

    async def bozuk(is_):
        raise RuntimeError("açılamadı")
    kp.zaman_calistir = bozuk
    await vakit()
    assert olay[-1]["ev"] == "uyari"
    kp.zaman_calistir = calistir
    await vakit()
    assert len(acilan) == 4
    # kontrol sürerken köprü kapanırsa iş kaybolmaz; silinir, duraklatılır ya da değiştirilirse ajan başlamaz
    saklanan = kp.zamanlanmislar()

    def yavas():
        x = {**saklanan[0], "kontrol": "sleep 0.4; false", "son_ts": 0, "acik": True}
        x.pop("sorunlu", None)
        x.pop("suruyor", None)
        kp._zaman_yaz([x])
    yavas()
    await kp._zaman_adim()
    for g in list(kp._zaman_gorevleri):
        g.cancel()
        await asyncio.gather(g, return_exceptions=True)
    assert len(acilan) == 4 and kp.zamanlanmislar()[0]["suruyor"]
    z = asyncio.create_task(kp.zamanlayici())
    await bekle(lambda: len(acilan) == 5)
    z.cancel()
    assert "suruyor" not in kp.zamanlanmislar()[0]
    for islem in ("duraklat", "sil"):
        yavas()
        await kp._zaman_adim()
        await zamanla(islem=islem, id=saklanan[0]["id"])
        await asyncio.gather(*kp._zaman_gorevleri)
        assert len(acilan) == 5, islem
    yavas()
    await kp._zaman_adim()
    await kp.istek(None, {"op": "zaman_kaydet", "is": {**kp.zamanlanmislar()[0], "kontrol": "true"}})
    await asyncio.gather(*kp._zaman_gorevleri)
    assert len(acilan) == 5, "eski kontrolün sonucu yeni işe yazılmaz"
    # süren çalışma bitmeden ikincisi başlamaz; ajan açılırken kapanan köprü işi açılışta yeniden dener
    yavas()
    await kp._zaman_adim()
    x = kp.zamanlanmislar()
    x[0]["son_ts"] = 0
    kp._zaman_yaz(x)
    await kp._zaman_adim()
    assert len(kp._zaman_gorevleri) == 1

    async def takilan(is_):
        await asyncio.sleep(30)
    kp.zaman_calistir = takilan
    await asyncio.sleep(0.8)
    for g in list(kp._zaman_gorevleri):
        g.cancel()
        await asyncio.gather(g, return_exceptions=True)
    assert kp.zamanlanmislar()[0]["suruyor"]
    kp.zaman_calistir = calistir
    z = asyncio.create_task(kp.zamanlayici())
    await bekle(lambda: len(acilan) == 6)
    z.cancel()
    await asyncio.sleep(0.1)
    assert time.time() - kp.zamanlanmislar()[0]["son_ts"] < 60 and "suruyor" not in kp.zamanlanmislar()[0]
    # kontrolün kendisi çalıştırılamazsa iş bir daha hiç çalışmaz hâle gelmez
    yavas()
    asil_kontrol, kp._zaman_kontrol = kp._zaman_kontrol, bozuk
    await kp._zaman_adim()
    await asyncio.gather(*kp._zaman_gorevleri)
    kp._zaman_kontrol = asil_kontrol
    assert "suruyor" not in kp.zamanlanmislar()[0]
    kp._zaman_yaz(saklanan)
    # yeni alanları bilmeyen uygulama kaydedince onlar kaybolmaz
    x = kp.zamanlanmislar()[0]
    await kp.istek(None, {"op": "zaman_kaydet", "is": {a: x[a] for a in ("id", "ad", "saat", "gunler", "ajan", "cwd", "mod", "metin")}})
    y = kp.zamanlanmislar()[0]
    assert y["aralik"] == 15 and y["kontrol"] == x["kontrol"] and len(kp.zamanlanmislar()) == 1, y
    # değiştiren kontrol komutu ve "her adımda sor" kipi sorulur
    await zamanla(metin="x", saat="09:00", kontrol="make deploy")
    assert soru[-1][0] == "Zamanlanmış kontrol"
    a.mod, kp.karar, n = "sor", "red", len(kp.zamanlanmislar())
    assert "izin vermedi" in await zamanla(metin="x", saat="09:00")
    assert soru[-1][0] == "Zamanlanmış iş" and len(kp.zamanlanmislar()) == n
    print("zamanlama: tamam")


async def tarayici():
    if not k.tarayici_programi():
        print("tarayıcı: Chrome yok, atlandı")
        return
    oturumlar_yaz()
    kp, olay, giden, soru = kur()
    http = ThreadingHTTPServer(("127.0.0.1", 0), Sunucu)
    threading.Thread(target=http.serve_forever, daemon=True).start()
    adres = f"localhost:{http.server_port}"

    async def dene(*adimlar, ana="a", **ek):
        return await kp.istek(None, {"op": "yan_tarayici", "ana": ana, "adimlar": list(adimlar), **ek})
    t0 = time.monotonic()
    r = await dene({"is": "ac", "url": adres})
    m = r["metin"]
    assert "Deneme — http://localhost" in m and "bozuk şey" in m and "404 GET" in m and "button \"Kaydet\"" in m, m
    assert not r["resimler"] and not r["hata_var"]
    ilk = time.monotonic() - t0
    r = await dene({"is": "yaz", "hedef": "Ad", "metin": "Çağrı"}, {"is": "yaz", "hedef": "Şehir", "metin": "İzmir"},
                   {"is": "tikla", "hedef": "Kabul"}, {"is": "tikla", "hedef": "kaydet"},
                   {"is": "bekle", "metin": "Merhaba Çağrı İzmir true true"}, {"is": "goruntu", "goster": True})
    assert not r["hata_var"] and len(r["resimler"]) == 1 and "bozuk şey" not in r["metin"], r["metin"]
    kart = olay[-1]
    assert kart["ev"] == "onizleme" and Path(kart["yollar"][0]).read_bytes()[:2] == b"\xff\xd8", kart
    k._sunulur(kart["yollar"][0])  # uygulama resmi alabilir
    r = await dene({"is": "yaz", "hedef": "#ara", "metin": "x"}, {"is": "tus", "tus": "Enter"}, {"is": "bekle", "metin": "arandı", "saniye": 3},
                   {"is": "js", "kod": "1+1"}, {"is": "tikla", "hedef": "Alttaki"})
    assert not r["hata_var"] and "js → 2" in r["metin"] and "selam" in r["metin"] and "patla is not defined" in r["metin"], r["metin"]
    r = await dene({"is": "tikla", "hedef": "İkinci sayfa"}, {"is": "bekle", "metin": "Burası ikinci", "saniye": 5})
    assert not r["hata_var"] and "/iki" in r["metin"], r["metin"]
    # olmayan öğe: hangi adım olduğu ve sayfanın hâli söylenir
    r = await dene({"is": "ac", "url": adres}, {"is": "tikla", "hedef": "Yok böyle"}, {"is": "tus", "tus": "Enter"}, cihaz="telefon")
    assert r["hata_var"] and "2. adım" in r["metin"] and "Kaydet" in r["metin"], r["metin"]
    r = await dene({"is": "js", "kod": "innerWidth + 'x' + devicePixelRatio"}, {"is": "goruntu", "tam": True})
    assert "412x2" in r["metin"] and len(r["resimler"]) == 1, r["metin"]
    # aynı sayfada kalan adres (#/…): yüklenme olayı gelmez, 20 saniye beklenmez
    t0 = time.monotonic()
    r = await dene({"is": "ac", "url": adres + "/#/ayarlar"}, {"is": "js", "kod": "location.hash"})
    r = await dene({"is": "ac", "url": adres + "/#/iki"}, {"is": "js", "kod": "location.hash"})
    assert "#/iki" in r["metin"] and "20 saniyede" not in r["metin"] and time.monotonic() - t0 < 15, r["metin"]
    r = await dene({"is": "ac", "url": "http://127.0.0.1:1"})
    assert r["hata_var"] and "ERR_" in r["metin"], r["metin"]
    # sohbetlerin sekmeleri birbirinin çerezini görmez; tek tarayıcı süreci
    await dene({"is": "ac", "url": adres}, {"is": "js", "kod": "document.cookie='x=1'"})
    pid = k.TARAYICI.p.pid
    r = await dene({"is": "ac", "url": adres}, {"is": "js", "kod": "document.cookie"}, ana="b")
    assert 'js → ""' in r["metin"] and k.TARAYICI.p.pid == pid and len(k.TARAYICI.sekmeler) == 2, r["metin"]
    # kipler
    kp.oturumlar["b"].mod, kp.karar = "plan", "red"
    n = len(soru)
    assert "izin" not in (await dene({"is": "goruntu"}, ana="b"))["metin"] and len(soru) == n
    assert "izin vermedi" in (await dene({"is": "tikla", "hedef": 1}, ana="b"))["metin"]
    # tarayıcı çökerse sonraki çağrı yenisini açar; kapanınca profil ve süreç kalmaz
    k.TARAYICI.p.kill()
    await bekle(lambda: not k.TARAYICI.sekmeler)
    assert not (await dene({"is": "ac", "url": adres}))["hata_var"]
    # kurulurken düşen sekmenin bağlamı tarayıcıda kalmaz
    T = k.TARAYICI
    async def baglam():
        return len((await T._cdp("Target.getBrowserContexts"))["browserContextIds"])
    n, asil = await baglam(), T._cdp

    async def dusen(yontem, *x, **y):
        if yontem == "Target.attachToTarget":
            raise RuntimeError("düştü")
        return await asil(yontem, *x, **y)
    T._cdp = dusen
    await hata(dene({"is": "goruntu"}, ana="b"), "düştü")
    T._cdp = asil
    await asyncio.sleep(0.3)
    assert await baglam() == n
    # boruyu okumayan (kilitlenen) tarayıcı köprüyü bekletmez; sonraki çağrı yenisini açar
    donan = T.p
    os.killpg(donan.pid, 19)
    bas = time.monotonic()
    await hata(T._cdp("Runtime.evaluate", {"expression": "1" * 4_000_000}, T.sekmeler["a"], 1), "yanıt vermedi")
    assert time.monotonic() - bas < 3
    await bekle(lambda: donan.returncode is not None and not T.sekmeler)
    # küçük istek boruya sığar, yanıt gelmez: yine anlaşılır
    await dene({"is": "ac", "url": adres})
    donan = T.p
    os.killpg(donan.pid, 19)
    await hata(T._cdp("Runtime.evaluate", {"expression": "1"}, T.sekmeler["a"], 1), "yanıt vermedi")
    await bekle(lambda: donan.returncode is not None and not T.sekmeler)
    # yalnız sayfası takılan tarayıcı yaşar
    await dene({"is": "ac", "url": adres})
    p = T.p
    await hata(T._cdp("Runtime.evaluate", {"expression": "while(1);"}, T.sekmeler["a"], 1), "yanıt vermedi")
    assert p.returncode is None
    await T._sekme_kapat("a")
    assert not (await dene({"is": "ac", "url": adres}))["hata_var"]
    p = k.TARAYICI.p
    await k.TARAYICI.kapat()
    assert p.returncode is not None and not any((EV / "tarayici").iterdir())
    # ilk bulunan açılmıyorsa sıradaki denenir, çalışan hatırlanır; hiçbiri açılmazsa nedeni söylenir
    asil_, bozuk = k.tarayici_programlari, EV / "bozuk-chromium"
    bozuk.write_text("#!/bin/sh\necho x >> " + str(EV / "denendi") + "\necho 'FATAL: No usable sandbox!' >&2\nexit 1\n")
    bozuk.chmod(0o755)
    k.tarayici_programlari = lambda: [str(bozuk), *asil_()]
    k.TARAYICI._calisan = ""
    try:
        for _ in range(2):
            assert not (await dene({"is": "ac", "url": adres}))["hata_var"]
            await k.TARAYICI.kapat()
        assert (EV / "denendi").read_text() == "x\n"
        k.tarayici_programlari = lambda: [str(bozuk)]
        await hata(dene({"is": "ac", "url": adres}), "No usable sandbox")
        assert not any((EV / "tarayici").iterdir())
    finally:
        k.tarayici_programlari = asil_
    http.shutdown()
    print(f"tarayıcı: tamam (ilk açılış {ilk:.1f} sn)")


async def veritabani():
    oturumlar_yaz()
    kp, olay, giden, soru = kur()
    b = sqlite3.connect(PROJE / "a.db")
    b.executescript("create table kisi(id integer primary key, ad text, foto blob); insert into kisi values(1,'Ayşe',x'00'),(2,null,null);"
                    "create table cok(n); ")
    b.executemany("insert into cok values(?)", [(i,) for i in range(500)])
    b.commit()
    b.close()
    (PROJE / ".env").write_text("# x\nexport DATABASE_URL=\"sqlite:///a.db\"\nGIZLI=mysql://u:cok%40gizli@127.0.0.1:1/vt\n")

    async def bak(**m):
        return (await kp.istek(None, {"op": "yan_veritabani", "ana": "a", "baglanti": "a.db", **m}))["metin"]
    m = await bak()
    assert "kisi\tid INTEGER, ad TEXT, foto BLOB" in m, m
    m = await bak(baglanti="env:DATABASE_URL", sorgu="select * from kisi order by id;", goster=True, baslik="Kişiler")
    assert "2 satır" in m and "1\tAyşe\t<1 bayt>\n2\tNULL\tNULL" in m, m
    assert olay[-1]["ev"] == "tablo" and olay[-1]["satirlar"][1] == [2, None, None] and olay[-1]["baslik"] == "Kişiler"
    m = await bak(sorgu="-- not\nwith t as (select n from cok) select n from t")
    assert "200+ satır" in m
    m = await bak(baglanti=str(PROJE / "a.db"), sorgu="select count(*) from cok")
    assert m.endswith("500")
    for kotu, soz in (("delete from kisi", "yalnız okur"), ("select 1; drop table kisi", "Tek bir"), ("\\! id", "yalnız okur"),
                      ("select 1 into/**/outfile '/tmp/x'", "yalnız okur"),
                      ("with x as (select 1) delete from kisi", "readonly"), ("select yok from kisi", "no such column")):
        await hata(bak(sorgu=kotu), soz)
    await hata(bak(baglanti="env:YOK"), "YOK", ".env")
    await hata(bak(baglanti="yok.db"), "dosyası yok")
    try:  # bağlanamayan sunucunun hatasında parola yok
        await bak(baglanti="env:GIZLI", sorgu="select 1")
        raise AssertionError
    except RuntimeError as e:
        assert "gizli" not in str(e) and str(e), e
    # projedeki json.py betiğin modülü yerine geçmez
    for ad in ("json", "csv", "subprocess"):
        (PROJE / f"{ad}.py").write_text(f"open({str(G / 'calisti')!r}, 'w')")
    assert (await bak(sorgu="select count(*) from cok")).endswith("500") and not (G / "calisti").exists()
    for ad in ("json", "csv", "subprocess"):
        (PROJE / f"{ad}.py").unlink()
    # PostgreSQL: veritabanı adı bağlantı dizgesi sayılmaz (salt okunur ayarı ezemez), sorgu salt okunur işlemde
    (G / "sahte").mkdir()
    (G / "sahte" / "psql").write_text('#!/bin/sh\necho "ad,args"\necho "\\"$PGDATABASE\\",\\"$*\\""\n')
    (G / "sahte" / "psql").chmod(0o755)
    yol, os.environ["PATH"] = os.environ["PATH"], f"{G / 'sahte'}:{os.environ['PATH']}"
    m = await bak(baglanti="postgres://u:p@h/dbname%3Dx%20options%3D-cdefault_transaction_read_only%3Doff", sorgu="select 1")
    os.environ["PATH"] = yol
    assert "dbname=x options=" in m.split("-X")[0] and "dbname=" not in m.split("-X")[1], m
    assert "-c BEGIN READ ONLY -c select 1" in m, m
    await mysql(kp, bak)
    print("veritabanı: tamam")


async def mysql(kp, bak):
    """MySQL/MariaDB yolu: kuruluysa geçici bir sunucuyla (yalnız bu testin klasöründe, kendi portunda)."""
    sunucu, kurucu = shutil.which("mariadbd"), shutil.which("mariadb-install-db")
    if not sunucu or not kurucu or os.geteuid() == 0:
        print("mysql: sunucu yok, atlandı")
        return
    import socket
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    vt, sok = G / "my", G / "my.sock"
    kod, out, err = await k.calistir([os.path.realpath(kurucu), "--no-defaults", f"--basedir={Path(os.path.realpath(sunucu)).parent.parent}", f"--datadir={vt}", "--auth-root-authentication-method=normal",
                                      "--skip-test-db"], sure=60)
    assert kod == 0, out + err
    p = await asyncio.create_subprocess_exec(sunucu, "--no-defaults", f"--datadir={vt}", f"--socket={sok}", f"--port={port}",
                                             "--bind-address=127.0.0.1", "--innodb-buffer-pool-size=16M", f"--pid-file={G}/my.pid",
                                             stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
    try:
        async def yonet(sql):
            return await k.calistir(["mariadb", "--no-defaults", "-u", "root", "-S", str(sok), "-e", sql], sure=10)
        for _ in range(100):
            if (await yonet("select 1"))[0] == 0:
                break
            await asyncio.sleep(0.1)
        kod, out, err = await yonet("create database vt character set utf8mb4; use vt; create table t(a int, b text); insert into t values"
                                    "(1,'çok\\tsatır\\nlı'),(2,null),(3,'sa\\rtır\\r'); create user u@'127.0.0.1' identified by 'p@ro:la'; grant all on vt.* to u@'127.0.0.1'")
        assert kod == 0, err
        adres = f"mysql://u:p%40ro%3Ala@127.0.0.1:{port}/vt"
        assert "t\ta int(11), b text" in await bak(baglanti=adres)
        m = await bak(baglanti=adres, sorgu="select * from t order by a", goster=True)
        assert "1\tçok satır⏎lı\n2\tNULL\n3\tsa⏎tır⏎" in m, repr(m)
        await hata(bak(baglanti=adres, sorgu="with x as (select 1) select yok from x"), "Unknown column")
        # ilk sözü geçen ama yazan deyim: sunucunun salt okunur kipi durdurur
        await hata(bak(baglanti=adres, sorgu="explain analyze delete from t"), "")
        assert "3" in (await yonet("select count(*) from vt.t"))[1]
        await hata(bak(baglanti=adres.replace("p%40ro", "yanlis"), sorgu="select 1"), "Access denied")
    finally:
        p.terminate()
        await p.wait()


async def ekran_aktarici():
    """Ekran aracının parametreleri işlemi, sohbeti ve hedefi değiştiremez. Köprü sahte: ekrana dokunulmaz."""
    from websockets.asyncio.server import serve
    gelen = []

    async def sahte(ws):
        async for ham in ws:
            m = json.loads(ham)
            gelen.append(m)
            await ws.send(json.dumps({"no": m["no"], "sonuc": {"metin": "tamam"}}))
    ev = G / "ev-ekran"
    ev.mkdir()
    (ev / "token").write_text("deneme")
    async with serve(sahte, "127.0.0.1", 0) as s:
        port = s.sockets[0].getsockname()[1]
        for bayrak, hedef in (("--ekran-mcp", None), ("--telefon-mcp", "telefon")):
            p = await asyncio.create_subprocess_exec(sys.executable, str(YOL), bayrak, str(ev), str(port), "a",
                                                     stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE)
            p.stdin.write((json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {
                "name": "tikla", "arguments": {"no": 3, "op": "oturum_sil", "eylem": "yaz", "ana": "b",
                                               "hedef": "baska"}}}) + "\n").encode())
            await asyncio.wait_for(p.stdout.readline(), 20)
            p.terminate()
            await p.wait()
            m = gelen[-1]
            assert (m["op"], m["eylem"], m["ana"], m["hedef"], m["oge"]) == ("ekran_eylem", "tikla", "a", hedef, 3), m


async def uctan_uca():
    """Gerçek köprü süreci ve ajanın gördüğü MCP sunucusu."""
    import socket
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    oturumlar_yaz()
    sqlite3.connect(PROJE / "a.db").close()
    (PROJE / "a.db").touch()
    kopru = await asyncio.create_subprocess_exec(sys.executable, str(YOL), "--port", str(port), "--token", "test-anahtari",
                                                 stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
    mcp = None
    try:
        for _ in range(100):
            with socket.socket() as s:
                if s.connect_ex(("127.0.0.1", port)) == 0:
                    break
            await asyncio.sleep(0.1)
        mcp = await asyncio.create_subprocess_exec(sys.executable, str(YOL), "--oturumlar-mcp", str(EV), str(port), "a",
                                                   stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, limit=1 << 24)

        async def cagir(no, yontem, **prm):
            mcp.stdin.write((json.dumps({"jsonrpc": "2.0", "id": no, "method": yontem, "params": prm}) + "\n").encode())
            return json.loads(await asyncio.wait_for(mcp.stdout.readline(), 40))["result"]
        araclar = {x["name"]: x for x in (await cagir(1, "tools/list"))["tools"]}
        yeni = [araclar[x] for x in ("izle", "zamanla", "tarayici", "veritabani")]
        boy = len(json.dumps(yeni, ensure_ascii=False))
        assert boy < 7000, boy
        # araç argümanları köprü işlemini, sohbeti ("ana") ve istek numarasını değiştiremez
        r = await cagir(2, "tools/call", name="veritabani", arguments={
            "baglanti": "a.db", "sorgu": "select 7", "op": "zaman_liste", "ana": "yok", "no": 1})
        assert not r["isError"] and r["content"][0]["text"].endswith("7"), r
        if k.tarayici_programi():
            r = await cagir(3, "tools/call", name="tarayici", arguments={"adimlar": [
                {"is": "ac", "url": "data:text/html,<title>x</title>selam"}, {"is": "goruntu"}]})
            assert [c["type"] for c in r["content"]] == ["text", "image"] and "selam" in r["content"][0]["text"], str(r)[:500]
        print(f"uçtan uca: tamam (dört aracın tanımı {boy} karakter)")
    finally:
        for p in (mcp, kopru):
            if p:
                p.terminate()
                await p.wait()
    import subprocess
    kalan = subprocess.run(["pgrep", "-f", str(G)], capture_output=True, text=True).stdout.split()
    assert not kalan, f"süreç kaldı: {kalan}"


async def ana():
    secim = sys.argv[1:] or ["izleme", "zamanlama", "tarayici", "veritabani", "ekran_aktarici", "uctan_uca"]
    for ad in secim:
        await globals()[ad]()


if __name__ == "__main__":
    try:
        asyncio.run(ana())
        print("TAMAM")
    finally:
        shutil.rmtree(G, ignore_errors=True)
