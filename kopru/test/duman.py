#!/usr/bin/env python3
"""Köprünün duman testi: Linux'ta ve Windows'ta (CI) aynı.

Ayrı bir ATOLYE_EV/KOK ile köprüyü başlatır, bağlanır ve şunlara bakar:
  - el sıkışma, ajan listesi;
  - Terminal sekmesi (Linux'ta pty, Windows'ta ConPTY): komut çalışır, Türkçe çıktı bozulmaz;
  - kullanıcının kendi kabuğunda çalıştırılan komutun çıkış kodu (kullaniciya_calistir'ın işareti);
  - ekran denetimi desteği; Windows'ta ekran görüntüsü ve fare/klavye yardımcısı;
  - bir stdio MCP alt süreci (UTF-8);
  - köprünün kendini güncelleyip yeniden başlaması.

Kullanım: python test/duman.py [--ekran]
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

from websockets.asyncio.client import connect

KAYNAK = Path(__file__).resolve().parent.parent / "atolye_kopru.py"
KOPRU = KAYNAK  # ana() geçici klasöre kopyalar: kendini güncelleme depodaki dosyaya yazmasın
WINDOWS = os.name == "nt"
PORT = int(os.environ.get("DUMAN_PORT", "8937"))
TOKEN = "duman-" + os.urandom(8).hex()


def kopru_modulu():
    spec = importlib.util.spec_from_file_location("atolye_kopru", KOPRU)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


class Baglanti:
    def __init__(self, ws):
        self.ws, self.no, self.olaylar = ws, 100, []

    async def iste(self, op: str, **p) -> dict:
        self.no += 1
        no = self.no
        await self.ws.send(json.dumps({"no": no, "op": op, **p}, ensure_ascii=False))
        while True:
            y = json.loads(await asyncio.wait_for(self.ws.recv(), 60))
            if y.get("no") == no:
                if y.get("hata"):
                    raise RuntimeError(f"{op}: {y['hata']}")
                return y.get("sonuc") or {}
            self.olaylar.append(y)

    async def olay_bekle(self, kosul, sure: float = 30):
        son = time.monotonic() + sure
        for e in self.olaylar:
            if kosul(e):
                return e
        while time.monotonic() < son:
            try:
                e = json.loads(await asyncio.wait_for(self.ws.recv(), max(0.1, son - time.monotonic())))
            except asyncio.TimeoutError:
                break
            self.olaylar.append(e)
            if kosul(e):
                return e
        raise TimeoutError("olay gelmedi")


async def baglan() -> tuple[object, Baglanti, dict]:
    son = time.monotonic() + 40
    while True:
        try:
            ws = await connect(f"ws://127.0.0.1:{PORT}", max_size=None, open_timeout=5)
            break
        except OSError:
            if time.monotonic() > son:
                raise
            await asyncio.sleep(0.5)
    await ws.send(json.dumps({"no": 1, "op": "hello", "token": TOKEN}))
    y = json.loads(await asyncio.wait_for(ws.recv(), 60))
    assert y.get("no") == 1 and "sonuc" in y, y
    return ws, Baglanti(ws), y["sonuc"]


def adim(ad: str):
    print(f"==> {ad}", flush=True)


async def terminal_dene(b: Baglanti, kok: Path):
    adim("Terminal")
    t = await b.iste("terminal_ac", cwd=str(kok), sutun=100, satir=30)
    tid = t["tid"]
    komut = ("Write-Output ('atölye-' + (40+2))\r" if WINDOWS else "echo \"atölye-$((40+2))\"\r")
    await asyncio.sleep(2)
    await b.iste("terminal_yaz", tid=tid, veri=komut)
    tampon = []

    def var(e):
        if e.get("ev") == "terminal" and e.get("tid") == tid and e.get("veri"):
            tampon.append(e["veri"])
        return "atölye-42" in "".join(tampon)
    await b.olay_bekle(var, 30)
    await b.iste("terminal_boyut", tid=tid, sutun=120, satir=40)
    await b.iste("terminal_kapat", tid=tid)
    print("   ✓ komut çalıştı, Türkçe çıktı doğru", flush=True)


def isaret_dene(k):
    """kullaniciya_calistir'ın çıkış kodu işareti: gerçek kabukta doğru kodu üretir mi."""
    adim("Çıkış kodu işareti")
    if WINDOWS:
        for komut, beklenen in (("cmd /c exit 3", 3), ("Write-Output tamam", 0)):
            satir = (f"{komut}; $k = if ($?) {{0}} elseif ($LASTEXITCODE) {{$LASTEXITCODE}} else {{1}}; "
                     f"echo \"[atolye: cikis $k]\"")
            r = subprocess.run(["powershell.exe", "-NoProfile", "-Command", satir], capture_output=True,
                               encoding="utf-8", errors="replace")
            assert f"[atolye: cikis {beklenen}]" in r.stdout, (komut, r.stdout, r.stderr)
    else:
        r = subprocess.run(["bash", "-c", 'false; echo "[atölye: çıkış $?]"'], capture_output=True, text=True)
        assert "[atölye: çıkış 1]" in r.stdout, r.stdout
    print("   ✓ çıkış kodu okunuyor", flush=True)


def ekran_dene(k):
    adim("Ekran denetimi")
    destek = k.ekran_destegi()
    print(f"   destek: {destek}", flush=True)
    if not WINDOWS:
        return
    assert destek == "windows", destek
    png, w, h = k.win_ekran_goruntusu()
    assert png[:8] == b"\x89PNG\r\n\x1a\n" and w > 0 and h > 0, (w, h)
    print(f"   ✓ ekran görüntüsü {w}x{h}", flush=True)
    p = subprocess.Popen([sys.executable, str(KOPRU), "--ekran-yardimci", tempfile.gettempdir()],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, encoding="utf-8")
    try:
        for istek in ({"op": "baslat"}, {"op": "tasi", "x": 50, "y": 60}, {"op": "tus", "tuslar": "shift"},
                      {"op": "yaz", "metin": ""}):
            p.stdin.write(json.dumps(istek) + "\n")
            p.stdin.flush()
            y = json.loads(p.stdout.readline())
            assert y.get("tamam"), (istek, y)
        import ctypes
        from ctypes import wintypes
        nokta = wintypes.POINT()
        ctypes.windll.user32.GetCursorPos(ctypes.byref(nokta))
        print(f"   ✓ fare ({nokta.x},{nokta.y}), klavye yardımcısı yanıt verdi", flush=True)

        def sor(istek):
            p.stdin.write(json.dumps(istek) + "\n")
            p.stdin.flush()
            return json.loads(p.stdout.readline())
        # Uzak masaüstü: ilk görüntü tam, sonraki yalnız fark; girdi ekranın 0…1'iyle
        ilk = sor({"op": "canli_kare", "en": 1280, "kalite": 60})
        assert ilk.get("tam") and ilk["parcalar"], ilk.get("hata")
        ayni = sor({"op": "canli_kare", "en": 1280, "kalite": 60, "son": ilk["im"], "net": False})
        assert ayni.get("ayni") or not ayni.get("hata"), ayni.get("hata")
        y = sor({"op": "canli_girdi", "olaylar": [["tasi", 0.5, 0.5], ["teker", 1, 0], ["tus", "shift"]]})
        assert y.get("tamam"), y
        ctypes.windll.user32.GetCursorPos(ctypes.byref(nokta))
        assert abs(nokta.x - w / 2) < 3 and abs(nokta.y - h / 2) < 3, (nokta.x, nokta.y, w, h)
        print(f"   ✓ uzak masaüstü: {ilk['genislik']}x{ilk['yukseklik']}, {ilk['uretim']} ms, girdi yerinde", flush=True)
        try:
            k.genel_pano_yaz("pano ğüşıöç")
            assert k.genel_pano_al() == "pano ğüşıöç"
            print("   ✓ pano iki yönde", flush=True)
        except RuntimeError as e:  # oturumsuz çalıştırıcıda pano olmayabilir
            print(f"   pano denenemedi: {e}", flush=True)
    finally:
        p.stdin.close()
        p.wait(10)
    bulunan = k.windows_uygulamasi("notepad")
    print(f"   uygulama arama (notepad): {bulunan}", flush=True)
    assert bulunan, "notepad bulunamadı"
    ogeler_dene(k)


def ogeler_dene(k):
    """UI Automation: Not Defteri'nin öğeleri okunur, yazı alanına numarasıyla yazılır."""
    adim("Ekran öğeleri (UI Automation)")
    notepad = subprocess.Popen(["notepad.exe"])
    p = subprocess.Popen([sys.executable, str(KOPRU), "--ekran-yardimci", tempfile.gettempdir()],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, encoding="utf-8")

    def iste(m):
        p.stdin.write(json.dumps(m, ensure_ascii=False) + "\n")
        p.stdin.flush()
        y = json.loads(p.stdout.readline())
        assert not y.get("hata"), (m, y)
        return y
    try:
        liste = {}
        for _ in range(20):  # pencere öne gelsin
            time.sleep(1)
            t = time.monotonic()
            liste = iste({"op": "ogeler"})["liste"]
            sure = time.monotonic() - t
            if "notepad" in (liste.get("pencere") or "").lower() or "not defteri" in (liste.get("pencere") or "").lower():
                break
        metin = k.ogeleri_yaz(liste, None)
        print("   " + metin.replace("\n", "\n   ")[:2500], flush=True)
        print(f"   ✓ {len(liste.get('ogeler') or [])} öğe, {sure:.2f} sn", flush=True)
        assert "notepad" in liste.get("pencere", "").lower(), liste.get("pencere")
        alan = next((o for o in liste["ogeler"] if o["tur"] in ("Belge", "Yazı alanı")), None)
        assert alan, "yazı alanı bulunamadı"
        iste({"op": "yaz", "no": alan["no"], "metin": "Atölye öğeyle yazdı ğüşıöç"})
        time.sleep(1)
        sonra = iste({"op": "ogeler"})["liste"]
        print(f"   pencere: {sonra.get('pencere')}", flush=True)
        degerler = " ".join(" ".join(o["ozellik"]) for o in sonra["ogeler"])
        assert sonra.get("pencere", "").startswith("*") or "Atölye öğeyle" in degerler, (sonra.get("pencere"), degerler)
        print("   ✓ öğe numarasıyla yazıldı", flush=True)
        dosya = next((o for o in sonra["ogeler"] if o["ad"] in ("File", "Dosya")), None)
        if dosya:  # menüyü öğenin kendi eylemiyle aç: alt öğeler görünmeli
            once = len(sonra["ogeler"])
            iste({"op": "oge_tikla", "no": dosya["no"]})
            time.sleep(1)
            menu = iste({"op": "ogeler"})["liste"]
            adlar = [o["ad"] for o in menu["ogeler"]]
            print(f"   {dosya['tur']} \"{dosya['ad']}\" tıklandı: {once} → {len(adlar)} öğe; "
                  f"{[a for a in adlar if a][:12]}", flush=True)
            iste({"op": "tus", "tuslar": "esc"})
        else:
            print("   (Dosya menüsü bulunamadı; tıklama denemesi atlandı)", flush=True)
    finally:
        p.stdin.close()
        p.wait(10)
        subprocess.run(["taskkill", "/IM", "notepad.exe", "/F"], capture_output=True)
        notepad.wait(10)


def mcp_dene(ev: Path):
    """Bir stdio MCP alt süreci (köprü onu sys.executable ile açar) UTF-8 konuşuyor mu."""
    adim("stdio MCP (UTF-8)")
    env = {**os.environ, "ATOLYE_EV": str(ev), "PYTHONUTF8": "1"}
    p = subprocess.Popen([sys.executable, str(KOPRU), "--kabuk-mcp", "yerel", str(ev)], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
    try:
        istek = {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
            "protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "duman-ğüşıöç", "version": "1"}}}
        p.stdin.write((json.dumps(istek, ensure_ascii=False) + "\n").encode())
        p.stdin.flush()
        satir = p.stdout.readline()
        y = json.loads(satir.decode("utf-8"))
        assert y.get("id") == 1 and "result" in y, y
        p.stdin.write((json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list"}) + "\n").encode())
        p.stdin.flush()
        y = json.loads(p.stdout.readline().decode("utf-8"))
        assert y.get("id") == 2, y
        print(f"   ✓ {len((y.get('result') or {}).get('tools') or [])} araç", flush=True)
    finally:
        p.kill()
        p.wait(10)


async def araclar_dene(gecici: Path):
    """Ajanın izle ve tarayici araçları: arka plandaki komut, durdurma, köprü değişince sürme; görünmeyen tarayıcı."""
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    adim("Arka planda izleme")
    ev = gecici / "ev2"
    ev.mkdir()
    proje = gecici / "projeler" / "deneme"
    (ev / "oturumlar.json").write_text(json.dumps([{"id": "a", "ajan": "claude", "cwd": str(proje), "baslik": "a", "mod": "otomatik"}]))
    eski, os.environ["ATOLYE_EV"] = os.environ.get("ATOLYE_EV"), str(ev)
    try:
        k = kopru_modulu()
        k.EV = ev
        giden, olay = [], []

        async def gonder(self, metin, ekler, **_):
            giden.append(metin)

        async def onay(self, *a, **kw):
            return "izin"
        k.ClaudeOturum.gonder, k.ClaudeOturum.kopru_onayi = gonder, onay

        def kur():
            kp = k.Kopru("t")
            kp.yayinla = olay.append
            return kp

        async def bekle(kosul, sure=40):
            son = time.monotonic() + sure
            while not kosul():
                assert time.monotonic() < son, (giden[-1:], olay[-3:])
                await asyncio.sleep(0.1)
        kp = kur()

        async def izle(**m):
            return (await kp.istek(None, {"op": "yan_izle", "ana": "a", **m}))["metin"]
        await izle(komut="echo sonuc-42; exit 3", ad="Derleme")
        await bekle(lambda: giden)
        assert "sonuc-42" in giden[-1] and "3" in giden[-1] and not kp.izlemeler(), giden
        print("   ✓ komut bitti, çıktısı ve kodu ajana gitti", flush=True)
        iz = gecici / "iz.txt"
        yol = iz.as_posix()
        await izle(komut=f"for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do echo x >> '{yol}'; sleep 1; done")
        await bekle(iz.exists)
        await kp.istek(None, {"op": "izleme_durdur", "id": next(iter(kp.izlemeler()))})
        await asyncio.sleep(1.5)
        boy = iz.stat().st_size
        await asyncio.sleep(2.5)
        assert iz.stat().st_size == boy, "durdurulan komut sürüyor"
        print("   ✓ durdurulunca altındakilerle kapandı", flush=True)
        giden.clear()
        await izle(komut="sleep 3; echo yasadim")
        for g in list(kp._izle_gorev.values()):
            g.cancel()
        await asyncio.sleep(0.2)
        kp = kur()
        kp.izlemeleri_surdur()
        await bekle(lambda: giden)
        assert "yasadim" in giden[-1], giden
        print("   ✓ köprü yeniden başlayınca izleme sürdü", flush=True)

        adim("Görünmeyen tarayıcı")
        if not k.tarayici_programi():
            assert not WINDOWS, "Windows'ta Edge bulunmalıydı"
            print("   (tarayıcı yok, atlandı)", flush=True)
            return

        class Sayfa(BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write("<title>Duman</title><input aria-label=Ad><button onclick=\"document.body.append('Merhaba ' + "
                                 "document.querySelector('input').value)\">Kaydet</button>".encode())

            def log_message(self, *a):
                pass
        http = ThreadingHTTPServer(("127.0.0.1", 0), Sayfa)
        threading.Thread(target=http.serve_forever, daemon=True).start()
        r = await kp.istek(None, {"op": "yan_tarayici", "ana": "a", "adimlar": [
            {"is": "ac", "url": f"localhost:{http.server_port}"}, {"is": "yaz", "hedef": "Ad", "metin": "Çağrı"},
            {"is": "tikla", "hedef": "Kaydet"}, {"is": "bekle", "metin": "Merhaba Çağrı"}, {"is": "goruntu"}]})
        assert not r["hata_var"] and len(r["resimler"]) == 1, r["metin"]
        p = k.TARAYICI.p
        await k.TARAYICI.kapat()
        assert p.returncode is not None
        http.shutdown()
        print(f"   ✓ {Path(k.tarayici_programi()).name}: sayfa açıldı, yazıldı, tıklandı, resmi alındı", flush=True)
    finally:
        os.environ.pop("ATOLYE_EV") if eski is None else os.environ.update(ATOLYE_EV=eski)


async def ana(ekran: bool):
    global KOPRU
    gecici = Path(tempfile.mkdtemp(prefix="atolye-duman-"))
    KOPRU = gecici / "kopru" / "atolye_kopru.py"
    KOPRU.parent.mkdir(parents=True)
    KOPRU.write_bytes(KAYNAK.read_bytes())
    k = kopru_modulu()
    ev, kok = gecici / "ev", gecici / "projeler"
    (kok / "deneme").mkdir(parents=True)
    (kok / "deneme" / "OKU.md").write_text("# Deneme ğüşıöç\n", encoding="utf-8")
    env = {**os.environ, "ATOLYE_EV": str(ev), "ATOLYE_KOK": str(kok), "PYTHONUTF8": "1"}
    gunluk = gecici / "kopru.log"
    subprocess.run([sys.executable, str(KOPRU), "--token", TOKEN, "--token-goster"], env=env, check=True,
                   capture_output=True)
    bayrak = {"creationflags": 0x00000200} if WINDOWS else {"start_new_session": True}
    surec = subprocess.Popen([sys.executable, "-X", "utf8", str(KOPRU), "--port", str(PORT),
                              f"--gunluk={gunluk}"], env=env, stdin=subprocess.DEVNULL, **bayrak)
    try:
        adim("Bağlantı")
        ws, b, hello = await baglan()
        print(f"   ✓ köprü {hello.get('surum')}; ajanlar: "
              f"{[(a['ad'], a['kurulu']) for a in hello.get('ajanlar') or []]}", flush=True)
        await terminal_dene(b, kok / "deneme")
        isaret_dene(k)
        if ekran:
            ekran_dene(k)
        mcp_dene(ev)
        await araclar_dene(gecici)

        adim("Kendini güncelleme")
        kaynak = KOPRU.read_text(encoding="utf-8")
        await b.iste("kopru_guncelle", kopru=kaynak)
        await ws.close()
        await asyncio.sleep(2)
        ws, b, hello = await baglan()
        print(f"   ✓ yeniden başladı: {hello.get('surum')}", flush=True)
        await ws.close()
        print("✓ duman testi geçti", flush=True)
    except BaseException:
        print("---- köprü günlüğü ----", flush=True)
        try:
            print(gunluk.read_text(encoding="utf-8", errors="replace")[-6000:], flush=True)
        except OSError:
            pass
        raise
    finally:
        if WINDOWS:
            subprocess.run(["taskkill", "/PID", str(surec.pid), "/T", "/F"], capture_output=True)
            # kendini yenileyen köprü yeni PID'le çalışıyor: portu dinleyeni de kapat
            r = subprocess.run(["netstat", "-ano", "-p", "TCP"], capture_output=True, text=True)
            for satir in r.stdout.splitlines():
                p = satir.split()
                if len(p) >= 5 and p[1].endswith(f":{PORT}") and p[3] == "LISTENING":
                    subprocess.run(["taskkill", "/PID", p[4], "/T", "/F"], capture_output=True)
        else:
            import signal
            for pid in subprocess.run(["sh", "-c", f"ss -ltnpH 'sport = :{PORT}' | grep -o 'pid=[0-9]*'"],
                                      capture_output=True, text=True).stdout.split():
                try:
                    os.kill(int(pid[4:]), signal.SIGTERM)
                except (ValueError, OSError):
                    pass
            try:
                os.killpg(surec.pid, signal.SIGTERM)
            except OSError:
                pass


if __name__ == "__main__":
    asyncio.run(ana("--ekran" in sys.argv))
