#!/usr/bin/env python3
"""Bağlı uygulama başka bir makinedeki ajanı kullanır: iki gerçek köprü süreci, sahte "claude". Uygulama yalnız
kendi makinesindeki köprüye bağlıdır; kısa soru, sohbet, uygulamanın kendi araçları, durdurma, kaybolan cevap,
kapalı makine ve iznin kaldırılması.

Kullanım: python kopru/test/uygulama_makine_test.py
"""
from __future__ import annotations

import asyncio
import contextlib
import json
import os
import shutil
import sys
import time

from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosed

from komsu_test import G, Hat, Makine

PAKET = "com.ornek.deneme"
# Tek tur: "TEK <makinenin klasörü>". Sohbet: "MCP" uygulamanın aracını çağırır, "YAVAS" kesilene kadar bekler.
SAHTE = r'''#!%s
import json, os, subprocess, sys, time
A = sys.argv
if "--help" in A or "--version" in A: print("2.1.358 (Claude Code)"); sys.exit()
def yaz(o): print(json.dumps(o), flush=True)
model = A[A.index("--model") + 1] if "--model" in A else "-"
if "--input-format" not in A:
    m = sys.stdin.read().strip()
    if m == "UYU":
        open(os.environ["HOME"] + "/uyuyan", "w").write(str(os.getpid())); time.sleep(60)
    open(os.environ["HOME"] + "/tekler", "a").write(m + "\n")
    print(json.dumps({"result": "TEK " + m + " " + model + " " + os.environ["HOME"]})); sys.exit()
def arac():
    t = json.loads(A[A.index("--mcp-config") + 1])["mcpServers"]["deneme"]
    s = subprocess.Popen([t["command"], *t["args"]], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    s.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "ara", "arguments": {}}}) + "\n"); s.stdin.flush()
    r = json.loads(s.stdout.readline()); s.stdin.close(); s.wait(10)
    return json.dumps(r.get("result") or r.get("error"))
for satir in sys.stdin:
    m = json.loads(satir)
    if m["type"] == "control_request":
        yaz({"type": "control_response", "response": {"subtype": "success", "request_id": m["request_id"], "response": {}}}); continue
    if m["type"] != "user": continue
    yaz({"type": "system", "subtype": "init", "session_id": "s", "model": "x", "tools": []})
    c = m["message"]["content"].split("\n")[-1]
    if c == "YAVAS":
        while '"interrupt"' not in sys.stdin.readline(): pass
    metin = "MCP " + arac() if c == "MCP" else "SOHBET " + c + " " + os.environ["HOME"] + " " + " ".join(A[A.index("--tools"):][:2] if "--tools" in A else ["serbest"])
    yaz({"type": "assistant", "message": {"id": "m", "content": [{"type": "text", "text": metin}]}})
    yaz({"type": "result", "subtype": "success", "is_error": False, "result": metin, "usage": {}})
''' % sys.executable


def calisiyor(pid: int) -> bool:
    with contextlib.suppress(OSError):
        return open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split()[0] != "Z"
    return False


def ajan_mi(pid: str, ev: str) -> bool:
    """[ev] makinesinin sohbet süren sahte claude'u mu."""
    with contextlib.suppress(OSError):
        c = open(f"/proc/{pid}/cmdline").read()
        return "--input-format" in c and "/claude" in c and f"HOME={ev}\0" in open(f"/proc/{pid}/environ").read() + "\0"
    return False


class Uygulama:
    async def ac(self, port, token):
        self.w, self.olay, self.bekleyen, self.no = await connect(f"ws://127.0.0.1:{port}", max_size=None), [], {}, 0

        async def oku():
            with contextlib.suppress(ConnectionClosed):
                async for m in self.w:
                    j = json.loads(m)
                    if "ev" not in j:
                        self.bekleyen.pop(j["no"]).set_result(j)
                        continue
                    self.olay.append(j)
                    if j["ev"] == "mcp" and j["mesaj"].get("id") is not None:
                        self.bekleyen[j["no"]] = asyncio.get_running_loop().create_future()
                        await self.w.send(json.dumps({
                            "no": j["no"], "op": "mcp_yanit", "oturum": j["oturum"],
                            "mesaj": {"jsonrpc": "2.0", "id": j["mesaj"]["id"], "result": {"bulundu": 42}}}))
        self.g = asyncio.create_task(oku())
        return (await self.ham("hello", token=token))["sonuc"]

    async def ham(self, op, **p):
        self.no += 1
        no = self.no + 100000
        self.bekleyen[no] = f = asyncio.get_running_loop().create_future()
        await self.w.send(json.dumps({"no": no, "op": op, **p}))
        return await asyncio.wait_for(f, 90)

    async def iste(self, op, **p):
        r = await self.ham(op, **p)
        assert "hata" not in r, r
        return r["sonuc"]

    async def bitti(self, oid, sure=30):
        for _ in range(sure * 20):
            if y := [e for e in self.olay if e["ev"] == "bitti" and e.get("oturum") == oid]:
                metin = [e["metin"] for e in self.olay if e["ev"] == "metin" and e.get("oturum") == oid]
                self.olay.clear()
                return y[-1], metin[-1] if metin else ""
            await asyncio.sleep(0.05)
        raise AssertionError((oid, self.olay[-5:]))

    async def kapat(self):
        await self.w.close()
        self.g.cancel()


async def main():
    (G / "bin/claude").write_text(SAHTE)
    (G / "bin/claude").chmod(0o755)
    a, b = Makine("ofis"), Makine("evpc")
    hat, u = Hat(b.port), Uygulama()
    for m in (a, b):
        (m.g / ".claude").mkdir()
        (m.g / ".claude/.credentials.json").write_text("{}")
    (a.g / "ev/istemciler.json").write_text(json.dumps([{"paket": PAKET, "token": "uygulama-anahtari", "etiket": "Deneme"}]))
    b_kaydi = lambda: [x for x in json.loads((b.g / "ev/oturumlar.json").read_text()) if x.get("istemci")]
    try:
        for m in (a, b):
            m.ac()
        await asyncio.gather(a.baglan(), b.baglan())
        await hat.ac()
        ba, bb = await a.iste("komsu_bilgi"), await b.iste("komsu_bilgi")
        assert (await a.iste("dis_makineler"))["makineler"] == []
        assert "hata" in await a.ham("dis_istemci_model", paket=PAKET, ajan="claude", makine=bb["kimlik"]), "tanınmayan makine"
        for x, bx, y, by, port in ((a, ba, b, bb, hat.port), (b, bb, a, ba, a.port)):
            t = (await y.iste("komsu_anahtar", kimlik=bx["kimlik"], ad=x.ad))["token"]
            await x.iste("komsu_ekle", kimlik=by["kimlik"], ad=y.ad, token=t, ts="127.0.0.1", port=port, adresler=[])
        assert (await a.iste("dis_makineler"))["makineler"] == [{"kimlik": bb["kimlik"], "ad": "evpc"}]
        assert {x["ad"] for x in (await a.iste("dis_makine", makine=bb["kimlik"]))["ajanlar"]} >= {"claude", "gemini"}
        assert (await a.iste("dis_makine", makine=bb["kimlik"], ajan="claude"))["modeller"]

        await u.ac(a.port, "uygulama-anahtari")
        burada = (await u.iste("oturum_ac", ajan="claude"))["oturum"]["id"]
        assert str(a.g) in (await u.iste("tek_tur", metin="bir"))["metin"]

        # --- kullanıcı makineyi ve modeli seçer: uygulama hiçbir şey değiştirmeden orası yanıtlar
        await a.iste("dis_istemci_model", paket=PAKET, ajan="claude", model="haiku", makine=bb["kimlik"])
        k = (await a.iste("dis_istemciler"))["istemciler"][0]
        assert (k["makine_ad"], k["ajan"], k["model"]) == ("evpc", "claude", "haiku") and "token" not in k
        y = (await u.iste("tek_tur", ajan="claude", model="opus", metin="iki"))["metin"]
        assert y.startswith("TEK iki ") and "haiku" in y and y.endswith(str(b.g)), y
        assert (await u.iste("durum"))["makine"] == "evpc"

        o = (await u.iste("oturum_ac", baslik="Uzak"))["oturum"]["id"]
        await u.iste("gonder", oturum=o, metin="merhaba")
        e, metin = await u.bitti(o)
        assert not e.get("hata") and metin.startswith("SOHBET merhaba " + str(b.g)) and "WebSearch,WebFetch" in metin, metin
        assert b_kaydi() and not [x for x in (await b.iste("oturumlar"))["oturumlar"]], "orada listede görünmez"
        assert {x["id"] for x in (await u.iste("oturumlar"))["oturumlar"]} == {o, burada}
        assert "merhaba" in json.dumps(await u.iste("gecmis", oturum=o))
        await u.iste("gonder", oturum=burada, metin="sen")  # eski sohbet açıldığı makinede sürer
        assert str(a.g) in (await u.bitti(burada))[1]

        # --- uygulamanın kendi araçları oradaki ajana da açık
        m = (await u.iste("oturum_ac", mcp="deneme"))["oturum"]["id"]
        await u.iste("gonder", oturum=m, metin="MCP")
        assert '"bulundu": 42' in (await u.bitti(m))[1]

        # --- durdurma
        await u.iste("gonder", oturum=o, metin="YAVAS")
        await asyncio.sleep(0.5)
        await u.iste("durdur", oturum=o)
        await u.bitti(o)
        t = asyncio.create_task(u.ham("tek_tur", metin="UYU"))
        await asyncio.sleep(2)
        assert (await u.iste("tek_tur_durdur", hedef=u.no + 100000))["durdu"] is True
        assert (await asyncio.wait_for(t, 15))["kod"] == "durduruldu"
        # soru sürerken uygulamanın modeli buraya alındı: durdurma yine başladığı makineye gider
        secim = next(x for x in (await a.iste("dis_istemciler"))["istemciler"] if x["paket"] == PAKET)
        t, no = asyncio.create_task(u.ham("tek_tur", metin="UYU")), u.no + 100001
        await asyncio.sleep(2)
        await a.iste("dis_istemci_model", paket=PAKET, makine="", ajan="claude", model="")
        assert (await u.iste("tek_tur_durdur", hedef=no))["durdu"] is True
        assert (await asyncio.wait_for(t, 15))["kod"] == "durduruldu"
        # ajanı kullanıcı seçtiyse modeli uygulama değiştiremez
        assert " - " in (await u.iste("tek_tur", ajan="claude", model="opus", metin="sabit"))["metin"]
        await a.iste("dis_istemci_model", paket=PAKET, makine=secim["makine"], ajan=secim.get("ajan") or "",
                     model=secim.get("model") or "", effort="", **({} if secim.get("ajan") else {"uygulama_secsin": True}))

        # --- cevap yolda kaybolur: istek bir kez yapılır
        hat.kes = 1
        assert (await u.iste("tek_tur", metin="birkez"))["metin"].startswith("TEK birkez")
        assert hat.kesilen == 1 and (b.g / "tekler").read_text().count("birkez") == 1

        # --- uygulama yeniden bağlanır, süren turun olayları yine gelir
        await u.iste("gonder", oturum=o, metin="YAVAS")
        await u.kapat()
        await u.ac(a.port, "uygulama-anahtari")
        await u.iste("gecmis", oturum=o)
        await u.iste("durdur", oturum=o)
        await u.bitti(o)

        # --- uygulama kapandı: orada süren kısa sorusu da durur
        t = asyncio.create_task(u.ham("tek_tur", metin="UYU"))
        uyuyan = b.g / "uyuyan"
        uyuyan.unlink(missing_ok=True)
        while not (uyuyan.exists() and uyuyan.read_text()):
            await asyncio.sleep(0.1)
        await u.kapat()
        t.cancel()
        bas = time.monotonic()
        while calisiyor(int(uyuyan.read_text())):
            assert time.monotonic() - bas < 20, "kısa soru uygulama kapanınca sürdü"
            await asyncio.sleep(0.2)
        await u.ac(a.port, "uygulama-anahtari")

        # --- komut ve dosya izni geri alınınca oradaki açık ajan eski yetkiyle sürmez
        await a.iste("dis_istemci_araclar", paket=PAKET, acik=True)
        await u.iste("gonder", oturum=o, metin="yetkili")
        assert (await u.bitti(o))[1].endswith("serbest"), "izin öteki makineye geçmedi"
        pid = lambda: {int(x) for x in os.listdir("/proc") if x.isdigit() and ajan_mi(x, str(b.g))}  # noqa: E731
        assert pid()
        await a.iste("dis_istemci_araclar", paket=PAKET, acik=False)
        bas = time.monotonic()
        while pid():
            assert time.monotonic() - bas < 20, "ajan eski yetkiyle açık kaldı"
            await asyncio.sleep(0.2)
        await u.iste("gonder", oturum=o, metin="kisitli")
        assert "WebSearch,WebFetch" in (await u.bitti(o))[1]

        # --- makine kapalı: anlaşılır, sabit kodlu hata; kullanıcı burayı seçince sürer
        await b.ayril()
        await asyncio.to_thread(b.kapat)
        r = await u.ham("tek_tur", metin="x")
        assert r["kod"] == "makine_yok" and "evpc" in r["hata"], r
        assert {x["id"] for x in (await u.iste("oturumlar"))["oturumlar"]} == {burada}
        await a.iste("dis_istemci_model", paket=PAKET, makine="", uygulama_secsin=True)
        assert str(a.g) in (await u.iste("tek_tur", metin="bura"))["metin"]
        # kapalı makineye gidecek geri alma bekler; izin yeniden verilince o makine açılınca gitmez
        bekleyen = lambda: [x for x in json.loads((a.g / "ev/komsu_kutusu.json").read_text()) if x["istek"].get("yetki") is False]  # noqa: E731
        await a.iste("dis_istemci_araclar", paket=PAKET, acik=False)
        assert len(bekleyen()) == 1
        await a.iste("dis_istemci_araclar", paket=PAKET, acik=True)
        assert not bekleyen()

        # --- izin kaldırılınca öteki makinedeki sohbetler de silinir (kapalıysa açılınca)
        await a.iste("dis_istemci_kaldir", paket=PAKET)
        b.ac()
        await b.baglan()
        await a.iste("komsu_tasiyici", hedefler={bb["kimlik"]: "?"})
        await a.iste("komsu_tasiyici", hedefler={})
        bas = time.monotonic()
        while b_kaydi():
            assert time.monotonic() - bas < 30, b_kaydi()
            await asyncio.sleep(0.2)
        print("tamam")
    except BaseException:
        for m in (a, b):
            print(m.ad, (m.g / "hata.txt").read_text()[-2500:])
        raise
    finally:
        for m in (a, b):
            await m.ayril()
            await asyncio.to_thread(m.kapat)
        shutil.rmtree(G, ignore_errors=True)


if __name__ == "__main__":
    asyncio.run(main())
