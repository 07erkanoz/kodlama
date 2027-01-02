#!/usr/bin/env python3
"""Antigravity girişi: agy'nin eski ve yeni giriş menüsü tanınır, yazısı yine değişirse varsayılan seçilir; adres hiç
gelmezse pencere dönüp durmaz, ekranda yazan söylenir. Sahte agy ile; ağa ve hesaba dokunmaz.

Kullanım: python kopru/test/agy_giris_test.py
"""
import asyncio
import importlib.util
import os
import shutil
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-agygiris-"))
for ad in ("ev", "kok", "bin", "home"):
    (G / ad).mkdir()
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G / "home"), PATH=f"{G / 'bin'}:{os.environ['PATH']}")
os.environ.pop("GEMINI_API_KEY", None)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
k.AGY_BEKLEME = 1

AGY = r'''#!/bin/bash
printf '\033[?2026$p\033[1mWelcome to the\033[0m Antigravity CLI\r\n%s\r\n' "$MENU"
[ "$SUS" = doner ] && while ! read -r -t 0.2 x; do printf '.'; done
[ "$SUS" = hep ] && while sleep 0.2; do printf 'bekle '; done
[ "$SUS" = 1 ] && { read -r x; read -r x; read -r x; sleep 30; }
read -r x
printf 'Open the URL below:\r\n\033[4mhttps://accounts.google.com/o/oauth2/auth?a=1&b=2\033[0m\r\n'
read -r kod
if [ "$SUS" = kapanir ]; then printf 'Got an error:\r\n\r\ninvalid_grant\r\n'; exit 1; fi
if [ "$kod" = dogru-kod-123456 ]; then mkdir -p "$HOME/.config/antigravity"; echo x > "$HOME/.config/antigravity/credential-user-scope"; sleep 30
else printf 'Got an error:\r\n\r'; sleep 0.3; printf '\ntoken exchange '; sleep 0.3; printf 'failed: oauth2: "invalid_grant"\r\n'; sleep 30; fi
'''
(G / "bin/agy").write_text(AGY)
(G / "bin/agy").chmod(0o755)


async def dene(menu: str, kod: str | None, sus: str = "") -> tuple[list[str], dict]:
    shutil.rmtree(G / "home/.config", ignore_errors=True)
    os.environ.update(MENU=menu, SUS=sus)
    kopru = k.Kopru.__new__(k.Kopru)
    kopru._giris, kopru.giris_sorunlari, kopru._giris_kimligi = None, {}, "k1"
    olaylar: list[dict] = []
    kopru.yayinla = olaylar.append
    await kopru._agy_giris(str(G / "bin/agy"))
    for _ in range(200):
        await asyncio.sleep(0.1)
        if kod and any(o["tur"] == "kod_iste" for o in olaylar):
            await kopru.giris_kod_gonder(kod, "k1")
            kod = None
        if olaylar[-1]["tur"] == "bitti":
            break
    return [o["tur"] for o in olaylar], olaylar[-1]


async def main():
    tam = ["basladi", "url", "kod_iste", "bitti"]
    for menu in ("Select login method:\r\n> 1. Google OAuth", "Select login method:\r\n> 1. Continue with Google\r\n  2. Use enterprise SSO",
                 "Bambaska bir menu"):
        turler, son = await dene(menu, "dogru-kod-123456")
        assert turler == tam and son["basarili"] is True, (menu, turler, son)
    turler, son = await dene("> 1. Continue with Google", "yanlis-kod-123456")
    assert turler == tam and son["basarili"] is False and "Kod kabul edilmedi" in son["hata"], son
    turler, son = await dene("Hizmet bolgende yok", None, "1")
    assert turler == ["basladi", "bitti"] and "Hizmet bolgende yok" in son["hata"], son
    turler, son = await dene("> 1. Continue with Google", "yanlis-kod-123456", "kapanir")
    assert turler == tam and "Kod kabul edilmedi" in son["hata"], son
    turler, son = await dene("Bambaska bir menu", "dogru-kod-123456", "doner")
    assert turler == tam and son["basarili"] is True, (turler, son)
    turler, son = await dene("Bambaska bir menu", None, "hep")
    assert turler == ["basladi", "bitti"] and "adresini vermedi" in son["hata"], (turler, son)
    print("agy girişi: tamam")


try:
    asyncio.run(main())
finally:
    shutil.rmtree(G, ignore_errors=True)
