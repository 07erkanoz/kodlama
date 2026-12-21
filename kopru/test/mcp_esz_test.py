#!/usr/bin/env python3
"""Oturumlar MCP'si çağrıları birbirini beklemeden yürütür; iptal edilen "kullanıcıya çalıştır" köprüde de kapanır.
21.12.2026: kullanıcının terminalde çalıştırmasını bekleyen asılı bir çağrının arkasında "dosyayı gönder" takıldı.
Ayrı ATOLYE_EV ile kendi köprüsünü başlatır; ajan çalıştırmaz.

Kullanım: python kopru/test/mcp_esz_test.py
"""
from __future__ import annotations

import asyncio
import json
import os
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from websockets.asyncio.client import connect

KOPRU = Path(__file__).resolve().parent.parent / "atolye_kopru.py"
PORT = int(os.environ.get("MCP_ESZ_PORT", "8953"))
G = Path(tempfile.mkdtemp(prefix="atolye-mcp-esz-"))
EV, KOK = G / "ev", G / "kok"
(KOK / "proje").mkdir(parents=True)
(KOK / "proje" / "rapor.txt").write_text("rapor\n")
ENV = {**os.environ, "ATOLYE_EV": str(EV), "ATOLYE_KOK": str(KOK)}


async def oturum_ac() -> str:
    token = (EV / "token").read_text().strip()
    for _ in range(50):
        try:
            ws = await connect(f"ws://127.0.0.1:{PORT}", max_size=None)
            break
        except OSError:
            await asyncio.sleep(0.2)
    await ws.send(json.dumps({"no": 1, "op": "hello", "token": token}))
    await ws.send(json.dumps({"no": 2, "op": "oturum_ac", "ajan": "claude", "cwd": str(KOK / "proje"), "mod": "otomatik"}))
    while True:
        y = json.loads(await ws.recv())
        if y.get("no") == 2:
            await ws.close()
            return y["sonuc"]["oturum"]["id"]


def main():
    subprocess.run([sys.executable, str(KOPRU), "--token", "mcp-esz-" + os.urandom(6).hex(), "--token-goster"],
                   env=ENV, check=True, capture_output=True)
    kopru = subprocess.Popen([sys.executable, str(KOPRU), "--port", str(PORT), f"--gunluk={G / 'kopru.log'}"],
                             env=ENV, stdin=subprocess.DEVNULL, start_new_session=True)
    try:
        oid = asyncio.run(oturum_ac())
        import urllib.request
        assert urllib.request.urlopen(f"http://127.0.0.1:{PORT}/mesgul", timeout=5).read() == b"hayir"
        mcp = subprocess.Popen([sys.executable, str(KOPRU), "--oturumlar-mcp", str(EV), str(PORT), oid],
                               env=ENV, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

        def gonder(m):
            mcp.stdin.write(json.dumps({"jsonrpc": "2.0", **m}) + "\n")
            mcp.stdin.flush()

        def oku(sure=15):
            t = time.time()
            satir = mcp.stdout.readline()
            assert satir, "MCP kapandı"
            assert time.time() - t < sure, "geç geldi"
            return json.loads(satir)
        gonder({"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}})
        oku()
        # 1) kullanıcının terminalde çalıştırmasını bekleyen çağrı: asılı kalır
        gonder({"id": 2, "method": "tools/call", "params": {"name": "kullaniciya_calistir", "arguments": {
            "komut": "echo merhaba", "neden": "deneme"}}})
        time.sleep(1)
        # 2) arkasından dosya gönderme: beklemeden dönmeli
        t = time.time()
        gonder({"id": 3, "method": "tools/call", "params": {"name": "kullaniciya_gonder", "arguments": {
            "yol": str(KOK / "proje" / "rapor.txt")}}})
        y = oku(sure=10)
        assert y["id"] == 3 and not y["result"]["isError"], y
        assert "gönderildi" in y["result"]["content"][0]["text"], y
        print(f"   ✓ dosya gönderme asılı çağrıyı beklemedi ({time.time() - t:.2f} sn)")
        # 3) asılı çağrı iptal edilir: köprüde de kapanır, cevap hemen gelir
        t = time.time()
        gonder({"method": "notifications/cancelled", "params": {"requestId": 2, "reason": "kullanıcı yazdı"}})
        y = oku(sure=10)
        assert y["id"] == 2 and "İptal" in y["result"]["content"][0]["text"], y
        print(f"   ✓ iptal köprüde kapandı ({time.time() - t:.2f} sn)")
        kayit = [json.loads(x) for x in (EV / "kayit" / f"{oid}.jsonl").read_text().splitlines()]
        durumlar = [x["durum"] for x in kayit if x.get("ev") == "terminal_istek"]
        assert durumlar == ["bekliyor", "iptal"], durumlar
        mcp.stdin.close()
        mcp.wait(5)
        print("✓ mcp eşzamanlılık testi geçti")
    finally:
        os.killpg(kopru.pid, signal.SIGTERM)


if __name__ == "__main__":
    main()
