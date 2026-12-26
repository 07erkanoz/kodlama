#!/usr/bin/env python3
"""Köprünün bütün testleri: her dosya ayrı süreçte, dördü birden. Yayından önce CI'da da bu çalışır.

Testler gerçek ajanlara, gerçek köprüye ve kullanıcının dosyalarına dokunmaz: HOME geçicidir, PATH'te claude, codex,
opencode ve agy yoktur. Biri bile düşerse, süresi dolarsa ya da "✗ atlandı" derse çıkış kodu 1 olur.

Kullanım: python kopru/test/hepsi.py [ad …]     (ad: yalnız adı bunları içeren testler)
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

BURASI = Path(__file__).resolve().parent
AJANLAR = {"claude", "codex", "opencode", "agy", "gemini", "node_modules"}
SURE = 240


def sade_yol(g: Path) -> str:
    """Sistemin komutları, ajanlar olmadan."""
    if os.name == "nt":
        return os.environ["PATH"]
    b = g / "yol"
    b.mkdir()
    for d in (Path(sys.executable).parent, *map(Path, ("/usr/bin", "/bin", "/usr/sbin"))):
        if d.is_dir():
            for x in d.iterdir():
                if x.name not in AJANLAR and not (b / x.name).is_symlink():
                    (b / x.name).symlink_to(x)
    return str(b)


def calistir(dosya: Path, g: Path, yol: str, no: int) -> tuple[Path, bool, float, str]:
    ev, bas = g / dosya.stem, time.monotonic()
    (ev / "tmp").mkdir(parents=True)
    ortam = {k: v for k, v in os.environ.items() if not k.startswith(("ATOLYE_", "CLAUDE", "ANTHROPIC", "OPENAI", "GEMINI"))}
    ortam.update(PATH=yol, HOME=str(ev), TMPDIR=str(ev / "tmp"), DUMAN_PORT=str(8937 + no), PYTHONUNBUFFERED="1",
                 GIT_CONFIG_GLOBAL=str(g / "gitconfig"))
    try:
        s = subprocess.run([sys.executable, str(dosya)], env=ortam, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           stdin=subprocess.DEVNULL, timeout=SURE, encoding="utf-8", errors="replace")
        cikti, oldu = s.stdout, s.returncode == 0 and "✗ atlandı" not in s.stdout
    except subprocess.TimeoutExpired as e:
        cikti = (e.stdout or b"").decode("utf-8", "replace") + f"\n{SURE} saniyede bitmedi"
        oldu = False
    return dosya, oldu, time.monotonic() - bas, cikti


def main() -> int:
    dosyalar = [*sorted(BURASI.glob("*_test.py")), BURASI / "duman.py"]
    if len(sys.argv) > 1:
        dosyalar = [d for d in dosyalar if any(a in d.name for a in sys.argv[1:])]
    if not dosyalar:
        print("test bulunamadı")
        return 1
    g, bas, dusen = Path(tempfile.mkdtemp(prefix="atolye-hepsi-")), time.monotonic(), []
    try:
        (g / "gitconfig").write_text("[user]\n\tname = test\n\temail = test@example.com\n"
                                     "[init]\n\tdefaultBranch = main\n")
        yol = sade_yol(g)
        with ThreadPoolExecutor(4) as h:
            for i in as_completed([h.submit(calistir, d, g, yol, n) for n, d in enumerate(dosyalar)]):
                d, oldu, sure, cikti = i.result()
                print(f"{'✓' if oldu else '✗'} {d.stem}  {sure:.0f} sn", flush=True)
                if not oldu:
                    dusen.append(d.stem)
                    print("    " + "\n    ".join(cikti.strip().splitlines()[-40:]), flush=True)
    finally:
        shutil.rmtree(g, ignore_errors=True)
    print(f"{len(dosyalar) - len(dusen)}/{len(dosyalar)} geçti, {time.monotonic() - bas:.0f} sn"
          + (f"; düşen: {', '.join(dusen)}" if dusen else ""))
    return 1 if dusen else 0


if __name__ == "__main__":
    sys.exit(main())
