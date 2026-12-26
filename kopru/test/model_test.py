#!/usr/bin/env python3
"""Claude modelleri: adlarda sürüm, eski Claude Code'a açık kimlik, yeni sürümün sohbetten öğrenilmesi, bağlı
uygulamanın (Folio) modeli. Ayrı ATOLYE_EV; ajan çalıştırmaz.

Kullanım: python kopru/test/model_test.py
"""
import asyncio
import importlib.util
import os
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-model-"))
os.environ["ATOLYE_EV"], os.environ["ATOLYE_KOK"], os.environ["CLAUDE_CONFIG_DIR"] = str(G / "ev"), str(G / "kok"), str(G)
os.environ.pop("ANTHROPIC_MODEL", None)
(G / "ev" / "kayit").mkdir(parents=True)
(G / "kok").mkdir()
(G / "bin").mkdir()
for ajan, surum in (("claude", "2.1.354 (Claude Code)"), ("codex", "codex-cli 1.0.0")):  # kurulu görünsünler
    (G / "bin" / ajan).write_text(f"#!/bin/sh\necho '{surum}'\n")
    (G / "bin" / ajan).chmod(0o755)
os.environ["PATH"] = f"{G / 'bin'}:{os.environ['PATH']}"
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
FOLIO = "com.erkanoz.evrak_convert"


async def main():
    kp = k.Kopru(0)
    adlar = {m["id"]: m["ad"] for m in await kp.modeller("claude")}
    assert adlar == {"opus": "Opus 5.6", "sonnet": "Sonnet 5.6", "fable": "Fable 5.2", "haiku": "Haiku 5.5"}, adlar

    a = k._claude_anahtari("claude")
    k._CLAUDE_SURUMLERI[a] = (2, 1, 352)
    assert k.claude_model_kimligi("opus") == "claude-opus-5-6" and k.claude_model_kimligi("haiku") == "haiku"
    assert k.claude_model_kimligi(None) is None, "varsayılan bilinmiyorsa Claude'un kararına dokunulmaz"
    k.claude_modelini_ogren(None, "claude-opus-5-5")
    assert k.claude_model_kimligi(None) == "claude-opus-5-6"
    assert next(m["id"] for m in await kp.modeller("claude") if m.get("varsayilan")) == "opus"
    k._CLAUDE_SURUMLERI[a] = (2, 1, 354)
    assert k.claude_model_kimligi("opus") == "opus" and k.claude_model_kimligi(None) is None

    k.claude_modelini_ogren("opus", "claude-opus-5-7")
    k.claude_modelini_ogren("sonnet", "claude-sonnet-5-5")  # eski: geri gitmez
    k.claude_modelini_ogren("haiku", "claude-haiku-5-5-20261001")
    k.claude_modelini_ogren("fable", "claude-opus-9-9")  # yedek modele düşmüş
    assert k.claude_model_surumleri() == {"opus": "5.7", "sonnet": "5.6", "haiku": "5.5", "fable": "5.2"}

    kp.dis_istemci_ekle(FOLIO, "Folio")
    kp.dis_istemci_ekle("com.baska", "Başka")

    async def ac(paket, **m):
        o = (await kp.dis_istek(paket, {"op": "oturum_ac", "ajan": "claude", "model": "haiku", "effort": "low", **m}))["oturum"]
        return o["model"], o["effort"]
    assert await ac(FOLIO) == ("opus", "high")
    assert await ac("com.baska") == ("haiku", "low")
    assert (await ac(FOLIO, ajan="codex", model="gpt-6-luna"))[0] == "gpt-6-luna", "yalnız Claude'da"
    await kp.istek(None, {"op": "dis_istemci_model", "paket": FOLIO, "model": "sonnet", "effort": "medium"})
    assert await ac(FOLIO) == ("sonnet", "medium")
    await kp.istek(None, {"op": "dis_istemci_model", "paket": FOLIO, "model": "", "effort": ""})
    assert await ac(FOLIO) == ("haiku", "low"), "uygulama seçsin"
    kp.dis_istemci_ekle(FOLIO, "Folio")  # yeniden izin: seçim kalır
    assert await ac(FOLIO) == ("haiku", "low")
    liste = (await kp.istek(None, {"op": "dis_istemciler"}))["istemciler"]
    assert all("token" not in x for x in liste)
    for kotu in ({"paket": "yok"}, {"paket": FOLIO, "model": "--x"}, {"paket": FOLIO, "model": "opus", "effort": "çok"}):
        try:
            await kp.istek(None, {"op": "dis_istemci_model", **kotu})
            raise AssertionError(kotu)
        except ValueError:
            pass
    try:
        await kp.dis_istek(FOLIO, {"op": "dis_istemci_model", "paket": FOLIO, "model": "fable"})
        raise AssertionError("uygulama kendi modelini değiştirdi")
    except PermissionError:
        pass
    print("✓ model testi geçti")

asyncio.run(main())
