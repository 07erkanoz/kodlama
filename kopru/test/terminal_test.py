#!/usr/bin/env python3
"""Terminal geçmişi: başı atılınca açık kipler (tam ekran, fare) unutulmaz, hangi olaya kadar olduğu söylenir."""
import asyncio, importlib.util, os, tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-term-"))
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
spec = importlib.util.spec_from_file_location("k", Path(__file__).resolve().parents[1] / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)


class Sahte:
    sira = 0

    def __init__(self):
        self.olaylar = []

    def yayinla(self, e):
        self.sira += 1
        self.olaylar.append(e)


async def main():
    s = Sahte()
    t = k.Terminal(s, G, 46, 30, argv=["sh", "-c", "stty size; cat >/dev/null"])
    for _ in range(100):
        if "30 46" in "".join(t.gecmis):
            break
        await asyncio.sleep(.05)
    e = t.ekran()
    assert "30 46" in e["veri"] and not e["kesik"] and e["canli"] and e["sira"] == s.sira, e

    t.GECMIS_SINIRI = 1000
    for p in ("\x1b[?1049h\x1b[?1000;1006h\x1b[?25l", "\x1b[?25h\x1b[?1003h", "x" * 600, "\x1b[?1003l" + "y" * 600):
        t._al(p.encode())
    e = t.ekran()
    assert e["kesik"] and "x" not in e["veri"] and e["veri"].endswith("y"), e
    # atılan başın son hâli önce, kalanlar sonra
    assert e["veri"].startswith("\x1b[?1049h\x1b[?1000h\x1b[?1006h\x1b[?25h\x1b[?1003h\x1b[?1003l"), e["veri"][:80]
    # kip, çıktının iki parçasına bölünmüş gelse de tanınır; yarısı ekrana yazı olarak düşmez
    t2 = k.Terminal(s, G, 46, 30, argv=["cat"])
    t2.GECMIS_SINIRI = 1000
    for p in ("\x1b[?10", "49h" + "a" * 900, "b" * 900, "c" * 900):
        t2._al(p.encode())
    assert t2.ekran()["veri"] == "\x1b[?1049h" + "c" * 900, t2.ekran()["veri"][:60]
    for _ in range(300):  # bitmeyen dizi belleği büyütmez
        t2._al(("\x1b[" if not _ else "") .encode() + b"1" * 100)
    assert len(t2.ekran()["veri"]) < 1300
    t2.kapat()
    t.kapat()


asyncio.run(asyncio.wait_for(main(), 30))
print("✓ terminal testi geçti")
