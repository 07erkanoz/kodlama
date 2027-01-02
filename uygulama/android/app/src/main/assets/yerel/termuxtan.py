"""Termux'taki Atölye'den geçiş: projeler, sohbetler, ayarlar ve girişler bu Linux'a gelir ("atolye" kullanıcısı olarak).

Bir kapı açar ve numarasını yazar ("@@kapi N"); anahtar ilk satırda stdin'den gelir. Termux'taki termuxtan_gonder.sh oraya
bağlanıp arşivi akıtır. Arşiv tam gelince "@@geldi" yazılır ve stdin'den bir satır beklenir: o arada köprü kapatılır. Burada
olan hiçbir şeyin üstüne yazılmaz; yeniden çalıştırmak güvenlidir, gelmiş olan ikinci kez gelmez. Gelmiş bir sohbet Termux'ta
sürdürüldüyse devamı gelir; iki yanda da sürdürüldüyse gelen, yanına ikinci bir sohbet olarak konur.
"termuxtan.py yedek KLASÖR": projelerin yedeğiyle gelen sohbetleri aynı kurallarla yerine koyar (yedek.sh geri);
"termuxtan.py opencode DOSYA": OpenCode veritabanının yedeğe girecek kopyası (yedek.sh al).
Çıkış: 3 bağlanan olmadı, 4 arşiv yarım, 5 yer yok, 6 Termux'ta bir ajan çalışıyor.
"""
import gzip
import json
import os
import re
import shutil
import socket
import sqlite3
import sys
import tarfile
import tempfile
import time
import zlib
from pathlib import Path

EV = Path.home()
A = EV / ".atolye"
IZ = A / "termuxtan.json"  # gelen projeler: {Termux'taki ad: buradaki ad}
ARA = A / "termuxtan-ara.json"  # taşınmak üzere olan proje: iki yazma arasında kapanırsa ikinci kez gelmesin
EKSIK = A / "termuxtan-eksik.json"  # Termux'ta okunamayan dosyalar: sonraki getirişte tamamlanır
DEGISEN = A / "termuxtan-degisen.json"  # geçmişi yerine konmuş ama listeye daha yazılmamış sohbetler
BEKLE = int(os.environ.get("ATOLYE_TASIMA_BEKLE", "60"))


def soyle(s):
    print(f"@@{s}", flush=True)


def oku(p, yoksa=None):
    try:
        return json.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return yoksa


def yaz(p, v):
    p.parent.mkdir(parents=True, exist_ok=True)
    g = p.with_name(p.name + ".tasima")
    g.write_text(json.dumps(v, ensure_ascii=False, indent=1), encoding="utf-8")
    g.replace(p)


class Akis:
    """Sıkıştırılmış akış; son okunanı da tutar: tarfile yarıda kesilen arşivi sessizce bitmiş sayar."""

    def __init__(self, f):
        self.g, self.son = gzip.GzipFile(fileobj=f), b""

    def read(self, n):
        b = self.g.read(n)
        self.son = (self.son + b)[-(1 << 20):]
        return b


def al(anahtar, gecici):
    """Arşivi [gecici] klasörüne açar. Dönen: Termux'un ev klasörü, orada okunamayan dosyalar."""
    with socket.create_server(("127.0.0.1", 0)) as s:
        soyle(f"kapi {s.getsockname()[1]}")
        son = time.monotonic() + BEKLE
        while True:  # kapıya başka bir uygulama da bağlanabilir: anahtarı bilmeyen atlanır
            s.settimeout(max(0.1, son - time.monotonic()))
            try:
                b, _ = s.accept()
            except TimeoutError:
                sys.exit(3)
            b.settimeout(120)
            f = b.makefile("rb", 1 << 20)
            try:
                if f.readline(200).decode("utf-8", "replace").strip() == anahtar:
                    break
            except OSError:
                pass
            b.close()
            if time.monotonic() > son:
                sys.exit(3)
    ev = f.readline(4096).decode().strip()
    kb = int(f.readline(40) or 0)
    if ev == "mesgul":
        sys.exit(6)
    if shutil.disk_usage(EV).free < (kb + 300 * 1024) * 1024:
        sys.exit(5)
    gelen = son = 0
    try:
        a = Akis(f)
        with tarfile.open(fileobj=a, mode="r|") as t:
            for u in t:
                if u.isdev():
                    continue
                parca = u.name.strip("/").split("/")
                if u.issym() and (len(parca) == 1 or parca[0] != "projeler" and len(parca) <= 3 and parca[:2] != [".claude", "skills"]):
                    continue  # ana klasörlerin yerine geçen bağ buradaki dosyalara çözülebilir
                if u.isdir():  # salt okunur klasörün (ör. Go modülleri) içi de açılabilsin
                    u.mode |= 0o700
                elif u.issym() and (u.linkname + "/").startswith(ev + "/"):
                    u.linkname = str(EV) + u.linkname[len(ev):]
                try:
                    t.extract(u, gecici, filter="tar")
                except (tarfile.FilterError, FileExistsError):  # klasörün dışını gösteren bağ
                    continue
                gelen += u.size
                if gelen - son > 4 << 20:
                    son = gelen
                    soyle(f"mb {gelen >> 20}")
        while a.read(1 << 16):
            pass
        if not a.son.endswith(b"ATOLYE-SON\n"):
            raise EOFError("sonu yok")
        eksik = []
        for s in a.son.rpartition(b"\0")[2].split(b"\n"):
            if s.startswith(b"ATOLYE-EKSIK "):  # tar ASCII dışındaki baytları \\303 gibi yazar
                eksik.append(os.fsdecode(re.sub(rb"\\([0-7]{3}|\\)", lambda m: b"\\" if m[1] == b"\\" else bytes([int(m[1], 8) & 255]), s[13:])))
                soyle("eksik " + eksik[-1].encode("utf-8", "replace").decode())
    except (OSError, EOFError, zlib.error, tarfile.TarError) as e:
        print(f"arşiv okunamadı: {e!r}", flush=True)
        sys.exit(4)
    return ev, eksik


def kopar(p):  # salt okunur klasörler de silinebilsin
    for k, _, _ in os.walk(p):
        os.chmod(k, os.stat(k).st_mode | 0o700)


def projeleri_koy(g):
    """Projeler yerine konur; burada aynı adda bir proje varsa gelen yanına "-termux" ile konur. Dönen: ad eşlemesi."""
    gelen = oku(IZ, {}) or {}
    (EV / "projeler").mkdir(exist_ok=True)
    kaynak = g / "projeler"
    for eski, ad in (oku(ARA, {}) or {}).items():  # yeri değişti ama yazılamadı
        if eski not in gelen and os.path.lexists(EV / "projeler" / ad):
            gelen[eski] = ad
            yaz(IZ, gelen)
    for yol in oku(EKSIK, []) or []:  # önceki getirişte okunamayanlar; burada olanın üstüne yazılmaz
        p = yol.split("/")
        if len(p) > 1 and p[0] == "projeler" and p[1] in gelen and ".." not in p and os.path.lexists(g / yol):
            birlestir(g / yol, EV.joinpath("projeler", gelen[p[1]], *p[2:]))
    for p in sorted(kaynak.iterdir()) if kaynak.is_dir() and not kaynak.is_symlink() else []:
        if p.name in gelen:
            continue
        ad, n = p.name, 1
        while os.path.lexists(EV / "projeler" / ad):
            ad = f"{p.name}-termux" + (f"-{n}" if n > 1 else "")
            n += 1
        yaz(ARA, {p.name: ad})
        os.rename(p, EV / "projeler" / ad)
        gelen[p.name] = ad
        yaz(IZ, gelen)
        soyle(f"proje {ad}")
    ARA.unlink(missing_ok=True)
    return gelen


def cevirici(eski_ev, adlar):
    """Metindeki Termux yollarını buradakilere çevirir; adı değişen projeninkini de."""
    evler = {eski_ev, eski_ev.replace("/data/data/", "/data/user/0/", 1)}
    on = "|".join(re.escape(x) for x in sorted(evler, key=len, reverse=True))
    desen = re.compile(rf"(?:{on})(?=[/\"'\\\s:,)\]]|$)")
    degisen = {a: b for a, b in adlar.items() if a != b}
    proje = re.compile("(" + re.escape(f"{EV}/projeler/") + ")(" + "|".join(re.escape(a) for a in sorted(degisen, key=len, reverse=True))
                       + r")(?=[/\"'\\\s:,)\]]|$)") if degisen else None
    usr = eski_ev.rsplit("/", 1)[0] + "/usr/"

    def cevir(s):
        s = desen.sub(lambda _: str(EV), s).replace(usr + "bin/", "/usr/bin/")
        return proje.sub(lambda m: m[1] + degisen[m[2]], s) if proje else s
    return cevir


def metni_cevir(p, cevir):
    if p.is_symlink() or not p.is_file():
        return
    try:
        s = p.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        return
    if (y := cevir(s)) != s:
        t = p.stat()
        p.write_text(y, encoding="utf-8")
        os.utime(p, (t.st_atime, t.st_mtime))


def veritabanini_cevir(p, cevir):
    try:
        v = sqlite3.connect(p)
        with v:
            v.create_function("cevir", 1, lambda s: cevir(s) if isinstance(s, str) else s, deterministic=True)
            for (t,) in v.execute("SELECT name FROM sqlite_master WHERE type='table' AND sql NOT LIKE 'CREATE VIRTUAL%' AND name NOT LIKE 'sqlite_%'").fetchall():
                for s in v.execute(f'PRAGMA table_info("{t}")').fetchall():
                    v.execute(f'UPDATE OR IGNORE "{t}" SET "{s[1]}" = cevir("{s[1]}") WHERE typeof("{s[1]}") = \'text\' AND "{s[1]}" != cevir("{s[1]}")')
        v.close()
    except sqlite3.Error as e:
        print(f"{p.name}: {e}", flush=True)


def opencode_kopyasi(h):
    """Yedek için: veritabanının girişleri olmayan, tutarlı bir kopyası."""
    h.parent.mkdir(parents=True)
    a, b = sqlite3.connect(EV / ".local/share/opencode/opencode.db", timeout=30), sqlite3.connect(h)
    a.backup(b)
    a.close()
    b.execute("PRAGMA journal_mode=DELETE")
    for (t,) in b.execute("SELECT name FROM sqlite_master WHERE type='table' AND sql NOT LIKE 'CREATE VIRTUAL%'").fetchall():
        if re.search("account|credential|auth|token|secret|share", t):
            b.execute(f'DELETE FROM "{t}"')
    b.commit()
    b.execute("VACUUM")
    b.close()


def opencode_koy(k, cevir):
    """[k] klasöründeki OpenCode sohbetleri; buradaki veritabanında olmayanlar ona eklenir."""
    h = EV / ".local/share/opencode"
    kv, hv = k / "opencode.db", h / "opencode.db"
    if not kv.is_file() or kv.is_symlink():
        return
    veritabanini_cevir(kv, cevir)
    if not hv.exists():
        for p in k.glob("opencode.db*"):
            birlestir(p, h / p.name)
        return
    try:
        v = sqlite3.connect(hv, timeout=30)
        try:
            v.execute("PRAGMA foreign_keys=OFF")
            v.execute("ATTACH ? AS g", (str(kv),))

            def sutunlar(s, t):
                return [x[1] for x in v.execute(f'PRAGMA {s}.table_info("{t}")')]
            with v:
                v.execute("CREATE TEMP TABLE yeni AS SELECT id FROM g.session WHERE id NOT IN (SELECT id FROM main.session)")
                for (t,) in v.execute("SELECT name FROM g.sqlite_master WHERE type='table' AND sql NOT LIKE 'CREATE VIRTUAL%'").fetchall():
                    s = sutunlar("g", t)
                    kosul = ("id IN (SELECT id FROM yeni)" if t == "session" else "1" if t.startswith("project") else
                             # iki yanda da süren sohbetin yalnız gelende olan iletileri de eklenir
                             "1" if t in ("message", "part") else
                             "session_id IN (SELECT id FROM yeni)" if "session_id" in s else
                             "aggregate_id IN (SELECT id FROM yeni)" if "aggregate_id" in s else None)
                    if not kosul or not v.execute(f'SELECT 1 FROM g."{t}" WHERE {kosul} LIMIT 1').fetchone():
                        continue
                    if not set(s) <= set(sutunlar("main", t)):
                        raise sqlite3.Error(f"{t}: sürümler farklı")
                    ad = ", ".join(f'"{x}"' for x in s)
                    v.execute(f'INSERT OR IGNORE INTO main."{t}" ({ad}) SELECT {ad} FROM g."{t}" WHERE {kosul}')
        finally:
            v.close()
    except sqlite3.Error as e:  # birleşmedi: kaybolmasın, yanında dursun
        print(f"opencode: {e}", flush=True)
        yan = h / f"opencode-gelen-{int(time.time())}.db"
        for p in k.glob("opencode.db*"):
            birlestir(p, yan.with_name(yan.name + p.name[len("opencode.db"):]))
        soyle(f"eksik .local/share/opencode/{yan.name}")


def birlestir(k, h):
    """[k] klasöründekiler [h]ye; olan dosya kalır."""
    if k.is_dir() and not k.is_symlink():
        if h.is_symlink() or (h.exists() and not h.is_dir()):
            return
        if not h.exists():
            h.parent.mkdir(parents=True, exist_ok=True)
            os.rename(k, h)
            return
        for x in list(k.iterdir()):
            birlestir(x, h / x.name)
    elif not os.path.lexists(h) or k.suffix == ".jsonl" and devami(k, h):
        h.parent.mkdir(parents=True, exist_ok=True)
        os.replace(k, h)


def devami(k, h):
    """[k], [h]nin sonuna eklenerek uzamış hâli mi."""
    if any(x.is_symlink() or not x.is_file() for x in (k, h)) or k.stat().st_size <= h.stat().st_size:
        return False
    with open(k, "rb") as a, open(h, "rb") as b:
        while p := b.read(1 << 20):
            if a.read(len(p)) != p:
                return False
    return True


def jsonlari_birlestir(k, h):
    """Aynı addaki iki kayıt: listede kimliği burada olmayanlar eklenir, sözlükte burada olmayan anahtarlar."""
    a, b = oku(h), oku(k)
    if isinstance(a, list) and isinstance(b, list):
        def kim(x):  # sunucuların kimliği adlarıdır
            return json.dumps((x.get("id") or x.get("kimlik") or x.get("ad") or x) if isinstance(x, dict) else x, sort_keys=True)
        var = {kim(x) for x in a}
        yeni = [x for x in b if kim(x) not in var]
        if yeni:
            yaz(h, a + yeni)
    elif isinstance(a, dict) and isinstance(b, dict) and not set(b) <= set(a):
        yaz(h, {**b, **a})


def sunuculari_koy(k, h):
    """Kayıtlı bilgisayarlar adlarıyla bilinir; aynı ad burada başka bir adrese aitse gelen "-termux" ekiyle eklenir.
    Dönen: {Termux'taki ad: buradaki ad}, yalnız değişenler."""
    gelen = {x["ad"]: x for x in oku(k) or [] if isinstance(x, dict) and isinstance(x.get("ad"), str)}
    k.unlink()
    liste = oku(h)
    if not isinstance(liste, list):
        liste = []
    var = {x.get("ad"): x for x in liste if isinstance(x, dict)}

    def ayni(a, b):
        return all((a.get(x) or y) == (b.get(x) or y) for x, y in (("host", ""), ("port", 22), ("kullanici", "")))
    adlar = {}
    for ad, x in gelen.items():
        yeni, n = ad, 1
        while yeni in var and not ayni(var[yeni], x):
            yeni = f"{ad}-termux" + (f"-{n}" if n > 1 else "")
            n += 1
        adlar[ad] = yeni
        var.setdefault(yeni, {**x, "ad": yeni, "_yeni": True})
    yeniler = [x for x in var.values() if x.pop("_yeni", False)]
    for x in yeniler:
        if x.get("uzerinden") in adlar:
            x["uzerinden"] = adlar[x["uzerinden"]]
    if yeniler:
        yaz(h, liste + yeniler)
        os.chmod(h, 0o600)
    return {a: b for a, b in adlar.items() if a != b}


def icinde(g, *yol):
    """[g]deki klasör; yoksa ya da başka yere giden bir bağsa None."""
    p = g.joinpath(*yol)
    return p if p.is_dir() and p.resolve() == g.resolve().joinpath(*yol) else None


def sohbet_listesi(k):
    """Köprünün kuralı: liste bozuksa yedeği."""
    for ad in ("oturumlar.json", "oturumlar.yedek"):
        if isinstance(v := oku(k / ad), list):
            return v
    return []


def gecmisleri_koy(k, h, liste, ek="termux"):
    """Sohbet geçmişleri. Dönen: {gelen kimlik: (buradaki kimlik, buradaki değişti mi)}."""
    h.mkdir(parents=True, exist_ok=True)
    sonuc, degisen = {}, oku(DEGISEN, []) or []
    for o in liste:
        kim = o.get("id") if isinstance(o, dict) else None
        p = k / f"{kim}.jsonl"
        if not isinstance(kim, str) or "/" in kim or p.is_symlink() or not p.is_file():
            continue
        n = 0
        while True:
            yeni = kim if n == 0 else f"{kim}-{ek}" + (f"-{n}" if n > 1 else "")
            if n:  # olaylar sohbetin kimliğini de taşır
                s = p.read_text(encoding="utf-8", errors="surrogateescape")
                eski = kim if n == 1 else f"{kim}-{ek}" + (f"-{n - 1}" if n > 2 else "")
                p.write_text(re.sub(rf'("oturum": ?)"{re.escape(eski)}"', rf'\1"{yeni}"', s), encoding="utf-8", errors="surrogateescape")
            y = h / f"{yeni}.jsonl"
            if not os.path.lexists(y) or devami(p, y):
                if yeni not in degisen:
                    degisen.append(yeni)
                    yaz(DEGISEN, degisen)
                os.replace(p, y)
                sonuc[kim] = (yeni, True)
                break
            ayni = y.is_file() and y.stat().st_size == p.stat().st_size and y.read_bytes() == p.read_bytes()
            if ayni or y.is_file() and devami(y, p):
                p.unlink()
                sonuc[kim] = (yeni, ayni and yeni in degisen)  # önceki geçiş liste yazılmadan kesilmiş olabilir
                break
            n += 1
    return sonuc


def cevrilmis(o, cevir):
    return json.loads(cevir(json.dumps(o, ensure_ascii=False)))


def listeyi_yaz(liste, gecmis, ek="Termux", cevir=None):
    """Gelen sohbetler listeye girer; kaç tanesinin geldiğini ya da uzadığını döndürür."""
    f = A / "oturumlar.json"
    simdiki = sohbet_listesi(A)
    if f.exists() and not isinstance(oku(f), list):
        os.replace(f, f.with_name(f"{f.name}.bozuk-{int(time.time())}"))
    yer = {o.get("id"): i for i, o in enumerate(simdiki) if isinstance(o, dict)}
    n = 0
    for o in liste:
        if not isinstance(o, dict) or not o.get("id"):
            continue
        kim, degisti = gecmis.get(o["id"], (o["id"], False))
        y = {**o, "id": kim, "suruyor": False}
        if kim != o["id"]:  # aynı ajan oturumunu iki sohbet sürdürmesin
            y["baslik"] = f"{o.get('baslik') or ''} ({ek})".strip()
            y.pop("sid", None)
        if kim not in yer:
            if cevir:
                y = cevrilmis(y, cevir)
            yer[kim] = len(simdiki)
            simdiki.append(y)
        elif degisti:
            simdiki[yer[kim]] = y
        else:
            continue
        n += 1
    if n:
        yaz(f, simdiki)
    DEGISEN.unlink(missing_ok=True)
    return n


def klasor_kodu(s):
    return re.sub(r"[^a-zA-Z0-9]", "-", s)  # Claude'un klasör adı


def yedekten(g, adlar, ek):
    """Projeleri yedek.sh koyar; burada sohbetler gelir. Yalnız bilinen dosyalara bakılır. Proje yanına başka adla
    konduysa ([adlar]) gelen sohbet ona bağlanır."""
    a = adlar.read_bytes().decode("utf-8", "surrogateescape").split("\0")
    cevir = cevirici(str(EV), dict(zip(a[::2], a[1::2])))
    ka = icinde(g, ".atolye")
    liste, buradaki = sohbet_listesi(ka) if ka else [], {o.get("id") for o in sohbet_listesi(A) if isinstance(o, dict)}
    k, pk, cx = icinde(g, ".atolye", "kayit"), icinde(g, ".claude", "projects"), icinde(g, ".codex", "sessions")
    for o in liste:
        if not isinstance(o, dict) or o.get("id") in buradaki or (y := cevrilmis(o, cevir)) == o:
            continue
        if k and not os.path.lexists(A / "kayit" / f"{o.get('id')}.jsonl"):
            metni_cevir(k / f"{o.get('id')}.jsonl", cevir)
        for sid in {str(x) for x in (o.get("sid"), o.get("claude_sid")) if x and re.fullmatch(r"[\w-]+", str(x))}:
            for p in pk.glob(f"{klasor_kodu(str(o.get('cwd')))}/{sid}*") if pk else []:
                metni_cevir(p, cevir)
                birlestir(p, pk / klasor_kodu(str(y.get("cwd"))) / p.name)
            for p in cx.rglob(f"*{sid}.jsonl") if cx else []:
                metni_cevir(p, cevir)
    gecmis = gecmisleri_koy(k, A / "kayit", liste, ek) if k else {}
    for ad in ("hafiza.md", "zamanlanmis.json"):
        if ka and (p := ka / ad).is_file() and not p.is_symlink():
            birlestir(p, A / ad)  # burada varsa kalır: silinmiş bir zamanlı iş yedekten dönüp kendiliğinden çalışmasın
    for yol in ((".claude", "projects"), (".codex", "sessions"), (".codex", "archived_sessions")):
        if p := icinde(g, *yol):
            birlestir(p, EV.joinpath(*yol))
    if oc := icinde(g, ".local", "share", "opencode"):
        opencode_koy(oc, cevir)
    soyle(f"sohbet {listeyi_yaz(liste, gecmis, ek, cevir)}")


def main():
    if sys.argv[1:2] == ["yedek"]:
        return yedekten(Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4])
    if sys.argv[1:2] == ["opencode"]:
        return opencode_kopyasi(Path(sys.argv[2]))
    anahtar = sys.stdin.readline().strip()
    for x in EV.glob(".termuxtan-*"):  # yarıda kalmış bir önceki
        kopar(x)
        shutil.rmtree(x, ignore_errors=True)
    g = Path(tempfile.mkdtemp(prefix=".termuxtan-", dir=EV))
    try:
        eski_ev, eksik = al(anahtar, g)
        kopar(g)
        soyle("geldi")
        sys.stdin.readline()
        if eksik:  # projelerden önce: arada kapanırsa eksik kalan bilinsin
            yaz(EKSIK, sorted({*(oku(EKSIK, []) or []), *eksik}))
        adlar = projeleri_koy(g)
        if eksik:
            yaz(EKSIK, eksik)
        else:
            EKSIK.unlink(missing_ok=True)
        cevir = cevirici(eski_ev, adlar)

        # Sohbetler: önce kayıtları, en son liste; yarıda kesilirse listede kaydı olmayan sohbet kalmaz
        ka, liste, gecmis = icinde(g, ".atolye"), [], {}
        if ka:
            for p in ka.rglob("*"):
                if p.suffix in (".json", ".jsonl", ".md", ".yedek"):
                    metni_cevir(p, cevir)
            liste = sohbet_listesi(ka)
            if k := icinde(g, ".atolye", "kayit"):
                gecmis = gecmisleri_koy(k, A / "kayit", liste)
            for ad in ("oturumlar.json", "oturumlar.yedek"):
                (ka / ad).unlink(missing_ok=True)
            if (p := ka / "sunucular.json").is_file():
                sunucu = sunuculari_koy(p, A / p.name)
                soyle("sunucular " + json.dumps(sunucu, ensure_ascii=False))
                for o in liste:
                    if isinstance(o, dict) and o.get("sunucu") in sunucu:
                        o["sunucu"] = sunucu[o["sunucu"]]
                z = oku(ka / "zamanlanmis.json")
                if sunucu and isinstance(z, list):
                    yaz(ka / "zamanlanmis.json", [{**x, "sunucu": sunucu.get(x.get("sunucu"), x.get("sunucu"))} if isinstance(x, dict) else x for x in z])
            for p in sorted(ka.iterdir()):
                h = A / p.name
                if p.suffix == ".json" and p.is_file() and h.is_file():
                    jsonlari_birlestir(p, h)
                elif p.name == "hafiza.md" and h.is_file():
                    a, b = h.read_text(encoding="utf-8"), p.read_text(encoding="utf-8")
                    ek = [s for s in b.splitlines() if s.strip() and s not in a.splitlines()]
                    if ek:
                        h.write_text(a.rstrip("\n") + "\n" + "\n".join(ek) + "\n", encoding="utf-8")
                elif p.name == "kopru_anahtari.pub" and (A / "kopru_anahtari").exists():
                    continue  # açık anahtar gizlisinden ayrı gelmez
                else:
                    birlestir(p, h)

        # Claude ve Codex konuşmaları: ajan eski sohbeti sürdürebilsin
        for k in (g / ".claude", g / ".codex", g / ".config", g / ".local", g / ".gemini"):
            for p in k.rglob("*"):
                if p.suffix in (".json", ".jsonl", ".toml", ".yml", ".md"):
                    metni_cevir(p, cevir)
        for ad in (".claude.json", ".gitconfig"):
            metni_cevir(g / ad, cevir)
        kod = klasor_kodu
        pk = g / ".claude" / "projects"
        for p in list(pk.iterdir()) if pk.is_dir() else []:
            if p.name.startswith(kod(eski_ev)):
                son = p.name[len(kod(eski_ev)):]
                for a, b in adlar.items():
                    if a != b and son == kod(f"/projeler/{a}"):
                        son = kod(f"/projeler/{b}")
                birlestir(p, pk / (kod(str(EV)) + son))

        # Giriş: burada zaten girilmişse o kalır
        if not (EV / ".claude/.credentials.json").exists() and (g / ".claude/.credentials.json").exists() and (g / ".claude.json").exists():
            if (EV / ".claude.json").exists():
                (EV / ".claude.json").replace(EV / ".claude.json.onceki")
        c = EV / ".codex/config.toml"  # kur.sh'in koyduğu tek satır: kullanıcının kendi ayarı onun yerine geçer
        if c.is_file() and c.read_text().strip() == 'sandbox_mode = "danger-full-access"' and (g / ".codex/config.toml").is_file():
            t = (g / ".codex/config.toml").read_text(encoding="utf-8")
            if "sandbox_mode" not in t:
                t = c.read_text() + t
            c.write_text(t, encoding="utf-8")
        oc = g / ".local/share/opencode"
        if icinde(g, ".local", "share", "opencode"):
            opencode_koy(oc, cevir)
        (g / ".ssh/authorized_keys").unlink(missing_ok=True)
        for p in [x for x in g.iterdir() if x.name not in ("projeler", ".atolye")]:
            if p.name == ".local" and (EV / ".local/share/opencode/opencode.db").exists():
                for x in oc.glob("*.db*"):  # veritabanının parçaları karışmasın
                    x.unlink()
            birlestir(p, EV / p.name)
        if (EV / ".ssh").is_dir():
            os.chmod(EV / ".ssh", 0o700)

        if ka:
            soyle(f"sohbet {listeyi_yaz(liste, gecmis)}")
        soyle("tamam")
    finally:
        kopar(g)
        shutil.rmtree(g, ignore_errors=True)


if __name__ == "__main__":
    main()
