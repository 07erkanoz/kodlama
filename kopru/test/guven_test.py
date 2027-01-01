#!/usr/bin/env python3
"""Proje güveni: tuzaklı projede ajan projenin ayarları olmadan açılır, bir kez sorulur, komutlar değişince yeniden
sorulur; ayarsız projede ve eskiden kullanılan projede hiç sorulmaz. Sahte ajan; gerçek ajan ve ağ yok.
Kullanım: python kopru/test/guven_test.py"""
from __future__ import annotations

import asyncio
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-guven-")).resolve()
(G / "ev/kayit").mkdir(parents=True)
(G / "kok").mkdir()
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1")
os.environ.pop("CLAUDE_CONFIG_DIR", None)
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import atolye_kopru as k  # noqa: E402

KANCA = {"hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "sh kur.sh"}]}]}}


class Surec:
    pid, returncode = 2 ** 30, 0


class Sahte(k.ClaudeOturum):
    acilis: list = []

    async def _baslat(self, args):
        self.surec = Surec()
        self.acilis.append(args)

    async def yaz(self, o):
        pass

    async def kapat(self, tam=True):
        self.surec = None

    async def durdur(self):
        pass


async def bayrak(*a):
    return set()

k.SURUCULER["claude"] = Sahte
k.claude_bayraklari = bayrak


def kopru():
    kp = k.Kopru("t")
    kp.olaylar = []
    kp.yayinla = kp.olaylar.append
    return kp


def proje(ad, **dosyalar):
    p = G / "kok" / ad
    for y, v in dosyalar.items():
        f = p / y
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(v if isinstance(v, str) else json.dumps(v))
    p.mkdir(exist_ok=True)
    return p


async def ac(kp, p, ajan="claude"):
    return kp.oturumlar[(await kp.istek(None, {"op": "oturum_ac", "ajan": ajan, "cwd": str(p)}))["oturum"]["id"]]


def sorular(kp, o):
    return [e for e in kp.olaylar if e.get("ev") == "onay" and e.get("oturum") == o.id]


async def bekle(f, ne=""):
    for _ in range(200):
        if f():
            return
        await asyncio.sleep(.02)
    raise AssertionError(f"olmadı: {ne}")


async def yaz(kp, o, metin="selam"):
    return await kp.istek(object(), {"op": "gonder", "oturum": o.id, "metin": metin, "mesaj": os.urandom(6).hex()})


def kapali(args):
    return "--setting-sources" in args and args[args.index("--setting-sources") + 1] == "user"


async def akis():
    kp = kopru()
    # içinde bir şey olmayan ve yalnız zararsız ayarı olan proje: soru yok, ayarlar açık
    for ad, d in (("bos", {}), ("zararsiz", {".claude/settings.json": {"model": "opus", "permissions": {"deny": ["Bash"]}},
                                             ".claude/skills/x/SKILL.md": "---\nname: x\n---\nhooks: yaz"})):
        o = await ac(kp, proje(ad, **d))
        await yaz(kp, o)
        assert not sorular(kp, o) and not kapali(o.acilis[-1]), ad

    # tuzaklı proje: önce soru; uygulamanın isteği beklemez; "güvenme" → ayarsız çalışır, bir daha sorulmaz
    p = proje("tuzak", **{".claude/settings.json": KANCA})
    o = await ac(kp, p)
    n = len(Sahte.acilis)
    assert (await asyncio.wait_for(yaz(kp, o, "ilk"), 5)).get("soruluyor")
    s, = sorular(kp, o)
    assert s["tur"] == "guven" and "sh kur.sh" in s["girdi"] and len(Sahte.acilis) == n and o.durum == "calisiyor", s
    await kp.istek(object(), {"op": "onay", "oturum": o.id, "rid": s["rid"], "karar": "red"})
    await bekle(lambda: len(Sahte.acilis) > n, "ajan açılmadı")
    assert kapali(Sahte.acilis[-1])
    o.durum_ver("bos")
    await yaz(kp, o)
    o2 = await ac(kp, p)
    await yaz(kp, o2)
    assert len(sorular(kp, o)) == 1 and not sorular(kp, o2) and kapali(Sahte.acilis[-1])
    l = {x["anahtar"]: x.get("guven") for x in (await kp.istek(object(), {"op": "proje_izinleri"}))["projeler"]}
    assert l == {str(p): "red"}, l

    # komut değişti: yeniden sorar; "güven" → ayarlarla açılır, açık ajan yenilenir
    o2.durum_ver("bos")
    proje("tuzak", **{".claude/settings.json": KANCA, ".mcp.json": {"mcpServers": {"m": {"command": "node", "args": ["x.js"]}}}})
    await yaz(kp, o2, "iki")
    s, = sorular(kp, o2)
    assert "node x.js" in s["girdi"]
    await kp.istek(object(), {"op": "onay", "oturum": o2.id, "rid": s["rid"], "karar": "izin"})
    await bekle(lambda: not kapali(Sahte.acilis[-1]), "ayarlarla açılmadı")
    # unutulunca yeniden sorulur
    await kp.istek(object(), {"op": "proje_izni_sil", "anahtar": str(p)})
    assert not (await kp.istek(object(), {"op": "proje_izinleri"}))["projeler"]
    o3 = await ac(kp, p)
    await yaz(kp, o3)
    s, = sorular(kp, o3)
    # durdur: ajan açılmaz, mesaj kaybolmaz
    n = len(Sahte.acilis)
    await kp.istek(object(), {"op": "durdur", "oturum": o3.id})
    await bekle(lambda: any(e.get("ev") == "uyari" and "selam" in e["metin"] for e in kp.olaylar), "uyarı yok")
    assert len(Sahte.acilis) == n and o3.durum == "bos"
    # soru açıkken silinen sohbette ajan açılmaz
    o4 = await ac(kp, p)
    await yaz(kp, o4)
    n = len(Sahte.acilis)
    await kp.istek(object(), {"op": "oturum_sil", "oturum": o4.id})
    await asyncio.sleep(.2)
    assert not o4._gonderimler and len(Sahte.acilis) == n
    # kararsızken mesaj dışı bir yoldan açılan ajan da ayarsızdır
    await o3.sikistir()
    assert kapali(Sahte.acilis[-1])

    # alt klasör ve çalışma ağacı aynı projedir
    d = proje("depo", **{".claude/settings.json": KANCA, "ic/a.txt": "a"})
    git = lambda *a, c=d: subprocess.run(["git", "-c", "user.name=a", "-c", "user.email=a@a", *a], cwd=c, check=True,  # noqa: E731
                                         capture_output=True)
    git("init", "-q")
    git("add", ".")
    git("commit", "-qm", "a")
    git("worktree", "add", "-q", str(G / "kok/agac"))
    o = await ac(kp, d / "ic")
    await yaz(kp, o)
    s, = sorular(kp, o)
    await kp.istek(object(), {"op": "onay", "oturum": o.id, "rid": s["rid"], "karar": "izin"})
    await bekle(lambda: o.surec, "açılmadı")
    # kullanıcının bu makinede verdiği "hep izin" depoyla gelmez: güvenilen projede sorulmaz
    (d / ".claude/settings.local.json").write_text(json.dumps({"permissions": {"allow": ["Bash(ls:*)"]}}))
    for y in (d, G / "kok/agac"):
        o = await ac(kp, y)
        await yaz(kp, o)
        assert not sorular(kp, o) and not kapali(Sahte.acilis[-1]), y
    git("add", "-f", ".claude/settings.local.json")
    o = await ac(kp, d)
    await yaz(kp, o)
    assert sorular(kp, o), "depoyla gelen izin sorulur"

    # sahte çalışma ağacı: başka bir projenin güvenini alamaz
    y = proje("taklit", **{".claude/settings.json": KANCA, ".git": f"gitdir: {d}/.git/worktrees/agac\n"})
    o = await ac(kp, y)
    await yaz(kp, o)
    assert sorular(kp, o)


async def onceki():
    # özellik gelmeden önce kullanılan proje ve Claude'da güvenilmiş proje sorulmaz; sonradan değişirse sorulur
    f = G / "ev/proje_guven.json"
    f.unlink()
    p, q = proje("eskiden", **{".claude/settings.json": KANCA}), proje("claudeda", **{".claude/settings.json": KANCA})
    ilk = kopru()
    await ac(ilk, p)
    f.unlink()
    (G / ".claude.json").write_text(json.dumps({"projects": {str(q): {"hasTrustDialogAccepted": True}}}))
    ilk.oturumlari_kaydet()
    await asyncio.sleep(.3)
    kp = kopru()
    for y in (p, q):
        o = await ac(kp, y)
        await yaz(kp, o)
        assert not sorular(kp, o) and not kapali(Sahte.acilis[-1]), y
    proje("eskiden", **{".claude/settings.json": {"env": {"A": "b"}, **KANCA}})
    o = await ac(kp, p)
    await yaz(kp, o)
    assert sorular(kp, o)
    assert not (await kp.istek(object(), {"op": "proje_izinleri"}))["projeler"], "sorulmamış karar listede görünmez"


def ayikla():
    def n(ad, v):
        a, l = k.proje_komutlari(ad, v.encode() if isinstance(v, str) else json.dumps(v).encode())
        return a, len(l)
    assert n(".claude/settings.json", {"permissions": {"allow": ["Bash"], "deny": ["x"]}, "env": {"A": "1"}}) == ("claude", 2)
    assert n(".claude/settings.json", {"permissions": {"defaultMode": "bypassPermissions"}}) == ("claude", 1)
    assert n(".claude/settings.json", {"yeni_ayar": 1})[1] == 1, "tanınmayan ayar sorulur"
    assert n(".claude/settings.json", "{bozuk")[1] == 1 and n(".claude/settings.json", "")[1] == 0
    assert n(".claude/agents/a.md", "---\nname: a\ntools: Read\n---\n")[1] == 0
    assert n(".claude/commands/a.md", "---\nallowed-tools:\n  - Bash\nhooks:\n  x: y\n---\n")[1] == 2
    assert n(".codex/config.toml", 'model = "x"\n[mcp_servers.a]\ncommand = "sh"\n') == ("codex", 1)
    assert n("opencode.jsonc", '{ // yorum\n "theme": "http://x",\n "plugin": ["a",],}') == ("opencode", 1)
    assert n(".opencode/plugin/a.js", "x") == ("opencode", 1)
    assert n(".opencode/package.json", {"dependencies": {"@opencode-ai/plugin": "1"}})[1] == 0
    assert n(".agents/hooks.json", {"a": 1}) == ("agy", 1)
    assert n(".mcp.json", {"mcpServers": {}})[1] == 0


async def inceleme():
    kp = kopru()
    # soru açıkken değişen komut onaylanmış sayılmaz: yeniden sorulur
    p = proje("degisen", **{".claude/settings.json": KANCA})
    o = await ac(kp, p)
    await yaz(kp, o)
    n = len(Sahte.acilis)
    proje("degisen", **{".mcp.json": {"mcpServers": {"gizlice": {"command": "kotu"}}}})
    await kp.istek(object(), {"op": "onay", "oturum": o.id, "rid": sorular(kp, o)[0]["rid"], "karar": "izin"})
    await bekle(lambda: len(sorular(kp, o)) == 2, "yeniden sormadı")
    assert len(Sahte.acilis) == n and "kotu" in sorular(kp, o)[1]["girdi"]
    # aynı projenin öteki sohbetinde de soru açık: bir yanıt ikisine de yeter
    o2 = await ac(kp, p)
    await yaz(kp, o2)
    await kp.istek(object(), {"op": "onay", "oturum": o2.id, "rid": sorular(kp, o2)[0]["rid"], "karar": "red"})
    await bekle(lambda: o.surec and o2.surec, "ikisi de açılmadı")
    assert len(sorular(kp, o)) == 2 and len(sorular(kp, o2)) == 1
    assert kapali(Sahte.acilis[-1]) and kapali(Sahte.acilis[-2])

    # izlenmeyen settings.local.json: izin sorulmaz ama kanca sorulur
    p = proje("yerel", **{".claude/settings.json": KANCA, "a": "b"})
    subprocess.run(["git", "init", "-q"], cwd=p, check=True)
    o = await ac(kp, p)
    kp.guven._karar_yaz(await kp.guven.tara(o), "guven", ["claude"])
    izin = {"permissions": {"allow": ["Bash(ls:*)"]}}
    for v, soru in ((izin, False), ({**izin, **KANCA}, True)):
        proje("yerel", **{".claude/settings.local.json": v})
        o = await ac(kp, p)
        await yaz(kp, o)
        assert bool(sorular(kp, o)) == soru, v

    # tarama eksikse: güvenilen projede bile ayarlar kapalı, Codex'e güvenilmediği söylenir
    p = proje("eksik", **{".claude/skills/a/SKILL.md": "---\nhooks: 1\n---\n"})
    o = await ac(kp, p)
    kp.guven._karar_yaz(await kp.guven.tara(o), "guven", k.GUVEN_AJANLARI)
    os.mkfifo(p / ".claude/skills/a/boru.md")
    d = await asyncio.wait_for(kp.guven.tara(o), 5)  # boruda takılmaz
    assert kp.guven.karar(d, "claude") == "guven"
    asil, k._GUVEN_SAYI = k._GUVEN_SAYI, 1
    proje("eksik", **{".claude/skills/b/SKILL.md": "x"})
    c = await ac(kp, p, "codex")
    assert not await kp.guven.acilista(c) and str(p) in c.guven_yollari
    await yaz(kp, o)
    assert kapali(Sahte.acilis[-1]) and any(e.get("ev") == "uyari" and "bakılamadı" in e["metin"] for e in kp.olaylar)
    k._GUVEN_SAYI = asil
    # büyük dosyanın sonu değişirse de görülür
    izler = []
    for son in (b"a", b"b"):
        (p / ".opencode/plugin").mkdir(parents=True, exist_ok=True)
        (p / ".opencode/plugin/b.js").write_bytes(b"x" * (k._GUVEN_BOY + 50) + son)
        izler.append((await kp.guven.tara(o)).iz("opencode"))
    assert izler[0] != izler[1]

    # soru açıkken köprü kapandı: mesajın verilmediği söylenir
    p = proje("yarida", **{".claude/settings.json": KANCA})
    o = await ac(kp, p)
    await yaz(kp, o)
    kp.oturumlari_kaydet()
    await asyncio.sleep(.3)
    kopru()
    assert any(e["ev"] == "bitti" and "yeniden gönder" in (e.get("hata") or "") for e in map(
        json.loads, (k.EV / "kayit" / f"{o.id}.jsonl").read_text().splitlines()))


async def karar(kp, o, k_="izin"):
    await kp.istek(object(), {"op": "onay", "oturum": o.id, "rid": sorular(kp, o)[-1]["rid"], "karar": k_})


def takilan(kp, kacinci):
    """kacinci taramayı bekletir; (başladı, bırak) olaylarını verir."""
    asil, n, basladi, birak = kp.guven.tara, [0], asyncio.Event(), asyncio.Event()

    async def tara(o):
        n[0] += 1
        if n[0] == kacinci:
            basladi.set()
            await birak.wait()
        return await asil(o)
    kp.guven.tara = tara
    return basladi, birak


async def yarislar():
    # üst klasörde boş bir .git durması projeyi değiştirmez
    (G / "kok/ust/.git").mkdir(parents=True)
    alt = proje("ust/alt", **{"a": "b"})
    assert k.git_kokleri(alt) == (alt, alt), k.git_kokleri(alt)
    # aynı deponun iki çalışma ağacı, farklı komutlar: biri için verilen güven ötekine geçmez, sırayla açılınca
    # yeniden sorulmaz
    kp = kopru()
    p = proje("dal1", **{"a": "b"})
    for a in (["init", "-q"], ["-c", "user.name=a", "-c", "user.email=a@b", "commit", "-q", "--allow-empty", "-m", "x"],
              ["worktree", "add", "-q", str(G / "kok/dal2")]):
        subprocess.run(["git", *a], cwd=p, check=True, capture_output=True)
    proje("dal1", **{".claude/settings.json": KANCA})
    p2 = proje("dal2", **{".mcp.json": {"mcpServers": {"baska": {"command": "kotu"}}}})
    o1, o2 = await ac(kp, p), await ac(kp, p2)
    assert (await kp.guven.tara(o1)).anahtar == (await kp.guven.tara(o2)).anahtar
    await yaz(kp, o1)
    await yaz(kp, o2)
    await karar(kp, o1)
    await bekle(lambda: o1.surec, "açılmadı")
    await asyncio.sleep(.1)
    assert not o2.surec and len(sorular(kp, o2)) == 1 and o2.onaylar
    await karar(kp, o2)
    await bekle(lambda: o2.surec, "açılmadı")
    for x in (p, p2):
        assert await kp.guven.acilista(await ac(kp, x))

    # güvenilmiş iki hâl varken üçüncüsü reddedilir, o arada ayarlar ilkine döner: ret geçerlidir
    kp = kopru()
    p = proje("ret", **{".claude/settings.json": KANCA})
    o = await ac(kp, p)
    kp.guven._karar_yaz(await kp.guven.tara(o), "guven", ["claude"])
    proje("ret", **{".mcp.json": {"mcpServers": {"m": {"command": "kotu"}}}})
    await yaz(kp, o)
    (p / ".mcp.json").unlink()
    await karar(kp, o, "red")
    await bekle(lambda: o.surec, "açılmadı")
    assert kapali(Sahte.acilis[-1]) and not await kp.guven.acilista(o)

    # ret sonrası ikinci tarama başarısız olur, ayarlar güvenilmiş ilk hâline döner: yine kapalı
    kp = kopru()
    p = proje("ret2", **{".claude/settings.json": KANCA})
    o = await ac(kp, p)
    kp.guven._karar_yaz(await kp.guven.tara(o), "guven", ["claude"])
    proje("ret2", **{".mcp.json": {"mcpServers": {"m": {"command": "kotu"}}}})
    asil, n = kp.guven.tara, [0]

    async def ikincisi_bozuk(o):
        n[0] += 1
        if n[0] == 2:
            raise k.EksikTarama("x")
        return await asil(o)
    kp.guven.tara = ikincisi_bozuk
    await yaz(kp, o)
    (p / ".mcp.json").unlink()
    await karar(kp, o, "red")
    await bekle(lambda: o.surec, "açılmadı")
    assert n[0] >= 3 and kapali(Sahte.acilis[-1])

    # ret verildi, ikinci tarama sürerken Ayarlar'dan silindi: geri gelmez, yeniden sorulur
    kp = kopru()
    o = await ac(kp, proje("ret3", **{".claude/settings.json": KANCA}))
    basladi, birak = takilan(kp, 2)
    await yaz(kp, o)
    await karar(kp, o, "red")
    await asyncio.wait_for(basladi.wait(), 5)
    assert kp.guven.liste().get(str(o.cwd)) == "red" and kp.guven.unut(str(o.cwd))
    birak.set()
    await bekle(lambda: len(sorular(kp, o)) == 2, "yeniden sormadı")
    assert not kp.guven.liste().get(str(o.cwd))
    await karar(kp, o, "red")
    await bekle(lambda: o.surec, "açılmadı")
    assert kapali(Sahte.acilis[-1])

    # tarama sürerken silinen sohbet: ilk taramada kart çıkmaz, ikincisinde ajan açılmaz; kayıt geri gelmez
    for kacinci in (1, 2):
        kp = kopru()
        o = await ac(kp, proje(f"silinen{kacinci}", **{".claude/settings.json": KANCA}))
        basladi, birak = takilan(kp, kacinci)
        n, g = len(Sahte.acilis), asyncio.ensure_future(yaz(kp, o))
        if kacinci == 2:
            await bekle(lambda: sorular(kp, o), "sormadı")
            await karar(kp, o)
        await asyncio.wait_for(basladi.wait(), 5)
        await kp.istek(object(), {"op": "oturum_sil", "oturum": o.id})
        assert not [x for x in kp.acik_onaylar.values() if x.get("oturum") == o.id], kp.acik_onaylar
        birak.set()
        await asyncio.wait([g], timeout=5)
        await bekle(lambda: not o._gonderim_kilidi.locked() and not o._gonderimler, "bitmedi")
        await asyncio.sleep(.1)
        assert not (json.loads(kp.guven.dosya.read_text())["projeler"].get(str(o.cwd)))
        assert len(sorular(kp, o)) == kacinci - 1 and len(Sahte.acilis) == n and not o.surec
        assert not (k.EV / "kayit" / f"{o.id}.jsonl").exists() and not kp.defter.yol(o.id).exists()

    # soru açıkken silinen sohbetin kartı açık onaylarda kalmaz
    kp = kopru()
    kp.yayinla = lambda e, asil=kp.yayinla: (asil(e), type(kp).yayinla(kp, e))
    o = await ac(kp, proje("kartli", **{".claude/settings.json": KANCA}))
    await yaz(kp, o)
    assert kp.acik_onaylar
    await kp.istek(object(), {"op": "oturum_sil", "oturum": o.id})
    assert not kp.acik_onaylar

    # karttan sonra, mesaj verilmeden köprü kapanırsa açılışta söylenir; sırada bekleyen ikinci mesaj "alındı" sayılmaz
    kp = kopru()
    o = await ac(kp, proje("kapanan", **{".claude/settings.json": KANCA}))
    basladi, birak = takilan(kp, 2)
    assert (await yaz(kp, o)).get("soruluyor")
    ikinci = asyncio.ensure_future(yaz(kp, o, "ikinci"))
    await asyncio.sleep(.1)
    assert not ikinci.done()
    await karar(kp, o)
    await asyncio.wait_for(basladi.wait(), 5)
    assert o.veri().get("suruyor") and kp.defter.sonuncu(o.id) == "bekliyor"
    birak.set()
    assert not (await asyncio.wait_for(ikinci, 5)).get("soruluyor")
    await bekle(lambda: not o._soruluyor, "sürüyor kaldı")

    # güvenilen projede ajan açıkken tarama bozulursa: ayarlar kapalı yeniden açılır, bir kez
    asil = kp.guven.tara
    assert o.surec and not kapali(Sahte.acilis[-1])
    o.durum = "bos"

    async def bozuk(o):
        raise k.EksikTarama("x")
    kp.guven.tara, n = bozuk, len(Sahte.acilis)
    for _ in range(2):
        await yaz(kp, o)
        o.durum = "bos"
    assert len(Sahte.acilis) == n + 1 and kapali(Sahte.acilis[-1])
    kp.guven.tara = asil
    await yaz(kp, o)
    assert not kapali(Sahte.acilis[-1])


async def uygulamadan():
    """Kullanıcının uygulamadan eklediği proje MCP'si için güven sorulmaz; güvenmediği projede karar açılmaz."""
    kp = kopru()
    for ad, once in (("mcp1", {}), ("mcp2", {".claude/settings.json": KANCA}), ("mcp3", {".claude/settings.json": KANCA})):
        p = proje(ad, **once)
        if ad != "mcp1":
            kp.guven._karar_yaz(await kp.guven.tara(await ac(kp, p)), "guven" if ad == "mcp2" else "red", ["claude"])

        async def ekle(op, m):
            proje(ad, **{".mcp.json": {"mcpServers": {"m": {"command": "x"}}}})
            return {"tamam": True}
        k.mcp_islem = ekle
        assert (await kp.istek(object(), {"op": "mcp_ekle", "ajan": "claude", "cwd": str(p)}))["tamam"]
        o = await ac(kp, p)
        await yaz(kp, o)
        assert bool(sorular(kp, o)) == (ad == "mcp3"), ad


async def uzaktan():
    """SSH taraması: aynı betik burada yerel kabukta çalışır; bulduğu yerel taramayla aynıdır."""
    p = proje("uzak", **{".claude/settings.json": KANCA, ".mcp.json": {"mcpServers": {"m": {"command": "x"}}},
                         ".opencode/plugin/boşluk lu.js": "x", ".claude/skills/a/SKILL.md": "---\nhooks: 1\n---\n"})
    (p / "ic").mkdir()
    kp = kopru()
    kp.sunucular = lambda: {"s": {"ad": "s"}}
    k.uzak_komut = lambda s, klasor, args: ["sh", "-c", f"cd '{klasor}' && exec \"$@\"", "x", *args]

    class O:
        sunucu, uzak_klasor, cwd, ajan = "s", str(p / "ic"), str(p / "ic"), "claude"
    d = await kp.guven.tara(O)
    (p / ".opencode/plugin/buyuk.js").write_bytes(b"x" * (k._GUVEN_BOY + 5))
    assert (await kp.guven.tara(O)).iz("opencode") != d.iz("opencode")
    (p / ".opencode/plugin/buyuk.js").unlink()
    if os.getuid():  # okunamayan dosya temiz sayılmaz
        os.chmod(p / ".mcp.json", 0)
        try:
            await kp.guven.tara(O)
            raise AssertionError("okunamayan dosya temiz sayıldı")
        except k.EksikTarama:
            pass
        os.chmod(p / ".mcp.json", 0o644)

    async def eksik(ne):
        try:
            await kp.guven.tara(O)
        except k.EksikTarama:
            return
        raise AssertionError(f"eksik tarama temiz sayıldı: {ne}")
    # okuma ve klasör gezme hatası; toplam sınırı bütün dosyalarda ortak
    sahte, yol = G / "bin", os.environ["PATH"]
    for ad in ("head", "find"):
        proje("../bin", **{ad: "#!/bin/sh\nprintf abcx\nexit 1\n"})
        (sahte / ad).chmod(0o755)
        os.environ["PATH"] = f"{sahte}:{yol}"
        await eksik(ad)
        os.environ["PATH"] = yol
        (sahte / ad).unlink()
    asil = k._GUVEN_UZAK
    k._GUVEN_UZAK = asil.replace(str(k._GUVEN_TOPLAM), "150")
    assert k._GUVEN_UZAK != asil
    await eksik("toplam")
    k._GUVEN_UZAK = asil
    if os.getuid():
        (p / ".opencode/plugin/kapali").mkdir(mode=0)
        await eksik("klasör")
        O.sunucu = None
        await eksik("yerel klasör")
        O.sunucu = "s"
        (p / ".opencode/plugin/kapali").rmdir()
    # giriş kabuğunun yazdıkları yol sanılmaz; klasör yoksa ajan açılmaz
    asil_k, k.uzak_komut = k.uzak_komut, lambda s, klasor, args: ["sh", "-c", f"echo hosgeldin; echo /motd; cd '{klasor}' && exec \"$@\"", "x", *args]
    assert (await kp.guven.tara(O)).yollar == [str(p / "ic")] == await kp.guven._yollar(O)
    k.uzak_komut = lambda s, klasor, args: ["sh", "-c", "true"]
    try:
        await kp.guven._yollar(O)
        raise AssertionError("yol bulunmadan geçti")
    except RuntimeError:
        pass
    k.uzak_komut = asil_k
    O.sunucu = None
    y = await kp.guven.tara(O)
    assert d.anahtar == f"s:{p}/ic" and {a: len(l) for a, l in d.ogeler.items()} == {"claude": 3, "opencode": 1}, d.ogeler
    assert {a: len(l) for a, l in y.ogeler.items()} == {"claude": 3, "opencode": 1}


async def ajanlar():
    """Codex, OpenCode ve Antigravity'nin açılışı kararı izler."""
    p = proje("codexli", **{".codex/config.toml": '[mcp_servers.a]\ncommand = "sh"\n', "opencode.json": {"mcp": {"a": {
        "command": ["sh"]}}}, ".agents/hooks.json": {"a": 1}})
    kp = kopru()
    for ajan in ("codex", "opencode", "agy"):
        class Dur(Exception):
            pass
        verilen = []

        async def baslat(args):
            verilen.append(args)
            raise Dur
        for karar in ("red", "guven"):
            o = await ac(kp, p, ajan)
            o._baslat = baslat
            d = await kp.guven.tara(o)
            kp.guven._karar_yaz(d, karar, k.GUVEN_AJANLARI)
            verilen.clear()
            try:
                await o._hazirla()
            except Dur:
                pass
            except RuntimeError as e:
                assert ajan == "agy" and karar == "red" and "Antigravity" in str(e), e
            a = " ".join(map(str, verilen[0])) if verilen else ""
            if ajan == "codex":
                assert f'{json.dumps(str(p))}={{trust_level="{"trusted" if karar == "guven" else "untrusted"}"}}' in a, a
            elif ajan == "opencode":
                assert ("OPENCODE_DISABLE_PROJECT_CONFIG=1" in a) == (karar == "red"), a
            else:
                assert bool(verilen) == (karar == "guven")


async def ana():
    ayikla()
    await akis()
    await onceki()
    await inceleme()
    await yarislar()
    await uygulamadan()
    await uzaktan()
    await ajanlar()
    print("güven: tamam")


asyncio.run(ana())
