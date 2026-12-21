#!/usr/bin/env python3
"""Köprü güncellemesi bir ajan çalışırken köprüyü yeniden başlatmaz (21.12.2026: derlemelerin ortasında yeniden başladı):
kurulum betiği /mesgul'a sorar, meşgulse yeni dosyayı koyup işaret bırakır; boştaysa servisi yeniden başlatır.
Sahte systemctl/curl/ss ile; gerçek servise dokunmaz.

Kullanım: python kopru/test/kopru_guncelleme_test.py
"""
from __future__ import annotations

import importlib.util
import os
import subprocess
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-guncelleme-"))
os.environ["ATOLYE_EV"] = str(G / "ev-yerel")
os.environ["ATOLYE_KOK"] = str(G)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)


def calistir(mesgul: str) -> tuple[str, Path]:
    d = G / mesgul.split()[0]
    bin_, ev = d / "bin", d / "ev"
    bin_.mkdir(parents=True)
    (ev / "kopru").mkdir(parents=True)
    (ev / "token").write_text("t")
    (ev / "kopru" / "atolye_kopru.py").write_text("eski")
    kayit = d / "kayit"
    for ad, govde in {
        "systemctl": f'echo "$@" >> {kayit}; exit 0',
        "curl": f'echo "{mesgul}"',
        "ss": 'echo "LISTEN 0 100 127.0.0.1:8999 0.0.0.0:*"',
        "hostname": "echo deneme",
    }.items():
        (bin_ / ad).write_text(f"#!/bin/sh\n{govde}\n")
        (bin_ / ad).chmod(0o755)
    r = subprocess.run(["sh", "-c", k.UZAK_KOPRU_KURULUM, "atolye", "8999", "ssh-ed25519 AAAA deneme", str(ev),
                        str(d / "authorized_keys"), "1", "1"], input="yeni", capture_output=True, text=True,
                       env={**os.environ, "PATH": f"{bin_}:{os.environ['PATH']}", "HOME": str(d)}, timeout=60)
    assert r.returncode == 0, (r.stdout, r.stderr)
    assert (ev / "kopru" / "atolye_kopru.py").read_text() == "yeni"
    return r.stdout + (kayit.read_text() if kayit.exists() else ""), ev


def main():
    cikti, ev = calistir("evet 2")
    assert "ATOLYE_DURUM=ertelendi" in cikti and "restart" not in cikti, cikti
    assert (ev / "kopru" / ".yeniden_bekliyor").exists()
    cikti, ev = calistir("hayir")
    assert "restart atolye-kopru.service" in cikti and "ertelendi" not in cikti, cikti
    assert not (ev / "kopru" / ".yeniden_bekliyor").exists()
    # yeni kurulumun servis birimi bellek sınırıyla yazılır
    assert "'MemoryHigh=45%' 'MemoryMax=65%' 'OOMScoreAdjust=300'" in k.UZAK_KOPRU_KURULUM
    # Claude Desktop bekçisi: yalnız son açılıştan sonra çökme izi varsa yeniden açar
    gunluk = G / "main.log"
    gunluk.write_text("Starting app\nGPU process gone\n[gpu-recovery] 20 GPU process deaths — terminal crash loop, action: exit\n")
    assert k.claude_desktop_coktu_mu(gunluk)
    gunluk.write_text(gunluk.read_text() + "Starting app\n[info] window created\n")
    assert not k.claude_desktop_coktu_mu(gunluk), "yeniden açıldıktan sonra eski çökme sayılmaz"
    assert not k.claude_desktop_coktu_mu(G / "yok.log")
    # masaüstü uygulaması köprünün cgroup'u dışında başlar
    komut = k.masaustu_baslatma_komutu("/usr/share/applications/com.anthropic.Claude.desktop")
    assert komut[:2] in (["kstart", "--application"], ["systemd-run", "--user"]), komut
    print("✓ köprü güncelleme testi geçti")


if __name__ == "__main__":
    main()
