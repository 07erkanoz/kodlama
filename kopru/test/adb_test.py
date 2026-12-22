#!/usr/bin/env python3
"""Telefonun adb'si: ölü ve çift kayıtların silinmesi, portun kendiliğinden bulunması, eşleşme, hata türleri.
Sahte adb ile; gerçek telefona ve adb sunucusuna dokunmaz.

Kullanım: python kopru/test/adb_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import os
import tempfile
from pathlib import Path

GECICI = Path(tempfile.mkdtemp(prefix="atolye-adb-"))
os.environ.update(ATOLYE_EV=str(GECICI / "ev"), ATOLYE_KOK=str(GECICI / "kok"))
(GECICI / "kok").mkdir(parents=True)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)

# Gerçek telefondan (Android 17): adbd her adreste 42001'i dinliyor; ötekiler başka uygulamalar.
PROC = """  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 00000000000000000000000000000000:A411 00000000000000000000000000000000:0000 0A 0:0 00:0 0  2000 0 1
   1: 00000000000000000000000000000000:2378 00000000000000000000000000000000:0000 0A 0:0 00:0 0 10345 0 1
   2: E004022A2D92C10AD86FF31852522807:22C4 00000000000000000000000000000000:0000 0A 0:0 00:0 0  1000 0 1
   3: 00000000000000000000000000000000:9C41 00000000000000000000000000000000:0000 0A 0:0 00:0 0  1000 0 1
"""


class SahteAdb:
    def __init__(self):
        self.cihazlar, self.port, self.esli, self.pencere, self.cagrilar = {}, 42001, True, None, []

    async def __call__(self, *a, sure=30):
        self.cagrilar.append(a)
        if a[0] == "devices":
            return 0, "List of devices attached\n" + "".join(
                f"{s}  {d} model:SM_F976B\n" for s, d in self.cihazlar.items()), ""
        if a[0] == "disconnect":
            self.cihazlar.pop(a[1], None)
        if a[0] == "connect":
            if a[1] != f"127.0.0.1:{self.port}":
                return 0, f"failed to connect to {a[1]}", ""
            if not self.esli:
                return 0, f"failed to authenticate to {a[1]}", ""
            self.cihazlar[a[1]] = "device"
            return 0, f"connected to {a[1]}", ""
        if a[0] == "pair":
            if a[1] == f"127.0.0.1:{self.pencere}" and a[2] == "123456":
                self.esli = True
                return 0, "Successfully paired", ""
            return 1, "", "error: protocol fault"
        return 0, "", ""


async def ana():
    p = k.adbd_dinleme_portlari
    assert p([PROC]) == [42001] and p([PROC], uid_=k.SISTEM_UID) == [40001], "bağlantı-yerel adres elenir"
    assert k.adb_eslesme_portlari("adb-x\t_adb-tls-pairing._tcp\t100.90.1.2:40001") == [40001], "Tailscale IP'si önemsiz"

    kopru, adb = k.Kopru.__new__(k.Kopru), SahteAdb()
    kopru._adb, kopru.adb_kanali = adb, None
    kopru._adb_kilidi, kopru._adb_izin_verildi = asyncio.Lock(), False
    k.TERMUX, k.shutil.which = True, lambda *a, **kw: "/usr/bin/adb"
    acik = {42001}

    async def acik_portlar(aralik, *a, **kw):
        return [x for x in aralik if x in acik]

    async def adaylar(eslesme=False):
        return ([adb.pencere] if adb.pencere else []) if eslesme else sorted(acik)
    k.acik_yerel_portlar, kopru._adb_port_adaylari = acik_portlar, adaylar

    # port değişmiş: eski kayıt "offline" kalmış. Silinir, yeni porta bağlanılır, tek cihaz kalır.
    adb.cihazlar = {"127.0.0.1:38399": "offline"}
    d = await kopru.adb_islem("adb_baglan", {})
    assert list(adb.cihazlar) == ["127.0.0.1:42001"] and d["cihazlar"][0]["durum"] == "device"
    assert any("pm" in c and "grant" in c for c in adb.cagrilar) and d["kendi_izni"]
    # adb'nin kendi eklediği ikinci kayıt da silinir ("more than one device")
    adb.cihazlar["adb-R5C._adb-tls-connect._tcp"] = "device"
    d = await kopru.adb_islem("adb_durum", {})
    assert [c["seri"] for c in d["cihazlar"]] == ["127.0.0.1:42001"] == list(adb.cihazlar)
    # yanıt veren bağlanmakta olan kayda dokunulmaz
    adb.cihazlar = {"127.0.0.1:42001": "offline"}
    await kopru.adb_islem("adb_durum", {})
    assert adb.cihazlar

    async def tur(op, **m):
        try:
            await kopru.adb_islem(op, m)
        except Exception as e:  # noqa: BLE001
            return getattr(e, "ayrinti", {}).get("tur") or type(e).__name__
        return None

    adb.cihazlar, adb.esli = {}, False
    assert await tur("adb_baglan") == "adb_eslesme_gerek" and not adb.cihazlar
    acik.clear()
    assert await tur("adb_baglan") == "adb_kapali"
    acik.add(42001)
    # kod bildirimden: port yok, pencere kendiliğinden bulunur; IP'li yazım da olur
    assert await tur("adb_esle", kod="123456") == "RuntimeError", "pencere kapalı"
    adb.pencere = 40001
    assert await tur("adb_esle", kod="12345") == "ValueError"
    assert await tur("adb_esle", kod="123 456") is None and "127.0.0.1:42001" in adb.cihazlar
    adb.cihazlar, adb.esli = {}, False
    assert await tur("adb_esle", kod="123456", port="100.90.1.2:40001") is None

    # paylaşım: aynı hedef yeniden istenirse açık kanal kopmaz
    acilan = []

    class Kanal:
        def __init__(self, h, p_, t, c):
            self.host, self.hport, self.token, self.port, self.acik, self.hata = h, p_, t, 15037, True, ""

        async def ac(self):
            acilan.append(self)

        async def kapat(self):
            self.acik = False
    k.AdbKanali = Kanal
    h = {"host": "127.0.0.1", "port": 5000, "token": "t"}
    await kopru.adb_islem("adb_paylas", {"acik": True, "hedef": h})
    await kopru.adb_islem("adb_paylas", {"acik": True, "hedef": dict(h)})
    assert len(acilan) == 1 and acilan[0].acik
    await kopru.adb_islem("adb_paylas", {"acik": True, "hedef": {**h, "port": 5001}})
    assert len(acilan) == 2 and not acilan[0].acik
    d = await kopru.adb_islem("adb_paylas", {"acik": False})
    assert d["paylasim"] is None and not acilan[1].acik
    print("tamam")


if __name__ == "__main__":
    asyncio.run(ana())
