#!/usr/bin/env python3
"""Ajanın konuşması açılamazsa bağlam kaybolmaz, geçmeyen ayar söylenir, yanıt vermeyen Codex beklenmez; Gemini'nin
uzayan konuşması. Sahte ajan süreçleri; gerçek ajan ve ağ yok.
Kullanım: python kopru/test/baglam_test.py"""
from __future__ import annotations

import asyncio
import json
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-baglam-"))
for x in ("ev/kayit", "kok/p", "bin"):
    (G / x).mkdir(parents=True)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  PATH=f"{G / 'bin'}:/usr/bin:/bin")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402

# Üç ajan da satır satır JSON-RPC konuşur. Davranış plan.json'dan: yöntem → sıradaki yanıtlar (hata nesnesi, "sus",
# "cik" ya da sonuç); sırası biten yöntem olağan yanıtı verir. Gelen istekler gelen.jsonl'a yazılır.
(G / "bin/ajan").write_text(f"""#!{sys.executable}
import json, sys
G = {str(G)!r}
OLAGAN = {{"thread/resume": lambda p: {{"thread": {{"id": p["threadId"]}}}}, "thread/start": lambda p: {{"thread": {{"id": "yeni"}}}},
          "turn/start": lambda p: {{"turn": {{"id": "t1"}}}}, "session/new": lambda p: {{"sessionId": "yeni", "configOptions": AYAR}},
          "session/load": lambda p: {{"configOptions": AYAR}}, "session/list": lambda p: {{"sessions": [{{"sessionId": "baska"}}]}},
          "session/set_config_option": lambda p: {{"configOptions": AYAR}}, "session/prompt": lambda p: {{"stopReason": "end_turn"}}}}
AYAR = [{{"id": "mode", "currentValue": "build"}}, {{"id": "model", "currentValue": "m1"}}]
for s in sys.stdin:
    m = json.loads(s)
    open(G + "/gelen.jsonl", "a").write(json.dumps(m) + "\\n")
    if "id" not in m or "method" not in m: continue
    y, plan = m["method"], json.load(open(G + "/plan.json"))
    sira = plan.get(y) or []
    x = sira.pop(0) if sira else None
    json.dump(plan, open(G + "/plan.json", "w"))
    if x == "sus": continue
    if x == "cik": sys.exit(1)
    r = {{"error": x["hata"]}} if isinstance(x, dict) and "hata" in x else {{
        "result": x if x is not None else OLAGAN.get(y, lambda p: {{}})(m.get("params") or {{}})}}
    print(json.dumps({{"jsonrpc": "2.0", "id": m["id"], **r}}), flush=True)
""")
(G / "bin/ajan").chmod(0o755)
for a in ("codex", "agy", "opencode"):
    (G / "bin" / a).symlink_to("ajan")

GECICI = {"hata": {"code": -32603, "message": "network unreachable"}}


def plan(**p):
    (G / "plan.json").write_text(json.dumps({a.replace("__", "/"): v for a, v in p.items()}))
    (G / "gelen.jsonl").write_text("")


def gelen(yontem=None):
    out = [json.loads(s) for s in (G / "gelen.jsonl").read_text().splitlines()]
    return [m for m in out if yontem in (None, m.get("method"))]


async def bekle(sart, sure=8):
    bitis = time.monotonic() + sure
    while not sart():
        assert time.monotonic() < bitis, "beklenen olmadı"
        await asyncio.sleep(0.02)


async def hata_bekle(is_):
    try:
        await asyncio.wait_for(is_, 15)
    except RuntimeError as e:
        return str(e)
    raise AssertionError("hata vermedi")


def oturum(sinif, kp, oid, **v):
    o = sinif(kp, {"id": oid, "ajan": {k.CodexOturum: "codex", k.AcpOturum: "agy"}.get(sinif, "opencode"),
                   "cwd": str(G / "kok/p"), "sid": "eski", **v})
    kp.oturumlar[oid] = o
    (G / "ev/kayit" / f"{oid}.jsonl").write_text("".join(json.dumps(x) + "\n" for x in (
        {"ev": "kullanici", "metin": "HEDEF: raporu düzelt", "zaman": 1}, {"ev": "dosya", "yol": "rapor.py", "zaman": 2},
        {"ev": "metin", "metin": "KALAN: testler", "zaman": 3})))
    return o


async def codex(kp):
    # geçici hata: kimlik korunur, mesaj iletilmemiş sayılır; sonraki mesajda aynı konuşma sürer
    o = oturum(k.CodexOturum, kp, "c1")
    plan(thread__resume=[GECICI, GECICI])
    h = await hata_bekle(o.gonder("devam", []))
    assert "kaybolmadı" in h and o.sid == "eski" and o.surec is None and not gelen("thread/start"), (h, o.sid)
    plan(thread__resume=[GECICI])  # bir anlık hata kullanıcıya yansımaz
    await o.gonder("devam", [])
    assert o.sid == "eski" and gelen("turn/start")[0]["params"]["input"][0]["text"] == "devam"
    await o.kapat()
    # konuşma ajanda yok: yenisi, son mesajlar ve değişen dosyalarla
    o = oturum(k.CodexOturum, kp, "c2")
    plan(thread__resume=[{"hata": {"code": -32600, "message": "no rollout found for thread id eski"}}])
    await o.gonder("sürdür", [])
    m = gelen("turn/start")[0]["params"]["input"][0]["text"]
    assert all(x in m for x in ("HEDEF", "KALAN", "rapor.py")) and m.endswith("sürdür"), m
    assert o.sid == "yeni" and o.veri()["onceki_sid"] == "eski"

    # tur bitmişse yeni tur; bitmemişse süren tur kesilmez
    async def ekle(*yanitlar):
        plan(turn__steer=list(yanitlar))
        o.durum, o.tur = "calisiyor", "t1"
        await o.gonder("ek", [])
        return len(gelen("turn/steer")), len(gelen("turn/start"))
    assert await ekle({}) == (1, 0)
    assert await ekle({"hata": {"code": -32600, "message": "no active turn to steer"}}) == (1, 1)
    degisti = {"hata": {"code": -32600, "message": "expected active turn id `t1` but found `t2`"}}
    assert await ekle(degisti, {}) == (2, 0) and o.tur == "t2"
    plan(turn__steer=[{"hata": {"code": -32600, "message": "cannot steer a compact turn"}}])
    assert "yeniden gönder" in await hata_bekle(o.gonder("ek", [])) and not gelen("turn/start")

    # yanıt vermeyen Codex: süre dolunca süreç bırakılır, sohbet açılır; konuşma bir sonraki mesajda sürer
    o.SURELER = {**o.SURELER, "turn/start": .4}
    o.durum, o.tur = "bos", None
    kp.olaylar.clear()
    plan(turn__start=["sus"])
    await asyncio.wait_for(o.gonder("takıl", []), 5)
    b = [e for e in kp.olaylar if e.get("ev") == "bitti"]
    assert len(b) == 1 and "yanıt vermedi" in b[0]["hata"] and o.durum == "bos" and o.surec is None and o.sid == "yeni"
    o.SURELER = k.CodexOturum.SURELER
    await o.gonder("yeniden", [])
    assert gelen("thread/resume")[0]["params"]["threadId"] == "yeni"
    await o.kapat()


async def acp(kp):
    async def tur(o, metin):
        kp.olaylar.clear()
        await o.gonder(metin, [])
        await bekle(lambda: any(e.get("ev") == "bitti" for e in kp.olaylar))
        return next(e for e in kp.olaylar if e.get("ev") == "bitti")["hata"]
    a = oturum(k.AcpOturum, kp, "a1", mod="plan")
    var = {"sessions": [{"sessionId": "eski"}]}
    plan(session__load=[GECICI, GECICI], session__list=[var, var])
    assert "kaybolmadı" in await tur(a, "x") and a.sid == "eski" and not gelen("session/new")
    assert await tur(a, "x") is None and a.sid == "eski"
    await a.kapat()
    plan(session__load=[{"hata": {"code": -32002, "message": "Session not found: eski"}}],
         session__set_mode=[{"hata": {"code": -32602, "message": "Unknown mode: plan"}}],
         session__new=[{"sessionId": "yeni", "modes": {"currentModeId": "auto"}}])
    assert await tur(a, "sürdür") is None
    m = gelen("session/prompt")[0]["params"]["prompt"][0]["text"]
    assert "HEDEF" in m and "rapor.py" in m and "sürdür" in m and a.sid == "yeni", m
    u = [e["metin"] for e in kp.olaylar if e.get("ev") == "uyari"]
    assert any("istenen plan, şu an auto" in x for x in u), u
    await a.kapat()
    # bağlı uygulamanın yetkisi alınmış sohbeti: eski "otomatik" kipiyle sürmez
    kipler = []

    async def rpc(ad, p):
        kipler.append(p["modeId"])
    a._rpc, a.mod, a.model = rpc, "otomatik", None
    await a._oturum_ayarla()
    a.istemci, kp.dis_kaydi = "com.ornek", lambda paket: {"araclar": False}
    await a._oturum_ayarla()
    assert kipler == ["auto", "default"], kipler
    # yanıt yazılırken yetki değişti: yarım metin kapanır, sonraki yanıtın başına eklenmez
    yarim = oturum(k.AcpOturum, kp, "a4", istemci="com.ornek")
    yarim._metin, yarim._metin_anahtar = "yarım ya", "m1"
    yarim.durum_ver("calisiyor")
    await yarim.yetkisi_degisti(True)
    assert (yarim._metin, yarim._metin_anahtar, yarim.durum) == ("", None, "bos")
    cl = oturum(k.ClaudeOturum, kp, "c4", istemci="com.ornek")
    cl._akis, cl._acik, cl._dusAcik = {0: "m1"}, ["m1"], ["d1"]
    await cl._baslat(["true"])
    await cl._okuyucu
    assert not (cl._akis or cl._acik or cl._dusAcik)
    del kp.oturumlar["a4"], kp.oturumlar["c4"]
    # OpenCode'da da; aynı uygulamanın iki sohbeti birbirinin araçlarını kapatmaz, kullanıcının aracı açılmaz
    oc = oturum(k.OpencodeOturum, kp, "oc1", mod="plan", istemci="com.ornek")
    oc._acp_sonuc, verilen = {}, []

    async def rpc2(ad, p):
        verilen.append((p["configId"], p["value"]))
    oc._rpc = rpc2
    await oc._oturum_ayarla()
    assert verilen == [("mode", "build")], verilen
    sinir = k.opencode_siniri(oc)["agent"]
    assert sinir["plan"] == sinir["build"] and sinir["plan"]["permission"]["read"] == "deny"
    del kp.oturumlar["oc1"]
    eski, k.agy_mcp_listesi = k.agy_mcp_listesi, lambda: [{"ad": "kisisel"}]
    a.cwd, a.dis_mcp = G / "kok/uyg", "notlar"
    a.cwd.mkdir()
    ikinci = oturum(k.AcpOturum, kp, "a2", istemci="com.ornek")
    ucuncu = oturum(k.AcpOturum, kp, "a3", istemci="com.ornek")
    ikinci.cwd, ucuncu.dis_mcp = a.cwd, "kisisel"
    k.agy_siniri_yaz(ikinci)
    kanca = (a.cwd / ".agents/hooks.json").read_text()
    assert "mcp:notlar" in kanca and "kisisel" not in kanca, kanca
    k.agy_mcp_listesi = eski
    del kp.oturumlar["a2"], kp.oturumlar["a3"], kp.dis_kaydi
    # OpenCode nedenini söylemez: kendi listesinde yoksa kayıptır, varsa geçici hatadır
    belirsiz = {"hata": {"code": -32603, "message": "Internal error: OpenCode service failure"}}
    p = oturum(k.OpencodeOturum, kp, "p1", mod="plan", model="m2", effort="high")
    plan(session__load=[belirsiz, belirsiz], session__list=[var, var])
    assert "kaybolmadı" in await tur(p, "x") and p.sid == "eski"
    plan(session__load=[belirsiz])
    assert await tur(p, "x") is None and p.sid == "yeni"
    u = [e["metin"] for e in kp.olaylar if e.get("ev") == "uyari"]
    assert any("istenen plan, şu an build" in x for x in u) and any("m2" in x and "şu an m1" in x for x in u), u
    assert not any("Güç" in x for x in u), "güç ayarı olmayan modelde uyarı yok"
    await p.kapat()


async def gemini(kp):
    o = k.GeminiOturum(kp, {"id": "g1", "ajan": "gemini", "cwd": str(G / "kok/p")})
    o._yukle()
    cagri = lambda i: {"functionCall": {"name": "Read", "args": {"file_path": f"{i}.py"}, "id": str(i)}, "thoughtSignature": f"i{i}"}
    yanit = lambda i, n: {"functionResponse": {"name": "Read", "id": str(i), "response": {"output": "x" * n},
                                               "parts": [{"inlineData": {"mimeType": "image/png", "data": "A" * 400000}}]}}

    def kur(n):
        o.icerik = [{"role": "user", "parts": [{"text": "HEDEF"}, {"inlineData": {"mimeType": "image/png", "data": "A" * 90}}]}]
        for i in range(20):
            o.icerik += [{"role": "model", "parts": [cagri(i)]}, {"role": "user", "parts": [yanit(i, n)]}]
        o._girdi_jetonu = sum(k.gemini_tahmin(c["parts"]) for c in o.icerik)
    kur(30000)
    assert 170_000 < o._girdi_jetonu < 190_000, "aracın resmi metin gibi sayılmaz"
    istekler, cevap = [], [None]

    def istek(yol, anahtar, govde, sure=0):
        istekler.append(govde)
        if isinstance(cevap[0], Exception):
            raise cevap[0]
        return {"candidates": [{"content": {"parts": [{"text": cevap[0]}] if cevap[0] else []}, "finishReason": "STOP"}],
                "usageMetadata": {"promptTokenCount": 999_999}}
    k.gemini_json = istek
    # önce eski çıktılar bırakılır: istek yok; imzalar, sıra ve son adımlar aynı
    await o._yer_ac(60_000)
    assert not istekler and o._girdi_jetonu < 60_000 and len(o.icerik) == 41
    assert [p["thoughtSignature"] for c in o.icerik if c["role"] == "model" for p in c["parts"]] == [f"i{i}" for i in range(20)]
    r = [c["parts"][0]["functionResponse"] for c in o.icerik if c["role"] == "user" and "functionResponse" in c["parts"][0]]
    assert "0.py" in r[0]["response"]["output"] and "parts" not in r[0] and len(r[-1]["response"]["output"]) == 30000
    assert [x["id"] for x in r] == [str(i) for i in range(20)] and o.icerik[0]["parts"][0] == {"text": "HEDEF"}
    # bırakmak yetmezse özet; çıkmazsa iş durmaz ve her adımda yeniden istenmez
    for cevap[0] in (None, k.GeminiHatasi("yoğun", 503, gecici=True)):
        istekler.clear()
        o._ozet_esigi = 0
        kur(1900)
        o._girdi_jetonu = 210_000
        for _ in range(5):
            await o._yer_ac(suren=True)
            o._girdi_jetonu += 1000
        assert len(istekler) == 1 and len(o.icerik) == 41, len(istekler)
        o._girdi_jetonu += 30_000
        await o._yer_ac(suren=True)
        assert len(istekler) == 2
    cevap[0] = "ÖZET"
    o._girdi_jetonu = 300_000
    await o._yer_ac(suren=True)
    assert len(o.icerik) == 1 and "ÖZET" in o.icerik[0]["parts"][0]["text"] and o._girdi_jetonu < 100 and not o._ozet_esigi
    # uzun dosya satırda kesilir, kaldığı yer söylenir; araç listesi bir kez kurulur
    (G / "kok/p/uzun.txt").write_text("\n".join(f"satır {i} " + "y" * 90 for i in range(1, 1001)))
    m = await o._a_read({"file_path": "uzun.txt"})
    son = int(m.rsplit("from ", 1)[1])
    assert len(m) < 31_000 and f"\n{son - 1}\tsatır {son - 1} " in m and "omitted" not in m
    assert (await o._a_read({"file_path": "uzun.txt", "offset": son, "limit": 5})).startswith(f"{son}\tsatır {son} ")
    assert o._bildirimler() is o._bildirimler()
    o._mcp_dolayli.add("x")
    ilk = o._arac_onbellegi
    o._bildirimler()
    assert o._arac_onbellegi is not ilk


async def main():
    kp = k.Kopru("t")
    kp.olaylar = []
    kp.yayinla = kp.olaylar.append
    for ad, is_ in (("codex", codex), ("acp", acp), ("gemini", gemini)):
        await is_(kp)
        print("✓", ad)
    shutil.rmtree(G)


asyncio.run(main())
