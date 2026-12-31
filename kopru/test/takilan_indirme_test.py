#!/usr/bin/env python3
"""Ajan indirmesi hat ölünce donmaz: yarıda susan sunucudan kaldığı yerden sürer (kur.sh, Termux), donan resmî kurucu
kapatılıp yeniden denenir (PC ve sunucu betiği), hiç ilerlemeyen kurulum durdurulur.

Kullanım: python kopru/test/takilan_indirme_test.py
"""
import asyncio
import base64
import hashlib
import http.server
import importlib.util
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-takilma-"))
os.environ["ATOLYE_EV"], os.environ["ATOLYE_KOK"] = str(G / "ev"), str(G / "kok")
(G / "ev").mkdir()
(G / "kok").mkdir()
KOK = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("atolye_kopru", KOK / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
KUR = (KOK / "kur.sh").read_text()

VERI = os.urandom(12 * 1024 * 1024)
istekler: list[str | None] = []


class Susan(http.server.BaseHTTPRequestHandler):
    """/dosya: ilk iki bağlantı 5 MB'tan sonra susar. /bastan: aralık isteğini reddeder. /yok: 404."""
    def do_GET(self):
        aralik = self.headers.get("Range")
        istekler.append(aralik)
        bas = int(aralik[6:].split("-")[0]) if aralik else 0
        if self.path == "/yok" or (self.path == "/bastan" and bas):
            self.send_error(404 if self.path == "/yok" else 416)
            return
        self.send_response(206 if bas else 200)
        if bas:
            self.send_header("Content-Range", f"bytes {bas}-{len(VERI) - 1}/{len(VERI)}")
        self.send_header("Content-Length", str(len(VERI) - bas))
        self.end_headers()
        sus = len(istekler) <= (1 if self.path == "/bastan" else 2)
        try:
            self.wfile.write(VERI[bas:bas + 5 * 1024 * 1024] if sus else VERI[bas:])
            if sus:
                time.sleep(8)
        except OSError:
            pass

    def log_message(self, *_):
        pass


s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Susan)
s.daemon_threads = True
threading.Thread(target=s.serve_forever, daemon=True).start()
ADRES = f"http://127.0.0.1:{s.server_port}"


def islev(ad: str) -> str:
    return re.search(rf"^{ad}\(\) \{{.*?^\}}", KUR, re.M | re.S)[0]


def bash(komut: str, **ortam) -> tuple[int, str]:
    r = subprocess.run(["bash", "-c", "set -euo pipefail\nuyar() { echo \"! $*\"; }\n"
                        + "\n".join(map(islev, ("curl_ayarla", "indir", "ozet_tamam"))) + f"\nif {komut}; then exit 0; else exit 7; fi"],
                       capture_output=True, text=True, timeout=60, env={**os.environ, "HOME": str(G), **ortam})
    return r.returncode, r.stdout + r.stderr


def termux():
    d = G / "inen"
    kod, out = bash(f"indir {ADRES}/dosya {d}", ATOLYE_BEKLE="1")
    assert kod == 0 and d.read_bytes() == VERI, (kod, out)
    assert istekler == [None, f"bytes={5 << 20}-", f"bytes={10 << 20}-"], istekler
    assert "↓ 5 MB" in out and out.count("↻") == 2, out
    istekler.clear()
    kod, out = bash(f"indir {ADRES}/bastan {d}", ATOLYE_BEKLE="1")
    assert kod == 0 and d.read_bytes() == VERI, (kod, out, istekler)  # sürdürmeyen sunucu: baştan
    if shutil.which("node"):
        ozet = "sha512-" + base64.b64encode(hashlib.sha512(VERI).digest()).decode()
        assert bash(f"ozet_tamam {d} {ozet}")[0] == 0
        kod, out = bash(f"ozet_tamam {d} sha512-AAAA")
        assert kod == 7 and "bozuk" in out, out


def curl_ayari():
    (G / ".curlrc").write_text('user-agent = "kullanicinin"')  # sonunda satır sonu yok
    kod, out = bash('curl_ayarla && cat "$CURL_HOME/.curlrc" && ! curl -fsS ' + ADRES + "/yok")
    assert kod == 0 and "404" in out and "warning" not in out.lower(), out
    assert 'user-agent = "kullanicinin"\nconnect-timeout = 20\nspeed-limit' in out, out
    # geçici klasör açılamazsa ortak /tmp'ye düşülmez
    r = subprocess.run(["bash", "-c", k.sunucu_kur_komutu(["claude"])], input="\n", capture_output=True, text=True,
                       env={**os.environ, "HOME": str(G), "TMPDIR": str(G / "olmayan")}, timeout=20)
    assert r.returncode == 1 and "geçici klasör" in r.stdout and "kuruluyor" not in r.stdout, r
    # iki betikte aynı ayar
    govde = islev("curl_ayarla").split("\n", 1)[1]
    assert govde in k.SUNUCU_KUR_BETIK


async def kurucu(ad: str, claude_sh: str) -> tuple[dict, list[str], float]:
    d = G / ad
    (d / "bin").mkdir(parents=True)
    (d / "ev").mkdir()
    (d / "claude.sh").write_text(claude_sh.replace("SAY", str(d / "say")).replace("EV", str(d / "ev")))
    (d / "bin/curl").write_text(f'#!/bin/bash\nwhile [ "$1" != -o ]; do shift; done; cp {d}/claude.sh "$2"\n')
    (d / "bin/curl").chmod(0o755)
    kp = k.Kopru(0)
    olaylar: list[dict] = []
    kp.yayinla = olaylar.append
    eski = {x: os.environ.get(x) for x in ("PATH", "HOME")}
    os.environ.update(PATH=f"{d}/ev/.local/bin:{d}/bin:/usr/bin:/bin", HOME=str(d / "ev"), ATOLYE_BEKCI=".05")
    bas = time.monotonic()
    try:
        await kp.sunucu_kur("", ["claude"])
        while not any(e["tur"] == "bitti" for e in olaylar):
            await asyncio.sleep(.05)
    finally:
        os.environ.update({x: v for x, v in eski.items() if v})
    return olaylar[-1], [e["metin"] for e in olaylar if "metin" in e], time.monotonic() - bas


KURULU = 'mkdir -p EV/.local/bin; printf "#!/bin/sh\\necho 9.9.9\\n" > EV/.local/bin/claude; chmod +x EV/.local/bin/claude\n'


async def bilgisayar():
    # ilk seferde donar (alt süreciyle), ikincide kurar; donan süreç geride kalmaz
    son, satir, sn = await kurucu("donan", f'echo x >> SAY\nif [ $(wc -l < SAY) = 1 ]; then sleep 4321 & wait; fi\n{KURULU}')
    assert son["kod"] == 0 and any("yeniden deneniyor" in x for x in satir) and "Claude Code 9.9.9" in satir, (son, satir)
    assert (G / "donan/say").read_text().count("x") == 2
    assert not subprocess.run(["pgrep", "-fx", "sleep 4321"], capture_output=True, text=True).stdout
    # yavaş ama ilerleyen indirme kesilmez, inen miktar yazılır
    son, satir, _ = await kurucu("yavas", 'echo x >> SAY\nmkdir -p EV/.claude/downloads\nfor i in $(seq 1 40); do '
                                 f'head -c 1M /dev/urandom >> EV/.claude/downloads/c; sleep .1; done\n{KURULU}')
    assert son["kod"] == 0 and (G / "yavas/say").read_text().count("x") == 1, (son, satir)
    assert any(x.startswith("↓ ") for x in satir), satir
    assert "" not in satir  # bağlantı yoklaması ekrana düşmez
    # iki kez de olmazsa hata söylenir
    son, satir, _ = await kurucu("olmayan", "exit 3\n")
    assert son["kod"] == 1 and son["hata"] and "Claude Code kurulamadı" in satir, (son, satir)


async def iptal():
    """İptalde ve bağlantı kopunca (çıktı kapanır) kurucu geride kalmaz, geçici dosyaları silinir."""
    d = G / "iptal"
    for ad in ("bin", "ev", "tmp"):
        (d / ad).mkdir(parents=True)
    (d / "bin/curl").write_text('#!/bin/bash\nwhile [ "$1" != -o ]; do shift; done; echo "head -c 1M /dev/zero > \\$TMPDIR/x; sleep 4322" > "$2"\n')
    (d / "bin/curl").chmod(0o755)
    env = {**os.environ, "PATH": f"{d}/bin:/usr/bin:/bin", "HOME": str(d / "ev"), "TMPDIR": str(d / "tmp"), "ATOLYE_BEKCI": ".05"}

    def surer() -> bool:
        return bool(subprocess.run(["pgrep", "-fx", "sleep 4322"], capture_output=True).stdout)
    for kopma in (False, True):
        p = subprocess.Popen(["bash", "-c", k.sunucu_kur_komutu(["claude"])], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, env=env, start_new_session=True)
        p.stdin.write(b"\n")
        p.stdin.close()
        for _ in range(200):
            if surer():
                break
            time.sleep(.05)
        assert surer() and list((d / "tmp").iterdir())
        p.stdout.close() if kopma else os.killpg(p.pid, k.signal.SIGTERM)
        p.wait(15)
        assert not surer() and not list((d / "tmp").iterdir()), (kopma, list((d / "tmp").iterdir()))


async def ilerlemeyen():
    k.SUNUCU_KUR_SURE = 1
    kp = k.Kopru(0)
    olaylar: list[dict] = []
    kp.yayinla = olaylar.append
    p = await asyncio.create_subprocess_exec("bash", "-c", "echo '==> bir'; sleep 60 & wait", start_new_session=True,
                                             stdout=asyncio.subprocess.PIPE)
    await asyncio.wait_for(kp._kur_oku({"surec": p, "satirlar": k.deque(), "adim": "", "adimlar": [], "bitti": False,
                                        "kod": None, "ajanlar": ["claude"], "asama": "paketler"}), 10)
    assert olaylar[-1]["tur"] == "bitti" and olaylar[-1]["kod"] != 0 and "ilerlemiyor" in olaylar[-2]["metin"], olaylar


try:
    termux()
    curl_ayari()
    asyncio.run(asyncio.wait_for(bilgisayar(), 60))
    asyncio.run(iptal())
    asyncio.run(ilerlemeyen())
    print("✓ takılan indirme testi geçti")
finally:
    shutil.rmtree(G, ignore_errors=True)
