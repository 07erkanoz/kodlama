"""Termux'ta köprünün kendi Tailscale'i: indirme (özetle), giriş adresi, makine listesi, yerel kapıdan bağlantı,
köprü yeniden açılınca sürdürme; PC'de iznin kendiliğinden açık olması. Sahte Tailscale ile, hesaba bağlanmaz.

ATOLYE_GERCEK_TS=1: bu makinedeki gerçek tailscaled ile ayrı klasörde giriş adresine kadar gider (giriş yapılmaz)."""
import asyncio
import contextlib
import hashlib
import http.server
import importlib.util
import io
import json
import os
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-ts-"))
GERCEK = os.environ.get("ATOLYE_GERCEK_TS") == "1"
for ad in ("ev", "kok", "home", "paket"):
    (G / ad).mkdir()

CLI = f"""#!{sys.executable}
import json, socket, sys, time
a = [x for x in sys.argv[1:] if not x.startswith("--socket=")]
s = socket.socket(socket.AF_UNIX)
try:
    s.connect([x for x in sys.argv if x.startswith("--socket=")][0][9:])
except OSError:
    sys.exit("tailscaled is not running")
if a[0] == "nc":
    import os, threading
    s.sendall(f"POST /localapi/v0/dial HTTP/1.1\\r\\nDial-Host: {{a[1]}}\\r\\nDial-Port: {{a[2]}}\\r\\n\\r\\n".encode())
    bas = b""
    while not bas.endswith(b"\\r\\n\\r\\n"): bas += s.recv(1) or sys.exit("kapandi")
    if b" 101 " not in bas: sys.exit("dial failure")
    def yukari():
        while p := os.read(0, 65536): s.sendall(p)
        s.shutdown(socket.SHUT_WR)
    threading.Thread(target=yukari, daemon=True).start()
    while p := s.recv(65536): os.write(1, p)
    os._exit(0)
s.sendall((" ".join(a) + "\\n\\r\\n\\r\\n").encode())
b = s.makefile("rb").read()
sys.stdout.write(b.decode())
if a[0] == "logout" and b:
    sys.exit("cikis reddedildi")
if a[0] == "up" and b != b"tamam":
    sys.exit("up: giris reddedildi")
"""
SUNUCU = f"""#!{sys.executable}
import asyncio, json, os, sys
sok = [x for x in sys.argv if x.startswith("--socket=")][0][9:]
durum = [x for x in sys.argv if x.startswith("--statedir=")][0][11:]
os.makedirs(durum, exist_ok=True)
hal = {{"url": ""}}
def girildi(): return os.path.exists(durum + "/hesap")
def makine(ad, **k):
    return {{"HostName": ad, "DNSName": ad + ".tail1.ts.net.", "TailscaleIPs": ["100.99.0.1"], "OS": "linux", "Online": True, **k}}
async def gelen(o, y):
    istek = (await o.readuntil(b"\\r\\n\\r\\n")).decode()
    if istek.startswith("status"):
        j = {{"BackendState": "Running" if girildi() else "NeedsLogin", "AuthURL": hal["url"], "Self": makine("atolye-tablet") if girildi() else {{}}}}
        if "--peers=false" not in istek and girildi():
            j["Peer"] = {{"1": makine("kapali", Online=False), "2": makine("baska"), "3": makine("ofis"), "4": makine("fold", OS="android"),
                         "5": makine("atolye-mobil-fold"), "6": makine("atolye-ofis", Online=False)}}
        y.write(json.dumps(j).encode())
    elif istek.startswith("logout") and os.path.exists(durum + "/cikma"):
        y.write(b"hayir")
    elif istek.startswith("logout"):
        os.remove(durum + "/hesap"); hal["url"] = ""
    elif istek.startswith("up"):
        open(durum + "/up", "w").write(istek)
        hal["url"] = "https://login.tailscale.com/a/deneme"
        while not girildi(): await asyncio.sleep(.05)
        y.write(b"tamam")
    elif istek.startswith("POST /localapi/v0/dial"):
        b = dict(x.split(": ", 1) for x in istek.split("\\r\\n")[1:] if ": " in x)
        if b["Dial-Host"] != "ofis.tail1.ts.net":
            y.write(b"HTTP/1.1 502 Bad Gateway\\r\\n\\r\\ndial failure"); await y.drain(); y.close(); return
        uo, uy = await asyncio.open_connection("127.0.0.1", {{KOPRU}} if b["Dial-Port"] == "8765" else int(b["Dial-Port"]))
        y.write(b"HTTP/1.1 101 Switching Protocols\\r\\nUpgrade: ts-dial\\r\\n\\r\\n")
        async def tasi(a, b):
            while p := await a.read(65536):
                b.write(p); await b.drain()
            b.close()
        await asyncio.gather(tasi(o, uy), tasi(uo, y))
        return
    await y.drain(); y.close()
async def main():
    async with await asyncio.start_unix_server(gelen, sok) as s: await s.serve_forever()
asyncio.run(main())
"""


def paket(kopru_port: int, bozuk: bool = False):
    b = io.BytesIO()
    with tarfile.open(fileobj=b, mode="w:gz") as t:
        for ad, govde in (("tailscale", CLI), ("tailscaled", SUNUCU.replace("{KOPRU}", str(kopru_port)))):
            veri = Path(shutil.which(ad)).read_bytes() if GERCEK else govde.encode()
            u = tarfile.TarInfo(f"tailscale_1.2.3_x/{ad}")
            u.size = len(veri)
            t.addfile(u, io.BytesIO(veri))
        u = tarfile.TarInfo("../../kacak")
        t.addfile(u, io.BytesIO(b""))
    (G / "paket/tailscale_1.2.3_x.tgz").write_bytes(b.getvalue())
    (G / "paket/tailscale_1.2.3_x.tgz.sha256").write_text("0" * 64 if bozuk else hashlib.sha256(b.getvalue()).hexdigest())


class Sunan(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a):
        super().__init__(*a, directory=str(G / "paket"))

    def do_GET(self):
        if self.path == "/?mode=json":
            v = json.dumps({"Tarballs": dict.fromkeys(("amd64", "arm64", "arm", "386"), "tailscale_1.2.3_x.tgz")}).encode()
            self.send_response(200)
            self.end_headers()
            self.wfile.write(v)
        else:
            super().do_GET()

    def log_message(self, *_):
        pass


http_sunucu = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Sunan)
threading.Thread(target=http_sunucu.serve_forever, daemon=True).start()
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G / "home"), ATOLYE_KIMLIK_YOK="1",
                  ATOLYE_TS_IC="1", ATOLYE_TS_PAKET=f"http://127.0.0.1:{http_sunucu.server_port}/")
from websockets.asyncio.client import connect  # noqa: E402
from websockets.asyncio.server import serve  # noqa: E402
from websockets.exceptions import ConnectionClosed  # noqa: E402

yol = Path(__file__).resolve().parents[1] / "atolye_kopru.py"
spec = importlib.util.spec_from_file_location("atolye_kopru", yol)
k = importlib.util.module_from_spec(spec)
sys.modules["atolye_kopru"] = k
spec.loader.exec_module(k)


async def bekle(kosul, sn=12):
    for _ in range(int(sn / .05)):
        if y := await kosul():
            return y
        await asyncio.sleep(.05)
    raise AssertionError("beklenen olmadı")


def surec() -> list[int]:
    r = subprocess.run(["pgrep", "-f", str(G / "ev/tailscale/tailscaled")], capture_output=True, text=True).stdout.split()
    return [int(x) for x in r]


async def main():
    async def saglik(o, y):
        await o.readuntil(b"\r\n\r\n")
        y.write(b"HTTP/1.1 200 OK\r\n\r\n")
        await y.drain()
        await asyncio.sleep(.05)  # gövde ayrı gelir
        y.write(b"atolye 9.9.9")
        await y.drain()
        y.close()
    gelen = []

    async def pc(ws):
        with contextlib.suppress(ConnectionClosed):
            await yanitla(ws)

    async def yanitla(ws):
        while x := await ws.recv():
            gelen.append(json.loads(x) if len(x) < 1000 else len(x))
            await ws.send(json.dumps({"no": 1, "sonuc": {"token": "yeni", "makine": "ofis"}}) if len(x) < 1000 else x)
    kopru = await serve(pc, "127.0.0.1", 0, max_size=1 << 24)
    saglikli = await asyncio.start_server(saglik, "127.0.0.1", 0)
    port = kopru.sockets[0].getsockname()[1]
    kp = k.Kopru("jeton")
    ic = kp.ts_ic
    iste = lambda op, **a: kp.istek(None, {"op": op, **a})  # noqa: E731

    assert "ts_ic" in k.YETENEKLER
    d = await iste("ts_ic_durum")
    assert not d["kurulu"] and not d["bagli"] and not d["suruyor"], d
    # bozuk inen paket kurulmaz, nedeni söylenir
    paket(saglikli.sockets[0].getsockname()[1], bozuk=True)
    await iste("ts_ic_gir", ad="x")
    d = await bekle(lambda: _bitti(iste))
    assert "bozuk" in d["hata"] and not d["kurulu"], d

    paket(saglikli.sockets[0].getsockname()[1])
    for sn in (.02, .02, .3, .05, .1, .15):  # vazgeçilip hemen yeniden: indirmeler ve süreçler birbirini bozmaz
        await iste("ts_ic_gir", ad="x")
        await asyncio.sleep(sn)
        await iste("ts_ic_iptal")
    await iste("ts_ic_gir", ad="Büyük Tablet'im")
    d = await bekle(lambda: _alan(iste, "url"), 40)
    assert d["url"].startswith("https://login.tailscale.com/") and d["kurulu"] and not d["bagli"], d
    assert len(surec()) == 1, surec()
    assert not (G / "kacak").exists() and not (G / "ev/kacak").exists()
    if GERCEK:
        await iste("ts_ic_iptal")
        assert not (await iste("ts_ic_durum"))["suruyor"]
        print("gerçek tailscaled: giriş adresine kadar tamam")
        return
    async def son_up():  # adres vazgeçilen denemeden hazır olabilir; komutun kendisi az sonra gelir
        return "--hostname=atolye-mobil-buyuk-tablet-im --accept-dns=false" in (G / "ev/tailscale/durum/up").read_text()
    await bekle(son_up)
    try:
        await iste("tailscale_makineler")
        raise AssertionError("girilmeden liste vermemeli")
    except RuntimeError as e:
        assert "girilmemiş" in str(e)
    (G / "ev/tailscale/durum/hesap").touch()  # tarayıcıda giriş yapıldı
    d = await bekle(lambda: _bitti(iste))
    assert d["bagli"] and d["hata"] is None and d["url"] is None and d["ad"] == "atolye-tablet.tail1.ts.net", d

    # liste: kendisi, telefonlar ve telefonların köprüleri yok; Atölye'si açık olan başta
    l = (await iste("tailscale_makineler"))["makineler"]
    assert [(x["ad"], x.get("kopru")) for x in l] == [("ofis", True), ("baska", False), ("atolye-ofis", None), ("kapali", None)], l

    # yerel kapı: aynı makineye aynı port, iki yönlü taşır
    p1 = (await iste("ts_ic_kapi", adres="ofis.tail1.ts.net"))["port"]
    assert p1 == (await iste("ts_ic_kapi", adres="ofis.tail1.ts.net", port=8765))["port"]
    o, y = await asyncio.open_connection("127.0.0.1", p1)
    y.write(b"GET /saglik HTTP/1.1\r\n\r\n")
    assert (await o.read()).endswith(b"atolye 9.9.9")
    y.close()

    # Sohbet: kapıdan yalnız anahtarını kanıtlayacak olan geçer, anahtar isteği geçmez (başka uygulama da bağlanabilir)
    p2 = (await iste("ts_ic_kapi", adres="ofis.tail1.ts.net", port=port))["port"]
    for sikistir in ("deflate", None):
        async with connect(f"ws://127.0.0.1:{p2}", compression=sikistir, max_size=1 << 24) as ws:
            await ws.send(json.dumps({"op": "hello", "token": "x"}))
            assert json.loads(await ws.recv())["sonuc"]
            buyuk = os.urandom(1_500_000).hex()
            await ws.send(buyuk)
            assert await asyncio.wait_for(ws.recv(), 20) == buyuk
        gelen.clear()
        for kotu in ('{"op": "ts_esles", "cihaz": {}}', "[]", "bozuk", b"{}", iter(['{"op": "ts_', 'esles"}'])):
            async with connect(f"ws://127.0.0.1:{p2}", compression=sikistir) as ws:
                try:
                    await ws.send(kotu)
                    await asyncio.wait_for(ws.recv(), 5)
                    raise AssertionError(kotu)
                except ConnectionClosed:
                    pass
        assert gelen == [], gelen
    r = await iste("ts_ic_esles", adres="ofis.tail1.ts.net", port=port, cihaz={"ad": "Tablet"})
    assert r["token"] == "yeni" and gelen == [{"no": 1, "op": "ts_esles", "cihaz": {"ad": "Tablet"}}], (r, gelen)
    try:
        await iste("ts_ic_esles", adres="baska.tail1.ts.net")
        raise AssertionError("ulaşılmamalı")
    except ConnectionError:
        pass

    # ulaşılamayan makine: bağlantı kapanır, takılmaz
    p3 = (await iste("ts_ic_kapi", adres="baska.tail1.ts.net"))["port"]
    o, y = await asyncio.open_connection("127.0.0.1", p3)
    y.write(b"GET /saglik HTTP/1.1\r\n\r\n")
    assert await asyncio.wait_for(o.read(), 5) == b""
    y.close()
    for kotu in ("ornek.com", "127.0.0.1", "a b.ts.net", "x\r\ny.ts.net"):
        try:
            await iste("ts_ic_kapi", adres=kotu)
            raise AssertionError(kotu)
        except ValueError:
            pass

    await ssh_dene()

    # Android süreci kapatırsa kendiliğinden döner; çalışanın ikincisi açılmaz
    for pid in surec():
        os.kill(pid, signal.SIGKILL)
    dongu = asyncio.create_task(ic.dongu())
    await bekle(lambda: _alan(iste, "bagli"))
    await ic.baslat()
    assert len(surec()) == 1, surec()
    dongu.cancel()

    # başka hesapla girmek için çıkılır: kapılar kapanır, sürdürülmez
    # çıkılamazsa söylenir ve girişli kalır
    (G / "ev/tailscale/durum/cikma").touch()
    try:
        await iste("ts_ic_cik")
        raise AssertionError("çıkmış sayılmamalı")
    except RuntimeError as e:
        assert "çıkılamadı" in str(e)
    assert k.IcTailscale.GIRILDI.exists() and (await iste("ts_ic_durum"))["bagli"]
    (G / "ev/tailscale/durum/cikma").unlink()
    assert k.IcTailscale.acik
    d = await iste("ts_ic_cik")
    assert not k.IcTailscale.acik and k._atlama_secenegi({"host": "ofis.tail1.ts.net"}) == []
    assert not d["bagli"] and not k.IcTailscale.GIRILDI.exists(), d
    try:
        await asyncio.open_connection("127.0.0.1", p1)
        raise AssertionError("kapı kapanmalı")
    except ConnectionError:
        pass

    # PC: izin kendiliğinden açık; kapatan kapalı tutar
    assert (await kp.ts_dinle_durumu())["acik"]
    k.TS_KAPALI.touch()
    assert not (await kp.ts_dinle_durumu())["acik"]
    print("köprünün Tailscale'i: tamam")


async def ssh_dene():
    """SSH sunucuları da VPN olmadan köprünün Tailscale'inden: gerçek sshd ve ssh ile (ayrı anahtar ve klasör)."""
    sshd = shutil.which("sshd") or "/usr/sbin/sshd"
    if not Path(sshd).exists():
        return print("sshd yok: SSH denenmedi")
    a = G / "ssh"
    a.mkdir(mode=0o700)
    for ad in ("sunucu", "ben"):
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(a / ad)], check=True)
    shutil.copy(a / "ben.pub", a / "izinli")
    p = k.bos_port()
    s = subprocess.Popen([sshd, "-D", "-e", "-f", "/dev/null", "-p", str(p), "-h", str(a / "sunucu"), "-o", "ListenAddress=127.0.0.1",
                          "-o", f"AuthorizedKeysFile={a / 'izinli'}", "-o", "StrictModes=no", "-o", "PidFile=none", "-o", "UsePAM=no"],
                         stderr=subprocess.DEVNULL)
    ayri = ["-F", "/dev/null", "-o", f"UserKnownHostsFile={a / 'bilinen'}", "-o", "IdentitiesOnly=yes", "-i", str(a / "ben")]
    try:
        await bekle(lambda: k.port_acik(p))
        # adresi Tailscale adı olan sunucu; ve Tailscale adresi ayrıca kayıtlı olan (yol yoklanır)
        dogrudan = {"ad": "a", "host": "ofis.tail1.ts.net", "port": p}
        kisa = {"ad": "d", "host": "Ofis", "port": p}  # telefonda kısa ad çözülmez: ağdaki tam adıyla
        kayitli = {"ad": "b", "host": "192.0.2.1", "tailscale": "ofis.tail1.ts.net", "tailscale_port": p}
        assert await k.ts_yokla(kayitli) and k.etkin(kayitli)["_ts"]
        assert not await k.ts_yokla({"ad": "c", "host": "x", "tailscale": "baska.tail1.ts.net"})
        for x in (dogrudan, kisa, kayitli):
            arg = k.ssh_hedef(x)
            kod, out, err = await k.calistir([arg[0], *ayri, *arg[1:], "--", "echo tamam"], sure=20)
            assert (kod, out.strip()) == (0, "tamam"), (x, kod, out, err)
        assert k._atlama_secenegi({"host": "192.0.2.1"}) == []
    finally:
        s.terminate()
        s.wait()


async def _bitti(iste):
    d = await iste("ts_ic_durum")
    return None if d["suruyor"] else d


async def _alan(iste, ad):
    d = await iste("ts_ic_durum")
    assert not d["hata"], d
    return d if d[ad] else None


try:
    asyncio.run(asyncio.wait_for(main(), 90))
finally:
    for pid in surec():
        os.kill(pid, signal.SIGKILL)
    shutil.rmtree(G, ignore_errors=True)
