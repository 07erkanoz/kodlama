#!/usr/bin/env python3
"""Büyük sohbetin parça parça gönderilmesi: son bölüm, eskiler, yalnız yeniler, kısaltılan içeriğin tamamı, dosya
ve çıktı listesi, göreli yol.
Kullanım: python kopru/test/gecmis_parca_test.py"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-gecmis-")).resolve()
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
(G / "ev/kayit").mkdir(parents=True)
P = G / "kok/proje"
P.mkdir(parents=True)
s = importlib.util.spec_from_file_location("kopru", Path(__file__).resolve().parents[1] / "atolye_kopru.py")
k = importlib.util.module_from_spec(s)
s.loader.exec_module(k)


def ac(liste):
    """Toplanan dosya olaylarını tek tek hallerine açar (uygulamanın yaptığı gibi)."""
    out = []
    for e in liste:
        if e["ev"] != "dosyalar":
            out.append(e)
            continue
        for d in e["liste"]:
            out.append({"ev": "dosya", "yol": d[0] if len(d) == 3 else e["kok"] + d[0], "eylem": d[1],
                        "goreli": d[2] if len(d) == 3 else d[0]})
    return out


def imza(e):
    return (e["ev"], e.get("aid") or e.get("anahtar") or e.get("yol") or (e.get("metin") or "")[:20])


async def ana():
    kp = k.Kopru(0)
    o = k.ClaudeOturum(kp, {"id": "abc123abc123", "ajan": "claude", "cwd": str(P), "baslik": "x", "mod": "otomatik"})
    kp.oturumlar[o.id] = o
    giden = []
    kp.yayinla = giden.append
    hepsi = []

    def yay(e):
        hepsi.append(e)
        o.yay(e)

    async def iste(**m):
        return await kp.istek(None, {"oturum": o.id, **m})

    bos = await iste(op="gecmis", parca=True)
    assert bos["olaylar"] == [] and bos["son"] == 0 and bos["eski"] is False, bos

    for t in range(40):
        yay({"ev": "kullanici", "metin": f"iş {t} ğüş", "ekler": []})
        for a in range(6):
            yay({"ev": "arac", "aid": f"{t}-{a}", "ad": "Edit", "ozet": "x", "girdi": json.dumps({"file_path": f"{P}/lib/{t}.dart", "y": "ş" * 2500})})
            yay({"ev": "arac_sonuc", "aid": f"{t}-{a}", "cikti": "ç" * 3000})
        if t == 20:
            for i in range(3000):
                yay({"ev": "dosya", "yol": f"{P}/kopya/{i}.txt", "goreli": f"kopya/{i}.txt", "eylem": "yeni"})
        yay({"ev": "dosya", "yol": f"{P}/lib/{t}.dart", "goreli": f"lib/{t}.dart", "eylem": "degisti"})
        yay({"ev": "dosya", "yol": f"/baska/{t}.dart", "goreli": f"/baska/{t}.dart", "eylem": "degisti"})
        yay({"ev": "metin", "anahtar": f"m{t}", "metin": "tamam " * 40})
        yay({"ev": "bitti"})
    yay({"ev": "teslim", "id": "T1", "ad": "a.apk", "boyut": 5})
    dosya = G / "ev/kayit" / f"{o.id}.jsonl"
    assert giden[-1]["kayit_sonu"] == dosya.stat().st_size, "canlı olay kaydın neresinde olduğunu söyler"
    assert "kayit_sonu" not in dosya.read_text()

    r = await iste(op="gecmis", parca=True)
    boy = len(json.dumps(r, ensure_ascii=False).encode())
    assert boy < 200_000 and r["eski"] and not r["devam"] and r["son"] == dosya.stat().st_size, (boy, r["bas"])
    assert r["olaylar"][0]["ev"] == "kullanici", "bölüm turun başında başlar"
    # Eskiler: hepsi bir kez, sırasıyla.
    parcalar, istek, bas = [r["olaylar"]], 1, r["bas"]
    while bas:
        e = await iste(op="gecmis", parca=True, once=bas)
        assert e["bas"] < bas and e["olaylar"]
        assert len(json.dumps(e, ensure_ascii=False).encode()) < 400_000
        parcalar.insert(0, e["olaylar"])
        bas, istek = e["bas"], istek + 1
        assert e["eski"] == (bas > 0)
    alinan = ac([e for p in parcalar for e in p])
    assert [imza(e) for e in alinan] == [imza(e) for e in hepsi], (len(alinan), len(hepsi))
    assert [e for e in alinan if e["ev"] == "dosya"] == [e for e in hepsi if e["ev"] == "dosya"]
    assert istek < 20, istek

    # Kısaltılan içerik istenince tam gelir; en sondaki adımlar zaten tam.
    kisa = [e for e in r["olaylar"] if "kisa" in e]
    assert kisa and all(len(e.get("girdi") or e.get("cikti")) == k.GECMIS_KISA for e in kisa)
    assert "kisa" not in [e for e in r["olaylar"] if e["ev"] == "arac_sonuc"][-1]
    t = (await iste(op="gecmis_tam", yerler=[kisa[0]["kisa"], 7, -1, 10**9, "x"]))["olaylar"]
    assert list(t) == [str(kisa[0]["kisa"])] and t[str(kisa[0]["kisa"])]["aid"] == kisa[0]["aid"]
    assert len(t[str(kisa[0]["kisa"])].get("girdi") or t[str(kisa[0]["kisa"])]["cikti"]) > 2000

    # Bilinen yerden sonrası.
    son = r["son"]
    d = await iste(op="gecmis", parca=True, sonra=son)
    assert d["devam"] and d["olaylar"] == [] and d["son"] == son
    yay({"ev": "kullanici", "metin": "yeni", "ekler": []})
    yay({"ev": "metin", "anahtar": "son", "metin": "bitti"})
    d = await iste(op="gecmis", parca=True, sonra=son)
    assert d["devam"] and [e["ev"] for e in d["olaylar"]] == ["kullanici", "metin"], d
    for kotu in (son + 3, d["son"] + 100, -5):
        assert not (await iste(op="gecmis", parca=True, sonra=kotu))["devam"], "yer tutmuyorsa baştan"
    assert not (await iste(op="gecmis", parca=True, sonra=0))["devam"], "arada çok şey varsa baştan"

    # Bölümden eskide kalmış, hâlâ bekleyen onay da gelir.
    o.onaylar["R1"] = {}
    kp.acik_onaylar[(o.id, "R1")] = {"ev": "onay", "rid": "R1", "arac": "Bash"}
    d = await iste(op="gecmis", parca=True)
    assert d["bekleyen"] == ["R1"] and d["olaylar"][-1]["rid"] == "R1"

    # Kayıt okunurken gelen onay canlı gider; bölüme de eklenirse kartı iki kez çıkardı.
    asil = kp.gecmis_parcasi

    def araya(*a):
        r = asil(*a)
        o.onaylar["R2"] = {}
        kp.acik_onaylar[(o.id, "R2")] = {"ev": "onay", "rid": "R2", "arac": "Bash"}
        return r
    kp.gecmis_parcasi = araya
    d = await iste(op="gecmis", parca=True)
    kp.gecmis_parcasi = asil
    assert "R2" in d["bekleyen"] and [e["rid"] for e in d["olaylar"] if e["ev"] == "onay"] == ["R1"], d["olaylar"][-2:]
    del o.onaylar["R2"], kp.acik_onaylar[(o.id, "R2")]

    # Sağ paneldeki listeler sohbetin tamamından.
    L = ac((await iste(op="sohbet_dosyalari"))["olaylar"])
    assert len(L) == 1000 and L[-1]["ev"] == "teslim" and L[-2]["yol"] == "/baska/39.dart", L[-3:]
    assert len({e.get("yol") or e["id"] for e in L}) == len(L)

    assert (await iste(op="sohbette_yol", goreli="lib/3.dart"))["yol"] == f"{P}/lib/3.dart"
    assert (await iste(op="sohbette_yol", goreli="lib/yok.dart"))["yol"] is None
    assert (await iste(op="sohbette_yol", goreli="ib/3.dart"))["yol"] is None

    # Tur başları: uygulama sakladığı bölümü bunlardan böler, yerleri geçerli imleçtir.
    d = await iste(op="gecmis", parca=True)
    ham = dosya.read_bytes()
    assert d["turlar"] and all(d["olaylar"][i]["ev"] == "kullanici" and json.loads(
        ham[y:ham.index(b"\n", y)])["ev"] == "kullanici" for i, y in d["turlar"]), d["turlar"]
    assert [y for _, y in d["turlar"]] == sorted(y for _, y in d["turlar"])

    # Eski uygulama: eskisi gibi son 2000 olay, tam içerikle.
    e = (await iste(op="gecmis"))
    assert len(e["olaylar"]) == 2000 and "son" not in e and e["olaylar"][-1]["anahtar"] == "son"
    assert not any("kisa" in x for x in e["olaylar"])

    # Bozuk satır ve blok sınırından uzun satır.
    with open(dosya, "ab") as f:
        f.write(b"{bozuk\n" + json.dumps({"ev": "metin", "anahtar": "uzun", "metin": "u" * 700_000}).encode() + b"\n\n")
    d = await iste(op="gecmis", parca=True)
    assert len(d["olaylar"][-2]["metin"]) == 700_000, "uzun satır bölünmeden gelir"
    assert kp.gecmis(o.id, 2)[-1]["anahtar"] == "uzun"


asyncio.run(ana())
print("✓ parça parça geçmiş testi geçti")
