#!/usr/bin/env python3
"""Bağlantı canlılığı: yavaş hatta büyük veri geçerken köprü bağlantıyı kesmez, ölen hattı fark eder; ölü tünel
sağlam sayılmaz. Kullanım: python kopru/test/hat_test.py"""
import asyncio
import os
import sys
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-hat-"))
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G), ATOLYE_KIMLIK_YOK="1")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402
from websockets.asyncio.client import connect  # noqa: E402

DONDU = False


async def vekil(hedef: int, hiz: int):
    async def pompa(r, w):
        try:
            while b := await r.read(4096):
                while DONDU:
                    await asyncio.sleep(.02)
                w.write(b)
                await w.drain()
                await asyncio.sleep(len(b) / hiz)
        except OSError:
            pass
        finally:
            w.close()

    async def bag(r, w):
        r2, w2 = await asyncio.open_connection("127.0.0.1", hedef, limit=8192)
        await asyncio.gather(pompa(r, w2), pompa(r2, w))
    s = await asyncio.start_server(bag, "127.0.0.1", 0, limit=8192)
    return s, s.sockets[0].getsockname()[1]


async def ana():
    global DONDU
    k.Hat.ARALIK, k.Hat.YOKLAMA, k.Hat.OLU = .1, .3, 4.0  # gerçekte 5, 20, 80 sn
    kapandi = asyncio.Event()

    async def isle(ws):
        try:
            async for m in ws:
                await ws.send(os.urandom(int(m)) if isinstance(m, str) else str(len(m)))
        except k.ConnectionClosed:
            pass
        finally:
            kapandi.set()
    async with k.serve(isle, "127.0.0.1", 0, create_connection=k.Hat, max_size=None, ping_interval=20,
                       ping_timeout=60) as s:
        v, port = await vekil(s.sockets[0].getsockname()[1], 400 * 1024)
        async with connect(f"ws://127.0.0.1:{port}", max_size=None, ping_interval=None, compression=None) as w:
            await w.send("1000000")
            assert len(await asyncio.wait_for(w.recv(), 20)) == 1000000
            await w.send(os.urandom(1000000))
            assert await asyncio.wait_for(w.recv(), 20) == "1000000"
            await asyncio.sleep(5)  # boşta duran sağlam hat açık kalır
            assert not kapandi.is_set()
            DONDU = True
            await asyncio.wait_for(kapandi.wait(), 9)
            DONDU = False
        v.close()
    # Tünel: portu açık ama karşıya ulaşmayan bağlantı sağlam sayılmaz
    async def sus(r, w):
        await asyncio.sleep(30)

    async def yanit(r, w):
        await r.readline()
        w.write(b"HTTP/1.1 200 OK\r\n\r\natolye")
        w.close()
    t = k.Tunel({}, 1)
    asil, sureli = asyncio.wait_for, []
    k.asyncio.wait_for = lambda c, s: asil(c, .5 if s in (6, 20) else s)
    for islev, beklenen in ((sus, False), (yanit, True)):
        ss = await asyncio.start_server(islev, "127.0.0.1", 0)
        t.yerel_port = ss.sockets[0].getsockname()[1]
        assert await t.saglam() is beklenen, islev
        ss.close()
    # Yanıt gelmiyor ama tünelden veri akıyor (büyük dosya iniyor): sağlamdır. Akmıyorsa ölüdür.
    if sys.platform == "linux":
        ss = await asyncio.start_server(sus, "127.0.0.1", 0)
        t.yerel_port = ss.sockets[0].getsockname()[1]
        for komut, beklenen in (("dd if=/dev/zero of=/dev/null bs=64k", True), ("sleep 30", False)):
            t.surec = await asyncio.create_subprocess_exec("sh", "-c", "exec " + komut)
            await asyncio.sleep(.1)
            assert await t.saglam() is beklenen, komut
            t.surec.kill()
            await t.surec.wait()
        ss.close()
    k.asyncio.wait_for = asil
    t.yerel_port = k.bos_port()
    assert await t.saglam() is False


asyncio.run(ana())
print("✓ bağlantı canlılığı testi geçti")
