#!/usr/bin/env python3
"""Termux kurulumu yarım yükseltme bırakmaz ve bırakılmışı onarır (22.12.2026: nodejs ve git yükseldi, openssl eski
kaldı; "CANNOT LINK … libcrypto.so.4", Claude kurulamadı). Paket listesi inmediyse ("Unable to locate package python",
23.12.2026) başka aynalar denenir. kur.sh'nin işlevleri sahte paket yöneticisiyle.

Kullanım: python kopru/test/termux_kur_test.py
"""
import re
import subprocess
import tempfile
from pathlib import Path

KUR = (Path(__file__).resolve().parents[1] / "kur.sh").read_text()
ISLEVLER = "\n".join(re.search(rf"^{ad}\(\) \{{.*?^\}}", KUR, re.M | re.S)[0]
                     for ad in ("depo_hazir", "ayna_yaz", "depoyu_tazele", "yukselt", "tazele", "onar", "kopru_kitapligi", "calisiyor_mu"))


def kos(komut: str, node: str = "echo v24", websockets: bool = True, liste: str = "true", kaynak: str = "",
        deb822: bool = False) -> tuple[int, str]:
    """`liste`: paket listesinin indiği koşul (kabuk); $KAYNAK depo dosyasıdır, $KAYIT o ana dek çalışan komutlar."""
    d = Path(tempfile.mkdtemp(prefix="atolye-termux-"))
    depo = d / "etc/apt" / ("sources.list.d/main.sources" if deb822 else "sources.list")
    depo.parent.mkdir(parents=True)
    depo.write_text(kaynak)
    kayit = d / "kayit"
    for ad, govde in {
        "node": node.replace("YUKSELDI", str(d / "yukseldi")),
        "apt-get": f'echo "apt-get $*" >> {kayit}; case "$*" in *full-upgrade*) touch {d}/yukseldi ;; esac',
        "apt-cache": f'KAYNAK={depo}; KAYIT={kayit}; if {liste}; then echo "python | 3.14 | depo"; fi',
        "dpkg": f'echo "dpkg $*" >> {kayit}',
        "pkg": f'echo "pkg $*" >> {kayit}',
        "pip": f'echo "pip $*" >> {kayit}',
        "python": "exit 0" if websockets else "exit 1",
    }.items():
        (d / ad).write_text(f"#!/bin/bash\n{govde}\n")
        (d / ad).chmod(0o755)
    r = subprocess.run(["bash", "-c", f"set -euo pipefail\nPATH={d}:$PATH\nPREFIX={d}\ntamam() {{ :; }}\nuyar() {{ echo \"! $*\"; }}\nAPT=(apt-get -y)\n"
                        f"{ISLEVLER}\nif {komut}; then exit 0; else exit 7; fi"], capture_output=True, text=True, timeout=30)
    kos.kaynak, kos.cikti = depo.read_text(), r.stdout
    kos.ipv4 = (d / "etc/apt/apt.conf.d/98atolye-ipv4").exists()
    return r.returncode, kayit.read_text() if kayit.exists() else ""


KIRIK = """[ -f YUKSELDI ] && { echo v24; exit 0; }
echo 'CANNOT LINK EXECUTABLE "node": library "libcrypto.so.4" not found: needed by main executable' >&2; exit 1"""


def ayna_testi():
    bozuk = "deb https://bozuk.example/apt/termux-main stable main\n"
    kod, kayit = kos("depoyu_tazele", kaynak=bozuk)
    assert kod == 0 and kayit == "pkg update -y\n" and kos.kaynak == bozuk, "çalışan aynaya dokunulmaz"
    # pkg update "başarılı" ama liste inmemiş; ikinci ayna çalışıyor
    ikinci = "grep -q https://packages.termux.dev/ $KAYNAK"
    kod, kayit = kos("depoyu_tazele", kaynak=bozuk, liste=ikinci)
    assert kod == 0 and kayit.count(" update") == 3 and "packages.termux.dev" in kos.kaynak and not kos.ipv4, (kod, kayit)
    kod, _ = kos("depoyu_tazele", kaynak="Types: deb\nURIs: https://bozuk.example/apt/termux-main\nSuites: stable\n",
                 liste=ikinci, deb822=True)
    assert kod == 0 and "Suites: stable" in kos.kaynak and "URIs: https://packages.termux.dev/" in kos.kaynak, kos.kaynak
    kod, _ = kos("depoyu_tazele", kaynak="", liste=ikinci)
    assert kod == 0, "depo dosyası boşsa yazılır"
    kod, _ = kos("depoyu_tazele", kaynak=bozuk, liste="grep -q ForceIPv4=true $KAYIT")
    assert kod == 0 and kos.ipv4, "IPv6 çalışmıyorsa IPv4 kalıcı olur"
    kod, kayit = kos("depoyu_tazele", kaynak=bozuk, liste="false")
    assert kod == 7 and kayit.count(" update") == 7, (kod, kayit)
    kod, kayit = kos("depoyu_tazele", kaynak="deb https://baska.example/depo stable main\n", liste="false")
    assert kod == 7 and "Play Store" in kos.cikti and "baska.example" in kos.kaynak, "başka dağıtımın deposu bozulmaz"
    # İlk kurulum: yükseltme depo adresini değiştirdi, liste yeniden inene kadar hiçbir paket görünmez
    degisti = "! grep -q full-upgrade $KAYIT || [ $(grep -c '^pkg update' $KAYIT) -ge 2 ]"
    for komut in ("tazele", "depoyu_tazele && yukselt"):
        kod, kayit = kos(komut, kaynak=bozuk, liste=degisti)
        assert kod == 0 and kayit.splitlines() == ["pkg update -y", "apt-get -y full-upgrade", "pkg update -y"], kayit
    kod, kayit = kos("tazele", kaynak=bozuk, liste="false")
    assert kod == 7 and "full-upgrade" not in kayit, "liste yokken yükseltme denenmez"


def main():
    kod, kayit = kos("calisiyor_mu node --version", KIRIK)
    assert kod == 0 and "--fix-broken install" in kayit and "full-upgrade" in kayit, (kod, kayit)
    assert kos("calisiyor_mu node --version", "echo v24") == (0, ""), "çalışana dokunulmaz"
    assert kos("calisiyor_mu node --version", "echo baska hata; exit 1") == (7, ""), "başka hata onarımla karışmaz"
    kod, kayit = kos("tazele", "echo v24")
    assert kod == 0 and kayit.splitlines() == ["pkg update -y", "apt-get -y full-upgrade"], kayit
    kod, kayit = kos("tazele", "echo v24", websockets=False)
    assert kod == 0 and "pip install --upgrade --quiet websockets" in kayit, "Python yükseldi: köprünün kitaplığı yenilenir"
    ayna_testi()
    assert KUR.count("full-upgrade") == 1, "yükseltme yalnız yukselt ile yapılır"
    # Depoyu tazeleyip yükseltmeden paket kuran yer kalmasın; liste denetimini atlayan yer de olmasın
    assert KUR.count("pkg update -y") == 1, "depo yalnız depoyu_tazele ile tazelenir"
    govde = KUR.replace(ISLEVLER.split("\nonar()")[0], "")
    for m in re.finditer(r"! depoyu_tazele", govde):
        assert "yukselt ||" in govde[m.start():m.start() + 600], govde[m.start():m.start() + 200]
    print("✓ termux kurulum testi geçti")


if __name__ == "__main__":
    main()
