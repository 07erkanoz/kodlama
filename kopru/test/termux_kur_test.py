#!/usr/bin/env python3
"""Termux kurulumu yarım yükseltme bırakmaz ve bırakılmışı onarır (22.12.2026: nodejs ve git yükseldi, openssl eski
kaldı; "CANNOT LINK … libcrypto.so.4", Claude kurulamadı). kur.sh'nin işlevleri sahte paket yöneticisiyle.

Kullanım: python kopru/test/termux_kur_test.py
"""
import re
import subprocess
import tempfile
from pathlib import Path

KUR = (Path(__file__).resolve().parents[1] / "kur.sh").read_text()
ISLEVLER = "\n".join(re.search(rf"^{ad}\(\) \{{.*?^\}}", KUR, re.M | re.S)[0]
                     for ad in ("tazele", "onar", "kopru_kitapligi", "calisiyor_mu"))


def kos(komut: str, node: str, websockets: bool = True) -> tuple[int, str]:
    d = Path(tempfile.mkdtemp(prefix="atolye-termux-"))
    kayit = d / "kayit"
    for ad, govde in {
        "node": node.replace("YUKSELDI", str(d / "yukseldi")),
        "apt-get": f'echo "apt-get $*" >> {kayit}; case "$*" in *full-upgrade*) touch {d}/yukseldi ;; esac',
        "dpkg": f'echo "dpkg $*" >> {kayit}',
        "pkg": f'echo "pkg $*" >> {kayit}',
        "pip": f'echo "pip $*" >> {kayit}',
        "python": "exit 0" if websockets else "exit 1",
    }.items():
        (d / ad).write_text(f"#!/bin/bash\n{govde}\n")
        (d / ad).chmod(0o755)
    r = subprocess.run(["bash", "-c", f"set -euo pipefail\nPATH={d}:$PATH\nuyar() {{ echo \"! $*\"; }}\nAPT=(apt-get -y)\n"
                        f"{ISLEVLER}\nif {komut}; then exit 0; else exit 7; fi"], capture_output=True, text=True, timeout=30)
    return r.returncode, kayit.read_text() if kayit.exists() else ""


KIRIK = """[ -f YUKSELDI ] && { echo v24; exit 0; }
echo 'CANNOT LINK EXECUTABLE "node": library "libcrypto.so.4" not found: needed by main executable' >&2; exit 1"""


def main():
    kod, kayit = kos("calisiyor_mu node --version", KIRIK)
    assert kod == 0 and "--fix-broken install" in kayit and "full-upgrade" in kayit, (kod, kayit)
    assert kos("calisiyor_mu node --version", "echo v24") == (0, ""), "çalışana dokunulmaz"
    assert kos("calisiyor_mu node --version", "echo baska hata; exit 1") == (7, ""), "başka hata onarımla karışmaz"
    kod, kayit = kos("tazele", "echo v24")
    assert kod == 0 and kayit.splitlines() == ["pkg update -y", "apt-get -y full-upgrade"], kayit
    kod, kayit = kos("tazele", "echo v24", websockets=False)
    assert kod == 0 and "pip install --upgrade --quiet websockets" in kayit, "Python yükseldi: köprünün kitaplığı yenilenir"
    # Depoyu tazeleyip yükseltmeden paket kuran yer kalmasın
    govde = KUR.replace(ISLEVLER.split("\nonar()")[0], "")
    for m in re.finditer(r"pkg update -y", govde):
        assert "full-upgrade" in govde[m.start():m.start() + 500], govde[m.start():m.start() + 200]
    print("✓ termux kurulum testi geçti")


if __name__ == "__main__":
    main()
