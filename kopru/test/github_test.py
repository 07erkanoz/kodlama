"""GitHub'daki dosyanın telefona doğrudan verilmesi: sahte GitHub ve depolama sunucusu, gerçek köprünün HTTP'si."""
import asyncio, http.server, io, json, os, re, shutil, sys, tempfile, threading, urllib.error, urllib.parse
import urllib.request, zipfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-github-"))
(G / "ev").mkdir(), (G / "kok/p").mkdir(parents=True), (G / "bin").mkdir()
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  PATH=f"{G / 'bin'}:{os.environ['PATH']}")
gh = G / "bin/gh"
gh.write_text('#!/bin/sh\ncase "$1 $2" in "auth token") echo gizli-anahtar;; "repo view") echo ben/depo;; '
              f'*) echo "$@" >> {G}/gh.txt; exit 1;; esac\n')
gh.chmod(0o755)
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402
from websockets.asyncio.server import serve  # noqa: E402

APK = os.urandom(700_000) + b"\0" * 300_000


def zipla(**d):
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w", zipfile.ZIP_DEFLATED) as z:
        for ad, v in d.items():
            z.writestr(ad.replace("__", "/").replace("_apk", ".apk"), v)
    return b.getvalue()


DEPO = {"/surum": APK, "/tek": zipla(cikti__app_apk=APK, sembol=b"x" * 50), "/cok": zipla(a_apk=b"a", b_apk=b"b"),
        "/duz": APK, "/gunluk": zipla(gunluk=b"hata")}
GELEN = []


class Sahte(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def ver(self, kod, govde=b"", **b):
        self.send_response(kod)
        for a, v in b.items():
            self.send_header(a.replace("_", "-"), v)
        self.send_header("Content-Length", str(len(govde)))
        self.end_headers()
        self.wfile.write(govde)

    def do_GET(self):
        y, anahtar = self.path, self.headers.get("Authorization")
        GELEN.append((y, anahtar, self.headers.get("Range")))
        kok = f"http://127.0.0.1:{self.server.server_port}"
        if y.startswith("/depo/"):
            v = DEPO["/" + y.split("/")[2].split("?")[0]]
            m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range") or "")
            if not m:
                return self.ver(200, v, ETag='"e"')
            a, b = int(m[1]), min(int(m[2] or len(v)), len(v) - 1)
            return self.ver(206, v[a:b + 1], ETag='"e"', Content_Range=f"bytes {a}-{b}/{len(v)}")
        if "/ozel/" in y and anahtar != "Bearer gizli-anahtar":
            return self.ver(404)
        if "/acik/" in y and anahtar:  # anahtar bu depoya kapalı, depo herkese açık
            return self.ver(403)
        if y.endswith("/releases/tags/v1%2Fson"):
            return self.ver(200, json.dumps({"assets": [
                {"id": 5, "name": "app.apk", "size": len(APK), "state": "uploaded"},
                {"id": 6, "name": "linux.tar.gz", "size": 9, "state": "uploaded"}]}).encode())
        if y.endswith("/releases/assets/5"):
            assert self.headers["Accept"] == "application/octet-stream"
            return self.ver(302, Location=kok + "/depo/surum?imza=1")
        m = re.search(r"/runs/(\d+)/artifacts", y)
        if m:
            l = {"1": [(11, "apk")], "2": [(12, "coklu")], "3": [], "4": [(11, "apk"), (12, "coklu")], "5": [(13, "app.apk")],
                 "6": [(12, "coklu")] * 12 + [(11, "sondaki")], "7": [(14, "apk")]}[m[1]]
            return self.ver(200, json.dumps({"artifacts": [{"id": i, "name": n, "expired": False} for i, n in l]
                                             + [{"id": 99, "name": "eski", "expired": True}]}).encode())
        m = re.search(r"/artifacts/(\d+)/zip$", y)
        if m and m[1] in ("11", "12", "13", "14"):
            return self.ver(302, Location=kok + "/depo/" + {"11": "tek", "12": "cok", "13": "duz", "14": "gunluk"}[m[1]] + "?imza=2")
        self.ver(410 if m else 404)


class Izleme(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **kw):
        return None


def al(adres, izle=True, **b):
    ac = urllib.request.build_opener(*([] if izle else [Izleme]))
    try:
        with ac.open(urllib.request.Request(adres, headers=b), timeout=20) as y:
            return y.status, dict(y.headers), y.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read()


async def main():
    sahte = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Sahte)
    threading.Thread(target=sahte.serve_forever, daemon=True).start()
    k.GITHUB_API = f"http://127.0.0.1:{sahte.server_port}"
    kp = k.Kopru("t")
    kp.yayinla = lambda *a, **kw: None

    class O:
        cwd, olay = str(G / "kok/p"), []

        def yay(self, e):
            self.olay.append(e)
    o = O()

    async def gonder(yol, dosya="", makine=""):
        r = await kp.kullaniciya_gonder(o, yol, "yeni sürüm", makine, dosya)
        return r["metin"], o.olay[-1]

    async def hata(yol, **kw):
        n = len(o.olay)
        try:
            await gonder(yol, **kw)
        except (ValueError, RuntimeError) as e:
            assert len(o.olay) == n
            return str(e)
        raise AssertionError("hata bekleniyordu: " + yol)

    async with serve(kp.baglanti, "127.0.0.1", 0, process_request=kp.http) as s:
        port = s.sockets[0].getsockname()[1]

        def adres(yol, **q):
            return f"http://127.0.0.1:{port}/dosya?" + urllib.parse.urlencode({"t": "t", "yol": yol, **q})

        async def iste(yol, izle=True, q=None, **b):
            return await asyncio.to_thread(al, adres(yol, **(q or {})), izle, **b)

        # sürüm dosyası: etiketinde / olabilir; özel depo gh girişiyle
        metin, e = await gonder("https://github.com/ozel/depo/releases/download/v1/son/app.apk")
        assert (e["ad"], e["boyut"], e["apk"], e["github"], e["aciklama"]) == ("app.apk", len(APK), True, True, "yeni sürüm")
        assert "zip" not in e and "GitHub" in metin
        assert not any(d.startswith("/depo/") for d, *_ in GELEN), "dosya bu makineye inmemeli"
        kod, b, _ = await iste(e["yol"], izle=False)
        assert kod == 302 and "/depo/surum?imza=" in b["Location"], (kod, b)
        kod, b, g = await iste(e["yol"])
        assert (kod, g) == (200, APK)
        kod, b, g = await iste(e["yol"], Range="bytes=1000-")
        assert (kod, g) == (206, APK[1000:]), "yarım kalan indirme GitHub'dan sürer"
        assert all(a is None for d, a, _ in GELEN if d.startswith("/depo/")), "anahtar depolamaya gitmemeli"
        assert "gizli-anahtar" not in Path(e["yol"]).read_text() + json.dumps(e)
        assert (await asyncio.to_thread(al, adres(e["yol"]).replace("t=t&", "t=yanlis&"), False))[0] == 403

        # sürüm sayfası: tek APK seçilir; anahtar o depoya kapalıysa herkese açık olarak denenir
        _, e = await gonder("https://github.com/acik/depo/releases/tag/v1/son")
        assert e["ad"] == "app.apk" and (await iste(e["yol"]))[2] == APK

        # Actions yapıtı: içindekiler zip inmeden okunur
        GELEN.clear()
        _, e = await gonder("https://github.com/ozel/depo/actions/runs/1/job/7")
        assert (e["ad"], e["boyut"], e["zip"], e["apk"]) == ("app.apk", len(APK), "cikti/app.apk", True), e
        depo = [r for d, _, r in GELEN if d.startswith("/depo/")]
        assert depo and all(depo), depo
        yeni = e["yol"]
        kod, _, g = await iste(yeni, q={"zip": "1"})
        assert (kod, g) == (200, DEPO["/tek"]), "yeni uygulama zip'i kendisi açar"
        kod, _, g = await iste(yeni)
        assert (kod, g) == (200, APK), "eski uygulamaya içindeki dosya gider"
        n = len(GELEN)
        kod, _, g = await iste(yeni, Range="bytes=5-9")
        assert (kod, g, len(GELEN)) == (206, APK[5:10], n), "ikinci kez inmemeli"
        ikinci = (await gonder("https://github.com/ozel/depo/actions/runs/1"))[1]
        assert ikinci["anahtar"] == e["anahtar"] and ikinci["id"] != e["id"]
        assert (await gonder("https://github.com/ozel/depo/actions/runs/5"))[1].get("zip") is None

        # seçim ve hatalar
        m = await hata("https://github.com/ozel/depo/actions/runs/2")
        assert "a.apk" in m and "b.apk" in m
        assert (await gonder("https://github.com/ozel/depo/actions/runs/2", dosya="b.apk"))[1]["ad"] == "b.apk"
        assert (await gonder("https://github.com/ozel/depo/actions/runs/4", dosya="apk"))[1]["ad"] == "app.apk"
        await hata("https://github.com/ozel/depo/actions/runs/3")
        await hata("https://github.com/ozel/depo")
        await hata("https://github.com/ozel/depo/releases/tag/yok")
        await hata("https://github.com/ozel/depo/actions/runs/1", makine="ofis")

        # süresi geçmiş: kalıcı hata; GitHub yok: yeniden denenebilir hata
        g = {**json.loads(Path(yeni).read_text()), "api": "/repos/ozel/depo/actions/artifacts/77/zip", "anahtar": "x"}
        kunye = str(k.github_kaydi(g))
        assert (await iste(kunye, q={"zip": "1"}))[0] == 410
        assert (await iste(kunye))[0] == 410

        # sahte künye: girişin anahtarı başka sunucuya gitmez
        for api in (f".ornek.test/x", f"@127.0.0.1:{sahte.server_port}/repos/a/b/releases/assets/5",
                    "/repos/ozel/depo/releases/assets/5/../../x", "/user", None, 5):
            f = G / "ev/teslim/sahte.atolye-github"
            f.write_text(json.dumps({"api": api, "ad": "x"}))
            GELEN.clear()
            assert (await iste(str(f)))[0] == 502 and not GELEN, api
        f.write_text("[1]")
        assert (await iste(str(f)))[0] == 502

        # 12'den sonraki yapıtlar da görülür
        assert (await gonder("https://github.com/ozel/depo/actions/runs/6", dosya="app.apk"))[1]["ad"] == "app.apk"

        # giriş o an okunamadı: "dosya yok" (kalıcı) denmez, az sonra yeniden okunur
        eski, k._github_jetonu = k._github_jetonu, (k.time.time(), "")
        assert (await iste(yeni, q={"zip": "1"}))[0] == 502
        k._github_jetonu = (k.time.time() - 11, "")
        assert (await iste(yeni, q={"zip": "1"}))[0] == 200 and k._github_jetonu[1] == eski[1]

        # "Bulutta derleme" bölümü
        r = await k.derleme_indir(Path(o.cwd), 1, True)
        assert r["apkler"][0]["ad"] == "app.apk" and r["apkler"][0]["zip"] == "cikti/app.apk", r
        assert not (G / "gh.txt").exists(), "gh ile indirme yapılmamalı"
        try:  # "apk" adlı yapıtta APK yok: kurulmaya verilmez, eski yol denenir (burada o da indiremez)
            raise AssertionError(await k.derleme_indir(Path(o.cwd), 7, True))
        except RuntimeError:
            assert (G / "gh.txt").exists()

        # köprünün temizliği: künye bir haftada silinmez, kopya silinir
        for f in (G / "ev/teslim").iterdir():
            t = f.stat().st_mtime - 10 * 86400
            os.utime(f, (t, t))
        k.teslim_temizle()
        kalan = [f.name for f in (G / "ev/teslim").iterdir()]
        assert kalan and all(x.endswith(k.GITHUB_KUNYE) for x in kalan), kalan

        sahte.shutdown(), sahte.server_close()
        assert (await iste(yeni, q={"zip": "1"}))[0] == 502
    print("github: tamam")

try:
    asyncio.run(main())
finally:
    shutil.rmtree(G, ignore_errors=True)
