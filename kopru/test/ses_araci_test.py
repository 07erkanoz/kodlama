#!/usr/bin/env python3
"""Gemini sesinin doğrudan ekran araçları, ön hazırlık, görüntünün aynı yanıtta gelmesi ve "Gemini'yi dene".
Sahte lifeos ve sahte Google; gerçek ekrana, ağa ve anahtara dokunmaz.

Kullanım: python kopru/test/ses_araci_test.py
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
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-ses-"))
for x in ("ev/kayit", "kok/a"):
    (G / x).mkdir(parents=True)
GUNLUK = G / "lifeos.log"
(G / "lifeos").write_text(f'''#!{sys.executable}
import json, sys
if sys.argv[1:2] == ["ekran"]:
    print('{{"support": ""}}'); sys.exit()
bos = False
for l in sys.stdin:
    m = json.loads(l)
    if "id" not in m: continue
    if m["method"] == "initialize":
        r = {{"protocolVersion": "2025-06-18", "capabilities": {{}}, "serverInfo": {{"name": "x", "version": "1"}}}}
    else:
        ad, a = m["params"]["name"], m["params"]["arguments"]
        open({str(GUNLUK)!r}, "a").write(json.dumps([ad, a], ensure_ascii=False) + "\\n")
        resim = [{{"type": "image", "data": "QUJD", "mimeType": "image/jpeg"}}, {{"type": "text", "text": "Görüntü 1280x720 piksel"}}]
        if ad == "app_open": bos = a["name"] == "Oyun"
        metin = "Öndeki pencere: Oyun\\nBu pencere öğelerini vermiyor" if bos else "Öndeki pencere: Not\\n[1] Düğme \\"Kaydet\\""
        r = {{"content": resim + [{{"type": "text", "text": "öğeler"}}] if ad == "screen_shot" else [{{"type": "text", "text": metin}}]}}
    print(json.dumps({{"jsonrpc": "2.0", "id": m["id"], "result": r}}), flush=True)
''')
(G / "lifeos").chmod(0o755)

ISTEKLER, YANITLAR = [], []


class Google(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _ver(self, kod, d, on=b""):
        self.send_response(kod)
        self.end_headers()
        self.wfile.write(on + json.dumps(d).encode() + b"\n\n")

    def do_GET(self):
        if self.headers["x-goog-api-key"] != "iyi":
            return self._ver(400, {"error": {"code": 400, "message": "API key not valid.", "status": "INVALID_ARGUMENT",
                                             "details": [{"reason": "API_KEY_INVALID"}]}})
        self._ver(200, {"models": [{"name": "models/gemini-flash-latest"}]})

    def do_POST(self):
        ISTEKLER.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        y = YANITLAR.pop(0)
        if isinstance(y, tuple):
            return self._ver(*y)
        self._ver(200, {"candidates": [{"content": {"parts": y}, "finishReason": "STOP"}]}, b"data: ")


sunucu = ThreadingHTTPServer(("127.0.0.1", 0), Google)
threading.Thread(target=sunucu.serve_forever, daemon=True).start()
os.environ.pop("GEMINI_API_KEY", None)
os.environ.update(HOME=str(G), ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), ATOLYE_KIMLIK_YOK="1",
                  ATOLYE_LIFEOS=str(G / "lifeos"), ATOLYE_GEMINI_API=f"http://127.0.0.1:{sunucu.server_port}",
                  WAYLAND_DISPLAY="wayland-deneme")
spec = importlib.util.spec_from_file_location("kopru", Path(__file__).parents[1] / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
sys.modules["kopru"] = k
spec.loader.exec_module(k)
k.TERMUX = False
k.ekran_destegi = lambda: "linux"
k.cli_mcp_sunuculari = lambda *a, **b: {}


def gunluk():
    s = [json.loads(x) for x in GUNLUK.read_text().splitlines()] if GUNLUK.exists() else []
    GUNLUK.unlink(missing_ok=True)
    return s


async def main():
    kp = k.Kopru("t")
    iste = lambda m: kp.istek(None, m)
    olaylar = []
    kp.yayinla = lambda e, *a, **b: olaylar.append(e)
    k.ekran_ayari = lambda: {"acik": True}
    o = kp.oturumlar[(await iste({"op": "oturum_ac", "ajan": "codex", "yanki": True, "cwd": str(G / "kok/a"),
                                      "isci": "gemini", "yazili": "gemini"}))["oturum"]["id"]]

    # araçlar yalnız yeni uygulamaya, ekran açıkken ve yazma izni olan kipte verilir
    adlar = lambda **b: [t["name"] for t in k.gemini_kurulumu(o, None, "tr", False, "m", **b)["tools"][0]["functionDeclarations"]]
    assert adlar() == ["ise_ver", "durdur"]
    assert adlar(dogrudan=True) == ["ise_ver", "durdur", "uygulama_ac", "ekrana_bak", "ekran_adimlari"]
    o.mod = "plan"
    assert adlar(dogrudan=True) == ["ise_ver", "durdur"]
    o.mod = "otomatik"

    async def arac(arac_adi, karar=None, **args):
        g = asyncio.create_task(iste({"op": "ses_araci", "oturum": o.id, "ad": arac_adi, "args": args}))
        if karar:
            for _ in range(100):
                await asyncio.sleep(.01)
                if o.onaylar:
                    break
            assert not gunluk(), "onaydan önce ekrana dokunulmaz"
            await o.onayla(next(iter(o.onaylar)), karar)
        return await g

    # ilk kullanımda onay; ret yapılmaz
    try:
        await arac("uygulama_ac", karar="red", ad="Not")
        raise AssertionError("reddedilen yapıldı")
    except PermissionError:
        pass
    assert not gunluk() and olaylar[-1]["ev"] == "arac_sonuc" and olaylar[-1]["hata"]

    y = await arac("uygulama_ac", karar="izin", ad="Not")
    assert "[1]" in y["metin"] and "veri" not in y, y
    assert gunluk() == [["app_open", {"name": "Not"}]], "öğesi olan pencerede görüntü alınmaz"
    y = await arac("ekran_adimlari", adimlar=[{"eylem": "tikla", "oge": 1}, {"eylem": "yaz", "metin": "a"}])
    assert gunluk() == [["screen_batch", {"steps": [{"action": "click", "element": 1}, {"action": "type", "text": "a"}],
                                          "screenshot": False}]]
    # öğesini vermeyen pencere: görüntü aynı yanıtta
    y = await arac("uygulama_ac", ad="Oyun")
    assert y["veri"] == "QUJD" and "1280x720" in y["metin"] and [x[0] for x in gunluk()] == ["app_open", "screen_shot"]
    m = await iste({"op": "ekran_ogeleri", "ana": o.id})  # ajanların MCP'si de aynı yoldan alır
    assert [b["type"] for b in m["icerik"]] == ["text", "image", "text"]
    gunluk()
    for kotu in ("sil", "ekran_adimlari"):
        try:
            await arac(kotu, adimlar=[{"eylem": "bicimlendir"}])
            raise AssertionError("bilinmeyen araç geçti")
        except ValueError:
            pass
    o.durum = "calisiyor"
    try:
        await arac("ekrana_bak")
        raise AssertionError("ajan çalışırken ekran kullanıldı")
    except RuntimeError:
        o.durum = "bos"

    # Gemini'yi dene: her aşamanın hatası ayrı ve Google'ın sözüyle gelir
    dene = lambda **a: iste({"op": "gemini_dene", **a})
    r = await dene()
    assert not r["tamam"] and r["asama"] == "anahtar", r
    k.gemini_anahtari = lambda: "kotu"
    r = await dene()
    assert not r["tamam"] and r["asama"] == "anahtar" and not ISTEKLER, r
    k.gemini_anahtari = lambda: "iyi"
    YANITLAR[:] = [(404, {"error": {"code": 404, "message": "models/gemini-yok is not found"}})]
    r = await dene(model="gemini-yok")
    assert not r["tamam"] and r["asama"] == "model" and r["model"] == "gemini-yok", r
    ISTEKLER.clear()
    YANITLAR[:] = [[{"functionCall": {"name": "Glob", "args": {"pattern": "x"}}, "thoughtSignature": "im"}], [{"text": "OK"}]]
    r = await dene(model="opus")
    assert r["tamam"] and r["model"] == k.GEMINI_ISCI_MODELI, r
    assert ISTEKLER[1]["contents"][1]["parts"][0]["thoughtSignature"] == "im"
    assert not list((G / "ev").glob("gemini/*")), "deneme geçmiş bırakmaz"

    # ses açılırken işçi ve ekran hazırlanır, Google'a istek gitmez
    ISTEKLER.clear()
    await kp.ses_hazirla(o)
    assert o.yardimci.ajan == "gemini" and o.yardimci._sistem and not ISTEKLER and gunluk() == [["screen_elements", {}]]
    await o.yardimci.kapat()
    await k.LIFEOS_EKRAN.kapat()
    shutil.rmtree(G)
    print("✓ ses araçları testi geçti")


asyncio.run(main())
