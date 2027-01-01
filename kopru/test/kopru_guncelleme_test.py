#!/usr/bin/env python3
"""Köprü güncellemesi bir ajan çalışırken köprüyü yeniden başlatmaz (21.12.2026: derlemelerin ortasında yeniden başladı):
kurulum betiği /mesgul'a sorar, meşgulse yeni dosyayı koyup işaret bırakır; boştaysa servisi yeniden başlatır.
Sahte systemctl/curl/ss ile; gerçek servise dokunmaz.

Kullanım: python kopru/test/kopru_guncelleme_test.py
"""
from __future__ import annotations

import asyncio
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


async def arada_is_baslarsa():
    """Güncelleme alındıktan sonra, köprü yeniden başlamadan bir iş başlarsa o iş kesilmez."""
    yer = G / "arada"
    yer.mkdir()
    k.__file__ = str(yer / "atolye_kopru.py")

    class Sahte:
        is_sayisi, _guncelleniyor, baslayan = 1, True, 0

        def baslatilamaz(self):
            return self.is_sayisi

        async def temiz_yeniden_baslat(self):
            self.baslayan += 1

    s = Sahte()
    kopru = next(v for v in vars(k).values() if isinstance(v, type) and "_guncelleyip_baslat" in vars(v))
    await kopru._guncelleyip_baslat(s)
    assert s.baslayan == 0 and not s._guncelleniyor and (yer / ".yeniden_bekliyor").exists()
    s.is_sayisi = 0
    await kopru._guncelleyip_baslat(s)
    assert s.baslayan == 1
    # işlerin bitmesini bekleyen daha yeni bir dosya, gelen eski sürümle ezilmez; elle eskiye dönmek serbest
    def kaynak(surum):
        return f'SURUM = "{surum}"\ndef main(): pass\n'
    s.oturumlar, dosya = {}, yer / "atolye_kopru.py"
    for duran, gelen, kalan in (("99.0.0", "98.0.0", "99.0.0"), ("99.0.0", "99.1.0", "99.1.0"), (k.SURUM, "0.1.0", "0.1.0")):
        s._guncelleniyor = False
        dosya.write_text(kaynak(duran))
        kopru.kopru_yaz(s, kaynak(gelen), None)
        assert dosya.read_text() == kaynak(kalan), (duran, gelen)
    s._guncelleyip_baslat = lambda: kopru._guncelleyip_baslat(s)
    await asyncio.sleep(0.8)


def main():
    asyncio.run(arada_is_baslarsa())
    cikti, ev = calistir("evet 2")
    assert "ATOLYE_DURUM=ertelendi" in cikti and "restart" not in cikti, cikti
    assert (ev / "kopru" / ".yeniden_bekliyor").exists()
    cikti, ev = calistir("hayir")
    assert "restart atolye-kopru.service" in cikti and "ertelendi" not in cikti, cikti
    assert not (ev / "kopru" / ".yeniden_bekliyor").exists()
    # yeni kurulumun servis birimi bellek sınırıyla yazılır
    assert "'MemoryHigh=45%' 'MemoryMax=65%' ''" in k.UZAK_KOPRU_KURULUM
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
