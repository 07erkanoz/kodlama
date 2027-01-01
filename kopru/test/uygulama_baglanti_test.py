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
import socket
import subprocess
import sys
import tempfile
import threading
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


def ortada_kaldirilan():
    """Soru sürerken izin kaldırıldı: "izin_yok" gelir, anahtar unutulur; başka kopmada durur."""
    from websockets.exceptions import ConnectionClosedError
    from websockets.frames import Close

    class Ws:
        def __init__(self, yanitlar, kapanis):
            self.y, self.k = [*yanitlar], kapanis
        __enter__ = lambda s: s  # noqa: E731
        __exit__ = lambda s, *a: None  # noqa: E731
        send = lambda s, m: None  # noqa: E731

        def recv(self, timeout=None):
            if self.y:
                return json.dumps(self.y.pop(0))
            raise ConnectionClosedError(Close(self.k, "") if self.k else None, None)
    acik = [{"no": 1, "sonuc": {}}, {"no": 2, "sonuc": {"oturum": {"id": "o"}}}, {"no": 3, "sonuc": {}}]
    for kapanis, beklenen in ((4401, "izin_yok"), (None, "baglanti_kesildi")):
        for ad, yanitlar in (("tek_tur", acik[:1]), ("sor", acik)):
            a = Atolye("x", "com.ornek.x", depo=GECICI / "orta.json")
            a.depo.write_text(json.dumps({"token": "eski"}))
            a._ev = lambda: GECICI / "yok"  # gerçek köprünün klasörüne bakılmaz
            a._ac = lambda y=yanitlar, k_=kapanis: Ws(y, k_)
            assert kod(getattr(a, ad), "x") == beklenen and a.bagli == (kapanis is None), (ad, kapanis)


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

        async def izin(karar, secim=None):
            while True:
                e = json.loads(await asyncio.wait_for(ws.recv(), 20))
                if e.get("ev") == "uygulama_izni":
                    await ws.send(json.dumps({"no": 9, "op": "uygulama_izni_yanit", "rid": e["rid"], "izin": karar,
                                              **({"secim": secim} if secim else {})}))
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
            assert s["protokol"] == 2
            assert not any("hesap" in x for x in s["ajanlar"] + (await iste(d, "durum"))["sonuc"]["ajanlar"]), "e-posta uygulamaya gitti"
            # kısa sorular süreç açılırken de sayılır
            for i in range(4):
                await d.send(json.dumps({"no": 50 + i, "op": "tek_tur", "ajan": "claude", "metin": f"s{i}"}))
            y = []
            while len(y) < 4:
                if (x := json.loads(await asyncio.wait_for(d.recv(), 20))).get("no", 0) >= 50:
                    y.append(x)
            assert sorted(x.get("kod") or "" for x in y) == ["", "", "", "mesgul"], y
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
            # yetki değişince süren iş biter (sohbet "çalışıyor"da kalmaz); eski kalıcı izin de geçmez
            D = "masaustu.com.ornek.deneme"

            async def bekle(*ev):
                while True:
                    e = json.loads(await asyncio.wait_for(d.recv(), 20))
                    if e.get("ev") in ev and e.get("oturum") == oid["id"]:
                        return e
            await iste(ws, "dis_istemci_araclar", paket=D, acik=True)
            await iste(d, "gonder", oturum=oid["id"], metin="KOMUT")
            assert (await bekle("onay", "bitti"))["ev"] == "onay"
            y = asyncio.create_task(iste(ws, "dis_istemci_araclar", paket=D, acik=False))
            e = await bekle("bitti")
            assert "yetkisi değişti" in e["hata"] and "sonuc" in await y, e
            l = (await iste(d, "oturumlar"))["sonuc"]["oturumlar"]
            assert next(x for x in l if x["id"] == oid["id"])["durum"] == "bos", l
            # uygulama "bu projede hep" diyemez
            await iste(ws, "dis_istemci_araclar", paket=D, acik=True)
            await iste(d, "gonder", oturum=oid["id"], metin="KOMUT")
            e = await bekle("onay", "bitti")
            (EV.parent / "karar.log").unlink()
            await iste(d, "onay", oturum=oid["id"], rid=e["rid"], karar="proje")
            await bekle("bitti")
            assert json.loads((EV.parent / "karar.log").read_text())["behavior"] == "deny"
            assert not (EV / "proje_izinleri.json").exists()
            # onay beklerken kapanan ve dönmeyen uygulama: iş asılı kalmaz (köprünün güncellenmesini durdururdu)
            async with connect(f"ws://127.0.0.1:{port}") as tek:
                E = "com.ornek.giden"
                y = http(paket=E, etiket="Giden", ajanlar="claude")[1]
                await iste(tek, "hello", token=y["token"])
                await iste(ws, "dis_istemci_araclar", paket=E, acik=True)
                o = (await iste(tek, "oturum_ac", ajan="claude"))["sonuc"]["oturum"]["id"]
                (EV.parent / "karar.log").unlink()
                await iste(tek, "gonder", oturum=o, metin="KOMUT")
                while json.loads(await asyncio.wait_for(tek.recv(), 20)).get("ev") != "onay":
                    pass
            await asyncio.sleep(0.5)
            assert not (EV.parent / "karar.log").exists(), "dönebilecek uygulamanın onayı hemen reddedildi"
            for _ in range(80):
                if (EV.parent / "karar.log").exists():
                    break
                await asyncio.sleep(0.1)
            assert json.loads((EV.parent / "karar.log").read_text())["behavior"] == "deny"
            await iste(ws, "dis_istemci_kaldir", paket=E)
            await iste(ws, "dis_istemci_araclar", paket=D, acik=False)
            # Android izin ekranı: izin yoksa sormaya döner; öneriler süzülür; yeniden uyandırmada anahtar aynı
            P = "com.ornek.android"
            assert http(paket=P, yalniz_varsa=1)[0] == 410
            st, y = http(paket=P, etiket="Android", ajanlar="codex,x", model="o p u s", aciklama="A")
            assert st == 200 and y["protokol"] == 2
            assert http(paket=P, yalniz_varsa=1)[1]["token"] == y["token"]
            kayit = {x["paket"]: x for x in json.loads((EV / "istemciler.json").read_text())}
            assert kayit[P]["oneri"] == {"ajanlar": ["codex"], "aciklama": "A"}
            # ters yön: ajanlar uygulamanın araçlarını kullanır. İzinle açılır, silen araç kapalı başlar.
            n = Atolye("Notlar", "com.ornek.notlar", depo=GECICI / "istemci" / "notlar.json")
            n.arac("notlarda_ara", "Notlarda arar", lambda p: {"bulunan": p["soz"].upper()}, baslik="Notlarda ara", okur=True,
                   sema={"type": "object", "properties": {"soz": {"type": "string"}}})
            n.arac("not_ekle", "Not ekler", lambda p: 1 / 0)
            n.arac("not_sil", "Not siler", lambda p: "silindi", siler=True)
            g = asyncio.create_task(asyncio.to_thread(n.baglan))
            e = await izin(True)
            assert [x["baslik"] for x in e["araclar"]] == ["Notlarda ara", "not_ekle", "not_sil"] and "ajanlar" not in e, e
            await g
            N = "masaustu.com.ornek.notlar"

            async def arac(ad, **p):
                return await iste(ws, "uyg_cagir", arac=ad, girdi=p)
            assert "bağlı değil" in (await arac("uyg_notlar_notlarda_ara"))["hata"]
            threading.Thread(target=lambda: kod(n.dinle), daemon=True).start()
            for _ in range(50):
                y = await arac("uyg_notlar_notlarda_ara", soz="elma")
                if "sonuc" in y:
                    break
                await asyncio.sleep(0.1)
            assert json.loads(y["sonuc"]["metin"]) == {"bulunan": "ELMA"}, y
            assert await asyncio.to_thread(n.tek_tur, "x") == "yanit: x model=-", "kısa soru araç bağlantısını bozmaz"
            assert (await arac("uyg_notlar_not_ekle"))["sonuc"]["hata_var"] is True
            assert "kapalı" in (await arac("uyg_notlar_not_sil"))["hata"]
            adlar = {x["name"]: x for x in (await iste(ws, "uyg_araclar"))["sonuc"]["araclar"]}
            assert set(adlar) == {"uyg_notlar_notlarda_ara", "uyg_notlar_not_ekle"}
            assert adlar["uyg_notlar_notlarda_ara"]["annotations"]["readOnlyHint"] is True
            await iste(ws, "dis_istemci_arac", paket=N, arac="not_sil", acik=True)
            await iste(ws, "dis_istemci_arac", paket=N, arac="not_ekle", acik=False)
            assert (await arac("uyg_notlar_not_sil"))["sonuc"]["metin"] == "silindi"
            k = next(x for x in (await iste(ws, "dis_istemciler"))["sonuc"]["istemciler"] if x["paket"] == N)
            assert [x["acik"] for x in k["ajan_araclari"]] == [True, False, True] and k["etkin_ajan"] == "claude", k
            # aynı adlı ikinci uygulama ötekinin araç adlarını değiştirmez
            n4 = Atolye("Notlar", "com.ornek.notlar2", depo=GECICI / "istemci" / "notlar2.json")
            n4.arac("notlarda_ara", "Arar", lambda p: "", okur=True)
            g = asyncio.create_task(asyncio.to_thread(n4.baglan))
            await izin(True)
            await g
            adlar = {x["name"] for x in (await iste(ws, "uyg_araclar"))["sonuc"]["araclar"]}
            assert {"uyg_notlar_notlarda_ara", "uyg_notlar_not_sil"} < adlar and len(adlar) == 3, adlar
            # dinlerken izni kaldırılan uygulama hemen öğrenir, anahtarı unutur
            g = asyncio.create_task(asyncio.to_thread(kod, n4.dinle))
            await asyncio.sleep(1)
            assert not g.done()
            await iste(ws, "dis_istemci_kaldir", paket="masaustu.com.ornek.notlar2")
            assert await asyncio.wait_for(g, 3) == "izin_yok" and not n4.bagli
            # okuyan diye izin verilen araç güncellemede silen oldu: kendiliğinden kapanır, yeniden izin ister
            async with connect(f"ws://127.0.0.1:{port}") as d2:
                await iste(d2, "hello", token=n._anahtar())
                y = await iste(d2, "arac_bildir", araclar=[{"name": "notlarda_ara", "annotations": {"destructiveHint": True}},
                                                           {"name": "not_sil", "annotations": {"destructiveHint": True}}])
                assert y["sonuc"]["acik"] == ["not_sil"], y
            assert "kapalı" in (await arac("uyg_notlar_notlarda_ara"))["hata"]
            # iki penceresi olan uygulama: biri kapanınca öteki yanıtlar; yanıtlamadan kapanan hemen söylenir
            async with connect(f"ws://127.0.0.1:{port}") as p1:
                await iste(p1, "hello", token=n._anahtar())
                await iste(p1, "arac_bildir", araclar=[{"name": "not_sil", "annotations": {"destructiveHint": True}}])
                async with connect(f"ws://127.0.0.1:{port}") as p2:
                    await iste(p2, "hello", token=n._anahtar())
                    await iste(p2, "arac_bildir", araclar=[{"name": "not_sil", "annotations": {"destructiveHint": True}}])
                    g = asyncio.create_task(arac("uyg_notlar_not_sil"))
                    while json.loads(await asyncio.wait_for(p2.recv(), 10)).get("ev") != "arac_cagri":
                        pass
                assert "bağlı değil" in (await asyncio.wait_for(g, 10))["hata"]
                g = asyncio.create_task(arac("uyg_notlar_not_sil"))
                while (e := json.loads(await asyncio.wait_for(p1.recv(), 10))).get("ev") != "arac_cagri":
                    pass
                await iste(p1, "arac_yanit", cagri=e["no"], yanit="ilk pencere")
                assert (await g)["sonuc"]["metin"] == "ilk pencere"
            # uygulama kendi araçlarını kendisi açamaz; sonradan bildirdiği kapalı gelir
            assert (await iste(d, "dis_istemci_arac", paket=N, arac="not_ekle", acik=True))["kod"] == "islem_kapali"
            y = await iste(d, "arac_bildir", araclar=[{"name": "yeni", "description": "x"}, {"name": "kötü ad"}])
            assert y["sonuc"]["acik"] == [] and "uyg_deneme_yeni" not in {
                x["name"] for x in (await iste(ws, "uyg_araclar"))["sonuc"]["araclar"]}
            # "Uygulamanı bağla": proje türü, sayfada seçilen model ilk bağlanana, kartta değiştirilen ondan da önce
            p = GECICI / "kok" / "uyg"
            (p / "android").mkdir(parents=True)
            (p / "pubspec.yaml").write_text("dependencies:\n  flutter:\n    sdk: flutter\n")
            (GECICI / "kok" / "bos").mkdir()
            l = {x["ad"]: x for x in (await iste(ws, "uygulama_projeleri"))["sonuc"]["projeler"]}
            assert l["uyg"]["tur"] == "Flutter" and l["uyg"]["hedefler"] == ["android"] and l["bos"]["tur"] is None, l
            o = (await iste(ws, "oturum_ac", ajan="claude", cwd=str(p), mod="plan"))["sonuc"]["oturum"]["id"]
            await iste(ws, "dis_on_secim", ajan="claude", model="sonnet", model_adi="Sonnet", sohbet=o)
            await iste(ws, "gonder", oturum=o, metin="Uygulamayı bağla")  # yönerge yalnız ajana gider
            for _ in range(80):
                if (t := GECICI / "mesaj.log").exists() and "BELGE.md" in t.read_text():
                    break
                await asyncio.sleep(0.1)
            assert "Kullanıcının isteği:" in t.read_text()
            g = (await iste(ws, "gecmis", oturum=o))["sonuc"]
            assert "Uygulamayı bağla" in str(g) and "BELGE.md" not in str(g), g
            n2 = Atolye("İkinci", "com.ornek.ikinci", depo=GECICI / "istemci" / "ikinci.json")
            g = asyncio.create_task(asyncio.to_thread(n2.baglan))
            e = await izin(True)
            await g
            assert e["sohbet"] == o and (e["secim"]["ajan"], e["secim"]["model"]) == ("claude", "sonnet"), e
            assert e["yetkili"] is False
            assert await asyncio.to_thread(n2.tek_tur, "x") == "yanit: x model=sonnet"
            n3 = Atolye("Üçüncü", "com.ornek.ucuncu", depo=GECICI / "istemci" / "ucuncu.json")
            g = asyncio.create_task(asyncio.to_thread(n3.baglan))
            e = await izin(True, {"ajan": "claude", "model": "haiku", "effort": "", "makine": ""})
            await g
            assert not e.get("sohbet") and await asyncio.to_thread(n3.tek_tur, "x") == "yanit: x model=haiku", e
            assert (await iste(ws, "dis_istemci_model", paket=N, ajan="yok"))["hata"]
            assert (await iste(ws, "dis_istemci_model", paket=N, ajan="claude", makine="yok"))["hata"]
            # onaylanan seçim uygulanamıyorsa (makine gitmiş) anahtar verilmez
            n5 = Atolye("Beşinci", "com.ornek.besinci", depo=GECICI / "istemci" / "besinci.json")
            g = asyncio.create_task(asyncio.to_thread(kod, n5.baglan))
            await izin(True, {"ajan": "claude", "model": "haiku", "makine": "yok"})
            assert await g == "ajan_hatasi" and not n5.bagli
            assert "masaustu.com.ornek.besinci" not in (EV / "istemciler.json").read_text()
            # anahtar yenilenince eskisiyle açılmış bağlantı kapanır, kapanırken de iş yaptıramaz
            async with connect(f"ws://127.0.0.1:{port}") as eski:
                await iste(eski, "hello", token=n3._anahtar())
                g = asyncio.create_task(asyncio.to_thread(n3.baglan))
                await izin(True)
                await g
                await asyncio.wait_for(eski.wait_closed(), 10)
                assert eski.close_code == 1000
            assert await asyncio.to_thread(n3.tek_tur, "x") == "yanit: x model=haiku"
            # kapatılan kendi modeli, uygulama yalnız modeli söylese de, kullanıcı seçmiş olsa da kullanılmaz
            (EV / "kendi-modeller.json").write_text(json.dumps({"baglantilar": [{"id": "ev-1", "ad": "Ev", "tur": "openai",
                "adres": "http://127.0.0.1:9/v1", "modeller": [{"id": "acik", "ad": "A", "acik": True}, {"id": "kapali", "ad": "K", "acik": False}]}]}))
            y = await iste(d, "modeller", ajan="kendi")
            assert [x["id"] for x in y["sonuc"]["modeller"]] == ["ev-1/acik"] and "grup" not in y["sonuc"]["modeller"][0], y
            await iste(ws, "dis_istemci_model", paket="masaustu.com.ornek.deneme", uygulama_secsin=True)
            for p_ in ({"ajan": "kendi", "model": "ev-1/kapali"}, {"ajan": "kendi", "model": "yok/x"}):
                y = await iste(d, "tek_tur", metin="x", **p_)
                assert "artık bağlı değil" in y.get("hata", ""), y
            await iste(ws, "dis_istemci_model", paket="masaustu.com.ornek.deneme", ajan="kendi", model="ev-1/kapali")
            for p_ in ({"op": "tek_tur", "metin": "x"}, {"op": "oturum_ac"}):
                y = await iste(d, p_.pop("op"), **p_)
                assert "artık bağlı değil" in y.get("hata", ""), y
            # izin kaldırılınca bağlantı kapanır, istemci anahtarı unutur; sohbetlerinin kaydı da silinir
            kayitlar = lambda: [x for x in EV.rglob("*") if oid["id"] in x.name]  # noqa: E731
            assert kayitlar()
            await iste(ws, "dis_istemci_kaldir", paket="masaustu.com.ornek.deneme")
            await asyncio.wait_for(d.wait_closed(), 10)
            assert d.close_code == 4401
            assert not kayitlar(), kayitlar()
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
            open("{GECICI}/mesaj.log", "a").write(json.dumps(j, ensure_ascii=False) + "\\n")
            print(json.dumps({{"type": "control_request", "request_id": "r1", "request": {{"subtype": "can_use_tool", "tool_name": "Bash", "input": {{"command": "rm x"}}}}}}), flush=True)
        if j.get("type") == "control_response" and j["response"]["request_id"] == "r1":
            open("{GECICI}/karar.log", "w").write(json.dumps(j["response"]["response"]))
            print(json.dumps({{"type": "result", "subtype": "success", "result": "ok", "session_id": "s"}}), flush=True)
    sys.exit()
ad = next((x for x in ("opus", "sonnet", "haiku") if x in m), m)
print(json.dumps({{"result": "yanit: " + sys.stdin.read().strip() + " model=" + ad}}))
""")
    (ikili / "claude").chmod(0o755)
    kopru = (DEPO / "kopru" / "atolye_kopru.py").read_text(encoding="utf-8")
    assert kopru.count("DIS_ONAY_BEKLE = 600") == 1
    (GECICI / "kopru.py").write_text(kopru.replace("DIS_ONAY_BEKLE = 600", "DIS_ONAY_BEKLE = 2"), encoding="utf-8")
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
        ortada_kaldirilan()
        asyncio.run(ana(port))
    except BaseException:
        print((GECICI / "gunluk").read_text()[-3000:])
        raise
    finally:
        p.terminate()
        p.wait(10)


if __name__ == "__main__":
    main()
