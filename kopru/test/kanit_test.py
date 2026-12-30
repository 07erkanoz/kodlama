#!/usr/bin/env python3
"""Karşılıklı tanıma, gerçek bir köprüyle: anahtar hatta hiç görünmez, porttaki yabancı program anahtarı alamaz, eski
istemci çalışmayı sürdürür, dosya imzaları yalnız kendi dosyasını açar. Ayrı ATOLYE_EV ve HOME.

Kullanım: python kopru/test/kanit_test.py
"""
from __future__ import annotations

import asyncio
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from websockets.asyncio.client import connect
from websockets.asyncio.server import serve

DEPO = Path(__file__).resolve().parents[2]
G = Path(tempfile.mkdtemp(prefix="atolye-kanit-"))
EV, KOK = G / "ev", G / "kok"
(KOK / "p").mkdir(parents=True)
os.environ.update(ATOLYE_EV=str(G / "ic"), ATOLYE_KOK=str(KOK), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
sys.path.insert(0, str(DEPO / "kopru"))
import atolye_kopru as k  # noqa: E402


def bos_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


async def yanit(w, no=1):
    while True:
        y = json.loads(await asyncio.wait_for(w.recv(), 10))
        if y.get("no") == no and "ev" not in y:
            return y


def http(port, adres, basliklar=None, /, **q):
    r = urllib.request.Request(f"http://127.0.0.1:{port}{adres}?" + urllib.parse.urlencode(q), headers=basliklar or {})
    try:
        with urllib.request.urlopen(r, timeout=10) as y:
            return y.status, y.read()
    except urllib.error.HTTPError as e:
        return e.code, b""


async def gercek(port: int, token: str):
    ws = f"ws://127.0.0.1:{port}"
    async with connect(ws) as w:
        assert await k.selamla(w, token)
        assert "sonuc" in await yanit(w)
        await w.send(json.dumps({"no": 2, "op": "cihaz_kaydet", "kimlik": "a" * 32, "ad": "Fold", "tur": "android"}))
        cihaz = (await yanit(w, 2))["sonuc"]["token"]
    assert cihaz.startswith(k.ANAHTAR_ONEKI)
    async with connect(ws) as w:
        assert await k.selamla(w, cihaz) and "sonuc" in await yanit(w), "cihazın kendi anahtarı"
    async with connect(ws) as w:  # tanınmayan anahtar: köprü yeni olduğunu söyler, düz anahtara dönülmez
        try:
            await k.selamla(w, "yanlis")
            raise AssertionError("kabul edildi")
        except PermissionError:
            pass
    for bozuk in ({"kanit": "0" * 64}, {}, {"kanit": None, "token": token}):
        async with connect(ws) as w:  # izi bilen ama anahtarı bilmeyen
            await w.send(json.dumps({"no": 0, "op": "selam", "iz": k.anahtar_izi(token), "n": "ab" * 16}))
            assert (await yanit(w, 0))["sonuc"]["kanit"]
            await w.send(json.dumps({"no": 1, "op": "hello", **bozuk}))
            assert (await yanit(w)).get("hata"), bozuk
    async with connect(ws) as w:  # selamdan sonra hello dışında bir şey yapılamaz
        await w.send(json.dumps({"no": 0, "op": "selam", "iz": k.anahtar_izi(token), "n": "ab" * 16}))
        await yanit(w, 0)
        await w.send(json.dumps({"no": 1, "op": "durum"}))
        assert (await yanit(w)).get("hata")
    for n in ("", "kısa", "zz" * 16, None):
        async with connect(ws) as w:
            await w.send(json.dumps({"no": 0, "op": "selam", "iz": k.anahtar_izi(token), "n": n}))
            assert (await yanit(w, 0)).get("hata"), n
    async with connect(ws) as w:  # eski uygulama
        await w.send(json.dumps({"no": 1, "op": "hello", "token": token}))
        assert "sonuc" in await yanit(w)

    # dosya imzaları
    d, e = KOK / "p/a.txt", KOK / "p/b.txt"
    d.write_text("iç")
    e.write_text("öteki")
    gun = int(time.time() // 86400)

    def imza(islem, yol, t=token, g=gun):
        return f"i.{k.anahtar_izi(t)}.{g}." + k.anahtar_kaniti(t, "dosya", islem, g, yol)

    def al(yol, islem, dosya):
        return asyncio.to_thread(http, port, islem, yol=str(dosya), t=yol)
    assert (await al(imza("dosya", str(d)), "/dosya", d)) == (200, "iç".encode())
    assert (await al(imza("al", str(d), cihaz), "/al", d))[0] == 200
    for t, islem, dosya in ((imza("dosya", str(d)), "/dosya", e), (imza("dosya", str(d)), "/al", d),
                            (imza("al", str(d)), "/dosya", d), (imza("dosya", str(d), g=gun - 5), "/dosya", d),
                            (imza("dosya", str(d), "baska"), "/dosya", d), ("i.a.b", "/dosya", d), ("i.a.b.c", "/al", d),
                            (imza("dosya", str(d))[:-1] + "ş", "/dosya", d)):
        assert (await al(t, islem, dosya))[0] == 403, (t, islem)
    s, _ = await asyncio.to_thread(http, port, f"/s/{urllib.parse.quote(imza('dosya', str(d)))}{d}")
    assert s == 403, "imza sayfa adresinde geçmez"

    # Android izin ekranının yolu
    n = "cd" * 16
    s, y = await asyncio.to_thread(http, port, "/selam", iz=k.anahtar_izi(token), n=n)
    y = json.loads(y)
    assert s == 200 and y["kanit"] == k.anahtar_kaniti(token, "kopru", n, y["n"])
    q = {"paket": "com.ornek", "ad": "Örnek", "imza": "AB"}
    yol = "/istemci?" + urllib.parse.urlencode(q)
    assert (await asyncio.to_thread(http, port, "/istemci", {"X-Atolye-Kanit": f"{y['n']}." + k.anahtar_kaniti(
        token, "uygulama", n, y["n"], yol + "x")}, **q))[0] == 403, "başka istek için verilmiş kanıt"
    s, y = await asyncio.to_thread(http, port, "/selam", iz=k.anahtar_izi(token), n=n)
    y = json.loads(y)
    b = {"X-Atolye-Kanit": f"{y['n']}." + k.anahtar_kaniti(token, "uygulama", n, y["n"], yol)}
    s, r = await asyncio.to_thread(http, port, "/istemci", b, **q)
    assert s == 200 and json.loads(r)["token"].startswith(k.ANAHTAR_ONEKI)
    assert (await asyncio.to_thread(http, port, "/istemci", b, **q))[0] == 403, "kanıt bir kez geçer"
    assert (await asyncio.to_thread(http, port, "/selam", iz=k.anahtar_izi(cihaz), n=n))[0] == 403


async def sahte(token: str):
    """Porttaki yabancı program: ne gönderirse göndersin anahtarı alamaz."""
    gelen, cevap = [], [None]

    async def dinle(w):
        async for m in w:
            gelen.append(m)
            y = cevap[0](json.loads(m))
            if y is None:
                return await w.close(4401, "yetkisiz")
            await w.send(json.dumps(y))
    port = bos_port()
    async with serve(dinle, "127.0.0.1", port):
        cevap[0] = lambda m: {"no": m["no"], "sonuc": {"n": "ab" * 16, "kanit": "0" * 64}}
        async with connect(f"ws://127.0.0.1:{port}") as w:
            try:
                await k.selamla(w, token)
                raise AssertionError("sahte köprüye inanıldı")
            except k.SahteKopru:
                pass
        # eski köprü gibi davranan: yeni anahtarla da, bir kez kanıt vermiş köprüyle de düz anahtara dönülmez
        cevap[0] = lambda m: {"no": m["no"], "hata": "yetkisiz", "kod": "izin_yok"} if m["op"] == "selam" else {
            "no": m["no"], "sonuc": {}}
        ev = G / "yerel"
        ev.mkdir()
        (ev / "token").write_text(token)
        for hazirla in (lambda: None, lambda: ((ev / "token").write_text("eski-anahtar"),
                                               (ev / k.KANIT_DOSYASI).write_text("1"))):
            hazirla()
            async with connect(f"ws://127.0.0.1:{port}") as w:
                try:
                    await k.yerel_selam(ev, w)
                    raise AssertionError("eskiye dönüldü")
                except k.SahteKopru:
                    pass
        for t, kanitli in ((token, False), ("eski-anahtar", True)):
            kanal = k.AdbKanali("127.0.0.1", port, t, "Fold", kanitli)
            try:
                await kanal._baglan()
                raise AssertionError("adb kanalı eskiye döndü")
            except k.SahteKopru:
                pass
        assert not any(token in m or "eski-anahtar" in m for m in gelen), gelen
        # gerçekten eski köprü ve eski anahtar: bugünkü gibi çalışır
        (ev / k.KANIT_DOSYASI).unlink()
        async with connect(f"ws://127.0.0.1:{port}") as w:
            await k.yerel_selam(ev, w)
            assert "sonuc" in await yanit(w)


async def ana():
    port = bos_port()
    p = subprocess.Popen([sys.executable, str(DEPO / "kopru/atolye_kopru.py"), "--port", str(port)],
                         env={**os.environ, "ATOLYE_EV": str(EV)}, stdout=subprocess.DEVNULL)
    try:
        for _ in range(100):
            await asyncio.sleep(.1)
            if (EV / k.KANIT_DOSYASI).exists():
                break
        token = (EV / "token").read_text().strip()
        assert token.startswith(k.ANAHTAR_ONEKI), "yeni kurulumun anahtarı"
        await gercek(port, token)
        await sahte(token)
    finally:
        p.terminate()
        p.wait(10)
    print("kanıt: tamam")


asyncio.run(ana())
