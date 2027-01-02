"""Termux'taki Atölye'den telefonun içindeki Linux'a geçiş: iki betik gerçek bir bağlantıyla birlikte çalışır."""
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

B = Path(__file__).resolve().parents[2] / "uygulama/android/app/src/main/assets/yerel"
T = Path(tempfile.mkdtemp(prefix="termuxtan-"))


def yaz(p, v):
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(v if isinstance(v, str) else json.dumps(v, ensure_ascii=False))


def tasi(yeni, eski, bekle="10", gonder=True, kes=None):
    cevre = {**os.environ, "HOME": str(yeni), "ATOLYE_TASIMA_BEKLE": bekle}
    p = subprocess.Popen([sys.executable, str(B / "termuxtan.py")], env=cevre, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    p.stdin.write("gizli\n")
    p.stdin.flush()
    satirlar, g = [], None
    for s in p.stdout:
        satirlar.append(s.strip())
        if s.startswith("@@kapi ") and gonder:
            kapi = s.split()[1]
            # Anahtarı bilmeyen bir uygulama araya girerse atlanır
            subprocess.run(["bash", "-c", f'exec 3>/dev/tcp/127.0.0.1/{kapi}; echo yanlis >&3'], check=True)
            betik = (B / "termuxtan_gonder.sh").read_text()
            if kes:
                betik = betik.replace(*kes, 1)
            # Gerçek köprü bu makinede çalışıyor olabilir: pgrep yalnız denemede taklit edilir
            betik = "pgrep() { [ -e \"$HOME/calisan\" ] && echo 999999999; }\nsleep() { rm -f \"$HOME/calisan\"; }\n" + betik
            g = subprocess.Popen(["bash", "-c", betik, "termuxtan", kapi, "gizli"], env={**os.environ, "HOME": str(eski)})
        elif s.startswith("@@geldi"):
            p.stdin.write("\n")
            p.stdin.flush()
    if g:
        g.wait()
    return p.wait(), satirlar


try:
    eski, yeni = T / "data/data/com.termux/files/home", T / "home/atolye"
    yeni.mkdir(parents=True)
    E, Y = str(eski), str(yeni)
    yaz(eski / "projeler/oyun/ana.py", "print('termux')")
    yaz(eski / "projeler/oyun/node_modules/x/i.js", "x")
    yaz(eski / "projeler/web/index.html", "<p>")
    yaz(eski / "projeler/node_modules/kalir.txt", "bu adı taşıyan proje")
    yaz(eski / "projeler/web/.env/pyvenv.cfg", "")
    yaz(eski / "projeler/web/.env/bin/x", "termux ikilisi")
    yaz(eski / "projeler/web/salt/a.txt", "a")
    os.chmod(eski / "projeler/web/salt", 0o555)
    (eski / "projeler/web/bag").symlink_to(eski / "projeler/web/index.html")
    A = eski / ".atolye"
    yaz(A / "oturumlar.json", [{"id": "s1", "cwd": f"{E}/projeler/oyun", "sid": "c1", "suruyor": False},
                               {"id": "s2", "cwd": f"{E}/projeler/web", "sid": "c2", "sunucu": "ofis"}, {"id": "ortak", "baslik": "termux"}])
    yaz(A / "kayit/s1.jsonl", json.dumps({"metin": f"{E}/projeler/oyun/ana.py okundu", "yol": f"{E}/projeler/oyuncak"}) + "\n")
    yaz(A / "kayit/ortak.jsonl", '{"oturum": "ortak", "metin": "termux"}\n')
    yaz(A / "sunucular.json", [{"ad": "ofis", "host": "1"}, {"ad": "ev", "host": "2", "uzerinden": "ofis"}])
    for ad in ("okunmaz.txt", "gizlî ş.txt"):
        yaz(eski / "projeler/web" / ad, "x")
        os.chmod(eski / "projeler/web" / ad, 0)
    yaz(A / "zamanlanmis.json", [{"id": "z1", "cwd": f"{E}/projeler/web"}])
    yaz(A / "proje_guven.json", {f"{E}/projeler/oyun": True})
    yaz(A / "hafiza.md", "kısa yaz\nortak not\n")
    for ad in ("token", "kopru.port", "cihazlar.json", "kopru/atolye_kopru.py", "kopru.log", "telefon_adb"):
        yaz(A / ad, "termux")
    yaz(A / "kopru_anahtari", "tünel")
    kod = lambda s: __import__("re").sub(r"[^a-zA-Z0-9]", "-", s)  # noqa: E731
    yaz(eski / ".claude/projects" / kod(f"{E}/projeler/oyun") / "c1.jsonl", json.dumps({"cwd": f"{E}/projeler/oyun"}) + "\n")
    yaz(eski / ".claude/.credentials.json", {"x": "termux"})
    yaz(eski / ".claude.json", {"projects": {f"{E}/projeler/oyun": {"hasTrustDialogAccepted": True}}})
    yaz(eski / ".codex/auth.json", {"x": "termux"})
    yaz(eski / ".codex/config.toml", 'model = "x"\n')
    yaz(eski / ".codex/sessions/2026/r.jsonl", json.dumps({"cwd": f"{E}/projeler/oyun"}) + "\n")
    yaz(eski / ".ssh/id_ed25519", "k")
    yaz(eski / ".ssh/authorized_keys", "k")
    vt = eski / ".local/share/opencode/opencode.db"
    vt.parent.mkdir(parents=True)
    v = sqlite3.connect(vt)
    v.execute("CREATE TABLE session (id TEXT PRIMARY KEY, directory TEXT, n INTEGER)")
    v.execute("INSERT INTO session VALUES ('o1', ?, 5)", (f"{E}/projeler/oyun",))
    v.commit()
    v.close()
    # Yenisinde zaten olanlar
    yaz(yeni / "projeler/oyun/ana.py", "print('burada')")
    yaz(yeni / ".atolye/oturumlar.json", [{"id": "ortak", "baslik": "burada"}, {"id": "y1"}])
    yaz(yeni / ".atolye/kayit/ortak.jsonl", "burada\n")
    yaz(yeni / ".atolye/token", "yeni")
    yaz(yeni / ".atolye/sunucular.json", [{"ad": "ofis", "host": "burada"}])
    yaz(yeni / ".atolye/hafiza.md", "ortak not\n")
    yaz(yeni / ".codex/config.toml", 'sandbox_mode = "danger-full-access"\n')
    yaz(yeni / ".claude.json", {"ilk": 1})

    # Yarım arşiv: hiçbir şey değişmez
    once = sorted(str(p) for p in yeni.rglob("*"))
    for kes in (("gzip -1 >&3", "gzip -1 | head -c 900 >&3"), ("gzip -1", "head -c 20480 | gzip -1")):
        kod_, s = tasi(yeni, eski, kes=kes)
        assert kod_ == 4 and "@@geldi" not in s, (kod_, s)
    assert sorted(str(p) for p in yeni.rglob("*")) == once
    # Bağlanan yok
    assert tasi(yeni, eski, bekle="1", gonder=False)[0] == 3
    # Termux'ta ajan çalışıyor: köprüsü kapatılmaz, bir şey gelmez
    yaz(A / "oturumlar.yedek", (A / "oturumlar.json").read_text())
    (A / "oturumlar.json").write_text(json.dumps([{"id": "s1", "suruyor": True}], indent=1))
    yaz(eski / "calisan", "")
    assert tasi(yeni, eski)[0] == 6 and (eski / "calisan").exists()
    (A / "oturumlar.yedek").replace(A / "oturumlar.json")

    kod_, s = tasi(yeni, eski)  # bu kez köprü boşta: kapatılır
    assert kod_ == 0 and s[-1] == "@@tamam" and "@@sohbet 3" in s and "@@eksik projeler/web/okunmaz.txt" in s and "@@proje oyun-termux" in s, (kod_, s)
    assert not (eski / "calisan").exists()
    P = yeni / "projeler"
    assert (P / "oyun/ana.py").read_text() == "print('burada')"
    assert (P / "oyun-termux/ana.py").read_text() == "print('termux')"
    assert not (P / "oyun-termux/node_modules").exists() and (P / "node_modules/kalir.txt").exists()
    assert (P / "web/salt/a.txt").exists() and not (P / "web/.env/bin/x").exists()
    assert os.readlink(P / "web/bag") == f"{Y}/projeler/web/index.html"
    o = {x["id"]: x for x in json.loads((yeni / ".atolye/oturumlar.json").read_text())}
    # İki yanda da ayrı ayrı sürmüş sohbet: ikisi de durur
    assert set(o) == {"ortak", "ortak-termux", "y1", "s1", "s2"} and o["ortak"]["baslik"] == "burada"
    assert o["ortak-termux"]["baslik"] == "termux (Termux)"
    assert json.loads((yeni / ".atolye/kayit/ortak-termux.jsonl").read_text()) == {"oturum": "ortak-termux", "metin": "termux"}
    # Aynı adlı sunucu iki yanda başka adreste: buradaki kalır, gelen ekli adla durur
    SUNUCU = [{"ad": "ofis", "host": "burada"}, {"ad": "ofis-termux", "host": "1"}, {"ad": "ev", "host": "2", "uzerinden": "ofis-termux"}]
    assert json.loads((yeni / ".atolye/sunucular.json").read_text()) == SUNUCU and '@@sunucular {"ofis": "ofis-termux"}' in s
    assert o["s2"]["sunucu"] == "ofis-termux"
    assert o["s1"]["cwd"] == f"{Y}/projeler/oyun-termux" and o["s2"]["cwd"] == f"{Y}/projeler/web"
    k = json.loads((yeni / ".atolye/kayit/s1.jsonl").read_text())
    assert k == {"metin": f"{Y}/projeler/oyun-termux/ana.py okundu", "yol": f"{Y}/projeler/oyuncak"}, k
    assert (yeni / ".atolye/kayit/ortak.jsonl").read_text() == "burada\n"
    assert (yeni / ".atolye/token").read_text() == "yeni" and (yeni / ".atolye/kopru_anahtari").exists()
    for ad in ("kopru.port", "cihazlar.json", "kopru", "kopru.log", "telefon_adb"):
        assert not (yeni / ".atolye" / ad).exists(), ad
    assert json.loads((yeni / ".atolye/zamanlanmis.json").read_text())[0]["cwd"] == f"{Y}/projeler/web"
    assert json.loads((yeni / ".atolye/proje_guven.json").read_text()) == {f"{Y}/projeler/oyun-termux": True}
    assert (yeni / ".atolye/hafiza.md").read_text() == "ortak not\nkısa yaz\n"
    assert (yeni / ".claude/projects" / kod(f"{Y}/projeler/oyun-termux") / "c1.jsonl").exists()
    assert f"{Y}/projeler/oyun-termux" in json.loads((yeni / ".claude.json").read_text())["projects"]
    assert (yeni / ".claude/.credentials.json").exists() and (yeni / ".codex/auth.json").exists()
    c = (yeni / ".codex/config.toml").read_text()
    assert c.startswith("sandbox_mode") and 'model = "x"' in c
    assert f"{Y}/projeler/oyun-termux" in (yeni / ".codex/sessions/2026/r.jsonl").read_text()
    assert (yeni / ".ssh/id_ed25519").exists() and not (yeni / ".ssh/authorized_keys").exists()
    v = sqlite3.connect(yeni / ".local/share/opencode/opencode.db")
    assert v.execute("SELECT directory, n FROM session").fetchall() == [(f"{Y}/projeler/oyun-termux", 5)]
    v.close()
    assert not list(yeni.glob(".termuxtan-*"))
    # Termux'takiler yerinde
    assert (eski / "projeler/oyun/node_modules/x/i.js").exists() and json.loads((A / "oturumlar.json").read_text())[0]["cwd"] == f"{E}/projeler/oyun"

    # İkinci kez: yalnız yeni olan gelir, bir şey ikilenmez
    EKSIK = yeni / ".atolye/termuxtan-eksik.json"
    assert sorted(json.loads(EKSIK.read_text())) == ["projeler/web/gizlî ş.txt", "projeler/web/okunmaz.txt"], EKSIK.read_text()
    yaz(eski / "projeler/sonra/a.txt", "a")
    onceki = sorted(str(p) for p in yeni.rglob("*"))
    kod_, s = tasi(yeni, eski)
    assert kod_ == 0 and "@@sohbet 0" in s and [x for x in s if x.startswith("@@proje")] == ["@@proje sonra"], s
    fark = set(str(p) for p in yeni.rglob("*")) - set(onceki)
    assert fark == {f"{Y}/projeler/sonra", f"{Y}/projeler/sonra/a.txt"}, fark

    assert json.loads((yeni / ".atolye/sunucular.json").read_text()) == SUNUCU and '@@sunucular {"ofis": "ofis-termux"}' in s

    # Okunamayan dosya okunur oldu: gelmiş projenin içine tamamlanır; burada silinen geri gelmez
    for ad in ("okunmaz.txt", "gizlî ş.txt"):
        os.chmod(eski / "projeler/web" / ad, 0o644)
    (P / "web/index.html").unlink()
    kod_, s = tasi(yeni, eski)
    assert kod_ == 0 and (P / "web/okunmaz.txt").read_text() == "x" and (P / "web/gizlî ş.txt").exists() and not EKSIK.exists(), s
    assert not (P / "web/index.html").exists()

    # Yarıda kapandı: proje yerine konmuş ama yazılamamış, sohbetin geçmişi gelmiş ama listesi yazılamamış
    iz = yeni / ".atolye/termuxtan.json"
    v = json.loads(iz.read_text())
    yaz(yeni / ".atolye/termuxtan-ara.json", {"sonra": v.pop("sonra")})
    yaz(iz, v)
    with open(A / "kayit/ortak.jsonl", "a") as f:
        f.write('{"oturum": "ortak", "metin": "devam"}\n')
    with open(yeni / ".atolye/kayit/ortak-termux.jsonl", "a") as f:
        f.write('{"oturum": "ortak-termux", "metin": "devam"}\n')
    yaz(yeni / ".atolye/termuxtan-degisen.json", ["ortak-termux"])
    x = json.loads((A / "oturumlar.json").read_text())
    yaz(A / "oturumlar.json", [{**o, "baslik": "yeni ad"} if o["id"] == "ortak" else o for o in x])
    kod_, s = tasi(yeni, eski)
    assert kod_ == 0 and "@@sohbet 1" in s and not (P / "sonra-termux").exists() and not [x for x in s if x.startswith("@@proje")], s
    o = {x["id"]: x for x in json.loads((yeni / ".atolye/oturumlar.json").read_text())}
    assert o["ortak-termux"]["baslik"] == "yeni ad (Termux)", o
    assert not list((yeni / ".atolye").glob("termuxtan-*")) and json.loads(iz.read_text())["sonra"] == "sonra"

    # Gelmiş sohbet Termux'ta sürdürüldü: devamı gelir; burada da sürdürülmüş olan yanına gelir
    with open(A / "kayit/s1.jsonl", "a") as f:
        f.write('{"metin": "devam"}\n')
    with open(eski / ".claude/projects" / kod(f"{E}/projeler/oyun") / "c1.jsonl", "a") as f:
        f.write('{"devam": 1}\n')
    yaz(A / "kayit/s2.jsonl", '{"oturum": "s2", "n": 1}\n')
    yaz(yeni / ".atolye/kayit/s2.jsonl", '{"oturum": "s2", "n": 2}\n')
    # Buradaki liste bozuk: yedeğinden sürer, bozuk olan kenarda durur
    (yeni / ".atolye/oturumlar.json").replace(yeni / ".atolye/oturumlar.yedek")
    yaz(yeni / ".atolye/oturumlar.json", "[bozuk")
    kod_, s = tasi(yeni, eski)
    assert kod_ == 0 and "@@sohbet 2" in s, s
    o = {x["id"]: x for x in json.loads((yeni / ".atolye/oturumlar.json").read_text())}
    assert set(o) == {"ortak", "ortak-termux", "y1", "s1", "s2", "s2-termux"} and list((yeni / ".atolye").glob("oturumlar.json.bozuk-*"))
    assert (yeni / ".atolye/kayit/s1.jsonl").read_text().endswith('{"metin": "devam"}\n')
    assert (yeni / ".atolye/kayit/s2.jsonl").read_text() == '{"oturum": "s2", "n": 2}\n'
    assert "devam" in (yeni / ".claude/projects" / kod(f"{Y}/projeler/oyun-termux") / "c1.jsonl").read_text()

    # Termux'taki .atolye bir bağsa buradaki liste silinmez
    once = (yeni / ".atolye/oturumlar.json").read_text()
    baska = T / "baska/home"
    yaz(baska / "projeler/p/a", "a")
    (baska / ".atolye").symlink_to(yeni / ".atolye")
    (baska / ".claude").mkdir()
    (baska / ".claude/projects").symlink_to(yeni / ".claude/projects")
    assert tasi(yeni, baska)[0] == 0 and (yeni / ".atolye/oturumlar.json").read_text() == once
    assert (yeni / ".claude/projects" / kod(f"{Y}/projeler/oyun-termux") / "c1.jsonl").exists()
    print("termuxtan: tamam")
finally:
    for k, _, _ in os.walk(T):
        os.chmod(k, 0o700)
    shutil.rmtree(T)
