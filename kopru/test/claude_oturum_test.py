#!/usr/bin/env python3
"""Bilgisayardaki Claude sohbetlerini Atölye'de sürdürme: listeleme (başlık, klasör, son ileti), içe alma (geçmiş,
--resume … --fork-session, kalıcılık), kötü kimlik. Sahte ~/.claude/projects ve ayrı ATOLYE_EV ile.

Kullanım: python kopru/test/claude_oturum_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import tempfile
from pathlib import Path

GECICI = Path(tempfile.mkdtemp(prefix="atolye-claude-oturum-"))
os.environ["ATOLYE_EV"] = str(GECICI / "ev")
os.environ["ATOLYE_KOK"] = str(GECICI / "kok")
(GECICI / "kok" / "proje").mkdir(parents=True)
(GECICI / "ev" / "kayit").mkdir(parents=True)
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
k.CLAUDE_PROJELERI = GECICI / "projects"
SID = "0a5f480b-4abc-49e8-8da1-389872036f24"


def yaz(ad: str, olaylar: list[dict]):
    d = k.CLAUDE_PROJELERI / "-proje"
    d.mkdir(parents=True, exist_ok=True)
    with open(d / f"{ad}.jsonl", "w") as f:
        for e in olaylar:
            f.write(json.dumps(e, ensure_ascii=False) + "\n")
        f.write(json.dumps({"type": "attachment", "dolgu": "x" * 3000}) + "\n")


def main():
    cwd = str(GECICI / "kok" / "proje")
    yaz(SID, [
        {"type": "user", "cwd": cwd, "entrypoint": "claude-desktop", "message": {"role": "user", "content": "Giriş ekranını yap"}},
        {"type": "assistant", "cwd": cwd, "message": {"content": [{"type": "text", "text": "Yaptım, testler geçti."}]}},
        {"type": "user", "cwd": cwd, "message": {"content": [{"type": "tool_result", "content": "çıktı"}]}},
        {"type": "user", "cwd": cwd, "isMeta": True, "message": {"content": "<system-reminder>gizli</system-reminder>"}},
        {"type": "custom-title", "customTitle": "Giriş ekranı"},
        {"type": "user", "cwd": cwd, "message": {"content": "Şimdi kayıt ol ekranı"}},
    ])
    yaz("bos", [{"type": "user", "cwd": "/yok/boyle/klasor", "message": {"content": "x"}}])
    L = k.claude_oturumlari()
    assert [o["sid"] for o in L] == [SID], L  # var olmayan klasördeki sohbet listede yok
    o = L[0]
    assert o["baslik"] == "Giriş ekranı" and o["cwd"] == cwd and o["nereden"] == "claude-desktop", o
    assert o["son"] == "Şimdi kayıt ol ekranı", o
    iletiler = k.claude_son_iletiler(k.CLAUDE_PROJELERI / "-proje" / f"{SID}.jsonl")
    assert iletiler == [("kullanici", "Giriş ekranını yap"), ("ajan", "Yaptım, testler geçti."),
                        ("kullanici", "Şimdi kayıt ol ekranı")], iletiler

    async def ana():
        kp = k.Kopru(0)
        r = await kp.istek(None, {"op": "claude_oturumu_al", "sid": SID})
        ot = kp.oturumlar[r["oturum"]["id"]]
        assert ot.sid == SID and ot._catal and ot.baslik.startswith("↺ Giriş ekranı"), ot.baslik
        ot._bayrak = {"--fork-session"}
        a = ot._args()
        i = a.index("--resume")
        assert a[i:i + 3] == ["--resume", SID, "--fork-session"], a
        kayit = [json.loads(x) for x in open(k.EV / "kayit" / f"{ot.id}.jsonl")]
        assert [x["ev"] for x in kayit] == ["kullanici", "metin", "kullanici", "uyari"], kayit
        yeniden = k.ClaudeOturum(kp, ot.veri())
        assert yeniden._catal and yeniden.kaynak_sid == SID
        L2 = (await kp.istek(None, {"op": "claude_oturumlari"}))["oturumlar"]
        assert L2[0]["atolyede"] is True
        for kotu in ("../../etc/passwd", "", "a" * 100):
            try:
                await kp.istek(None, {"op": "claude_oturumu_al", "sid": kotu})
                raise AssertionError(kotu)
            except ValueError:
                pass
        try:
            await kp.masaustu_ajani_ac("rm -rf /", True)
            raise AssertionError("bilinmeyen uygulama açıldı")
        except ValueError:
            pass
    asyncio.run(ana())
    print("✓ claude oturum testi geçti")


if __name__ == "__main__":
    main()
