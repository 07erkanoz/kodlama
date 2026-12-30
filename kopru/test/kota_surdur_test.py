#!/usr/bin/env python3
"""Kota dolunca: hatanın tanınması ve açılış saati, sohbetin başka ajanla sürmesi, geri dönüş, kota açılınca
kendiliğinden devam. Sahte ajanlar; gerçek ajan ve ağ yok.
Kullanım: python kopru/test/kota_surdur_test.py"""
from __future__ import annotations

import asyncio
import datetime as dt
import json
import os
import sys
import tempfile
import time
from pathlib import Path
from zoneinfo import ZoneInfo

G = Path(tempfile.mkdtemp(prefix="atolye-kota-")).resolve()
(G / "ev/kayit").mkdir(parents=True)
(G / "kok/p").mkdir(parents=True)
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402

GIDEN: list[tuple[str, str | None, str, list]] = []  # (ajan, sid, metin, ekler)
CLAUDE_KOTA = "You've hit your 5-hour limit · resets 11:10pm (Europe/Istanbul)"
CODEX_KOTA = ("You’ve hit your usage limit. Upgrade to Pro (https://x), visit https://y to purchase more credits or "
              "try again at 5:38 PM.")


class Karisik:
    hata: dict[str, str] = {}
    bekle: dict[str, float] = {}

    async def gonder(self, metin, ekler):
        await asyncio.sleep(self.bekle.get(self.ajan, 0))
        if self.ajan in self.hata:
            raise RuntimeError(self.hata[self.ajan])
        self.sid = self.sid or f"{self.ajan}-{len(GIDEN)}"
        GIDEN.append((self.ajan, self.sid, metin, ekler))
        self.tur_basi()
        self.durum_ver("calisiyor")

    async def bitir(self, metin="tamam", hata=None, arac=False):
        if arac:
            self.yay({"ev": "arac", "aid": "a1", "ad": "Read", "ozet": "x", "girdi": ""})
        self.yay({"ev": "metin", "metin": metin})
        await self.tur_bitir()
        self.yay({"ev": "bitti", "hata": hata, "jeton": 10})
        self.durum_ver("bos")
        await asyncio.sleep(0)
        if self._bitis_isi:
            await self._bitis_isi

    async def durdur(self):
        await self.bitir(hata="kesildi")


for a, s in list(k.SURUCULER.items()):
    k.SURUCULER[a] = type(f"Sahte_{a}", (Karisik, s), {})
k.shutil.which = lambda a, *_, **__: f"/bin/{a}" if a in ("claude", "codex", "agy") else None
k.giris_var = lambda a: a != "gemini"


def zamanlar():
    ist = ZoneInfo("Europe/Istanbul")
    an = dt.datetime(2026, 12, 30, 17, 25, tzinfo=ist).timestamp()

    def bak(metin, *bek, an=an):
        r = k.kota_zamani(metin, an)
        assert (r and dt.datetime.fromtimestamp(r, ist).replace(tzinfo=None)) == (dt.datetime(*bek) if bek else None), (metin, r)
    bak(CLAUDE_KOTA, 2026, 12, 30, 23, 10)
    bak("You've hit your 5-hour limit · resets 4:10am (Europe/Istanbul)", 2026, 12, 31, 4, 10)
    bak("You've hit your weekly limit · resets Jan 3, 8pm (Europe/Istanbul)", 2027, 1, 3, 20, 0)
    bak("Claude AI usage limit reached|" + str(int(an) + 3600), 2026, 12, 30, 18, 25)
    bak("… or try again in 2 hours 5 minutes.", 2026, 12, 30, 19, 30)
    bak("… or try again in 3 days 1 hour.", 2027, 1, 2, 18, 25)
    bak("resets 5:20pm (Europe/Istanbul)", 2026, 12, 30, 17, 20)  # az önce açıldı: yarın değil
    bak("resets Mar 3, 8pm (Europe/Istanbul)")  # 8 günden uzak: güvenilmez
    bak("resets 99:99zm")
    bak("resets 13:10pm (UTC)")
    bak("try again at 5:38 PM PST", 2026, 12, 31, 4, 38)
    bak("try again at 5:38 PM PT", 2026, 12, 31, 4, 38)
    bak("resets 6pm AEST")  # tanınmayan dilim
    bak("try again at 5:38 pm (pt)", 2026, 12, 31, 4, 38)
    for son in (". API quota exceeded", ".\nHTTP 429", " OR upgrade to Pro", ". GB of data"):  # dilim değil
        assert k.kota_zamani("try again at 5:38 PM" + son, an) == k.kota_zamani("try again at 5:38 PM", an), son
    bak("resets 6pm (UTC+3)", 2026, 12, 30, 18, 0)
    bak("resets 6pm (Mars/Base)")  # tanınmayan dilim: yanlış saat söylenmez
    bak("quota will reset after 3h12m5s", 2026, 12, 30, 20, 37, 5)
    assert k.kota_zamani("try again at 5:38 PM.", an, yerel=False) is None  # sunucunun saati bilinmiyor
    assert k.kota_zamani(CLAUDE_KOTA, an, yerel=False)
    os.environ["TZ"] = "Europe/Istanbul"
    time.tzset()
    bak(CODEX_KOTA, 2026, 12, 30, 17, 38)
    bak("hit your usage limit … try again at Dec 31st, 2026 12:30 AM.", 2026, 12, 31, 0, 30)
    for ajan, metin in (("claude", CLAUDE_KOTA), ("claude", "You've hit your weekly limit · resets 4am"), ("codex", CODEX_KOTA),
                        ("codex", "Error running remote compact task: " + CODEX_KOTA),
                        ("agy", "RESOURCE_EXHAUSTED: quota"), ("gemini", "x: You exceeded your current quota, please")):
        assert k.kota_hatasi(ajan, metin, simdi_=an), metin
    for ajan, metin in (("claude", "Failed to authenticate: this login reached its time limit. Please run /login"),
                        ("claude", "API Error: 529 overloaded_error"), ("codex", "stream disconnected"),
                        ("claude", "Credit balance is too low"), ("codex", "context window limit"),
                        ("agy", "RESOURCE_EXHAUSTED: RPC message too large"), ("opencode", "disk quota exceeded"),
                        ("agy", "RESOURCE_EXHAUSTED"), ("claude", "You've hit your context limit")):
        assert k.kota_hatasi(ajan, metin, simdi_=an) is None, metin
    # bilinen pencere: haftalık da doluysa o beklenir; tek modelin sınırı ve açılmış pencere sayılmaz
    h = int(an) + 3 * 86400
    r = k.kota_hatasi("claude", CLAUDE_KOTA, None, [{"ad": "5 saat", "kullanim": 100, "sifirlanma": int(an) + 100},
                                                    {"ad": "hafta", "kullanim": 100, "sifirlanma": h}], an)
    assert r == {"ajan": "claude", "pencere": "hafta", "sifirlanma": h}, r
    r = k.kota_hatasi("claude", CLAUDE_KOTA, None, [{"ad": "hafta · Opus", "kullanim": 100, "sifirlanma": h},
                                                    {"ad": "hafta", "kullanim": 100, "sifirlanma": int(an) - 5}], an)
    assert r["pencere"] == "5 saat" and r["sifirlanma"] < h, r
    p = [{"ad": "5 saat · Gemini", "kullanim": 100, "sifirlanma": int(an) + 60},
         {"ad": "5 saat · Claude/GPT", "kullanim": 100, "sifirlanma": int(an) + 6000}]
    assert k.kota_hatasi("agy", "RESOURCE_EXHAUSTED", "gemini-3-pro", p, an)["sifirlanma"] == int(an) + 60


def kopru():
    kp = k.Kopru("t")
    kp.olaylar = []
    asil = kp.yayinla
    kp.yayinla = lambda e: (kp.olaylar.append(e), asil(e))[1]
    kp.bildirilen = []

    async def bildir(*a, **_):
        kp.bildirilen.append(a)
        return True
    kp.bildir = bildir
    return kp


async def ac(kp, ajan="claude", **m):
    r = await kp.istek(None, {"op": "oturum_ac", "ajan": ajan, "cwd": str(G / "kok/p"), **m})
    return kp.oturumlar[r["oturum"]["id"]]


def kayit(oid, ev):
    return [e for e in map(json.loads, (k.EV / "kayit" / f"{oid}.jsonl").read_text().splitlines()) if e["ev"] == ev]


async def reddeder(is_, parca=""):
    try:
        await is_
    except (ValueError, RuntimeError) as e:
        assert parca in str(e), e
        return
    raise AssertionError("reddedilmeliydi")


async def reddeder_(is_):
    try:
        await is_
    except Exception:
        return
    raise AssertionError("reddedilmeliydi")


async def degisim(dil):
    k.dil_ayarla(dil)
    en = dil == "en"
    kp, ws = kopru(), object()
    o = await ac(kp, model="opus", effort="high")
    oid = o.id
    resim = G / "kok/p/ekran.png"
    resim.write_bytes(b"x")
    await kp.istek(ws, {"op": "gonder", "oturum": oid, "metin": "Giriş ekranını düzelt", "ekler": [str(resim)]})
    o.dosya(str(G / "kok/p/giris.py"))
    await o.bitir("yarısını yaptım", hata=CLAUDE_KOTA)
    son = kayit(oid, "bitti")[-1]
    assert son["kota"]["ajan"] == "claude" and son["kota"]["pencere"] == "5 saat" and son["kota"]["sifirlanma"], son
    assert ("quota" if en else "kotası") in kp.bildirilen[-1][1]
    # Codex sürdürür: aynı sohbet, kullanıcı mesajı yazılmaz, ne olduğunu bilir
    n = len(kayit(oid, "kullanici"))
    r = (await kp.istek(ws, {"op": "kota_surdur", "oturum": oid, "ajan": "codex"}))["oturum"]
    y = kp.oturumlar[oid]
    assert r["ajan"] == "codex" and r["id"] == oid and y is not o and y.durum == "calisiyor" and y.model is None
    assert r["kota_oncesi"]["ajan"] == "claude" and "ajan_sidleri" not in r and len(kayit(oid, "kullanici")) == n
    ajan, sid, metin, ekler = GIDEN[-1]
    assert ajan == "codex" and sid.startswith("codex") and ekler == [str(resim)]
    for x in ("Giriş ekranını düzelt", "yarısını yaptım", "giris.py", "Claude",
              "you are continuing it now" if en else "şimdi sen sürdürüyorsun", "taken it over" if en else "devraldın"):
        assert x in metin, (x, metin)
    if en:
        assert "sürdür" not in metin and "Kullanıcı" not in metin, metin
    assert [(e["ajan"], e["onceki"]) for e in kayit(oid, "ajan_degisti")] == [("codex", "claude")]
    # eski ajanın geciken olayı sohbete karışmaz
    o.yay({"ev": "bitti", "hata": "süreç kapandı"})
    assert len(kayit(oid, "bitti")) == 1 and y.durum == "calisiyor"
    await reddeder(kp.istek(ws, {"op": "kota_surdur", "oturum": oid, "ajan": "agy"}))  # çalışırken değişmez
    await y.bitir("gerisini de yaptım", arac=True)
    await kp.istek(ws, {"op": "gonder", "oturum": oid, "metin": "bir de test yaz"})
    assert GIDEN[-1][2].endswith("bir de test yaz") and "Giriş ekranını" not in GIDEN[-1][2]  # özet bir kez gider
    await y.bitir("testi yazdım")
    # köprü yeniden başlar: ajan, geçmiş ve dönüş yeri kalır
    kp.oturumlari_kaydet()
    k2 = kopru()
    k2._oturumlari_yukle() if hasattr(k2, "_oturumlari_yukle") and oid not in k2.oturumlar else None
    y = k2.oturumlar[oid]
    assert y.ajan == "codex" and y.ajan_sidleri["claude"]["sid"] == o.sid and y.kota_oncesi["ajan"] == "claude"
    # "Claude'a dön": mesaj gitmez; Claude kendi konuşmasını sürdürür ve yokken olanları öğrenir
    n = len(GIDEN)
    r = (await k2.istek(ws, {"op": "kota_surdur", "oturum": oid, "ajan": "claude", "surdur": False}))["oturum"]
    c = k2.oturumlar[oid]
    assert len(GIDEN) == n and r["ajan"] == "claude" and "kota_oncesi" not in r and r["durum"] == "bos"
    assert (c.sid, c.model, c.effort) == (o.sid, "opus", "high")
    await k2.istek(ws, {"op": "gonder", "oturum": oid, "metin": "teşekkürler, renk değiştir"})
    metin = GIDEN[-1][2]
    assert "gerisini de yaptım" in metin and "testi yazdım" in metin and "yarısını yaptım" not in metin, metin
    assert metin.count("renk değiştir") == 1 and ("While you were away Codex" if en else "Sen yokken bu sohbeti Codex") in metin
    await c.bitir("oldu")
    # kullanım ve sohbet okuma: her tur kendi ajanının
    gun = k2.kullanim(1, [c])["gunler"][0]
    assert (gun["claude"]["tur"], gun["codex"]["tur"]) == (2, 2), gun
    okunan = k2.sohbet_oku(c, son=20)
    assert "Codex: gerisini" in okunan and "Claude: yarısını" in okunan and "Claude: oldu" in okunan, okunan
    # × : dönüş şeridi kalkar
    c.kota_oncesi = {"ajan": "codex"}
    assert "kota_oncesi" not in (await k2.istek(ws, {"op": "kota_donme", "oturum": oid}))["oturum"]


async def hatalar():
    k.dil_ayarla("tr")
    kp, ws = kopru(), object()
    o = await ac(kp)
    await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "yap"})
    await o.bitir(CLAUDE_KOTA, hata=CLAUDE_KOTA)
    # hazır olmayan ajan ve başlayamayan ajan: sohbet eskisiyle kalır, kart yine çalışır
    await reddeder(kp.istek(ws, {"op": "kota_surdur", "oturum": o.id, "ajan": "opencode"}), "OpenCode")
    await reddeder(kp.istek(ws, {"op": "kota_surdur", "oturum": o.id, "ajan": "gemini"}), "Gemini")
    assert kp.oturumlar[o.id] is o
    Karisik.hata = {"codex": "giriş yok"}
    await reddeder(kp.istek(ws, {"op": "kota_surdur", "oturum": o.id, "ajan": "codex"}), "giriş yok")
    Karisik.hata = {}
    y = kp.oturumlar[o.id]
    assert y.ajan == "claude" and y.sid == o.sid and y.kota and not y.kota_oncesi and y.durum == "bos"
    assert not y.ajan_gecmisi and not y.ajan_sidleri and y.gecis is None  # Codex hiç çalışmadı: izi kalmaz
    # süreç açılıp hemen kapandı ("çalışıyor" derken): yine eskisine dönülür
    codex = k.SURUCULER["codex"]
    asil_gonder = codex.gonder

    async def kopan(self, metin, ekler):
        self.durum_ver("calisiyor")
        raise BrokenPipeError("kapandı")
    codex.gonder = kopan
    await reddeder_(kp.istek(ws, {"op": "kota_surdur", "oturum": o.id, "ajan": "codex"}))
    codex.gonder = asil_gonder
    y = kp.oturumlar[o.id]
    assert y.ajan == "claude" and y.kota and y.durum == "bos" and not y.ajan_gecmisi
    # yalnız ekten oluşan istek: devralan ajan onu alır, bir öncekini değil
    resim = G / "kok/p/yalniz.png"
    resim.write_bytes(b"x")
    await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "", "ekler": [str(resim)]})
    y = kp.oturumlar[o.id]
    await y.bitir("", hata=CLAUDE_KOTA)
    # proje güveni sorulurken istek hemen yanıtlanır; sonradan başlayamazsa sohbet yine eskisiyle kalır
    asil_sor = kp.guven.sor

    async def sor(x):
        x.soru_olayi(x._giden).set()
        await asyncio.sleep(.1)
        raise RuntimeError("izin yok")
    kp.guven.sor = sor
    r = await kp.istek(ws, {"op": "kota_surdur", "oturum": o.id, "ajan": "codex"})
    assert r["oturum"]["ajan"] == "codex"
    await asyncio.sleep(.2)
    kp.guven.sor = asil_sor
    y = kp.oturumlar[o.id]
    assert y.ajan == "claude" and y.kota and not y.kota_oncesi and "izin yok" in kayit(o.id, "uyari")[-1]["metin"]
    # iki kez dokunma: bir kez geçer
    Karisik.bekle = {"codex": .1}
    n, m = len(GIDEN), {"op": "kota_surdur", "oturum": o.id, "ajan": "codex"}
    r = await asyncio.gather(kp.istek(ws, dict(m)), kp.istek(ws, dict(m)), return_exceptions=True)
    assert sorted(isinstance(x, RuntimeError) for x in r) == [False, True] and len(GIDEN) == n + 1, r
    assert GIDEN[-1][3] == [str(resim)] and "ekteki dosyalar" in GIDEN[-1][2], GIDEN[-1]
    Karisik.bekle = {}
    y = kp.oturumlar[o.id]
    await y.bitir("", hata="ağ yok")  # iş hiç başlamadı: özet sonraki mesajla yeniden gider
    await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "yeniden dene"})
    assert "devraldın" in GIDEN[-1][2]
    # Codex'in de kotası dolar: Antigravity devralır, dönülecek yer yine Claude
    await y.bitir("", hata=CODEX_KOTA)
    assert kayit(o.id, "bitti")[-1]["kota"]["ajan"] == "codex"
    await kp.istek(ws, {"op": "kota_surdur", "oturum": o.id, "ajan": "agy"})
    z = kp.oturumlar[o.id]
    assert z.kota_oncesi["ajan"] == "claude" and "Claude / Codex" in GIDEN[-1][2], GIDEN[-1]
    # değişim sırasında bekleyen mesaj yeni ajana gider
    await z.bitir("tamam")
    asil = z.kapat

    async def yavas(tam=True):
        await asyncio.sleep(.2)
        await asil(tam)
    z.kapat = yavas
    g = asyncio.create_task(kp.istek(ws, {"op": "kota_surdur", "oturum": o.id, "ajan": "claude", "surdur": False}))
    await asyncio.sleep(.05)
    await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "araya giren", "mesaj": "ara1"})
    await g
    assert GIDEN[-1][0] == "claude" and GIDEN[-1][2].endswith("araya giren")
    await kp.oturumlar[o.id].bitir()
    # değişim sırasında silinen sohbet geri gelmez
    s = await ac(kp)
    s.kapat = lambda tam=True: asyncio.sleep(.2)
    g = asyncio.create_task(kp.istek(ws, {"op": "kota_surdur", "oturum": s.id, "ajan": "codex", "surdur": False}))
    await asyncio.sleep(.05)
    await kp.istek(ws, {"op": "oturum_sil", "oturum": s.id})
    await reddeder(g)
    assert s.id not in kp.oturumlar
    # Yankı'da ve bağlı uygulamada kart çıkmaz
    s = await ac(kp, "codex", yanki=True)
    s.yay({"ev": "bitti", "hata": CODEX_KOTA})
    assert "kota" not in kayit(s.id, "bitti")[-1]
    await reddeder(kp.istek(ws, {"op": "kota_surdur", "oturum": s.id, "ajan": "claude"}))
    # çatal, asıl sohbetin öteki ajanlardaki konuşmalarını paylaşmaz
    c = await kp.istek(ws, {"op": "oturum_catalla", "oturum": o.id})
    assert not kp.oturumlar[c["oturum"]["id"]].ajan_sidleri and kp.oturumlar[o.id].ajan_sidleri


async def bekleme(dil):
    k.dil_ayarla(dil)
    kp, ws = kopru(), object()
    o = await ac(kp)
    an = [time.time()]
    asil, k.simdi = k.simdi, lambda: an[0]
    try:
        await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "uzun iş"})
        await reddeder(kp.istek(ws, {"op": "kota_bekle", "oturum": o.id, "acik": True}))  # çalışırken olmaz
        await o.bitir("", hata=f"usage limit reached|{int(an[0]) + 3600}")
        r = (await kp.istek(ws, {"op": "kota_bekle", "oturum": o.id, "acik": True}))["oturum"]
        assert r["kota_bekle"]["zaman"] == int(an[0]) + 3600
        assert "kota_bekle" not in (await kp.istek(ws, {"op": "kota_bekle", "oturum": o.id, "acik": False}))["oturum"]
        await kp.istek(ws, {"op": "kota_bekle", "oturum": o.id, "acik": True})
        # köprü yeniden başlasa da bekler; vakti gelmeden başlamaz
        o = type(o)(kp, json.loads(json.dumps(o.veri())))
        kp.oturumlar[o.id] = o
        n = len(GIDEN)
        await kp._kota_bekleme_adimi(o)
        assert len(GIDEN) == n and o.kota_bekle
        # haftalık sınır da dolmuş: ona ertelenir
        an[0] += 3700
        kp.kotalar["claude"] = [{"ad": "hafta", "kullanim": 100, "sifirlanma": int(an[0]) + 5000}]
        await kp._kota_bekleme_adimi(o)
        assert len(GIDEN) == n and o.kota_bekle["zaman"] == int(an[0]) + 5000
        an[0] += 5100
        # ajan açılamazsa bir daha denenir
        Karisik.hata = {"claude": "ağ yok"}
        await kp._kota_bekleme_adimi(o)
        assert o.kota_bekle["deneme"] == 1 and len(GIDEN) == n
        Karisik.hata = {}
        an[0] += 200
        await kp._kota_bekleme_adimi(o)
        assert len(GIDEN) == n + 1 and o.kota_bekle is None and o.durum == "calisiyor"
        metin = GIDEN[-1][2]
        assert "uzun iş" in metin and ("Continue where you left off" if dil == "en" else "Kaldığın yerden sürdür") in metin
        # haber ajan gerçekten işe koyulunca verilir
        assert not any(e["ev"] == "kota_surdu" for e in kp.olaylar)
        o.yay({"ev": "arac", "aid": "a1", "ad": "Read", "ozet": "x", "girdi": ""})
        o.yay({"ev": "metin", "metin": "sürüyorum"})
        assert sum(e["ev"] == "kota_surdu" for e in kp.olaylar) == 1
        await asyncio.sleep(0)
        assert kp.bildirilen[-1][2] == "kota" and ("continuing" if dil == "en" else "sürüyor") in kp.bildirilen[-1][1]
        # yine dolarsa kendiliğinden yeniden bekler, ama sonsuza dek değil
        for i in range(1, 5):
            await o.bitir("", hata=f"usage limit reached|{int(an[0]) + 60}")
            if i == 4:
                assert o.kota_bekle is None
                break
            assert o.kota_bekle and o.kota_bekle["tur"] == i, (i, o.kota_bekle)
            an[0] = o.kota_bekle["zaman"] + 60
            await kp._kota_bekleme_adimi(o)
            assert o.durum == "calisiyor"
        assert sum(e["ev"] == "kota_surdu" for e in kp.olaylar) == 1  # kotası yine doluydu: "sürüyor" denmedi
        # ajan mesajı alıp sonradan başlayamadı: haber verilmez, yeniden denenir
        o.kota_bekle = {"zaman": int(an[0]) - 100, "tur": 0, "deneme": 0}
        await kp._kota_bekleme_adimi(o)
        o.yay({"ev": "bitti", "hata": "ağ yok"})
        o.durum_ver("bos")
        assert o.kota_bekle["deneme"] == 1 and sum(e["ev"] == "kota_surdu" for e in kp.olaylar) == 1
        # hata önce yazı olarak gelir: "sürüyor" denmez, yeniden denenir
        an[0] = o.kota_bekle["zaman"] + 60
        await kp._kota_bekleme_adimi(o)
        o.yay({"ev": "metin", "metin": "API Error: 529 overloaded_error"})
        o.yay({"ev": "bitti", "hata": "API Error: 529 overloaded_error"})
        o.durum_ver("bos")
        assert o.kota_bekle["deneme"] == 2 and sum(e["ev"] == "kota_surdu" for e in kp.olaylar) == 1
        # yazıdan sonra tur kapanırken ya da durdurulunca "sürüyor" denmez; sürerken denir
        say = lambda: sum(e["ev"] == "kota_surdu" for e in kp.olaylar)  # noqa: E731
        haber, o._kota_haber = o._kota_haber, {"zaman": 1}
        o.durum, o._bitiyor = "calisiyor", asyncio.Event()
        o._kota_haberi_ver(o._kota_haber)
        assert say() == 1 and o._kota_haber
        o._bitiyor, o._durdur_istendi = None, True
        o._kota_haberi_ver(o._kota_haber)
        o.yay({"ev": "bitti", "hata": None})
        assert say() == 1
        o._durdur_istendi, o._kota_haber = False, {"zaman": 1}
        o._kota_haberi_ver(o._kota_haber)
        assert say() == 2 and o._kota_haber is None
        kp.olaylar[:] = [e for e in kp.olaylar if e["ev"] != "kota_surdu"] + [{"ev": "kota_surdu"}]
        o._kota_haber, o.durum = haber, "bos"
        o.kota_bekle = {"zaman": int(an[0]) + 60, "tur": 0, "deneme": 2}
        # başlarken durduruldu: kendiliğinden yeniden başlamaz
        an[0] = o.kota_bekle["zaman"] + 60
        asil_sor, bekle = kp.guven.sor, dict(o.kota_bekle)

        async def sor(x):
            x._durdur_istendi = True
            raise k.Durduruldu("durduruldu")
        kp.guven.sor = sor
        await kp._kota_bekleme_adimi(o)
        kp.guven.sor = asil_sor
        assert o.kota_bekle is None
        o.kota_bekle = {**bekle, "deneme": 1}
        # hazırlanırken vazgeçildi: iş başlamaz
        an[0] = o.kota_bekle["zaman"] + 60
        n, asil_istek = len(GIDEN), kp._son_istek
        kp._son_istek = lambda oid: (time.sleep(.15), asil_istek(oid))[1]
        g = asyncio.create_task(kp._kota_bekleme_adimi(o))
        await asyncio.sleep(.05)
        await reddeder(kp.istek(ws, {"op": "kota_bekle", "oturum": o.id, "acik": False}))  # artık durdurulur
        o.kota_bekle = None
        await g
        assert len(GIDEN) == n and o.kota_bekle is None
        # hazırlanırken yazılan mesaj işin önüne geçmez
        o.kota_bekle = {"zaman": int(an[0]) - 100, "tur": 0, "deneme": 0}
        g = asyncio.create_task(kp._kota_bekleme_adimi(o))
        await asyncio.sleep(.05)
        await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "sonraki istek"})
        await g
        assert "uzun iş" in GIDEN[-2][2] and GIDEN[-1][2].endswith("sonraki istek"), GIDEN[-2:]
        kp._son_istek = asil_istek
        # beklerken gelen rapor: bekleme durur, rapor bitince yarıda kalan iş hemen sürer
        await o.bitir("", hata=f"usage limit reached|{int(an[0]) + 9000}")
        await kp.istek(ws, {"op": "kota_bekle", "oturum": o.id, "acik": True})
        await kp.gonder(o, {"metin": "alt iş bitti", "_rapor": True})
        assert o.kota_bekle
        await o.bitir("aldım")
        assert o.kota_bekle["zaman"] < an[0]
        kp.kotalar["claude"] = [{"ad": "5 saat", "kullanim": 100, "sifirlanma": int(an[0]) + 9000}]  # eski bilgi engellemez
        await kp._kota_bekleme_adimi(o)
        assert "sonraki istek" in GIDEN[-1][2] and "alt iş bitti" not in GIDEN[-1][2] and o.kota_bekle is None
        await o.bitir("", hata=f"usage limit reached|{int(an[0]) + 60}")
        # başka ajanın aldığı sohbetin eski nesnesi işi ikinci kez başlatmaz
        await kp.istek(ws, {"op": "kota_surdur", "oturum": o.id, "ajan": "codex"})
        await kp.oturumlar[o.id].bitir("bitti")
        n, o.kota_bekle = len(GIDEN), {"zaman": int(an[0]) - 100, "tur": 0, "deneme": 0}
        await kp._kota_bekleme_adimi(o)
        assert len(GIDEN) == n
        await kp.istek(ws, {"op": "kota_surdur", "oturum": o.id, "ajan": "claude", "surdur": False})
        o = kp.oturumlar[o.id]
        await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "uzun iş"})
        await o.bitir("", hata=f"usage limit reached|{int(an[0]) + 60}")
        # kullanıcı yazınca bekleme kalkar; mesaj ulaşmazsa geri gelir
        await kp.istek(ws, {"op": "kota_bekle", "oturum": o.id, "acik": True})
        Karisik.hata = {"claude": "ağ yok"}
        await reddeder(kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "boş ver"}))
        assert o.kota_bekle
        Karisik.hata = {}
        await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "boş ver"})
        assert o.kota_bekle is None
        await o.bitir()
        assert o.kota is None
        # ne zaman açılacağı bilinmiyorsa beklenemez
        kp.kotalar.clear()
        await kp.istek(ws, {"op": "gonder", "oturum": o.id, "metin": "x"})
        await o.bitir("", hata="You've hit your limit")
        assert kayit(o.id, "bitti")[-1]["kota"]["sifirlanma"] is None
        await reddeder(kp.istek(ws, {"op": "kota_bekle", "oturum": o.id, "acik": True}))
        # Vazgeçilmiş, sürdürülemeyen iş: beşinci denemeden sonra söylenir
        o.kota_bekle = {"zaman": int(an[0]) - 100, "tur": 0, "deneme": 4}
        Karisik.hata = {"claude": "ağ yok"}
        await kp._kota_bekleme_adimi(o)
        Karisik.hata = {}
        assert o.kota_bekle is None and ("couldn't" if dil == "en" else "sürdürülemedi") in kayit(o.id, "uyari")[-1]["metin"]
    finally:
        k.simdi = asil


async def ana():
    zamanlar()
    for dil in ("tr", "en"):
        await degisim(dil)
        await bekleme(dil)
    await hatalar()
    print("kota sürdürme: tamam")


asyncio.run(ana())
