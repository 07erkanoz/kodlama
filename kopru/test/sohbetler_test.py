#!/usr/bin/env python3
"""Genel hafıza ve sohbetler arası arama, okuma, mesaj. Önce köprü sınıfı sahte ajanla, sonra gerçek köprü süreci,
gerçek MCP aktarıcısı ve sahte "claude" komutuyla uçtan uca. Ayrı ATOLYE_EV; gerçek ajan yok.

Kullanım: python kopru/test/sohbetler_test.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-sohbet-"))
for x in ("ev/kayit", "kok/folio", "kok/avukat", "bin"):
    (G / x).mkdir(parents=True)
for x in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "GEMINI_API_KEY"):
    os.environ.pop(x, None)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  PATH=f"{G / 'bin'}:{os.environ['PATH']}")
YOL = Path(__file__).resolve().parent.parent / "atolye_kopru.py"
spec = importlib.util.spec_from_file_location("atolye_kopru", YOL)
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
EV = G / "ev"


def birlestirme():
    b = k.genel_birlestir
    bos = k.genel_hafiza_bos()
    t0 = k.hafiza_ekle(bos, "tercih", "Kısa yaz")
    assert b("", t0, None) == t0 and b(t0, "", None) == t0 and b(t0, t0, None) == t0
    # iki makinede ayrı ayrı eklenen satırların ikisi de kalır, silinen iki yerde de silinir
    ofis = k.hafiza_ekle(t0, "bilgi", "Ofis: LifeOS")
    ev = k.hafiza_ekle(t0, "tercih", "Türkçe yaz").replace("- Kısa yaz\n", "")
    s = b(ofis, ev, t0)
    assert "Ofis: LifeOS" in s and "Türkçe yaz" in s and "Kısa yaz" not in s, s
    assert b(s, s, ev) == s
    # ilk eşitleme: toplanır; ajan damgası farklı aynı madde ve "Ad: değer" biçimi karışmaz
    a1 = k.hafiza_ekle(bos, "tercih", "2026-12-24 · Claude: Emülatör çalıştırma")
    a2 = k.hafiza_ekle(k.hafiza_ekle(bos, "tercih", "2026-12-25 · Codex: Emülatör çalıştırma"), "bilgi", "Ev: Linux")
    s = b(k.hafiza_ekle(a1, "bilgi", "Ofis: Linux"), a2, None)
    assert s.count("Emülatör") == 1 and "Ofis: Linux" in s and "Ev: Linux" in s, s
    # kullanıcı hepsini siler
    assert not b(t0, "", t0).strip()
    # elle düz yazılan satır maddeye döner, başlıksız yazılan Tercihler'e gider
    d = k.genel_duzelt("Türkçe yaz\n\n## Bilinenler\nEvde iki bilgisayar var\n* yıldızlı\n")
    assert k.hafiza_bolum_maddeleri(d, ("tercih",)) == ["- Türkçe yaz"], d
    assert k.hafiza_bolum_maddeleri(d, ("bilgi",)) == ["- Evde iki bilgisayar var", "- yıldızlı"], d
    assert k.genel_duzelt(bos).strip() == bos.strip() and k.genel_duzelt(d) == d


def yaz_kayit(oid, *iletiler):
    with open(EV / "kayit" / f"{oid}.jsonl", "w") as f:
        for i, (ev, metin) in enumerate(iletiler):
            f.write(json.dumps({"oturum": oid, "zaman": 1.7e9 + i, "ev": ev, "metin": metin}, ensure_ascii=False) + "\n")
        f.write("bozuk satır \"metin\"\n")


async def kopru_icinde():
    def ot(i, baslik, proje, **ek):
        return {"id": i, "ajan": "claude", "cwd": str(G / "kok" / proje), "baslik": baslik, **ek}
    (EV / "oturumlar.json").write_text(json.dumps([
        ot("a", "Dava listesi", "avukat", sid="sa", guncelleme=3), ot("f", "PDF imzası", "folio", sid="sf", guncelleme=2),
        ot("y", "Yankı", "avukat", yanki=True, guncelleme=1), ot("d", "gizli", "folio", istemci="com.folio"),
        ot("i", "inceleyen", "folio", incelenen="a")]))
    yaz_kayit("f", ("kullanici", "İmza kayıyor, düzelt"), ("metin", "Sorun DPI ölçeğiydi; imza_olcek.dart içinde düzelttim."),
              ("kullanici", "teşekkürler"), ("metin", "Rica ederim."))
    kp = k.Kopru("t")
    a, f = kp.oturumlar["a"], kp.oturumlar["f"]
    giden, olay = [], []
    kp.yayinla = lambda e: olay.append(e)
    # iş verilince kullanılacak ajan: seçilmemişse ya da kullanılamıyorsa oturumunki, söylenen ajan hep önde
    istenen = []

    async def yan_yap(sahip, m, ana=None):
        istenen.append(m["ajan"])
        return {}
    gercek, kp.yan_yap = kp.yan_yap, yan_yap

    async def is_ver(**m):
        await kp.yan_istek({"op": "yan_ac", "ana": "a", "gorev": "x", **m})
        return istenen[-1]
    assert await is_ver() == "claude"
    r = await kp.istek(None, {"op": "gorev_varsayilani", "ajan": "*", "secim": "gemini"})
    assert r["varsayilanlar"]["*"] == {"ajan": "gemini"} and await is_ver() == "claude"  # anahtar yok
    os.environ["GEMINI_API_KEY"] = "deneme"
    assert await is_ver() == "gemini" and await is_ver(ajan="codex") == "codex"
    del os.environ["GEMINI_API_KEY"]
    r = await kp.istek(None, {"op": "gorev_varsayilani", "ajan": "claude", "model": "opus"})
    assert set(r["varsayilanlar"]) == {"*", "claude"}
    assert "*" not in (await kp.istek(None, {"op": "gorev_varsayilani", "ajan": "*", "secim": ""}))["varsayilanlar"]
    for m in ({"ajan": "*", "secim": "yok"}, {"ajan": "yok"}):
        try:
            await kp.istek(None, {"op": "gorev_varsayilani", **m})
            raise AssertionError(m)
        except ValueError:
            pass
    kp.yan_yap = gercek
    k._gonder_hata = None

    async def gonder(self, metin, ekler, **_):
        if k._gonder_hata:
            raise RuntimeError(k._gonder_hata)
        giden.append((self.id, metin))
        self.durum = "calisiyor"
    k.ClaudeOturum.gonder = gonder

    async def bitir(o, cevap=None, **olay_):
        if cevap:
            o.yay({"ev": "metin", "metin": cevap})
        o.durum = "bos"
        await kp.tur_bitti(o, {"ev": "bitti", **olay_})

    # --- arama ve okuma: kimseyi çalıştırmaz, başka uygulamanın ve gizli oturumlar görünmez
    r = await kp.istek(None, {"op": "yan_sohbet_ara", "ana": "a"})
    assert [x["id"] for x in r["sohbetler"]] == ["f", "y"], r
    r = await kp.istek(None, {"op": "yan_sohbet_ara", "ana": "a", "sorgu": "IMZA dpi"})
    assert [x["id"] for x in r["sohbetler"]] == ["f"] and "imza_olcek.dart" in r["sohbetler"][0]["alintilar"][0], r
    assert "bulunamadı" in (await kp.istek(None, {"op": "yan_sohbet_ara", "ana": "a", "sorgu": "zebra"}))["metin"]
    r = (await kp.istek(None, {"op": "yan_sohbet_oku", "ana": "a", "oturum": "f", "son": 2}))["metin"]
    assert "Rica ederim" in r and "DPI" not in r, r
    r = (await kp.istek(None, {"op": "yan_sohbet_oku", "ana": "a", "oturum": "f", "sorgu": "dpi ölçeği"}))["metin"]
    assert "imza_olcek.dart" in r and "Kullanıcı: İmza kayıyor" in r and "Rica" not in r, r
    for kotu in ("d", "i", "a", "yok"):
        try:
            await kp.istek(None, {"op": "yan_sohbet_oku", "ana": "a", "oturum": kotu})
            raise AssertionError(kotu)
        except ValueError:
            pass
    assert not giden

    # --- mesaj ve cevap
    async def yaz(kim, kime, metin, **ek):
        return (await kp.istek(None, {"op": "yan_sohbete_yaz", "ana": kim, "oturum": kime, "metin": metin, **ek}))["metin"]
    a.durum = "calisiyor"
    assert "iletildi" in await yaz("a", "f", "İmza ölçeği nasıl?")
    assert giden[-1][0] == "f" and "«Dava listesi»" in giden[-1][1] and "kullanıcı yazmadı" in giden[-1][1], giden
    assert f.cevap_bekleyen == ["a"] and f.zincir == 1 and f.veri()["cevap_bekleyen"] == ["a"]
    await bitir(f, "DPI ile çarp.")
    assert len(giden) == 1 and len(a.raporlar) == 1, "a çalışırken cevap bekler"
    await bitir(a, "Bekliyorum.")
    assert giden[-1][0] == "a" and "[Sohbet cevabı] «PDF imzası»" in giden[-1][1] and "DPI ile çarp." in giden[-1][1], giden[-1]
    assert not a.raporlar and not f.cevap_bekleyen
    # hedef meşgul: süren tur mesajın cevabı sanılmaz
    f.durum = "calisiyor"
    assert "sırada" in await yaz("a", "f", "Bir soru daha")
    n = len(giden)
    await bitir(f, "kullanıcının işi bitti")
    assert len(giden) == n + 1 and giden[-1][0] == "f" and "Bir soru daha" in giden[-1][1]
    await bitir(f, hata="kota doldu")  # yanıtsız biten turda eski yanıt cevap diye gitmez
    await bitir(a)
    assert "kota doldu" in giden[-1][1] and "kullanıcının işi" not in giden[-1][1], giden[-1]
    # cevap istemeyen mesaj; gidiş geliş sınırı; kullanıcı yazınca sayaç sıfırlanır
    await yaz("a", "f", "haberin olsun", cevap=False)
    assert "Cevap beklemiyor" in giden[-1][1] and not f.cevap_bekleyen
    await bitir(f, "tamam")
    a.zincir = kp.ZINCIR_SINIRI
    try:
        await yaz("a", "f", "yine")
        raise AssertionError
    except RuntimeError as e:
        assert "kullanıcıya özetle" in str(e)
    a.durum = "bos"
    await kp.istek(object(), {"op": "gonder", "oturum": "a", "metin": "devam"})
    assert a.zincir == 0
    # hedefin ajanı açılamıyor: yazan hatayı görür, mesaj sırada kalıp sonradan gitmez
    k._gonder_hata = "claude bulunamadı"
    try:
        await yaz("a", "f", "x")
        raise AssertionError
    except RuntimeError as e:
        assert "bulunamadı" in str(e) and not f.raporlar and not f.cevap_bekleyen
    k._gonder_hata = None
    try:
        await yaz("a", "y", "x")
        raise AssertionError
    except ValueError:
        pass
    # aynı anda iki iletim: bir kez gider
    f.raporlar = ["rapor"]
    n = len(giden)
    await asyncio.gather(kp.raporlari_ilet(f), kp.raporlari_ilet(f))
    assert len(giden) == n + 1 and not f.raporlar

    # --- yeniden başlayan köprü: bekleyen rapor kendiliğinden gider, yarıda kalan sohbete gitmez
    a.durum, f.durum = "bos", "calisiyor"
    a.raporlar, f.raporlar = ["yan rapor"], [{"metin": "m", "kimden": "a", "cevap": True, "zincir": 1}]
    kp.oturumlari_kaydet()
    kp2 = k.Kopru("t")
    kp2.yayinla = lambda e: None
    giden.clear()
    await kp2.bekleyen_raporlari_ilet(0)
    assert [x[0] for x in giden] == ["a"] and giden[0][1].endswith("yan rapor") and kp2.oturumlar["f"].raporlar[0]["kimden"] == "a", giden

    # --- ad değiştirme ve üste sabitleme: kayda yazılır, duyurulur, son işlem zamanını değiştirmez
    once, olay[:] = a.guncelleme, []
    r = (await kp.istek(None, {"op": "oturum_duzenle", "oturum": "a", "baslik": "  Duruşma \n takvimi "}))["oturum"]
    assert r["baslik"] == "Duruşma takvimi" and "sabit" not in r and a.guncelleme == once, r
    r = (await kp.istek(None, {"op": "oturum_duzenle", "oturum": "a", "sabit": True}))["oturum"]
    ilk = r["sabit"]
    assert ilk > 0 and [e["ev"] for e in olay] == ["oturum"] * 2 and olay[1]["ozet"]["sabit"] == ilk, olay
    assert (await kp.istek(None, {"op": "oturum_duzenle", "oturum": "a", "sabit": True}))["oturum"]["sabit"] == ilk, "yeri oynamaz"
    yeniden = k.Kopru("t").oturumlar["a"]
    assert yeniden.baslik == "Duruşma takvimi" and yeniden.sabit == ilk
    assert "sabit" not in (await kp.istek(None, {"op": "oturum_duzenle", "oturum": "a", "sabit": False}))["oturum"]
    try:
        await kp.istek(None, {"op": "oturum_duzenle", "oturum": "a", "baslik": "   "})
        raise AssertionError
    except ValueError:
        assert a.baslik == "Duruşma takvimi"
    await kp.istek(None, {"op": "oturum_duzenle", "oturum": "a", "baslik": "Dava listesi"})
    assert not giden[1:], "ad ve sabitleme ajana gitmez"

    # --- genel hafıza: uzak ve Yankı dahil her sohbete, bir kez; süren sohbete yalnız yeni satır
    s1 = await kp.istek(object(), {"op": "genel_hafiza", "metin": "Kısa yaz", "taban": ""})
    assert "- Kısa yaz" in s1["metin"] and olay[-1]["ev"] == "genel_hafiza"
    for o in (a, kp.oturumlar["y"]):
        assert "Kısa yaz" in kp.hafiza_notu(o) and kp.hafiza_notu(o) == ""
    for x in ("d", "i"):
        assert kp.hafiza_notu(kp.oturumlar[x]) == ""
    r = await kp.istek(None, {"op": "yan_hafiza", "ana": "a", "tur": "karar", "metin": "Emülatör yok", "kapsam": "genel"})
    assert "Genel hafızaya" in r["metin"] and kp.hafiza_notu(a) == "", "yazana geri gitmez"
    n = kp.hafiza_notu(kp.oturumlar["y"])
    assert "Emülatör yok" in n and "Kısa yaz" not in n, n
    assert not (G / "kok/avukat/.atolye/hafiza.md").exists()
    kp.oturumlari_kaydet()
    kp3 = k.Kopru("t")  # köprü yeniden başladı: aynı satırlar yeniden gitmez
    assert kp3.hafiza_notu(kp3.oturumlar["a"]) == ""
    yeni = k.ClaudeOturum(kp, ot("n", "yeni", "folio"))
    n = kp.hafiza_notu(yeni)
    assert "Kısa yaz" in n and "Emülatör yok" in n and "<!--" not in n, n
    # kullanıcı eski metni düzenlerken ajanın eklediği satır kaybolmaz
    s2 = await kp.istek(object(), {"op": "genel_hafiza", "metin": s1["metin"].replace("Kısa yaz", "Çok kısa yaz"),
                                   "taban": s1["metin"]})
    assert "Çok kısa" in s2["metin"] and "- Kısa" not in s2["metin"] and "Emülatör yok" in s2["metin"], s2


SAHTE = r'''#!%s
import json, subprocess, sys
if "--help" in sys.argv or "--version" in sys.argv:
    print("2.1.358 (Claude Code)"); sys.exit()
A = sys.argv
def yaz(o): print(json.dumps(o), flush=True)
def arac(ad, **p):
    t = json.loads(A[A.index("--mcp-config") + 1])["mcpServers"]["oturumlar"]
    s = subprocess.Popen([t["command"], *t["args"]], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    for i, (y, q) in enumerate([("initialize", {}), ("tools/list", {}), ("tools/call", {"name": ad, "arguments": p})]):
        s.stdin.write(json.dumps({"jsonrpc": "2.0", "id": i, "method": y, "params": q}) + "\n"); s.stdin.flush()
        r = json.loads(s.stdout.readline())
        if i == 1: assert ad in [x["name"] for x in r["result"]["tools"]]
    s.stdin.close(); s.wait(10)
    return r["result"]["content"][0]["text"]
for satir in sys.stdin:
    m = json.loads(satir)
    if m["type"] == "control_request":
        yaz({"type": "control_response", "response": {"subtype": "success", "request_id": m["request_id"], "response": {}}}); continue
    if m["type"] != "user": continue
    yaz({"type": "system", "subtype": "init", "session_id": "s", "model": "x", "tools": []})
    c = m["message"]["content"]
    if c.endswith("SOR"):
        kim = json.loads(arac("sohbet_ara", sorgu="folio imza"))["sohbetler"][0]["id"]
        metin = arac("sohbet_oku", oturum=kim) + "|" + arac("sohbete_yaz", oturum=kim, metin="Olcek kac?")
    elif "Olcek kac?" in c: metin = "Olcek 1.5"
    elif "[Sohbet cevab" in c: metin = "Ogrendim: " + c.split("\n\n")[-1]
    else: metin = "GELEN " + c
    yaz({"type": "assistant", "message": {"id": "m", "content": [{"type": "text", "text": metin}]}})
    yaz({"type": "result", "subtype": "success", "is_error": False, "result": metin, "usage": {}})
''' % sys.executable


async def uctan_uca():
    from websockets.asyncio.client import connect
    shutil.rmtree(EV)
    EV.mkdir()
    (EV / "token").write_text("deneme-anahtari-uzun-bir-sey")
    (G / "bin/claude").write_text(SAHTE)
    (G / "bin/claude").chmod(0o755)
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    p = subprocess.Popen([sys.executable, str(YOL), "--port", str(port)], env=dict(os.environ),
                         stdout=subprocess.DEVNULL, stderr=open(G / "hata.txt", "w"))
    try:
        for _ in range(80):
            try:
                w = await connect(f"ws://127.0.0.1:{port}", max_size=None)
                break
            except OSError:
                await asyncio.sleep(0.2)
        olay, bekleyen, no = [], {}, 0

        async def oku():
            async for m in w:
                j = json.loads(m)
                if j.get("no") in bekleyen and "ev" not in j:
                    bekleyen.pop(j["no"]).set_result(j)
                else:
                    olay.append(j)
        g = asyncio.create_task(oku())

        async def iste(op, **p_):
            nonlocal no
            no += 1
            bekleyen[no] = f = asyncio.get_running_loop().create_future()
            await w.send(json.dumps({"no": no, "op": op, **p_}))
            r = await asyncio.wait_for(f, 30)
            assert "hata" not in r, r
            return r["sonuc"]

        async def bekle(oturum, parca):
            for _ in range(150):
                y = [e["metin"] for e in olay if e.get("ev") == "metin" and e.get("oturum") == oturum and parca in e["metin"]]
                if y:
                    return y[0]
                await asyncio.sleep(0.1)
            raise AssertionError((parca, [str(e.get("metin"))[-200:] for e in olay if e.get("ev") in ("metin", "uyari")],
                                  (G / "hata.txt").read_text()[-1500:]))
        await iste("hello", token=(EV / "token").read_text().strip())
        await iste("genel_hafiza", metin="- Kısa yaz", taban="")
        folio = (await iste("oturum_ac", ajan="claude", cwd=str(G / "kok/folio")))["oturum"]["id"]
        await iste("gonder", oturum=folio, metin="imza ölçeğini düzelt")
        ilk = await bekle(folio, "GELEN")
        assert "Kısa yaz" in ilk and ilk.endswith("imza ölçeğini düzelt"), ilk
        dava = (await iste("oturum_ac", ajan="claude", cwd=str(G / "kok/avukat")))["oturum"]["id"]
        await iste("gonder", oturum=dava, metin="SOR")
        r = await bekle(dava, "|")
        assert "imza ölçeğini düzelt" in r and "iletildi" in r, r
        assert await bekle(folio, "Olcek 1.5")
        assert "Olcek 1.5" in await bekle(dava, "Ogrendim")
        g.cancel()
        await w.close()
    finally:
        p.terminate()
        p.wait(10)


if __name__ == "__main__":
    try:
        birlestirme()
        asyncio.run(kopru_icinde())
        asyncio.run(uctan_uca())
        print("✓ genel hafıza ve sohbetler arası testi geçti")
    finally:
        shutil.rmtree(G, ignore_errors=True)
