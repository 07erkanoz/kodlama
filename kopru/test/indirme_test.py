"""Dosya sunumu: kaldığı yerden sürme (Range), değişmemiş dosyanın yeniden inmemesi (ETag)."""
import http.client, os, signal, socket, subprocess, sys, tempfile, time, urllib.parse
from pathlib import Path

R = Path(__file__).resolve().parents[1] / "atolye_kopru.py"
G = Path(tempfile.mkdtemp(prefix="atolye-indirme-"))
(G / "kok" / "p").mkdir(parents=True), (G / "ev").mkdir()
VERI = os.urandom(6_000_000)
buyuk, kucuk = G / "kok" / "p" / "a.apk", G / "kok" / "p" / "k.png"
buyuk.write_bytes(VERI), kucuk.write_bytes(VERI[:5000])
with socket.socket() as s:
    s.bind(("127.0.0.1", 0))
    PORT = s.getsockname()[1]
ORTAM = {**os.environ, "ATOLYE_EV": str(G / "ev"), "ATOLYE_KOK": str(G / "kok"), "ATOLYE_KIMLIK_YOK": "1"}


def al(p, **b):
    k = http.client.HTTPConnection("127.0.0.1", PORT, timeout=20)
    k.request("GET", "/dosya?" + urllib.parse.urlencode({"t": "deneme", "yol": str(p)}),
              headers={a.replace("_", "-"): v for a, v in b.items()})
    y = k.getresponse()
    return y.status, dict(y.getheaders()), y.read()


surec = subprocess.Popen([sys.executable, str(R), "--port", str(PORT), "--token", "deneme"], env=ORTAM,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(100):
        try:
            socket.create_connection(("127.0.0.1", PORT), 1).close()
            break
        except OSError:
            time.sleep(0.2)
    for p, veri in ((buyuk, VERI), (kucuk, VERI[:5000])):
        n = len(veri)
        kod, b, g = al(p)
        assert (kod, g) == (200, veri), (kod, len(g))
        e = b["ETag"]
        kod, b, g = al(p, Range=f"bytes={n // 3}-", If_Range=e)
        assert kod == 206 and g == veri[n // 3:] and b["Content-Range"] == f"bytes {n // 3}-{n - 1}/{n}", (kod, b)
        kod, _, g = al(p, Range="bytes=10-19")
        assert (kod, g) == (206, veri[10:20])
        kod, _, g = al(p, Range="bytes=-7")
        assert (kod, g) == (206, veri[-7:])
        kod, _, g = al(p, Range="bytes=10-", If_Range='"eski"')
        assert (kod, g) == (200, veri), "değişmiş dosya baştan verilmeli"
        kod, b, g = al(p, Range=f"bytes={n}-")
        assert kod == 416 and b["Content-Range"] == f"bytes */{n}"
        kod, _, g = al(p, If_None_Match=e)
        assert (kod, g) == (304, b"")
    os.utime(kucuk, (1, 1))
    assert al(kucuk, If_None_Match=e)[0] == 200
    bos = G / "kok" / "p" / "bos.txt"
    bos.write_bytes(b"")
    assert al(bos)[0] == 200
    assert al(G / "yok.txt")[0] == 404
    print("indirme: tamam")
finally:
    surec.send_signal(signal.SIGTERM)
    surec.wait(15)
    import shutil
    shutil.rmtree(G, ignore_errors=True)
