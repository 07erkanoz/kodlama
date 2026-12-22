#!/usr/bin/env python3
"""Cihaz başına anahtar, gerçek bir köprüyle: kaydolma, kendi anahtarıyla bağlanma, kaldırma (açık bağlantı, SSH
anahtarları, ana anahtarın değişmesi), engel. Ayrı ATOLYE_EV ve HOME.

Kullanım: python kopru/test/cihaz_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import socket
import subprocess
import sys
import tempfile
from pathlib import Path

from websockets.asyncio.client import connect

DEPO = Path(__file__).resolve().parents[2]
G = Path(tempfile.mkdtemp(prefix="atolye-cihaz-"))
EV = G / "ev"
TUNEL = "ssh-ed25519 " + "A" * 60 + "TUNEL"
KABUK = "ssh-ed25519 " + "A" * 60 + "KABUK"
BASKA = "ssh-ed25519 " + "A" * 60 + "BASKA baskasi@pc"


async def ana(port: int):
    async def ac(token):
        w = await connect(f"ws://127.0.0.1:{port}", max_size=None)
        return w, await iste(w, "hello", token=token)

    async def iste(w, op, **m):
        await w.send(json.dumps({"no": 5, "op": op, **m}))
        while True:
            y = json.loads(await asyncio.wait_for(w.recv(), 20))
            if y.get("no") == 5 and "ev" not in y:
                return y

    ilk = (EV / "token").read_text()
    pc, y = await ac(ilk)
    onizleme = y["sonuc"]["onizleme"]
    assert "cihaz_anahtari" in (await iste(pc, "durum"))["sonuc"]["yetenekler"]
    tel, _ = await ac(ilk)
    tanitim = {"kimlik": "a" * 32, "ad": "Fold", "tur": "android", "ssh": [TUNEL + " atolye-kopru@Fold", KABUK]}
    t1 = (await iste(tel, "cihaz_kaydet", **tanitim))["sonuc"]["token"]
    assert t1 != ilk and (await iste(tel, "cihaz_kaydet", **tanitim))["sonuc"]["token"] == t1, "aynı cihaza aynı anahtar"
    assert (await iste(tel, "cihaz_kaydet", kimlik="x"))["hata"]
    await tel.close()
    tel, y = await ac(t1)
    assert "sonuc" in y
    tab, _ = await ac(ilk)
    t2 = (await iste(tab, "cihaz_kaydet", kimlik="b" * 32, ad="Tablet", tur="android"))["sonuc"]["token"]
    await tab.close()
    tab, _ = await ac(t2)
    l = (await iste(tab, "cihaz_listesi"))["sonuc"]
    assert "token" not in json.dumps(l) and [(x["ad"], x["bagli"], x["bu"]) for x in l["cihazlar"]] == [
        ("Fold", True, False), ("Tablet", True, True)], l
    assert (await iste(tab, "cihaz_kaldir", kimlik="b" * 32))["hata"], "kendini kaldıramaz"
    # eski listede yalnız kayıtlı olmayanlar
    assert (await iste(tab, "kopru_cihazlari"))["sonuc"]["cihazlar"] == []

    r = (await iste(tab, "cihaz_kaldir", kimlik="a" * 32))["sonuc"]
    assert r["ssh"] == 2
    await asyncio.wait_for(tel.wait_closed(), 10)
    assert tel.close_code == 4401
    await asyncio.wait_for(pc.wait_closed(), 10)  # ana anahtarla bağlı olan yeni anahtarı okuyup döner
    await asyncio.wait_for(tab.wait_closed(), 10)
    assert tab.close_code == 1012, "kaldıran da yeni dosya anahtarı için yeniden bağlanır"
    ak = G / ".ssh" / "authorized_keys"
    assert ak.read_text() == BASKA + "\n" and ak.stat().st_mode & 0o777 == 0o600
    for eski in (t1, ilk, ""):
        w, y = await ac(eski)
        assert y.get("hata") == "yetkisiz", eski
        await w.close()
    yeni = (EV / "token").read_text()
    pc, y = await ac(yeni)
    assert yeni != ilk and "sonuc" in y
    tab, y = await ac(t2)
    assert "sonuc" in y and y["sonuc"]["onizleme"] != onizleme, "öteki cihaz etkilenmez"
    assert [x["ad"] for x in (await iste(tab, "cihaz_listesi"))["sonuc"]["engelli"]] == ["Fold"]
    assert (await iste(tab, "cihaz_engel_kaldir", kimlik="a" * 32))["sonuc"]["engelli"] == []
    assert (EV / "cihazlar.json").stat().st_mode & 0o77 == 0


async def tailscale():
    """Kaldırılan cihaz Tailscale'den kendiliğinden yeniden eşleşemez (sahte whois)."""
    os.environ.update(ATOLYE_EV=str(G / "ev2"), ATOLYE_KOK=str(G / "kok"))
    spec = importlib.util.spec_from_file_location("atolye_kopru", DEPO / "kopru" / "atolye_kopru.py")
    k = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(k)
    kp = k.Kopru("ana")

    async def ts(*a, **kw):
        if a[0] == "whois":
            return {"Node": {"StableID": "n-" + a[1]}, "UserProfile": {"ID": 7}}
        return {"Self": {"UserID": 7}}
    k.tailscale_json = ts
    assert await kp.ts_ayni_hesap("100.64.0.9")
    kp.cihaz_kaydet({"kimlik": "c" * 32, "ad": "Fold"}, "100.64.0.9")
    await kp.cihaz_kaldir("c" * 32)
    assert not await kp.ts_ayni_hesap("100.64.0.9") and await kp.ts_ayni_hesap("100.64.0.10")
    kp._ts_kimlik.clear()
    assert not await kp.ts_ayni_hesap("100.64.0.9"), "önbellek boşalınca da"


def main():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    for d in (EV, G / "kok", G / ".ssh"):
        d.mkdir(parents=True)
    ak = G / ".ssh" / "authorized_keys"
    ak.write_text(f'restrict,permitopen="127.0.0.1:8765",command="false" {TUNEL} atolye-kopru@Fold\n{BASKA}\n{KABUK} atolye@localhost\n')
    ak.chmod(0o600)
    (EV / "token").write_text("ana-" + os.urandom(9).hex())
    p = subprocess.Popen([sys.executable, str(DEPO / "kopru" / "atolye_kopru.py"), "--port", str(port)],
                         env={"PATH": "/usr/bin:/bin", "HOME": str(G), "ATOLYE_EV": str(EV), "LANG": "C.UTF-8",
                              "ATOLYE_KOK": str(G / "kok"), "ATOLYE_KIMLIK_YOK": "1"},
                         stdout=open(G / "gunluk", "w"), stderr=subprocess.STDOUT)
    try:
        import time
        for _ in range(100):
            with socket.socket() as s:
                if s.connect_ex(("127.0.0.1", port)) == 0:
                    break
            time.sleep(0.1)
        asyncio.run(ana(port))
    except BaseException:
        print((G / "gunluk").read_text()[-3000:])
        raise
    finally:
        p.terminate()
        p.wait(15)
    asyncio.run(tailscale())
    print("tamam")


if __name__ == "__main__":
    main()
