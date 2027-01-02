#!/usr/bin/env python3
"""Atölye'nin içindeki Linux (telefon): kurulum betiklerinin yedek ve köprü kısmı, köprünün uygulamanın çalıştırdığı
Tailscale'i kullanması, telefon kuralları ve "ajan çalışıyor" işareti. Android gerektirmez; ayrı klasörde çalışır.

Kullanım: python kopru/test/telefon_linux_test.py
"""
import asyncio
import importlib.util
import json
import os
import re
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-tel-"))
DEPO = Path(__file__).resolve().parents[2]
BETIK = DEPO / "uygulama/android/app/src/main/assets/yerel"
EV, OPT, TMP = G / "ev", G / "opt", G / "tmp"
for x in (EV, OPT, TMP, G / "ts"):
    x.mkdir()


def betik(ad: str) -> Path:
    """Betiğin /opt/atolye ve /tmp yolları deneme klasörüne çevrilmiş kopyası."""
    y = OPT / ad
    y.write_text((BETIK / ad).read_text().replace("/tmp/", f"{TMP}/").replace("/opt/atolye", str(OPT)))
    return y


def sh(*komut: str, girdi: bytes = b"") -> subprocess.CompletedProcess:
    return subprocess.run(["bash", *komut], input=girdi, capture_output=True, timeout=60, cwd="/",
                          env={"HOME": str(EV), "PATH": os.environ["PATH"], "LANG": "C.UTF-8"})


def yedek():
    b = str(betik("yedek.sh"))
    betik("termuxtan.py")
    p = EV / "projeler"
    for d, icerik in {"site/index.html": "merhaba", "site/.env": "x=1", "site/node_modules/a/b.js": "1",
                      "iki ad/türkçe.txt": "ç", "iki ad/.venv/bin/python": "", "iki ad/.venv/pyvenv.cfg": "",
                      "tek.txt": "t"}.items():
        (p / d).parent.mkdir(parents=True, exist_ok=True)
        (p / d).write_text(icerik)
    (p / "site/bag").symlink_to("index.html")
    assert sh(b, "degisti").stdout.strip()
    arsiv = sh(b, "al")
    assert arsiv.returncode == 0 and arsiv.stdout[:2] == b"\x1f\x8b", arsiv
    (OPT / "son_yedek").touch()
    gelecek = time.time() + 5
    os.utime(OPT / "son_yedek", (gelecek, gelecek))
    assert not sh(b, "degisti").stdout.strip()
    os.utime(p / "site/node_modules/a/b.js", (gelecek + 9, gelecek + 9))  # yedeğe girmeyen klasör sayılmaz
    os.utime(p / "iki ad/.venv/bin/python", (gelecek + 9, gelecek + 9))
    assert not sh(b, "degisti").stdout.strip()
    os.utime(p / "site/.env", (gelecek + 9, gelecek + 9))
    assert sh(b, "degisti").stdout.strip()

    # Olan projeye dokunulmaz; silinen yerine gelir; gereksiz klasörler yoktur
    (p / "site/index.html").write_text("yeni hâli")
    subprocess.run(["rm", "-r", str(p / "iki ad")], check=True)
    g = sh(b, "geri", "yedek", girdi=arsiv.stdout)
    gun = time.strftime("%Y-%m-%d")
    assert g.returncode == 0, g
    assert sorted(g.stdout.decode().splitlines()) == sorted(
        ["@@geldi iki ad", f"@@geldi site-yedek-{gun}", f"@@geldi tek.txt-yedek-{gun}", "@@sohbet 0"]), g.stdout.decode()
    assert (p / "site/index.html").read_text() == "yeni hâli"
    y = p / f"site-yedek-{gun}"
    assert (y / "index.html").read_text() == "merhaba" and (y / ".env").exists() and not (y / "node_modules").exists()
    assert os.readlink(y / "bag") == "index.html" and (p / "iki ad/türkçe.txt").read_text() == "ç"
    g = sh(b, "geri", "yedek", girdi=arsiv.stdout)
    assert f"@@geldi site-yedek-{gun}-2" in g.stdout.decode(), g.stdout.decode()

    # Sohbetler: silinen geri gelir, yedekten sonra süren olduğu gibi kalır; girişler yedeğe girmez
    A = EV / ".atolye"
    (A / "kayit").mkdir(parents=True, exist_ok=True)
    (A / "oturumlar.json").write_text(json.dumps([{"id": "a", "sid": "1"}, {"id": "b"}]))
    for k in "abc":
        (A / f"kayit/{k}.jsonl").write_text('{"n": 1}\n')
    (EV / ".claude/projects/x").mkdir(parents=True, exist_ok=True)
    (EV / ".claude/projects/x/1.jsonl").write_text("{}\n")
    (EV / ".claude/.credentials.json").write_text("gizli")
    v = sqlite3.connect(EV / ".opencode-deneme.db")
    for s in ("session (id TEXT PRIMARY KEY, directory TEXT)", "message (id TEXT PRIMARY KEY, session_id TEXT, data TEXT)", "credential (id TEXT, anahtar TEXT)"):
        v.execute(f"CREATE TABLE {s}")
    v.execute("INSERT INTO session VALUES ('o1', ?)", (f"{EV}/projeler/site",))
    v.execute("INSERT INTO message VALUES ('m1', 'o1', 'selam')")
    v.execute("INSERT INTO credential VALUES ('c', 'cok-gizli')")
    v.commit()
    v.close()
    OC = EV / ".local/share/opencode/opencode.db"
    OC.parent.mkdir(parents=True, exist_ok=True)
    (EV / ".opencode-deneme.db").replace(OC)
    (A / "oturumlar.json").write_text(json.dumps([{"id": "a", "sid": "1", "cwd": f"{EV}/projeler/site"}, {"id": "b"},
                                                 {"id": "c", "sid": "9", "baslik": "x", "cwd": f"{EV}/projeler/site"}]))
    kod = lambda s: __import__("re").sub(r"[^a-zA-Z0-9]", "-", s)  # noqa: E731
    K1 = EV / ".claude/projects" / kod(f"{EV}/projeler/site")
    K1.mkdir(parents=True)
    (K1 / "1.jsonl").write_text(json.dumps({"cwd": f"{EV}/projeler/site"}) + "\n")
    os.utime(A / "kayit/a.jsonl", (gelecek + 9, gelecek + 9))
    os.utime(OPT / "son_yedek", (gelecek + 50, gelecek + 50))
    assert not sh(b, "degisti").stdout.strip()
    os.utime(A / "kayit/a.jsonl", (gelecek + 59, gelecek + 59))
    assert sh(b, "degisti").stdout.strip()
    for tam in ([], ["tam"]):
        ar = sh(b, "al", *tam)
        adlar = subprocess.run(["tar", "tzf", "-"], input=ar.stdout, capture_output=True, check=True).stdout.decode().split()
        assert ar.returncode == 0 and ".atolye/kayit/a.jsonl" in adlar and not any("credentials" in x for x in adlar), adlar
    d = EV / ".acik"
    d.mkdir()
    subprocess.run(["tar", "xzf", "-", "-C", str(d)], input=ar.stdout, check=True)
    assert b"cok-gizli" not in (d / ".local/share/opencode/opencode.db").read_bytes()
    subprocess.run(["rm", "-r", str(d)], check=True)
    assert not list(EV.glob(".yedek-*"))
    v = sqlite3.connect(OC)
    v.execute("UPDATE session SET id = 'o2'")
    v.execute("UPDATE message SET id = 'm2', session_id = 'o2'")
    v.commit()
    v.close()
    (A / "oturumlar.json").write_text(json.dumps([{"id": "b", "yeni": 1}]))
    (A / "kayit/a.jsonl").unlink()
    (A / "kayit/b.jsonl").write_text('{"n": 1}\n{"n": 2}\n')
    (A / "oturumlar.json").write_text(json.dumps([{"id": "b", "yeni": 1}, {"id": "c"}]))
    (A / "kayit/c.jsonl").write_text('{"n": "burada"}\n')
    (EV / ".claude/projects/x/1.jsonl").unlink()
    g = sh(b, "geri", "yedek", girdi=ar.stdout)
    assert g.returncode == 0 and "@@sohbet 2" in g.stdout.decode(), g
    o = json.loads((A / "oturumlar.json").read_text())
    # Proje yanına başka adla geldi: gelen sohbet ona bağlanır
    yeni = next(x for x in g.stdout.decode().splitlines() if x.startswith("@@geldi site-yedek")).split(" ", 1)[1]
    assert o == [{"id": "b", "yeni": 1}, {"id": "c"}, {"id": "a", "sid": "1", "cwd": f"{EV}/projeler/{yeni}", "suruyor": False},
                 {"id": "c-yedek", "baslik": "x (yedek)", "cwd": f"{EV}/projeler/{yeni}", "suruyor": False}], o
    assert yeni in (EV / ".claude/projects" / kod(f"{EV}/projeler/{yeni}") / "1.jsonl").read_text()
    v = sqlite3.connect(OC)
    assert sorted(v.execute("SELECT * FROM session")) == [("o1", f"{EV}/projeler/{yeni}"), ("o2", f"{EV}/projeler/site")]
    assert len(v.execute("SELECT * FROM message").fetchall()) == 2 and len(v.execute("SELECT * FROM credential").fetchall()) == 1
    v.close()
    assert not any(x.name.startswith("opencode-gelen") for x in OC.parent.iterdir())
    assert (A / "kayit/a.jsonl").exists() and (A / "kayit/b.jsonl").read_text().count("\n") == 2 and (EV / ".claude/projects/x/1.jsonl").exists()
    for x in ("oturumlar.json", "kayit/a.jsonl", "kayit/b.jsonl", "kayit/c.jsonl", "kayit/c-yedek.jsonl"):
        (A / x).unlink()
    (A / "kayit").rmdir()

    # Adı "venv" olan proje yedeğe girer; gerçek Python ortamı girmez, adı venv olan sıradan klasör girer
    for d, icerik in {"venv/ana.py": "1", "node_modules/a.js": "2", "site/venv/not.txt": "3", "site/ortam/pyvenv.cfg": "",
                      "site/ortam/bin/python": ""}.items():
        (p / d).parent.mkdir(parents=True, exist_ok=True)
        (p / d).write_text(icerik)
    os.utime(OPT / "son_yedek", (gelecek + 99, gelecek + 99))
    assert not sh(b, "degisti").stdout.strip()
    os.utime(p / "venv/ana.py", (gelecek + 199, gelecek + 199))
    assert sh(b, "degisti").stdout.strip()
    for kip in ([], ["tam"]):
        a = sh(b, "al", *kip)
        adlar = subprocess.run(["tar", "-tz"], input=a.stdout, capture_output=True, check=True).stdout.decode().split("\n")
        assert a.returncode == 0 and {"projeler/venv/ana.py", "projeler/node_modules/a.js", "projeler/site/venv/not.txt"} <= set(adlar), adlar
        for x in ("projeler/site/ortam/bin/python", "projeler/site/node_modules/a/b.js"):
            assert (x in adlar) == bool(kip), (kip, x)  # kaldırmadan önce hiçbir şey atlanmaz
    # Okuma izni kapalı dosya ve klasör de yedeğe girer
    (p / "site/kapali").mkdir()
    for kip in ([], ["tam"]):
        (p / "site/kapali").chmod(0o700)
        (p / "site/kapali/gizli").unlink(missing_ok=True)
        (p / "site/kapali/gizli").write_text("x")
        (p / "site/kapali/gizli").chmod(0)
        (p / "site/kapali").chmod(0)
        a = sh(b, "al", *kip)
        adlar = subprocess.run(["tar", "-tz"], input=a.stdout, capture_output=True, check=True).stdout.decode().split("\n")
        assert a.returncode == 0 and "projeler/site/kapali/gizli" in adlar, (kip, a)
    (p / "site/kapali").chmod(0o700)

    # "projeler" bir bağsa canlı klasöre dokunulmaz
    canli = G / "canli"
    canli.mkdir()
    (canli / "onemli.txt").write_text("dur")
    k = G / "kotu"
    k.mkdir()
    (k / "projeler").symlink_to(canli)
    kotu = subprocess.run(["tar", "-cz", "-C", str(k), "projeler"], capture_output=True, check=True).stdout
    assert sh(b, "geri", "yedek", girdi=kotu).returncode == 3
    assert (canli / "onemli.txt").read_text() == "dur"

    # Yedek olmayan ya da yarım dosya: hiçbir şey eklenmez, geçici klasör kalmaz
    once = sorted(x.name for x in p.iterdir())
    for kotu in (b"bozuk", arsiv.stdout[:200], subprocess.run(
            ["tar", "-czf", "-", "-C", str(OPT), "."], capture_output=True).stdout):
        assert sh(b, "geri", "yedek", girdi=kotu).returncode == 3
    assert sorted(x.name for x in p.iterdir()) == once and not list(EV.glob(".geri-*"))
    print("yedek: tamam")


TS = f"""#!{sys.executable}
import json, sys
a = [x for x in sys.argv[1:] if not x.startswith("--socket=")]
assert "--socket={G}/ts/s.sock" in sys.argv
if a[0] == "status":
    print(json.dumps({{"BackendState": "Running", "Self": {{"DNSName": "atolye-mobil-fold.x.ts.net.", "HostName": "localhost"}},
                      "Peer": {{"a": {{"HostName": "ofis", "DNSName": "ofis.x.ts.net.", "OS": "linux", "Online": False,
                                     "TailscaleIPs": ["100.64.0.2"]}}}}}}))
"""


def ortam(port: int) -> dict:
    return {"HOME": str(EV), "PATH": os.environ["PATH"], "LANG": "C.UTF-8", "USER": "atolye",
            "ATOLYE_PORT": str(port), "ATOLYE_ANAHTAR": "deneme-anahtari", "ATOLYE_TELEFON": "1",
            "ATOLYE_CIHAZ_ADI": "SM-DENEME", "ATOLYE_TS_DIZIN": str(G / "ts"), "ATOLYE_ISARET": str(TMP / "atolye-calisiyor"),
            "ATOLYE_KIMLIK_YOK": "1", "ATOLYE_DIL": "tr"}


async def kopru():
    from websockets.asyncio.client import connect
    for ad in ("tailscale", "tailscaled"):
        (G / "ts" / ad).write_text(TS)
        (G / "ts" / ad).chmod(0o755)
    (OPT / "atolye_kopru.py").write_text((DEPO / "kopru/atolye_kopru.py").read_text())
    (OPT / "telefon_rehberi.md").write_text((BETIK / "telefon_rehberi.md").read_text())
    b = betik("kopru.sh")
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    with open(G / "gunluk", "wb") as f:
        surec = subprocess.Popen(["bash", str(b)], env=ortam(port), stdout=f, stderr=f, stdin=subprocess.DEVNULL)
    try:
        for _ in range(100):
            try:
                y = await asyncio.to_thread(lambda: urllib.request.urlopen(f"http://127.0.0.1:{port}/saglik", timeout=2).read())
                break
            except OSError:
                assert surec.poll() is None, (G / "gunluk").read_text()
                await asyncio.sleep(.2)
        assert y.startswith(b"atolye "), y
        # Uygulama köprüyü bu numaradan tanır ve kapatır
        assert int((TMP / "atolye-kopru.pid").read_text()) == surec.pid
        assert "atolye_kopru.py" in Path(f"/proc/{surec.pid}/cmdline").read_text()
        async with connect(f"ws://127.0.0.1:{port}", max_size=None) as ws:
            async def iste(op, **k):
                iste.no += 1
                await ws.send(json.dumps({"no": iste.no, "op": op, **k}))
                while True:
                    m = json.loads(await asyncio.wait_for(ws.recv(), 20))
                    if m.get("no") == iste.no:
                        return m
            iste.no = 0
            m = (await iste("hello", token="deneme-anahtari", dil="tr"))["sonuc"]
            m = m if "yetenekler" in m else (await iste("durum"))["sonuc"]
            assert "ts_ic" in m["yetenekler"] and "cihaz_anahtari" not in m["yetenekler"], m["yetenekler"]
            d = (await iste("ts_ic_durum"))["sonuc"]
            assert d["bagli"] and d["kurulu"] and d["ad"] == "atolye-mobil-fold.x.ts.net", d
            assert "Atölye'nin kendisi" in (await iste("ts_ic_gir", ad="x"))["hata"]
            assert "Atölye'nin kendisi" in (await iste("ts_ic_cik"))["hata"]
            l = (await iste("tailscale_makineler"))["sonuc"]["makineler"]
            assert [x["ad"] for x in l] == ["ofis"], l
        surec.terminate()
        assert surec.wait(10) is not None
        # Aynı sürümün içeriği değişmişse uygulamadaki konur; köprü kendini daha yenisine güncellediyse ona dokunulmaz.
        kurulu = next(G.rglob(".atolye/kopru/atolye_kopru.py"))
        asil = (OPT / "atolye_kopru.py").read_text()
        for eski, beklenen in ((asil + "# eski\n", asil), (re.sub(r'(?m)^SURUM = ".*"', 'SURUM = "99.0.0"', asil), None)):
            kurulu.write_text(eski)
            (G / "bin").mkdir(exist_ok=True)
            (G / "bin/python").write_text("#!/bin/sh\nexit 0\n")
            (G / "bin/python").chmod(0o755)
            e = ortam(port)
            subprocess.run(["bash", str(b)], env={**e, "PATH": f"{G / 'bin'}:{e['PATH']}"}, check=True, timeout=10)
            assert kurulu.read_text() == (beklenen or eski)
    finally:
        if surec.poll() is None:
            surec.kill()
    print("köprü: tamam")


def kurallar():
    os.environ.update({k: v for k, v in ortam(0).items() if k.startswith("ATOLYE_")}, ATOLYE_EV=str(G / "ev2"), ATOLYE_KOK=str(G / "kok2"))
    spec = importlib.util.spec_from_file_location("kopru", DEPO / "kopru/atolye_kopru.py")
    k = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(k)
    assert k.TELEFON and not k.TERMUX and k.TS_IC
    assert k.cihazin_kendi_adi() == "SM-DENEME"
    k.REHBER = BETIK / "telefon_rehberi.md"
    assert "pacman" in k.ajan_rehberi() and "Termux" not in k.ajan_rehberi()
    assert k.Path(k.__file__).with_name("telefon_rehberi.md").name == "telefon_rehberi.md"

    class Sahte:
        n = 0
        _skur: dict = {}
        baslatilamaz = lambda self: self.n
        oturumlar: dict = {}
        izlenen: dict = {}
        isler: list = []
        izlemeler = lambda self: self.izlenen
        zamanlanmislar = lambda self: self.isler
        sonraki_uyanma = k.Kopru.sonraki_uyanma
    s = Sahte()
    s.isler = [{"acik": True, "aralik": 30, "son_ts": time.time()}]

    async def isaret():
        g = asyncio.create_task(k.Kopru.calisma_isareti(s))
        yol = TMP / "atolye-calisiyor"
        # ajan çalışıyor · boşta · ajan kuruluyor · kurulum bitti
        for s.n, kurulum, olmali in ((1, {}, True), (0, {}, False), (0, {"": {"bitti": False}}, True), (0, {"": {"bitti": True}}, False)):
            s._skur = kurulum
            await asyncio.sleep(1.3)
            assert yol.exists() == olmali
        s.izlenen = {"a": {}}
        await asyncio.sleep(1.3)
        assert yol.exists()  # ajanın beklediği iş sürüyor: telefon uyumasın
        assert 28 * 60 <= int((TMP / "atolye-sonraki").read_text()) - time.time() <= 30 * 60
        g.cancel()
    asyncio.run(isaret())

    # Zamanlanmış işin sıradaki saati (telefon o saatte uyandırılır)
    def an(s):
        return time.mktime(time.strptime(s, "%Y-%m-%d %H:%M"))
    z, pzt = k.zaman_sonraki, an("2027-01-04 10:00")
    for is_, beklenen in (({"saat": "11:30"}, "2027-01-04 11:30"), ({"saat": "09:00"}, "2027-01-05 09:00"),
                          ({"saat": "10:00"}, "2027-01-05 10:00"), ({"saat": "09:00", "gunler": [0]}, "2027-01-11 09:00"),
                          ({"saat": "08:15", "tarih": "2027-03-01"}, "2027-03-01 08:15"),
                          ({"aralik": 60, "son_ts": pzt - 600}, "2027-01-04 10:50"),
                          ({"aralik": 60, "son_ts": pzt - 600, "gunler": [2]}, "2027-01-06 00:00")):
        assert z(is_, pzt) == an(beklenen), (is_, time.ctime(z(is_, pzt)))
    assert z({"saat": "11:00", "acik": False}, pzt) == 0 == z({"saat": "bozuk"}, pzt) == z({"saat": "11:00", "suruyor": True}, pzt)
    assert z({"aralik": 5, "son_ts": 1}, pzt) == pzt + 60  # gecikmiş iş hemen
    print("telefon kuralları: tamam")


try:
    yedek()
    asyncio.run(kopru())
    kurallar()
finally:
    subprocess.run(["rm", "-rf", str(G)], check=False)
