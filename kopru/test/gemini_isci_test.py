#!/usr/bin/env python3
"""Gemini API ajanı: tek başına oturum ve Yankı'da işçi. Sahte Google sunucusu; gerçek anahtar ve ağ yok,
OpenCode ya da başka bir CLI kurulu değil.

Kullanım: python kopru/test/gemini_isci_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import shutil
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-gemini-"))
for x in ("ev/kayit", "kok/a", "gecici"):
    (G / x).mkdir(parents=True)
tempfile.tempdir = str(G / "gecici")  # sistemin geçici klasörü projeden sayılır; deneme klasörü sayılmasın
for ad in ("GEMINI_API_KEY", "GOOGLE_GENERATIVE_AI_API_KEY"):
    os.environ.pop(ad, None)

ISTEKLER: list[dict] = []
YANITLAR: list = []  # sıradaki yanıtlar: parça listesi, (kod, gövde) ya da ("yavas", saniye)


class Google(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _ver(self, kod, govde: bytes, tur="application/json"):
        self.send_response(kod)
        self.send_header("Content-Type", tur)
        self.end_headers()
        self.wfile.write(govde)

    def do_GET(self):
        assert self.headers["x-goog-api-key"] == "deneme-anahtari"
        ad = lambda a, **k: {"name": f"models/{a}", "supportedGenerationMethods": ["generateContent"], **k}
        if "pageToken" not in self.path:
            m = {"models": [ad("gemini-3.8-flash", displayName="Gemini 3.8 Flash", inputTokenLimit=1000000, thinking=True),
                            ad("gemini-3.1-flash-tts-preview"), ad("gemini-embedding-2"), ad("gemini-4-live")],
                 "nextPageToken": "x"}
        else:
            m = {"models": [ad("gemini-flash-latest"), ad("gemini-4-neon", displayName="Gemini Neon"), ad("lyria-3"),
                            ad("gemini-3.8-flash-001"), ad("gemini-dusunmez", thinking=False),
                            {"name": "models/gemini-9-baska", "supportedGenerationMethods": ["embedContent"]}]}
        self._ver(200, json.dumps(m).encode())

    def do_POST(self):
        g = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        ISTEKLER.append({"yol": self.path, "anahtar": self.headers["x-goog-api-key"], **g})
        y = YANITLAR.pop(0) if YANITLAR else [{"text": "tamam"}]
        if isinstance(y, tuple) and y[0] != "yavas":
            return self._ver(y[0], json.dumps(y[1]).encode())
        if ":generateContent" in self.path:
            return self._ver(200, json.dumps(y if isinstance(y, dict) else {
                "candidates": [{"content": {"parts": y}, "finishReason": "STOP"}]}).encode())
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        if isinstance(y, tuple):
            time.sleep(y[1])
            y = [{"text": "geç"}]
        bitis = "STOP"
        for p in y:
            if isinstance(p, str):
                bitis = p
                continue
            self.wfile.write(b"data: " + json.dumps({"candidates": [{"content": {"role": "model", "parts": [p]}}]}).encode()
                             + b"\r\n\r\n")
        self.wfile.write(b"data: " + json.dumps({
            "candidates": [{"content": {"role": "model", "parts": [{"text": ""}]}, "finishReason": bitis}],
            "usageMetadata": {"promptTokenCount": 100, "cachedContentTokenCount": 40, "candidatesTokenCount": 10,
                              "thoughtsTokenCount": 5, "totalTokenCount": 115}}).encode() + b"\r\n\r\n")


sunucu = ThreadingHTTPServer(("127.0.0.1", 0), Google)
threading.Thread(target=sunucu.serve_forever, daemon=True).start()
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  PATH="/usr/bin:/bin", ATOLYE_GEMINI_API=f"http://127.0.0.1:{sunucu.server_port}")
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)

# küçük bir MCP sunucusu: okuyan ve değiştiren birer araç
(G / "mcp.py").write_text('''import json, sys
for s in sys.stdin:
    m = json.loads(s)
    if "id" not in m: continue
    y, p = m["method"], m.get("params") or {}
    r = {"serverInfo": {"name": "d", "version": "1"}, "capabilities": {}, "protocolVersion": "2025-06-18"}
    if y == "tools/list":
        r = {"tools": [{"name": "kayit_listele", "description": "liste", "annotations": {"readOnlyHint": True},
                        "inputSchema": {"$schema": "x", "type": "object", "properties": {}}},
                       {"name": "kayit_sil", "description": "siler", "inputSchema": {"type": "object"}}]}
    if y == "tools/call": r = {"content": [{"type": "text", "text": "MCP:" + p["name"]}]}
    print(json.dumps({"jsonrpc": "2.0", "id": m["id"], "result": r}), flush=True)
''')
(G / ".claude.json").write_text(json.dumps({"mcpServers": {"deneme": {"command": sys.executable,
                                                                      "args": [str(G / "mcp.py")]}}}))


def cagri(ad, _imza=None, **args):
    return {"functionCall": {"name": ad, "args": args, "id": f"c-{ad}"}, **({"thoughtSignature": _imza} if _imza else {})}


async def main():
    kp = k.Kopru("t")
    olaylar: list[dict] = []
    kp.yayinla = olaylar.append
    A = G / "kok/a"
    (A / "oku.txt").write_text("bir\niki\nüç\n")
    (A / "AGENTS.md").write_text("Proje kuralı: 42")

    async def iste(op, **m):
        return await kp.istek(None, {"op": op, **m})

    async def bekle(o, sart=None):
        for _ in range(400):
            if (sart() if sart else o.durum == "bos"):
                return
            await asyncio.sleep(0.05)
        raise AssertionError("iş bitmedi")

    async def yolla(o, metin, *yanitlar, karar=None, artan=False, **m):
        """Gönderir, bitmesini bekler; onay çıkarsa karar verilir. Turun olaylarını döner."""
        olaylar.clear()
        ISTEKLER.clear()
        YANITLAR[:] = yanitlar
        await iste("gonder", oturum=o.id, metin=metin, **m)
        if karar:
            await bekle(o, lambda: any(e.get("ev") == "onay" for e in olaylar))
            await iste("onay", oturum=o.id, rid=next(e["rid"] for e in olaylar if e.get("ev") == "onay"), karar=karar)
        await bekle(o)
        assert artan or not YANITLAR, YANITLAR
        YANITLAR.clear()
        return list(olaylar)

    def son(ev, liste=None):
        return [e for e in (liste or olaylar) if e.get("ev") == ev]

    def sonuclar(i=-1):
        return [p["functionResponse"] for p in ISTEKLER[i]["contents"][-1]["parts"]]

    # ajan listesi: kurulum istemez, anahtar yokken "giriş yok"
    g = next(a for a in await kp.ajanlar() if a["ad"] == "gemini")
    assert g["kurulu"] and not g["giris"], g
    adlar = [m["id"] for m in (await iste("modeller", ajan="gemini"))["modeller"]]
    assert adlar[0] == "gemini-flash-latest" and "gemini-4-neon" in adlar, "anahtarsız da model seçilebilir"

    o = kp.oturumlar[(await iste("oturum_ac", ajan="gemini", cwd=str(A)))["oturum"]["id"]]
    try:
        await iste("gonder", oturum=o.id, metin="merhaba")
        raise AssertionError("anahtarsız çalışmamalı")
    except RuntimeError as e:
        assert "anahtarı yok" in str(e) and o.durum == "bos", e
    await iste("kimlik_ayarla", anahtar="GEMINI_API_KEY", deger="deneme-anahtari")

    # modeller: yalnız iş yapabilenler, sayfalar birleşir, düşünme düzeyleri modele göre
    m = (await iste("modeller", ajan="gemini"))["modeller"]
    assert [x["ad"] for x in m] == ["Gemini Flash (en yeni)", "Gemini 4 Neon", "Gemini 3.8 Flash", "Gemini Dusunmez"], m
    assert m[1]["effortlar"] == ["low", "medium", "high", "xhigh"] and m[3]["effortlar"] == [], m
    assert [x["id"] for x in m if x["varsayilan"]] == ["gemini-flash-latest"]

    # aynı adımı aynı sonuçla yineleyen model: üçüncüde uyarılır, sürerse tur durur; farklı adım sayacı sıfırlar
    dongu = [[cagri("Read", file_path="oku.txt")] for _ in range(k.GEMINI_BOSUNA + 1)]
    e = await yolla(o, "döngü", *dongu)
    assert "yineleyip" in son("bitti", e)[-1]["hata"] and len(ISTEKLER) == k.GEMINI_BOSUNA + 1, son("bitti", e)
    cikti = [json.dumps(sonuclar(i), ensure_ascii=False) for i in range(1, len(ISTEKLER))]
    assert "exact call" not in cikti[1] and "exact call 3 times" in cikti[2], cikti[:3]
    e = await yolla(o, "iki dosya", *[[cagri("Read", file_path=("oku.txt", "AGENTS.md")[i % 2], offset=i // 2 + 1)]
                                      for i in range(k.GEMINI_BOSUNA + 3)], [{"text": "bitti"}])
    assert not son("bitti", e)[-1]["hata"], son("bitti", e)
    # tek yanıtta 25 aynı çağrı: sınırda durur, kalanlar çalıştırılmadan yanıtlanır (API her çağrıya yanıt ister)
    n = len(o.icerik)
    e = await yolla(o, "toplu", [cagri("Read", file_path="oku.txt", offset=1) for _ in range(25)], [{"text": "olmaz"}], artan=True)
    assert "yineleyip" in son("bitti", e)[-1]["hata"] and len(son("arac", e)) == k.GEMINI_BOSUNA + 1, len(son("arac", e))
    toplu = [p["functionResponse"]["response"] for i in o.icerik[n:] for p in i["parts"] if p.get("functionResponse")]
    assert len(toplu) == 25 and sum("Not run" in str(x.get("error")) for x in toplu) == 24 - k.GEMINI_BOSUNA, toplu[-2:]
    # yalnız süresi değişen okuma sonucu yeni bilgi değildir
    asil, sayac, yanitla = o._cagir, [0], None

    async def sahte(c):
        sayac[0] += 1
        return o._yanit(c, yanitla(sayac[0]), [], False)
    o._cagir = sahte
    grep = cagri("Bash", command="curl -s localhost/durum")
    for yanitla, adim in ((lambda i: f'{{"durum": "bekliyor", "duration_ms": {i * 7}}}', k.GEMINI_BOSUNA + 1),
                          (lambda i: f"3 satır\nreal\t0m0.{i:03}s", k.GEMINI_BOSUNA + 1),
                          (lambda i: f'{{"satir": {i}, "duration_ms": 5}}', 40)):  # gerçek değişim: sürer
        sayac[0] = 0
        e = await yolla(o, "durum", *[[grep] for _ in range(40)], [{"text": "bitti"}], artan=True)
        assert sayac[0] == adim, (sayac, adim)
    # dosyanın içindeki sayı ölçüm değildir; değiştiren komutun çıktısı olduğu gibi karşılaştırılır
    yanitla = lambda i: f"duration: {i}s"
    for c in (cagri("Read", file_path="oku.txt"), cagri("Bash", command="python3 olc.py")):
        sayac[0] = 0
        await yolla(o, "değişen", *[[c] for _ in range(20)], [{"text": "bitti"}], artan=True)
        assert sayac[0] == 20, sayac
    # turun kendi üst sınırları: adım ve yeni jeton
    ust = k.GEMINI_TUR_ARACI, k.GEMINI_TUR_JETONU
    yanitla = lambda i: f"yeni {i}"
    for k.GEMINI_TUR_ARACI, k.GEMINI_TUR_JETONU, soz in ((5, 10 ** 9, "5 adım"), (10 ** 9, 1, "jeton")):
        sayac[0] = 0
        e = await yolla(o, "uzun", *[[cagri("Read", file_path="oku.txt")] for _ in range(20)], [{"text": "bitti"}], artan=True)
        assert soz in son("bitti", e)[-1]["hata"] and sayac[0] <= 5, (sayac, son("bitti", e))
    k.GEMINI_TUR_ARACI, k.GEMINI_TUR_JETONU = ust
    o._cagir = asil
    # diskten açılan uzun konuşmanın boyu ilk istekten önce bilinir
    await o._kaydet()
    o._yuklendi, o.icerik, o._girdi_jetonu = False, [], 0
    o._yukle()
    assert o.icerik and o._girdi_jetonu > 100, o._girdi_jetonu
    o.icerik, o._girdi_jetonu = [], 0

    # döngü: okur, düzenler, imza ve kimlik geri gider, düşünce ve metin akar
    e = await yolla(o, "ikiyi değiştir",
                    [{"text": "bakıyorum", "thought": True}, cagri("Read", "IMZA1", file_path="oku.txt"),
                     cagri("Grep", pattern="ik.")],
                    [cagri("Edit", "IMZA2", file_path="oku.txt", old_string="iki", new_string="2")],
                    [{"text": "Değiş"}, {"text": "tirdim."}, {"text": "", "thoughtSignature": "SON"}])
    assert (A / "oku.txt").read_text() == "bir\n2\nüç\n"
    assert not son("onay", e) and son("metin", e)[-1]["metin"] == "Değiştirdim." and son("dusunce", e)
    assert [x["ad"] for x in son("arac", e)] == ["Read", "Grep", "Edit"] and not any(x["hata"] for x in son("arac_sonuc", e))
    assert son("dosya", e)[0]["goreli"] == "oku.txt"
    b = son("bitti", e)[-1]
    assert b["hata"] is None and b["jeton"] == 345 and b["jetonlar"]["onbellek_okuma"] == 120, b
    i1, i2 = ISTEKLER[0], ISTEKLER[1]
    assert "models/gemini-flash-latest:streamGenerateContent" in i1["yol"] and i1["anahtar"] == "deneme-anahtari"
    assert "Proje kuralı: 42" in i1["systemInstruction"]["parts"][0]["text"]
    assert i2["contents"][1]["parts"][0] == cagri("Read", "IMZA1", file_path="oku.txt"), i2["contents"][1]
    assert i2["contents"][2]["parts"][0]["functionResponse"]["id"] == "c-Read"
    assert "2\tiki" in i2["contents"][2]["parts"][0]["functionResponse"]["response"]["output"]
    assert "iki" in i2["contents"][2]["parts"][1]["functionResponse"]["response"]["output"]
    assert o.icerik[-1]["parts"] == [{"text": "Değiştirdim."}, {"text": "", "thoughtSignature": "SON"}], o.icerik[-1]

    # onay: okuyan komut sorulmaz, değiştiren sorulur; reddedilirse çalışmaz
    e = await yolla(o, "x", [cagri("Bash", command="cat oku.txt")], [{"text": "ok"}])
    assert not son("onay", e) and "bir" in son("arac_sonuc", e)[0]["cikti"]
    e = await yolla(o, "x", [cagri("Bash", command="touch yeni.txt")], [{"text": "peki"}], karar="red")
    assert not (A / "yeni.txt").exists() and "error" in sonuclar()[0]["response"]
    e = await yolla(o, "x", [cagri("Bash", command="touch yeni.txt; exit 3")], [{"text": "ok"}], karar="izin")
    assert (A / "yeni.txt").exists() and "Exit code 3" in sonuclar()[0]["response"]["output"]
    e = await yolla(o, "x", [cagri("Write", file_path=str(G / "disari.txt"), content="a")], [{"text": "ok"}], karar="red")
    assert not (G / "disari.txt").exists(), "proje dışına yazma sorulur"

    # serbest kip; arkada bırakılan süreç komutu bekletmez; hatalı araç turu düşürmez
    o.mod = "serbest"
    bas = time.monotonic()
    e = await yolla(o, "x", [cagri("Bash", command="sleep 30 & echo hemen"), cagri("Edit", file_path="yok", old_string="a",
                                                                                   new_string="b"), cagri("Uydurma"),
                             cagri("Write", content="x")], [{"text": "ok"}])
    assert time.monotonic() - bas < 8 and "hemen" in sonuclar()[0]["response"]["output"]
    assert all("error" in s["response"] for s in sonuclar()[1:]) and len(sonuclar()) == 4 and son("bitti", e)[-1]["hata"] is None
    e = await yolla(o, "x", [cagri("Glob", pattern="**/*.txt"), cagri("Bash", command="sleep 9", timeout=1)], [{"text": "ok"}])
    assert "oku.txt" in sonuclar()[0]["response"]["output"] and "still running" in sonuclar()[1]["response"]["output"]

    # MCP: kullanıcının sunucusu da kullanılır; okuyan araç sorulmaz, silen sorulur
    o.mod = "otomatik"
    await bekle(o, lambda: o._mcpler["deneme"].hazir)
    e = await yolla(o, "x", [cagri("mcp__deneme__kayit_listele")], [cagri("mcp__deneme__kayit_sil")], [{"text": "ok"}],
                    karar="izin")
    assert len(son("onay", e)) == 1 and "MCP:kayit_sil" in sonuclar()[0]["response"]["output"]
    t = {f["name"]: f for f in ISTEKLER[0]["tools"][0]["functionDeclarations"]}
    assert "$schema" not in t["mcp__deneme__kayit_listele"]["parametersJsonSchema"]
    # Google şemayı kabul etmezse o araç dolaylı verilir, iş sürer
    no = list(t).index("mcp__deneme__kayit_sil")
    e = await yolla(o, "x", (400, {"error": {"code": 400, "message": f"tools[0].function_declarations[{no}].parameters bad"}}),
                    [cagri("mcp_search", query="sil")], [cagri("mcp_call", server="deneme", tool="kayit_listele")],
                    [{"text": "ok"}])
    assert "MCP:kayit_listele" in sonuclar()[0]["response"]["output"] and son("bitti", e)[-1]["hata"] is None
    assert "mcp__deneme__kayit_sil" not in [f["name"] for f in ISTEKLER[1]["tools"][0]["functionDeclarations"]]

    # plan kipi hiçbir dosyayı değiştirmez
    o.mod = "plan"
    await yolla(o, "x", [cagri("Write", file_path="plan.txt", content="a")], [{"text": "plan"}])
    assert not (A / "plan.txt").exists() and "error" in sonuclar()[0]["response"]
    o.mod = "otomatik"

    # geçici hatada beklenip yeniden denenir; günlük sınırda ve geçersiz anahtarda açık hata
    bekle429 = {"error": {"code": 429, "message": "slow", "details": [{"retryDelay": "0.1s"}]}}
    e = await yolla(o, "x", (429, bekle429), (503, {"error": {"code": 503, "message": "x", "details": [
        {"retryDelay": "0.1s"}]}}), [{"text": "oldu"}])
    assert son("metin", e)[-1]["metin"] == "oldu" and son("bitti", e)[-1]["hata"] is None
    n = len(o.icerik)
    e = await yolla(o, "x", (429, {"error": {"code": 429, "message": "quota", "details": [
        {"violations": [{"quotaId": "GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]}]}}))
    assert "Başka bir Gemini modeli seç" in son("bitti", e)[-1]["hata"] and len(o.icerik) == n
    e = await yolla(o, "x", (400, {"error": {"code": 400, "message": "API key not valid."}}))
    assert "anahtarı kabul edilmedi" in son("bitti", e)[-1]["hata"]

    # düşünme düzeyi gider; model kabul etmezse onsuz sürer. Bozuk araç çağrısı ve boş yanıt yeniden denenir
    o.model, o.effort = "gemini-4-neon", "xhigh"
    await yolla(o, "x", (400, {"error": {"code": 400, "message": "Thinking level is not supported"}}),
                ["MALFORMED_FUNCTION_CALL"], [], [{"text": "ok"}])
    assert ISTEKLER[0]["generationConfig"]["thinkingConfig"]["thinkingLevel"] == "XHIGH" and "gemini-4-neon" in ISTEKLER[0]["yol"]
    assert "generationConfig" not in ISTEKLER[1]
    e = await yolla(o, "x", ["SAFETY"])
    assert "SAFETY" in son("bitti", e)[-1]["hata"]

    # resim: ek olarak ve Read ile
    (A / "r.png").write_bytes(b"\x89PNG....")
    await yolla(o, "bak", [cagri("Read", file_path="r.png")], [{"text": "ok"}], ekler=[str(A / "r.png")])
    assert ISTEKLER[0]["contents"][-1]["parts"][1]["inlineData"]["mimeType"] == "image/png"
    assert sonuclar()[0]["parts"][0]["inlineData"]["data"]

    # durdurma: yanıt beklerken ve araç çalışırken; geçmiş geçerli kalır, sohbet sürer
    for y in (("yavas", 5), [cagri("Bash", command="sleep 20"), cagri("Read", file_path="oku.txt")]):
        olaylar.clear()
        YANITLAR[:] = [y]
        o.mod = "serbest"
        bas = time.monotonic()
        await iste("gonder", oturum=o.id, metin="uzun iş")
        await asyncio.sleep(.7)
        await iste("durdur", oturum=o.id)
        await bekle(o)
        assert time.monotonic() - bas < 4 and son("bitti")[-1]["hata"] is None
    assert len(o.icerik[-1]["parts"]) == 2 and all("functionResponse" in p for p in o.icerik[-1]["parts"]), o.icerik[-1]
    e = await yolla(o, "devam", [{"text": "sürüyor"}])
    assert son("metin", e)[-1]["metin"] == "sürüyor"

    # bağlı uygulamanın sohbeti: tanıtılmayan aracı çağırsa da çalışmaz; kısa soruda hiç araç yok
    o.istemci = "com.ornek"
    for ad, arg in (("Bash", {"command": "touch kisit.txt"}), ("Read", {"file_path": "oku.txt"})):
        y = await o._cagir({"name": ad, "args": arg, "id": "k"})
        assert "no tool named" in json.dumps(y), y
    assert not (A / "kisit.txt").exists() and {a["name"] for a in o._temel_araclar()} == {"WebSearch", "WebFetch"}
    o._aracsiz = True
    assert o._temel_araclar() == [] and "no tool" in json.dumps(await o._cagir({"name": "WebFetch", "args": {"url": "x"}, "id": "k"}))
    o.istemci, o._aracsiz = None, False

    # köprü yeniden açılınca konuşma sürer; uzun konuşma özetlenir
    o2 = k.GeminiOturum(kp, o.veri())
    kp.oturumlar[o.id] = o2
    await o.kapat()
    await yolla(o2, "hatırla", [{"text": "evet"}])
    assert ISTEKLER[0]["contents"][0]["parts"][0]["text"].endswith("ikiyi değiştir"), ISTEKLER[0]["contents"][0]
    o2._girdi_jetonu = 10**9
    await yolla(o2, "yeni istek", [{"text": "ÖZET"}], [{"text": "ok"}])
    assert "ÖZET" in ISTEKLER[1]["contents"][0]["parts"][0]["text"] and len(ISTEKLER[1]["contents"]) == 3
    yol = o2._gecmis_yolu()
    assert yol.stat().st_mode & 0o777 == 0o600
    await iste("oturum_sil", oturum=o2.id)
    assert not yol.exists()

    # Yankı: Codex kurulu değilken yazılı ve sesli iş doğrudan Gemini'ye gider; onay ana sohbetten verilir
    y = kp.oturumlar[(await iste("oturum_ac", ajan="codex", yanki=True, cwd=str(A), isci="gemini", yazili="gemini",
                                 claude_model="google/gemini-4-neon"))["oturum"]["id"]]
    e = await yolla(y, "merhaba", [{"text": "yaptım"}])
    assert y.surec is None and son("metin", e)[-1] == {**son("metin", e)[-1], "metin": "yaptım", "kaynak": "gemini"}
    assert "models/gemini-4-neon:" in ISTEKLER[0]["yol"], "0.63.0'ın google/ önekli seçimi de çalışır"
    await iste("yanki_ayar", oturum=y.id, yazili="codex")
    e = await yolla(y, "dosya aç", [cagri("Bash", command="touch sesli.txt")], [{"text": "açtım"}], karar="izin", sesle=True)
    assert y.surec is None and (A / "sesli.txt").exists() and son("bitti", e)[-1]["hata"] is None
    assert "Gemini" in k.gemini_tanitimi(y, "tr", False)
    assert k.CodexOturum(kp, {**y.veri(), "id": "x"}).isci_sidleri["gemini"].startswith("gm")
    await y.kapat()
    k.DIL = "en"
    assert "limit" in str(k._gemini_hatasi(429, "{}")) and "not accepted" in str(k._gemini_hatasi(403, "{}"))
    shutil.rmtree(G)
    print("✓ Gemini ajanı testi geçti")


asyncio.run(main())
