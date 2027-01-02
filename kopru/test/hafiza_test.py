#!/usr/bin/env python3
"""Ortak proje hafızası: dosya biçimi, ekleme/sınır, ajana giden not, tur sonu "Son çalışmalar", MCP aracı.
Ayrı ATOLYE_EV ile çalışır.

Kullanım: python kopru/test/hafiza_test.py
"""
from __future__ import annotations

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace

GECICI = Path(tempfile.mkdtemp(prefix="atolye-hafiza-"))
os.environ["ATOLYE_EV"] = str(GECICI / "ev")
os.environ["ATOLYE_KOK"] = str(GECICI / "kok")
(GECICI / "kok").mkdir(parents=True)
YOL = Path(__file__).resolve().parent.parent / "atolye_kopru.py"
spec = importlib.util.spec_from_file_location("atolye_kopru", YOL)
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)


def oturum(cwd: Path, **ek):
    v = dict(id="o1", sunucu=None, istemci=None, incelenen=None, mod="otomatik", cwd=cwd, sid=None, ajan="claude",
             baslik="Giriş ekranı", bildirilen=set(), yanki=False, asistan=False, ana_oturum="ana")
    v.update(ek)
    return SimpleNamespace(**v)


def main():
    # --- biçim
    bos = k.hafiza_bos()
    assert "## Kararlar" in bos and "## Bilinenler" in bos and "## Son çalışmalar" in bos
    assert k.hafiza_ajana(bos) == "", "boş hafıza ajana gitmez"
    m = k.hafiza_ekle("", "karar", "2026-12-21 · Claude: Ödeme ekranı yapılmayacak")
    m = k.hafiza_ekle(m, "karar", "2026-12-22 · Codex: Ödeme ekranı yapılmayacak")  # aynı içerik: eklenmez
    assert m.count("Ödeme ekranı") == 1, m
    m = k.hafiza_ekle(m, "bilgi", "2026-12-21 · Codex: test: flutter test")
    for i in range(70):
        m = k.hafiza_ekle(m, "bilgi", f"2026-12-21 · Codex: bilgi {i}")
    b = k.hafiza_bolum_maddeleri(m, ("bilgi",))
    assert len(b) == 60 and b[-1].endswith("bilgi 69") and "flutter test" not in m, len(b)
    # elle eklenmiş serbest metin ve bilinmeyen bölüm korunur
    el = "# Proje hafızası\n\nSerbest giriş.\n\n## Kararlar\n- elle karar\n\n## Notlarım\nbir şey\n"
    m2 = k.hafiza_ekle(el, "karar", "2026-12-21 · Claude: yeni")
    assert "Serbest giriş." in m2 and "## Notlarım\nbir şey" in m2 and "- elle karar\n- 2026-12-21 · Claude: yeni" in m2, m2
    assert "## Bilinenler" not in m2
    # calisma: en yeni başta, aynı oturum yerinde güncellenir, 12 sınırı
    c = k.hafiza_ekle("", "calisma", "10:00 · Claude · «a» · x.py", anahtar="o1")
    c = k.hafiza_ekle(c, "calisma", "10:05 · Codex · «b» · y.py", anahtar="o2")
    c = k.hafiza_ekle(c, "calisma", "10:10 · Claude · «a» · x.py, z.py", anahtar="o1")
    cm = k.hafiza_bolum_maddeleri(c, ("calisma",))
    assert len(cm) == 2 and "z.py" in cm[0] and "y.py" in cm[1], cm
    for i in range(20):
        c = k.hafiza_ekle(c, "calisma", f"t{i}", anahtar=f"x{i}")
    assert len(k.hafiza_bolum_maddeleri(c, ("calisma",))) == 12
    aj = k.hafiza_ajana(c)
    assert "<!--" not in aj and "## Kararlar" not in aj and "## Son çalışmalar" in aj, aj
    uzun = k.hafiza_bos()
    for i in range(60):
        uzun = k.hafiza_ekle(uzun, "bilgi", "x" * 300 + str(i))
    assert len(k.hafiza_ajana(uzun)) <= k.HAFIZA_NOT_SINIRI + 2

    # --- köprü: not, araç, tur sonu
    proje = GECICI / "proje"
    (proje / "alt").mkdir(parents=True)
    subprocess.run(["git", "init", "-q", str(proje)], check=True)
    kp = k.Kopru.__new__(k.Kopru)
    o1 = oturum(proje / "alt")
    assert kp.hafiza_yolu(o1) == proje / ".atolye" / "hafiza.md", "hafıza git kökünde"
    assert kp.hafiza_notu(o1) == "", "hafıza yokken not yok"
    assert kp.hafiza_yolu(oturum(proje, sunucu="ofis")) is None
    assert kp.hafiza_yolu(oturum(proje, yanki=True)) is None
    # Claude karar yazar
    r = kp.hafizaya_yaz(o1, "karar", "Giriş  yalnız\ntelefon numarasıyla")
    assert "hafiza.md" in r
    dosya = (proje / ".atolye" / "hafiza.md").read_text()
    assert "· Claude: Giriş yalnız telefon numarasıyla" in dosya, dosya
    for kotu in (("baska", "x"), ("karar", "  ")):
        try:
            kp.hafizaya_yaz(o1, *kotu)
            raise AssertionError(kotu)
        except ValueError:
            pass
    # Tur sonu: değişen dosyalar satırı
    o1.bildirilen = {str(proje / "alt" / "giris.dart"), str(proje / ".atolye" / "plan.md")}
    kp.hafiza_calisma(o1)
    o1.bildirilen = {str(proje / "README.md")}
    kp.hafiza_calisma(o1)
    dosya = (proje / ".atolye" / "hafiza.md").read_text()
    cal = k.hafiza_bolum_maddeleri(dosya, ("calisma",))
    assert len(cal) == 1 and "README.md, alt/giris.dart" in cal[0] and "«Giriş ekranı»" in cal[0], cal
    assert "plan.md" not in cal[0]
    # Yeni Codex sohbeti: tam hafıza + plan notu, bir kez
    (proje / ".atolye" / "plan.md").write_text("# Plan\n")
    o2 = oturum(proje, id="o2", ajan="codex")
    n = kp.hafiza_notu(o2)
    assert "kullanıcı görmez" in n and "telefon numarasıyla" in n and ".atolye/plan.md" in n and "README.md" in n, n
    assert "<!--" not in n
    assert kp.hafiza_notu(o2) == ""
    # Sürerken Claude yeni bilgi ekler → Codex'e yalnız o satır gider; Claude'a kendi yazdığı gitmez
    kp.hafiza_notu(o1)  # o1'in görüleni oluşur
    kp.hafizaya_yaz(o1, "bilgi", "Testler: flutter test")
    n2 = kp.hafiza_notu(o2)
    assert "başka bir ajan" in n2 and "flutter test" in n2 and "telefon numarasıyla" not in n2, n2
    assert kp.hafiza_notu(o1) == ""
    # Köprü yeniden başladı, sürdürülen sohbet (sid var): tam not yeniden gitmez
    o3 = oturum(proje, id="o3", sid="abc")
    assert kp.hafiza_notu(o3) == ""

    # --- MCP: araç listede, op eşlemesi
    kaynak = YOL.read_text()
    assert '"hafizaya_yaz": "yan_hafiza"' in kaynak and '{"name": "hafizaya_yaz"' in kaynak
    assert "hafiza" in k.YETENEKLER
    print("✓ hafıza testi geçti")


if __name__ == "__main__":
    main()
