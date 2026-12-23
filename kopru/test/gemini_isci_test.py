#!/usr/bin/env python3
"""Yankı'da işi Gemini API ile yapan işçi: Codex'siz çalışır, kayıtlı anahtarı alır, model açılamazsa iş başka
modele düşmez. Sahte `opencode`; gerçek anahtar ve ağ yok.

Kullanım: python kopru/test/gemini_isci_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import sys
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-gemini-"))
for x in ("ev/kayit", "kok/a", "bin", "bos"):
    (G / x).mkdir(parents=True)
for ad in ("GEMINI_API_KEY", "GOOGLE_GENERATIVE_AI_API_KEY"):
    os.environ.pop(ad, None)
YOL = os.environ["PATH"]
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  PATH=f"{G / 'bin'}:/usr/bin:/bin")
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)

SAHTE = f"""#!{sys.executable}
import json, os, sys
def yaz(m): print(json.dumps(m), flush=True)
open({str(G / 'kayit')!r}, "a").write(json.dumps({{"arg": sys.argv[1:], "anahtar": os.environ.get("GEMINI_API_KEY")}}) + "\\n")
if sys.argv[1] == "models":
    print("google/gemini-3.8-flash\\ngoogle/gemini-4-neon\\ngoogle/gemini-flash-latest\\ngoogle/gemini-3.1-flash-tts-preview"
          "\\ngoogle/gemini-embedding-2\\ngoogle/lyria-3-pro-preview\\ngoogle/gemini-3.1-flash-live-preview"); sys.exit()
for satir in sys.stdin:
    m = json.loads(satir); y, p = m.get("method"), m.get("params") or {{}}
    open({str(G / 'kayit')!r}, "a").write(json.dumps({{"y": y, "p": p}}) + "\\n")
    if y == "session/set_config_option" and p.get("value") == "google/yok":
        yaz({{"jsonrpc": "2.0", "id": m["id"], "error": {{"code": 1, "message": "model yok"}}}}); continue
    if y == "session/prompt":
        yaz({{"jsonrpc": "2.0", "method": "session/update", "params": {{"update": {{"sessionUpdate": "agent_message_chunk",
             "content": {{"text": "yaptım"}}}}}}}})
    yaz({{"jsonrpc": "2.0", "id": m["id"], "result": {{"sessionId": "g1", "stopReason": "end_turn"}}}})
"""


def sahte_kur():
    (G / "bin/opencode").write_text(SAHTE)
    (G / "bin/opencode").chmod(0o755)


def kayit() -> list[dict]:
    f = G / "kayit"
    r = [json.loads(s) for s in f.read_text().splitlines()] if f.exists() else []
    f.unlink(missing_ok=True)
    return r


async def main():
    kp = k.Kopru("t")
    olaylar: list[dict] = []
    kp.yayinla = olaylar.append

    async def iste(op, **m):
        return await kp.istek(None, {"op": op, **m})

    async def bekle():
        for _ in range(200):
            if o.durum == "bos":
                return
            await asyncio.sleep(0.05)
        raise AssertionError("iş bitmedi")

    async def hata(metin, **m):
        try:
            await iste("gonder", oturum=o.id, metin="merhaba", **m)
        except RuntimeError as e:
            assert metin in str(e), e
            assert o.durum == "bos"
            return
        raise AssertionError("hata beklenirdi")

    r = await iste("oturum_ac", ajan="codex", yanki=True, cwd=str(G / "kok/a"), isci="gemini", yazili="gemini")
    o = kp.oturumlar[r["oturum"]["id"]]
    assert (o.isci, o.yazili) == ("gemini", "gemini")
    await hata("anahtarı yok")
    await iste("kimlik_ayarla", anahtar="GEMINI_API_KEY", deger="deneme-anahtari")
    await hata("OpenCode gerekli")
    sahte_kur()

    # yazılı iş: Codex hiç açılmaz, anahtar komut satırında değil ortamda
    await iste("gonder", oturum=o.id, metin="dosyayı düzelt")
    await bekle()
    s = kayit()
    assert o.surec is None and s[0]["anahtar"] == "deneme-anahtari" and "deneme-anahtari" not in json.dumps(s[0]["arg"]), s[0]
    assert any(x.get("y") == "session/set_config_option" and x["p"]["value"] == k.GEMINI_ISCI_MODELI for x in s)
    metinler = [e for e in olaylar if e.get("ev") == "metin"]
    assert metinler and metinler[-1]["metin"] == "yaptım" and metinler[-1]["kaynak"] == "gemini", metinler
    assert [e for e in olaylar if e.get("ev") == "bitti"][-1]["hata"] is None

    # Gemini sesinin verdiği iş, yazıyı Codex yanıtlasa da doğrudan işi yapana gider
    await iste("yanki_ayar", oturum=o.id, yazili="codex", claude_model="google/gemini-4-neon")
    olaylar.clear()
    await iste("gonder", oturum=o.id, metin="testleri çalıştır", sesle=True)
    await bekle()
    s = kayit()
    assert o.surec is None and any(x.get("p", {}).get("value") == "google/gemini-4-neon" for x in s), s
    assert "Gemini" in k.gemini_tanitimi(o, "tr", False)

    # model açılamıyor: iş OpenCode'un varsayılan modeline gitmez
    await iste("yanki_ayar", oturum=o.id, yazili="gemini", claude_model="google/yok")
    olaylar.clear()
    await iste("gonder", oturum=o.id, metin="merhaba")
    await bekle()
    assert not any(x.get("y") == "session/prompt" for x in kayit())
    assert "google/yok" in [e for e in olaylar if e.get("ev") == "bitti"][-1]["hata"], olaylar

    # model listesi: yalnız iş yapabilenler, en yeni önce, varsayılanı işaretli
    m = (await iste("modeller", ajan="gemini"))["modeller"]
    assert [x["ad"] for x in m] == ["Gemini Flash (en yeni)", "Gemini 4 Neon", "Gemini 3.8 Flash"], m
    assert [x["id"] for x in m if x["varsayilan"]] == [k.GEMINI_ISCI_MODELI]
    assert all(x["anahtar"] != "deneme-anahtari" for x in kayit()), "liste için anahtar verilmez"

    # kayıttan açılınca seçim durur; bilinmeyen değer Codex'e döner
    assert k.CodexOturum(kp, {**o.veri(), "id": "x"}).yazili == "gemini"
    assert k.CodexOturum(kp, {**o.veri(), "id": "y", "yazili": "baska"}).yazili == "codex"
    await o.kapat()
    print("✓ Gemini işçisi testi geçti")


asyncio.run(main())
