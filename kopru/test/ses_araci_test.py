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
import time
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
    elif m["method"] == "tools/list":
        ek = lambda salt, yik=False: {{"readOnlyHint": salt, "destructiveHint": yik}}
        sema = lambda *z: {{"type": "object", "properties": {{x: {{"type": "string"}} for x in z}}, "required": list(z)}}
        r = {{"tools": [
            {{"name": "agenda", "description": "Ajandayı okur", "annotations": ek(True), "inputSchema": sema()}},
            {{"name": "agenda_add", "description": "Ajandaya yazar", "annotations": ek(False), "inputSchema": sema("title")}},
            {{"name": "phone_sms", "description": "SMS gönderir", "annotations": ek(False), "inputSchema": sema("number", "text")}},
            {{"name": "earthquakes", "description": "Son depremler", "annotations": ek(True), "inputSchema": sema()}},
            {{"name": "screen_click", "description": "Tıklar", "annotations": ek(False), "inputSchema": sema()}}]}}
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


RSS = """<?xml version="1.0"?><rss><channel>%s</channel></rss>"""
SAYFALAR = {
    "tcmb.gov.tr": '<Tarih_Date Tarih="24.12.2026"><Currency CurrencyCode="USD"><Unit>1</Unit><Isim>ABD DOLARI</Isim>'
                   '<ForexBuying>50,1</ForexBuying><ForexSelling>50,2</ForexSelling></Currency></Tarih_Date>',
    "trthaber": RSS % "".join(f"<item><title>TRT {i}</title><description>&lt;b&gt;özet&lt;/b&gt;</description></item>" for i in range(9)),
    "aa.com.tr": RSS % "<item><title>AA 0</title></item>",
    "youtube": '"videoRenderer":{"videoId":"abcdefghijk","title":{"runs":[{"text":"Sezen \\"Aksu\\""}]}',
    "/forecast": json.dumps({"current": {"weather_code": 0, "temperature_2m": 9}, "daily": {
        "time": ["2026-12-24", "2026-12-25"], "weather_code": [61], "temperature_2m_max": [11, 12]}}),
}


def getir(adres, sure=12):
    if "geocoding" in adres:
        yer = lambda il, kod, n: {"name": "Kadıköy", "admin1": il, "country": "Türkiye", "country_code": "TR",
                                  "feature_code": kod, "population": n, "latitude": 1, "longitude": 2}
        return json.dumps({"results": [yer("Yalova", "PPL", 900), yer("İstanbul", "PPLA2", 480000)]}
                          if "name=Kad" in adres and "stanbul" not in adres else {})
    for parca, metin in SAYFALAR.items():
        if parca in adres:
            return metin
    raise OSError("ulaşılamadı")


async def genel(kp, o, iste, gunluk):
    """Sesin kendi yaptığı işler, oturum ayarları, geçmişin taşınması ve onay kuralı."""
    k._ses_getir = getir
    acilan = []

    async def burada(adres):
        acilan.append(adres)
    k.ses_burada_ac = burada

    async def arac(_ad, uzak=False, android=False, **args):
        y = await iste({"op": "ses_araci", "oturum": o.id, "ad": _ad, "args": args, "uzak": uzak, "android": android})
        return y

    async def hata(tur, _ad, **args):
        try:
            await arac(_ad, **args)
        except tur as e:
            return str(e)
        raise AssertionError(f"{_ad} hata vermedi")

    # adres: yalnız web; elindeki cihazda ya da istenirse bilgisayarda açılır
    assert k.ses_adresi("trthaber.com") == "https://trthaber.com" and k.ses_adresi("localhost:8080/a")
    for kotu in ("file:///etc/passwd", "javascript:alert(1)", "https://a@b.com", "iki söz", "kelime", "http://[x"):
        assert k.ses_adresi(kotu) is None, kotu
    y = await arac("site_ac", uzak=True, android=True, adres="trthaber.com")
    assert y["ac"] == "https://trthaber.com" and not acilan
    y = await arac("site_ac", uzak=True, android=True, arama="hava", bilgisayarda=True)
    assert "ac" not in y and acilan == ["https://www.google.com/search?q=hava"]
    await hata(ValueError, "site_ac", adres="file:///etc/passwd")
    y = await arac("muzik_ac", android=True, sorgu="sezen")
    assert y["ac"].endswith("watch?v=abcdefghijk") and 'Sezen "Aksu"' in y["metin"], y
    assert (await arac("medya", android=True, komut="durdur"))["medya"] == "durdur"
    await hata(ValueError, "medya", komut="sil")
    # bilgi
    y = json.loads((await arac("doviz_kuru", kodlar=["usd", "XYZ"]))["metin"])
    assert y["kurlar"][0]["satis"] == "50,2" and y["bulunamayan"] == ["XYZ"]
    for yer in ("Kadıköy", "Kadıköy, İstanbul", "Kadıköy İstanbul"):
        y = json.loads((await arac("hava_durumu", yer=yer, gun=2))["metin"])
        assert "İstanbul" in y["yer"] and y["simdi"]["durum"] == "açık" and y["gunler"][1]["en_yuksek"] == 12, y
    y = json.loads((await arac("haberler", adet=4))["metin"])["haberler"]
    assert [x["baslik"] for x in y] == ["TRT 0", "AA 0", "TRT 1", "TRT 2"] and y[0]["ozet"] == "özet", y
    # LifeOS araçları: okuyan ve zararsız sormaz, SMS sorar; ekran araçları buradan geçmez
    gunluk()
    o.mod, o.durum = "otomatik", "calisiyor"  # ajan çalışırken de kullanılır
    await arac("lifeos_agenda")
    await arac("lifeos_agenda_add", title="diş")
    assert not o.onaylar and [x[0] for x in gunluk()] == ["agenda", "agenda_add"]
    assert "number" in await hata(ValueError, "lifeos_phone_sms", text="a")
    await hata(ValueError, "lifeos_screen_click")
    for karar in ("red", "izin"):
        g = asyncio.create_task(arac("lifeos_phone_sms", number="1", text="a"))
        for _ in range(200):
            await asyncio.sleep(.01)
            if o.onaylar:
                break
        assert not gunluk(), "onaydan önce SMS gitmez"
        await o.onayla(next(iter(o.onaylar)), karar)
        if karar == "red":
            try:
                await g
                raise AssertionError("reddedilen gitti")
            except PermissionError:
                pass
        else:
            await g
    assert gunluk() == [["phone_sms", {"number": "1", "text": "a"}]]
    o.mod, o.durum = "plan", "bos"
    await hata(PermissionError, "lifeos_agenda_add", title="x")
    o.mod = "otomatik"
    gunluk()
    y = json.loads((await arac("arac_bul", ihtiyac="son depremler"))["metin"])["araclar"]
    assert (y[0]["sunucu"], y[0]["ad"]) == ("lifeos", "earthquakes")
    await arac("arac_calistir", sunucu="lifeos", ad="earthquakes", argumanlar="{}")
    assert gunluk() == [["earthquakes", {}]]
    await hata(ValueError, "arac_calistir", sunucu="lifeos", ad="earthquakes", argumanlar="[")

    # eş anlamlılar ve ekler: ad değil, ne istendiği yazılır
    araclar = [("yanki", a) for a in k.ses_genel_araclari(False, False, True)] + [("lifeos", {"name": n, "description": d}) for n, d in (
        ("updates_apply", "Bekleyen güncellemeleri uygular"), ("app_install", "Mağazadan program yükler"),
        ("server_status", "Bir sunucunun işlemci, bellek, disk durumu"), ("printers", "Yazıcılar ve kuyrukları"),
        ("phone_contacts", "Telefonun kişilerinde arar"), ("phone_status", "Bağlı telefonun durumu ve programları"))]
    for soru, ad in (("PC nin durumunu kontrol et", "bilgisayar_durumu"), ("RAM kullanımı", "bilgisayar_durumu"),
                     ("BİLGİSAYARIN DURUMU", "bilgisayar_durumu"), ("bilgisayarı güncelle", "updates_apply"),
                     ("uygulama kur", "app_install"), ("sunucu durumu", "server_status"), ("yazıcım nerede", "printers"),
                     ("telefon rehberinde ara", "phone_contacts"), ("dolar kuru", "doviz_kuru")):
        assert ad in [a["name"] for _s, a in k.ses_arac_bul(soru, araclar)[:2]], (soru, [a["name"] for _s, a in k.ses_arac_bul(soru, araclar)])
    assert not k.ses_arac_bul("zzzz", araclar) and not k.ses_arac_bul("bana göster", araclar)
    for ad, arg in (("bilgisayar_durumu", {}), ("arac_calistir", {"sunucu": "yanki", "ad": "bilgisayar_durumu"})):
        y = json.loads((await arac(ad, **arg))["metin"])
        assert 0 < y["bellek"]["dolu_yuzde"] <= 100 and y["en_cok_bellek_kullanan"] and "diskler" in y, y

    okur = {"readOnlyHint": True}
    assert k.ses_onay_gerek("baska", {"name": "run_js", "annotations": okur}), "kod çalıştıran, okur dese de sorulur"
    assert not k.ses_onay_gerek("baska", {"name": "kiraci_ara", "annotations": okur})

    # jeton: ayarlar, geçmiş ve sade kademe
    kurulumlar, reddet = [], [1]

    def jeton(anahtar, kurulum):
        kurulumlar.append(kurulum)
        if reddet and reddet.pop():
            raise k.GeminiAyarHatasi("tanınmayan alan")
        return "j"
    k.gemini_jetonu_al = jeton
    k.genel_hafiza_yolu().write_text("## Tercihler\n- Kısa konuş\n", encoding="utf-8")
    iste_jeton = lambda **g: iste({"op": "gemini_jeton", "oturum": o.id, "dil": "tr", "dogrudan": True, "genel": g})
    y = await iste_jeton(uzak=True, android=True, gecmis=[{"k": True, "m": "Adım Deniz"}, {"k": False, "m": "Merhaba"}])
    ilk, son = kurulumlar
    assert y["sade"] == 1 and y["zamanlama"] and "contextWindowCompression" in ilk and "contextWindowCompression" not in son
    yonerge = son["systemInstruction"]["parts"][0]["text"]
    assert "Kullanıcı: Adım Deniz\nSen: Merhaba" in yonerge and "Kısa konuş" in yonerge and time.strftime("%Y") in yonerge
    assert son["generationConfig"]["speechConfig"]["languageCode"] == "tr-TR" and son["tools"][0] == {"googleSearch": {}}
    adlar = [t["name"] for t in son["tools"][1]["functionDeclarations"]]
    assert {"ise_ver", "site_ac", "uygulama_ac", "lifeos_agenda", "lifeos_phone_sms", "arac_bul"} <= set(adlar), adlar
    assert "lifeos_screen_click" not in adlar and "lifeos_earthquakes" not in adlar and len(adlar) == len(set(adlar))
    y = await iste_jeton(dusunme="medium", kulak="yuksek")
    s = kurulumlar[-1]
    assert y["sade"] == 1 and not y["zamanlama"], "kabul edilmeyen ayar bir daha denenmez"
    assert s["generationConfig"]["thinkingConfig"] == {"thinkingLevel": "medium"}
    assert s["realtimeInputConfig"]["automaticActivityDetection"]["startOfSpeechSensitivity"].endswith("HIGH")
    assert '"bilgisayarda"' not in json.dumps(s), "bu makinedeyken nerede açılacağı sorulmaz"
    # sürdürme: konuşulanları oturum bilir, yazılmaz; eskimişse yenisi açılır ve ayarlar suçlanmaz
    k._GEMINI_SES_SADE.clear()
    gecmis = [{"k": True, "m": "Adım Deniz"}]
    y = await iste_jeton(gecmis=gecmis)
    s = kurulumlar[-1]
    assert s["sessionResumption"] == {} and not y["surdu"] and "Adım Deniz" in json.dumps(s, ensure_ascii=False)
    assert "bilgisayar_durumu" in json.dumps(s) and "aracım yok" in json.dumps(s, ensure_ascii=False)
    y = await iste_jeton(gecmis=gecmis, surdur="t1")
    s = kurulumlar[-1]
    assert s["sessionResumption"] == {"handle": "t1"} and y["surdu"] and "Adım Deniz" not in json.dumps(s, ensure_ascii=False)
    reddet.append(1)
    y = await iste_jeton(gecmis=gecmis, surdur="eski")
    s = kurulumlar[-1]
    assert s["sessionResumption"] == {} and y["sade"] == 0 and not y["surdu"] and "Adım Deniz" in json.dumps(s, ensure_ascii=False)
    await iste({"op": "gemini_jeton", "oturum": o.id, "model": "gemini-3.8-live", "genel": {"dusunme": "low"}})
    assert "thinkingConfig" not in kurulumlar[-1]["generationConfig"], "3.8 Live düşünme düzeyi almaz"
    await iste({"op": "gemini_jeton", "oturum": o.id})  # eski uygulama
    assert len(kurulumlar[-1]["tools"]) == 1 and "site_ac" not in json.dumps(kurulumlar[-1])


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
    await genel(kp, o, iste, gunluk)
    await k.SES_ARACLARI.kapat()
    await k.LIFEOS_EKRAN.kapat()
    shutil.rmtree(G)
    print("✓ ses araçları testi geçti")


asyncio.run(main())
