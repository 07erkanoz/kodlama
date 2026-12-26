#!/usr/bin/env python3
"""Verilen komutu geçici bir köprüyle çalıştırır; ATOLYE_DENEME_PORT/TOKEN/KOK ona bağlanan testlere yol gösterir.
Köprü açılamazsa komut çalışmaz, çıkış kodu 1 olur. Gerçek köprüye ve ajanlara dokunulmaz.

Kullanım (uygulama klasöründe): python3 ../kopru/test/uygulamayla.py flutter test [dosya …]
"""
from __future__ import annotations

import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

from hepsi import sade_yol

KOPRU = Path(__file__).resolve().parents[1] / "atolye_kopru.py"


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    g = Path(tempfile.mkdtemp(prefix="atolye-deneme-"))
    for x in ("ev/kayit", "kok", "tmp"):
        (g / x).mkdir(parents=True)
    shutil.copy2(KOPRU, g / KOPRU.name)  # kendini güncellerse depodakine yazmasın
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    token = "deneme-" + os.urandom(12).hex()
    ortam = {**{k: v for k, v in os.environ.items() if not k.startswith(("ATOLYE_", "CLAUDE", "ANTHROPIC"))},
             "ATOLYE_EV": str(g / "ev"), "ATOLYE_KOK": str(g / "kok"), "HOME": str(g), "TMPDIR": str(g / "tmp"),
             "ATOLYE_KIMLIK_YOK": "1", "PATH": sade_yol(g)}
    kopru = None
    try:
        subprocess.run([sys.executable, str(g / KOPRU.name), "--token", token, "--token-goster"], env=ortam, check=True,
                       stdout=subprocess.DEVNULL, timeout=30)
        gunluk = open(g / "gunluk", "wb")
        kopru = subprocess.Popen([sys.executable, str(g / KOPRU.name), "--port", str(port)], env=ortam,
                                 stdin=subprocess.DEVNULL, stdout=gunluk, stderr=gunluk, start_new_session=True)
        for _ in range(150):
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{port}/saglik", timeout=2):
                    break
            except OSError:
                if kopru.poll() is not None:
                    break
                time.sleep(.1)
        else:
            kopru.kill()
        if kopru.poll() is not None:
            print("deneme köprüsü açılamadı:\n" + (g / "gunluk").read_text(errors="replace")[-3000:])
            return 1
        return subprocess.run(sys.argv[1:], env={
            **os.environ, "ATOLYE_DENEME_PORT": str(port), "ATOLYE_DENEME_TOKEN": token,
            "ATOLYE_DENEME_KOK": str(g / "kok")}).returncode
    finally:
        if kopru and kopru.poll() is None:
            os.killpg(kopru.pid, signal.SIGTERM)
            try:
                kopru.wait(10)
            except subprocess.TimeoutExpired:
                os.killpg(kopru.pid, signal.SIGKILL)
        shutil.rmtree(g, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
