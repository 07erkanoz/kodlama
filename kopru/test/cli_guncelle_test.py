#!/usr/bin/env python3
"""Ajan CLI'larının güncellenmesi: nasıl kurulduysa öyle (npm, pacman, apt, ev klasörü), sudo parolası gerekince
sorulur ve komut satırında görünmez. Sahte paket yöneticileri; gerçek sisteme dokunmaz.

Kullanım: python kopru/test/cli_guncelle_test.py
"""
import asyncio
import importlib.util
import json
import os
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-cli-"))
os.environ["ATOLYE_EV"], os.environ["ATOLYE_KOK"] = str(G / "ev"), str(G / "kok")
(G / "ev").mkdir()
(G / "kok").mkdir()
spec = importlib.util.spec_from_file_location("atolye_kopru", Path(__file__).resolve().parent.parent / "atolye_kopru.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
k.tempfile.tempdir = None


def betik(yol: Path, icerik: str):
    yol.parent.mkdir(parents=True, exist_ok=True)
    yol.write_text("#!/bin/bash\n" + icerik)
    yol.chmod(0o755)


async def calis(ad: str, ajan: str, kurulum: str, dosyalar: dict[str, str], parola: str | None = None):
    """(bitiş olayı, çağrı kaydı): [kurulum] ajanın yeri; sudo parolası 'doğru'."""
    d = G / ad
    ev, b, kayit = d / "ev", d / "bin", d / "kayit"
    ev.mkdir(parents=True, exist_ok=True)
    betik(d / kurulum, 'echo "surum 9.9.9"\n')
    b.mkdir(exist_ok=True)
    (b / ajan).unlink(missing_ok=True)
    (b / ajan).symlink_to(d / kurulum)
    for i in ("bash", "sh", "curl", "uname", "mkdir", "id", "readlink", "head", "cut", "env", "printf", "base64", "cat",
              "mktemp", "tar", "install", "mv", "rm", "grep", "du", "tail", "tr", "sleep", "ss", "find"):
        if not (b / i).exists() and i not in dosyalar and (g := k.shutil.which(i, path="/usr/bin:/bin")):
            (b / i).symlink_to(g)
    ortak = {"sudo": f'''if [ "$1" = -n ]; then exit 1; fi
shift 3; IFS= read -r p; [ "$p" = d0gru-p ] || {{ echo "Sorry, try again."; exit 1; }}
echo "sudo $*" >> {kayit}; "$@"'''}
    for n, icerik in {**ortak, **dosyalar}.items():
        betik(b / n, icerik.replace("KAYIT", str(kayit)))
    kayit.write_text("")
    kp = k.Kopru(0)
    olaylar = []
    kp.yayinla = lambda e: olaylar.append(e)
    eski = {x: os.environ.get(x) for x in ("PATH", "HOME")}
    os.environ.update(PATH=str(b), HOME=str(ev))
    try:
        await kp.sunucu_kur("", [ajan], parola)
        komut = Path(f"/proc/{kp._skur['']['surec'].pid}/cmdline")
        satir = komut.read_bytes() if komut.exists() else b""
        assert not parola or parola.encode() not in satir, "parola komut satırında"
        while not any(e.get("tur") == "bitti" for e in olaylar):
            await asyncio.sleep(0.05)
    finally:
        os.environ.update({x: v for x, v in eski.items() if v})
    assert not parola or parola not in json.dumps(olaylar, ensure_ascii=False), "parola çıktıda"
    return olaylar[-1], kayit.read_text(), olaylar


async def main():
    npm = {"npm": 'if [ "$1" = root ]; then echo /kok/yazilamaz; else echo "npm $*" >> KAYIT; fi'}
    yer = "lib/node_modules/@openai/codex/bin/codex"
    son, kayit, _ = await calis("npm", "codex", yer, npm)
    assert son["kod"] == 5 and son["parola"] is True and not kayit, (son, kayit)
    son, kayit, _ = await calis("npm", "codex", yer, npm, "k0tu-p")
    assert son.get("parola") is True and "yanlış" in son["hata"] and "npm install" not in kayit, (son, kayit)
    son, kayit, ol = await calis("npm", "codex", yer, npm, "d0gru-p")
    assert son["kod"] == 0 and "npm install -g @openai/codex@latest" in kayit, (son, kayit)
    assert any("9.9.9" in e.get("metin", "") for e in ol if e.get("tur") == "tamam"), ol

    pac = {"pacman": 'case "$1" in -Qoq) echo codex-cli ;; -Si) exit 0 ;; *) echo "pacman $*" >> KAYIT ;; esac'}
    son, kayit, _ = await calis("pacman", "codex", "usr/codex", pac, "d0gru-p")
    assert son["kod"] == 0 and "pacman -Sy --needed --noconfirm codex-cli" in kayit, (son, kayit)

    lifeos = {"pacman": 'case "$1" in -Qoq) echo claude-code ;; *) exit 1 ;; esac'}
    son, kayit, ol = await calis("lifeos", "claude", "usr/claude", lifeos)
    assert son["kod"] == 0 and not kayit and any("LifeOS Mağaza" in e.get("metin", "") for e in ol), (son, kayit)

    apt = {"dpkg": 'echo "codex-paketi: $2"', "apt-get": 'echo "apt-get $*" >> KAYIT'}
    son, kayit, _ = await calis("apt", "codex", "usr/codex", apt, "d0gru-p")
    assert son["kod"] == 0 and "apt-get install -y --only-upgrade codex-paketi" in kayit, (son, kayit)
    son, _, _ = await calis("apt-bozuk", "codex", "usr/codex", {**apt, "apt-get": "exit 100"}, "d0gru-p")
    assert son["kod"] == 1 and not son.get("parola"), son

    # ev klasöründeki kurulum resmi betikle güncellenir; betiğe parola geçmez
    ev = {"curl": 'while [ "$1" != -o ]; do shift; done; echo \'echo "P=[${ATOLYE_P:-}${P:-}]"\' > "$2"'}
    son, kayit, ol = await calis("evde", "claude", "ev/.local/share/claude/1", ev, "d0gru-p")
    assert son["kod"] == 0 and any(e.get("metin") == "P=[]" for e in ol) and "sudo" not in kayit, (son, ol)

    son = {"claude": "2.1.354", "codex": "0.179.0"}
    y = k.yeni_surum
    assert y("claude", "2.1.352 (Claude Code)", son) == "2.1.354" and y("claude", "2.1.354", son) is None
    assert y("codex", "codex-cli 0.99.0", son) == "0.179.0" and y("agy", "1.2.0", son) is None and y("codex", None, son) is None
    assert y("claude", "2.1.352", {**son, "claude_yerel": "2.1.352"}, yerel=True) is None, "LifeOS paketi kararlı kanalda"
    print("✓ CLI güncelleme testi geçti")

asyncio.run(main())
