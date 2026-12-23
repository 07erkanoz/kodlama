#!/usr/bin/env python3
"""Bir turda binlerce dosya belirince sohbete tek tek yazılmaz, klasör başına sayılır; azı eskisi gibi tek tek.
Kullanım: python kopru/test/cok_dosya_test.py"""
from __future__ import annotations

import importlib.util
import os
import shutil
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-dosya-")).resolve()
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
(G / "ev").mkdir()
P = G / "kok/proje"
(P / "src").mkdir(parents=True)
s = importlib.util.spec_from_file_location("kopru", Path(__file__).resolve().parents[1] / "atolye_kopru.py")
k = importlib.util.module_from_spec(s)
s.loader.exec_module(k)

Taban = next(c for c in vars(k).values() if isinstance(c, type) and "tur_sonu" in vars(c))


class Oturum(Taban):
    def __init__(self):
        self.cwd, self.olaylar, self.bildirilen, self.ciktilar = P, [], set(), None

    def yay(self, e):
        self.olaylar.append(e)

    def _turu_kaydet(self):
        pass


def tur(yap):
    o = Oturum()
    o.goruntu = k.tara(P)
    yap()
    o.tur_sonu()
    return o.olaylar


for i in range(5):
    (P / f"src/{i}.py").write_text("x")


def az():
    (P / "src/yeni.py").write_text("x")
    os.utime(P / "src/0.py", (1, 1))
    (P / "src/1.py").unlink()


e = tur(az)
assert sorted((x["goreli"], x["eylem"]) for x in e) == [
    ("src/0.py", "degisti"), ("src/1.py", "silindi"), ("src/yeni.py", "yeni")], e


def cok():
    for d in range(30):
        (P / f"kopya/k{d}").mkdir(parents=True)
        for i in range(100):
            (P / f"kopya/k{d}/{i}.txt").write_text("x")
    os.utime(P / "src/2.py", (1, 1))


e = tur(cok)
assert len(e) == 2, len(e)
assert e[0]["ev"] == "uyari" and e[0]["bilgi"] and "kopya/" in e[0]["metin"] and "3000" in e[0]["metin"], e[0]
assert (e[1]["goreli"], e[1]["eylem"]) == ("src/2.py", "degisti"), "asıl değişiklik kalabalıkta kaybolmaz"
e = tur(lambda: shutil.rmtree(P / "kopya"))
assert len(e) == 1 and "3000" in e[0]["metin"], e
shutil.rmtree(G)
print("tamam")
