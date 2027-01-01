#!/usr/bin/env python3
"""Köprüler arası ajan mesajları: iki gerçek köprü süreci, gerçek MCP aktarıcısı, sahte "claude". Uygulama
bağlı değilken doğrudan yol, cevabın yolda kaybolması, kapalı makine, uygulamanın taşıması, izin ve sınırlar.

Kullanım: python kopru/test/komsu_test.py
"""
from __future__ import annotations

import asyncio
import contextlib
import importlib.util
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
from pathlib import Path

from websockets.asyncio.client import connect

G = Path(tempfile.mkdtemp(prefix="atolye-komsu-"))
YOL = Path(__file__).resolve().parent.parent / "atolye_kopru.py"
for x in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "GEMINI_API_KEY"):
    os.environ.pop(x, None)
(G / "bin").mkdir()

# "ARAC ad json" oturumlar aracını çağırır, "ARA x" arar, "OKU id" okur, "YAZ id metin" yazar; başka sohbetten geleni sayıp cevaplar.
SAHTE = r'''#!%s
import json, os, subprocess, sys, time
if "--help" in sys.argv or "--version" in sys.argv:
    print("2.1.358 (Claude Code)"); sys.exit()
A = sys.argv
def yaz(o): print(json.dumps(o), flush=True)
def arac(ad, **p):
    t = json.loads(A[A.index("--mcp-config") + 1])["mcpServers"]["oturumlar"]
    s = subprocess.Popen([t["command"], *t["args"]], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    for i, (y, q) in enumerate([("initialize", {}), ("tools/call", {"name": ad, "arguments": p})]):
        s.stdin.write(json.dumps({"jsonrpc": "2.0", "id": i, "method": y, "params": q}) + "\n"); s.stdin.flush()
        r = json.loads(s.stdout.readline())
    s.stdin.close(); s.wait(10)
    return r["result"]["content"][0]["text"]
for satir in sys.stdin:
    m = json.loads(satir)
    if m["type"] == "control_request":
        yaz({"type": "control_response", "response": {"subtype": "success", "request_id": m["request_id"], "response": {}}}); continue
    if m["type"] != "user": continue
    yaz({"type": "system", "subtype": "init", "session_id": "s", "model": "x", "tools": []})
    c = m["message"]["content"]
    son = c.split("\n")[-1]
    if "(Bu g\u00f6revi" in c and "durdurulana kadar" in c:
        while '"interrupt"' not in sys.stdin.readline(): pass
    elif "(Bu g\u00f6revi" in c and "yavas" in c: time.sleep(4)
    if "[Sohbet cevab" in c or "[Yan oturum raporu]" in c: metin = "OGRENDIM " + c
    elif "(Bu g\u00f6revi" in c: metin = "YAPILDI<" + c.split("\n\n(Bu g")[0].split("\n\n")[-1].split("\n")[0] + "> " + os.getcwd() + " " + (A[A.index("--model") + 1] if "--model" in A else "-")
    elif son.startswith("ARAC "):
        _, ad, p = son.split(" ", 2)
        metin = "SONUC" + p[-9:-1] + " " + arac(ad, **json.loads(p))
    elif "kullan\u0131c\u0131 yazmad\u0131" in c: metin = "CEVAP<" + son + ">"
    elif son.startswith("ARA "): metin = "ARANDI " + arac("sohbet_ara", sorgu=son[4:])
    elif son.startswith("OKU "): metin = "OKUNDU " + arac("sohbet_oku", oturum=son[4:])
    elif son.startswith("YAZ "):
        _, kim, ne = son.split(" ", 2)
        metin = "YAZILDI " + arac("sohbete_yaz", oturum=kim, metin=ne)
    else: metin = "GELEN " + son
    yaz({"type": "assistant", "message": {"id": "m", "content": [{"type": "text", "text": metin}]}})
    yaz({"type": "result", "subtype": "success", "is_error": False, "result": metin, "usage": {}})
''' % sys.executable


def port_bul() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Makine:
    """Bir makine: ayrı HOME ve ATOLYE_EV ile gerçek köprü süreci; test onun uygulamasıdır."""

    def __init__(self, ad: str):
        self.ad, self.g, self.port = ad, G / ad, port_bul()
        (self.g / "ev").mkdir(parents=True)
        (self.g / "kok/proje").mkdir(parents=True)
        (self.g / "ev/token").write_text(f"deneme-anahtari-{ad}-uzun")
        self.olay: list[dict] = []
        self.p = self.w = self.gorev = None

    def ac(self):
        ortam = {**os.environ, "HOME": str(self.g), "ATOLYE_EV": str(self.g / "ev"), "ATOLYE_KOK": str(self.g / "kok"),
                 "ATOLYE_KIMLIK_YOK": "1", "PATH": f"{G / 'bin'}:{os.environ['PATH']}"}
        self.p = subprocess.Popen([sys.executable, str(YOL), "--port", str(self.port)], env=ortam,
                                  stdout=subprocess.DEVNULL, stderr=open(self.g / "hata.txt", "a"))

    async def baglan(self, tasi=None):
        for _ in range(80):
            try:
                self.w = await connect(f"ws://127.0.0.1:{self.port}", max_size=None)
                break
            except OSError:
                await asyncio.sleep(0.2)
        self.bekleyen, self.no = {}, 0

        async def oku():
            with contextlib.suppress(Exception):
                async for m in self.w:
                    j = json.loads(m)
                    if j.get("no") in self.bekleyen and "ev" not in j:
                        self.bekleyen.pop(j["no"]).set_result(j)
                    else:
                        self.olay.append(j)
                        if j.get("ev") == "komsu_tasi" and tasi:
                            asyncio.create_task(tasi(j))
        self.gorev = asyncio.create_task(oku())
        await self.iste("hello", token=(self.g / "ev/token").read_text().strip())

    async def ayril(self):
        await self.w.close()
        self.gorev.cancel()

    def kapat(self):
        self.p.terminate()
        self.p.wait(10)

    async def ham(self, op, **p):
        self.no += 1
        self.bekleyen[self.no] = f = asyncio.get_running_loop().create_future()
        await self.w.send(json.dumps({"no": self.no, "op": op, **p}))
        return await asyncio.wait_for(f, 60)

    async def iste(self, op, **p):
        r = await self.ham(op, **p)
        assert "hata" not in r, r
        return r["sonuc"]

    async def sohbet(self, metin):
        o = (await self.iste("oturum_ac", ajan="claude", cwd=str(self.g / "kok/proje")))["oturum"]["id"]
        await self.iste("gonder", oturum=o, metin=metin)
        return o

    def metinler(self, oid) -> list[str]:
        """Ajanın sohbetteki sözleri, kayıttan (uygulama bağlı olmasa da)."""
        f = self.g / "ev/kayit" / f"{oid}.jsonl"
        # Son satır o an yazılıyor olabilir: satır sonu gelmeden okunmaz.
        l = [json.loads(x) for x in f.read_text().rpartition("\n")[0].splitlines()] if f.exists() else []
        return [e["metin"] for e in l if e.get("ev") == "metin"]

    async def bekle(self, oid, parca, sure=25):
        for _ in range(sure * 10):
            if y := [m for m in self.metinler(oid) if parca in m]:
                return y[-1]
            await asyncio.sleep(0.1)
        raise AssertionError((self.ad, parca, [m[-300:] for m in self.metinler(oid)],
                              (self.g / "hata.txt").read_text()[-1500:]))


class Hat:
    """A ile B arasındaki hat: "kes" iken isteğin B'ye ulaşmasına izin verir, cevabını yutup bağlantıyı koparır."""

    def __init__(self, hedef: int):
        self.hedef, self.port, self.kes, self.kesilen, self.kapali = hedef, port_bul(), 0, 0, False

    async def ac(self):
        self.s = await asyncio.start_server(self._bagla, "127.0.0.1", self.port)

    async def _bagla(self, r, w):
        if self.kapali:
            return w.close()
        try:
            r2, w2 = await asyncio.open_connection("127.0.0.1", self.hedef)
        except OSError:
            return w.close()

        async def akit(a, b, geri):
            n = 0
            with contextlib.suppress(OSError):
                while v := await a.read(65536):
                    n += 1
                    if geri and self.kes and n > 3:  # el sıkışması, selam ve hello geçer, isteğin cevabı geçmez
                        self.kes -= 1
                        self.kesilen += 1
                        break
                    b.write(v)
                    await b.drain()
            for x in (w, w2):
                x.close()
        await asyncio.gather(akit(r, w2, False), akit(r2, w, True))


async def uctan_uca():
    (G / "bin/claude").write_text(SAHTE)
    (G / "bin/claude").chmod(0o755)
    a, b = Makine("ofis"), Makine("evpc")
    hat, geri = Hat(b.port), Hat(a.port)
    try:
        for m in (a, b):
            m.ac()
        await asyncio.gather(a.baglan(), b.baglan())
        ba, bb = await a.iste("komsu_bilgi"), await b.iste("komsu_bilgi")
        assert ba["kimlik"] != bb["kimlik"] and ba["acik"] and "komsu" in (await a.iste("durum"))["yetenekler"]
        await hat.ac()
        await geri.ac()

        # --- tanışma: her köprü ötekinin kendisi için verdiği anahtarı saklar
        async def tanit(x, bx, y, by, ts, port):
            t = (await y.iste("komsu_anahtar", kimlik=bx["kimlik"], ad=x.ad))["token"]
            await x.iste("komsu_ekle", kimlik=by["kimlik"], ad=y.ad, token=t, ts=ts, port=port, adresler=[])
            return t
        tb = await tanit(a, ba, b, bb, "127.0.0.1", hat.port)
        await tanit(b, bb, a, ba, "127.0.0.1", geri.port)
        assert tb == (await b.iste("komsu_anahtar", kimlik=ba["kimlik"], ad="ofis"))["token"], "aynı köprüye aynı anahtar"
        l = (await b.iste("cihaz_listesi"))["cihazlar"]
        assert [(x["ad"], x["tur"]) for x in l] == [("ofis", "kopru")] and not any(
            "Yeni cihaz" in str(e.get("metin")) for e in b.olay), "tanışma kullanıcıyı uyarmaz"
        assert (a.g / "ev/komsular.json").stat().st_mode & 0o77 == 0
        # o anahtar köprüyü yönetemez
        async with connect(f"ws://127.0.0.1:{b.port}") as w:
            await w.send(json.dumps({"no": 1, "op": "hello", "token": tb}))
            assert "sonuc" in json.loads(await w.recv())
            for op in ("durum", "oturumlar", "cihaz_listesi", "terminal_ac"):
                await w.send(json.dumps({"no": 2, "op": op}))
                assert json.loads(await w.recv()).get("hata"), op

        evde = await b.sohbet("folyo imzasi 1.5 olcekle cozuldu")
        await b.bekle(evde, "GELEN")

        # --- ara, oku; sonra uygulama kapalıyken yaz ve cevabı al
        s = await a.sohbet("ARA folyo imzasi")
        r = json.loads((await a.bekle(s, "ARANDI")).split(" ", 1)[1])
        x = next(x for x in r["sohbetler"] if x.get("makine"))
        assert x["makine"] == "evpc" and x["id"] == f"{evde}@{bb['kimlik'][:8]}" and x["alintilar"], r
        await a.iste("gonder", oturum=s, metin=f"OKU {x['id']}")
        assert "evpc" in (y := await a.bekle(s, "OKUNDU")) and "1.5 olcekle" in y, y
        await b.ayril()
        await a.iste("gonder", oturum=s, metin=f"YAZ {x['id']} olcek kac?")
        await a.ayril()
        assert "evpc: " in (y := await a.bekle(s, "YAZILDI")) and "Cevab" in y, y
        await b.bekle(evde, "CEVAP<olcek kac?>")
        y = await a.bekle(s, "OGRENDIM")
        assert "CEVAP<olcek kac?>" in y and f"{evde}@{bb['kimlik'][:8]}" in y, y

        # --- cevap yolda kayboldu: mesaj yine bir kez işlenir (hem giden mesaj hem dönen cevap)
        await a.baglan()
        hat.kes = geri.kes = 1
        await a.iste("gonder", oturum=s, metin=f"YAZ {x['id']} bir kez")
        assert "sırada" in await a.bekle(s, "ula\u015f\u0131lam\u0131yor"), a.metinler(s)
        await b.baglan()
        for _ in range(60):  # hat düzeldi: iki yönde de yeniden denenir
            await asyncio.sleep(0.5)
            for m, h in ((a, bb), (b, ba)):
                await m.iste("komsu_tasiyici", hedefler={h["kimlik"]: "?"})  # döngüyü uyandırır; kendisi taşımaz
                await m.iste("komsu_tasiyici", hedefler={})
            if (hat.kesilen, geri.kesilen) == (1, 1) and not (await a.iste("komsu_bilgi"))["bekleyen"] and not (
                    await b.iste("komsu_bilgi"))["bekleyen"]:
                break
        await a.bekle(s, "CEVAP<bir kez>")
        await asyncio.sleep(1.5)
        assert (hat.kesilen, geri.kesilen) == (1, 1), (hat.kesilen, geri.kesilen)
        assert sum("CEVAP<bir kez>" in m for m in b.metinler(evde)) == 1, b.metinler(evde)
        assert sum("CEVAP<bir kez>" in m for m in a.metinler(s)) == 1, a.metinler(s)

        # --- makine kapalı: mesaj sırada kalır, köprü yeniden başlasa da; açılınca gider
        await b.ayril()
        await asyncio.to_thread(b.kapat)
        await a.iste("gonder", oturum=s, metin=f"YAZ {x['id']} kapaliyken")
        for _ in range(100):
            if (await a.iste("komsu_bilgi"))["bekleyen"] and sum("YAZILDI" in m for m in a.metinler(s)) == 3:
                break
            await asyncio.sleep(0.1)
        await a.ayril()
        await asyncio.to_thread(a.kapat)
        b.ac()
        await b.baglan()
        a.ac()
        await b.bekle(evde, "CEVAP<kapaliyken>")
        await a.bekle(s, "CEVAP<kapaliyken>")
        await a.baglan()

        # --- doğrudan yol yok: iki makineye de bağlı olan uygulama taşır
        await a.iste("komsu_ekle", kimlik=bb["kimlik"], ad="evpc", token=None, ts=None, port=1, adresler=[])
        await b.iste("komsu_ekle", kimlik=ba["kimlik"], ad="ofis", token=None, ts=None, port=1, adresler=[])

        def tasiyici(kim, bilgi, hedef):
            async def tasi(j):
                assert j["hedef"] == hedef[1]["kimlik"]
                y = await hedef[0].ham("komsu_istek", kimden=bilgi["kimlik"], ad=kim.ad, istek=j["istek"])
                await kim.iste("komsu_sonuc", rid=j["rid"], **{k: y[k] for k in ("sonuc", "hata") if k in y})
            return tasi
        await a.ayril()
        await b.ayril()
        await a.baglan(tasiyici(a, ba, (b, bb)))
        await b.baglan(tasiyici(b, bb, (a, ba)))
        await a.iste("komsu_tasiyici", hedefler={bb["kimlik"]: "evpc"})
        await b.iste("komsu_tasiyici", hedefler={ba["kimlik"]: "ofis"})
        await a.iste("gonder", oturum=s, metin=f"YAZ {x['id']} telefonla")
        await a.bekle(s, "CEVAP<telefonla>")
        assert any(e.get("ev") == "komsu_tasi" for e in a.olay) and any(e.get("ev") == "komsu_tasi" for e in b.olay)
        # olmayan sohbet: yazan hemen öğrenir, sırada kalmaz
        await a.iste("gonder", oturum=s, metin=f"YAZ yok@{bb['kimlik'][:8]} bos")
        await a.bekle(s, "böyle bir sohbet yok")
        assert (await a.iste("komsu_bilgi"))["bekleyen"] == 0

        # --- gidiş geliş sınırı karşı makinede de geçerli
        istek = {"is": "yaz", "no": "z1", "oturum": evde, "metin": "x", "cevap": True, "zincir": 7, "yazan": {"id": s}}
        assert "kullanıcıya özetle" in (await b.ham("komsu_istek", kimden=ba["kimlik"], ad="ofis", istek=istek))["hata"]

        # --- kapatılan makine: ne arar ne aranır
        await b.iste("komsu_ayar", acik=False)
        ara = {"is": "ara", "sorgu": ""}
        assert (await b.ham("komsu_istek", kimden=ba["kimlik"], ad="ofis", istek=ara))["hata"]
        assert (await b.ham("komsu_anahtar", kimlik=ba["kimlik"], ad="ofis"))["hata"]
        await b.iste("komsu_ayar", acik=True)
        assert "sohbetler" in await b.iste("komsu_istek", kimden=ba["kimlik"], ad="ofis", istek=ara)
        # --- Bağlı cihazlar'dan kaldırılan köprü uygulama üzerinden de yazamaz, kendiliğinden geri gelemez
        await b.ham("cihaz_kaldir", kimlik=ba["kimlik"])
        await asyncio.sleep(1.5)
        await b.baglan()
        assert (await b.ham("komsu_istek", kimden=ba["kimlik"], ad="ofis", istek=ara))["hata"]
        assert (await b.ham("komsu_anahtar", kimlik=ba["kimlik"], ad="ofis"))["hata"]
        await b.iste("cihaz_engel_kaldir", kimlik=ba["kimlik"])
        assert (await b.iste("komsu_anahtar", kimlik=ba["kimlik"], ad="ofis"))["token"] != tb
    finally:
        for m in (a, b):
            if m.p and m.p.poll() is None:
                await asyncio.to_thread(m.kapat)  # döngü dönsün: köprü açık bağlantıların kapanışını bekler


async def ssh_yolu():
    """Kayıtlı SSH: yalnız adresi uyan sunucu denenir; tünelin ucundaki başka makineye anahtar verilmez."""
    os.environ.update(ATOLYE_EV=str(G / "ic"), ATOLYE_KOK=str(G / "ickok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
    spec = importlib.util.spec_from_file_location("atolye_kopru", YOL)
    k = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(k)
    kp = k.Kopru("t")
    kp.sunucular = lambda: {"evpc": {"ad": "evpc", "host": "192.168.1.5"}, "vps": {"ad": "vps", "host": "vps.example"}}
    k.KOPRU_ANAHTAR = G / "anahtar"
    k.KOPRU_ANAHTAR.write_text("x")
    acilan, kapanan, giden, kim = [], [], [], ["c" * 32]

    class Sahte:
        def __init__(self, s, port):
            self.s, self.yerel_port = s, 1

        async def ac(self):
            acilan.append(self.s["ad"])

        async def kapat(self):
            kapanan.append(self.s["ad"])
    k.Tunel = Sahte

    async def _kim(port):
        return kim[0]

    async def _baglan(kimlik, token, host, port, istek, sure):
        giden.append((token, host))
        return {"metin": "tamam"}
    kp.komsu._kim, kp.komsu._baglan = _kim, _baglan
    b = "b" * 32
    kp.komsu.ekle({"kimlik": b, "ad": "ev", "token": "T", "port": 8765, "adresler": ["EvPc", "100.64.0.2"]})
    try:
        await kp.komsu.iste(b, {"is": "ara"}, 5)
        raise AssertionError
    except k.KomsuYok as e:
        assert "ev makinesine" in str(e)
    assert acilan == kapanan == ["evpc"] and not giden
    kim[0] = b
    assert (await kp.komsu.iste(b, {"is": "ara"}, 5))["metin"] == "tamam" and giden == [("T", "127.0.0.1")]
    assert acilan == kapanan == ["evpc", "evpc"]
    # iki makinenin kısa kimliği aynıysa yanlış makineye gitmez
    kp.komsu.ekle({"kimlik": "b" * 31 + "a", "ad": "x"})
    try:
        kp.komsu.coz("s@" + "b" * 8)
        raise AssertionError
    except ValueError:
        pass


if __name__ == "__main__":
    try:
        asyncio.run(ssh_yolu())
        asyncio.run(uctan_uca())
        print("✓ köprüler arası mesaj testi geçti")
    finally:
        shutil.rmtree(G, ignore_errors=True)
