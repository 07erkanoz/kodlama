#!/usr/bin/env python3
"""Windows kurulumunun köprü tarafı (sahte betikle, her sistemde) ve cihaza ad verme."""
import re
import asyncio
import os
import sys
import tempfile
from pathlib import Path

GECICI = Path(tempfile.mkdtemp(prefix="atolye-winkur-"))
os.environ.update(ATOLYE_EV=str(GECICI / "ev"), ATOLYE_KIMLIK_YOK="1")
os.environ.pop("ATOLYE_CIHAZ", None)
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import atolye_kopru as K  # noqa: E402

CIKTI = """ATOLYE_IS git vardi
✓ Git kurulu
ATOLYE_IS gh tamam
ATOLYE_IS codex suruyor
==> Codex kuruluyor
✓ Codex kuruldu
ATOLYE_IS codex tamam
ATOLYE_IS flutter hata fatal: unable to access
! Flutter kurulamadı
ATOLYE_IS godot suruyor
"""


async def kurulum():
    k, olay, argv = K.Kopru("t"), [], []
    k.yayinla = olay.append

    def betik(cikti):
        def ver(ad, metin):
            assert metin is K.WINDOWS_KUR_BETIK
            return [sys.executable, "-X", "utf8", "-c",
                    f"import sys; print({cikti!r}, end=''); open({str(GECICI / 'argv')!r}, 'w').write(' '.join(sys.argv[1:]))"]
        K.powershell_betigi = ver

    async def kur(ajanlar, araclar):
        olay.clear()
        await k._windows_kur(ajanlar, araclar)
        ilk = {x["kimlik"]: x["durum"] for x in olay[0]["isler"]}
        for _ in range(200):
            if k._kur["bitti"]:
                break
            await asyncio.sleep(0.05)
        await asyncio.sleep(0.05)
        argv[:] = (GECICI / "argv").read_text().split()
        return ilk, {x["kimlik"]: x for x in k.kur_durum()["isler"]}

    betik(CIKTI)
    ilk, son = await kur(["codex", "gemini"], ["godot", "flutter", "tailscale", "rm -rf"])
    assert list(ilk) == ["git", "gh", "node", "codex", "tailscale", "flutter", "godot"], ilk
    assert set(ilk.values()) == {"sirada"}
    assert argv == ["-Ajanlar", "codex", "-Araclar", "tailscale,flutter,godot"], argv
    assert son["git"]["durum"] == "vardi" and son["codex"]["durum"] == "tamam"
    assert son["flutter"] == {"kimlik": "flutter", "durum": "hata", "neden": "fatal: unable to access"}
    assert son["godot"]["durum"] == "hata" and son["godot"]["neden"], "yarım kalan satır sürüyor görünmez"
    assert olay[-1]["tur"] == "bitti" and len(olay[-1]["isler"]) == 7
    assert not any("ATOLYE_IS" in (x.get("metin") or "") for x in olay)
    # Yalnız olmayan satır yeniden denenir; ötekilerin durumu korunur.
    betik("ATOLYE_IS git vardi\nATOLYE_IS gh vardi\nATOLYE_IS flutter tamam\n")
    ilk, son = await kur([], ["flutter"])
    assert ilk["flutter"] == "sirada" and ilk["codex"] == "tamam" and ilk["godot"] == "hata", ilk
    assert son["flutter"]["durum"] == "tamam" and son["gh"]["durum"] == "tamam", son
    print("✓ Windows kurulumu: satırlar, hata nedeni, tek satırı yeniden deneme")


async def ad():
    k, olay = K.Kopru("t"), []
    k.yayinla = olay.append
    kendi = K.cihazin_kendi_adi()
    assert K.cihaz_adi() == kendi and K.verilen_cihaz_adi() is None
    assert (await k.istek(None, {"op": "cihaz_adi_yaz", "ad": "  Ofis\n bilgisayarı  "}))["ad"] == "Ofis bilgisayarı"
    assert olay[-1] == {"ev": "cihaz_adi", "ad": "Ofis bilgisayarı", "verildi": True}
    d = await k.istek(None, {"op": "durum"})
    assert d["makine"] == "Ofis bilgisayarı" and d["adi_verildi"] is True and "cihaz_adi" in d["yetenekler"]
    assert (await k.istek(None, {"op": "cihaz_anahtarlari"}))["ad"] == "Ofis bilgisayarı"
    assert len((await k.istek(None, {"op": "cihaz_adi_yaz", "ad": "a" * 99}))["ad"]) == 40
    assert (await k.istek(None, {"op": "cihaz_adi_yaz", "ad": " "}))["ad"] == kendi
    assert K.verilen_cihaz_adi() is None and not K.CIHAZ_ADI_DOSYASI.exists()
    # Güncellemeden önce sorulan: yarıda kalacak iş var mı.
    assert d["kesilecek_is"] is False
    k.izlemeler()["x"] = {"id": "x"}
    assert k.kesilecek_is() is True
    k.izlemeler().clear()
    assert k.kesilecek_is() is False
    print("✓ cihaz adı: verilir, kısaltılır, boşaltınca kendi adına döner")


def betikler():
    """Windows PowerShell 5.1'de ayrılmış sözcükle adlandırılan işlev betiğin tamamını açılmaz yapar."""
    ayrilmis = """assembly base begin break catch class command configuration continue data define do dynamicparam else
        elseif end enum exit filter finally for foreach from function hidden if in inlinescript interface module namespace
        parallel param private process public return sequence static switch throw trap try type until using var while
        workflow""".split()
    bulunan = [(ad, v) for ad, v in vars(K).items()
               if ad.startswith("WINDOWS_") and isinstance(v, str) and "function " in v]
    assert any(ad == "WINDOWS_KUR_BETIK" for ad, _ in bulunan)
    for ad, v in bulunan:
        for islev in re.findall(r"^function ([\w-]+)", v, re.M):
            assert islev.lower() not in ayrilmis, (ad, islev)
    print("✓ Windows betikleri: ayrılmış sözcük yok")


def agy_guncelle():
    """Antigravity'nin kurucusu, program kuruluysa bir şey yapmaz: kurulu olan kendi komutuyla güncellenir."""
    import subprocess
    ev = GECICI / "agyev"
    (ev / ".local/bin").mkdir(parents=True)
    agy = ev / ".local/bin/agy"
    for kod in (0, 3):
        agy.write_text(f'#!/bin/sh\n[ "$1" = --version ] && {{ echo 9.9; exit; }}\necho "$@" >> "$HOME/iz"\nexit {kod}\n')
        agy.chmod(0o755)
        r = subprocess.run(["bash", "-c", K.sunucu_kur_komutu(["agy"])], input="\n", text=True, capture_output=True,
                           timeout=60, env={"HOME": str(ev), "PATH": "/usr/bin:/bin", "ATOLYE_BEKCI": "0.1"})
        assert set((ev / "iz").read_text().split()) == {"update"}, r.stdout + r.stderr
        assert (r.returncode == 0) == (kod == 0), (kod, r.returncode, r.stdout)
    print("✓ kurulu Antigravity kendi komutuyla güncellenir, düşerse söylenir")


async def main():
    if sys.platform.startswith("linux"):
        agy_guncelle()
    betikler()
    await kurulum()
    await ad()

try:
    asyncio.run(main())
finally:
    import shutil
    shutil.rmtree(GECICI, ignore_errors=True)
