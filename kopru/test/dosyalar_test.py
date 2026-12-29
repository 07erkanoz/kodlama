#!/usr/bin/env python3
"""Dosyalar sayfası: gezme, arama, taşıma, çöp kutusu, küçük resim, /al ile indirme ve kaldığı yerden süren yükleme.
Ayrı HOME ve ATOLYE_EV; gerçek köprüye ve kullanıcının dosyalarına dokunmaz.

Kullanım: python kopru/test/dosyalar_test.py
"""
from __future__ import annotations

import asyncio
import hashlib
import importlib.util
import json
import os
import shutil
import socket
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-dosyalar-"))
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "Projeler"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  XDG_CONFIG_HOME=str(G / ".config"), XDG_DATA_HOME=str(G / ".local/share"))
for x in ("ev", "Projeler", ".config", "İndirilenler", "Resimler", ".ssh"):
    (G / x).mkdir()
(G / ".config/user-dirs.dirs").write_text('XDG_DOWNLOAD_DIR="$HOME/İndirilenler"\nXDG_PICTURES_DIR="$HOME/Resimler"\n'
                                          'XDG_DESKTOP_DIR="$HOME"\n')
s = importlib.util.spec_from_file_location("kopru", Path(__file__).resolve().parents[1] / "atolye_kopru.py")
k = importlib.util.module_from_spec(s)
s.loader.exec_module(k)

import websockets  # noqa: E402

IND = G / "İndirilenler"


def hata(f, *a, **kw) -> str:
    try:
        f(*a, **kw)
    except Exception as e:
        return str(e)
    raise AssertionError(f"hata beklenirdi: {f.__name__}{a}")


def gezme():
    y = k.dosyalar_yerler()
    assert [x["tur"] for x in y["yerler"]] == ["ev", "indirilenler", "resimler", "projeler", "cop"], y["yerler"]
    assert y["indirilenler"] == str(IND) and y["diskler"][0]["tur"] == "sistem"
    a = IND / "Görüntüler"
    a.mkdir()
    for ad in ("ekran10.png", "ekran2.png", "IŞIK.txt"):
        (a / ad).write_bytes(b"x" * len(ad))
    (IND / ".gizli").touch()
    (IND / "kopuk").symlink_to(G / "yok")
    d = k.dosyalar_listele(IND)
    assert {x["ad"] for x in d["ogeler"]} == {"Görüntüler", "kopuk"} and d["gizli"] == 1 and d["yazilir"]
    assert d["ogeler"][0]["ad"] == "Görüntüler" and d["ogeler"][0]["sayi"] == 3
    assert ".gizli" in {x["ad"] for x in k.dosyalar_listele(IND, gizliler=True)["ogeler"]}
    assert [x["ad"] for x in k.dosyalar_listele(a, "ad")["ogeler"]] == ["ekran2.png", "ekran10.png", "IŞIK.txt"]
    for sorgu in ("goruntu", "GÖRÜNTÜ", "ışık", "ISIK", "ekran png"):
        assert k.dosyalar_ara("~", sorgu)["ogeler"], sorgu
    assert k.dosyalar_ara("~", "ışık")["ogeler"][0]["yol"] == str(a / "IŞIK.txt")
    with open(os.fsencode(str(IND)) + b"/bozuk\xff.txt", "w"):
        pass
    d = k.dosyalar_listele(IND)
    assert d["okunmaz"] == 1
    json.dumps(d, ensure_ascii=False).encode()
    os.unlink(os.fsencode(str(IND)) + b"/bozuk\xff.txt")
    # Anahtar klasörleri ve göreli yollar kapalı
    for yol in (G / "ev", G / ".ssh", IND / ".." / "ev"):
        assert "anahtar klasörü" in hata(k.dosyalar_listele, yol)
    hata(k.dosyalar_listele, "goreli/yol")
    assert "artık orada yok" in hata(k.dosyalar_listele, IND / "yok")
    print("✓ gezme: yerler, sıralama, gizliler, bozuk ad, Türkçe arama, anahtar klasörleri")


def bekle(i) -> dict:
    i.is_.join(20)
    assert i.bitti
    return i.durum()


def tasima():
    a = IND / "Görüntüler"
    yeni = Path(k.dosyalar_klasor(IND, "Yeni")["yol"])
    assert "zaten var" in hata(k.dosyalar_klasor, IND, "Yeni")
    for ad in ("", "..", "a/b"):
        assert "geçersiz" in hata(k.dosyalar_klasor, IND, ad)
    d = bekle(k.DosyaIsi("kopyala", [str(a), str(a)], str(yeni)))
    assert d["hata"] is None and [Path(x).name for x in d["yollar"]] == ["Görüntüler", "Görüntüler (1)"]
    assert (yeni / "Görüntüler/ekran2.png").read_bytes() == (a / "ekran2.png").read_bytes()
    assert not [x for x in yeni.iterdir() if x.name.startswith(".atolye")]
    d = bekle(k.DosyaIsi("tasi", [str(yeni / "Görüntüler (1)/IŞIK.txt")], str(IND)))
    assert (IND / "IŞIK.txt").is_file() and not (yeni / "Görüntüler (1)/IŞIK.txt").exists(), d
    # Başka diske taşıma: kopya tamamlanınca aslı silinir
    if os.stat("/dev/shm").st_dev != G.stat().st_dev:
        baska = Path(tempfile.mkdtemp(prefix="atolye-dosyalar-", dir="/dev/shm"))
        try:
            d = bekle(k.DosyaIsi("tasi", [str(yeni / "Görüntüler (1)")], str(baska)))
            assert d["hata"] is None and (baska / "Görüntüler (1)/ekran2.png").is_file(), d
            assert not (yeni / "Görüntüler (1)").exists() and d["yapilan"] > 0
            # Taşınırken değişen ve eklenen dosyalar silinmez
            t = IND / "tasinan"
            (t / "alt").mkdir(parents=True)
            for ad in ("a", "b", "alt/c"):
                (t / ad).write_text(ad)
            asil_koy = k.yerine_koy

            def koy(*a, **kw):
                (t / "a").write_text("sonradan değişti")
                (t / "alt/yeni").write_text("sonradan eklendi")
                return asil_koy(*a, **kw)
            k.yerine_koy = koy
            d = bekle(k.DosyaIsi("tasi", [str(t)], str(baska)))
            k.yerine_koy = asil_koy
            assert d["hata"] is None and d["kalan"] == 1, d
            assert (t / "a").read_text() == "sonradan değişti" and (t / "alt/yeni").is_file()
            assert not (t / "b").exists() and not (t / "alt/c").exists() and (baska / "tasinan/alt/c").is_file()
            shutil.rmtree(t)
            # Anahtar klasörleri üst klasörle birlikte de çıkmaz
            d = bekle(k.DosyaIsi("kopyala", [str(G)], str(baska)))
            assert d["korunan"] == 2 and not d["hata"], d
            assert not (baska / G.name / "ev").exists() and not (baska / G.name / ".ssh").exists()
            assert (baska / G.name / "Resimler").is_dir()
        finally:
            shutil.rmtree(baska)
    assert "kendi içine" in hata(k.DosyaIsi, "tasi", [str(IND)], str(yeni))
    for yol in (G, G.parent, "/"):
        hata(k.DosyaIsi, "tasi", [str(yol)], str(yeni))
        hata(k.dosyalar_sil, [str(yol)])
    assert G.is_dir()
    # Durdurunca yarım dosya kalmaz, aslı durur
    buyuk = IND / "buyuk.bin"
    buyuk.write_bytes(os.urandom(1 << 20) * 64)
    asil = k.DosyaIsi._birini

    def yavas(self, p):
        self.dur.set()
        asil(self, p)
    k.DosyaIsi._birini = yavas
    d = bekle(k.DosyaIsi("kopyala", [str(buyuk)], str(yeni)))
    k.DosyaIsi._birini = asil
    assert d["durduruldu"] and not d["yollar"] and buyuk.is_file()
    assert sorted(x.name for x in yeni.iterdir()) == ["Görüntüler"]
    assert Path(k.dosyalar_adlandir(IND / "IŞIK.txt", "Işık 2.txt")["yol"]).is_file()
    (IND / "a.tar.gz").touch()
    assert k.bos_ad(IND, "a.tar.gz").name == "a (1).tar.gz"
    print("✓ taşıma: ad çakışması, başka disk, kendi içine, korunan klasörler, durdurma")


def cakisma():
    """Aynı anda aynı ada konan dosyalar birbirini ezmez."""
    from concurrent.futures import ThreadPoolExecutor
    from contextlib import nullcontext
    kaynak, hedef = IND / "kaynak", IND / "hedef"
    kaynak.mkdir()
    hedef.mkdir()
    for i in range(80):
        (kaynak / str(i)).write_text(str(i))
    kilit, k._YERLESTIRME = k._YERLESTIRME, nullcontext()  # aynı anda başka program da koyabilir
    with ThreadPoolExecutor(16) as h:
        list(h.map(lambda i: k.yerine_koy(kaynak / str(i), hedef, "rapor.pdf"), range(80)))
    k._YERLESTIRME = kilit
    assert sorted(int(x.read_text()) for x in hedef.iterdir()) == list(range(80))
    (hedef / "a").write_text("a")
    (hedef / "b").write_text("b")
    assert "zaten var" in hata(k.dosyalar_adlandir, hedef / "a", "b") and (hedef / "b").read_text() == "b"
    shutil.rmtree(kaynak)
    shutil.rmtree(hedef)
    print("✓ aynı anda aynı ad: hiçbiri ezilmez")


def cop():
    f = IND / "silinecek ğ%.txt"
    f.write_text("geri gelecek")
    r = k.dosyalar_sil([str(f), str(IND / "Yeni")])
    assert not f.exists() and not (IND / "Yeni").exists() and len(r["cop"]) == 2
    f.write_text("ikinci")
    k.dosyalar_sil([str(f)])
    d = k.dosyalar_cop()
    assert d["toplam"] == 3 and {o["asil"] for o in d["ogeler"]} == {str(f), str(IND / "Yeni")}
    f.write_text("üçüncü")
    y = k.dosyalar_cop_geri(r["cop"])["yollar"]
    assert Path(y[0]).name == "silinecek ğ% (1).txt" and Path(y[0]).read_text() == "geri gelecek"
    assert (IND / "Yeni/Görüntüler/ekran2.png").is_file() and f.read_text() == "üçüncü"
    # Çöpteki kayıt anahtar klasörünü gösteriyorsa oraya konmaz
    f.write_text("kötü")
    kunye = Path(k.dosyalar_sil([str(f)])["cop"][0])
    asil_kunye = kunye.read_text()
    kunye.write_text(f"[Trash Info]\nPath={G}/.ssh/authorized_keys\nDeletionDate=2026-01-01T00:00:00\n")
    assert "anahtar klasörü" in hata(k.dosyalar_cop_geri, [str(kunye)]) and not (G / ".ssh/authorized_keys").exists()
    kunye.write_text(asil_kunye)
    k.dosyalar_cop_geri([str(kunye)])
    f.write_text("üçüncü")
    # Biri silinemezse ötekiler silinir, geri alınabilir
    (IND / "x1").touch()
    d = k.dosyalar_sil([str(IND / "yok"), str(IND / "x1")])
    assert d["silinen"] == 1 and len(d["cop"]) == 1 and "yok" in d["hata"], d
    k.dosyalar_cop_sil(d["cop"])
    # Yabancı bir yol çöp diye silinemez
    assert k.dosyalar_cop_sil([str(f), str(G / ".local/share/Trash/info/../../x.trashinfo")])["silinen"] == 0
    assert k.dosyalar_cop_sil(None)["silinen"] == 1 and k.dosyalar_cop()["toplam"] == 0
    assert not list((G / ".local/share/Trash/files").iterdir())
    if shutil.which("gio"):  # masaüstünün çöpü de bunu okur
        k.dosyalar_sil([str(f)])
        import subprocess
        c = subprocess.run(["gio", "info", "-a", "trash::orig-path", "trash:///"], capture_output=True, text=True)
        assert c.returncode in (0, 1, 2)
        assert k.dosyalar_cop()["ogeler"][0]["asil"] == str(f)
    print("✓ çöp: geri alma, aynı ad, yabancı yol, boşaltma")


def kucuk():
    from PIL import Image
    p = G / "Resimler/foto.jpg"
    Image.effect_noise((3000, 2000), 60).convert("RGB").save(p, quality=90)
    f = k.kucuk_resim(p, 256)
    with Image.open(f) as im:
        assert im.size == (384, 256), im.size
    bas = time.monotonic()
    assert k.kucuk_resim(p, 256) == f and time.monotonic() - bas < .05
    im = Image.new("RGBA", (50, 40), (255, 0, 0, 0))
    im.save(G / "Resimler/saydam.png")
    assert k.kucuk_resim(G / "Resimler/saydam.png", 256)
    (G / "Resimler/bozuk.jpg").write_bytes(b"resim degil")
    assert k.kucuk_resim(G / "Resimler/bozuk.jpg", 256) is None and k.kucuk_resim(G / "Resimler/bozuk.jpg", 256) is None
    assert k.kucuk_resim(IND / "a.tar.gz", 256) is None
    if ff := shutil.which("ffmpeg"):
        import subprocess
        v = G / "Resimler/kisa.mp4"
        subprocess.run([ff, "-v", "error", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=5:duration=0.6", str(v)], check=True)
        with Image.open(k.kucuk_resim(v, 256)) as im:  # bir saniyeden kısa
            assert min(im.size) == 256, im.size
    print("✓ küçük resim: boy, önbellek, saydam, bozuk, kısa video")


async def hat():
    o = k.Kopru("ana-anahtar")
    with socket.socket() as x:
        x.bind(("127.0.0.1", 0))
        port = x.getsockname()[1]
    async with k.serve(o.baglanti, "127.0.0.1", port, process_request=o.http, max_size=64 << 20, create_connection=k.Hat):
        def al(yol, t="ana-anahtar", ek="", uc="al", **b):
            u = f"http://127.0.0.1:{port}/{uc}?" + urllib.parse.urlencode({"yol": str(yol), "t": t}) + ek
            try:
                with urllib.request.urlopen(urllib.request.Request(u, headers=b), timeout=20) as y:
                    return y.status, y.read()
            except urllib.error.HTTPError as e:
                return e.code, b""
        async def is_(f, *a, **kw):
            return await asyncio.to_thread(f, *a, **kw)
        buyuk = IND / "buyuk.bin"
        veri = buyuk.read_bytes()
        assert await is_(al, buyuk) == (200, veri)
        assert await is_(al, buyuk, Range="bytes=1000-") == (206, veri[1000:])
        (G / "ev/token").write_text("gizli")
        komsu = o.cihaz_kaydet({"kimlik": "komsu-kopru-0000001", "ad": "öteki", "tur": "kopru"})["token"]
        cihaz = o.cihaz_kaydet({"kimlik": "telefon-000000001", "ad": "telefon"})["token"]
        assert (await is_(al, buyuk, komsu))[0] == 403 and (await is_(al, buyuk, cihaz))[0] == 200
        for yol, t, kod in ((buyuk, "", 403), (buyuk, o.onizleme, 403), (G / "ev/token", "ana-anahtar", 404),
                            (IND, "ana-anahtar", 404)):
            assert (await is_(al, yol, t))[0] == kod, (yol, t)
        (IND / "kacak").symlink_to(G / "ev/token")
        assert (await is_(al, IND / "kacak"))[0] == 404
        kod, b = await is_(al, G / "Resimler/foto.jpg", ek="&en=256", uc="kucuk")
        assert kod == 200 and b[:2] == b"\xff\xd8"
        assert (await is_(al, IND / "a.tar.gz", uc="kucuk"))[0] == 404

        async def ac(kimlik, ad="yük ğ.bin", boyut=len(veri), klasor=IND, **ek):
            ws = await websockets.connect(f"ws://127.0.0.1:{port}", compression=None)
            await ws.send(json.dumps({"no": 1, "op": "hello", "token": "ana-anahtar", "abone": False, "yukleme": {
                "id": kimlik, "klasor": str(klasor), "ad": ad, "boyut": boyut, **ek}}))
            return ws, json.loads(await ws.recv())
        ws, y = await ac("yukleme-0001", zaman=1_600_000_000)
        assert y["sonuc"] == {"alinan": 0}
        P = 256 << 10
        for i in range(8):
            await ws.send(veri[i * P:(i + 1) * P])
        for i in range(8):
            y = json.loads(await ws.recv())
        assert y == {"alinan": 8 * P}
        ws.transport.abort()  # hat koptu
        await asyncio.sleep(.1)
        assert not (IND / "yük ğ.bin").exists()
        o.yuklemeler = k.Yuklemeler()  # köprü de yeniden başladı
        ws, y = await ac("yukleme-0001", zaman=1_600_000_000)
        assert y["sonuc"] == {"alinan": 8 * P}, y
        # Eski hat hâlâ açık görünürken yenisi gelir: eskisi bırakılır
        ws2, y = await ac("yukleme-0001", zaman=1_600_000_000)
        assert y["sonuc"] == {"alinan": 8 * P}, y
        await ws2.send(veri[8 * P:])
        await ws2.send(json.dumps({"son": True, "boyut": len(veri)}))
        assert json.loads(await ws2.recv()) == {"alinan": len(veri)}
        y = json.loads(await ws2.recv())
        assert y["bitti"] and Path(y["yol"]).name == "yük ğ.bin"
        assert hashlib.sha1(Path(y["yol"]).read_bytes()).digest() == hashlib.sha1(veri).digest()
        assert int(Path(y["yol"]).stat().st_mtime) == 1_600_000_000
        _, y2 = await ac("yukleme-0001")  # "bitti" haberi yolda kaybolduysa ikinci kopya oluşmaz
        assert y2["sonuc"] == {"bitti": True, "yol": y["yol"]}
        ws, _ = await ac("yukleme-0009", ad="surum.bin", zaman=5)
        await ws.send(b"eski")
        await ws.recv()
        ws, y = await ac("yukleme-0009", ad="surum.bin", zaman=6)  # aynı boyda ama arada değişti: baştan
        assert y["sonuc"] == {"alinan": 0}, y
        await ws.send(json.dumps({"vazgec": True}))
        await ws.recv()
        ws, _ = await ac("yukleme-0002", ad="vaz.bin")
        await ws.send(b"abc")
        await ws.recv()
        await ws.send(json.dumps({"vazgec": True}))
        assert json.loads(await ws.recv()) == {"vazgecildi": True}
        ws, y = await ac("yukleme-0003", ad="bos.txt", boyut=0)
        await ws.send(json.dumps({"son": True, "boyut": 0}))
        assert Path(json.loads(await ws.recv())["yol"]).stat().st_size == 0
        ws, y = await ac("yukleme-0004", ad="../../kacis.txt", boyut=None)
        await ws.send(b"abc")
        await ws.recv()
        await ws.send(json.dumps({"son": True, "boyut": 3}))
        assert Path(json.loads(await ws.recv())["yol"]).parent == IND
        ust = await o.istek(None, {"op": "dosyalar_klasor", "yol": str(IND), "ad": "Yeni", "benzersiz": True})
        assert Path(ust["yol"]).name == "Yeni (1)"
        ws, y = await ac("yukleme-0007", ad="a.txt", boyut=0, klasor=ust["yol"], alt="x/ğ")
        await ws.send(json.dumps({"son": True, "boyut": 0}))
        assert Path(json.loads(await ws.recv())["yol"]) == IND / "Yeni (1)/x/ğ/a.txt"
        _, y = await ac("yukleme-0008", ad="a.txt", boyut=0, alt="../..")
        assert "hata" in y
        ws, y = await ac("yukleme-0005", boyut=2)
        await ws.send(b"abcd")
        y = json.loads(await ws.recv())
        assert "değişti" in y["hata"]
        for kl, b in ((G / "ev", 1), (G / "yok", 1), (IND, 1 << 60)):
            _, y = await ac("yukleme-0006", klasor=kl, boyut=b)
            assert y["hata_ayrinti"]["kalici"], y
        assert not [x.name for x in IND.iterdir() if x.name.startswith(".atolye")]
        # İşler uygulamadan
        r = await o.istek(None, {"op": "dosyalar_is", "id": "i1", "tur": "kopyala", "yollar": [str(buyuk)], "hedef": str(G / "Resimler")})
        while not r["bitti"]:
            r = await o.istek(None, {"op": "dosyalar_is", "id": "i1"})
        assert r["yapilan"] == len(veri) and (G / "Resimler/buyuk.bin").is_file()
        r = await o.istek(None, {"op": "dosyalar_agac", "yollar": [str(IND / "Yeni"), str(buyuk)]})
        assert {d["goreli"] for d in r["dosyalar"]} >= {"Yeni/Görüntüler/ekran2.png", "buyuk.bin"}, r
        assert "dosyalar" in k.YETENEKLER
        y = k.panodaki_yerler([str(IND / "Yeni"), str(buyuk), str(G / "ev/token"), str(G / "yok")])
        assert [(d["ad"], d["klasor"]) for d in y] == [("Yeni", True), ("buyuk.bin", False)], y
    print("✓ hat: indirme (Range), yetki, kaldığı yerden yükleme, çift hat, vazgeçme, boş dosya, yer yok")


try:
    gezme()
    tasima()
    cakisma()
    cop()
    kucuk()
    asyncio.run(asyncio.wait_for(hat(), 90))
finally:
    shutil.rmtree(G, ignore_errors=True)
