#!/usr/bin/env python3
"""Güvenlik duvarı (firewalld) denetimi: bölge bulma, portun Tailscale'e açık olup olmadığı, açma betiği.
Ayrı ATOLYE_EV ile çalışır; gerçek duvara dokunmaz.

Kullanım: python kopru/test/duvar_test.py
"""
from __future__ import annotations

import importlib.util
import os
import subprocess
import tempfile
from pathlib import Path

GECICI = Path(tempfile.mkdtemp(prefix="atolye-duvar-"))
os.environ["ATOLYE_EV"] = str(GECICI / "ev")
os.environ["ATOLYE_KOK"] = str(GECICI / "kok")
(GECICI / "kok").mkdir(parents=True)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)

PUBLIC = """<?xml version="1.0" encoding="utf-8"?>
<zone><short>Public</short><service name="ssh"/><port port="1714-1764" protocol="tcp"/>
<rule family="ipv4"><source address="10.0.0.0/8"/><service name="x"/><accept/></rule></zone>"""


def kur(etc: dict[str, str], sistem: dict[str, str], conf: str = "DefaultZone=public\n") -> tuple[Path, Path]:
    kok, sis = GECICI / f"etc{len(list(GECICI.iterdir()))}", GECICI / f"usr{len(list(GECICI.iterdir()))}"
    for d, dosyalar in ((kok, etc), (sis, sistem)):
        (d / "zones").mkdir(parents=True)
        for ad, xml in dosyalar.items():
            (d / "zones" / f"{ad}.xml").write_text(xml)
    (kok / "firewalld.conf").write_text(conf)
    return kok, sis


def main():
    # port aralığı
    assert k._port_kapsar("8765", 8765) and k._port_kapsar("8000-9000", 8765)
    assert not k._port_kapsar("1714-1764", 8765) and not k._port_kapsar(None, 8765)

    # izin denetimi
    assert not k.duvar_izinli(PUBLIC, 8765)
    assert k.duvar_izinli('<zone target="ACCEPT"/>', 8765)
    assert k.duvar_izinli('<zone><port port="8765" protocol="tcp"/></zone>', 8765)
    assert not k.duvar_izinli('<zone><port port="8765" protocol="udp"/></zone>', 8765)
    kural = '<zone><rule family="ipv4"><source address="{a}"/><port port="8765" protocol="tcp"/><accept/></rule></zone>'
    assert k.duvar_izinli(kural.format(a="100.64.0.0/10"), 8765)
    assert k.duvar_izinli(kural.format(a="100.0.0.0/8"), 8765)
    assert not k.duvar_izinli(kural.format(a="10.0.0.0/8"), 8765)
    assert not k.duvar_izinli(kural.format(a="100.100.115.93"), 8765)  # tek cihaz: tüm tailnet değil
    assert k.duvar_izinli('<zone><rule><port port="8765" protocol="tcp"/><accept/></rule></zone>', 8765)
    assert not k.duvar_izinli('<zone><rule><port port="8765" protocol="tcp"/><reject/></rule></zone>', 8765)
    assert not k.duvar_izinli("bozuk<", 8765)

    # bölge: arayüz atanmadıysa varsayılan, atandıysa o bölge (sistem dizinindeki tanım da okunur)
    kok, sis = kur({"public": PUBLIC}, {"trusted": '<zone target="ACCEPT"/>'})
    assert k.firewalld_bolgesi(kok=kok) == "public"
    d = k.duvar_durumu(8765, kok=kok, sistem=sis, etkin=True)
    assert d["engelli"] and d["bolge"] == "public", d
    assert "--zone=public" in d["komut"] and "100.64.0.0/10" in d["komut"] and "port=8765" in d["komut"]
    kok, sis = kur({"public": PUBLIC, "trusted": '<zone target="ACCEPT"><interface name="tailscale0"/></zone>'}, {})
    assert k.firewalld_bolgesi(kok=kok) == "trusted"
    assert not k.duvar_durumu(8765, kok=kok, sistem=sis, etkin=True)["engelli"]
    kok, sis = kur({}, {"home": "<zone/>"}, conf="# yorum\nDefaultZone=home\n")
    assert k.firewalld_bolgesi(kok=kok) == "home"
    assert k.duvar_durumu(8765, kok=kok, sistem=sis, etkin=True)["engelli"]
    assert k.duvar_durumu(8765, kok=kok, sistem=sis, etkin=False) is None

    # açma betiği: sahte sudo/firewall-cmd ile parola ve komut akışı
    bin_ = GECICI / "bin"
    bin_.mkdir()
    kayit = GECICI / "kayit"
    (bin_ / "firewall-cmd").write_text(f'#!/bin/sh\necho "$@" >> {kayit}\n')
    (bin_ / "sudo").write_text(
        '#!/bin/bash\nif [ "$1" = -n ]; then [ -n "$SUDO_SERBEST" ] || exit 1; shift; exec "$@"; fi\n'
        'if [ "$1" = -S ]; then shift 3; IFS= read -r p; [ "$p" = dogru ] || { echo "Sorry, try again." >&2; exit 1; }; exec "$@"; fi\n')
    for f in bin_.iterdir():
        f.chmod(0o755)
    ortam = {**os.environ, "PATH": f"{bin_}:{os.environ['PATH']}", "Z": "public", "R": k.duvar_kurali(8765)}

    def calis(girdi: str, **ek):
        kayit.unlink(missing_ok=True)
        return subprocess.run(["bash", "-c", k.DUVAR_BETIGI], input=girdi + "\n", capture_output=True, text=True,
                              env={**ortam, **ek})
    if os.getuid() != 0:
        r = calis("")
        assert r.returncode == 5 and "ATOLYE_PAROLA_GEREK" in r.stdout, r
        r = calis("yanlis")
        assert r.returncode != 0 and "Sorry, try again" in r.stderr, r
        assert not kayit.exists()
        r = calis("dogru")
        assert r.returncode == 0, r
        satirlar = kayit.read_text().splitlines()
        assert satirlar == ["--permanent --zone=public --add-rich-rule=" + k.duvar_kurali(8765), "--reload"], satirlar
        r = calis("", SUDO_SERBEST="1")
        assert r.returncode == 0 and len(kayit.read_text().splitlines()) == 2, r
    print("duvar_test: tamam")


if __name__ == "__main__":
    main()
