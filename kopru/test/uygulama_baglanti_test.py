#!/usr/bin/env python3
"""Uygulama sözleşmesi (sdk/BELGE.md) gerçek bir köprüyle, uçtan uca: izin isteme ve reddetme, anahtar, sabit hata
kodları, kapalı işlemler, Android izin ekranının HTTP yolu, sdk/python istemcisi. Ayrı ATOLYE_EV; ajan yerine
sahte bir claude çalışır, kota harcanmaz.

Kullanım: python kopru/test/uygulama_baglanti_test.py
"""
from __future__ import annotations

import asyncio
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
from pathlib import Path

from websockets.asyncio.client import connect

DEPO = Path(__file__).resolve().parents[2]
GECICI = Path(tempfile.mkdtemp(prefix="atolye-uyg-"))
EV, TOKEN = GECICI / "ev", "ana-" + os.urandom(6).hex()
sys.path.insert(0, str(DEPO / "sdk" / "python"))
from atolye_baglanti import Atolye, AtolyeHatasi  # noqa: E402


async def iste(ws, op, **p):
    await ws.send(json.dumps({"no": 7, "op": op, **p}))
    while True:
        y = json.loads(await asyncio.wait_for(ws.recv(), 30))
        if y.get("no") == 7 and "ev" not in y:
            return y


def kod(f, *a, **kw):
    try:
        f(*a, **kw)
    except AtolyeHatasi as e:
        return e.kod
    return None


async def ana(port: int):
    def http(**q):
        r = urllib.request.Request(f"http://127.0.0.1:{port}/istemci?" + urllib.parse.urlencode(q),
                                   headers={"X-Atolye-Token": TOKEN})
        try:
            with urllib.request.urlopen(r, timeout=10) as y:
                return y.status, json.loads(y.read())
        except urllib.error.HTTPError as e:
            return e.code, None

    a = Atolye("Deneme", "com.ornek.deneme", aciklama="Dener", ajanlar=["claude", "olmayan"], model="opus",
               depo=GECICI / "istemci" / "atolye.json")
    assert await asyncio.to_thread(kod, a.baglan) == "atolye_kapali", "soracak kimse yok"

    async with connect(f"ws://127.0.0.1:{port}", max_size=None) as ws:
        assert "sonuc" in await iste(ws, "hello", token=TOKEN)

        async def izin(karar):
            while True:
                e = json.loads(await asyncio.wait_for(ws.recv(), 20))
                if e.get("ev") == "uygulama_izni":
                    await ws.send(json.dumps({"no": 9, "op": "uygulama_izni_yanit", "rid": e["rid"], "izin": karar}))
                    return e

        g = asyncio.create_task(asyncio.to_thread(kod, a.baglan))
        e = await izin(False)
        assert await g == "izin_verilmedi" and not a.bagli
        assert e["ad"] == "Deneme" and e["ajanlar"] == ["claude"] and e["aciklama"] == "Dener"
        assert sys.platform != "linux" or "python" in (e["program"] or ""), e
        g = asyncio.create_task(asyncio.to_thread(a.baglan))
        await izin(True)
        await g
        assert a.bagli and a.depo.stat().st_mode & 0o77 == 0

        l = (await iste(ws, "dis_istemciler"))["sonuc"]["istemciler"]
        assert l[0]["paket"] == "masaustu.com.ornek.deneme" and l[0]["model"] == "opus" and "token" not in l[0]

        assert {x["ad"] for x in await asyncio.to_thread(a.ajanlar)} >= {"claude", "codex"}
        assert await asyncio.to_thread(a.tek_tur, "selam") == "yanit: selam model=opus"
        assert await asyncio.to_thread(a.tek_tur, "selam", "claude", "sonnet") == "yanit: selam model=sonnet"
        await iste(ws, "dis_istemci_model", paket="masaustu.com.ornek.deneme", model="haiku", effort="")
        assert await asyncio.to_thread(a.tek_tur, "selam", "claude", "sonnet") == "yanit: selam model=haiku"
        assert await asyncio.to_thread(kod, a.sor, "x", "yok") == "ajan_yok"

        async with connect(f"ws://127.0.0.1:{port}") as d:
            s = (await iste(d, "hello", token=a._anahtar()))["sonuc"]
            assert s["protokol"] == 1
            assert (await iste(d, "gonder", oturum="yok", metin="x"))["kod"] == "oturum_yok"
            assert (await iste(d, "projeler"))["kod"] == "islem_kapali"
            assert (await iste(d, "tek_tur", ajan="claude", metin=""))["kod"] == "gecersiz_istek"
            # yetkisi olmayan uygulama: ajanın araçları kapalı, kendi onayını kendisi veremez
            oid = (await iste(d, "oturum_ac", ajan="claude", mod="serbest"))["sonuc"]["oturum"]
            assert oid["mod"] == "sor"
            assert (await iste(d, "oturum_ac", ajan="opencode"))["kod"] in ("yetki_yok", "ajan_yok")
            await iste(d, "gonder", oturum=oid["id"], metin="KOMUT")
            olaylar = []
            while not olaylar or olaylar[-1].get("ev") != "bitti":
                olaylar.append(json.loads(await asyncio.wait_for(d.recv(), 20)))
            assert not [e for e in olaylar if e.get("ev") == "onay"], "onay uygulamaya soruldu"
            argv = json.loads((EV.parent / "argv.log").read_text().splitlines()[-1])
            assert argv[argv.index("--tools") + 1] == "WebSearch,WebFetch" and "--strict-mcp-config" in argv, argv
            assert argv[argv.index("--permission-mode") + 1] == "default"
            assert json.loads((EV.parent / "karar.log").read_text())["behavior"] == "deny"
            # Android izin ekranı: izin yoksa sormaya döner; öneriler süzülür; yeniden uyandırmada anahtar aynı
            P = "com.ornek.android"
            assert http(paket=P, yalniz_varsa=1)[0] == 410
            st, y = http(paket=P, etiket="Android", ajanlar="codex,x", model="o p u s", aciklama="A")
            assert st == 200 and y["protokol"] == 1
            assert http(paket=P, yalniz_varsa=1)[1]["token"] == y["token"]
            kayit = {x["paket"]: x for x in json.loads((EV / "istemciler.json").read_text())}
            assert kayit[P]["oneri"] == {"ajanlar": ["codex"], "aciklama": "A"}
            # izin kaldırılınca bağlantı kapanır, istemci anahtarı unutur
            await iste(ws, "dis_istemci_kaldir", paket="masaustu.com.ornek.deneme")
            await asyncio.wait_for(d.wait_closed(), 10)
            assert d.close_code == 4401
        assert await asyncio.to_thread(kod, a.tek_tur, "x") == "izin_yok" and not a.bagli

    try:  # web sayfası izin isteyemez
        async with connect(f"ws://127.0.0.1:{port}", origin="https://ornek.com"):
            raise AssertionError("Origin kabul edildi")
    except AssertionError:
        raise
    except Exception:  # noqa: BLE001
        pass
    print("tamam")


def main():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    ikili = GECICI / "bin"
    for d in (EV, GECICI / "kok", ikili):
        d.mkdir(parents=True)
    (ikili / "claude").write_text(f"""#!{sys.executable}
import json, sys
if "--version" in sys.argv: print("2.9.9 (Claude Code)"); sys.exit()
a = sys.argv; m = a[a.index("--model") + 1] if "--model" in a else "-"
if "--input-format" in a:
    open("{GECICI}/argv.log", "a").write(json.dumps(a) + "\\n")
    for l in sys.stdin:
        j = json.loads(l)
        if j.get("type") == "user":
            print(json.dumps({{"type": "control_request", "request_id": "r1", "request": {{"subtype": "can_use_tool", "tool_name": "Bash", "input": {{"command": "rm x"}}}}}}), flush=True)
        if j.get("type") == "control_response" and j["response"]["request_id"] == "r1":
            open("{GECICI}/karar.log", "w").write(json.dumps(j["response"]["response"]))
            print(json.dumps({{"type": "result", "subtype": "success", "result": "ok", "session_id": "s"}}), flush=True)
    sys.exit()
ad = next((x for x in ("opus", "sonnet", "haiku") if x in m), m)
print(json.dumps({{"result": "yanit: " + sys.stdin.read().strip() + " model=" + ad}}))
""")
    (ikili / "claude").chmod(0o755)
    shutil.copy(DEPO / "kopru" / "atolye_kopru.py", GECICI / "kopru.py")
    ortam = {"PATH": f"{ikili}:/usr/bin:/bin", "HOME": str(GECICI), "ATOLYE_EV": str(EV), "ATOLYE_TOKEN": TOKEN,
             "ATOLYE_KOK": str(GECICI / "kok"), "ATOLYE_KIMLIK_YOK": "1", "LANG": "C.UTF-8"}
    (EV / "token").write_text(TOKEN)
    os.environ["ATOLYE_EV"] = str(EV)
    p = subprocess.Popen([sys.executable, str(GECICI / "kopru.py"), "--port", str(port)], env=ortam,
                         stdout=open(GECICI / "gunluk", "w"), stderr=subprocess.STDOUT)
    try:
        import time
        for _ in range(100):
            with socket.socket() as s:
                if s.connect_ex(("127.0.0.1", port)) == 0:
                    break
            time.sleep(0.1)
        asyncio.run(ana(port))
    except BaseException:
        print((GECICI / "gunluk").read_text()[-3000:])
        raise
    finally:
        p.terminate()
        p.wait(10)


if __name__ == "__main__":
    main()
