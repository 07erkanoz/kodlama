#!/usr/bin/env python3
"""Atölye köprüsü.

Termux'ta (ya da herhangi bir Linux'ta) çalışır, telefondaki Atölye uygulaması
ona 127.0.0.1 üzerinden bağlanır. Köprü, kullanıcının kendi kurduğu ve kendi
hesabıyla giriş yaptığı Claude Code ve Codex CLI'larını sürer, olaylarını tek
bir ortak modele çevirir ve çalışma klasöründeki dosyaları uygulamaya sunar.

Protokoller (Saçmalık Odası'ndaki sürücülerden):
  claude -p --input-format stream-json --output-format stream-json
         --permission-prompt-tool stdio   → onaylar control_request olarak gelir
  codex app-server (JSON-RPC)             → onaylar sunucu isteği olarak gelir

Uygulama ↔ köprü: WebSocket, JSON. İlk mesaj {"op":"hello","token":…}.
Dosyalar (resim, PDF…) aynı porttan HTTP ile: GET /dosya?yol=…&t=<token>.
"""

from __future__ import annotations

import argparse
from collections import deque
import asyncio
import base64
import codecs
import contextlib
import contextvars
import csv
import hashlib
import ipaddress
import itertools
import io
import json
import mimetypes
import os
import posixpath
import re
import secrets
import shlex
import socket
import shutil
import struct
import subprocess
import tempfile
import signal
import sys
import time
import urllib.parse
import uuid
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

from websockets.asyncio.server import serve
from websockets.datastructures import Headers
from websockets.exceptions import ConnectionClosed
from websockets.http11 import Response

WINDOWS = os.name == "nt"
if not WINDOWS:
    import fcntl
    import termios

SURUM = "0.58.0"  # uygulama gerekenKopruSurumu ile karşılaştırır; köprü değişince artır
# Uygulama sürüm numarasına değil, köprünün bu listesine bakar: bir özelliği olmayan
# eski köprüde eski yola (Termux penceresi) düşer.
YETENEKLER = ["kur", "giris", "kopru_guncelle", "ses", "derleme", "duzenle", "terminal", "mcp", "asistan", "uzak_klasor", "kota_oku", "uzak_dosya", "bildirim_onay", "zamanlanmis", "ara", "kullanim", "ssh_hata", "proje_izni", "kopru_profili", "makineler", "dis_istemci", "yan_oturum", "dis_mcp", "proje_haritasi", "agy", "inceleme", "sunucu_ajan", "inceleme_ilet", "inceleme_araci", "ssh_terminal", "kullaniciya_calistir", "onizleme_anahtari", "jeton_ayri", "tek_kopru", "opencode", "opencode_giris", "gorev_varsayilani", "catal", "oneri", "baglam", "tur_geri_al", "kuyruk", "bildirim", "onizleme_tuneli", "uzak_derleme", "canli_ayar", "alt_ajan", "yeniden_deneme", "yapili_inceleme", "kimlik_kanali", "teslim", "sikistir", "dil", "tailscale", "tailscale_yerel", "tailscale_yol", "ekran", "sikistir_codex", "agy_kota", "gemini_ses", "isci_acp", "plan_akisi", "tek_tur", "tasarim_onizleme", "telefon_adb", "ts_dogrudan", "diyagram", "ts_duvar", "hafiza", "hasat", "telefon_ajan", "claude_oturumlari", "masaustu_ajanlari", "canli_masaustu", "canli_girdi", "dis_model", "ajan_guncelle", "adb_oto", "uygulama_izni"]
EV = Path(os.environ.get("ATOLYE_EV", Path.home() / ".atolye"))
KOK = Path(os.environ.get("ATOLYE_KOK", Path.home() / "projeler"))
ATLA = {".git", "node_modules", ".dart_tool", "build", ".gradle", "__pycache__", ".venv", "venv", ".atolye"}
METIN_SINIRI = 512 * 1024
TERMUX = "com.termux" in os.environ.get("PREFIX", "")
REHBER = Path(__file__).with_name("termux_rehberi.md")
# Asistan oturumlarının klasörü: bir projeye bağlı değil, proje listesinde görünmez.
ASISTAN_KLASORU = KOK / ".atolye" / "asistan"

# --- dil: kullanıcıya görünen iletiler ve ajanlara giden talimatlar uygulamanın diline göre. Türkçe metin
# anahtardır; İngilizcesi EN sözlüğünde (dosyanın sonunda). Uygulama hello'da ve "dil" isteğiyle bildirir;
# birden çok istemci varsa son bildiren geçerli. Köprünün kendini yenilemesinde (execv) ortam değişkeniyle,
# köprünün açtığı MCP alt süreçlerine --dil= argümanıyla geçer.
DILLER = ("tr", "en")
DIL = os.environ.get("ATOLYE_DIL") if os.environ.get("ATOLYE_DIL") in DILLER else "tr"


def dil_ayarla(dil) -> bool:
    """Geçerli bir dil gelirse etkin dili değiştirir."""
    global DIL
    if dil not in DILLER:
        return False
    DIL = dil
    os.environ["ATOLYE_DIL"] = dil
    return True


def _t(_metin: str, /, **kw) -> str:
    """Türkçe metni etkin dile çevirir; kw verilirse {ad} yer tutucularını doldurur (str.format)."""
    if DIL != "tr":
        _metin = EN.get(_metin, _metin)
    return _metin.format(**kw) if kw else _metin


def _t_aciklama(d):
    """JSON şemasındaki/araç tanımındaki "description" metinlerini etkin dile çevirir (kopya döner)."""
    if isinstance(d, dict):
        return {k: (_t(v) if k == "description" and isinstance(v, str) else _t_aciklama(v)) for k, v in d.items()}
    if isinstance(d, list):
        return [_t_aciklama(v) for v in d]
    return d


def kart_basligi(arac: str) -> str:
    """Köprü onay kartında görünen başlık. arac "hep izin" anahtarı olarak Türkçe kalır."""
    on = "Sunucu komutu · "
    if arac.startswith(on):
        return _t("Sunucu komutu · {ad}", ad=arac[len(on):])
    return _t(arac)


def dil_argumani() -> str:
    """Köprünün açtığı MCP alt süreçlerine etkin dil."""
    return f"--dil={DIL}"


def ajan_rehberi() -> str | None:
    """Termux'ta ajanlara verilen ortam bilgisi (paket kurma, Termux'a özgü sorunlar).
    Kullanıcının kendi CLAUDE.md / AGENTS.md dosyalarına dokunulmaz."""
    if not (TERMUX or os.environ.get("ATOLYE_REHBER")):
        return None
    try:
        return REHBER.read_text(encoding="utf-8")
    except OSError:
        return None
CIKTI_SINIRI = 4000
TARAMA_SINIRI = 20000

# Kullanıcının seçtiği çalışma biçimi → her CLI'ın kendi ayarı.
#   otomatik: ajan güvenli işleri kendisi onaylar (varsayılan)
#   sor     : her değişiklik ve komut için onay istenir
#   duzenle : dosya düzenlemeleri serbest, komutlar için onay
#   serbest : onay istenmez
#   otomatik: güvenli işleri ajan kendisi onaylar, yalnız riskli olanlar sorulur
CLAUDE_MOD = {"otomatik": "auto", "sor": "default", "duzenle": "acceptEdits",
              "serbest": "bypassPermissions", "plan": "plan",
              # İnceleyen ajan: okuma serbest, değiştiren her adım sorulur ve köprü onu kendiliğinden reddeder.
              "inceleme": "default"}
CODEX_MOD = {
    "otomatik": ("on-request", "workspace-write"),
    "sor": ("untrusted", "workspace-write"),
    "duzenle": ("on-request", "workspace-write"),
    "serbest": ("never", "danger-full-access"),
    "plan": ("untrusted", "read-only"),
    "inceleme": ("untrusted", "read-only"),
}


def giris_var(ajan: str) -> bool:
    """Ajanın hesabına giriş yapılmış mı (kimlik dosyası ya da anahtar var mı).
    Uygulama yeniden kurulsa da bu bilgiler Termux'ta kalır."""
    if ajan == "codex":
        ev = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
        return (ev / "auth.json").is_file() or bool(os.environ.get("OPENAI_API_KEY"))
    if ajan == "opencode":  # ücretsiz modelleri girişsiz çalışır; öteki sağlayıcılar auth.json'da
        return True
    if ajan == "agy":  # Antigravity: Google girişi anahtarlıkta; işareti bu dosya
        return ((Path.home() / ".config" / "antigravity" / "credential-user-scope").is_file()
                or bool(os.environ.get("GEMINI_API_KEY")))
    ev = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
    return ((ev / ".credentials.json").is_file() or bool(os.environ.get("ANTHROPIC_API_KEY"))
            or bool(os.environ.get("CLAUDE_CODE_OAUTH_TOKEN")))


OPENCODE_ANAHTARLARI = {"ANTHROPIC_API_KEY": "anthropic", "OPENAI_API_KEY": "openai",
                        "OPENROUTER_API_KEY": "openrouter", "GEMINI_API_KEY": "google",
                        "DEEPSEEK_API_KEY": "deepseek", "GROQ_API_KEY": "groq"}


def opencode_saglayicilari() -> list[str]:
    """OpenCode'a girişi yapılmış sağlayıcılar: v2'de opencode.db'nin credential tablosu, eskiden auth.json;
    ortamdaki anahtarlar da sayılır."""
    ev = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local" / "share") / "opencode"
    ad: list[str] = []
    try:
        import sqlite3
        if (ev / "opencode.db").is_file():
            with sqlite3.connect(f"file:{ev / 'opencode.db'}?mode=ro", uri=True, timeout=2) as c:
                ad = sorted({r[0] for r in c.execute("select integration_id from credential where active = 1")})
    except Exception:
        ad = []
    try:
        d = json.loads((ev / "auth.json").read_text(encoding="utf-8"))
        ad += [k for k in d if k not in ad] if isinstance(d, dict) else []
    except (OSError, ValueError):
        pass
    return ad + [s for k, s in OPENCODE_ANAHTARLARI.items() if os.environ.get(k) and s not in ad]


def giris_hesabi(ajan: str) -> str | None:
    """Girişin hangi hesapla yapıldığı (e-posta), yerel kimlik dosyalarından; bilinmiyorsa None."""
    if ajan == "opencode":
        return ", ".join(opencode_saglayicilari()) or _t("yalnız ücretsiz modeller")
    try:
        if ajan == "codex":
            ev = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
            d = json.loads((ev / "auth.json").read_text(encoding="utf-8"))
            jwt = ((d.get("tokens") or {}).get("id_token") or "").split(".")
            if len(jwt) >= 2:
                yuk = json.loads(base64.urlsafe_b64decode(jwt[1] + "=" * (-len(jwt[1]) % 4)))
                return yuk.get("email") or None
            return _t("API anahtarı") if d.get("OPENAI_API_KEY") else None
        if ajan == "claude":
            yer = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home()) / ".claude.json"
            d = json.loads(yer.read_text(encoding="utf-8"))
            return ((d.get("oauthAccount") or {}).get("emailAddress")) or None
    except (OSError, ValueError, TypeError, AttributeError):
        return None
    return None


# Oturumu giriş sorunuyla düşüren hatalar (anahtar iptal, süresi dolmuş giriş, 401…).
GIRIS_HATASI = re.compile(r"refresh token|sign in again|log ?in again|not logged in|please (?:run )?/?login|"
                          r"unauthori[sz]ed|\b401\b|invalid api key|authentication_error|oauth token|"
                          r"credentials? (?:expired|invalid)", re.I)


def kisa(s, n=CIKTI_SINIRI):
    s = s if isinstance(s, str) else json.dumps(s, ensure_ascii=False)
    return s if len(s) <= n else s[: n - 1] + "…"


def simdi():
    return time.time()


# ---------------------------------------------------------------- yardımcılar


def guvenli_yol(yol: str | os.PathLike) -> Path:
    """Kök klasörün dışına çıkan yolları reddet."""
    p = Path(yol)
    if not p.is_absolute():
        p = KOK / p
    r = p.resolve()
    kok = KOK.resolve()
    if r != kok and kok not in r.parents:
        raise PermissionError(_t("çalışma kökünün dışında: {yol}", yol=yol))
    return r


JETON_ALANLARI = ("giris", "cikis", "onbellek_okuma", "onbellek_yazma", "akil")


def jetonlar(**alanlar) -> dict | None:
    """Tur kullanımının parçaları: giris (önbellekten gelmeyen giriş), cikis, onbellek_okuma, onbellek_yazma,
    akil (çıkışın içindeki akıl yürütme). Sağlayıcının bildirmediği alan yazılmaz (bilinmiyor)."""
    d = {k: int(v) for k, v in alanlar.items() if v is not None and k in JETON_ALANLARI}
    return d if any(d.values()) else None


def gizli_yol(p: Path) -> bool:
    """HTTP ile sunulmayacak yollar: köprünün kendi klasörü (anahtarlar) ve SSH anahtarları."""
    ev = EV.resolve()
    return p == ev or ev in p.parents or ".ssh" in (p.parts if not WINDOWS else [x.casefold() for x in p.parts])


def teslim_yolu(yol: str | os.PathLike) -> Path | None:
    """Köprünün kullanıcıya verdiği dosyalar (sunucuda derlenen ve indirilen APK'lar, ajanın gönderdikleri)
    köprünün klasöründedir; HTTP ile yalnız bu alt klasörlerdeki dosyalar sunulur."""
    try:
        p = Path(yol).resolve()
    except (OSError, ValueError):
        return None
    for ad in ("derleme", "derlemeler", "teslim"):
        if (EV / ad).resolve() in p.parents and p.is_file():
            return p
    return None


TASARIM_UZANTI = {".html", ".htm", ".png", ".jpg", ".jpeg", ".webp", ".svg", ".gif"}


def _sunulur(yol: str | os.PathLike) -> Path:
    """HTTP ile sunulabilen bir dosya (http()'deki kuralların aynısı); değilse PermissionError/OSError."""
    p = teslim_yolu(yol) or guvenli_yol(yol)
    if gizli_yol(p) and not teslim_yolu(p):
        raise PermissionError(_t("bu dosya sunulmaz"))
    return p


def dogal_sira(yol) -> list:
    """ekran2 ekran10'dan önce gelsin."""
    return [(0, int(x), "") if x.isdigit() else (1, 0, x.casefold()) for x in re.split(r"(\d+)", Path(yol).name)]


def onizleme_bilgisi(yol: str) -> dict:
    """Tasarım önizlemesi için: dosyanın ve yanındaki dosyaların (css, resim, font) en son değişme zamanı
    (canlı yenileme), aynı klasördeki öteki tasarımlar (HTML ve resimler, adlarına göre)."""
    p = _sunulur(yol)
    if not p.is_file():
        raise ValueError(_t("dosya yok: {yol}", yol=yol))
    damga = p.stat().st_mtime
    kardesler = []
    try:
        with os.scandir(p.parent) as it:
            for e in it:
                try:
                    if not e.is_file():
                        continue
                    damga = max(damga, e.stat().st_mtime)
                except OSError:
                    continue
                if Path(e.name).suffix.lower() in TASARIM_UZANTI and len(kardesler) < 200:
                    kardesler.append(str(Path(e.path)))
    except OSError:
        pass
    html = [k for k in kardesler if k.lower().endswith((".html", ".htm"))]
    # Klasörde HTML varsa resimler çoğu zaman onların çıktısıdır (PNG'ye çevrilmiş): yalnız HTML'ler gezilsin.
    if p.suffix.lower() in (".html", ".htm") and html:
        kardesler = html
    kardesler.sort(key=dogal_sira)
    return {"yol": str(p), "damga": damga, "kardesler": kardesler}


# Ajanın diyagram_goster aracı: ajan JSON verir, bu şablon onu tek dosyalık, animasyonlu ve dokunulabilir bir
# HTML diyagramına çevirir (yerleşim, akan oklar, odak, hikâye modu tarayıcıda hesaplanır; dış kaynak yok).
# Şablon /*VERI*/null/*VERI*/ yerine JSON, /*YOL*/""/*YOL*/ yerine veri dosyasının göreli yolunu alır: ajan
# diyagramı güncelleyince yalnız veri dosyası (alt klasörde) değişir, sayfa yeniden yüklenmeden dönüşür.
DIYAGRAM_TURLERI = ("mimari", "akis", "sira", "zaman", "agac")
DIYAGRAM_SABLON = r"""<!doctype html>
<html lang="tr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Diyagram</title>
<style>
:root{--bg:#fafaf8;--yuzey:#fff;--cizgi:#c9c7bf;--yazi:#1f1e1b;--soluk:#6b6a64;--vurgu:#2f6fdb;
--mor:#eeedfe;--mor2:#534ab7;--mor3:#3c3489;--tur:#e1f5ee;--tur2:#0f6e56;--tur3:#085041;
--mer:#faece7;--mer2:#993c1d;--mer3:#712b13;--gri:#f1efe8;--gri2:#888780;--gri3:#444441;
--mav:#e6f1fb;--mav2:#185fa5;--mav3:#0c447c;--pem:#fbeaf0;--pem2:#993556;--pem3:#72243e;
--yesil:#3b6d11;--kehri:#b26b00;--kirmizi:#c0302f;--akis:#1d9e75;--font:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
@media (prefers-color-scheme:dark){:root{--bg:#181816;--yuzey:#22221f;--cizgi:#4a4944;--yazi:#ecebe6;--soluk:#a3a199;--vurgu:#6aa3ff;
--mor:#2e2a66;--mor2:#afa9ec;--mor3:#eeedfe;--tur:#0b3d31;--tur2:#5dcaa5;--tur3:#e1f5ee;
--mer:#5a2410;--mer2:#f0997b;--mer3:#faece7;--gri:#33332f;--gri2:#b4b2a9;--gri3:#f1efe8;
--mav:#0c3560;--mav2:#85b7eb;--mav3:#e6f1fb;--pem:#5a1c33;--pem2:#ed93b1;--pem3:#fbeaf0;
--yesil:#97c459;--kehri:#efa53a;--kirmizi:#f07c7b;--akis:#5dcaa5}}
/* el çizimi: kâğıt (koyuda kara tahta), titrek kalem çizgisi, el yazısı */
html[data-tema=el]{--bg:#fbf8ef;--yuzey:#fffdf6;--cizgi:#8d8673;--yazi:#2b2a26;--soluk:#6d675a;--akis:#d9480f;--vurgu:#d9480f;
--mor:#ece8ff;--tur:#e3f6ec;--mer:#fde9df;--gri:#f2efe6;--mav:#e4f0fb;--pem:#fbe6ef;
--font:"Segoe Print","Bradley Hand","Comic Sans MS","Chalkboard SE",cursive}
@media (prefers-color-scheme:dark){html[data-tema=el]{--bg:#1f2621;--yuzey:#26302a;--cizgi:#c9d1c3;--yazi:#f1f3ea;--soluk:#b8c0b1;--akis:#ffd166;--vurgu:#ffd166;
--mor:#2d3a33;--tur:#2d3a33;--mer:#2d3a33;--gri:#2d3a33;--mav:#2d3a33;--pem:#2d3a33;
--mor2:#e6e3ff;--mor3:#f6f5ff;--tur2:#d6f5e6;--tur3:#f2fff8;--mer2:#ffe0d2;--mer3:#fff5ef;--gri2:#e2e2dc;--gri3:#fafaf5;--mav2:#dcebff;--mav3:#f3f8ff;--pem2:#ffdbe8;--pem3:#fff3f8}}
/* blueprint: mavi teknik çizim kâğıdı */
html[data-tema=blueprint]{--bg:#0f3d6e;--yuzey:#134a84;--cizgi:#8fc0ee;--yazi:#eaf4ff;--soluk:#a9cdf0;--akis:#ffffff;--vurgu:#ffe066;
--mor:rgba(255,255,255,.06);--tur:rgba(255,255,255,.06);--mer:rgba(255,255,255,.06);--gri:rgba(255,255,255,.04);--mav:rgba(255,255,255,.06);--pem:rgba(255,255,255,.06);
--mor2:#cfe6ff;--mor3:#ffffff;--tur2:#cfe6ff;--tur3:#ffffff;--mer2:#ffd8c2;--mer3:#ffffff;--gri2:#a9cdf0;--gri3:#eaf4ff;--mav2:#cfe6ff;--mav3:#ffffff;--pem2:#ffd1e3;--pem3:#ffffff;
--yesil:#b9f18c;--kehri:#ffd166;--kirmizi:#ff8a8a;--font:ui-monospace,"SF Mono","Roboto Mono",Menlo,monospace}
/* neon: koyu zemin, parlayan kenarlar */
html[data-tema=neon]{--bg:#07070d;--yuzey:#11121b;--cizgi:#3a3d55;--yazi:#f2f3ff;--soluk:#9a9cc0;--akis:#2ef2c2;--vurgu:#ff5fa2;
--mor:#151326;--tur:#0e1d1c;--mer:#22130f;--gri:#15161f;--mav:#0e1726;--pem:#221020;
--mor2:#b18cff;--mor3:#e7dcff;--tur2:#2ef2c2;--tur3:#d6fff4;--mer2:#ff7a59;--mer3:#ffe2d8;--gri2:#8a8fa3;--gri3:#e4e6f2;--mav2:#4cc9ff;--mav3:#dcf4ff;--pem2:#ff5fa2;--pem3:#ffdcec;
--yesil:#a6ff4d;--kehri:#ffc233;--kirmizi:#ff4d6d}
*{box-sizing:border-box}
html,body{margin:0;background:var(--bg);color:var(--yazi);font:15px/1.5 var(--font);-webkit-tap-highlight-color:transparent;transition:background .4s}
html[data-tema=blueprint] #sahne{background-image:linear-gradient(rgba(255,255,255,.07) 1px,transparent 1px),linear-gradient(90deg,rgba(255,255,255,.07) 1px,transparent 1px),linear-gradient(rgba(255,255,255,.035) 1px,transparent 1px),linear-gradient(90deg,rgba(255,255,255,.035) 1px,transparent 1px);background-size:80px 80px,80px 80px,16px 16px,16px 16px}
html[data-tema=neon] .kutuK{filter:drop-shadow(0 0 3px rgba(180,140,255,.55)) drop-shadow(0 0 10px rgba(46,242,194,.18))}
html[data-tema=neon] .b path.c{stroke:#4b4f73}
header{padding:14px 16px 4px}
h1{font-size:19px;font-weight:600;margin:0}
header p{margin:4px 0 0;color:var(--soluk);font-size:14px}
#sahne{position:relative;overflow:auto;padding:8px 0 4px;touch-action:pan-x pan-y pinch-zoom}
#dunya{position:relative;transition:transform .6s cubic-bezier(.2,.8,.2,1);transform-origin:50% 40%}
#dunya.uc{transform:perspective(1100px) rotateX(var(--rx,48deg)) rotateZ(var(--rz,-24deg)) scale(.86);transition:none}
#dunya.uc svg{filter:drop-shadow(0 26px 22px rgba(0,0,0,.28))}
#sahne.uc{touch-action:none;overflow:hidden}
svg{display:block;margin:0 auto}
svg text{font-family:var(--font)}
.k{cursor:pointer;transition:opacity .3s;outline:none}
.k rect:first-child{transform-box:fill-box;transform-origin:center}
.halka,.kivilcim{transform-box:fill-box;transform-origin:center}
.k.on rect:first-child{stroke-width:2.5}
.b{transition:opacity .3s}
.b path.c{fill:none;stroke:var(--cizgi);stroke-width:1.4}
.b.on path.c{stroke:var(--vurgu);stroke-width:2.2}
.solgun{opacity:.18}
.ad{font-size:14px;font-weight:600}
.alt{font-size:12px}
.etk{font-size:12px;fill:var(--soluk)}
.grup rect{fill:none;stroke:var(--cizgi);stroke-dasharray:5 4;stroke-width:1}
.grup text{fill:var(--soluk);font-size:12px;font-weight:600}
.rozet{font-size:10.5px;font-weight:700}
.giris{opacity:0}
@media (prefers-reduced-motion:no-preference){
 .giris{animation:gir .5s cubic-bezier(.2,.8,.2,1) forwards}
 .nabiz rect:first-child{animation:nabiz 1.2s ease-in-out infinite}
}
@media (prefers-reduced-motion:reduce){.giris{opacity:1}}
@keyframes gir{from{opacity:0;transform:translateY(10px) scale(.94)}to{opacity:1;transform:none}}
@keyframes nabiz{50%{stroke-width:4}}
#alt{position:sticky;bottom:0;background:var(--bg);border-top:1px solid var(--cizgi);padding:10px 14px 14px;transition:background .4s}
.sira{display:flex;gap:8px;flex-wrap:wrap;align-items:center}
.sira + .sira{margin-top:8px}
button{font:inherit;font-size:14px;color:var(--yazi);background:var(--yuzey);border:1px solid var(--cizgi);border-radius:10px;padding:7px 12px;min-height:38px}
button.acik{border-color:var(--vurgu);color:var(--vurgu)}
button:active{transform:scale(.97)}
button[hidden]{display:none}
#araclar button{font-size:13px;padding:5px 10px;min-height:34px}
#yazi{margin:8px 0 0;min-height:22px;font-size:14px;color:var(--soluk)}
#yazi b{color:var(--yazi);font-weight:600}
#ilerleme{display:flex;gap:4px;margin-top:8px}
#ilerleme i{flex:1;height:3px;border-radius:2px;background:var(--cizgi)}
#ilerleme i.on{background:var(--vurgu)}
#harita{position:fixed;right:10px;top:10px;width:92px;border:1px solid var(--cizgi);border-radius:8px;background:var(--yuzey);opacity:.92;z-index:5;overflow:hidden}
#harita[hidden]{display:none}
#harita img{display:block;width:100%}
#harita i{position:absolute;left:0;right:0;border:2px solid var(--vurgu);border-radius:4px;background:color-mix(in srgb,var(--vurgu) 12%,transparent)}
#bildirim{position:fixed;left:50%;top:12px;transform:translate(-50%,-30px);opacity:0;background:var(--yazi);color:var(--bg);padding:8px 14px;border-radius:20px;font-size:13.5px;transition:all .35s;z-index:9;pointer-events:none;max-width:90vw;text-align:center}
#bildirim.gor{transform:translate(-50%,0);opacity:1}
/* sunum sahnesi: başlık gizlenir, diyagram ekranı doldurur, altyazı büyür */
body.sunum header{display:none}
body.sunum #sahne{height:calc(100vh - 150px);display:flex;align-items:center;justify-content:center}
body.sunum #dunya{width:100%;height:100%;display:flex;align-items:center;justify-content:center}
body.sunum svg{width:100% !important;height:100% !important;min-width:0 !important}
body.sunum #yazi{font-size:19px;line-height:1.4;color:var(--yazi);min-height:54px}
body.sunum #araclar button:not(#sunum){display:none}
body.kayit #alt .sira{visibility:hidden}
</style></head>
<body>
<header><h1 id="baslik"></h1><p id="aciklama" hidden></p></header>
<div id="sahne"><div id="dunya"></div></div>
<div id="harita" hidden><img alt=""><i></i></div>
<div id="bildirim"></div>
<div id="alt">
 <div class="sira" id="dugmeler">
  <button id="oynat" hidden></button>
  <button id="geri" hidden aria-label="geri">‹</button>
  <button id="ileri" hidden aria-label="ileri">›</button>
  <button id="yukari" hidden></button>
  <button id="asagi" hidden></button>
  <button id="sifirla" hidden></button>
 </div>
 <div class="sira" id="araclar">
  <button id="tema"></button>
  <button id="yol"></button>
  <button id="uc">3B</button>
  <button id="sunum"></button>
  <button id="video"></button>
  <button id="resim"></button>
 </div>
 <div id="ilerleme"></div>
 <p id="yazi"></p>
</div>
<script>
const VERI = /*VERI*/null/*VERI*/;
const VERI_YOLU = /*YOL*/""/*YOL*/;
(function(){
"use strict";
const ILK = VERI || {tur:"mimari",kutular:[],baglar:[]};
const EN = /^en/i.test(ILK.dil||"");
const M = EN ? {oynat:"▶ Play",dur:"❚❚ Pause",bastan:"↺ Replay",yukari:"Upstream",asagi:"Downstream",sifirla:"Show all",
  ipucu:"Tap a box to see what it connects to.",yeni:"NEW",degisti:"CHANGED",silindi:"REMOVED",sorun:"ISSUE",bos:"Nothing to draw.",
  tema:"Style",temalar:{sade:"Clean",el:"Sketch",blueprint:"Blueprint",neon:"Neon"},yol:"Route",yolBas:"Tap the start box.",yolHedef:"Now tap the target box.",
  yolYok:"No route between these boxes.",adim:"steps",sunum:"Present",sunumCik:"Exit",video:"Video",resim:"Image",kayit:"Recording…",
  kayitBitti:"Video ready",resimHazir:"Image ready",kayitYok:"This device can't record video.",guncel:"Updated",eklendi:"added",degisti2:"changed",silindi2:"removed",
  uc:"Drag to tilt."}
 : {oynat:"▶ Oynat",dur:"❚❚ Duraklat",bastan:"↺ Baştan",yukari:"Yukarı akış",asagi:"Aşağı akış",sifirla:"Tümünü göster",
  ipucu:"Bir kutuya dokun: neye bağlı olduğu görünür.",yeni:"YENİ",degisti:"DEĞİŞTİ",silindi:"SİLİNDİ",sorun:"SORUN",bos:"Çizilecek bir şey yok.",
  tema:"Görünüm",temalar:{sade:"Sade",el:"El çizimi",blueprint:"Blueprint",neon:"Neon"},yol:"Yol",yolBas:"Başlangıç kutusuna dokun.",yolHedef:"Şimdi hedef kutuya dokun.",
  yolYok:"Bu iki kutu arasında yol yok.",adim:"adım",sunum:"Sunum",sunumCik:"Çık",video:"Video",resim:"Resim",kayit:"Kaydediliyor…",
  kayitBitti:"Video hazır",resimHazir:"Resim hazır",kayitYok:"Bu cihaz video kaydedemiyor.",guncel:"Güncellendi",eklendi:"eklendi",degisti2:"değişti",silindi2:"silindi",
  uc:"Eğmek için sürükle."};
const AZ = matchMedia("(prefers-reduced-motion: reduce)").matches;
const NS = "http://www.w3.org/2000/svg";
const $ = id => document.getElementById(id);
const dunya = $("dunya");
document.documentElement.lang = EN ? "en" : "tr";
// giriş animasyonu bitince sınıfı kaldır: "forwards" opaklığı kilitler, odakta soluklaşma görünmez
document.addEventListener("animationend", e => { const t = e.target; if (t.classList && t.classList.contains("giris")) t.classList.remove("giris"); });
const RENK = {mor:"mor",tur:"tur",turkuaz:"tur",mercan:"mer",gri:"gri",mavi:"mav",pembe:"pem"};
const SIRA_RENK = ["mor","tur","mer","mav","pem"];
const DURUM = {yeni:"--yesil",degisti:"--kehri",silindi:"--kirmizi",sorun:"--kirmizi"};
const TEMALAR = ["sade","el","blueprint","neon"];
function el(ad, o, ana){ const e = document.createElementNS(NS, ad); for (const k in (o||{})) e.setAttribute(k, o[k]); if (ana) ana.appendChild(e); return e; }
function bildir(s){ const b = $("bildirim"); b.textContent = s; b.classList.add("gor"); clearTimeout(bildir.z); bildir.z = setTimeout(() => b.classList.remove("gor"), 2600); }
let tema = (() => { try { return localStorage.getItem("atolye-diyagram-tema"); } catch (e) { return null; } })() || ILK.tema || "sade";
if (!TEMALAR.includes(tema)) tema = "sade";
function temaUygula(){ if (tema === "sade") delete document.documentElement.dataset.tema; else document.documentElement.dataset.tema = tema;
  $("tema").textContent = "◐ " + M.temalar[tema]; }
temaUygula();

let A = null;  // şu an çizili diyagram

// ---- bir diyagramı çiz; "onceki" verilirse eskisinden yenisine dönüşerek geçer (doğan, kayan, dağılan kutular)
function kur(D, onceki, secenek){
secenek = secenek || {};
$("baslik").textContent = D.baslik || "";
document.title = D.baslik || "Diyagram";
$("aciklama").textContent = D.aciklama || ""; $("aciklama").hidden = !D.aciklama;
const svg = document.createElementNS(NS, "svg");
svg.setAttribute("role", "img"); svg.style.visibility = "hidden";
const eskiRect = new Map();
if (onceki){
  const es = onceki.svg, eb = es.getBoundingClientRect(), db = dunya.getBoundingClientRect();
  for (const [id, e] of onceki.harita) eskiRect.set(id, e.rect);
  Object.assign(es.style, {position:"absolute", left:(eb.left - db.left) + "px", top:(eb.top - db.top) + "px", width:eb.width + "px", minWidth:"0", pointerEvents:"none"});
  dunya.insertBefore(svg, es);
} else { dunya.innerHTML = ""; dunya.appendChild(svg); }
const olcer = el("text", {class:"ad", x:-999, y:-999}, svg);
function genislik(s, sinif){ olcer.setAttribute("class", sinif); olcer.textContent = s; return olcer.getComputedTextLength(); }
function sar(s, sinif, en){
  const kel = String(s||"").split(/\s+/).filter(Boolean), sat = []; let a = "";
  for (const k of kel){ const d = a ? a+" "+k : k; if (a && genislik(d, sinif) > en){ sat.push(a); a = k; } else a = d; }
  if (a) sat.push(a);
  if (sat.length > 3){ sat.length = 3; sat[2] = sat[2].replace(/\s*\S*$/, "") + "…"; }
  return sat;
}
const eskiK = onceki ? onceki.harita : new Map();
const morf = !!onceki && !AZ;

// ---- veri
const tur = String(D.tur||"mimari").toLowerCase();
const kutular = (D.kutular||[]).filter(k => k && k.id != null).map((k,i) => ({...k, id:String(k.id), i}));
const harita = new Map(kutular.map(k => [k.id, k]));
const gruplar = new Map((D.gruplar||[]).map((g,i) => [String(g.id), {...g, i}]));
let baglar = (D.baglar||[]).map((b,i) => ({...b, kaynak:String(b.kaynak), hedef:String(b.hedef), i}))
  .filter(b => harita.has(b.kaynak) && harita.has(b.hedef));
if (tur === "agac") for (const k of kutular) if (k.ust != null && harita.has(String(k.ust)) && !baglar.some(b => b.hedef === k.id))
  baglar.push({kaynak:String(k.ust), hedef:k.id, i:baglar.length});
function renkOf(k){
  if (k.renk && RENK[k.renk]) return RENK[k.renk];
  if (k.grup != null && gruplar.has(String(k.grup))) return SIRA_RENK[gruplar.get(String(k.grup)).i % SIRA_RENK.length];
  return k.tip === "dis" ? "gri" : (tur === "sira" ? "mor" : "tur");
}
const imza = k => JSON.stringify([k.ad, k.alt, k.durum, k.renk, k.grup, k.detay]);

// ---- kutu ölçüleri
const ENMAX = tur === "sira" ? 120 : 190;
for (const k of kutular){
  k.adS = sar(k.ad || k.id, "ad", ENMAX);
  k.altS = k.alt ? sar(k.alt, "alt", ENMAX) : [];
  let w = 0; for (const s of k.adS) w = Math.max(w, genislik(s, "ad")); for (const s of k.altS) w = Math.max(w, genislik(s, "alt"));
  k.w = Math.max(tur === "sira" ? 84 : 110, Math.ceil(w) + 28);
  k.h = 18 + k.adS.length*18 + k.altS.length*16 + (k.durum ? 6 : 0);
  if (k.h < 46) k.h = 46;
}

let G = 0, Y = 0; // içerik genişliği/yüksekliği
const katman = el("g", {}, svg), bagK = el("g", {}, katman), kutuK = el("g", {class:"kutuK"}, katman);
const grupK = el("g", {}, katman); katman.insertBefore(grupK, bagK);
if (tema === "el"){ bagK.setAttribute("filter", "url(#kalem)"); grupK.setAttribute("filter", "url(#kalem)"); }

function kutuCiz(k, gecikme){
  const r = renkOf(k);
  const g = el("g", {class:"k" + (morf || secenek.sessiz ? "" : " giris"), id:"kutu-"+k.id, "aria-label":(k.ad||k.id)+(k.alt?": "+k.alt:""), tabindex:0}, kutuK);
  g.style.animationDelay = (AZ?0:gecikme)+"ms";
  g.style.transformBox = "fill-box"; g.style.transformOrigin = "center";
  const rr = el("rect", {x:k.x-k.w/2, y:k.y-k.h/2, width:k.w, height:k.h, rx:tema === "el" ? 6 : 10,
    fill:`var(--${r})`, stroke: k.durum && DURUM[k.durum] ? `var(${DURUM[k.durum]})` : `var(--${r}2)`, "stroke-width":k.durum?1.8:(tema === "el" ? 1.6 : 1)}, g);
  if (k.durum === "silindi") rr.setAttribute("stroke-dasharray", "5 4");
  if (tema === "el") rr.setAttribute("filter", "url(#kalem)");
  let y = k.y - k.h/2 + 14 + (k.durum ? 4 : 0);
  if (k.durum && DURUM[k.durum]){
    const t = M[k.durum] || k.durum, tw = genislik(t, "rozet") + 12;
    el("rect", {x:k.x+k.w/2-tw-6, y:k.y-k.h/2-9, width:tw, height:17, rx:8.5, fill:`var(${DURUM[k.durum]})`}, g);
    const tt = el("text", {x:k.x+k.w/2-6-tw/2, y:k.y-k.h/2+0.5, "text-anchor":"middle", "dominant-baseline":"central", class:"rozet", fill:"var(--bg)"}, g);
    tt.textContent = t;
  }
  for (const s of k.adS){ const t = el("text", {x:k.x, y:y+4, "text-anchor":"middle", "dominant-baseline":"central", class:"ad", fill:`var(--${r}3)`}, g); t.textContent = s; if (k.durum==="silindi") t.setAttribute("text-decoration","line-through"); y += 18; }
  for (const s of k.altS){ const t = el("text", {x:k.x, y:y+3, "text-anchor":"middle", "dominant-baseline":"central", class:"alt", fill:`var(--${r}2)`}, g); t.textContent = s; y += 16; }
  k.g = g;
  g.addEventListener("click", () => dokun(k.id));
  g.addEventListener("keydown", e => { if (e.key === "Enter") dokun(k.id); });
}

function okUcu(){
  const d = el("defs", {}, svg);
  for (const [ad, renk] of [["ok","var(--cizgi)"],["okv","var(--vurgu)"]]){
    const m = el("marker", {id:ad, viewBox:"0 0 10 10", refX:9, refY:5, markerWidth:7, markerHeight:7, orient:"auto-start-reverse"}, d);
    el("path", {d:"M1 1L9 5L1 9", fill:"none", stroke:renk, "stroke-width":1.6, "stroke-linecap":"round", "stroke-linejoin":"round"}, m);
  }
  // el çizimi: kalemin titrek çizgisi
  const f = el("filter", {id:"kalem", x:"-5%", y:"-5%", width:"110%", height:"110%"}, d);
  el("feTurbulence", {type:"fractalNoise", baseFrequency:"0.035", numOctaves:"2", seed:"3", result:"g"}, f);
  el("feDisplacementMap", {in:"SourceGraphic", in2:"g", scale:"3.2", xChannelSelector:"R", yChannelSelector:"G"}, f);
  svg.insertBefore(d, svg.firstChild);
}

function bagCiz(b, d, ex, ey, gecikme){
  const g = el("g", {class:"b" + (morf || secenek.sessiz ? "" : " giris"), id:"bag-"+b.i}, bagK);
  g.style.animationDelay = (AZ?0:gecikme)+"ms";
  const p = el("path", {class:"c", d, "marker-end":"url(#ok)"}, g);
  if (b.kesik) p.setAttribute("stroke-dasharray", "6 5");
  if (b.etiket && ex != null){
    const tw = genislik(b.etiket, "etk") + 10;
    el("rect", {x:ex-tw/2, y:ey-9, width:tw, height:18, rx:6, fill:"var(--bg)"}, g);
    const t = el("text", {x:ex, y:ey, "text-anchor":"middle", "dominant-baseline":"central", class:"etk"}, g); t.textContent = b.etiket;
  }
  b.g = g; b.p = p;
}

// ---- yerleşimler
function katmanli(){
  const saga = D.yon === "saga";
  const ids = kutular.map(k => k.id);
  const gercek = baglar.filter(b => b.kaynak !== b.hedef);
  // 1) döngüleri kır (DFS geri kenarları), en uzun yol katmanlaması
  const dur = new Map(), ters0 = new Set();
  function dfs(u){ dur.set(u,1); for (const b of gercek) if (b.kaynak === u){ const v = b.hedef; if (dur.get(v) === 1) ters0.add(b.i); else if (!dur.has(v)) dfs(v); } dur.set(u,2); }
  for (const i of ids.filter(i => !gercek.some(b => b.hedef === i)).concat(ids)) if (!dur.has(i)) dfs(i);
  const gir = new Map(ids.map(i => [i, []])), cik = new Map(ids.map(i => [i, []]));
  for (const b of gercek){ const [a,c] = ters0.has(b.i) ? [b.hedef,b.kaynak] : [b.kaynak,b.hedef]; cik.get(a).push(c); gir.get(c).push(a); }
  const kat = new Map(), say = new Map(ids.map(i => [i, gir.get(i).length])), q = ids.filter(i => !say.get(i));
  while (q.length){ const u = q.shift(); let l = 0; for (const p of gir.get(u)) l = Math.max(l, kat.get(p)+1); kat.set(u, l); for (const v of cik.get(u)){ say.set(v, say.get(v)-1); if (!say.get(v)) q.push(v); } }
  for (const i of ids) if (!kat.has(i)) kat.set(i, 0);
  // 2) gruplar bant olur: her grup ardışık katmanları tek başına kaplar (çerçeveler çakışmaz, dar ekrana sığar)
  const grupOf = k => k.grup != null && gruplar.has(String(k.grup)) ? String(k.grup) : null;
  const bantli = kutular.some(grupOf);
  if (bantli){
    const birim = new Map();
    for (const k of kutular){ const a = grupOf(k) || ("~" + k.id); if (!birim.has(a)) birim.set(a, []); birim.get(a).push(k); }
    const liste = [...birim.entries()].map(([a, ks]) => ({a, ks, ort: ks.reduce((s,k) => s + kat.get(k.id), 0)/ks.length, ilk: Math.min(...ks.map(k => k.i))}));
    liste.sort((x,y) => (x.ort - y.ort) || (x.ilk - y.ilk));
    let ofs = 0;
    for (const b of liste){
      const farkli = [...new Set(b.ks.map(k => kat.get(k.id)))].sort((x,y) => x-y);
      for (const k of b.ks) kat.set(k.id, ofs + farkli.indexOf(kat.get(k.id)));
      if (!b.a.startsWith("~")) gruplar.get(b.a).bant = [ofs, ofs + farkli.length - 1];
      ofs += farkli.length;
    }
  }
  // 3) kenar yönleri katmana göre: ileri, ters (yukarı giden) ya da yatay (aynı katman)
  const dugum = new Map(kutular.map(k => [k.id, {id:k.id, k, kat:kat.get(k.id), w:k.w, h:k.h}]));
  const zincir = new Map(); let n = 0;
  for (const b of gercek){
    const ka = kat.get(b.kaynak), kh = kat.get(b.hedef);
    if (ka === kh){ zincir.set(b.i, {yatay:true}); continue; }
    const ters = ka > kh, [a, c] = ters ? [b.hedef, b.kaynak] : [b.kaynak, b.hedef];
    const yol = [a];
    for (let l = kat.get(a)+1; l < kat.get(c); l++){ const id = "~"+(n++); dugum.set(id, {id, kat:l, w:10, h:10, sahte:true}); yol.push(id); }
    yol.push(c); zincir.set(b.i, {yol, ters});
  }
  const L = Math.max(0, ...[...dugum.values()].map(d => d.kat)) + 1;
  const kats = Array.from({length:L}, () => []);
  for (const d of dugum.values()) kats[d.kat].push(d);
  const kom = new Map([...dugum.keys()].map(i => [i, {ust:[], alt:[]}]));
  for (const z of zincir.values()) if (z.yol) for (let j = 0; j+1 < z.yol.length; j++){ kom.get(z.yol[j]).alt.push(z.yol[j+1]); kom.get(z.yol[j+1]).ust.push(z.yol[j]); }
  // 4) katman içi sıra: ağırlık merkezi, birkaç tur
  kats.forEach(K => { K.sort((a,b) => (a.k?a.k.i:1e9) - (b.k?b.k.i:1e9)); K.forEach((d,j) => d.o = j); });
  for (let t = 0; t < 8; t++){
    const asagi = t % 2 === 0, sira = asagi ? [...kats.keys()].slice(1) : [...kats.keys()].reverse().slice(1);
    for (const l of sira){ const K = kats[l];
      for (const d of K){ const ks = asagi ? kom.get(d.id).ust : kom.get(d.id).alt; d.bc = ks.length ? ks.reduce((s,i) => s + dugum.get(i).o, 0)/ks.length : d.o; }
      K.sort((a,b) => a.bc - b.bc); K.forEach((d,j) => d.o = j); }
  }
  // 5) konumlar: katmanlar ana eksende, katman içi çapraz eksende ortalı; sonra komşulara doğru çakışmasız kaydır
  const ARA = saga ? 26 : 22, KATA = saga ? 84 : 62, BANT = 34;
  const capraz = d => saga ? d.h : d.w, anaB = d => saga ? d.w : d.h;
  const enB = K => K.reduce((s,d) => s + capraz(d), 0) + ARA*Math.max(0, K.length-1);
  const maxB = Math.max(...kats.map(enB));
  const sol = 30 + (bantli && saga ? 0 : (bantli ? 14 : 0));
  let ana = 30; const anaKonum = [];
  for (let l = 0; l < L; l++){
    const K = kats[l];
    if (bantli && [...gruplar.values()].some(g => g.bant && g.bant[0] === l)) ana += BANT - 8;
    const kal = Math.max(10, ...K.map(anaB)); anaKonum[l] = [ana, ana + kal];
    let p = sol + (maxB - enB(K))/2;
    for (const d of K){ const b = capraz(d); if (saga){ d.y = p + b/2; d.x = ana + kal/2; } else { d.x = p + b/2; d.y = ana + kal/2; } p += b + ARA; }
    ana += kal + KATA;
    if (bantli && [...gruplar.values()].some(g => g.bant && g.bant[1] === l)) ana += 10;
  }
  const cK = d => saga ? d.y : d.x, cSet = (d, v) => { if (saga) d.y = v; else d.x = v; };
  for (let it = 0; it < 6; it++){
    const sira = it % 2 === 0 ? kats : kats.slice().reverse();
    for (const K of sira){
      for (const d of K){ const ks = kom.get(d.id).ust.concat(kom.get(d.id).alt); d.hd = ks.length ? ks.reduce((s,i) => s + cK(dugum.get(i)), 0)/ks.length : null; }
      for (let j = 0; j < K.length; j++){ const d = K[j]; if (d.hd == null) continue;
        const b = capraz(d), once = K[j-1], sonra = K[j+1];
        const lo = once ? cK(once) + capraz(once)/2 + ARA + b/2 : sol + b/2;
        const hi = sonra ? cK(sonra) - capraz(sonra)/2 - ARA - b/2 : Infinity;
        cSet(d, Math.max(lo, Math.min(hi, d.hd))); }
    }
  }
  for (const d of dugum.values()) if (d.k){ d.k.x = d.x; d.k.y = d.y; }
  let mx = 0, my = 0; for (const d of dugum.values()){ mx = Math.max(mx, d.x + d.w/2); my = Math.max(my, d.y + d.h/2); }
  G = mx + 30; Y = my + 30;
  // 6) grup çerçeveleri: bandın tüm genişliği (aşağı) ya da yüksekliği (sağa)
  for (const [gid, gr] of gruplar){
    if (!gr.bant) continue;
    const [b0, b1] = gr.bant; const a0 = anaKonum[b0][0] - BANT + 6, a1 = anaKonum[b1][1] + 12;
    const g = el("g", {class:"grup giris"}, grupK);
    if (saga){ el("rect", {x:a0 + 8, y:14, width:a1 - a0 - 8, height:my + 2, rx:14}, g); const t = el("text", {x:a0 + 20, y:30}, g); t.textContent = gr.ad || gid; }
    else { el("rect", {x:14, y:a0 + 8, width:mx + 2, height:a1 - a0 - 8, rx:14}, g); const t = el("text", {x:26, y:a0 + 24}, g); t.textContent = gr.ad || gid; }
  }
  if (bantli){ if (saga) Y += 4; else G += 4; }
  // 7) kenarlar
  baglar.forEach((b, sir) => {
    const gec = 250 + sir*50;
    if (b.kaynak === b.hedef){ const k = harita.get(b.kaynak), x = k.x + k.w/2, y = k.y;
      bagCiz(b, `M${x} ${y-8} C${x+40} ${y-30} ${x+40} ${y+30} ${x} ${y+8}`, x+44, y, gec); G = Math.max(G, x + 80); return; }
    const z = zincir.get(b.i);
    if (z.yatay){ const a = harita.get(b.kaynak), c = harita.get(b.hedef);
      if (saga){ const yon = c.y > a.y ? 1 : -1, y0 = a.y + yon*a.h/2, y1 = c.y - yon*c.h/2; bagCiz(b, `M${a.x} ${y0} C${a.x} ${(y0+y1)/2} ${c.x} ${(y0+y1)/2} ${c.x} ${y1}`, (a.x+c.x)/2, (y0+y1)/2, gec); }
      else { const yon = c.x > a.x ? 1 : -1, x0 = a.x + yon*a.w/2, x1 = c.x - yon*c.w/2; bagCiz(b, `M${x0} ${a.y} C${(x0+x1)/2} ${a.y} ${(x0+x1)/2} ${c.y} ${x1} ${c.y}`, (x0+x1)/2, (a.y+c.y)/2 - 12, gec); }
      return; }
    let yol = z.yol.map(id => dugum.get(id));
    const pts = yol.map((d, j) => {
      if (d.sahte) return [d.x, d.y];
      const bas = j === 0;
      return saga ? [d.x + (bas ? d.w/2 : -d.w/2), d.y] : [d.x, d.y + (bas ? d.h/2 : -d.h/2)];
    });
    // geri (yukarı) giden bağ yandan dolaşır: aynı iki kutu arasındaki ileri bağın üstüne binmesin
    const kay = z.ters ? 12 : 0, bukum = z.ters ? 30 : 0;
    if (z.ters){ pts.reverse(); for (const p of pts){ if (saga) p[1] += kay; else p[0] += kay; } }
    let dd = `M${pts[0][0]} ${pts[0][1]}`;
    for (let j = 1; j < pts.length; j++){ const [x0,y0] = pts[j-1], [x1,y1] = pts[j];
      if (saga){ const m = (x0+x1)/2; dd += ` C${m} ${y0+bukum} ${m} ${y1+bukum} ${x1} ${y1}`; } else { const m = (y0+y1)/2; dd += ` C${x0+bukum} ${m} ${x1+bukum} ${m} ${x1} ${y1}`; } }
    const j = Math.floor((pts.length-1)/2), o = pts[j], s2 = pts[j+1] || o;
    bagCiz(b, dd, (o[0]+s2[0])/2 + (saga ? 0 : bukum*0.75), (o[1]+s2[1])/2 + (saga ? bukum*0.75 : 0), gec);
  });
  const sira = kutular.slice().sort((a,b) => saga ? (a.x-b.x)||(a.y-b.y) : (a.y-b.y)||(a.x-b.x));
  sira.forEach((k, j) => kutuCiz(k, j*55));
}

function siraDiyagrami(){
  const ARA = 26; let x = 30;
  for (const k of kutular){ k.x = x + k.w/2; k.y = 30 + k.h/2; x += k.w + ARA; }
  const ust = 30 + Math.max(...kutular.map(k => k.h));
  let y = ust + 34;
  const cizgiK = el("g", {}, bagK);
  baglar.forEach((b, j) => { b.y = y; y += b.etiket ? 52 : 40; });
  const alt = y + 4;
  for (const k of kutular){ el("line", {x1:k.x, y1:30+k.h, x2:k.x, y2:alt, stroke:"var(--cizgi)", "stroke-dasharray":"4 5"}, cizgiK); }
  baglar.forEach((b, j) => {
    const a = harita.get(b.kaynak), c = harita.get(b.hedef);
    let d, ex, ey;
    if (a === c){ d = `M${a.x} ${b.y-6} h40 v20 h-36`; ex = a.x + 46; ey = b.y - 16; }
    else { const yon = c.x > a.x ? 1 : -1; d = `M${a.x + yon*4} ${b.y} L${c.x - yon*6} ${b.y}`; ex = (a.x+c.x)/2; ey = b.y - 15; }
    if (b.donus) b.kesik = true;
    bagCiz(b, d, b.etiket ? ex : null, ey, 300 + j*120);
  });
  G = x + 4; Y = alt + 24;
  kutular.forEach((k, j) => kutuCiz(k, j*60));
}

function zamanCizelgesi(){
  const orta = 34; let y = 30;
  const sirali = kutular.slice();
  const cizgi = el("line", {x1:orta, y1:24, x2:orta, y2:24, stroke:"var(--cizgi)", "stroke-width":2}, bagK);
  for (const k of sirali){ k.zamanS = k.zaman ? String(k.zaman) : ""; k.x = orta + 26 + k.w/2; k.y = y + (k.zamanS ? 20 : 0) + k.h/2; y = k.y + k.h/2 + 22; }
  cizgi.setAttribute("y2", y - 12);
  sirali.forEach((k, j) => {
    const g = el("g", {class:"giris"}, bagK); g.style.animationDelay = (AZ?0:j*90)+"ms";
    el("circle", {cx:orta, cy:k.y, r:6, fill:"var(--bg)", stroke: k.durum && DURUM[k.durum] ? `var(${DURUM[k.durum]})` : "var(--vurgu)", "stroke-width":2.5}, g);
    el("line", {x1:orta+7, y1:k.y, x2:k.x-k.w/2, y2:k.y, stroke:"var(--cizgi)"}, g);
    if (k.zamanS){ const t = el("text", {x:k.x-k.w/2, y:k.y-k.h/2-9, class:"etk", "font-weight":600}, g); t.textContent = k.zamanS; }
    k.x = k.x; kutuCiz(k, j*90);
  });
  G = Math.max(...kutular.map(k => k.x + k.w/2)) + 30; Y = y + 10;
  // kutular solda hizalı görünsün
}

function agac(){
  const cocuk = new Map(kutular.map(k => [k.id, []])), ust = new Map();
  for (const b of baglar){ if (!ust.has(b.hedef)){ ust.set(b.hedef, b.kaynak); cocuk.get(b.kaynak).push(b.hedef); } }
  const kokler = kutular.filter(k => !ust.has(k.id)).map(k => k.id);
  // dikey girintili ağaç: dar ekrana uygun
  let y = 30; const GIR = 26; const sira = [];
  (function gez(ids, d){ for (const id of ids){ const k = harita.get(id); k.x = 30 + d*GIR + k.w/2; k.y = y + k.h/2; y += k.h + 14; sira.push(k); gez(cocuk.get(id), d+1); } })(kokler, 0);
  baglar.forEach((b, j) => { if (ust.get(b.hedef) !== b.kaynak) return; const a = harita.get(b.kaynak), c = harita.get(b.hedef);
    const x = a.x - a.w/2 + 12; bagCiz(b, `M${x} ${a.y + a.h/2} L${x} ${c.y - 6} Q${x} ${c.y} ${x+6} ${c.y} L${c.x - c.w/2} ${c.y}`, null, null, 200 + j*50); });
  sira.forEach((k, j) => kutuCiz(k, j*50));
  G = Math.max(...kutular.map(k => k.x + k.w/2)) + 30; Y = y + 16;
}


okUcu();
if (!kutular.length){ $("yazi").textContent = M.bos; }
else if (tur === "sira") siraDiyagrami();
else if (tur === "zaman") zamanCizelgesi();
else if (tur === "agac") agac();
else katmanli();
olcer.remove();
const VB0 = [0, 0, Math.ceil(G), Math.ceil(Y)];
svg.setAttribute("viewBox", VB0.join(" "));
// Genişlik CSS ile: sayfa yüklenirken WebView'in genişliği henüz doğru olmayabilir (innerWidth). Ekranı doldurur,
// küçük diyagram en çok 1,4 kat büyür, büyüğü 0,62 kattan fazla küçülmez (o zaman yana kayar).
svg.style.width = `min(100%, ${Math.ceil(G*1.4)}px)`; svg.style.minWidth = `${Math.ceil(G*0.62)}px`; svg.style.height = "auto";
svg.style.visibility = "";

// ---- hareket: akışın başından çıkan parlak sinyal oklar boyunca sırayla ilerler, arkasında sönen bir iz
// bırakır; vardığı kutuda halka yayılır, kutu parlar, sonra oradan çıkan oklara dağılır. Döngü sürer.
const HAREKET = !AZ && D.animasyon !== "yok" && kutular.length > 0 && typeof Element.prototype.animate === "function";
const ISIK = getComputedStyle(document.documentElement).getPropertyValue("--akis").trim() || "#1d9e75";
const EGRI = "cubic-bezier(.45,.05,.35,1)";
const varis = new Map();  // kutu id → sinyalin vardığı saniye
const GIRIS = morf ? 1.4 : 0.9;
const animler = [];
function zamanla(){
  const HIZ = 240, sure = b => Math.max(0.45, Math.min(1.3, b.L / HIZ));
  for (const b of baglar) if (b.p) b.L = b.p.getTotalLength();
  if (tur === "sira"){ let t = 0; for (const b of baglar){ if (!b.p) continue; b.t0 = t; b.t1 = t + sure(b); t = b.t1 + 0.12;
      if (!varis.has(b.kaynak)) varis.set(b.kaynak, b.t0); varis.set(b.hedef, b.t1); } return; }
  if (tur === "zaman"){ kutular.forEach((k, j) => varis.set(k.id, j*0.55)); return; }
  const gir = new Set(baglar.filter(b => b.kaynak !== b.hedef).map(b => b.hedef));
  let kok = kutular.filter(k => !gir.has(k.id)).map(k => k.id); if (!kok.length) kok = [kutular[0].id];
  for (const id of kok) varis.set(id, 0);
  const bekleyen = new Set(baglar.filter(b => b.p));
  for (let n = 0; n < baglar.length + kutular.length + 2 && bekleyen.size; n++){
    let en = null; for (const b of bekleyen){ if (!varis.has(b.kaynak)) continue; if (!en || varis.get(b.kaynak) < varis.get(en.kaynak)) en = b; }
    if (!en){ const b = bekleyen.values().next().value; varis.set(b.kaynak, Math.max(0, ...varis.values()) + 0.3); continue; }
    bekleyen.delete(en); en.t0 = varis.get(en.kaynak) + 0.08; en.t1 = en.t0 + sure(en);
    if (!varis.has(en.hedef) || varis.get(en.hedef) > en.t1) varis.set(en.hedef, en.t1);
  }
  for (const k of kutular) if (!varis.has(k.id)) varis.set(k.id, Math.max(0, ...varis.values()) + 0.2);
}
function isikYolu(b, ters, ana){  // bir bağın üstünde kayan parlak kuyruk ve iz (yolu kendi döngüsünde ya da bir kez)
  const L = b.L || b.p.getTotalLength(), C = Math.min(34, L*0.45), d = b.p.getAttribute("d");
  const iz = el("path", {d, fill:"none", stroke:ISIK, "stroke-width":2.6, "stroke-linecap":"round", "stroke-dasharray":`${L} ${L}`, "stroke-dashoffset":ters ? -L : L, opacity:0, "pointer-events":"none"}, ana || b.g);
  const kuy = el("path", {d, fill:"none", stroke:ISIK, "stroke-width":5, "stroke-linecap":"round", "stroke-dasharray":`${C} ${L+C}`, "stroke-dashoffset":C, opacity:0, "pointer-events":"none"}, ana || b.g);
  kuy.style.filter = `drop-shadow(0 0 5px ${ISIK}) drop-shadow(0 0 2px ${ISIK})`;
  if (!ana){ b.g.insertBefore(iz, b.p.nextSibling); b.g.insertBefore(kuy, iz.nextSibling); }  // etiketin altında kalsın
  return {iz, kuy, L, C, bas: ters ? -L : C, bit: ters ? C : -L, izBas: ters ? -L : L};
}
function halka(x, y, ana, r){ return el("circle", {cx:x, cy:y, r:r||16, fill:"none", stroke:ISIK, "stroke-width":2, opacity:0, class:"halka", "pointer-events":"none"}, ana); }
function parla(k){ return k.g.querySelector("rect"); }
function oyna(){
  zamanla();
  const T = Math.max(2.4, Math.max(0, ...varis.values(), ...baglar.map(b => b.t1 || 0)) + 1.8);
  const ms = T * 1000, o = x => Math.max(0, Math.min(1, x / T)), opt = {duration: ms, iterations: Infinity, delay: GIRIS*1000};
  for (const b of baglar){
    if (!b.p || b.t0 == null) continue;
    const {iz, kuy, L, C} = isikYolu(b), s0 = o(b.t0), s1 = o(b.t1), son = o(b.t1 + 0.8);
    animler.push(iz.animate([{offset:0, strokeDashoffset:L, opacity:0}, {offset:s0, strokeDashoffset:L, opacity:0},
      {offset:Math.min(s1, s0+0.001), strokeDashoffset:L, opacity:0.5, easing:EGRI}, {offset:s1, strokeDashoffset:0, opacity:0.5},
      {offset:Math.max(s1, son), strokeDashoffset:0, opacity:0}, {offset:1, strokeDashoffset:0, opacity:0}], opt));
    animler.push(kuy.animate([{offset:0, strokeDashoffset:C, opacity:0}, {offset:s0, strokeDashoffset:C, opacity:0},
      {offset:Math.min(s1, s0+0.001), strokeDashoffset:C, opacity:1, easing:EGRI}, {offset:s1, strokeDashoffset:-L, opacity:1},
      {offset:Math.min(1, s1+0.001), strokeDashoffset:-L, opacity:0}, {offset:1, strokeDashoffset:-L, opacity:0}], opt));
    const u = b.p.getPointAtLength(L), h = halka(u.x, u.y, b.g);
    animler.push(h.animate([{offset:0, opacity:0, transform:"scale(.15)"}, {offset:s1, opacity:0, transform:"scale(.15)"},
      {offset:Math.min(1, s1+0.001), opacity:0.8, transform:"scale(.15)", easing:"ease-out"}, {offset:Math.max(s1, o(b.t1+0.7)), opacity:0, transform:"scale(1.3)"},
      {offset:1, opacity:0, transform:"scale(1.3)"}], opt));
  }
  for (const k of kutular){
    if (!varis.has(k.id)) continue;
    const a = o(varis.get(k.id));
    animler.push(parla(k).animate([{offset:0, filter:"none", transform:"scale(1)"}, {offset:a, filter:"none", transform:"scale(1)"},
      {offset:Math.min(1, o(varis.get(k.id)+0.18)), filter:`drop-shadow(0 0 9px ${ISIK})`, transform:"scale(1.06)"},
      {offset:Math.min(1, o(varis.get(k.id)+0.9)), filter:"none", transform:"scale(1)"}, {offset:1, filter:"none", transform:"scale(1)"}], opt));
  }
}
function ciz(gecikme){  // oklar sırayla çizilerek belirir
  for (const b of baglar){
    if (!b.p || b.kesik) continue; const L = b.p.getTotalLength();
    b.p.animate([{strokeDasharray:`${L} ${L}`, strokeDashoffset:L}, {strokeDasharray:`${L} ${L}`, strokeDashoffset:0}],
      {duration:650, delay:(gecikme||250) + (b.t0 || 0)*260, easing:"cubic-bezier(.3,.7,.2,1)", fill:"backwards"});
  }
  if (tema === "el") for (const k of kutular){  // kalemle çiziliyormuş gibi: kutu kenarları da çizilerek gelir
    const r = parla(k), L = 2*(k.w + k.h);
    r.animate([{strokeDasharray:`${L} ${L}`, strokeDashoffset:L, fillOpacity:0}, {strokeDasharray:`${L} ${L}`, strokeDashoffset:0, fillOpacity:0, offset:.75}, {strokeDasharray:`${L} ${L}`, strokeDashoffset:0, fillOpacity:1}],
      {duration:900, delay:(gecikme||100) + (varis.get(k.id) || 0)*220, easing:"ease-in-out", fill:"backwards"});
  }
}
if (HAREKET){ oyna(); if (!morf) ciz(); }

// ---- dönüşüm: eski diyagramdan yenisine. Kalan kutular yeni yerine kayar, değişenler parlar, yeniler halkayla
// doğar, silinenler kıvılcımlarla dağılır; eski oklar söner, yenileri çizilerek gelir.
let ozet = null;
if (onceki){
  const yeni = [], degisen = [], silinen = [];
  for (const k of kutular){ const e = eskiK.get(k.id); if (!e) yeni.push(k); else if (e.imza !== imza(k)) degisen.push(k); }
  for (const [id, e] of eskiK) if (!harita.has(id)) silinen.push(e);
  ozet = {yeni: yeni.length, degisen: degisen.length, silinen: silinen.length};
  const es = onceki.svg;
  if (!morf){ es.remove(); }
  else {
    // eski yerinde sabit (üstte, dokunulmaz); kalan kutular eski ekran konumlarından yenilerine kayar
    const olc = svg.getBoundingClientRect().width / VB0[2];
    for (const k of kutular){
      const e = eskiK.get(k.id); if (!e) continue;
      const er = eskiRect.get(k.id), nr = k.g.getBoundingClientRect();
      const dx = ((er.left + er.width/2) - (nr.left + nr.width/2)) / olc, dy = ((er.top + er.height/2) - (nr.top + nr.height/2)) / olc;
      if (e.g) e.g.remove();
      if (Math.abs(dx) + Math.abs(dy) > 1) k.g.animate([{transform:`translate(${dx}px,${dy}px)`}, {transform:"none"}], {duration:750, easing:"cubic-bezier(.5,0,.2,1)"});
    }
    for (const k of degisen){
      parla(k).animate([{filter:"none"}, {filter:`drop-shadow(0 0 12px ${ISIK}) brightness(1.15)`, offset:.35}, {filter:"none"}], {duration:1100, delay:700});
      k.g.animate([{transform:"scale(1)"}, {transform:"scale(1.1)", offset:.35}, {transform:"scale(1)"}], {duration:700, delay:700, easing:"cubic-bezier(.3,1.6,.5,1)"});
    }
    yeni.forEach((k, j) => {
      k.g.animate([{transform:"scale(.2)", opacity:0}, {transform:"scale(1.12)", opacity:1, offset:.6}, {transform:"scale(1)", opacity:1}],
        {duration:650, delay:500 + j*90, easing:"cubic-bezier(.3,1.4,.5,1)", fill:"backwards"});
      const h = halka(k.x, k.y, kutuK, Math.max(k.w, k.h)*0.6); kutuK.insertBefore(h, kutuK.firstChild);
      h.animate([{opacity:0.9, transform:"scale(.3)"}, {opacity:0, transform:"scale(1.6)"}], {duration:900, delay:560 + j*90, easing:"ease-out", fill:"backwards"})
        .finished.then(() => h.remove(), () => {});
    });
    // silinenler: eski katmanda büzülüp dağılır, etrafa kıvılcımlar saçılır
    for (const e of silinen){
      if (!e.g) continue;
      e.g.style.transformBox = "fill-box"; e.g.style.transformOrigin = "center";
      e.g.animate([{transform:"scale(1)", opacity:1, filter:"none"}, {transform:"scale(.55) rotate(-4deg)", opacity:0, filter:"blur(3px)"}], {duration:650, easing:"ease-in", fill:"forwards"});
      const kv = el("g", {}, es);
      for (let i = 0; i < 10; i++){
        const a = (i/10)*Math.PI*2, r = 26 + (i%3)*10;
        const c = el("circle", {cx:e.x, cy:e.y, r:2.6, fill:ISIK, class:"kivilcim"}, kv);
        c.animate([{transform:"translate(0,0)", opacity:1}, {transform:`translate(${Math.cos(a)*r}px,${Math.sin(a)*r}px)`, opacity:0}], {duration:700, delay:120, easing:"cubic-bezier(.2,.8,.3,1)", fill:"both"});
      }
    }
    // eski oklar ve çerçeveler söner
    for (const g of es.querySelectorAll(".b, .grup")) g.animate([{opacity:1}, {opacity:0}], {duration:350, fill:"forwards"});
    for (const g of svg.querySelectorAll(".grup")) g.animate([{opacity:0}, {opacity:1}], {duration:500, delay:500, fill:"backwards"});
    for (const b of baglar) if (b.g) b.g.animate([{opacity:0}, {opacity:1}], {duration:400, delay:450, fill:"backwards"});
    if (HAREKET) ciz(520);
    setTimeout(() => es.remove(), 1300);
    const parca = [];
    if (yeni.length) parca.push(`${yeni.length} ${M.eklendi}`);
    if (degisen.length) parca.push(`${degisen.length} ${M.degisti2}`);
    if (silinen.length) parca.push(`${silinen.length} ${M.silindi2}`);
    bildir(M.guncel + (parca.length ? ": " + parca.join(", ") : ""));
  }
}

// ---- kamera: hikâye adımlarında ve yol izlemede görüntü ilgili kutulara yumuşakça yakınlaşır
let vb = VB0.slice(), kameraIs = 0;
function kamera(hedef){
  const bas = vb.slice(), t0 = performance.now(), sure = AZ ? 0 : 700, is = ++kameraIs;
  const adim = t => { if (is !== kameraIs) return; const x = sure ? Math.min(1, (t - t0)/sure) : 1, e = x < .5 ? 4*x*x*x : 1 - Math.pow(-2*x + 2, 3)/2;
    vb = bas.map((v, i) => v + (hedef[i] - v)*e); svg.setAttribute("viewBox", vb.map(v => v.toFixed(1)).join(" ")); if (x < 1) requestAnimationFrame(adim); else haritaGuncelle(); };
  requestAnimationFrame(adim);
}
function kameraKutular(ids){
  const ks = kutular.filter(k => ids.has(k.id)); if (!ks.length) return kamera(VB0);
  const x0 = Math.min(...ks.map(k => k.x - k.w/2)) - 36, x1 = Math.max(...ks.map(k => k.x + k.w/2)) + 36;
  const y0 = Math.min(...ks.map(k => k.y - k.h/2)) - 36, y1 = Math.max(...ks.map(k => k.y + k.h/2)) + 36;
  const oran = VB0[3] / VB0[2], enAz = VB0[2] / 2.2;     // en çok 2,2 kat yakınlaş, en-boy oranı korunur
  const w = Math.max(x1 - x0, enAz, (y1 - y0) / oran), h = w * oran;
  if (w >= VB0[2]) return kamera(VB0);
  const cx = (x0 + x1)/2, cy = (y0 + y1)/2;
  kamera([Math.max(0, Math.min(VB0[2] - w, cx - w/2)), Math.max(0, Math.min(VB0[3] - h, cy - h/2)), w, h]);
}

// ---- odak ve erişim
const ileriK = new Map(kutular.map(k => [k.id, []])), geriK = new Map(kutular.map(k => [k.id, []]));
for (const b of baglar){ ileriK.get(b.kaynak).push(b); geriK.get(b.hedef).push(b); }
let secili = null, yolKip = 0, yolBas = null, yolAnim = [];
function temizle(){ for (const k of kutular){ k.g.classList.remove("solgun","on","nabiz"); } for (const b of baglar){ if (!b.g) continue; b.g.classList.remove("solgun","on"); b.p.setAttribute("marker-end","url(#ok)"); } }
function goster(kset, bset, ana){
  for (const k of kutular){ k.g.classList.toggle("solgun", !kset.has(k.id)); k.g.classList.toggle("on", ana === k.id); }
  for (const b of baglar){ if (!b.g) continue; const v = bset.has(b.i); b.g.classList.toggle("solgun", !v); b.g.classList.toggle("on", v); b.p.setAttribute("marker-end", v ? "url(#okv)" : "url(#ok)"); }
}
function erisim(id, yon){
  const ks = new Set([id]), bs = new Set(), q = [id];
  while (q.length){ const u = q.shift(); for (const b of (yon === "asagi" ? ileriK : geriK).get(u)){ bs.add(b.i); const v = yon === "asagi" ? b.hedef : b.kaynak; if (!ks.has(v)){ ks.add(v); q.push(v); } } }
  return [ks, bs];
}
function dokun(id){ if (yolKip) return yolSec(id); odakla(id, "komsu"); }
function odakla(id, kip){
  durdur(); yolTemizle();
  if (kip === "komsu" && secili === id){ secili = null; temizle(); bilgi(null); return; }
  secili = id; const k = harita.get(id);
  let ks, bs;
  if (kip === "komsu"){ ks = new Set([id]); bs = new Set(); for (const b of ileriK.get(id).concat(geriK.get(id))){ bs.add(b.i); ks.add(b.kaynak); ks.add(b.hedef); } }
  else [ks, bs] = erisim(id, kip);
  goster(ks, bs, id); bilgi(k);
  $("yukari").hidden = !geriK.get(id).length || tur === "sira"; $("asagi").hidden = !ileriK.get(id).length || tur === "sira"; $("sifirla").hidden = false;
}
function bilgi(k){
  const y = $("yazi");
  if (!k){ y.textContent = M.ipucu; $("yukari").hidden = $("asagi").hidden = $("sifirla").hidden = true; return; }
  y.innerHTML = ""; const b = document.createElement("b"); b.textContent = k.ad || k.id; y.appendChild(b);
  const ek = k.detay || k.alt; if (ek) y.appendChild(document.createTextNode(" — " + ek));
}

// ---- yol izleme: iki kutu seç, aradaki en kısa yol ışıkla izlenir, yol üstündeki kutular sırayla yanar
function yolTemizle(){ for (const a of yolAnim) try { a.cancel(); } catch (e) {} yolAnim = []; for (const x of svg.querySelectorAll(".yolIsik")) x.remove(); }
function yolBul(a, z){
  for (const yonlu of [true, false]){
    const once = new Map([[a, null]]), q = [a];
    while (q.length){ const u = q.shift(); if (u === z) break;
      const ks = ileriK.get(u).map(b => [b, b.hedef, false]).concat(yonlu ? [] : geriK.get(u).map(b => [b, b.kaynak, true]));
      for (const [b, v, ters] of ks) if (!once.has(v)){ once.set(v, [u, b, ters]); q.push(v); } }
    if (once.has(z)){ const yol = []; let v = z; while (once.get(v)){ const [u, b, ters] = once.get(v); yol.unshift({b, ters, u, v}); v = u; } return yol; }
  }
  return null;
}
function yolSec(id){
  if (!yolBas){ yolBas = id; temizle(); goster(new Set([id]), new Set(), id); $("yazi").textContent = M.yolHedef; return; }
  const yol = yolBul(yolBas, id); const bas = yolBas; yolBas = null; yolKip = 0; $("yol").classList.remove("acik");
  if (!yol || !yol.length){ $("yazi").textContent = M.yolYok; temizle(); return; }
  const ks = new Set([bas, ...yol.map(p => p.v)]), bs = new Set(yol.map(p => p.b.i));
  goster(ks, bs, null); kameraKutular(ks); $("sifirla").hidden = false;
  $("yazi").textContent = [bas, ...yol.map(p => p.v)].map(i => harita.get(i).ad || i).join(" → ") + `  (${yol.length} ${M.adim})`;
  if (AZ) return;
  let t = 700; const ana = el("g", {class:"yolIsik"}, bagK);
  const kutuYak = (k, gec) => yolAnim.push(parla(k).animate([{filter:"none"}, {filter:`drop-shadow(0 0 10px ${ISIK})`, offset:.3}, {filter:`drop-shadow(0 0 5px ${ISIK})`}], {duration:600, delay:gec, fill:"forwards"}));
  kutuYak(harita.get(bas), t);
  for (const p of yol){
    const L = p.b.p.getTotalLength(), dur = Math.max(450, Math.min(1200, L*4));
    const {iz, kuy, C, bas: b0, bit, izBas} = isikYolu(p.b, p.ters, ana);
    yolAnim.push(kuy.animate([{strokeDashoffset:b0, opacity:1}, {strokeDashoffset:bit, opacity:1}], {duration:dur, delay:t, easing:EGRI, fill:"both"}));
    yolAnim.push(kuy.animate([{opacity:1}, {opacity:0}], {duration:200, delay:t + dur, fill:"forwards"}));
    yolAnim.push(iz.animate([{strokeDashoffset:izBas, opacity:.75}, {strokeDashoffset:0, opacity:.75}], {duration:dur, delay:t, easing:EGRI, fill:"both"}));
    t += dur; kutuYak(harita.get(p.v), t);
  }
}

// ---- hikâye: adım verilmemişse sinyalin sırasına göre kendiliğinden kurulur
let adimlar = (D.adimlar||[]).map(a => typeof a === "string" ? {metin:a} : a).filter(a => a && (a.metin || a.kutular));
const anlat = k => (k.ad||k.id) + (k.detay||k.alt ? " — " + (k.detay||k.alt) : "");
if (!adimlar.length && tur === "sira") adimlar = baglar.map(b => ({metin:(harita.get(b.kaynak).ad||b.kaynak)+" → "+(harita.get(b.hedef).ad||b.hedef)+(b.etiket?": "+b.etiket:""), baglar:[b.i], kutular:[b.kaynak,b.hedef]}));
if (!adimlar.length && kutular.length > 1){
  if (!varis.size) zamanla();
  const kume = new Map(); for (const k of kutular){ const t = Math.round((varis.get(k.id) || 0)*4)/4; if (!kume.has(t)) kume.set(t, []); kume.get(t).push(k); }
  adimlar = [...kume.entries()].sort((a,b) => a[0]-b[0]).map(([, ks]) => ({metin: ks.map(anlat).join(" · "), kutular: ks.map(k => k.id)}));
}
let ai = -1, zaman = null;
const il = $("ilerleme"); il.innerHTML = "";
function bagNo(x){ if (typeof x === "number") return x; const m = String(x).split(/\s*(?:>|→|->)\s*/); const b = baglar.find(b => b.kaynak === m[0] && b.hedef === m[1]); return b ? b.i : -1; }
function adimGoster(i){
  yolTemizle(); ai = i; const a = adimlar[i]; const ks = new Set((a.kutular||[]).map(String)), bs = new Set((a.baglar||[]).map(bagNo));
  for (const b of baglar) if (ks.has(b.kaynak) && ks.has(b.hedef) && !(a.baglar)) bs.add(b.i);
  for (const i2 of bs){ const b = baglar.find(x => x.i === i2); if (b){ ks.add(b.kaynak); ks.add(b.hedef); } }
  if (ks.size) goster(ks, bs, null); else temizle();
  kameraKutular(ks);
  for (const k of kutular) k.g.classList.toggle("nabiz", ks.has(k.id) && !AZ);
  $("yazi").textContent = a.metin || "";
  [...il.children].forEach((e, j) => e.classList.toggle("on", j <= i));
  $("geri").hidden = $("ileri").hidden = false; $("sifirla").hidden = false;
  $("yukari").hidden = $("asagi").hidden = true; secili = null;
}
function adimSuresi(){ return Math.max(1800, 900 + 45*(adimlar[ai]?.metin||"").length); }
function durdur(){ if (zaman){ clearTimeout(zaman); zaman = null; } $("oynat").textContent = ai >= adimlar.length-1 ? M.bastan : M.oynat; }
function oynat(bitince){
  secili = null; if (ai >= adimlar.length-1) ai = -1;
  adimGoster(ai+1); $("oynat").textContent = M.dur;
  const sonraki = () => { if (ai >= adimlar.length-1){ durdur(); if (bitince) bitince(); return; } adimGoster(ai+1); zaman = setTimeout(sonraki, adimSuresi()); };
  zaman = setTimeout(sonraki, adimSuresi());
}
function hikayeSifirla(){ ai = -1; [...il.children].forEach(e => e.classList.remove("on")); $("geri").hidden = $("ileri").hidden = true; if (adimlar.length) $("oynat").textContent = M.oynat; }
const ob = $("oynat"); ob.hidden = !adimlar.length;
if (adimlar.length){
  for (let j = 0; j < adimlar.length; j++) il.appendChild(document.createElement("i"));
  ob.textContent = M.oynat;
  ob.onclick = () => { if (zaman){ durdur(); return; } oynat(); };
  $("geri").onclick = () => { durdur(); adimGoster(Math.max(0, ai-1)); };
  $("ileri").onclick = () => { durdur(); adimGoster(Math.min(adimlar.length-1, ai+1)); };
}
$("geri").hidden = $("ileri").hidden = true;
$("yukari").textContent = M.yukari; $("asagi").textContent = M.asagi; $("sifirla").textContent = M.sifirla;
$("yukari").onclick = () => secili && odakla(secili, "yukari");
$("asagi").onclick = () => secili && odakla(secili, "asagi");
$("sifirla").onclick = () => { durdur(); yolTemizle(); secili = null; yolKip = 0; yolBas = null; $("yol").classList.remove("acik"); temizle(); bilgi(null); hikayeSifirla(); kamera(VB0); };
$("yol").textContent = "⤳ " + M.yol;
$("yol").onclick = () => { durdur(); yolTemizle(); secili = null; temizle(); yolKip = yolKip ? 0 : 1; yolBas = null;
  $("yol").classList.toggle("acik", !!yolKip); $("yazi").textContent = yolKip ? M.yolBas : M.ipucu; };
bilgi(null);
setTimeout(haritaGuncelle, 900);

// eski diyagramın kutu konumları: bir sonraki dönüşüm buradan kayar
const ekran = new Map();
for (const k of kutular) ekran.set(k.id, {get rect(){ return k.g.getBoundingClientRect(); }, g:k.g, x:k.x, y:k.y, imza:imza(k)});
return {svg, harita: ekran, durdur, oynat, adimlar, hikayeSifirla, adimGoster, kamera: () => kamera(VB0), get ai(){ return ai; }, VB0,
  kapat(){ durdur(); for (const a of animler) try { a.cancel(); } catch (e) {} }};
}

// ---- mini harita: diyagram ekrana sığmıyorsa köşede küçük kopyası, görünen bölge çerçeveli; dokununca oraya gider
function haritaGuncelle(){
  const h = $("harita"); if (!A) return;
  const r = A.svg.getBoundingClientRect(), buyuk = r.height > innerHeight * 1.25 && !document.body.classList.contains("sunum");
  h.hidden = !buyuk; if (!buyuk) return;
  if (h.dataset.surum !== String(haritaGuncelle.surum)){
    const kopya = A.svg.cloneNode(true); kopya.setAttribute("viewBox", A.VB0.join(" ")); kopya.querySelectorAll(".giris").forEach(x => x.classList.remove("giris"));
    const st = document.querySelector("style").textContent, cs = getComputedStyle(document.documentElement);
    const degisken = [...st.matchAll(/--[a-z0-9]+(?=:)/g)].map(m => m[0]).filter((v, i, a) => a.indexOf(v) === i).map(v => `${v}:${cs.getPropertyValue(v)}`).join(";");
    const stil = document.createElementNS(NS, "style"); stil.textContent = `svg{${degisken}}` + st.replace(/@media[^{]*\{[^{}]*(\{[^{}]*\}[^{}]*)*\}/g, "");
    kopya.insertBefore(stil, kopya.firstChild); kopya.setAttribute("xmlns", NS); kopya.removeAttribute("style");
    h.querySelector("img").src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(new XMLSerializer().serializeToString(kopya));
    h.dataset.surum = String(haritaGuncelle.surum);
  }
  const ust = Math.max(0, -r.top) / r.height, boy = Math.min(1, innerHeight / r.height);
  const cer = h.querySelector("i"), ih = h.querySelector("img").getBoundingClientRect().height || 1;
  cer.style.top = (ust * ih) + "px"; cer.style.height = Math.max(12, boy * ih) + "px";
}
haritaGuncelle.surum = 0;
addEventListener("scroll", () => requestAnimationFrame(haritaGuncelle), {passive:true});
$("harita").onclick = e => { if (!A) return; const h = $("harita").getBoundingClientRect(), r = A.svg.getBoundingClientRect();
  const oran = (e.clientY - h.top) / h.height; scrollTo({top: scrollY + r.top + oran * r.height - innerHeight/2, behavior: AZ ? "auto" : "smooth"}); };

// ---- 3B: diyagram düzlemi eğilir, parmakla sürükleyince döner
let rx = 48, rz = -24, surukle = null;
$("uc").onclick = () => { const s = $("sahne"), acik = !dunya.classList.contains("uc");
  dunya.style.transition = "transform .6s cubic-bezier(.2,.8,.2,1)";
  dunya.classList.toggle("uc", acik); s.classList.toggle("uc", acik); $("uc").classList.toggle("acik", acik); if (acik) bildir(M.uc);
  setTimeout(() => dunya.style.transition = "", 650); };
$("sahne").addEventListener("pointerdown", e => { if (!dunya.classList.contains("uc")) return; surukle = {x: e.clientX, y: e.clientY, rx, rz}; });
addEventListener("pointermove", e => { if (!surukle) return;
  rz = Math.max(-60, Math.min(60, surukle.rz + (e.clientX - surukle.x) * 0.35)); rx = Math.max(0, Math.min(68, surukle.rx - (e.clientY - surukle.y) * 0.3));
  dunya.style.setProperty("--rx", rx + "deg"); dunya.style.setProperty("--rz", rz + "deg"); });
addEventListener("pointerup", () => surukle = null);

// ---- görünüm (tema)
$("tema").onclick = () => { tema = TEMALAR[(TEMALAR.indexOf(tema) + 1) % TEMALAR.length]; try { localStorage.setItem("atolye-diyagram-tema", tema); } catch (e) {}
  temaUygula(); yeniden(); };
function yeniden(){ const D = A ? A.D : ILK; if (A) A.kapat(); A = kur(D, null); A.D = D; haritaGuncelle.surum++; }

// ---- sunum sahnesi: başlık gizlenir, diyagram ekranı doldurur, hikâye kendiliğinden oynar; dokununca ilerler
function sunum(ac){
  document.body.classList.toggle("sunum", ac); $("sunum").textContent = ac ? "✕ " + M.sunumCik : "▣ " + M.sunum;
  haritaGuncelle();
  if (ac && A.adimlar.length){ A.hikayeSifirla(); A.oynat(); }
}
$("sunum").textContent = "▣ " + M.sunum;
$("sunum").onclick = () => sunum(!document.body.classList.contains("sunum"));
$("sahne").addEventListener("click", e => { if (document.body.classList.contains("sunum") && !e.target.closest(".k") && A.adimlar.length && !document.body.classList.contains("kayit")){
  A.durdur(); A.adimGoster(Math.min(A.adimlar.length - 1, A.ai + 1)); } });
addEventListener("keydown", e => { if (e.key === "Escape" && document.body.classList.contains("sunum")) sunum(false); });

// ---- kare: o anki görünüm (animasyonların anlık hâli dahil) bir tuvale çizilir; video ve resim bundan yapılır
const KOPYA_OZ = ["opacity","transform","transform-origin","transform-box","filter","stroke-dashoffset","stroke-dasharray","stroke","stroke-width","fill","fill-opacity","visibility","font-size","font-weight","font-family","text-decoration"];
function kareSvg(){
  const s = A.svg, k = s.cloneNode(true), aa = s.querySelectorAll("*"), bb = k.querySelectorAll("*");
  for (let i = 0; i < aa.length; i++){
    const c = getComputedStyle(aa[i]); let st = "";
    for (const p of KOPYA_OZ){ const v = c.getPropertyValue(p); if (v) st += `${p}:${v};`; }
    bb[i].setAttribute("style", st); bb[i].removeAttribute("class");
  }
  k.setAttribute("xmlns", NS); const r = s.getBoundingClientRect();
  k.setAttribute("width", Math.round(r.width)); k.setAttribute("height", Math.round(r.height)); k.removeAttribute("style");
  return {metin: new XMLSerializer().serializeToString(k), w: r.width, h: r.height};
}
function kareCiz(tuval, yazi){
  return new Promise(ok => {
    const {metin, w, h} = kareSvg(), img = new Image(), x = tuval.getContext("2d"), cs = getComputedStyle(document.documentElement);
    img.onload = () => {
      const W = tuval.width, H = tuval.height, altH = yazi != null ? Math.round(H*0.16) : 0, alan = H - altH;
      x.fillStyle = cs.getPropertyValue("--bg").trim() || "#fff"; x.fillRect(0, 0, W, H);
      const o = Math.min(W*0.94 / w, alan*0.94 / h); x.drawImage(img, (W - w*o)/2, (alan - h*o)/2, w*o, h*o);
      if (altH){ x.fillStyle = cs.getPropertyValue("--yazi").trim() || "#222"; x.font = `600 ${Math.round(altH*0.26)}px ${cs.getPropertyValue("--font")}`;
        x.textAlign = "center"; x.textBaseline = "middle"; const t = String(yazi || ""); x.fillText(t.length > 70 ? t.slice(0, 69) + "…" : t, W/2, alan + altH/2, W*0.92);
        x.font = `${Math.round(altH*0.16)}px ${cs.getPropertyValue("--font")}`; x.fillStyle = cs.getPropertyValue("--soluk").trim() || "#888";
        x.fillText($("baslik").textContent || "", W/2, alan + altH*0.82, W*0.92); }
      ok();
    };
    img.onerror = () => ok();
    img.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(metin);
  });
}
function adSlug(){ return ($("baslik").textContent || "diyagram").toLowerCase().replace(/[^a-z0-9ğüşıöç]+/gi, "-").replace(/^-|-$/g, "") || "diyagram"; }
async function teslim(blob, ad, tur2){
  if (window.AtolyeDosya){  // Atölye önizlemesi: uygulamaya parça parça gönder, paylaş penceresi açılsın
    const b64 = await new Promise(ok => { const r = new FileReader(); r.onload = () => ok(String(r.result).split(",")[1] || ""); r.readAsDataURL(blob); });
    const id = Math.random().toString(36).slice(2), P = 400000, n = Math.ceil(b64.length / P) || 1;
    for (let i = 0; i < n; i++) AtolyeDosya.postMessage(JSON.stringify({id, ad, tur: tur2, parca: i, toplam: n, veri: b64.slice(i*P, (i+1)*P)}));
    return;
  }
  const a = document.createElement("a"); a.href = URL.createObjectURL(blob); a.download = ad; document.body.appendChild(a); a.click(); a.remove();
}
$("resim").textContent = "▢ " + M.resim;
$("resim").onclick = async () => {
  const r = A.svg.getBoundingClientRect(), o = Math.min(3, 2000 / Math.max(r.width, r.height)), t = document.createElement("canvas");
  t.width = Math.round(r.width*o + 60); t.height = Math.round(r.height*o + 60); await kareCiz(t, null);
  t.toBlob(b => { if (b){ teslim(b, adSlug() + ".png", "image/png"); bildir(M.resimHazir); } }, "image/png");
};
$("video").textContent = "● " + M.video;
$("video").onclick = async () => {
  const tur2 = ["video/webm;codecs=vp9","video/webm;codecs=vp8","video/webm","video/mp4"].find(t => window.MediaRecorder && MediaRecorder.isTypeSupported(t));
  const t = document.createElement("canvas"); t.width = 1080; t.height = 1350;
  if (!tur2 || !t.captureStream){ bildir(M.kayitYok); return; }
  const yayin = t.captureStream(0), iz = yayin.getVideoTracks()[0], kay = new MediaRecorder(yayin, {mimeType: tur2, videoBitsPerSecond: 4000000}), par = [];
  kay.ondataavailable = e => { if (e.data.size) par.push(e.data); };
  const bitti = new Promise(ok => kay.onstop = ok);
  sunum(true); document.body.classList.add("kayit"); bildir(M.kayit);
  A.durdur(); A.hikayeSifirla(); A.kamera();
  await new Promise(ok => setTimeout(ok, 750));
  kay.start(); let calis = true;
  (async function dongu(){ while (calis){ const t0 = performance.now(); await kareCiz(t, $("yazi").textContent); if (iz.requestFrame) iz.requestFrame();
    await new Promise(ok => setTimeout(ok, Math.max(0, 66 - (performance.now() - t0)))); } })();
  await new Promise(ok => { if (A.adimlar.length) A.oynat(ok); else setTimeout(ok, 6000); });
  await new Promise(ok => setTimeout(ok, 1600));
  calis = false; await new Promise(ok => setTimeout(ok, 120)); kay.stop(); await bitti;
  document.body.classList.remove("kayit"); sunum(false);
  const blob = new Blob(par, {type: tur2.split(";")[0]});
  await teslim(blob, adSlug() + (tur2.includes("mp4") ? ".mp4" : ".webm"), tur2.split(";")[0]); bildir(M.kayitBitti);
};

// ---- ilk çizim ve canlı güncelleme: ajan diyagramı değiştirince veri dosyası yenilenir, sayfa yeniden
// yüklenmeden dönüşür
A = kur(ILK, null); A.D = ILK;
let sonVeri = JSON.stringify(ILK);
async function denetle(){
  if (!VERI_YOLU || document.hidden || document.body.classList.contains("kayit")) return;
  try {
    const r = await fetch(VERI_YOLU + (VERI_YOLU.includes("?") ? "&" : "?") + "t=" + Date.now(), {cache: "no-store"});
    if (!r.ok) return;
    const D = await r.json(), m = JSON.stringify(D);
    if (m === sonVeri) return;
    sonVeri = m; const eski = A; eski.kapat(); A = kur(D, eski); A.D = D; haritaGuncelle.surum++;
  } catch (e) {}
}
if (VERI_YOLU) setInterval(denetle, 1500);
if (/[?#&]oynat\b/.test(location.href) && A.adimlar.length) A.oynat();
})();
</script>
</body></html>
"""


def diyagram_verisi(veri) -> dict:
    """Ajanın verdiği diyagramı denetler ve sadeleştirir; hatada ajana ne düzelteceğini söyler."""
    if isinstance(veri, str):
        try:
            veri = json.loads(veri)
        except ValueError as h:
            raise ValueError(_t("diyagram JSON değil: {h}", h=h))
    if not isinstance(veri, dict):
        raise ValueError(_t("diyagram bir nesne olmalı: {{tur, kutular, baglar}}"))
    tur = str(veri.get("tur") or "mimari").strip().lower()
    if tur not in DIYAGRAM_TURLERI:
        raise ValueError(_t("bilinmeyen diyagram türü: {tur} (mimari, akis, sira, zaman, agac)", tur=tur))
    kutular = veri.get("kutular")
    if not isinstance(kutular, list) or not kutular:
        raise ValueError(_t("kutular boş: en az bir kutu ver ({{id, ad}})"))
    if len(kutular) > 150:
        raise ValueError(_t("çok kutu ({n}); 150'yi geçme, büyük yapıyı birkaç diyagrama böl", n=len(kutular)))
    ids = set()
    for k in kutular:
        if not isinstance(k, dict) or k.get("id") in (None, ""):
            raise ValueError(_t("her kutunun bir id'si olmalı"))
        if str(k["id"]) in ids:
            raise ValueError(_t("aynı id iki kez: {id}", id=k["id"]))
        ids.add(str(k["id"]))
    baglar = veri.get("baglar") or []
    if not isinstance(baglar, list) or len(baglar) > 300:
        raise ValueError(_t("baglar bir liste olmalı (en çok 300)"))
    for b in baglar:
        if not isinstance(b, dict) or str(b.get("kaynak")) not in ids or str(b.get("hedef")) not in ids:
            raise ValueError(_t("bağın kaynak ya da hedefi olmayan bir kutu: {b}", b=kisa(json.dumps(b, ensure_ascii=False), 120)))
    izinli = ("tur", "baslik", "aciklama", "yon", "animasyon", "tema", "kutular", "baglar", "gruplar", "adimlar")
    out = {a: veri[a] for a in izinli if a in veri}
    out["tur"], out["dil"] = tur, DIL
    return out


def _js_json(v) -> str:
    return json.dumps(v, ensure_ascii=False).replace("</", "<\\/").replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")


def diyagram_html(veri: dict, veri_yolu: str = "") -> str:
    return (DIYAGRAM_SABLON.replace("/*VERI*/null/*VERI*/", _js_json(veri), 1)
            .replace('/*YOL*/""/*YOL*/', _js_json(veri_yolu), 1)
            .replace("<!doctype html>", f"<!doctype html><!--atolye-diyagram {SURUM}-->", 1))


def goreli(yol: str, cwd: Path) -> str:
    try:
        return Path(yol).resolve().relative_to(cwd).as_posix()  # Windows'ta da a/b (uygulama / ile böler)
    except (ValueError, OSError):
        return yol


def tara(cwd: Path) -> dict[str, float]:
    """Çalışma klasörünün anlık görüntüsü: yol → değişme zamanı."""
    out: dict[str, float] = {}
    yigin = [cwd]
    while yigin and len(out) < TARAMA_SINIRI:
        d = yigin.pop()
        try:
            with os.scandir(d) as it:
                for e in it:
                    if e.name in ATLA:
                        continue
                    try:
                        if e.is_dir(follow_symlinks=False):
                            yigin.append(Path(e.path))
                        elif e.is_file(follow_symlinks=False):
                            out[e.path] = e.stat().st_mtime
                    except OSError:
                        pass
        except OSError:
            pass
    return out


# Derleme çıktıları: build/ gibi taramanın atladığı klasörlerde biter. Yalnız kurulabilir ya da dağıtılabilir
# paketler aranır (ara dosyalar değil); tur sonunda yeni çıkanlar kullanıcıya kendiliğinden gönderilir.
CIKTI_UZANTILARI = (".apk", ".aab", ".ipa", ".exe", ".msi", ".dmg", ".deb", ".rpm", ".appimage", ".whl",
                    ".pkg.tar.zst", ".pkg.tar.xz", ".snap", ".flatpak", ".vsix", ".xpi")
CIKTI_ATLA = {"intermediates", "tmp", "cache", ".cache", "node_modules", ".git", "kotlin", "generated", "deps",
              "incremental", "obj", ".dart_tool", "unsigned"}


def cikti_tara(cwd: Path) -> dict[str, tuple[float, int]]:
    """Projedeki derleme çıktıları: yol → (değişme zamanı, boyut)."""
    kokler = [cwd / k for k in ("build", "dist", "out", "release", "target", "bin")]
    try:
        kokler += [d / "build" / "outputs" for d in cwd.iterdir() if d.is_dir() and d.name not in ATLA]
    except OSError:
        pass
    out: dict[str, tuple[float, int]] = {}
    sayac = 0
    yigin = [(k, 0) for k in kokler if k.is_dir()]
    while yigin and sayac < 60000:
        d, derin = yigin.pop()
        try:
            with os.scandir(d) as it:
                for e in it:
                    sayac += 1
                    try:
                        if e.is_dir(follow_symlinks=False):
                            if derin < 7 and e.name.lower() not in CIKTI_ATLA:
                                yigin.append((Path(e.path), derin + 1))
                        elif e.name.lower().endswith(CIKTI_UZANTILARI) and e.is_file(follow_symlinks=False):
                            st = e.stat()
                            if st.st_size > 0:
                                out[e.path] = (st.st_mtime, st.st_size)
                    except OSError:
                        pass
        except OSError:
            pass
    return out


def arac_ozeti(ad: str, girdi: dict, cwd: Path | None = None) -> str:
    g = girdi or {}
    for k in ("file_path", "notebook_path", "path", "command", "pattern", "url", "query", "description", "prompt"):
        if g.get(k):
            v = str(g[k])
            if cwd and k in ("file_path", "notebook_path", "path"):
                v = goreli(v, cwd)
            return kisa(v, 200)
    return ""


# ---------------------------------------------------------------- belgeler
#
# Ajanın ürettiği Office belgeleri telefonda okunabilsin diye köprü onları
# Markdown'a (Word, PowerPoint) ya da tabloya (Excel, CSV) çevirir. Yalnız
# Python'un kendi kütüphaneleri: Termux'a ek paket gerekmez.

W = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
S = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
A = "{http://schemas.openxmlformats.org/drawingml/2006/main}"
R = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}"
SATIR_SINIRI, SUTUN_SINIRI = 1000, 60


def _hucre(s: str) -> str:
    return s.replace("|", "\\|").replace("\n", " ").strip()


def _docx_paragraf(p) -> str:
    parcalar = []
    for r in p.iter(W + "r"):
        metin = "".join(t.text or "" for t in r.iter(W + "t"))
        if r.find(W + "tab") is not None:
            metin = "\t" + metin
        if not metin:
            continue
        rpr = r.find(W + "rPr")
        kalin = rpr is not None and rpr.find(W + "b") is not None
        egik = rpr is not None and rpr.find(W + "i") is not None
        if kalin and metin.strip():
            metin = f"**{metin.strip()}** "
        elif egik and metin.strip():
            metin = f"*{metin.strip()}* "
        parcalar.append(metin)
    metin = "".join(parcalar).strip()
    ppr = p.find(W + "pPr")
    if ppr is not None and metin:
        stil = ppr.find(W + "pStyle")
        ad = (stil.get(W + "val") if stil is not None else "") or ""
        seviye = ppr.find(W + "outlineLvl")
        m = re.search(r"(?:heading|ba[sş]l[iı]k)\s*(\d)", ad, re.I)
        if m or seviye is not None:
            n = int(m.group(1)) if m else int(seviye.get(W + "val", "0")) + 1
            return "#" * max(1, min(n, 6)) + " " + metin.replace("**", "")
        if ad.lower() in ("title", "konubaşlığı", "konubasligi"):
            return "# " + metin.replace("**", "")
        if ppr.find(W + "numPr") is not None:
            return "- " + metin
    return metin


def docx_md(yol: Path) -> str:
    with zipfile.ZipFile(yol) as z:
        kok = ET.fromstring(z.read("word/document.xml"))
    govde = kok.find(W + "body")
    bloklar = []  # her biri ayrı Markdown bloğu (paragraf, başlık, tablo)
    for e in list(govde) if govde is not None else []:
        if e.tag == W + "p":
            metin = _docx_paragraf(e)
            if metin:
                bloklar.append(metin)
            if e.find(".//" + W + "drawing") is not None:
                bloklar.append("*[resim]*")
        elif e.tag == W + "tbl":
            tablo = []
            for tr in e.iter(W + "tr"):
                tablo.append([_hucre(" ".join(_docx_paragraf(p) for p in tc.iter(W + "p"))) for tc in tr.iter(W + "tc")])
            if tablo:
                genislik = max(len(r) for r in tablo)
                tablo = [r + [""] * (genislik - len(r)) for r in tablo]
                satirlar = ["| " + " | ".join(tablo[0]) + " |", "|" + "---|" * genislik]
                satirlar += ["| " + " | ".join(r) + " |" for r in tablo[1:]]
                bloklar.append("\n".join(satirlar))
    # art arda liste maddeleri tek liste olsun
    out = []
    for b in bloklar:
        if out and b.startswith("- ") and out[-1].split("\n")[-1].startswith("- "):
            out[-1] += "\n" + b
        else:
            out.append(b)
    return "\n\n".join(out)


def pptx_md(yol: Path) -> str:
    with zipfile.ZipFile(yol) as z:
        slaytlar = sorted(
            (n for n in z.namelist() if re.match(r"ppt/slides/slide\d+\.xml$", n)),
            key=lambda n: int(re.search(r"(\d+)", n.rsplit("/", 1)[1]).group(1)),
        )
        out = []
        for i, n in enumerate(slaytlar, 1):
            kok = ET.fromstring(z.read(n))
            paragraflar = ["".join(t.text or "" for t in p.iter(A + "t")).strip() for p in kok.iter(A + "p")]
            paragraflar = [p for p in paragraflar if p]
            out.append(f"## Slayt {i}" + (f": {paragraflar[0]}" if paragraflar else ""))
            out += [f"- {p}" for p in paragraflar[1:]]
            out.append("")
    return "\n".join(out)


def _sutun_no(ref: str) -> int:
    n = 0
    for ch in re.match(r"[A-Z]+", ref).group(0):
        n = n * 26 + ord(ch) - 64
    return n - 1


def xlsx_tablo(yol: Path) -> list[dict]:
    with zipfile.ZipFile(yol) as z:
        ortak = []
        if "xl/sharedStrings.xml" in z.namelist():
            for si in ET.fromstring(z.read("xl/sharedStrings.xml")).iter(S + "si"):
                ortak.append("".join(t.text or "" for t in si.iter(S + "t")))
        iliskiler = {}
        rels = "xl/_rels/workbook.xml.rels"
        if rels in z.namelist():
            for r in ET.fromstring(z.read(rels)):
                hedef = r.get("Target", "")
                iliskiler[r.get("Id")] = hedef.lstrip("/") if hedef.startswith("/") else "xl/" + hedef
        sayfalar = []
        for sh in ET.fromstring(z.read("xl/workbook.xml")).iter(S + "sheet"):
            yol_ = iliskiler.get(sh.get(R + "id"))
            if not yol_ or yol_ not in z.namelist():
                continue
            satirlar: list[list[str]] = []
            for row in ET.fromstring(z.read(yol_)).iter(S + "row"):
                if len(satirlar) >= SATIR_SINIRI:
                    break
                satir: list[str] = []
                for c in row.iter(S + "c"):
                    no = _sutun_no(c.get("r", "A1")) if c.get("r") else len(satir)
                    if no >= SUTUN_SINIRI:
                        continue
                    tur, v = c.get("t"), c.find(S + "v")
                    if tur == "s" and v is not None:
                        deger = ortak[int(v.text)] if v.text and int(v.text) < len(ortak) else ""
                    elif tur == "inlineStr":
                        deger = "".join(t.text or "" for t in c.iter(S + "t"))
                    else:
                        deger = v.text if v is not None and v.text else ""
                        if re.fullmatch(r"-?\d+\.\d{6,}", deger):
                            deger = f"{float(deger):.6g}"
                    satir += [""] * (no - len(satir))
                    satir.append(deger)
                satirlar.append(satir)
            sayfalar.append({"ad": sh.get("name"), "satirlar": satirlar})
    return sayfalar


def csv_tablo(yol: Path) -> list[dict]:
    ham = yol.read_bytes()[: 4 * 1024 * 1024].decode("utf-8", errors="replace")
    try:
        lehce = csv.Sniffer().sniff(ham[:4096], delimiters=",;\t|")
    except csv.Error:
        lehce = csv.excel_tab if yol.suffix.lower() == ".tsv" else csv.excel
    satirlar = []
    for r in csv.reader(io.StringIO(ham), lehce):
        satirlar.append(r[:SUTUN_SINIRI])
        if len(satirlar) >= SATIR_SINIRI:
            break
    return [{"ad": yol.name, "satirlar": satirlar}]


def belge_oku(yol: Path) -> dict:
    u = yol.suffix.lower()
    if u == ".docx":
        return {"tur": "markdown", "metin": docx_md(yol)}
    if u == ".pptx":
        return {"tur": "markdown", "metin": pptx_md(yol)}
    if u in (".xlsx", ".xlsm"):
        return {"tur": "tablo", "sayfalar": xlsx_tablo(yol)}
    if u in (".csv", ".tsv"):
        return {"tur": "tablo", "sayfalar": csv_tablo(yol)}
    raise ValueError(_t("bu belge türü çevrilemiyor: {u}", u=u))


# ---------------------------------------------------------------- kurulum ve giriş
#
# Kurulum betiği (kur.sh) ve ajanların giriş akışları köprünün çocuk süreci olarak
# çalışır; çıktıları satır satır uygulamaya olay olarak akar. Kullanıcı Termux'u
# açmak zorunda kalmaz. Giriş bilgilerine köprü dokunmaz: adres ve kod gösterilir,
# hesaba giriş tarayıcıda kullanıcı tarafından yapılır.

ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")
URL = re.compile(r"https://[^\s\x1b<>\"']+")
# Codex kodu tek başına bir satırda yazar; GitHub CLI "one-time code: XXXX-XXXX" der.
CIHAZ_KODU = re.compile(r"^\s*([A-Z0-9]{4,6}-[A-Z0-9]{4,6})\s*$")
CIHAZ_KODU_SATIRDA = re.compile(r"one-time code:?\s*([A-Z0-9]{4,6}-[A-Z0-9]{4,6})", re.I)
GIRIS_KOMUT = {
    "claude": ["claude", "auth", "login"],
    "codex": ["codex", "login", "--device-auth"],
    # Antigravity: etkileşimli agy sanal terminalde açılır, "Google OAuth" seçilir (_agy_giris).
    "agy": ["agy"],
    # etkileşimsiz kipte adres ve kodu yazdırıp bekler; Enter istemez
    "gh": ["gh", "auth", "login", "--hostname", "github.com", "--git-protocol", "https", "--web",
           "--skip-ssh-key"],
}
GIRIS_SURESI = 15 * 60


def temiz(s: str) -> str:
    """Terminalin göstereceği metin: renk kodları gider, satır başına dönüşlerin ilerleme
    çubuklarından yalnız sonuncusu kalır."""
    s = ANSI.sub("", s).rstrip("\r")  # Windows (ConPTY, CRLF): satır sonundaki \r satırı silmesin
    return s.split("\r")[-1] if "\r" in s else s


def olay_turu(satir: str) -> str:
    if satir.startswith("==> "):
        return "adim"
    if satir.startswith("✓ "):
        return "tamam"
    if satir.startswith("! "):
        return "uyari"
    return "satir"


# ---------------------------------------------------------------- komutlar
#
# Git, GitHub (gh) ve SSH işlemleri. Hepsi kullanıcının kendi araçlarıyla ve
# kendi kimliğiyle çalışır; köprü yalnız çağırır ve sonucu döndürür.

KOMUT_ORTAMI = {"GIT_TERMINAL_PROMPT": "0", "GH_PROMPT_DISABLED": "1", "NO_COLOR": "1", "GIT_PAGER": "cat"}


async def calistir(args: list[str], cwd: Path | str | None = None, sure: float = 120,
                   girdi: bytes | None = None, ortam: dict | None = None) -> tuple[int, str, str]:
    env = {**os.environ, **KOMUT_ORTAMI, **(ortam or {})}
    for k in [k for k, v in env.items() if v is None]:  # ortam'da None: değişken kaldırılır
        env.pop(k)
    try:
        p = await asyncio.create_subprocess_exec(
            *args, cwd=str(cwd) if cwd else None, env=env,
            stdin=asyncio.subprocess.PIPE if girdi is not None else asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE, start_new_session=True)
    except FileNotFoundError:
        return 127, "", _t("{args} kurulu değil", args=args[0])
    try:
        o, e = await asyncio.wait_for(p.communicate(girdi), sure)
    except asyncio.TimeoutError:
        await grubu_kapat(p)
        return 124, "", _t("zaman aşımı ({sure} sn)", sure=int(sure))
    return p.returncode, o.decode(errors="replace"), e.decode(errors="replace")


# ---------------------------------------------------------------- platform
#
# İşletim sistemine göre değişen işler burada toplanır: paket yöneticisi, süreç grupları, sanal terminal;
# köprünün geri kalanı bunları çağırır.

# Windows: köprü Atölye'nin yanında gelen gömülü Python'la, konsol penceresi olmadan çalışır. Linux'taki
# süreç grubu/sinyal/pty karşılıkları:
#   - her alt süreç CREATE_NO_WINDOW ile açılır (ekranda konsol penceresi yanıp sönmez);
#   - "claude", "codex" gibi adlar PATHEXT'le çözülür; npm'in .cmd kabukları cmd.exe'siz, node ile çalışır
#     (cmd.exe argümanlardaki & | % gibi işaretleri yorumlardı);
#   - süreç grubuna sinyal = taskkill /T /F (ağaç); köprü bir Job nesnesinde: köprü kapanınca artık kalmaz;
#   - sanal terminal ConPTY (pywinpty).
CREATE_NO_WINDOW = 0x08000000
DETACHED_PROCESS = 0x00000008
CREATE_NEW_PROCESS_GROUP = 0x00000200
CREATE_BREAKAWAY_FROM_JOB = 0x01000000


def _win_bul(ad: str) -> str | None:
    """Komutun tam yolu: önce PATHEXT uzantılarıyla (npm aynı klasöre uzantısız bir sh betiği de koyar,
    Windows onu çalıştıramaz), sonra olduğu gibi."""
    if os.path.isabs(ad) or os.sep in ad or "/" in ad:
        return ad if os.path.exists(ad) else None
    if not os.path.splitext(ad)[1]:
        for uz in (os.environ.get("PATHEXT") or ".COM;.EXE;.BAT;.CMD").split(";"):
            if uz and (y := shutil.which(ad + uz.lower())):
                return y
    return shutil.which(ad)


def _npm_kabugu(yol: str) -> list[str] | None:
    """npm'in .cmd kabuğunun çalıştırdığı betik: [node, betik.js] (yoksa None)."""
    try:
        metin = Path(yol).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None
    m = re.search(r'"%(?:~?dp0)%\\?([^"%]+?\.(?:c?js|mjs))"', metin, re.I)
    if not m:
        return None
    d = Path(yol).parent
    node = d / "node.exe"
    node_yol = str(node) if node.exists() else _win_bul("node")
    return [node_yol, str(d / m.group(1))] if node_yol else None


def win_argv(args: list) -> list:
    """Windows'ta çalıştırılacak gerçek komut satırı (.cmd/.bat/.ps1 kabuklarını açar)."""
    if not args:
        return args
    yol = _win_bul(str(args[0]))
    if not yol:
        return args  # Popen FileNotFoundError verir: "kurulu değil"
    alt = yol.lower()
    if alt.endswith((".cmd", ".bat")):
        if js := _npm_kabugu(yol):
            return [*js, *args[1:]]
        return [os.environ.get("COMSPEC", "cmd.exe"), "/d", "/s", "/c", subprocess.list2cmdline([yol, *args[1:]])]
    if alt.endswith(".ps1"):
        return ["powershell.exe", "-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", yol, *args[1:]]
    return [yol, *args[1:]]


def _win_yasiyor(pid: int) -> bool:
    import ctypes
    k32 = ctypes.windll.kernel32
    h = k32.OpenProcess(0x1000 | 0x00100000, False, pid)  # QUERY_LIMITED_INFORMATION | SYNCHRONIZE
    if not h:
        return False
    try:
        kod = ctypes.c_ulong()
        return bool(k32.GetExitCodeProcess(h, ctypes.byref(kod))) and kod.value == 259  # STILL_ACTIVE
    finally:
        k32.CloseHandle(h)


def win_agac_kapat(pid: int) -> bool:
    """Süreci ve çocuklarını kapatır (taskkill /T /F). Süreç yoksa False."""
    if not _win_yasiyor(pid):
        return False
    try:
        subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=15)
    except (OSError, subprocess.TimeoutExpired):
        pass
    return True


def _win_job_kur():
    """Köprüyü (ve ondan doğan her süreci) bir Job nesnesine koyar: köprü ne şekilde kapanırsa kapansın ajanlar,
    MCP'ler ve terminaller de kapanır (Linux'taki süreç grubunun yerine). Kendini yenileyen köprü işten çıkarak
    (BREAKAWAY) yeni kopyasını başlatır."""
    try:
        import ctypes
        from ctypes import wintypes

        class TEMEL(ctypes.Structure):
            _fields_ = [("PerProcessUserTimeLimit", ctypes.c_int64), ("PerJobUserTimeLimit", ctypes.c_int64),
                        ("LimitFlags", wintypes.DWORD), ("MinimumWorkingSetSize", ctypes.c_size_t),
                        ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", wintypes.DWORD),
                        ("Affinity", ctypes.c_size_t), ("PriorityClass", wintypes.DWORD),
                        ("SchedulingClass", wintypes.DWORD)]

        class IO(ctypes.Structure):
            _fields_ = [(a, ctypes.c_uint64) for a in ("Okuma", "Yazma", "Diger", "OkunanBayt", "YazilanBayt",
                                                        "DigerBayt")]

        class GENIS(ctypes.Structure):
            _fields_ = [("Temel", TEMEL), ("Io", IO), ("ProcessMemoryLimit", ctypes.c_size_t),
                        ("JobMemoryLimit", ctypes.c_size_t), ("PeakProcessMemoryUsed", ctypes.c_size_t),
                        ("PeakJobMemoryUsed", ctypes.c_size_t)]

        k32 = ctypes.windll.kernel32
        k32.CreateJobObjectW.restype = wintypes.HANDLE
        k32.GetCurrentProcess.restype = wintypes.HANDLE
        job = k32.CreateJobObjectW(None, None)
        if not job:
            return
        bilgi = GENIS()
        # KILL_ON_JOB_CLOSE | BREAKAWAY_OK
        bilgi.Temel.LimitFlags = 0x2000 | 0x0800
        k32.SetInformationJobObject(wintypes.HANDLE(job), 9, ctypes.byref(bilgi), ctypes.sizeof(bilgi))
        k32.AssignProcessToJobObject(wintypes.HANDLE(job), wintypes.HANDLE(k32.GetCurrentProcess()))
        globals()["_WIN_JOB"] = job  # kapanana dek açık kalsın
    except Exception:  # noqa: BLE001 — olmazsa yalnız artık süreç kalabilir
        pass


def windows_path_tazele():
    """Kurulumdan sonra PATH: winget/npm/Claude kurucusu kayıt defterindeki PATH'i günceller, çalışan köprünün
    ortamı eski kalır. Kullanıcı ve sistem PATH'i yeniden okunur, bilinen araç klasörleri eklenir."""
    if not WINDOWS:
        return
    import winreg
    yollar: list[str] = []

    def oku(kok, anahtar):
        try:
            with winreg.OpenKey(kok, anahtar) as k:
                v, _ = winreg.QueryValueEx(k, "Path")
                return [os.path.expandvars(x) for x in str(v).split(";") if x]
        except OSError:
            return []
    ev = Path.home()
    yerel = Path(os.environ.get("LOCALAPPDATA") or ev / "AppData/Local")
    dolasan = Path(os.environ.get("APPDATA") or ev / "AppData/Roaming")
    bilinen = [ev / ".local/bin", dolasan / "npm", yerel / "Microsoft/WinGet/Links",
               yerel / "Microsoft/WindowsApps", yerel / "agy/bin", ev / ".opencode/bin", ev / ".bun/bin",
               Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "Git/cmd",
               Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "nodejs",
               Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "GitHub CLI",
               Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "Tailscale",
               # openssl (imza anahtarı) Git for Windows'la gelir; en sona: Windows'un find/sort'unu gölgelemesin
               Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "Git/usr/bin"]
    for d in [*os.environ.get("PATH", "").split(os.pathsep),
              *oku(winreg.HKEY_CURRENT_USER, "Environment"),
              *oku(winreg.HKEY_LOCAL_MACHINE, r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment"),
              *map(str, bilinen)]:
        if d and d not in yollar and (d in os.environ.get("PATH", "") or Path(d).is_dir()):
            yollar.append(d)
    os.environ["PATH"] = os.pathsep.join(yollar)


if WINDOWS:
    for _ad in ("SIGKILL", "SIGHUP", "SIGQUIT"):
        if not hasattr(signal, _ad):
            setattr(signal, _ad, signal.SIGTERM)

    def _win_killpg(pid: int, sig: int):
        """os.killpg karşılığı: 0 → yaşıyor mu, diğerleri → ağacı kapat."""
        if sig == 0:
            if not _win_yasiyor(pid):
                raise ProcessLookupError(pid)
            return
        if not win_agac_kapat(pid):
            raise ProcessLookupError(pid)
    os.killpg = _win_killpg
    os.getuid = os.geteuid = lambda: 0  # yalnız "sudo gerekir mi" ve /tmp soketleri için soruluyordu

    _popen_ilk = subprocess.Popen.__init__

    def _popen_win(self, args, *a, **kw):
        if isinstance(args, (list, tuple)) and args and args[0] == "env":
            # "env AD=DEĞER komut": Windows'ta env yok; değişkenler sürecin ortamına konur
            args, ortam = list(args[1:]), dict(kw.get("env") or os.environ)
            while args and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", args[0]):
                k, _, v = args.pop(0).partition("=")
                ortam[k] = v
            kw["env"] = ortam
        kw.pop("start_new_session", None)
        kw.pop("process_group", None)
        kw["creationflags"] = kw.get("creationflags", 0) | CREATE_NO_WINDOW
        if isinstance(args, (list, tuple)) and not kw.get("shell"):
            args = win_argv(list(args))
        _popen_ilk(self, args, *a, **kw)
    subprocess.Popen.__init__ = _popen_win


WINDOWS_KUR_BETIK = r"""param([string]$Ajanlar = "-")
# Atölye: Windows'ta geliştirme araçları ve ajanlar. Çıktı: "==> adım", "✓ tamam", "! uyarı".
$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$liste = @($Ajanlar.Split(",") | Where-Object { $_ -and $_ -ne "-" })
$hata = 0

function Yolu-Tazele {
  $env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" +
              [Environment]::GetEnvironmentVariable("Path", "User") + ";" +
              "$env:USERPROFILE\.local\bin;$env:APPDATA\npm;$env:LOCALAPPDATA\agy\bin"
}
function Var($ad) { return [bool](Get-Command $ad -ErrorAction SilentlyContinue) }
function Winget($kimlik, $ad) {
  if (-not (Var "winget")) { Write-Output "! winget yok: $ad elle kurulmalı (Microsoft Store › Uygulama Yükleyicisi)"; $script:hata = 1; return }
  Write-Output "==> $ad kuruluyor (winget)"
  winget install -e --id $kimlik --accept-source-agreements --accept-package-agreements --disable-interactivity 2>&1 | ForEach-Object { "$_" }
  Yolu-Tazele
}

Yolu-Tazele
if (-not (Var "git")) { Winget "Git.Git" "Git" } else { Write-Output "✓ Git kurulu" }
if (-not (Var "gh")) { Winget "GitHub.cli" "GitHub CLI" } else { Write-Output "✓ GitHub CLI kurulu" }
$nodeGerek = ($liste -contains "codex") -or ($liste -contains "opencode")
if ($nodeGerek -and -not (Var "npm")) { Winget "OpenJS.NodeJS.LTS" "Node.js" }

foreach ($a in $liste) {
  switch ($a) {
    "claude" {
      Write-Output "==> Claude Code kuruluyor"
      if (Var "claude") { Write-Output "✓ Claude Code zaten kurulu"; break }
      try { Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression } catch { Write-Output "! $_" }
      Yolu-Tazele
      if (Var "claude") { Write-Output "✓ Claude Code kuruldu" } else { Write-Output "! Claude Code kurulamadı"; $hata = 1 }
    }
    "codex" {
      Write-Output "==> Codex kuruluyor"
      if (-not (Var "npm")) { Write-Output "! npm yok (Node.js kurulamadı)"; $hata = 1; break }
      npm install -g @openai/codex 2>&1 | ForEach-Object { "$_" }
      Yolu-Tazele
      if (Var "codex") { Write-Output "✓ Codex kuruldu" } else { Write-Output "! Codex kurulamadı"; $hata = 1 }
    }
    "opencode" {
      Write-Output "==> OpenCode kuruluyor"
      if (-not (Var "npm")) { Write-Output "! npm yok (Node.js kurulamadı)"; $hata = 1; break }
      npm install -g opencode-ai 2>&1 | ForEach-Object { "$_" }
      Yolu-Tazele
      if (Var "opencode") { Write-Output "✓ OpenCode kuruldu" } else { Write-Output "! OpenCode kurulamadı"; $hata = 1 }
    }
    "agy" {
      Write-Output "==> Antigravity CLI kuruluyor"
      if (Var "agy") { Write-Output "✓ Antigravity CLI zaten kurulu"; break }
      try { Invoke-RestMethod https://antigravity.google/cli/install.ps1 | Invoke-Expression } catch { Write-Output "! $_" }
      Yolu-Tazele
      if (Var "agy") { Write-Output "✓ Antigravity CLI kuruldu" } else { Write-Output "! Antigravity CLI kurulamadı"; $hata = 1 }
    }
  }
}
if ($hata -eq 0) { Write-Output "✓ Kurulum tamamlandı" }
exit $hata
"""


class SanalTTY:
    """Sanal terminalde çalışan süreç: Linux/Termux'ta pty, Windows'ta ConPTY (pywinpty). Çıktı [al] ile olay
    döngüsünde bayt olarak gelir (b"": kapandı)."""

    def __init__(self, argv: list[str], cwd, env: dict, sutun: int, satir: int, al):
        self.al = al
        self.loop = asyncio.get_running_loop()
        self.kapandi = False
        if WINDOWS:
            from winpty import PtyProcess
            self._p = PtyProcess.spawn(win_argv(list(argv)), cwd=str(cwd), env=env,
                                       dimensions=(max(satir, 2), max(sutun, 10)))
            self.pid = self._p.pid
            import threading
            threading.Thread(target=self._win_oku, daemon=True).start()
            return
        import pty
        self.fd, ikincil = pty.openpty()
        self.boyut(sutun, satir)
        self._p = subprocess.Popen(argv, cwd=str(cwd), env=env, stdin=ikincil, stdout=ikincil, stderr=ikincil,
                                   start_new_session=True, close_fds=True)
        self.pid = self._p.pid
        os.close(ikincil)
        os.set_blocking(self.fd, False)
        self.loop.add_reader(self.fd, self._oku)

    def _win_oku(self):
        while True:
            try:
                veri = self._p.read(65536)
            except EOFError:
                veri = ""
            except Exception:  # noqa: BLE001
                veri = ""
            b = veri.encode("utf-8", errors="replace") if isinstance(veri, str) else (veri or b"")
            if not b and not self._p.isalive():
                self.loop.call_soon_threadsafe(self._ver, b"")
                return
            if b:
                self.loop.call_soon_threadsafe(self._ver, b)

    def _oku(self):
        try:
            ham = os.read(self.fd, 65536)
        except BlockingIOError:
            return
        except OSError:
            ham = b""
        if not ham:
            try:
                self.loop.remove_reader(self.fd)
            except (ValueError, OSError):
                pass
        self._ver(ham)

    def _ver(self, b: bytes):
        if self.kapandi:
            return
        if not b:
            self.kapandi = True
        self.al(b)

    def yaz(self, b: bytes):
        if WINDOWS:
            self._p.write(b.decode("utf-8", errors="replace"))
        else:
            os.write(self.fd, b)

    def boyut(self, sutun: int, satir: int):
        if WINDOWS:
            self._p.setwinsize(max(satir, 2), max(sutun, 10))
        else:
            fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", max(satir, 2), max(sutun, 10), 0, 0))

    def kod(self) -> int | None:
        """Çıkış kodu; sürüyorsa None."""
        if WINDOWS:
            return None if self._p.isalive() else self._p.exitstatus
        return self._p.poll()

    async def bekle(self, sure: float) -> int | None:
        son = time.monotonic() + sure
        while self.kod() is None and time.monotonic() < son:
            await asyncio.sleep(0.1)
        return self.kod()

    def sinyal(self, sig):
        """Linux'ta süreç grubuna sinyal; Windows'ta ağacı kapatır."""
        try:
            if WINDOWS:
                win_agac_kapat(self.pid)
            else:
                os.killpg(self.pid, sig)
        except (ProcessLookupError, PermissionError):
            pass

    async def kapat(self, sure: float = 5):
        self.sinyal(signal.SIGTERM)
        if await self.bekle(sure) is None:
            self.sinyal(signal.SIGKILL)
        self.serbest()

    def serbest(self):
        if WINDOWS:
            try:
                self._p.close(force=True)
            except Exception:  # noqa: BLE001
                pass
        else:
            try:
                self.loop.remove_reader(self.fd)
            except (ValueError, OSError):
                pass
            try:
                os.close(self.fd)
            except OSError:
                pass

# Paket yöneticisi: (ad, bulunacak komut, kurma şablonu, güncelleme komutu). {p} = boşlukla ayrılmış paketler.
PAKET_YONETICILERI = [
    ("pacman", "pacman", "pacman -S --needed {p}", "pacman -Syu"),
    ("apt", "apt-get", "apt install {p}", "apt update && apt upgrade"),
    ("dnf", "dnf", "dnf install {p}", "dnf upgrade"),
]


def paket_yoneticisi() -> dict | None:
    """Köprünün makinesindeki paket yöneticisi ve komut şablonları. Kurulum kullanıcının önünde, köprünün
    terminalinde yapılır: root değilsek sudo eklenir, parolayı kullanıcı kendisi girer."""
    if TERMUX:
        return {"ad": "pkg", "kur": "pkg install -y {p}", "guncelle": "pkg upgrade -y"}
    if WINDOWS:
        if not _win_bul("winget"):
            return None
        # PowerShell; winget tek seferde bir paket kurar. Yönetici izni gerekirse Windows kendisi sorar.
        sec = "-e --accept-source-agreements --accept-package-agreements"
        return {"ad": "winget",
                "kur": f"'{{p}}'.Split(' ') | ForEach-Object {{ winget install {sec} --id $_ }}",
                "guncelle": f"winget upgrade --all {sec}"}
    if not sys.platform.startswith("linux"):
        return None
    sudo = "" if os.geteuid() == 0 else "sudo "
    for ad, komut, kur, guncelle in PAKET_YONETICILERI:
        if shutil.which(komut):
            return {"ad": ad, "kur": sudo + kur,
                    "guncelle": " && ".join(sudo + k.strip() for k in guncelle.split("&&"))}
    return None


def _grup_uyeleri(pgid: int, oturum: str) -> list[int]:
    """[pgid] grubunda, ortamında ATOLYE_OTURUM=[oturum] olan süreçler. Grubun eski üyeleri ölmüşse numara
    başka bir sürece verilmiş olabilir: yalnız bu oturumdan doğduğu doğrulananlar döner."""
    if WINDOWS:  # Windows'ta süreç grubu yok: oturumun ağacı Job ve taskkill /T ile kapanır
        return []
    imza = f"ATOLYE_OTURUM={oturum}".encode()
    out = []
    for d in Path("/proc").iterdir():
        if not d.name.isdigit():
            continue
        try:
            stat = (d / "stat").read_text()
            alanlar = stat[stat.rindex(")") + 2:].split()
            if int(alanlar[2]) != pgid or alanlar[0] == "Z":
                continue
            if imza in (d / "environ").read_bytes().split(b"\0"):
                out.append(int(d.name))
        except (OSError, ValueError, IndexError):
            continue
    return out


def _surece_sinyal(pid: int, sig: int):
    try:
        os.kill(pid, sig)
    except (ProcessLookupError, PermissionError):
        pass


def _grup_sinyal(pid: int, sig: int) -> bool:
    """Süreç grubuna sinyal; grup yoksa (boşaldıysa) False."""
    try:
        os.killpg(pid, sig)
        return True
    except (ProcessLookupError, PermissionError):
        return False


async def grubu_kapat(p: asyncio.subprocess.Process | None, sure: float = 5.0):
    """[p]'yi ve onun başlattığı her şeyi kapatır: ajanın stdio MCP sunucuları, uvx'in altındaki
    python, node alt süreçleri. Yalnız p.kill() bunları sahipsiz bırakıyordu (systemd'ye geçip
    yaşamaya devam ediyor, günlerce birikip sunucunun belleğini bitiriyordu).
    p start_new_session=True ile başlatılmış olmalı: süreç grubunun numarası p.pid'dir; lider çoktan
    çıkmış olsa da gruptaki artıklar bu numarayla bulunur. Önce SIGTERM, grup [sure] içinde
    boşalmazsa SIGKILL; sonunda lider beklenip toplanır (zombi kalmaz)."""
    if p is None:
        return
    if _grup_sinyal(p.pid, signal.SIGTERM):
        son = time.monotonic() + sure
        while time.monotonic() < son and _grup_sinyal(p.pid, 0):
            await asyncio.sleep(0.1)
        _grup_sinyal(p.pid, signal.SIGKILL)
    elif p.returncode is None:
        try:
            p.kill()
        except ProcessLookupError:
            pass
    if p.returncode is None:
        try:
            await asyncio.wait_for(p.wait(), sure)
        except asyncio.TimeoutError:
            pass


# ---------------------------------------------------------------- ekran denetimi
#
# Ajanlar (Claude, Codex…) köprünün makinesinin ekranını görür, fareyi ve klavyeyi kullanır. Varsayılan kapalı:
# Ayarlar'dan açılır (EV/ekran.json); her oturumda ilk kullanımda onay kartı çıkar. Wayland'de (KDE, GNOME)
# masaüstünün resmi uzaktan masaüstü portalı kullanılır: ilk seferde masaüstü bir izin penceresi açar, izin
# hatırlanır. Portal oturumunu ayrı bir yardımcı süreç tutar (--ekran-yardimci): DBus/GLib köprüye girmez.

EKRAN_EN = 1280  # modele giden görüntünün en fazla genişliği (koordinatlar geri ölçeklenir)
# Telefonda (Termux) ekranı Atölye uygulaması yönetir (Android erişilebilirlik hizmeti): bağlanırken "cihaz":
# ["ekran"] diyen istemciler; değer bağlanma zamanı (en son bağlanan seçilir).
ANDROID_EKRAN: dict = {}
# Bilgisayardaki (ofis, ev) köprünün ajanı telefonu kullanırken (telefon MCP'si): ekran işlemleri bu istekte
# bilgisayarın ekranına değil, bağlı telefondaki Atölye uygulamasına gider.
TELEFON_HEDEF: contextvars.ContextVar[bool] = contextvars.ContextVar("telefon_hedef", default=False)
# Telefon bir kez "ajanlara açıldı" mı: açıldıysa bu makinedeki sohbetlere telefon araçları verilir.
TELEFON_AJAN_DOSYASI = EV / "telefon_ajan"

# Telefonda dokunulacak öğenin yazısına göre güvenlik: ödeme adımlarına hiç dokunulmaz, gönderme/silme gibi
# geri alınamaz adımlar telefonun üstünde çıkan onayla yapılır.
ODEME_DESENI = re.compile(
    r"\b(öde|ödeme(yi)?\s+(yap|tamamla|onayla)|ödemeye\s+geç|satın\s+al|sipariş(i)?\s+(ver|onayla|tamamla)|"
    r"sepeti\s+onayla|para\s+gönder|para\s+transferi|havale|eft|abone\s+ol|aboneliği\s+başlat|"
    r"pay|pay\s+now|buy|buy\s+now|purchase|checkout|check\s+out|place\s+order|confirm\s+(payment|order)|"
    r"send\s+money|subscribe|start\s+subscription)\b", re.I)
ONAYLI_DESENI = re.compile(
    r"\b(gönder|yolla|sil|kalıcı\s+olarak\s+sil|kaldır|yayınla|paylaş|tweetle|send|delete|remove|publish|"
    r"post|share|tweet|reply\s+all)\b", re.I)


def telefon_oge_yazisi(agac: str, no: int | None = None, x: float | None = None, y: float | None = None) -> str:
    """Telefonun öğe listesinden ([n] Tür "yazı" (x,y) …) dokunulacak öğenin yazısı. Yazısı yoksa hemen
    ardından gelen (içindeki) öğelerin yazıları; koordinatla dokunuşta en yakın yazılı öğe (60 px içinde)."""
    satirlar = []
    for satir in (agac or "").splitlines():
        e = re.match(r"\[(\d+)\]\s+\S+\s+(?:\"(.*)\"\s+)?\((-?\d+),(-?\d+)\)(.*)$", satir)
        if e:
            tiklanir = bool(re.search(r"\b(tıklanır|clickable)\b", e.group(5) or ""))
            satirlar.append((int(e.group(1)), e.group(2) or "", int(e.group(3)), int(e.group(4)), tiklanir))
    if no is not None:
        i = next((i for i, s in enumerate(satirlar) if s[0] == no), None)
        if i is None:
            return ""
        if satirlar[i][1]:
            return satirlar[i][1]
        # yazısız düğme: hemen ardından gelen, kendisi tıklanmayan (içindeki) öğelerin yazısı
        yazilar = []
        for s in satirlar[i + 1:i + 4]:
            if s[4]:
                break
            if s[1]:
                yazilar.append(s[1])
        return " ".join(yazilar)
    if x is None or y is None:
        return ""
    yakin = [(abs(s[2] - x) + abs(s[3] - y), s[1]) for s in satirlar if s[1]]
    yakin = [a for a in yakin if a[0] <= 60]
    return min(yakin)[1] if yakin else ""
EKRAN_BOSTA = 120  # bu kadar saniye eylem olmazsa portal oturumu kapanır (masaüstündeki gösterge söner)


def ekran_ayari() -> dict:
    try:
        d = json.loads((EV / "ekran.json").read_text(encoding="utf-8"))
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def plan_akisi_acik() -> bool:
    """Plan akışı (Ayarlar'dan açılır, varsayılanı kapalı): plan kipinde biten turun planı karta çıkar, Claude'un
    plan onayı (ExitPlanMode) karta taşınır, istenirse plan incelenir. Kapalıyken plan kipi eskisi gibi."""
    try:
        d = json.loads((EV / "plan.json").read_text(encoding="utf-8"))
        return isinstance(d, dict) and bool(d.get("acik"))
    except (OSError, ValueError):
        return False


PLAN_DOSYASI = Path(".atolye") / "plan.md"

# ---------------------------------------------------------------- ortak proje hafızası
#
# Projenin kökünde .atolye/hafiza.md: Claude, Codex ve Antigravity aynı dosyayı paylaşır, kullanıcı elle
# düzenleyebilir. "Kararlar" ve "Bilinenler"i ajanlar hafizaya_yaz aracıyla ekler; "Son çalışmalar"ı köprü
# kendisi tutar (dosya değiştiren her sohbetin tek satırı, yapay zekâ harcamadan). Yeni bir ajan bağlamı
# başlarken dosya ilk mesajın başına eklenir (sistem istemi değişmez, önbellek bozulmaz); sohbet sürerken
# başka bir ajanın eklediği satırlar bir sonraki mesajla iletilir.
HAFIZA_DOSYASI = Path(".atolye") / "hafiza.md"
HAFIZA_BOLUMLERI = {"karar": ("Kararlar", "Decisions"), "bilgi": ("Bilinenler", "Known facts"),
                    "calisma": ("Son çalışmalar", "Recent work")}
HAFIZA_SINIRI = {"karar": 40, "bilgi": 60, "calisma": 12}
HAFIZA_NOT_SINIRI = 8000  # ajana giden en çok karakter
HAFIZA_SATIR_SINIRI = 400


def hafiza_bos() -> str:
    return (_t("# Proje hafızası") + "\n\n" + "<!-- " + _t(
        "Atölye: Claude, Codex ve Antigravity bu dosyayı paylaşır; yeni sohbetin ajanı başta okur. "
        "Elle düzenleyebilirsin.") + " -->\n" + "".join(
        f"\n## {_t(v[0])}\n" for v in HAFIZA_BOLUMLERI.values()))


def hafiza_coz(metin: str) -> list[list]:
    """Dosya → [[başlık satırı ya da None, [satırlar]], …]; başlıklar sırasıyla korunur."""
    parcalar: list[list] = [[None, []]]
    for satir in metin.splitlines():
        if satir.startswith("## "):
            parcalar.append([satir, []])
        else:
            parcalar[-1][1].append(satir)
    return parcalar


def _hafiza_bolum_turu(baslik: str | None) -> str | None:
    ad = (baslik or "")[3:].strip().casefold()
    return next((k for k, adlar in HAFIZA_BOLUMLERI.items() if ad in {a.casefold() for a in adlar}), None)


def hafiza_ekle(metin: str, tur: str, satir: str, anahtar: str | None = None) -> str:
    """Bölüme madde ekler. "calisma"da en yeni başta ve aynı anahtarlı (oturum) eski satırın yerine geçer;
    diğerlerinde sona eklenir, aynısı varsa eklenmez. Sınırı aşan en eski maddeler düşer."""
    parcalar = hafiza_coz(metin or hafiza_bos())
    bolum = next((p for p in parcalar if _hafiza_bolum_turu(p[0]) == tur), None)
    if bolum is None:
        bolum = [f"## {_t(HAFIZA_BOLUMLERI[tur][0])}", []]
        parcalar.append(bolum)
    maddeler = [x for x in bolum[1] if x.startswith("- ")]
    diger = [x for x in bolum[1] if not x.startswith("- ") and x.strip()]
    yeni = "- " + " ".join(satir.split())[:HAFIZA_SATIR_SINIRI]
    isaret = f"<!-- o:{anahtar} -->" if anahtar else None
    if isaret:
        yeni += " " + isaret
        maddeler = [x for x in maddeler if not x.endswith(isaret)]
    if tur == "calisma":
        maddeler = [yeni] + maddeler
        maddeler = maddeler[:HAFIZA_SINIRI[tur]]
    else:
        govde = yeni.split(": ", 1)[-1]
        if any(x.split(": ", 1)[-1] == govde for x in maddeler):
            return hafiza_yaz_metni(parcalar)
        maddeler = (maddeler + [yeni])[-HAFIZA_SINIRI[tur]:]
    bolum[1] = diger + maddeler
    return hafiza_yaz_metni(parcalar)


def hafiza_yaz_metni(parcalar: list[list]) -> str:
    out: list[str] = []
    for baslik, satirlar in parcalar:
        if baslik is not None:
            if out and out[-1] != "":
                out.append("")
            out.append(baslik)
        out.extend(satirlar if baslik is None else [x for x in satirlar if x.strip()])
    return "\n".join(out).strip() + "\n"


def hafiza_maddeleri(metin: str) -> set[str]:
    return {x.strip() for x in (metin or "").splitlines() if x.startswith("- ")}


def hafiza_bolum_maddeleri(metin: str, turler: tuple[str, ...] = ("karar", "bilgi")) -> list[str]:
    return [x.strip() for b, satirlar in hafiza_coz(metin or "") if _hafiza_bolum_turu(b) in turler
            for x in satirlar if x.startswith("- ")]


def hafiza_ajana(metin: str) -> str:
    """Ajana gidecek biçim: yorumlar ve oturum işaretleri atılır, boş bölümler gösterilmez, uzunsa kesilir."""
    temiz = re.sub(r"<!--.*?-->", "", metin or "", flags=re.S)
    parcalar = [p for p in hafiza_coz(temiz) if p[0] is None or any(x.strip() for x in p[1])]
    sonuc = "\n".join(x.rstrip() for x in hafiza_yaz_metni(parcalar).splitlines()).strip()
    if len(sonuc) > HAFIZA_NOT_SINIRI:
        sonuc = sonuc[:HAFIZA_NOT_SINIRI].rsplit("\n", 1)[0] + "\n…"
    return sonuc if hafiza_maddeleri(sonuc) else ""


def masaustu_ortami() -> dict[str, str]:
    """Grafik oturumun ortamı. Köprü servisi masaüstünden önce başladıysa WAYLAND_DISPLAY vb. kendi ortamında
    yoktur: systemd kullanıcı yöneticisinin güncel ortamından alınır."""
    env = dict(os.environ)
    if TERMUX or not sys.platform.startswith("linux"):
        return env
    try:
        r = subprocess.run(["systemctl", "--user", "show-environment"], capture_output=True, text=True, timeout=5)
        for satir in r.stdout.splitlines():
            k, _, v = satir.partition("=")
            if v and k in ("WAYLAND_DISPLAY", "DISPLAY", "XDG_SESSION_TYPE", "XDG_CURRENT_DESKTOP", "XAUTHORITY",
                           "DBUS_SESSION_BUS_ADDRESS", "XDG_RUNTIME_DIR"):
                env[k] = v
    except (OSError, subprocess.TimeoutExpired):
        pass
    return env


LIFEOS_EKRAN_SURUMU = "0.1.0-293"  # pano türü, çoklu ekran, izinliyken hızlı görüntü, "denetim durdur"
_lifeos_ekran_onbellek: list = []  # [(zaman, komut ya da None)]


def lifeos_ekrani() -> str | None:
    """LifeOS'un kendi ekran katmanı (`lifeos mcp sun`) bu makinede kullanılabiliyorsa `lifeos` komutunun yolu.
    LifeOS'ta bilgisayar kontrolünü Atölye'nin kendi yardımcısı değil LifeOS yapar: tek yerde bakılır, LifeOS'un
    Yankı'sı da aynısını kullanır. Windows'ta, başka dağıtımlarda ve telefonda Atölye'nin kendi yolu sürer.
    ATOLYE_LIFEOS (deneme): başka bir lifeos komutu; o zaman sürüm denetlenmez. Sonuç bir dakika saklanır."""
    if TERMUX or WINDOWS or not sys.platform.startswith("linux"):
        return None
    if _lifeos_ekran_onbellek and time.monotonic() - _lifeos_ekran_onbellek[0][0] < 60:
        return _lifeos_ekran_onbellek[0][1]
    ozel = os.environ.get("ATOLYE_LIFEOS")
    exe = shutil.which(ozel or "lifeos")
    try:
        if exe and not ozel:
            surum = subprocess.run(["pacman", "-Q", "lifeos"], capture_output=True, text=True, timeout=5)
            v = surum.stdout.split()[1] if surum.returncode == 0 and len(surum.stdout.split()) > 1 else ""
            kar = subprocess.run(["vercmp", v, LIFEOS_EKRAN_SURUMU], capture_output=True, text=True, timeout=5)
            if not v or kar.returncode != 0 or int(kar.stdout.strip() or "-1") < 0:
                exe = None
        if exe:
            d = json.loads(subprocess.run([exe, "ekran", "denetim", "--json"], capture_output=True, text=True,
                                          timeout=15, env=masaustu_ortami()).stdout or "{}")
            if not isinstance(d, dict) or "support" not in d or d.get("support"):
                exe = None
    except (OSError, ValueError, subprocess.SubprocessError):
        exe = None
    _lifeos_ekran_onbellek[:] = [(time.monotonic(), exe)]
    return exe


class LifeosEkran:
    """`lifeos mcp sun` ile konuşan kalıcı alt süreç (stdio JSON-RPC): köprünün ekran istekleri LifeOS'un ekran
    araçlarına (screen_shot, screen_click …) gider. Koordinatları ve öğe numaralarını LifeOS kendisi ölçekler;
    köprü dokunmaz. Süreç ilk istekte açılır, kapanırsa sonraki istekte yeniden açılır."""

    def __init__(self):
        self.p: asyncio.subprocess.Process | None = None
        self.kilit = asyncio.Lock()
        self.no = 0

    async def _yaz(self, m: dict):
        self.p.stdin.write((json.dumps(m, ensure_ascii=False) + "\n").encode())
        await self.p.stdin.drain()

    async def _oku(self, no: int, sure: float) -> dict:
        while True:
            satir = await asyncio.wait_for(self.p.stdout.readline(), sure)
            if not satir:
                raise RuntimeError(_t("LifeOS ekran denetimi kapandı"))
            try:
                y = json.loads(satir)
            except ValueError:
                continue
            if y.get("id") == no:
                return y

    async def _ac(self, exe: str):
        env = {k: v for k, v in masaustu_ortami().items() if k not in ("LIFEOS_READONLY", "LIFEOS_YZ_PROJE")}
        self.p = await asyncio.create_subprocess_exec(
            exe, "mcp", "sun", stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL, env=env, limit=64 * 1024 * 1024, start_new_session=True)
        self.no += 1
        await self._yaz({"jsonrpc": "2.0", "id": self.no, "method": "initialize", "params": {
            "protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "atolye", "version": SURUM}}})
        await self._oku(self.no, 30)
        await self._yaz({"jsonrpc": "2.0", "method": "notifications/initialized"})

    async def cagir(self, exe: str, ad: str, args: dict) -> list[dict]:
        """Bir LifeOS aracı: MCP içeriği (metin ve resim blokları). Araç hata verirse RuntimeError (metniyle)."""
        async with self.kilit:
            for deneme in (1, 2):
                if not self.p or self.p.returncode is not None:
                    await self._ac(exe)
                self.no += 1
                try:
                    await self._yaz({"jsonrpc": "2.0", "id": self.no, "method": "tools/call",
                                     "params": {"name": ad, "arguments": args}})
                except (OSError, ConnectionError):
                    self.p = None  # gönderilemedi (süreç kapanmış): yeniden aç, bir kez dene
                    if deneme == 2:
                        raise RuntimeError(_t("LifeOS ekran denetimi kapandı"))
                    continue
                try:
                    # ilk eylemde Plasma izin sorar: kullanıcının cevabı beklenir
                    y = await self._oku(self.no, 200)
                except asyncio.TimeoutError:
                    await self.kapat()
                    raise RuntimeError(_t("LifeOS ekran denetimi yanıt vermedi (masaüstünün izin penceresi "
                                          "onaylanmadı mı?)"))
                break
        if y.get("error"):
            raise RuntimeError(str((y["error"] or {}).get("message") or y["error"]))
        sonuc = y.get("result") or {}
        icerik = [b for b in sonuc.get("content") or [] if isinstance(b, dict)]
        if sonuc.get("isError"):
            raise RuntimeError("\n".join(b.get("text", "") for b in icerik if b.get("type") == "text")
                               or _t("LifeOS ekran denetimi hata verdi"))
        return icerik

    async def kapat(self):
        p, self.p = self.p, None
        if p and p.returncode is None:
            await grubu_kapat(p, 3)


LIFEOS_EKRAN = LifeosEkran()


class LifeosCanli:
    """`lifeos ekran canlı`: canlı uzak masaüstünün kalıcı süreci (JSON satırları). Görüntü ve girdi birbirini
    beklemez. Ajanların araçları (LifeosEkran) her eylemden sonra öğe listesini okuduğu için hareket başına ~430 ms
    tutuyor ve o sırada görüntüyü de bekletiyordu; burada 1 ms'den kısa. Süreç kapanınca LifeOS'un sanal faresi ve
    klavyesi de gider: telefon koparsa basılı tuş kalmaz."""
    BOS_SURE = 60  # sn: istek gelmezse kapanır

    def __init__(self):
        self.p: asyncio.subprocess.Process | None = None
        self.no = 0
        self.bekleyen: dict[int, asyncio.Future] = {}
        self.kilit = asyncio.Lock()
        self.son = 0.0

    async def _ac(self, exe: str):
        async with self.kilit:
            if self.p and self.p.returncode is None:
                return
            env = {k: v for k, v in masaustu_ortami().items() if k not in ("LIFEOS_READONLY", "LIFEOS_YZ_PROJE")}
            self.p = p = await asyncio.create_subprocess_exec(
                exe, "ekran", "canlı", stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.PIPE, env=env, limit=64 * 1024 * 1024, start_new_session=True)
            self.son = time.monotonic()
            asyncio.create_task(self._oku(p))
            asyncio.create_task(self._bosta_kapat(p))

    async def _oku(self, p):
        while satir := await p.stdout.readline():
            try:
                y = json.loads(satir)
            except ValueError:
                continue
            f = self.bekleyen.pop(y.get("no"), None)
            if f and not f.done():
                f.set_result(y)
        hata = (await p.stderr.read()).decode(errors="replace")
        await p.wait()
        if self.p is p:
            self.p = None
        for f in self.bekleyen.values():
            if not f.done():
                f.set_exception(AyrintiliHata(
                    _t("Uzak masaüstü için bu bilgisayarın LifeOS'unu güncelle (Mağaza › Güncellemeler)."),
                    {"lifeos_eski": True}) if "usage:" in hata.lower() or "kullanım:" in hata.lower() or p.returncode == 2
                    else RuntimeError(_t("Uzak masaüstü kapandı: {e}", e=kisa(hata.strip(), 200) or p.returncode)))
        self.bekleyen.clear()

    async def _bosta_kapat(self, p):
        while p.returncode is None:
            await asyncio.sleep(10)
            if time.monotonic() - self.son > self.BOS_SURE:
                return await self.kapat()

    async def iste(self, exe: str, istek: dict, sure: float = 15) -> dict:
        if not self.p or self.p.returncode is not None:
            await self._ac(exe)
        self.son = time.monotonic()
        self.no += 1
        no, f = self.no, asyncio.get_running_loop().create_future()
        self.bekleyen[no] = f
        try:
            # Yazma beklemesiz: aynı anda gelen girdiler geliş sırasıyla gider
            self.p.stdin.write((json.dumps({"no": no, **istek}, ensure_ascii=False) + "\n").encode())
            y = await asyncio.wait_for(f, sure)
        except asyncio.TimeoutError:
            raise RuntimeError(_t("Uzak masaüstü yanıt vermedi")) from None
        finally:
            self.bekleyen.pop(no, None)
        if y.get("hata"):
            if y.get("kapali"):
                raise AyrintiliHata(_t("LifeOS'ta bilgisayar kontrolü kapalı."), {"lifeos_kapali": True})
            raise RuntimeError(y["hata"])
        y.pop("no", None)
        return y

    async def kapat(self):
        p, self.p = self.p, None
        if p and p.returncode is None:
            with contextlib.suppress(OSError, ConnectionError):
                p.stdin.close()
            try:
                await asyncio.wait_for(p.wait(), 4)
            except asyncio.TimeoutError:
                await grubu_kapat(p, 2)


LIFEOS_CANLI = LifeosCanli()


def ekran_destegi() -> str | None:
    """Bu makinede ekran denetimi: "portal" (Wayland/X11, KDE ya da GNOME portalı), "android" (telefonda
    Atölye uygulaması bağlı), None: yapılamaz."""
    if TELEFON_HEDEF.get():
        return "android" if ANDROID_EKRAN else None
    if TERMUX:
        return "android" if ANDROID_EKRAN else None
    if WINDOWS:
        try:
            from PIL import ImageGrab  # noqa: F401
        except ImportError:
            return None
        return "windows"
    if not sys.platform.startswith("linux"):
        return None
    if lifeos_ekrani():
        return "lifeos"
    if masaustu_ortami().get("XDG_SESSION_TYPE") not in ("wayland", "x11"):
        return None
    try:
        import dbus  # noqa: F401  (yardımcı süreç kullanır)
        from gi.repository import GLib  # noqa: F401
    except ImportError:
        return None
    return "portal"


def masaustu_baslatma_komutu(dosya: str) -> list[str]:
    """Masaüstü uygulamasını köprünün süreç grubunun (cgroup) DIŞINDA başlatan komut. Köprünün içinden `gio launch`
    ile açılan Claude Desktop'un GPU, ağ ve sayfa süreçleri köprünün cgroup'unda kaldı; köprü yeniden başlayınca
    systemd onları da öldürdü, uygulama kapandı (21.12.2026). KDE'nin kstart'ı uygulamayı systemd'nin kendi
    birimi olarak başlatır ve hemen döner; yoksa systemd-run ile ayrı bir kapsam."""
    kimlik = Path(dosya).stem
    if shutil.which("kstart"):
        return ["kstart", "--application", kimlik]
    if shutil.which("systemd-run"):
        return ["systemd-run", "--user", "--scope", "--quiet", "--collect",
                f"--unit=app-atolye-{re.sub(r'[^A-Za-z0-9_-]', '-', kimlik)}-{uuid.uuid4().hex[:8]}",
                "gio" if shutil.which("gio") else "gtk-launch", *(["launch", dosya] if shutil.which("gio") else [kimlik])]
    return ["gio", "launch", dosya] if shutil.which("gio") else ["gtk-launch", kimlik]


CGROUP_KOKU = Path("/sys/fs/cgroup")


def _cgroup(pid: int) -> str | None:
    try:
        for satir in Path(f"/proc/{pid}/cgroup").read_text().splitlines():
            if satir.startswith("0::"):
                return satir[3:]
    except OSError:
        pass
    return None


def _ppid(pid: int) -> int:
    try:
        return int(Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[1])
    except (OSError, ValueError, IndexError):
        return 0


def _ortamda(pid: int, ad: bytes) -> bool:
    try:
        return any(x.startswith(ad + b"=") for x in Path(f"/proc/{pid}/environ").read_bytes().split(b"\0"))
    except OSError:
        return False


def kopru_cgroup_kurtar() -> list[tuple[int, str]]:
    """Köprünün cgroup'una düşmüş masaüstü uygulaması süreçlerini kendi yerlerine taşır (köprü yeniden başlayınca
    onları öldürmesin). Ebeveyni başka bir cgroup'ta olan süreç ebeveyninin yanına gider (Claude Desktop'un zygote'u,
    GPU ve ağ süreçleri); sahipsiz kalmış (systemd'ye devredilmiş) ve bir .desktop'tan başlatılmış (GIO_LAUNCHED_
    DESKTOP_FILE) ya da başka bir uygulamanın klasöründen çalışan süreç de o uygulamanın yanına. Ajanların kendi
    işleri (derleme, sunucu, terminal) köprüde kalır."""
    kendi = _cgroup(os.getpid())
    if not kendi or not (CGROUP_KOKU / kendi.lstrip("/") / "cgroup.procs").exists():
        return []
    yonetici = _ppid(os.getpid())  # systemd --user (servisin ebeveyni)
    tasinan: list[tuple[int, str]] = []
    for _ in range(6):
        try:
            pidler = [int(x) for x in (CGROUP_KOKU / kendi.lstrip("/") / "cgroup.procs").read_text().split()]
        except (OSError, ValueError):
            return tasinan
        degisti = False
        for pid in pidler:
            if pid == os.getpid():
                continue
            ebeveyn = _ppid(pid)
            hedef = None
            if ebeveyn and ebeveyn not in (1, yonetici):
                ecg = _cgroup(ebeveyn)
                if ecg and ecg != kendi and "/app.slice/" in ecg:
                    hedef = ecg
            elif ebeveyn == yonetici:
                try:
                    klasor = str(Path(os.readlink(f"/proc/{pid}/exe")).parent)
                except OSError:
                    klasor = ""
                hedef = next((cg for p_, cg in _uygulama_klasorleri().items() if klasor and p_ == klasor), None)
                if hedef is None and _ortamda(pid, b"GIO_LAUNCHED_DESKTOP_FILE"):
                    hedef = "yeni"
            if not hedef:
                continue
            try:
                if hedef == "yeni":
                    subprocess.run(["busctl", "--user", "call", "org.freedesktop.systemd1", "/org/freedesktop/systemd1",
                                    "org.freedesktop.systemd1.Manager", "StartTransientUnit", "ssa(sv)a(sa(sv))",
                                    f"app-atolye-kurtarilan-{pid}.scope", "fail", "1", "PIDs", "au", "1", str(pid), "0"],
                                   capture_output=True, timeout=10, check=True)
                else:
                    (CGROUP_KOKU / hedef.lstrip("/") / "cgroup.procs").write_text(str(pid))
                tasinan.append((pid, hedef))
                degisti = True
            except (OSError, subprocess.SubprocessError):
                continue
        if not degisti:
            break
    return tasinan


def _uygulama_klasorleri() -> dict[str, str]:
    """Kendi kapsamında (app.slice) çalışan uygulamaların program klasörü → cgroup'u."""
    out: dict[str, str] = {}
    for d in Path("/proc").iterdir():
        if not d.name.isdigit():
            continue
        cg = _cgroup(int(d.name))
        if not cg or "/app.slice/app-" not in cg or "atolye-kurtarilan" in cg:
            continue
        try:
            klasor = str(Path(os.readlink(d / "exe")).parent)
        except OSError:
            continue
        if klasor.startswith(("/usr/bin", "/bin", "/usr/local/bin")):
            continue  # ortak klasör: hangi uygulamaya ait olduğu buradan anlaşılmaz
        out.setdefault(klasor, cg)
    return out


# Telefondan açılıp yeniden başlatılabilen masaüstü yapay zekâ uygulamaları (.desktop kimliği, görünen ad). Bellek
# dolup kapanan Claude Desktop'u ekran kontrolü olmadan geri açmak için (21.12.2026).
MASAUSTU_AJANLARI = (("com.anthropic.Claude", "Claude Desktop"), ("chatgpt", "ChatGPT / Codex"),
                     ("antigravity-app", "Antigravity"))


def _desktop_dosyasi(kimlik: str) -> Path | None:
    dizinler = [Path.home() / ".local/share/applications"] + [
        Path(d) / "applications" for d in (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":") if d]
    return next((d / f"{kimlik}.desktop" for d in dizinler if (d / f"{kimlik}.desktop").is_file()), None)


def _desktop_programi(dosya: Path) -> str | None:
    """.desktop'un Exec'indeki programın adı (ör. claude-desktop)."""
    try:
        bolum = dosya.read_text(errors="replace").split("[Desktop Action", 1)[0]
    except OSError:
        return None
    e = re.search(r"^Exec=(\S+)", bolum, re.M)
    return Path(e.group(1).strip('"')).name if e else None


def masaustu_ajan_surecleri(program: str) -> list[int]:
    """Uygulamanın ana süreçleri (Electron'un --type= alt süreçleri dışında)."""
    out = []
    for d in Path("/proc").iterdir():
        if not d.name.isdigit():
            continue
        try:
            arg = (d / "cmdline").read_bytes().split(b"\0")
        except OSError:
            continue
        if not arg or not arg[0]:
            continue
        if Path(arg[0].decode(errors="replace")).name == program and not any(a.startswith(b"--type=") for a in arg):
            out.append(int(d.name))
    return sorted(out)


CLAUDE_DESKTOP_GUNLUGU = Path.home() / ".config" / "Claude" / "logs" / "main.log"
# Claude Desktop'un çöktüğünü (kullanıcının kapatmadığını) gösteren günlük satırları
CLAUDE_COKME_IZLERI = ("terminal crash loop", "process gone (reason=killed", "reason=crashed", "GPU process isn't usable",
                       "render process gone")


def claude_desktop_coktu_mu(yol: Path = CLAUDE_DESKTOP_GUNLUGU) -> bool:
    """Son açılışından sonra günlüğünde çökme izi var mı (kullanıcı kapattıysa iz olmaz, yeniden açılmaz)."""
    try:
        with open(yol, "rb") as f:
            f.seek(max(0, yol.stat().st_size - 131072))
            son = f.read().decode(errors="replace")
    except OSError:
        return False
    son = son.rsplit("Starting app", 1)[-1]
    return any(iz in son for iz in CLAUDE_COKME_IZLERI)


def masaustu_ajanlari() -> list[dict]:
    out = []
    for kimlik, ad in MASAUSTU_AJANLARI:
        dosya = _desktop_dosyasi(kimlik)
        program = _desktop_programi(dosya) if dosya else None
        if program:
            out.append({"kimlik": kimlik, "ad": ad, "calisiyor": bool(masaustu_ajan_surecleri(program))})
    return out


def masaustu_uygulamasi(ad: str) -> tuple[str, str] | None:
    """Adı (ya da adının bir parçası) verilen masaüstü uygulaması: (.desktop yolu, görünen ad)."""
    aranan = ad.strip().casefold()
    if not aranan:
        return None
    dizinler = [Path.home() / ".local/share/applications", Path("/var/lib/flatpak/exports/share/applications"),
                Path.home() / ".local/share/flatpak/exports/share/applications"]
    dizinler += [Path(d) / "applications" for d in
                 (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":") if d]
    adaylar = []
    for d in dizinler:
        for f in (d.glob("*.desktop") if d.is_dir() else []):
            try:
                metin = f.read_text(errors="replace")
            except OSError:
                continue
            bolum = metin.split("[Desktop Action", 1)[0]
            if re.search(r"^(NoDisplay|Hidden)=true", bolum, re.M) or "Type=Application" not in bolum:
                continue
            adlar = re.findall(r"^(?:Name|Name\[[\w@.-]+\]|GenericName|X-GNOME-FullName)=(.+)$", bolum, re.M)
            gorunen = (re.search(r"^Name=(.+)$", bolum, re.M) or [None, f.stem])[1]
            for a in adlar + [f.stem]:
                a = a.strip().casefold()
                if a == aranan:
                    adaylar.append((0, str(f), gorunen))
                elif aranan in a:
                    adaylar.append((1, str(f), gorunen))
    return min(adaylar)[1:] if adaylar else None


def ekran_goruntusu_komutu(env: dict, dosya: Path) -> list[str] | None:
    masa = (env.get("XDG_CURRENT_DESKTOP") or "").upper()
    if "KDE" in masa and shutil.which("spectacle"):
        return ["spectacle", "-b", "-n", "-f", "-o", str(dosya)]
    if env.get("WAYLAND_DISPLAY") and shutil.which("grim"):
        return ["grim", str(dosya)]
    if "GNOME" in masa and shutil.which("gnome-screenshot"):
        return ["gnome-screenshot", "-f", str(dosya)]
    if env.get("DISPLAY") and env.get("XDG_SESSION_TYPE") == "x11" and shutil.which("import"):
        return ["import", "-window", "root", str(dosya)]
    return None


async def ekran_goruntusu_al() -> tuple[bytes, int, int]:
    """Ekranın PNG görüntüsü ve gerçek boyutu."""
    if WINDOWS:
        return await asyncio.to_thread(win_ekran_goruntusu)
    env = masaustu_ortami()
    klasor = EV / "ekran"
    klasor.mkdir(parents=True, exist_ok=True)
    dosya = klasor / f"{uuid.uuid4().hex}.png"
    args = ekran_goruntusu_komutu(env, dosya)
    if not args:
        raise RuntimeError(_t("Bu masaüstünde ekran görüntüsü alınamıyor: spectacle (KDE), grim ya da "
                              "ImageMagick gerekli."))
    try:
        kod, out, err = await calistir(args, sure=20, ortam={k: env[k] for k in env if k not in os.environ
                                                                or os.environ[k] != env[k]})
        if kod != 0 or not dosya.exists():
            raise RuntimeError(_t("Ekran görüntüsü alınamadı: {e}", e=kisa((err or out).strip(), 300)))
        png = dosya.read_bytes()
    finally:
        try:
            dosya.unlink()
        except OSError:
            pass
    if png[:8] != b"\x89PNG\r\n\x1a\n":
        raise RuntimeError(_t("Ekran görüntüsü okunamadı"))
    w, h = struct.unpack(">II", png[16:24])
    return png, w, h


def ekran_goruntusu_hazirla(png: bytes, w: int, h: int) -> tuple[str, str, int, int]:
    """Modele gidecek görüntü: Pillow varsa EKRAN_EN genişliğe küçültülmüş JPEG, yoksa PNG. (base64, tür, g, y)"""
    try:
        import io
        from PIL import Image
        im = Image.open(io.BytesIO(png)).convert("RGB")
        if w > EKRAN_EN:
            im = im.resize((EKRAN_EN, round(h * EKRAN_EN / w)), Image.LANCZOS)
        b = io.BytesIO()
        im.save(b, "JPEG", quality=80)
        return base64.b64encode(b.getvalue()).decode(), "image/jpeg", im.width, im.height
    except ImportError:
        return base64.b64encode(png).decode(), "image/png", w, h


# --- Windows: ekran görüntüsü GDI ile (Pillow ImageGrab), fare ve klavye SendInput ile. Metin Unicode olarak
# gönderilir (KEYEVENTF_UNICODE): klavye düzeninden bağımsız, Türkçe karakterler doğru yazılır. Süreç DPI'a
# duyarlı işaretlenir; yoksa ölçekli ekranlarda (ör. %150) görüntü ve koordinatlar küçük gelirdi.
_WIN_VK = {
    "ctrl": 0x11, "control": 0x11, "shift": 0x10, "alt": 0x12, "altgr": 0xA5, "super": 0x5B, "meta": 0x5B,
    "win": 0x5B, "cmd": 0x5B, "enter": 0x0D, "return": 0x0D, "tab": 0x09, "esc": 0x1B, "escape": 0x1B,
    "backspace": 0x08, "delete": 0x2E, "del": 0x2E, "insert": 0x2D, "home": 0x24, "end": 0x23, "pageup": 0x21,
    "pagedown": 0x22, "up": 0x26, "down": 0x28, "left": 0x25, "right": 0x27, "space": 0x20, "menu": 0x5D,
    "printscreen": 0x2C, "print": 0x2C, **{f"f{i}": 0x6F + i for i in range(1, 13)},
}
_WIN_GENIS = {0x2E, 0x2D, 0x24, 0x23, 0x21, 0x22, 0x26, 0x28, 0x25, 0x27, 0x5B, 0x5D, 0xA5}


def win_dpi_duyarli():
    try:
        import ctypes
        try:
            ctypes.windll.user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))  # PER_MONITOR_AWARE_V2
        except (AttributeError, OSError):
            ctypes.windll.shcore.SetProcessDpiAwareness(2)
    except Exception:  # noqa: BLE001
        pass


def win_ekran_goruntusu() -> tuple[bytes, int, int]:
    """Ana ekranın PNG'si ve piksel boyutu."""
    win_dpi_duyarli()
    from PIL import ImageGrab
    im = ImageGrab.grab()
    b = io.BytesIO()
    im.save(b, "PNG")
    return b.getvalue(), im.width, im.height


class WinGirdi:
    """SendInput ile fare ve klavye (yalnız Windows)."""

    def __init__(self):
        import ctypes
        from ctypes import wintypes
        self.ct = ctypes
        win_dpi_duyarli()
        ULONG_PTR = ctypes.c_size_t

        class MOUSE(ctypes.Structure):
            _fields_ = [("dx", wintypes.LONG), ("dy", wintypes.LONG), ("mouseData", wintypes.DWORD),
                        ("dwFlags", wintypes.DWORD), ("time", wintypes.DWORD), ("dwExtraInfo", ULONG_PTR)]

        class KEYB(ctypes.Structure):
            _fields_ = [("wVk", wintypes.WORD), ("wScan", wintypes.WORD), ("dwFlags", wintypes.DWORD),
                        ("time", wintypes.DWORD), ("dwExtraInfo", ULONG_PTR)]

        class HW(ctypes.Structure):
            _fields_ = [("uMsg", wintypes.DWORD), ("wParamL", wintypes.WORD), ("wParamH", wintypes.WORD)]

        class U(ctypes.Union):
            _fields_ = [("mi", MOUSE), ("ki", KEYB), ("hi", HW)]

        class INPUT(ctypes.Structure):
            _fields_ = [("type", wintypes.DWORD), ("u", U)]
        self.MOUSE, self.KEYB, self.INPUT = MOUSE, KEYB, INPUT
        self.u32 = ctypes.windll.user32
        self.u32.SendInput.argtypes = [wintypes.UINT, ctypes.POINTER(INPUT), ctypes.c_int]

    def boyut(self) -> tuple[int, int]:
        return self.u32.GetSystemMetrics(0), self.u32.GetSystemMetrics(1)

    def _gonder(self, *girdiler):
        dizi = (self.INPUT * len(girdiler))(*girdiler)
        if self.u32.SendInput(len(girdiler), dizi, self.ct.sizeof(self.INPUT)) != len(girdiler):
            raise RuntimeError(_t("Windows girdiyi kabul etmedi (yönetici olarak çalışan bir pencere olabilir)."))

    def _fare(self, bayrak, dx=0, dy=0, veri=0):
        g = self.INPUT(type=0)
        g.u.mi = self.MOUSE(dx, dy, veri & 0xFFFFFFFF, bayrak, 0, 0)
        return g

    def _tus(self, vk=0, tarama=0, bayrak=0):
        g = self.INPUT(type=1)
        g.u.ki = self.KEYB(vk, tarama, bayrak, 0, 0)
        return g

    def tasi(self, x, y):
        self.u32.SetCursorPos(int(round(x)), int(round(y)))

    def dugme(self, ad: str, basili: bool):
        bas, birak = {"sag": (0x0008, 0x0010), "orta": (0x0020, 0x0040)}.get(ad, (0x0002, 0x0004))
        self._gonder(self._fare(bas if basili else birak))

    def kaydir(self, miktar: int):
        # pozitif miktar aşağı (portaldaki gibi); tekerlek yukarı pozitiftir
        self._gonder(self._fare(0x0800, veri=-120 * int(miktar)))

    def vk(self, vk: int, basili: bool):
        self._gonder(self._tus(vk=vk, bayrak=(0 if basili else 0x0002) | (0x0001 if vk in _WIN_GENIS else 0)))

    def yaz(self, metin: str):
        girdiler = []
        for c in metin.replace("\r\n", "\n"):
            if c == "\n":
                girdiler += [self._tus(vk=0x0D), self._tus(vk=0x0D, bayrak=0x0002)]
                continue
            for birim in struct.unpack(f"<{len(c.encode('utf-16-le')) // 2}H", c.encode("utf-16-le")):
                girdiler += [self._tus(tarama=birim, bayrak=0x0004), self._tus(tarama=birim, bayrak=0x0004 | 0x0002)]
        for i in range(0, len(girdiler), 200):
            self._gonder(*girdiler[i:i + 200])
            time.sleep(0.01)

    def tus_vk(self, tuslar: str) -> list[int]:
        out = []
        for p in [x.strip() for x in tuslar.replace(" ", "").split("+") if x.strip()]:
            k = _WIN_VK.get(p.lower())
            if k is None:
                if len(p) != 1:
                    raise ValueError(_t("bilinmeyen tuş: {t}", t=p))
                r = self.u32.VkKeyScanW(ord(p))
                if r == -1 or r & 0xFF == 0xFF:
                    raise ValueError(_t("bilinmeyen tuş: {t}", t=p))
                k = r & 0xFF
            out.append(k)
        if not out:
            raise ValueError(_t("tuş verilmedi"))
        return out


def ekran_yardimcisi_windows():
    """--ekran-yardimci (Windows): portalın yerine doğrudan SendInput. İzin penceresi yok; Atölye'nin onay kartı
    ve Ayarlar'daki anahtar yeter."""
    g = WinGirdi()
    og: list = []  # WinOgeler (ilk istekte; COM bu iş parçacığında)

    def ogeler():
        if not og:
            og.append(WinOgeler())
        return og[0]

    def oge_tikla(m: dict):
        """Öğeyi kendi eylemiyle tıklar; olmazsa (ya da sağ/çift tık) merkezine fareyle."""
        no = int(m["no"])
        if not m.get("cift") and (m.get("dugme") or "sol") == "sol" and ogeler().eylem(no, "tikla"):
            return
        m.update(zip(("x", "y"), ogeler().merkez(no)))
        m["op"] = "tikla"
        uygula(m)

    def uygula(m: dict):
        op = m.get("op")
        if op == "baslat":
            return
        if op == "ogeler":
            return {"liste": ogeler().listele()}
        if op == "oge_tikla":
            oge_tikla(m)
            return
        if op == "yaz" and m.get("no") is not None:  # önce öğeye odaklan (olmazsa tıkla)
            if not ogeler().eylem(int(m["no"]), "odak"):
                oge_tikla({"no": m["no"]})
            time.sleep(0.05)
        if op in ("tasi", "tikla", "kaydir"):
            g.tasi(m["x"], m["y"])
            time.sleep(0.02)
        if op == "tikla":
            ad = m.get("dugme") or "sol"
            for _ in range(2 if m.get("cift") else 1):
                g.dugme(ad, True)
                time.sleep(0.03)
                g.dugme(ad, False)
                time.sleep(0.08)
        elif op == "kaydir":
            g.kaydir(int(m.get("miktar") or 3))
        elif op == "surukle":
            g.tasi(m["x"], m["y"])
            g.dugme("sol", True)
            try:
                for i in range(1, 11):
                    g.tasi(m["x"] + (m["x2"] - m["x"]) * i / 10, m["y"] + (m["y2"] - m["y"]) * i / 10)
                    time.sleep(0.03)
            finally:
                g.dugme("sol", False)
        elif op == "yaz":
            g.yaz(str(m.get("metin") or ""))
        elif op == "tus":
            ks = g.tus_vk(str(m.get("tuslar") or ""))
            try:
                for k in ks:
                    g.vk(k, True)
                    time.sleep(0.02)
            finally:
                for k in reversed(ks):
                    g.vk(k, False)

    for satir in sys.stdin:
        try:
            m = json.loads(satir)
        except ValueError:
            continue
        try:
            ek = uygula(m) or {}
            w, h = g.boyut()
            y = {"tamam": True, "genislik": w, "yukseklik": h, **ek}
        except Exception as e:  # noqa: BLE001
            y = {"hata": str(e) or type(e).__name__}
        sys.stdout.write(json.dumps(y, ensure_ascii=False) + "\n")
        sys.stdout.flush()


def ekran_hud_windows():
    """--ekran-hud (Windows): ekranın üstünde ortada, odağı almayan, hep üstte küçük bir pencere: "Atölye ekranı
    kullanıyor" ve Durdur düğmesi. Basılınca stdout'a "durdur" yazıp kapanır."""
    import ctypes
    from ctypes import wintypes
    win_dpi_duyarli()
    u32, k32, gdi = ctypes.windll.user32, ctypes.windll.kernel32, ctypes.windll.gdi32
    LRESULT = ctypes.c_ssize_t
    WNDPROC = ctypes.WINFUNCTYPE(LRESULT, wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM)
    u32.DefWindowProcW.argtypes = [wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]
    u32.DefWindowProcW.restype = LRESULT
    u32.CreateWindowExW.restype = wintypes.HWND
    u32.CreateWindowExW.argtypes = [wintypes.DWORD, wintypes.LPCWSTR, wintypes.LPCWSTR, wintypes.DWORD,
                                    ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, wintypes.HWND,
                                    wintypes.HMENU, wintypes.HINSTANCE, wintypes.LPVOID]
    k32.GetModuleHandleW.restype = wintypes.HMODULE

    class WNDCLASS(ctypes.Structure):
        _fields_ = [("style", wintypes.UINT), ("lpfnWndProc", WNDPROC), ("cbClsExtra", ctypes.c_int),
                    ("cbWndExtra", ctypes.c_int), ("hInstance", wintypes.HINSTANCE), ("hIcon", wintypes.HICON),
                    ("hCursor", wintypes.HANDLE), ("hbrBackground", wintypes.HBRUSH),
                    ("lpszMenuName", wintypes.LPCWSTR), ("lpszClassName", wintypes.LPCWSTR)]
    DUGME = 1001

    def wndproc(hwnd, msg, wp, lp):
        if msg == 0x0111 and (wp & 0xFFFF) == DUGME:  # WM_COMMAND
            sys.stdout.write("durdur\n")
            sys.stdout.flush()
            u32.DestroyWindow(hwnd)
            return 0
        if msg == 0x0002:  # WM_DESTROY
            u32.PostQuitMessage(0)
            return 0
        return u32.DefWindowProcW(hwnd, msg, wp, lp)
    islev = WNDPROC(wndproc)
    hi = k32.GetModuleHandleW(None)
    sinif = WNDCLASS(lpfnWndProc=islev, hInstance=hi, lpszClassName="AtolyeHud",
                     hbrBackground=gdi.CreateSolidBrush(0x00302820), hCursor=u32.LoadCursorW(None, 32512))
    u32.RegisterClassW(ctypes.byref(sinif))
    olcek = max(1.0, u32.GetDpiForSystem() / 96) if hasattr(u32, "GetDpiForSystem") else 1.0
    gen, yuk = int(360 * olcek), int(40 * olcek)
    x = (u32.GetSystemMetrics(0) - gen) // 2
    # WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE ; WS_POPUP | WS_VISIBLE
    hwnd = u32.CreateWindowExW(0x8 | 0x80 | 0x08000000, "AtolyeHud", "Atölye", 0x80000000 | 0x10000000,
                               x, 0, gen, yuk, None, None, hi, None)
    yazi = u32.CreateWindowExW(0, "STATIC", "● " + _t("Atölye ekranı kullanıyor"), 0x50000000 | 0x0200,
                               int(10 * olcek), 0, gen - int(110 * olcek), yuk, hwnd, None, hi, None)
    u32.CreateWindowExW(0, "BUTTON", _t("Durdur"), 0x50000000, gen - int(95 * olcek), int(6 * olcek),
                        int(85 * olcek), yuk - int(12 * olcek), hwnd, wintypes.HMENU(DUGME), hi, None)
    font = gdi.CreateFontW(-int(15 * olcek), 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 5, 0, "Segoe UI")
    for h in (yazi,):
        u32.SendMessageW(h, 0x0030, font, 1)  # WM_SETFONT
    u32.ShowWindow(hwnd, 4)  # SW_SHOWNOACTIVATE
    msg = wintypes.MSG()
    while u32.GetMessageW(ctypes.byref(msg), None, 0, 0) > 0:
        u32.TranslateMessage(ctypes.byref(msg))
        u32.DispatchMessageW(ctypes.byref(msg))


def windows_uygulamasi(ad: str) -> tuple[str, str] | None:
    """Başlat menüsündeki kısayollardan adı (ya da bir parçası) tutan uygulama: (kısayol yolu, görünen ad).
    "ayarlar"/"settings" gibi sistem sayfaları için ms-settings: adresi."""
    aranan = ad.strip().casefold()
    if not aranan:
        return None
    if aranan in ("ayarlar", "settings", "windows ayarları", "windows settings"):
        return "ms-settings:", "Settings"
    dizinler = [Path(os.environ.get("APPDATA") or Path.home() / "AppData/Roaming") /
                "Microsoft/Windows/Start Menu/Programs",
                Path(os.environ.get("ProgramData") or r"C:\ProgramData") / "Microsoft/Windows/Start Menu/Programs"]
    adaylar = []
    for d in dizinler:
        for f in (d.rglob("*.lnk") if d.is_dir() else []):
            a = f.stem.casefold()
            if "uninstall" in a or "kaldır" in a:
                continue
            if a == aranan:
                adaylar.append((0, len(a), str(f), f.stem))
            elif aranan in a:
                adaylar.append((1, len(a), str(f), f.stem))
    if adaylar:
        return min(adaylar)[2:]
    if y := _win_bul(ad.strip()):  # notepad, calc, mspaint…
        return y, Path(y).stem
    return None


# --- Ekran öğeleri: ekranın resmi yerine düğme, alan, menü gibi öğeleri metin olarak okumak (Windows'ta UI
# Automation, Linux'ta AT-SPI). Model "[12] Düğme "Kaydet"" görür ve 12'yi tıklar: koordinat tahmini yok, resim
# gitmediği için hızlı. Numara son listeye göredir; yardımcı süreç öğeleri o listeyle saklar.
OGE_SINIRI = 250
_UIA_TUR = {
    50000: "Düğme", 50001: "Takvim", 50002: "Onay kutusu", 50003: "Açılır liste", 50004: "Yazı alanı",
    50005: "Bağlantı", 50006: "Resim", 50007: "Liste öğesi", 50008: "Liste", 50009: "Menü", 50010: "Menü çubuğu",
    50011: "Menü öğesi", 50012: "İlerleme", 50013: "Seçenek düğmesi", 50014: "Kaydırma çubuğu", 50015: "Kaydırıcı",
    50016: "Sayı kutusu", 50017: "Durum çubuğu", 50018: "Sekmeler", 50019: "Sekme", 50020: "Metin",
    50021: "Araç çubuğu", 50022: "İpucu", 50023: "Ağaç", 50024: "Ağaç öğesi", 50025: "Özel", 50026: "Grup",
    50027: "Tutamak", 50028: "Tablo", 50029: "Tablo öğesi", 50030: "Belge", 50031: "Bölünmüş düğme",
    50032: "Pencere", 50033: "Bölme", 50034: "Başlık", 50035: "Başlık öğesi", 50036: "Tablo", 50037: "Başlık çubuğu",
    50038: "Ayırıcı", 50039: "Yakınlaştırma", 50040: "Uygulama çubuğu",
}
_UIA_ATLA = {50014, 50027, 50038, 50022}  # kaydırma çubuğu, tutamak, ayırıcı, ipucu
_UIA_KAP = {50026, 50033, 50025, 50032, 50021, 50010}  # adsızsa gösterilmeyen kaplar


class WinOgeler:
    """UI Automation (comtypes) ile önde duran pencerenin öğeleri ve onlara eylem."""

    def __init__(self):
        import comtypes
        import comtypes.client
        comtypes.CoInitialize()
        self.UIA = comtypes.client.GetModule("UIAutomationCore.dll")
        self.uia = comtypes.client.CreateObject(self.UIA.CUIAutomation, interface=self.UIA.IUIAutomation)
        self.son: dict[int, object] = {}
        self.istek = self.uia.CreateCacheRequest()
        # ad, tür, dikdörtgen, odak, odaklanır, etkin, ekran dışı, değer; Invoke/Toggle/Value/ExpandCollapse/
        # SelectionItem/Scroll örüntüleri var mı; işaret durumu
        for pid in (30005, 30003, 30001, 30008, 30009, 30010, 30022, 30045, 30031, 30041, 30043, 30028, 30036,
                    30034, 30086):
            self.istek.AddProperty(pid)

    def _deger(self, e, pid):
        try:
            return e.GetCachedPropertyValue(pid)
        except Exception:  # noqa: BLE001
            return None

    def listele(self) -> dict:
        import ctypes
        hwnd = ctypes.windll.user32.GetForegroundWindow()
        kok = self.uia.ElementFromHandleBuildCache(hwnd, self.istek) if hwnd else self.uia.GetRootElement()
        pencere = (self._deger(kok, 30005) or "").strip()
        dizi = kok.FindAllBuildCache(4, self.uia.ControlViewCondition, self.istek)  # TreeScope_Descendants
        self.son, ogeler = {}, []
        for i in range(dizi.Length):
            if len(ogeler) >= OGE_SINIRI:
                break
            e = dizi.GetElement(i)
            tur = self._deger(e, 30003) or 0
            if tur in _UIA_ATLA or self._deger(e, 30022):
                continue
            r = self._deger(e, 30001)
            try:
                x, y, w, h = int(r[0]), int(r[1]), int(r[2]), int(r[3])
            except (TypeError, IndexError, ValueError):
                x = y = w = h = 0
            if w <= 0 or h <= 0:
                continue
            ad = " ".join(str(self._deger(e, 30005) or "").split())[:80]
            tiklanir = bool(self._deger(e, 30031) or self._deger(e, 30036) or self._deger(e, 30028))
            isaretli = self._deger(e, 30041)
            yazilir = bool(self._deger(e, 30043)) and tur in (50004, 50003, 50030)
            if not ad and tur in _UIA_KAP:
                continue
            if not ad and not (tiklanir or isaretli or yazilir):
                continue
            ozellik = []
            if tiklanir:
                ozellik.append("tıklanır")
            if yazilir:
                ozellik.append("yazı alanı")
                deger = " ".join(str(self._deger(e, 30045) or "").split())[:60]
                if deger and deger != ad:
                    ozellik.append(f'değer: "{deger}"')
            if isaretli:
                ozellik.append("işaretli" if self._deger(e, 30086) == 1 else "işaretsiz")
            if self._deger(e, 30034):
                ozellik.append("kaydırılır")
            if self._deger(e, 30008):
                ozellik.append("odakta")
            if self._deger(e, 30010) is False:
                ozellik.append("kapalı")
            no = len(ogeler) + 1
            self.son[no] = e
            ogeler.append({"no": no, "tur": _UIA_TUR.get(tur, "Öğe"), "ad": ad, "x": x, "y": y, "g": w, "y2": h,
                           "ozellik": ozellik})
        return {"pencere": pencere, "pencereler": self.pencereler(hwnd), "ogeler": ogeler, "koordinat": True}

    def pencereler(self, onde) -> list[str]:
        """Açık üst düzey pencerelerin başlıkları (öndeki hariç)."""
        try:
            kok = self.uia.GetRootElement()
            dizi = kok.FindAllBuildCache(2, self.uia.ControlViewCondition, self.istek)  # TreeScope_Children
            out = []
            for i in range(min(dizi.Length, 40)):
                e = dizi.GetElement(i)
                ad = " ".join(str(self._deger(e, 30005) or "").split())[:60]
                if ad and ad not in out and ad not in ("Program Manager",):
                    out.append(ad)
            return out
        except Exception:  # noqa: BLE001
            return []

    def oge(self, no: int):
        e = self.son.get(int(no))
        if e is None:
            raise ValueError(_t("{no} numaralı öğe yok; ekran_ogeleri ile listeyi yenile.", no=no))
        return e

    def merkez(self, no: int) -> tuple[float, float]:
        r = self._deger(self.oge(no), 30001)
        return r[0] + r[2] / 2, r[1] + r[3] / 2

    def eylem(self, no: int, islem: str) -> bool:
        """Öğeye kendi eylemiyle: tıkla → Invoke / Toggle / Select / Expand; odak → SetFocus. Yapılamadıysa False
        (çağıran merkezine tıklar)."""
        e = self.oge(no)
        U = self.UIA
        try:
            if islem == "odak":
                e.SetFocus()
                return True
            for pid, arayuz, cagri in ((10000, U.IUIAutomationInvokePattern, "Invoke"),
                                       (10015, U.IUIAutomationTogglePattern, "Toggle"),
                                       (10010, U.IUIAutomationSelectionItemPattern, "Select"),
                                       (10005, U.IUIAutomationExpandCollapsePattern, "Expand")):
                try:
                    p = e.GetCurrentPattern(pid)
                except Exception:  # noqa: BLE001
                    p = None
                if p:
                    getattr(p.QueryInterface(arayuz), cagri)()
                    return True
        except Exception as h:  # noqa: BLE001 — öğe artık yok
            if "ELEMENTNOTAVAILABLE" in str(h).upper() or "-2147220991" in str(h):
                raise ValueError(_t("Öğe artık ekranda değil; ekran_ogeleri ile listeyi yenile."))
        return False


_ATSPI_TUR = {
    "push button": "Düğme", "button": "Düğme", "toggle button": "Düğme", "check box": "Onay kutusu",
    "radio button": "Seçenek düğmesi", "combo box": "Açılır liste", "text": "Yazı alanı", "entry": "Yazı alanı",
    "password text": "Parola alanı", "link": "Bağlantı", "list item": "Liste öğesi", "menu item": "Menü öğesi",
    "menu": "Menü", "page tab": "Sekme", "label": "Metin", "heading": "Başlık", "tree item": "Ağaç öğesi",
    "table cell": "Tablo öğesi", "slider": "Kaydırıcı", "spin button": "Sayı kutusu", "image": "Resim",
    "document web": "Belge", "paragraph": "Metin", "static": "Metin", "check menu item": "Menü öğesi",
    "radio menu item": "Menü öğesi", "icon": "Simge", "tool bar": "Araç çubuğu", "status bar": "Durum çubuğu",
}
_ATSPI_EYLEM = ("press", "click", "activate", "toggle", "jump", "open", "select", "expand or contract")


class AtspiOgeler:
    """AT-SPI ile etkin pencerenin öğeleri. Wayland'de uygulamalar pencere içi konum verir (ekrandaki yerleri
    bilinmez): öğeye tıklama koordinatla değil öğenin kendi eylemiyle (Press, Toggle…) yapılır."""

    def __init__(self):
        import gi
        gi.require_version("Atspi", "2.0")
        from gi.repository import Atspi
        self.A = Atspi
        self.son: dict[int, object] = {}
        self.eski_durum = None
        self._ac()

    def _ac(self):
        """Erişilebilirlik kapalıysa açar (Qt/GTK uygulamaları öğelerini ancak o zaman yayınlar); kapanırken
        eski hâline döner."""
        try:
            import dbus
            b = dbus.SessionBus()
            durum = dbus.Interface(b.get_object("org.a11y.Bus", "/org/a11y/bus"), "org.freedesktop.DBus.Properties")
            if not bool(durum.Get("org.a11y.Status", "IsEnabled")):
                durum.Set("org.a11y.Status", "IsEnabled", dbus.Boolean(True))
                self.eski_durum = False
                time.sleep(1.5)  # uygulamalar kaydolsun
        except Exception:  # noqa: BLE001
            pass

    def kapat(self):
        if self.eski_durum is False:
            try:
                import dbus
                b = dbus.SessionBus()
                dbus.Interface(b.get_object("org.a11y.Bus", "/org/a11y/bus"),
                               "org.freedesktop.DBus.Properties").Set("org.a11y.Status", "IsEnabled",
                                                                      dbus.Boolean(False))
            except Exception:  # noqa: BLE001
                pass

    # Hep "etkin" görünen ama kullanıcının penceresi olmayanlar (ekran klavyesi, panel)
    _ETKIN_DEGIL = {"plasma-keyboard", "maliit-keyboard", "kaccess", "plasmashell", "kwin", "gnome-shell"}

    def _etkin_pencere(self):
        """Odaktaki pencere (ACTIVE). Öndeki uygulama öğelerini vermiyorsa (ör. Electron, tarayıcı) None."""
        A = self.A
        masa = A.get_desktop(0)
        for i in range(masa.get_child_count()):
            uyg = masa.get_child_at_index(i)
            if uyg is None:
                continue
            try:
                if (uyg.get_name() or "") in self._ETKIN_DEGIL:
                    continue
                for j in range(uyg.get_child_count()):
                    p = uyg.get_child_at_index(j)
                    if p is None:
                        continue
                    if p.get_state_set().contains(A.StateType.ACTIVE) and p.get_child_count() > 0:
                        return p, uyg.get_name()
            except Exception:  # noqa: BLE001
                continue
        return None, None

    def pencereler(self) -> list[str]:
        out = []
        masa = self.A.get_desktop(0)
        for i in range(masa.get_child_count()):
            uyg = masa.get_child_at_index(i)
            try:
                for j in range(uyg.get_child_count() if uyg else 0):
                    p = uyg.get_child_at_index(j)
                    ad = (p.get_name() or "").strip() if p else ""
                    if ad and p.get_role_name() in ("frame", "window", "dialog") and ad not in out \
                            and (uyg.get_name() or "") not in self._ETKIN_DEGIL:
                        out.append(ad[:60])
            except Exception:  # noqa: BLE001
                continue
        return out[:40]

    def listele(self) -> dict:
        A = self.A
        pencere, _ = self._etkin_pencere()
        self.son, ogeler = {}, []
        if pencere is None:
            return {"pencere": "", "pencereler": self.pencereler(), "ogeler": [], "koordinat": False}
        wayland = bool(os.environ.get("WAYLAND_DISPLAY"))
        bitis = time.monotonic() + 4

        def gez(n, derinlik):
            if len(ogeler) >= OGE_SINIRI or derinlik > 40 or time.monotonic() > bitis:
                return
            try:
                sayi = n.get_child_count()
            except Exception:  # noqa: BLE001
                return
            for k in range(sayi):
                c = n.get_child_at_index(k)
                if c is None:
                    continue
                try:
                    st = c.get_state_set()
                    if not (st.contains(A.StateType.SHOWING) and st.contains(A.StateType.VISIBLE)):
                        continue
                    rol = c.get_role_name()
                    ad = " ".join((c.get_name() or "").split())[:80]
                    eylemler = []
                    if c.get_action_iface():
                        eylemler = [(c.get_action_name(i) or "").lower() for i in range(c.get_n_actions())]
                    tiklanir = any(e in _ATSPI_EYLEM for e in eylemler)
                    yazilir = st.contains(A.StateType.EDITABLE)
                    if ad or tiklanir or yazilir:
                        ozellik = []
                        if tiklanir:
                            ozellik.append("tıklanır")
                        if yazilir:
                            ozellik.append("yazı alanı")
                        if st.contains(A.StateType.CHECKABLE):
                            ozellik.append("işaretli" if st.contains(A.StateType.CHECKED) else "işaretsiz")
                        if st.contains(A.StateType.FOCUSED):
                            ozellik.append("odakta")
                        if not st.contains(A.StateType.ENABLED):
                            ozellik.append("kapalı")
                        x = y = w = h = 0
                        if not wayland:
                            e = c.get_extents(A.CoordType.SCREEN)
                            x, y, w, h = e.x, e.y, e.width, e.height
                        no = len(ogeler) + 1
                        self.son[no] = c
                        ogeler.append({"no": no, "tur": _ATSPI_TUR.get(rol, rol.capitalize()), "ad": ad,
                                       "x": x, "y": y, "g": w, "y2": h, "ozellik": ozellik})
                except Exception:  # noqa: BLE001
                    continue
                gez(c, derinlik + 1)
        gez(pencere, 0)
        return {"pencere": (pencere.get_name() or "").strip(), "pencereler": self.pencereler(), "ogeler": ogeler,
                "koordinat": not wayland}

    def oge(self, no: int):
        e = self.son.get(int(no))
        if e is None:
            raise ValueError(_t("{no} numaralı öğe yok; ekran_ogeleri ile listeyi yenile.", no=no))
        return e

    def merkez(self, no: int) -> tuple[float, float] | None:
        if os.environ.get("WAYLAND_DISPLAY"):
            return None
        e = self.oge(no).get_extents(self.A.CoordType.SCREEN)
        return e.x + e.width / 2, e.y + e.height / 2

    def eylem(self, no: int, islem: str) -> bool:
        e = self.oge(no)
        try:
            if islem == "odak":
                c = e.get_component_iface()
                if c and c.grab_focus():
                    return True
                adlar = [(e.get_action_name(i) or "").lower() for i in range(e.get_n_actions())] \
                    if e.get_action_iface() else []
                if "set focus" in adlar:
                    return bool(e.do_action(adlar.index("set focus")))
                return False
            adlar = [(e.get_action_name(i) or "").lower() for i in range(e.get_n_actions())] \
                if e.get_action_iface() else []
            for ad in _ATSPI_EYLEM:
                if ad in adlar:
                    return bool(e.do_action(adlar.index(ad)))
        except Exception:  # noqa: BLE001
            raise ValueError(_t("Öğe artık ekranda değil; ekran_ogeleri ile listeyi yenile."))
        return False


def ogeleri_yaz(d: dict, olcek: tuple | None) -> str:
    """Öğe listesi modelin okuyacağı metin olarak. Koordinatlar ekran görüntüsünün ölçeğine çevrilir."""
    satirlar = []
    if d.get("pencere"):
        satirlar.append(_t("Öndeki pencere: {p}", p=d["pencere"]))
    for o in d.get("ogeler") or []:
        s = f'[{o["no"]}] {_t(o["tur"])}' + (f' "{o["ad"]}"' if o["ad"] else "")
        if d.get("koordinat") and olcek and o.get("g"):
            gw, gy, aw, ay = olcek
            s += f' ({round((o["x"] + o["g"] / 2) * gw / aw)},{round((o["y"] + o["y2"] / 2) * gy / ay)})'
        if o.get("ozellik"):
            s += " · " + ", ".join(_t(x) if not x.startswith(("değer:",)) else x for x in o["ozellik"])
        satirlar.append(s)
    if not d.get("ogeler"):
        satirlar.append(_t("Bu pencere öğelerini vermiyor (ör. tarayıcı ya da oyun); ekran_goruntusu kullan."))
    diger = [p for p in d.get("pencereler") or [] if p != d.get("pencere")]
    if diger:
        satirlar.append(_t("Diğer açık pencereler: {p}", p=" · ".join(diger[:15])))
    return "\n".join(satirlar)


class EkranYardimcisi:
    """Portal oturumunu tutan yardımcı süreç (tek, bütün oturumlar için). JSON satırlarıyla konuşulur."""

    def __init__(self):
        self.p: asyncio.subprocess.Process | None = None
        self.kilit = asyncio.Lock()
        self.son = 0.0
        self._bekci: asyncio.Task | None = None
        self.hud: asyncio.subprocess.Process | None = None
        self.durdur_cb = None  # Kopru.ekran_durdur: şeritteki "Durdur"a basılınca

    async def _hud_ac(self):
        """Ekran kullanılırken üstte "Atölye ekranı kullanıyor · Durdur" şeridi (ayrı süreç). XWayland ile
        açılır: Wayland'de pencere konumlandırılamaz ve hep üstte tutulamaz."""
        if self.hud and self.hud.returncode is None:
            return
        try:
            self.hud = await asyncio.create_subprocess_exec(
                *kendi_komutu(), "--ekran-hud", dil_argumani(),
                stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL, env={**masaustu_ortami(), "GDK_BACKEND": "x11"},
                start_new_session=True)
        except OSError:
            self.hud = None
            return
        asyncio.create_task(self._hud_dinle(self.hud))

    async def _hud_dinle(self, hud):
        satir = await hud.stdout.readline()
        if satir.strip() == b"durdur" and self.durdur_cb:
            await self.durdur_cb()

    async def iste(self, m: dict) -> dict:
        async with self.kilit:
            if not self.p or self.p.returncode is not None:
                self.p = await asyncio.create_subprocess_exec(
                    *kendi_komutu(), "--ekran-yardimci", str(EV.resolve()),
                    dil_argumani(),
                    stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.DEVNULL, env=masaustu_ortami(), start_new_session=True)
            await self._hud_ac()
            try:
                self.p.stdin.write((json.dumps(m, ensure_ascii=False) + "\n").encode())
                await self.p.stdin.drain()
                # İlk açılışta masaüstü izin penceresi kullanıcıyı bekler.
                satir = await asyncio.wait_for(self.p.stdout.readline(), 200)
            except (asyncio.TimeoutError, OSError, ConnectionError):
                await self.kapat()
                raise RuntimeError(_t("Ekran denetimi yanıt vermedi (masaüstü izin penceresi onaylanmadı mı?)"))
            if not satir:
                await self.kapat()
                raise RuntimeError(_t("Ekran denetimi yardımcısı kapandı"))
            self.son = time.monotonic()
            if not self._bekci or self._bekci.done():
                self._bekci = asyncio.create_task(self._bosta_kapat())
            y = json.loads(satir)
            if y.get("hata"):
                raise RuntimeError(y["hata"])
            return y

    async def _bosta_kapat(self):
        while self.p and self.p.returncode is None:
            await asyncio.sleep(15)
            if time.monotonic() - self.son > EKRAN_BOSTA and not self.kilit.locked():
                await self.kapat()

    async def kapat(self):
        p, self.p = self.p, None
        h, self.hud = self.hud, None
        if h:
            await grubu_kapat(h, 2)
        if p:
            await grubu_kapat(p, 3)


EKRAN = EkranYardimcisi()


def ekran_hud():
    """--ekran-hud: ekran kullanılırken ekranın üstünde ortada küçük bir şerit ve Durdur düğmesi. Odağı almaz
    (yazılan metin hedef uygulamaya gider). Durdur'a basılınca stdout'a "durdur" yazıp kapanır."""
    import gi
    gi.require_version("Gtk", "3.0")
    gi.require_version("Gdk", "3.0")
    from gi.repository import Gdk, Gtk

    p = Gtk.Window(title="Atölye")
    p.set_decorated(False)
    p.set_keep_above(True)
    p.set_accept_focus(False)
    p.set_focus_on_map(False)
    p.set_skip_taskbar_hint(True)
    p.set_skip_pager_hint(True)
    p.set_type_hint(Gdk.WindowTypeHint.UTILITY)
    p.stick()
    kutu = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
    kutu.set_border_width(6)
    etiket = Gtk.Label(label="● " + _t("Atölye ekranı kullanıyor"))
    dugme = Gtk.Button(label=_t("Durdur"))

    def durdur(*_):
        sys.stdout.write("durdur\n")
        sys.stdout.flush()
        Gtk.main_quit()

    dugme.connect("clicked", durdur)
    kutu.pack_start(etiket, False, False, 4)
    kutu.pack_start(dugme, False, False, 0)
    p.add(kutu)
    p.connect("destroy", Gtk.main_quit)
    p.show_all()
    ekran = Gdk.Screen.get_default()
    w = p.get_size()[0]
    p.move(max(0, (ekran.get_width() - w) // 2), 0)
    Gtk.main()

# Klavye: X keysym'leri. Türkçe harflerin eski (Latin-3/9) keysym'leri yerleşimde bulunur; diğer Unicode
# karakterler 0x01000000 + kod noktası ile gönderilir.
_KEYSYM_OZEL = {"ğ": 0x2BB, "Ğ": 0x2AB, "ş": 0x1BA, "Ş": 0x1AA, "ı": 0x2B9, "İ": 0x2A9, "\n": 0xFF0D,
                "\t": 0xFF09, "€": 0x20AC}
_TUSLAR = {
    "ctrl": 0xFFE3, "control": 0xFFE3, "shift": 0xFFE1, "alt": 0xFFE9, "altgr": 0xFE03, "super": 0xFFEB,
    "meta": 0xFFEB, "win": 0xFFEB, "cmd": 0xFFEB, "enter": 0xFF0D, "return": 0xFF0D, "tab": 0xFF09,
    "esc": 0xFF1B, "escape": 0xFF1B, "backspace": 0xFF08, "delete": 0xFFFF, "del": 0xFFFF, "insert": 0xFF63,
    "home": 0xFF50, "end": 0xFF57, "pageup": 0xFF55, "pagedown": 0xFF56, "up": 0xFF52, "down": 0xFF54,
    "left": 0xFF51, "right": 0xFF53, "space": 0x20, "menu": 0xFF67, "printscreen": 0xFF61, "print": 0xFF61,
    **{f"f{i}": 0xFFBD + i for i in range(1, 13)},
}


def karakter_keysym(c: str) -> int:
    if c in _KEYSYM_OZEL:
        return _KEYSYM_OZEL[c]
    n = ord(c)
    if 0x20 <= n <= 0x7E or 0xA0 <= n <= 0xFF:
        return n
    return 0x01000000 + n


def tus_keysymleri(tuslar: str) -> list[int]:
    """"ctrl+shift+t", "enter", "alt+F4" → keysym listesi (sırayla basılır, tersine bırakılır)."""
    out = []
    for p in [x.strip() for x in tuslar.replace(" ", "").split("+") if x.strip()]:
        k = _TUSLAR.get(p.lower())
        if k is None:
            if len(p) != 1:
                raise ValueError(_t("bilinmeyen tuş: {t}", t=p))
            k = karakter_keysym(p.lower() if len(out) else p)
        out.append(k)
    if not out:
        raise ValueError(_t("tuş verilmedi"))
    return out


def pano_araclari():
    """Panoya koyma, türlerini listeleme, bir türü okuma ve bir türle geri koyma komutları (Wayland: wl-clipboard,
    X11: xclip); araç yoksa None."""
    if os.environ.get("WAYLAND_DISPLAY") and shutil.which("wl-copy") and shutil.which("wl-paste"):
        return (["wl-copy"], ["wl-paste", "--list-types"], lambda t: ["wl-paste", "--no-newline", "-t", t],
                lambda t: ["wl-copy", "-t", t])
    if shutil.which("xclip"):
        x = ["xclip", "-selection", "clipboard"]
        return (x, [*x, "-t", "TARGETS", "-o"], lambda t: [*x, "-t", t, "-o"], lambda t: [*x, "-t", t])
    return None


def pano_sakla(araclar) -> tuple[str, bytes] | None:
    """Panonun şimdiki içeriği türüyle (tür, bayt). Pano aracı tek tür koyabildiği için en anlamlısı seçilir:
    kopyalanmış dosyalar, resim, düz metin, sonra herhangi biri. 64 MB'tan büyükse saklanmaz."""
    _, listele, al, _ = araclar
    try:
        turler = subprocess.run(listele, capture_output=True, text=True, timeout=3).stdout.split()
        sira = [t for t in turler if t in ("text/uri-list", "x-special/gnome-copied-files")] + \
            [t for t in turler if t.startswith("image/")] + \
            [t for t in turler if t.startswith("text/plain")] + \
            [t for t in turler if t in ("UTF8_STRING", "STRING", "TEXT")] + \
            [t for t in turler if "/" in t]
        if not sira:
            return None
        icerik = subprocess.run(al(sira[0]), capture_output=True, timeout=5).stdout
        return (sira[0], icerik) if icerik and len(icerik) <= 64 * 1024 * 1024 else None
    except (OSError, subprocess.SubprocessError):
        return None


def pano_geri(araclar, eski: tuple[str, bytes] | None):
    if eski is None:
        return
    try:
        subprocess.run(araclar[3](eski[0]), input=eski[1], timeout=5, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        pass


class EkranAkisi:
    """Linux'ta ekran görüntüsü, masaüstünden bağımsız: portalın ekran akışı (PipeWire) açık tutulur, en son kare
    bellekte durur; istenince küçültülüp JPEG yapılır (~50 ms; spectacle gibi bir program başlatmak ~700 ms).
    Portalı olan her masaüstünde (KDE, GNOME…) çalışır. Ekran yalnız değişince kare gelir: yeni kare yoksa ekran
    son kareden beri değişmemiştir. GStreamer'ın pipewire eklentisi ya da Pillow yoksa RuntimeError: köprü eski
    yola döner (spectacle/grim). Saniyede en çok 10 kare alınır (video oynarken boşuna kopyalanmasın)."""

    BICIM = {"BGRx": "BGRX", "BGRA": "BGRX", "RGBx": "RGBX", "RGBA": "RGBX", "xRGB": "XRGB", "ARGB": "XRGB",
             "xBGR": "XBGR", "ABGR": "XBGR", "RGB": "RGB", "BGR": "BGR"}

    def __init__(self, kaynak: str):
        import gi
        gi.require_version("Gst", "1.0")
        from gi.repository import Gst
        from PIL import Image  # noqa: F401 — yoksa burada düşsün
        Gst.init(None)
        if kaynak.startswith("pipewiresrc") and not Gst.ElementFactory.find("pipewiresrc"):
            raise RuntimeError("pipewiresrc yok (gst-plugin-pipewire)")
        self.Gst, self.ornek, self.boru = Gst, None, None
        for kisit in (",max-framerate=10/1", ""):
            boru = Gst.parse_launch(f'{kaynak} ! capsfilter caps="video/x-raw{kisit}" ! appsink name=s '
                                    "emit-signals=true max-buffers=1 drop=true sync=false")
            boru.get_by_name("s").connect("new-sample", self._yeni)
            if boru.set_state(Gst.State.PLAYING) != Gst.StateChangeReturn.FAILURE:
                self.boru = boru
                return
            boru.set_state(Gst.State.NULL)
        raise RuntimeError("ekran akışı başlatılamadı")

    def _yeni(self, sink):
        self.ornek = sink.emit("pull-sample")
        return self.Gst.FlowReturn.OK

    def bozuk(self) -> bool:
        M = self.Gst.MessageType
        return self.boru is None or self.boru.get_bus().pop_filtered(M.ERROR | M.EOS) is not None

    def durdur(self):
        boru, self.boru = self.boru, None
        if boru is not None:
            boru.set_state(self.Gst.State.NULL)

    def kare(self, en: int) -> dict:
        import base64
        import io

        from PIL import Image
        son = time.monotonic() + 2
        while self.ornek is None and time.monotonic() < son:
            time.sleep(0.01)
        ornek = self.ornek
        if ornek is None:
            raise RuntimeError("ekran akışından kare gelmedi")
        yapi = ornek.get_caps().get_structure(0)
        w, h, bicim = yapi.get_value("width"), yapi.get_value("height"), yapi.get_value("format")
        kip = self.BICIM.get(bicim)
        if not kip:
            raise RuntimeError(f"desteklenmeyen kare biçimi: {bicim}")
        tampon = ornek.get_buffer()
        tamam, bilgi = tampon.map(self.Gst.MapFlags.READ)
        if not tamam:
            raise RuntimeError("kare okunamadı")
        try:
            im = Image.frombuffer("RGB", (w, h), bytes(bilgi.data), "raw", kip, len(bilgi.data) // h, 1)
        finally:
            tampon.unmap(bilgi)
        if w > en:
            im = im.resize((en, round(h * en / w)), Image.BILINEAR, reducing_gap=2.0)
        cikti = io.BytesIO()
        im.save(cikti, "JPEG", quality=80)
        return {"veri": base64.b64encode(cikti.getvalue()).decode(), "tur": "image/jpeg",
                "genislik": im.width, "yukseklik": im.height, "kare_genislik": w, "kare_yukseklik": h}


def ekran_yardimcisi(ev: Path):
    """--ekran-yardimci: portal (RemoteDesktop + ScreenCast) oturumunu tutar; stdin'den JSON komut, stdout'a yanıt.
    İzin belirteci ev/ekran-izni'nde saklanır: ilk seferden sonra masaüstü yeniden sormaz."""
    import dbus
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib

    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    portal = bus.get_object("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop")
    rd = dbus.Interface(portal, "org.freedesktop.portal.RemoteDesktop")
    sc = dbus.Interface(portal, "org.freedesktop.portal.ScreenCast")
    gonderen = bus.get_unique_name()[1:].replace(".", "_")
    izin_dosyasi = ev / "ekran-izni"
    dongu = GLib.MainLoop()
    d: dict = {}  # oturum, dugum, genislik, yukseklik

    def istek(cagri, *args, secenekler, sure=180):
        tok = "atolye" + uuid.uuid4().hex[:10]
        yol = f"/org/freedesktop/portal/desktop/request/{gonderen}/{tok}"
        sonuc: dict = {}

        def yanit(kod, veri):
            sonuc["kod"], sonuc["veri"] = int(kod), veri
            dongu.quit()

        alici = bus.add_signal_receiver(yanit, "Response", "org.freedesktop.portal.Request", path=yol)
        zaman = GLib.timeout_add_seconds(sure, dongu.quit)
        try:
            cagri(*args, dict(secenekler, handle_token=tok))
            dongu.run()
        finally:
            alici.remove()
            if "kod" in sonuc:
                GLib.source_remove(zaman)
        if sonuc.get("kod") != 0:
            raise RuntimeError(_t("Masaüstü ekran denetimine izin vermedi") if sonuc.get("kod") == 1
                               else _t("Masaüstü yanıt vermedi"))
        return sonuc["veri"]

    def oturum_ac():
        v = istek(rd.CreateSession, secenekler={"session_handle_token": "atolye" + uuid.uuid4().hex[:8]})
        oturum = v["session_handle"]
        sec = {"types": dbus.UInt32(3), "persist_mode": dbus.UInt32(2)}
        try:
            eski = izin_dosyasi.read_text().strip()
        except OSError:
            eski = ""
        if eski:
            sec["restore_token"] = eski
        istek(rd.SelectDevices, oturum, secenekler=sec)
        istek(sc.SelectSources, oturum, secenekler={"types": dbus.UInt32(1), "multiple": False})
        v = istek(rd.Start, oturum, "", secenekler={})
        if v.get("restore_token"):
            izin_dosyasi.write_text(str(v["restore_token"]))
            os.chmod(izin_dosyasi, 0o600)
        akis = (v.get("streams") or [None])[0]
        if not akis:
            raise RuntimeError(_t("Masaüstü ekran akışı vermedi"))
        boyut = dict(akis[1]).get("size") or (0, 0)
        d.update(oturum=oturum, dugum=dbus.UInt32(int(akis[0])), genislik=int(boyut[0]),
                 yukseklik=int(boyut[1]))
        shift_temizle()

    def tasi(x, y):
        rd.NotifyPointerMotionAbsolute(d["oturum"], {}, d["dugum"], float(x), float(y))

    def dugme(kod, basili):
        rd.NotifyPointerButton(d["oturum"], {}, dbus.Int32(kod), dbus.UInt32(1 if basili else 0))

    def keysym(k, basili):
        rd.NotifyKeyboardKeysym(d["oturum"], {}, dbus.Int32(k), dbus.UInt32(1 if basili else 0))

    def panodan_yapistir(metin: str, terminal: bool) -> bool:
        """Metni panoya koyup Ctrl+V (terminalde Ctrl+Shift+V) ile yapıştırır: klavye düzeninden ve Türkçe
        karakterlerden bağımsız. Panonun önceki içeriği türüyle geri konur (kopyalanmış dosyalar, resim ya da
        metin; pano aracı tek tür koyabildiği için en anlamlısı). Pano aracı yoksa False."""
        araclar = pano_araclari()
        if not araclar:
            return False
        koy = araclar[0]
        eski = pano_sakla(araclar)
        try:
            subprocess.run(koy, input=metin.encode(), timeout=5, check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except (OSError, subprocess.SubprocessError):
            return False
        time.sleep(0.15)
        # Ctrl/Shift tuş koduyla; "v" keysym'le (F klavyede v başka tuşta: portal etkin düzene göre bulur)
        degistirici = [29, 42] if terminal else [29]
        try:
            for kod in degistirici:
                rd.NotifyKeyboardKeycode(d["oturum"], {}, dbus.Int32(kod), dbus.UInt32(1))
                time.sleep(0.02)
            keysym(0x76, True)
            keysym(0x76, False)
        finally:
            for kod in reversed(degistirici):
                rd.NotifyKeyboardKeycode(d["oturum"], {}, dbus.Int32(kod), dbus.UInt32(0))
        time.sleep(0.4)  # uygulama panoyu okusun
        pano_geri(araclar, eski)
        return True

    def shift_temizle(altgr: bool = False):
        """Basılı kalmış Shift'i (altgr ise AltGr'yi de) bırakır: KDE, keysym'le büyük harf ya da @ { gibi
        işaret yazarken Shift/AltGr'ye basıp bırakmayabiliyor; kullanıcının gerçek klavyesi de öyle kalır.
        Yalnız bırakmak yetmez (basan cihaz başkası): bas-bırak gerekir. Shift'e tek başına basmak zararsız;
        sağ Alt'a (ABD düzeninde AltGr değil) yalnız gerektiğinde basılır."""
        for kod in ((100, 42, 54) if altgr else (42, 54)):  # AltGr, sol ve sağ Shift (evdev)
            rd.NotifyKeyboardKeycode(d["oturum"], {}, dbus.Int32(kod), dbus.UInt32(1))
            rd.NotifyKeyboardKeycode(d["oturum"], {}, dbus.Int32(kod), dbus.UInt32(0))

    # --- ekran görüntüsü: portal oturumunun ekran akışından (EkranAkisi). Akış son görüntüden 30 sn sonra
    # kapanır (ekran değiştikçe her kare kopyalanır; ajan düşünürken boşuna yük olmasın), sonraki istek yeniden
    # açar (~120 ms).
    import threading
    akis_: list = []
    akis_kilit = threading.Lock()
    akis_zaman: list = []

    def yakala_durdur():
        with akis_kilit:
            if akis_:
                akis_.pop().durdur()

    def bosta_kapat():
        with akis_kilit:
            if akis_ and time.monotonic() - akis_zaman[0] >= 29:
                akis_.pop().durdur()

    def goruntu(en: int) -> dict:
        if akis_ and akis_[0].bozuk():  # oturum kapanmış (kullanıcı göstergeden sonlandırdı): yeniden aç
            yakala_durdur()
            d.clear()
            oturum_ac()
        with akis_kilit:
            if not akis_:
                fd = sc.OpenPipeWireRemote(d["oturum"], dbus.Dictionary({}, signature="sv")).take()
                akis_.append(EkranAkisi(f"pipewiresrc fd={fd} path={int(d['dugum'])} always-copy=true"))
            y = akis_[0].kare(en)
            akis_zaman[:] = [time.monotonic()]
        z = threading.Timer(30, bosta_kapat)
        z.daemon = True
        z.start()
        return y

    def uygula(m: dict):
        op = m.get("op")
        if op == "baslat":
            return
        if op == "oge_tikla":
            no = int(m["no"])
            if not m.get("cift") and (m.get("dugme") or "sol") == "sol" and atspi().eylem(no, "tikla"):
                return
            merkez = atspi().merkez(no)
            if not merkez:
                raise ValueError(_t("Bu öğenin tıklama eylemi yok ve Wayland'de yeri bilinmiyor; ekran_goruntusu "
                                    "al, koordinatla tıkla."))
            m.update(op="tikla", x=merkez[0], y=merkez[1])
        if op == "yaz" and m.get("no") is not None:
            if not atspi().eylem(int(m["no"]), "odak"):
                raise ValueError(_t("Bu alana odaklanılamadı; önce tıkla, sonra no vermeden yaz."))
            time.sleep(0.05)
        op = m.get("op")
        if op in ("tasi", "tikla", "kaydir"):
            tasi(m["x"], m["y"])
        if op == "tikla":
            kod = {"sol": 272, "sag": 273, "orta": 274}.get(m.get("dugme") or "sol", 272)
            for _ in range(2 if m.get("cift") else 1):
                dugme(kod, True)
                time.sleep(0.03)
                dugme(kod, False)
                time.sleep(0.08)
        elif op == "kaydir":
            rd.NotifyPointerAxisDiscrete(d["oturum"], {}, dbus.UInt32(0), dbus.Int32(int(m.get("miktar") or 3)))
        elif op == "surukle":
            tasi(m["x"], m["y"])
            dugme(272, True)
            try:
                for i in range(1, 11):  # yavaş ve adım adım: uygulamalar sürüklemeyi tanısın
                    tasi(m["x"] + (m["x2"] - m["x"]) * i / 10, m["y"] + (m["y2"] - m["y"]) * i / 10)
                    time.sleep(0.03)
            finally:
                dugme(272, False)
        elif op == "yaz":
            metin = str(m.get("metin") or "")
            tustan = False
            try:
                if not (metin and panodan_yapistir(metin, bool(m.get("terminal")))):
                    tustan = True
                    for c in metin:  # pano aracı yoksa tuş tuş (yalnız düzene uyan karakterler güvenilir)
                        k = karakter_keysym(c)
                        keysym(k, True)
                        keysym(k, False)
                        time.sleep(0.012)
            finally:
                shift_temizle(altgr=tustan)
        elif op == "tus":
            ks = tus_keysymleri(str(m.get("tuslar") or ""))
            try:
                for k in ks:
                    keysym(k, True)
                    time.sleep(0.02)
            finally:
                for k in reversed(ks):
                    keysym(k, False)
                shift_temizle(altgr=any(0x21 <= k <= 0x7E and not chr(k).isalnum() for k in ks))

    ats: list = []

    def atspi():
        if not ats:
            ats.append(AtspiOgeler())
        return ats[0]

    def bitir(*_):
        if ats:
            ats[0].kapat()  # erişilebilirliği biz açtıysak kapat
        os._exit(0)
    signal.signal(signal.SIGTERM, bitir)

    for satir in sys.stdin:
        try:
            m = json.loads(satir)
        except ValueError:
            continue
        if m.get("op") == "ogeler":  # portal oturumu gerekmez
            try:
                y = {"tamam": True, "genislik": d.get("genislik"), "yukseklik": d.get("yukseklik"),
                     "liste": atspi().listele()}
            except Exception as e:  # noqa: BLE001
                y = {"hata": str(e) or type(e).__name__}
            sys.stdout.write(json.dumps(y, ensure_ascii=False) + "\n")
            sys.stdout.flush()
            continue
        if m.get("op") == "goruntu":
            try:
                if "oturum" not in d:
                    oturum_ac()
                y = {"tamam": True, "genislik_akis": d.get("genislik"), "yukseklik_akis": d.get("yukseklik"),
                     **goruntu(int(m.get("en") or 1280))}
            except Exception as e:  # noqa: BLE001
                yakala_durdur()
                y = {"hata": str(e) or type(e).__name__, "yakalama": True}
            sys.stdout.write(json.dumps(y, ensure_ascii=False) + "\n")
            sys.stdout.flush()
            continue
        if m.get("op") not in ("baslat", "oge_tikla", "yaz", "tasi", "tikla", "kaydir", "surukle", "tus"):
            # Tanınmayan ya da boş istek masaüstünün izin penceresini açmasın
            sys.stdout.write(json.dumps({"hata": f"bilinmeyen işlem: {m.get('op')!r}"}, ensure_ascii=False) + "\n")
            sys.stdout.flush()
            continue
        try:
            for deneme in (1, 2):
                if "oturum" not in d:
                    oturum_ac()
                try:
                    uygula(m)
                    break
                except dbus.exceptions.DBusException:
                    yakala_durdur()
                    d.clear()  # oturum kapanmış (kullanıcı göstergeden sonlandırdı): yeniden aç
                    if deneme == 2:
                        raise
            y = {"tamam": True, "genislik": d.get("genislik"), "yukseklik": d.get("yukseklik")}
        except Exception as e:  # noqa: BLE001 — her hata yanıt olarak döner, yardımcı yaşar
            y = {"hata": str(e) or type(e).__name__}
        sys.stdout.write(json.dumps(y, ensure_ascii=False) + "\n")
        sys.stdout.flush()


def kendi_komutu() -> list[str]:
    """Köprünün kendi yardımcılarını (MCP'ler, ekran yardımcısı) başlatan komutun başı. Dosya betik olarak değil
    modül olarak çalıştırılır: Python betiği her açılışta baştan derler (bu büyük dosyada ~150 ms, telefonda
    çok daha uzun), modülün derlenmiş hâli ise __pycache__'te saklanıp yeniden kullanılır."""
    yol = Path(__file__).resolve()
    return [sys.executable, "-c", "import runpy,sys;sys.path.insert(0,sys.argv.pop(1));"
            f"runpy.run_module({yol.stem!r},run_name='__main__')", str(yol.parent)]


def ekran_mcp_tanimi(o: "Oturum") -> dict[str, dict]:
    """Ekran araçları (ekran MCP'si): bu makinede yapılabiliyorsa (telefonda her zaman; uygulama sonradan
    bağlanabilir) ana oturumlara verilir. Ayarın açık olduğu ve onay her çağrıda denetlenir: kullanıcı ayarı
    açınca yeni sohbet başlatmadan çalışır; kapalıyken ajan neyin açılması gerektiğini söyler."""
    if (o.sunucu or o.istemci or isinstance(o, Yardimci) or not o.k.port
            or not (TERMUX or ekran_destegi())):
        return {}
    return {"ekran": {"command": sys.executable,
                      "args": [*kendi_komutu()[1:], "--ekran-mcp", str(EV.resolve()),
                               str(o.k.port), o.id, dil_argumani()]}}


def telefon_mcp_tanimi(o: "Oturum") -> dict[str, dict]:
    """Telefon araçları (telefon MCP'si): bilgisayardaki köprünün ana oturumları, bu makineye bir telefon "ajanlara
    açıldıysa" bağlı telefonu kullanır (ör. sesle "WhatsApp'ı aç"). Telefonun köprüsünde (Termux) ekran MCP'si
    zaten telefonu kullanır."""
    if (TERMUX or o.sunucu or o.istemci or isinstance(o, Yardimci) or not o.k.port
            or not TELEFON_AJAN_DOSYASI.exists()):
        return {}
    return {"telefon": {"command": sys.executable,
                        "args": [*kendi_komutu()[1:], "--telefon-mcp", str(EV.resolve()),
                                 str(o.k.port), o.id, dil_argumani()]}}


TELEFON_MCP_NOTU = (
    "Kullanıcının Android telefonu bu makineye bağlıyken telefon araçlarıyla (telefon MCP'si: ekran_ogeleri, "
    "tikla, yaz, kaydir, uygulama_ac, toplu…) telefonu kullanabilirsin: kullanıcı \"telefonda şunu yap\" derse "
    "(çoğu zaman sesli konuşmadan) bunları kullan, bilgisayarın ekranını değil. Önce ekran_ogeleri ile bak, öğeye "
    "no ile dokun; aradığın öğe görünmüyorsa kaydırıp yeniden bak. Ödeme, satın alma ve para gönderme adımlarına "
    "Atölye dokunmaz: o son adımı kullanıcıya bırak. Gönderme, silme, paylaşma gibi adımlarda telefonda kullanıcıya "
    "onay sorulur; reddederse yapma. Kısa adımlarla ilerle, her adımdan sonra ne olduğunu kısaca söyle."
)


def ekran_mcp(ev: Path, port: int, oturum: str, telefon: bool = False):
    """--ekran-mcp: ajana ekran araçları (stdio MCP). Her çağrı köprüye gider; köprü onayı ve ölçeklemeyi yapar.
    Köprüyle bağlantı açık kalır (her çağrıda yeniden bağlanıp selamlaşılmaz); kendi iş parçacığındaki döngü
    canlı tutar. Koparsa sonraki çağrı yeniden bağlanır. İstek gönderildikten sonra kopan bağlantıda eylem
    yinelenmez (iki kez tıklanmasın): hata döner."""
    import threading

    from websockets.asyncio.client import connect
    from websockets.exceptions import ConnectionClosed as Kapandi

    dongu = asyncio.new_event_loop()
    threading.Thread(target=dongu.run_forever, daemon=True).start()
    baglanti: dict = {"w": None, "no": 1}

    async def baglan():
        token = (ev / "token").read_text().strip()
        w = await connect(f"ws://127.0.0.1:{port}", max_size=None, open_timeout=10)
        await w.send(json.dumps({"no": 1, "op": "hello", "token": token, "abone": False}))
        y = json.loads(await asyncio.wait_for(w.recv(), 10))
        if y.get("hata"):
            await w.close()
            raise RuntimeError(_t("köprü anahtarı kabul etmedi"))
        baglanti["w"] = w
        return w

    async def _iste(m: dict) -> dict:
        w = baglanti["w"]
        baglanti["no"] += 1
        no = baglanti["no"]
        veri = json.dumps({"no": no, "ana": oturum, **m, **({"hedef": "telefon"} if telefon else {})},
                          ensure_ascii=False)
        if w is None:
            w = await baglan()
        try:
            await w.send(veri)
        except Kapandi:  # gönderilemedi (boşta kopmuş): yeniden bağlanıp bir kez gönder
            w = await baglan()
            await w.send(veri)
        try:
            while True:
                y = json.loads(await asyncio.wait_for(w.recv(), 400))
                if y.get("no") == no:
                    if y.get("hata"):
                        raise RuntimeError(y["hata"])
                    return y.get("sonuc") or {}
        except (Kapandi, asyncio.TimeoutError):
            baglanti["w"] = None
            raise RuntimeError(_t("Köprüyle bağlantı koptu; eylemin yapılıp yapılmadığını ekran_ogeleri ile denetle."))

    def _iste_esz(m: dict) -> dict:
        return asyncio.run_coroutine_threadsafe(_iste(m), dongu).result()

    xy = {"x": {"type": "number", "description": _t("Son ekran görüntüsündeki yatay konum (piksel).")},
          "y": {"type": "number", "description": _t("Son ekran görüntüsündeki dikey konum (piksel).")}}
    no = {"no": {"type": "integer", "description": _t("ekran_ogeleri listesindeki öğe numarası (x/y yerine; "
                                                      "daha isabetli ve hızlı).")}}
    goruntu = {"goruntu": {"type": "boolean", "description": _t("Eylemden sonra ekran görüntüsü de dönsün "
                                                                "(öğe listesi her zaman döner).")}}
    adim_ozellik = {"eylem": {"type": "string", "enum": ["tikla", "yaz", "tus", "kaydir", "imleci_tasi", "surukle",
                                                         "uygulama_ac", "bekle"]},
                    **xy, **no, "metin": {"type": "string"}, "tuslar": {"type": "string"},
                    "miktar": {"type": "integer"}, "x2": {"type": "number"}, "y2": {"type": "number"},
                    "ad": {"type": "string"}, "dugme": {"type": "string", "enum": ["sol", "sag", "orta"]},
                    "cift": {"type": "boolean"}, "terminal": {"type": "boolean"},
                    "sure": {"type": "number", "description": _t("bekle için saniye (en çok 5)")}}
    araclar = [
        {"name": "ekran_ogeleri",
         "description": _t("Öndeki penceredeki düğme, alan, menü, liste gibi öğeleri numaralı metin olarak verir "
                           "(resim yok: hızlı). Bilgisayarı kullanırken önce bunu dene; öğeye tikla/yaz aracında "
                           "no ile eriş. Liste boşsa (ör. tarayıcı içeriği, oyun) ekran_goruntusu al."),
         "inputSchema": {"type": "object", "properties": {}}},
        {"name": "ekran_goruntusu",
         "description": _t("Kullanıcının ekranının görüntüsünü alır (öğe listesiyle birlikte). Görsel olarak "
                           "bakman gerektiğinde kullan; koordinatları son görüntüye göre ver. Parola alanlarına "
                           "yazma; ödeme, silme, gönderme gibi geri alınamaz adımlardan önce kullanıcıya sor. "
                           "Komutla yapılabilecek işi (dosya, kurulum) ekranla değil komutla yap. Üstteki \"Atölye "
                           "ekranı kullanıyor\" şeridini yok say."),
         "inputSchema": {"type": "object", "properties": {}}},
        {"name": "tikla", "description": _t("Bir öğeye (no) ya da noktaya (x, y) tıklar (telefonda dokunur; "
                                            "dugme=sag uzun basar). Sonra güncel öğe listesi döner."),
         "inputSchema": {"type": "object", "properties": {
             **no, **xy, "dugme": {"type": "string", "enum": ["sol", "sag", "orta"]},
             "cift": {"type": "boolean", "description": _t("Çift tıklama")}, **goruntu}}},
        {"name": "imleci_tasi", "description": _t("Fare imlecini bir noktaya götürür (üzerine gelme menüleri için)."),
         "inputSchema": {"type": "object", "properties": {**xy, **goruntu}, "required": ["x", "y"]}},
        {"name": "yaz", "description": _t("Metin yazar: no verilirse o alana odaklanıp yazar, yoksa odaktaki alana. "
                                          "Enter için ayrıca tus aracını (ya da toplu'yu) kullan."),
         "inputSchema": {"type": "object", "properties": {
             "metin": {"type": "string"}, **no,
             "terminal": {"type": "boolean", "description": _t("Odak bir terminaldeyse true (Ctrl+Shift+V ile "
                                                               "yapıştırılır).")}, **goruntu},
             "required": ["metin"]}},
        {"name": "tus", "description": _t("Tuş ya da kısayol basar, ör. enter, esc, ctrl+c, alt+tab, ctrl+shift+t. "
                                          "Telefonda: enter, geri, ana_ekran, son_uygulamalar, bildirimler."),
         "inputSchema": {"type": "object", "properties": {"tuslar": {"type": "string"}, **goruntu},
                         "required": ["tuslar"]}},
        {"name": "kaydir", "description": _t("Bir noktanın üzerinde içeriği kaydırır: miktar 1-10 adım; pozitifse "
                                             "aşağı, negatifse yukarı (piksel değil)."),
         "inputSchema": {"type": "object", "properties": {**xy, "miktar": {"type": "integer", "minimum": -10,
                                                                          "maximum": 10}, **goruntu},
                         "required": ["x", "y", "miktar"]}},
        {"name": "surukle", "description": _t("Bir noktadan ötekine sürükler (sürükle-bırak; telefonda parmakla "
                                              "çekme, ör. uygulama listesini açmak için alttan yukarı)."),
         "inputSchema": {"type": "object", "properties": {
             **xy, "x2": {"type": "number", "description": _t("Bitiş noktası (yatay).")},
             "y2": {"type": "number", "description": _t("Bitiş noktası (dikey).")}, **goruntu},
             "required": ["x", "y", "x2", "y2"]}},
        {"name": "uygulama_ac", "description": _t("Bir uygulamayı adıyla doğrudan açar (ör. Chrome, Ayarlar, "
                                                  "Firefox, Dolphin). Simgesini aramak yerine bunu kullan."),
         "inputSchema": {"type": "object", "properties": {"ad": {"type": "string"}, **goruntu},
                         "required": ["ad"]}},
        {"name": "toplu",
         "description": _t("Birkaç eylemi tek seferde sırayla yapar (ör. alana yaz, enter, düğmeye tıkla); aradaki "
                           "görüntüler atlanır, çok daha hızlıdır. Bir adım hata verirse orada durur. Sonunda güncel "
                           "öğe listesi döner. Sonucunu görmeden karar vermen gereken adımları ayrı yap."),
         "inputSchema": {"type": "object", "properties": {
             "adimlar": {"type": "array", "maxItems": 25,
                         "items": {"type": "object", "properties": adim_ozellik, "required": ["eylem"]}},
             **goruntu}, "required": ["adimlar"]}},
    ]
    if telefon:  # bilgisayardaki ajan kullanıcının telefonunu kullanır: imleç yok, açıklamalar telefona göre
        araclar = [a for a in araclar if a["name"] != "imleci_tasi"]
        for a in araclar:
            if a["name"] == "ekran_ogeleri":
                a["description"] = _t("Kullanıcının TELEFONUNDA (Android) öndeki uygulamanın düğme, alan, liste gibi "
                                      "öğelerini numaralı metin olarak verir (resim yok: hızlı). Telefonu kullanırken "
                                      "önce bunu dene; öğeye tikla/yaz aracında no ile eriş.")
            elif a["name"] == "ekran_goruntusu":
                a["description"] = _t("Kullanıcının TELEFONUNUN ekran görüntüsü (öğe listesiyle). Görsel olarak bakman "
                                      "gerektiğinde kullan; koordinatları son görüntüye göre ver. Parola alanlarına "
                                      "yazma. Üstteki \"Atölye ekranı kullanıyor\" şeridini yok say.")
            else:
                a["description"] = _t("Telefonda: ") + a["description"]
    EYLEM = {"tikla": "tikla", "imleci_tasi": "tasi", "yaz": "yaz", "tus": "tus", "kaydir": "kaydir",
             "surukle": "surukle", "uygulama_ac": "uygulama_ac", "bekle": "bekle"}

    def oge_alani(a: dict) -> dict:
        """Modelin verdiği öğe numarası (no) köprüye "oge" olarak gider: "no" köprü protokolünde isteğin
        numarasıdır, karışırsa her istek bir öğe numarası taşıyor sanılır."""
        d = {k: v for k, v in a.items() if k != "no"}
        if a.get("no") is not None:
            d["oge"] = a["no"]
        return d

    def sonuc_icerigi(y: dict, on: str = "") -> list[dict]:
        icerik = [{"type": "text", "text": (on + "\n\n" if on else "") + (y.get("metin") or "")}]
        if y.get("veri"):
            icerik.append({"type": "image", "data": y["veri"], "mimeType": y["tur"]})
        return icerik

    class Hazir(Exception):
        """LifeOS'un ekran aracı cevap verdi: içeriği (metin ve resim) ajana olduğu gibi gider."""

    def iste(m: dict) -> dict:
        y = _iste_esz(m)
        if isinstance(y.get("icerik"), list):
            raise Hazir(y["icerik"])
        return y

    def calis(ad: str, a: dict) -> list[dict]:
        try:
            return calis_(ad, a)
        except Hazir as h:
            return h.args[0]

    def calis_(ad: str, a: dict) -> list[dict]:
        if ad == "ekran_goruntusu":
            y = (iste({"op": "ekran_goruntusu"}))
            icerik = [{"type": "image", "data": y["veri"], "mimeType": y["tur"]},
                      {"type": "text", "text": _t("Görüntü {g}x{y} piksel; koordinatları bu görüntüye göre ver.",
                                                  g=y["genislik"], y=y["yukseklik"])}]
            if y.get("agac"):
                icerik.append({"type": "text", "text": _t("Ekrandaki öğeler (merkez koordinatlarıyla); tıklarken "
                                                          "bunları tercih et:") + "\n" + y["agac"]})
            return icerik
        if ad == "ekran_ogeleri":
            return [{"type": "text", "text": (iste({"op": "ekran_ogeleri"})).get("metin") or ""}]
        if ad == "toplu":
            adimlar = [{**oge_alani(x), "eylem": EYLEM.get(str(x.get("eylem")), str(x.get("eylem")))}
                       for x in a.get("adimlar") or [] if isinstance(x, dict)]
            y = (iste({"op": "ekran_toplu", "adimlar": adimlar, "goruntu": bool(a.get("goruntu"))}))
            on = _t("{n} adım yapıldı.", n=len(adimlar)) + (" " + _t("{ad} açıldı.", ad=y["acilan"])
                                                            if y.get("acilan") else "")
            return sonuc_icerigi(y, on + " " + _t("Güncel ekran öğeleri:"))
        eylem = EYLEM.get(ad)
        if not eylem or eylem == "bekle":
            raise RuntimeError(_t("bilinmeyen araç"))
        y = (iste({"op": "ekran_eylem", "eylem": eylem, **oge_alani(a)}))
        on = _t("{ad} açıldı. ", ad=y["acilan"]) if y.get("acilan") else ""
        return sonuc_icerigi(y, on + _t("Yapıldı. Güncel ekran öğeleri:"))

    def yaz(o):
        sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n")
        sys.stdout.flush()

    for satir in sys.stdin:
        try:
            m = json.loads(satir)
        except ValueError:
            continue
        no, yontem = m.get("id"), m.get("method")
        if no is None:
            continue
        if yontem == "initialize":
            yaz({"jsonrpc": "2.0", "id": no, "result": {
                "protocolVersion": (m.get("params") or {}).get("protocolVersion") or "2025-06-18",
                "capabilities": {"tools": {}}, "serverInfo": {"name": "atolye-ekran", "version": SURUM}}})
        elif yontem == "tools/list":
            yaz({"jsonrpc": "2.0", "id": no, "result": {"tools": araclar}})
        elif yontem == "tools/call":
            prm = m.get("params") or {}
            try:
                icerik, hata = calis(prm.get("name") or "", prm.get("arguments") or {}), False
            except Exception as h:  # noqa: BLE001
                icerik, hata = [{"type": "text", "text": str(h) or type(h).__name__}], True
            yaz({"jsonrpc": "2.0", "id": no, "result": {"content": icerik, "isError": hata}})
        else:
            yaz({"jsonrpc": "2.0", "id": no, "error": {"code": -32601, "message": "desteklenmiyor"}})


def _sonuc(kod, out, err, ok_mesaj=""):
    if kod != 0:
        raise RuntimeError((err or out).strip()[-2000:] or _t("çıkış kodu {kod}", kod=kod))
    return {"cikti": (out + err).strip()[-4000:] or ok_mesaj}


async def git_agaci(cwd: Path | str) -> tuple[str, str] | None:
    """Çalışma klasörünün o anki hâli, kullanıcının index'ine ve dallarına dokunmadan: index'in bir kopyasına
    her şey eklenir (.gitignore'dakiler hariç), ağaç nesnesi yazılır. Git deposu değilse None."""
    kod, out, _ = await calistir(["git", "rev-parse", "--show-toplevel", "--git-path", "index"], cwd, 15)
    if kod != 0:
        return None
    satirlar = out.strip().splitlines()
    if len(satirlar) < 2:
        return None
    kok = satirlar[0]
    asil = Path(satirlar[1]) if os.path.isabs(satirlar[1]) else Path(cwd) / satirlar[1]
    fd, gecici = tempfile.mkstemp(prefix="atolye-inceleme-", suffix=".index")
    os.close(fd)
    try:
        try:
            shutil.copyfile(asil, gecici)
        except OSError:
            os.unlink(gecici)  # boş depo: index yok, git yenisini kurar
        ortam = {"GIT_INDEX_FILE": gecici}
        kod, _, _ = await calistir(["git", "add", "-A", "."], kok, 120, ortam=ortam)
        if kod != 0:
            return None
        kod, out, _ = await calistir(["git", "write-tree"], kok, 60, ortam=ortam)
        return (kok, out.strip()) if kod == 0 and out.strip() else None
    finally:
        try:
            os.unlink(gecici)
        except OSError:
            pass


BOS_AGAC = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"  # git'in boş ağacı


async def depo_koku(yol: Path | str) -> str | None:
    """Yolun (dosya ya da klasör) bulunduğu git deposunun kökü."""
    d = Path(yol)
    while not d.is_dir() and d != d.parent:
        d = d.parent
    kod, out, _ = await calistir(["git", "rev-parse", "--show-toplevel"], d, 15)
    return out.strip() if kod == 0 and out.strip() else None


async def depo_farki(kok: str, bas: float | None) -> tuple[str, list[str]]:
    """Depodaki fark: [bas]tan beri yapılan commit'ler + commit edilmemiş değişiklikler + izlenmeyen yeni
    dosyalar. Ajan işini commit etse de inceleme boş kalmaz."""
    taban = "HEAD"
    if bas:
        kod, out, _ = await calistir(["git", "log", f"--since=@{int(bas)}", "--format=%H"], kok, 20)
        hs = out.split() if kod == 0 else []
        if hs:
            kod, ust, _ = await calistir(["git", "rev-parse", "--verify", "-q", hs[-1] + "^"], kok, 15)
            taban = ust.strip() if kod == 0 and ust.strip() else BOS_AGAC
    _, fark, _ = await calistir(["git", "diff", "-M", "--no-color", taban], kok, 60)
    _, isimler, _ = await calistir(["git", "diff", "--name-only", taban], kok, 30)
    _, yeni, _ = await calistir(["git", "ls-files", "--others", "--exclude-standard"], kok, 30)
    dosyalar = [x for x in isimler.splitlines() if x.strip()]
    yeniler = [x for x in yeni.splitlines() if x.strip()]
    if yeniler:
        fark += "\n# Yeni (izlenmeyen) dosyalar:\n" + "\n".join(yeniler)
        dosyalar += yeniler
    return fark, dosyalar


def gecmisten_degisiklik(o, son: int = 6000) -> tuple[set[str], float | None]:
    """Oturumun kayıtlı geçmişinden: ajanın dokunduğu dosyalar ve dosya değiştiren son turun başladığı an.
    Köprü yeniden başlasa da (bellekteki liste silinir) ya da son tur yalnız commit etse de inceleme bulur."""
    yollar: set[str] = set()
    tur_bas, son_degisen = None, None
    for e in o.k.gecmis(o.id, son):
        ev = e.get("ev")
        if ev == "kullanici":
            tur_bas = e.get("zaman")
        elif ev == "dosya" and e.get("yol"):
            yollar.add(str(e["yol"]))
            son_degisen = tur_bas
    return yollar, son_degisen


async def tur_farki(o, bas: float | None = None, yollar: set[str] | None = None) -> tuple[str, list[str]]:
    """Son turun farkı: oturum klasörünün ve ajanın dokunduğu dosyaların bulunduğu bütün git depoları (ajan
    başka bir klasörde çalışmış olabilir); [bas]tan beri yapılan commit'ler dahil."""
    if bas is None:
        bas = getattr(o, "_tur_bas", None)
    kaynak = o.bildirilen if yollar is None else yollar
    kokler: list[str] = []
    for yol in [o.cwd, *sorted({str(Path(y).parent) for y in kaynak})]:
        k = await depo_koku(yol)
        if k and k not in kokler:
            kokler.append(k)
    parcalar, dosyalar = [], []
    for k in kokler:
        fark, d = await depo_farki(k, bas)
        if not fark.strip():
            continue
        coklu = len(kokler) > 1 or Path(k) != Path(o.cwd)
        parcalar.append((f"# Depo: {k}\n" if coklu else "") + fark)
        dosyalar += [str(Path(k) / x) if coklu else x for x in d]
    return "\n".join(parcalar), dosyalar


INCELEME_FARK_SINIRI = 60000


def inceleme_notu(o) -> str:
    """İnceleme açık oturumda yazan ajana: kimin incelediği ve incelemeyi kendisinin istemesi."""
    i = o.inceleme or {}
    ad = ajanin_adi(i.get("ajan")) + (f" · {i['model']}" if i.get("model") else "")
    return (_t("[Atölye: Bu sohbette çapraz inceleme açık; inceleyen {ad}. Dosya değiştirdiysen işini bitirince, "
               "commit etmeden ve kullanıcıya teslim etmeden önce oturumlar aracının incelet işlevini çağır (ozet: "
               "ne yaptığını bir iki cümleyle yaz). Rapor aracın sonucu olarak sana döner. Bulgulara körü körüne "
               "uyma: inceleyen yanılabilir. Her bulguyu kodu okuyarak doğrula ve geçerli, kısmen geçerli ya da "
               "geçersiz diye karar ver. Yalnız geçerli olanları düzelt; geçersiz bulduğunu değiştirme. Sonra "
               "yeniden incelet çağır ve degerlendirme alanına her bulgu için ne yaptığını ya da neden "
               "katılmadığını yaz; inceleyen itirazını görüp ya kabul eder ya gerekçeyle sürdürür. KARAR: ONAY "
               "gelince ya da araç sınıra gelindiğini söyleyince dur; anlaşamadığınız bulguları iki tarafın "
               "gerekçesiyle kullanıcıya bırak. Dosya değiştirmediysen (yalnız soru yanıtladıysan) çağırma.]\n\n", ad=ad))
AJAN_ADLARI = {"claude": "Claude", "codex": "Codex", "agy": "Antigravity", "opencode": "OpenCode"}


def ajanin_adi(ajan: str | None) -> str:
    return AJAN_ADLARI.get(ajan or "", ajan or "?")


def inceleme_ayari(v) -> dict | None:
    """Uygulamadan gelen inceleme seçimi → doğrulanmış ayar (kapalıysa None)."""
    if not isinstance(v, dict) or v.get("ajan") not in SURUCULER:
        return None
    try:
        tur = max(1, min(10, int(v.get("tur") or 3)))
    except (TypeError, ValueError):
        tur = 3
    return {"ajan": v["ajan"], "model": v.get("model") or None, "effort": v.get("effort") or None,
            "bicim": "rapor" if v.get("bicim") == "rapor" else "oto", "tur": tur, "plan": bool(v.get("plan"))}


_BULGU_BAS = re.compile(r"^\s*(?:[-*•]|\d+[.)])?\s*\**\[?\s*(ÖNEMLİ|ONEMLI|ÖNEMLI|NOT)\s*\]?\**\s*[:—–-]?\s*(.+)$", re.I)
_KONUM = re.compile(r"^`?([\w./~+-]+\.[\w]+)(?::(\d+)(?:[-–]\d+)?)?`?\s*")


def _bulgu(onem: str, govde: str, ek: list[str]) -> dict:
    """"dosya:satır | kısa başlık" + ayrıntı satırları → yapılandırılmış bulgu. Eski biçim ("dosya:satır —
    uzun cümle") de ayrılır: ilk cümle başlık, gerisi ayrıntı."""
    dosya = satir = None
    m = _KONUM.match(govde)
    if m:
        dosya, satir = m.group(1), int(m.group(2)) if m.group(2) else None
        govde = govde[m.end():].lstrip("|—–-: ").strip()
    if "|" in govde:
        baslik, kalan = govde.split("|", 1)
    else:
        c = re.match(r"(.{12,110}?[.;!?])(\s+|$)(.*)", govde, re.S)
        baslik, kalan = (c.group(1), c.group(3)) if c else (govde, "")
    ayrinti = " ".join([kalan.strip(), *(x.strip() for x in ek)]).strip()
    ayrinti = re.sub(r"^(Ayrıntı|Ayrinti|Detay)\s*[:：]\s*", "", ayrinti, flags=re.I)
    baslik = baslik.strip().rstrip(".")
    metin = (f"{dosya}:{satir} — " if dosya and satir else f"{dosya} — " if dosya else "") + baslik
    if ayrinti:
        metin += ". " + ayrinti
    return {"onem": onem, "dosya": dosya, "satir": satir, "baslik": baslik, "ayrinti": ayrinti, "metin": metin}


def inceleme_raporu(metin: str) -> dict:
    """İnceleyenin yanıtı → karar, özet ve bulgular. Biçim: "KARAR: ONAY|DÜZELT", "ÖZET: …",
    "- [ÖNEMLİ] dosya:satır | kısa başlık" ve altında girintili ayrıntı; "- [NOT] …"."""
    bulgular, acik = [], None  # acik: (onem, gövde, ek satırlar)
    for satir in (metin or "").splitlines():
        m = _BULGU_BAS.match(satir)
        if m and m.group(2).strip():
            if acik:
                bulgular.append(_bulgu(*acik))
            acik = ("not" if m.group(1).upper() == "NOT" else "onemli", m.group(2).strip(), [])
        elif acik and satir.strip() and (satir[:1].isspace() or satir.strip().lower().startswith(("ayrıntı", "detay"))):
            acik[2].append(satir.strip())
        elif acik and not satir.strip():
            continue
        elif acik:
            bulgular.append(_bulgu(*acik))
            acik = None
    if acik:
        bulgular.append(_bulgu(*acik))
    k = re.search(r"KARAR\s*[:：]\s*\**\s*(ONAY|DÜZELT|DUZELT)", metin or "", re.I)
    if k:
        karar = "onay" if k.group(1).upper() == "ONAY" else "duzelt"
    elif any(b["onem"] == "onemli" for b in bulgular):
        karar = "duzelt"
    else:
        # KARAR satırı da önemli bulgu da yok: boş yanıt, "dosyalara erişemedim"… Onay sayılmaz.
        karar = None
    o = re.search(r"^\s*\**ÖZET\**\s*[:：]\s*(.+)$", metin or "", re.I | re.M)
    return {"karar": karar, "ozet": o.group(1).strip() if o else "", "bulgular": bulgular[:40]}


# Claude inceleyenin yanıtı (--json-schema): karar metinden ayıklanmaz, bu şemaya uyan nesne olarak gelir.
INCELEME_SEMASI = {
    "type": "object",
    "properties": {
        "karar": {"type": "string", "enum": ["ONAY", "DUZELT"],
                  "description": "Önemli bulgu yoksa ONAY, varsa DUZELT."},
        "ozet": {"type": "string", "description": "Tek cümlelik genel değerlendirme."},
        "bulgular": {
            "type": "array",
            "description": "En önemlisi en üstte; aynı kökten gelenler birleştirilmiş.",
            "items": {
                "type": "object",
                "properties": {
                    "onem": {"type": "string", "enum": ["ONEMLI", "NOT"],
                             "description": "ONEMLI: düzeltilmeli. NOT: küçük öneri."},
                    "dosya": {"type": "string", "description": "Proje içindeki yol."},
                    "satir": {"type": "integer"},
                    "baslik": {"type": "string", "description": "En çok 10 kelime."},
                    "ayrinti": {"type": "string", "description": "Hangi durumda neyin yanlış olacağı, en çok iki cümle."},
                },
                "required": ["onem", "baslik"],
            },
        },
    },
    "required": ["karar", "ozet", "bulgular"],
}


def yapili_rapor(d) -> dict | None:
    """--json-schema ile gelen inceleme yanıtı → inceleme_raporu biçimi; geçersizse None."""
    if not isinstance(d, dict):
        return None
    karar = str(d.get("karar") or "").upper().replace("Ü", "U")
    if karar not in ("ONAY", "DUZELT"):
        return None
    bulgular = []
    for b in d.get("bulgular") or []:
        if not isinstance(b, dict) or not str(b.get("baslik") or "").strip():
            continue
        onem = "not" if str(b.get("onem") or "").upper() == "NOT" else "onemli"
        dosya = str(b.get("dosya") or "").strip() or None
        try:
            satir = int(b["satir"]) if b.get("satir") is not None else None
        except (TypeError, ValueError):
            satir = None
        baslik = str(b["baslik"]).strip().rstrip(".")
        ayrinti = str(b.get("ayrinti") or "").strip()
        metin = (f"{dosya}:{satir} — " if dosya and satir else f"{dosya} — " if dosya else "") + baslik
        if ayrinti:
            metin += ". " + ayrinti
        bulgular.append({"onem": onem, "dosya": dosya, "satir": satir, "baslik": baslik,
                         "ayrinti": ayrinti, "metin": metin})
    if karar == "ONAY" and any(b["onem"] == "onemli" for b in bulgular):
        karar = "DUZELT"  # önemli bulgu varken onay tutarsız: düzeltme sayılır
    return {"karar": "onay" if karar == "ONAY" else "duzelt", "ozet": str(d.get("ozet") or "").strip(),
            "bulgular": bulgular[:40]}


def rapor_metni(r: dict) -> str:
    """Yapılı rapordan inceleme kartı için düz metin (inceleyenin yazdığı biçimde)."""
    s = [f"KARAR: {'ONAY' if r['karar'] == 'onay' else 'DÜZELT'}"]
    if r.get("ozet"):
        s.append(f"ÖZET: {r['ozet']}")
    for b in r.get("bulgular") or []:
        yer = f"{b['dosya']}:{b['satir']}" if b.get("dosya") and b.get("satir") else (b.get("dosya") or "")
        s.append(f"- [{'ÖNEMLİ' if b['onem'] == 'onemli' else 'NOT'}] {yer + ' | ' if yer else ''}{b['baslik']}")
        if b.get("ayrinti"):
            s.append(f"  Ayrıntı: {b['ayrinti']}")
    return "\n".join(s)


def claude_yedek_modeli(model: str | None) -> str:
    """Seçilen model meşgulken geçilecek model (asıldan farklı olmalı)."""
    m = (model or "opus").lower()
    if "haiku" in m or "fable" in m:
        return "sonnet" if "haiku" in m else "opus"
    return "opus" if "sonnet" in m else "sonnet"


# Claude'un "opus" ve "sonnet" adları, Claude Code'un bildiği en yeni modele gider; 5.6'yı 2.1.354 öğrendi (21.12.2026).
# Bu makinedeki sürüm daha eskiyse Atölye modeli açık kimliğiyle ister: eski sürüm de kimliği olduğu gibi iletir.
CLAUDE_YENI_MODELLER = {"opus": "claude-opus-5-6", "sonnet": "claude-sonnet-5-6"}
CLAUDE_YENI_MODEL_SURUMU = (2, 1, 354)
_CLAUDE_SURUMLERI: dict[str, tuple[int, ...]] = {}  # programın yolu ve tarihi → sürüm


def _claude_anahtari(komut: str) -> str:
    yol = shutil.which(komut) or komut
    try:
        return f"{yol}|{os.stat(yol).st_mtime_ns}"  # güncellenince yeniden bakılır
    except OSError:
        return yol


async def claude_surumunu_oku(komut: str = "claude"):
    anahtar = _claude_anahtari(komut)
    if anahtar not in _CLAUDE_SURUMLERI:
        kod, out, _ = await calistir([komut, "--version"], sure=20)
        if kod == 0 and (e := re.match(r"\s*(\d+)\.(\d+)\.(\d+)", out)):
            _CLAUDE_SURUMLERI[anahtar] = tuple(int(x) for x in e.groups())


def claude_model_kimligi(model: str | None, komut: str = "claude") -> str | None:
    """Bu makinedeki Claude Code'a verilecek model (sürümü önce claude_surumunu_oku ile öğrenilir)."""
    surum = _CLAUDE_SURUMLERI.get(_claude_anahtari(komut))
    if surum and surum < CLAUDE_YENI_MODEL_SURUMU:
        return CLAUDE_YENI_MODELLER.get(model or claude_varsayilani() or "", model)
    return model


def claude_varsayilani() -> str | None:
    """Model seçilmemiş sohbetin modeli: Claude'un kendi ayarı, yoksa böyle bir sohbette bildirdiği."""
    if (m := cli_varsayilani("claude")[0]):
        return m
    try:
        return json.loads((EV / "claude_modelleri.json").read_text()).get("varsayilan")
    except (OSError, ValueError, AttributeError):
        return None


def claude_model_surumleri() -> dict[str, str]:
    """"opus" → "5.6": bilinen sürümler, sohbetlerde Claude'un bildirdiği daha yenisiyle (yeni model çıkınca ad
    kendiliğinden güncellenir)."""
    out = {"opus": "5.6", "sonnet": "5.6", "haiku": "5.5", "fable": "5.2"}
    try:
        for ad, v in json.loads((EV / "claude_modelleri.json").read_text()).items():
            if ad != "varsayilan" and [int(x) for x in v.split(".")] > [int(x) for x in out.get(ad, "0").split(".")]:
                out[ad] = v
    except (OSError, ValueError, AttributeError):
        pass
    return out


def claude_modelini_ogren(secilen: str | None, gercek: str | None):
    e = re.match(r"claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?!\d)", gercek or "")
    if not e or secilen not in (None, "", e.group(1)):
        return
    dosya = EV / "claude_modelleri.json"
    try:
        eski = json.loads(dosya.read_text())
    except (OSError, ValueError):
        eski = {}
    ad, v = e.group(1), ".".join(x for x in e.groups()[1:] if x)
    yeni = dict(eski)
    if [int(x) for x in v.split(".")] > [int(x) for x in claude_model_surumleri().get(ad, "0").split(".")]:
        yeni[ad] = v
    if not secilen:
        yeni["varsayilan"] = ad
    if yeni != eski:
        with contextlib.suppress(OSError):
            dosya.write_text(json.dumps(yeni))


_CLAUDE_BAYRAKLARI: dict[str, set[str]] = {}
YENI_CLAUDE_BAYRAKLARI = ("--fallback-model", "--json-schema", "--prompt-suggestions", "--fork-session")


async def claude_bayraklari(k, sunucu: str | None, komut: str) -> set[str]:
    """Bu makinedeki Claude'un desteklediği yeni bayraklar (eski Claude bilinmeyen bayrakla açılmaz)."""
    if not sunucu:
        await claude_surumunu_oku(komut)
    anahtar = f"{sunucu or ''}|{komut if sunucu else _claude_anahtari(komut)}"
    if anahtar in _CLAUDE_BAYRAKLARI:
        return _CLAUDE_BAYRAKLARI[anahtar]
    args = [komut, "--help"]
    if sunucu:
        s = k.sunucular().get(sunucu)
        if not s:
            return set()
        args = uzak_komut(s, "~", args)
    kod, out, err = await calistir(args, sure=30)
    if kod != 0:
        return set()  # okunamadı: kaydetme, sonraki açılışta yeniden bakılır
    var = {b for b in YENI_CLAUDE_BAYRAKLARI if b in out + err}
    _CLAUDE_BAYRAKLARI[anahtar] = var
    return var


# --- Tur geri alma: her turdan önce ve sonra çalışma klasörünün anlık görüntüsü, kullanıcının dalına, index'ine
# ve stash'ine dokunmadan ayrı ref'lerde (refs/atolye/tur/<oturum>/<no>-once|sonra). İzlenmeyen dosyalar da
# girer, .gitignore'a uyulur. Geri alma yalnız o turun değiştirdiği dosyaları turun öncesine döndürür; önce
# şimdiki halin bir yedeği alınır (geri alma da geri alınabilir).

TUR_SINIRI = 50
TUR_BUYUK = 200 * 1024 * 1024  # izlenmeyen dosyalar bundan büyükse görüntü alınmaz
_GIT_KIMLIK = {"GIT_AUTHOR_NAME": "Atölye", "GIT_AUTHOR_EMAIL": "atolye@yerel", "GIT_COMMITTER_NAME": "Atölye",
               "GIT_COMMITTER_EMAIL": "atolye@yerel"}


def _git(ust: str, *args: str, ortam: dict | None = None, girdi: bytes | None = None, sure: float = 30
         ) -> tuple[int, str]:
    try:
        r = subprocess.run(["git", "-C", ust, *args], input=girdi, capture_output=True, timeout=sure,
                           env={**os.environ, "GIT_OPTIONAL_LOCKS": "0", **(ortam or {})})
        return r.returncode, r.stdout.decode(errors="replace").strip()
    except (OSError, subprocess.TimeoutExpired):
        return 1, ""


def git_kok(cwd: Path | str) -> str | None:
    kod, out = _git(str(cwd), "rev-parse", "--show-toplevel", sure=10)
    return out if kod == 0 and out else None


def anlik_goruntu(ust: str, mesaj: str) -> str | None:
    """Çalışma klasörünün (izlenmeyenler dahil) commit nesnesi; kullanıcının index'ine dokunmaz."""
    kod, out = _git(ust, "ls-files", "-o", "--exclude-standard", "-z", sure=20)
    if kod != 0:
        return None
    boyut = 0
    for yol in out.split("\0"):
        tam = os.path.join(ust, yol)
        if yol and os.path.isfile(tam):
            boyut += os.path.getsize(tam)
            if boyut > TUR_BUYUK:
                return None
    with tempfile.TemporaryDirectory(prefix="atolye-tur-") as d:
        idx = os.path.join(d, "index")
        kod, gercek = _git(ust, "rev-parse", "--git-path", "index", sure=10)
        gercek = gercek if os.path.isabs(gercek) else os.path.join(ust, gercek)
        if kod == 0 and os.path.isfile(gercek):
            shutil.copyfile(gercek, idx)  # dosya bilgileri hazır: yalnız değişenler okunur
        ortam = {"GIT_INDEX_FILE": idx}
        if _git(ust, "add", "-A", ortam=ortam, sure=60)[0] != 0:
            return None
        kod, agac = _git(ust, "write-tree", ortam=ortam)
        if kod != 0:
            return None
        kod, bas = _git(ust, "rev-parse", "--verify", "-q", "HEAD")
        kod, commit = _git(ust, "commit-tree", agac, "-m", mesaj, *(["-p", bas] if bas else []),
                           ortam=_GIT_KIMLIK)
        return commit if kod == 0 and commit else None


def tur_dosyalari(ust: str, once: str, sonra: str) -> list[str]:
    kod, out = _git(ust, "diff", "--name-only", "-z", "--no-renames", once, sonra)
    return [x for x in out.split("\0") if x] if kod == 0 else []


def dosyalari_dondur(ust: str, kaynak: str, dosyalar: list[str]) -> list[str]:
    """[dosyalar]ı [kaynak] commit'teki hallerine döndürür; orada olmayanı siler. Kullanıcının index'i değişmez."""
    with tempfile.TemporaryDirectory(prefix="atolye-geri-") as d:
        ortam = {"GIT_INDEX_FILE": os.path.join(d, "index")}
        if _git(ust, "read-tree", kaynak, ortam=ortam)[0] != 0:
            raise RuntimeError(_t("anlık görüntü okunamadı"))
        kod, out = _git(ust, "ls-tree", "-r", "--name-only", "-z", kaynak)
        varlar = set(out.split("\0"))
        geri = [f for f in dosyalar if f in varlar]
        if geri and _git(ust, "checkout-index", "-f", "-z", "--stdin", ortam=ortam,
                         girdi="\0".join(geri).encode())[0] != 0:
            raise RuntimeError(_t("dosyalar geri yazılamadı"))
        for f in dosyalar:
            if f not in varlar:
                try:
                    os.remove(os.path.join(ust, f))
                except FileNotFoundError:
                    pass
        return dosyalar


async def git_durum(cwd: Path | str, kos=None) -> dict:
    """[kos] verilirse komutlar onunla (ör. SSH ile uzakta) çalışır."""
    kos = kos or (lambda args, sure=120: calistir(args, cwd, sure))
    kod, _, _ = await kos(["git", "rev-parse", "--is-inside-work-tree"], 15)
    if kod != 0:
        return {"repo": False}
    _, ham, _ = await kos(["git", "status", "--porcelain=v1", "-b", "-z", "--untracked-files=all"], 30)
    girdiler = ham.split("\0")
    dal, ileri, geri, takip = "", 0, 0, None
    dosyalar = []
    i = 0
    while i < len(girdiler):
        g = girdiler[i]
        i += 1
        if not g:
            continue
        if g.startswith("## "):
            bas = g[3:]
            m = re.match(r"(?:No commits yet on |Initial commit on )?([^.\s]+)(?:\.\.\.(\S+))?(?: \[(.*)\])?", bas)
            if m:
                dal, takip = m.group(1), m.group(2)
                for parca in (m.group(3) or "").split(","):
                    parca = parca.strip()
                    if parca.startswith("ahead"):
                        ileri = int(parca.split()[1])
                    elif parca.startswith("behind"):
                        geri = int(parca.split()[1])
            continue
        x, y, yol = g[0], g[1], g[3:]
        if x in "RC":
            i += 1  # yeniden adlandırmada eski yol ayrı girdidir
        tur = "yeni" if x == "?" else "silindi" if "D" in (x, y) else "eklendi" if x == "A" else \
            "ad" if x == "R" else "degisti"
        tam = str(cwd / yol) if isinstance(cwd, Path) else posixpath.join(cwd, yol)
        dosyalar.append({"yol": yol, "tam": tam, "tur": tur, "hazir": x not in " ?"})
    _, uzak, _ = await kos(["git", "remote", "get-url", "origin"], 10)
    _, gunluk, _ = await kos(["git", "log", "-8", "--pretty=%h%x09%s%x09%cr%x09%an"], 15)
    commitler = []
    for satir in gunluk.splitlines():
        p = satir.split("\t")
        if len(p) == 4:
            commitler.append({"kisa": p[0], "mesaj": p[1], "zaman": p[2], "yazar": p[3]})
    return {"repo": True, "dal": dal, "takip": takip, "ileri": ileri, "geri": geri,
            "uzak": uzak.strip() or None, "dosyalar": dosyalar, "commitler": commitler}


async def git_fark(cwd: Path | str, yol: str, kos=None) -> dict:
    kos = kos or (lambda args, sure=120: calistir(args, cwd, sure))
    kod, out, _ = await kos(["git", "diff", "HEAD", "--", yol], 30)
    if kod != 0 or not out.strip():
        _, out, _ = await kos(["git", "diff", "--cached", "--", yol], 30)
    if not out.strip():
        # izlenmeyen dosya: tamamı eklenmiş gibi
        _, out, _ = await kos(["git", "diff", "--no-index", "--", "/dev/null", yol], 30)
    return {"fark": out[:400_000]}


async def gh_durum() -> dict:
    if not shutil.which("gh"):
        return {"kurulu": False}
    kod, out, _ = await calistir(["gh", "api", "user", "--jq", ".login"], sure=20)
    return {"kurulu": True, "giris": kod == 0, "kullanici": out.strip() if kod == 0 else None}


# ---------------------------------------------------------------- MCP sunucuları
#
# Ajanların MCP sunucuları her CLI'ın kendi komutuyla eklenip silinir
# (claude mcp add/remove, codex mcp add/remove); liste için Claude'un
# ayar dosyası okunur, Codex'e `codex mcp list --json` sorulur. Ortam
# değişkenlerinin ve başlıkların DEĞERLERİ hiçbir zaman döndürülmez.

MCP_AD = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")


def _mcp_ozet(ad: str, v: dict, kapsam: str) -> dict:
    tur = v.get("type") or ("http" if v.get("url") else "stdio")
    return {"ad": ad, "kapsam": kapsam, "tur": tur, "komut": v.get("command"),
            "argumanlar": [str(a) for a in v.get("args") or []], "url": v.get("url"),
            "ortam": sorted((v.get("env") or {}).keys()), "basliklar": sorted((v.get("headers") or {}).keys())}


def claude_mcp_listesi(cwd: Path | None) -> list[dict]:
    ev = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home())
    dosya = ev / ".claude.json"
    try:
        d = json.loads(dosya.read_text())
    except (OSError, ValueError):
        d = {}
    liste = [_mcp_ozet(a, v, "user") for a, v in (d.get("mcpServers") or {}).items()]
    if cwd:
        proje = (d.get("projects") or {}).get(str(cwd)) or {}
        liste += [_mcp_ozet(a, v, "local") for a, v in (proje.get("mcpServers") or {}).items()]
        try:
            pj = json.loads((cwd / ".mcp.json").read_text())
            liste += [_mcp_ozet(a, v, "project") for a, v in (pj.get("mcpServers") or {}).items()]
        except (OSError, ValueError):
            pass
    return liste


async def codex_mcp_listesi() -> list[dict]:
    kod, out, err = await calistir([shutil.which("codex") or "codex", "mcp", "list", "--json"], sure=60)
    if kod != 0:
        raise RuntimeError(kisa((err or out).strip(), 400) or _t("codex mcp list başarısız"))
    liste = []
    for x in json.loads(out or "[]"):
        t = x.get("transport") or {}
        o = _mcp_ozet(x.get("name", "?"), {"type": t.get("type"), "command": t.get("command"),
                                            "args": t.get("args"), "url": t.get("url"),
                                            "env": t.get("env"), "headers": t.get("http_headers")}, "user")
        o["etkin"] = x.get("enabled", True)
        o["giris"] = x.get("auth_status")
        liste.append(o)
    return liste


async def mcp_islem(op: str, m: dict) -> dict:
    ajan = m.get("ajan")
    if ajan not in ("claude", "codex"):
        raise ValueError(_t("ajan claude ya da codex olmalı"))
    if not shutil.which(ajan):
        raise RuntimeError(_t("{ajan} kurulu değil", ajan=ajan))
    cwd = guvenli_yol(m["cwd"]) if m.get("cwd") else None
    if op == "mcp_liste":
        return {"sunucular": claude_mcp_listesi(cwd) if ajan == "claude" else await codex_mcp_listesi()}
    ad = (m.get("ad") or "").strip()
    if not MCP_AD.match(ad):
        raise ValueError(_t("ad yalnız harf, rakam, - _ . içerebilir"))
    if op == "mcp_sil":
        args = [ajan, "mcp", "remove", ad]
        if ajan == "claude" and m.get("kapsam"):
            args += ["--scope", m["kapsam"]]
        return _sonuc(*await calistir(args, cwd, 60), "silindi")
    if op != "mcp_ekle":
        raise ValueError(_t("bilinmeyen işlem: {op}", op=op))
    url = (m.get("url") or "").strip()
    komut = [str(a) for a in m.get("komut") or [] if str(a).strip()]
    ortam = [f"{k}={v}" for k, v in (m.get("ortam") or {}).items() if re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", k)]
    if bool(url) == bool(komut):
        raise ValueError(_t("ya adres (http) ya da komut ver"))
    if ajan == "claude":
        # -e ve --header çok değer alır: adı yutmasınlar diye addan sonra gelirler.
        args = ["claude", "mcp", "add", "--scope", m.get("kapsam") or "user"]
        if url:
            args += ["--transport", "http", ad, url]
            for k, v in (m.get("basliklar") or {}).items():
                args += ["--header", f"{k}: {v}"]
        else:
            args += [ad]
            for e in ortam:
                args += ["-e", e]
            args += ["--", *komut]
    else:
        args = ["codex", "mcp", "add", ad]
        if url:
            args += ["--url", url]
        else:
            for e in ortam:
                args += ["--env", e]
            args += ["--", *komut]
    return _sonuc(*await calistir(args, cwd, 60), "eklendi")


# ---------------------------------------------------------------- terminal
#
# Uygulamanın Terminal sekmesi: proje klasöründe gerçek bir kabuk (PTY). Çıktı
# olay olarak yayınlanır, son 200 KB'ı yeniden bağlanınca geri verilmek üzere
# tutulur; terminal uygulama kapansa da köprüde yaşamaya devam eder.

class Terminal:
    GECMIS_SINIRI = 200_000

    def __init__(self, k: "Kopru", cwd: Path, sutun: int, satir: int, argv: list[str] | None = None,
                 baslik: str | None = None):
        """[argv] verilirse kabuk yerine o çalışır (ör. sunucuya ssh -tt)."""
        self.k = k
        self.id = uuid.uuid4().hex[:10]
        self.cwd = cwd
        self.baslik = baslik or str(cwd)
        self.canli = True
        self.dinleyiciler: list = []  # her çıktı parçasıyla çağrılır (ajanın bekleyen komutu)
        self.gecmis: deque[str] = deque()
        self._boy = 0
        env = {**os.environ, "TERM": "xterm-256color", "COLORTERM": "truecolor"}
        env.pop("DEBIAN_FRONTEND", None)
        self._cozucu = codecs.getincrementaldecoder("utf-8")(errors="replace")
        self.tty = SanalTTY(argv or yerel_kabuk(), cwd, env, sutun, satir, self._al)

    def ozet(self) -> dict:
        return {"tid": self.id, "cwd": str(self.cwd), "canli": self.canli, "baslik": self.baslik}

    def _al(self, ham: bytes):
        if not ham:
            self._bitti()
            return
        veri = self._cozucu.decode(ham)
        if not veri:
            return
        self.gecmis.append(veri)
        self._boy += len(veri)
        while self._boy > self.GECMIS_SINIRI and len(self.gecmis) > 1:
            self._boy -= len(self.gecmis.popleft())
        self.k.yayinla({"ev": "terminal", "tid": self.id, "veri": veri})
        for f in list(self.dinleyiciler):
            f(veri)

    def _bitti(self):
        if not self.canli:
            return
        self.canli = False
        asyncio.get_running_loop().create_task(self._kapandi_bildir())

    async def _kapandi_bildir(self):
        kod = await self.tty.bekle(1)
        self.k.yayinla({"ev": "terminal", "tid": self.id, "tur": "kapandi", "kod": kod})
        for f in list(self.dinleyiciler):
            f(None)  # kapandı

    def yaz(self, veri: str):
        if self.canli and veri:
            self.tty.yaz(veri.encode())

    def boyut(self, sutun: int, satir: int):
        if self.canli:
            self.tty.boyut(sutun, satir)

    def kapat(self):
        if self.canli:
            self.tty.sinyal(signal.SIGHUP)
            self._bitti()
        self.tty.serbest()


def yerel_kabuk() -> list[str]:
    """Bu makinenin Terminal sekmesinde açılan kabuk: Windows'ta PowerShell (7 varsa o), diğerlerinde giriş kabuğu."""
    if WINDOWS:
        if y := _win_bul("pwsh"):
            return [y, "-NoLogo"]
        return ["powershell.exe", "-NoLogo"]
    return [os.environ.get("SHELL") or shutil.which("bash") or "/bin/sh", "-l"]


# ---------------------------------------------------------------- bulutta derleme
#
# Telefonda Android SDK yok: Flutter APK'sı kullanıcının GitHub Actions'ında
# derlenir (gh ile tetiklenir, izlenir, indirilir), Atölye indirip Android'in
# yükleme ekranını açar. APK her derlemede aynı anahtarla imzalansın diye
# köprü bir kez PKCS12 anahtarı üretir (yedeği ~/.atolye/imza/), deponun
# gizli değişkenlerine koyar; iş akışı derlenen APK'yı apksigner ile imzalar.

DERLEME_AKISI = ".github/workflows/atolye-apk.yml"
IMZA_KLASORU = EV / "imza"

DERLEME_SABLONU = """name: Atölye APK

# Atölye'nin (ya da ajanın) "gh workflow run atolye-apk.yml" ile başlattığı
# derleme: arm64 APK'yı derler, Atölye anahtarıyla imzalar, indirilebilir
# "apk" yapıtı olarak bırakır. Atölye onu indirip telefona kurar.
on:
  workflow_dispatch:

permissions:
  contents: read

concurrency:
  group: atolye-apk-${{ github.ref }}
  cancel-in-progress: true

jobs:
  apk:
    runs-on: ubuntu-latest
    timeout-minutes: 45
    defaults:
      run:
        working-directory: __KLASOR__
    env:
      IMZA_VAR: ${{ secrets.ATOLYE_IMZA_P12 != '' }}
    steps:
      - uses: actions/checkout@v4

      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: "17"

      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true

      - run: flutter pub get

      - name: APK derle (arm64)
        run: flutter build apk --release --target-platform android-arm64

      - name: Atölye anahtarıyla imzala
        if: env.IMZA_VAR == 'true'
        env:
          IMZA: ${{ secrets.ATOLYE_IMZA_P12 }}
          SIFRE: ${{ secrets.ATOLYE_IMZA_SIFRE }}
        run: |
          echo "$IMZA" | base64 -d > "$RUNNER_TEMP/imza.p12"
          BT=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
          "$BT/apksigner" sign --ks "$RUNNER_TEMP/imza.p12" --ks-type PKCS12 \\
            --ks-pass env:SIFRE build/app/outputs/flutter-apk/app-release.apk
          rm -f "$RUNNER_TEMP/imza.p12"

      - uses: actions/upload-artifact@v4
        with:
          name: apk
          path: __KLASOR__/build/app/outputs/flutter-apk/app-release.apk
          retention-days: 7
"""


def flutter_klasoru(cwd: Path) -> str | None:
    """Depoda Flutter uygulamasının klasörü (kök ya da bir alt klasör); yoksa None."""
    adaylar = [cwd / "pubspec.yaml"] + sorted(cwd.glob("*/pubspec.yaml")) + sorted(cwd.glob("*/*/pubspec.yaml"))
    for a in adaylar:
        try:
            if (a.parent / "android").is_dir() and "flutter" in a.read_text(errors="replace"):
                yol = a.parent.relative_to(cwd).as_posix()
                return "." if yol in ("", ".") else yol
        except OSError:
            continue
    return None


async def depo_adi(cwd: Path) -> str | None:
    kod, out, _ = await calistir(["gh", "repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner"], cwd, 30)
    return out.strip() if kod == 0 and out.strip() else None


async def derleme_durum(cwd: Path) -> dict:
    flutter = flutter_klasoru(cwd)
    akis = (cwd / DERLEME_AKISI).is_file()
    d = {"flutter": flutter, "akis": akis, "akis_yolu": DERLEME_AKISI, "calismalar": [], "imza": False}
    if not shutil.which("gh"):
        d["hata"] = _t("GitHub CLI (gh) kurulu değil")
        return d
    depo = await depo_adi(cwd)
    d["depo"] = depo
    if not depo:
        return d
    kod, out, err = await calistir(
        ["gh", "run", "list", "--workflow", Path(DERLEME_AKISI).name, "-L", "8", "--json",
         "databaseId,displayTitle,status,conclusion,createdAt,updatedAt,headBranch,event,url"], cwd, 40)
    if kod == 0:
        d["calismalar"] = json.loads(out or "[]")
    elif akis and "could not find" not in (err + out).lower():
        d["uyari"] = kisa((err or out).strip(), 400)
    kod, out, _ = await calistir(["gh", "secret", "list", "--json", "name", "--jq", ".[].name"], cwd, 30)
    d["imza"] = kod == 0 and "ATOLYE_IMZA_P12" in out.split()
    d["yerel_imza"] = (IMZA_KLASORU / f"{depo.replace('/', '__')}.p12").is_file()
    return d


def derleme_sablonu_yaz(cwd: Path) -> dict:
    klasor = flutter_klasoru(cwd)
    if not klasor:
        raise ValueError(_t("bu depoda Android klasörü olan bir Flutter uygulaması bulunamadı"))
    hedef = cwd / DERLEME_AKISI
    if hedef.exists():
        return {"yol": str(hedef), "vardi": True}
    hedef.parent.mkdir(parents=True, exist_ok=True)
    hedef.write_text(DERLEME_SABLONU.replace("__KLASOR__", klasor))
    return {"yol": str(hedef), "vardi": False}


async def derleme_imza(cwd: Path) -> dict:
    """Depo için kalıcı imza anahtarı: yoksa üret (yedeği ~/.atolye/imza/), GitHub gizlilerine koy."""
    depo = await depo_adi(cwd)
    if not depo:
        raise RuntimeError(_t("depo GitHub'da bulunamadı (gh girişi ve origin gerekli)"))
    if not shutil.which("openssl"):
        raise RuntimeError(_t("openssl komutu yok. Termux'ta: pkg install openssl-tool (ya da openssl)"))
    IMZA_KLASORU.mkdir(parents=True, exist_ok=True)
    os.chmod(IMZA_KLASORU, 0o700)
    ad = depo.replace("/", "__")
    p12, sifre_dosyasi = IMZA_KLASORU / f"{ad}.p12", IMZA_KLASORU / f"{ad}.sifre"
    if not p12.is_file():
        sifre = secrets.token_urlsafe(24)
        with tempfile.TemporaryDirectory() as g:
            anahtar, sertifika = Path(g) / "k.pem", Path(g) / "c.pem"
            _sonuc(*await calistir(["openssl", "req", "-x509", "-newkey", "rsa:3072", "-nodes", "-sha256",
                                     "-days", "10000", "-subj", "/CN=Atolye/O=" + re.sub(r"[^\w.-]", "", depo),
                                     "-keyout", str(anahtar), "-out", str(sertifika)], sure=120))
            _sonuc(*await calistir(["openssl", "pkcs12", "-export", "-inkey", str(anahtar), "-in", str(sertifika),
                                     "-name", "atolye", "-out", str(p12), "-passout", "pass:" + sifre], sure=60))
        sifre_dosyasi.write_text(sifre)
        os.chmod(p12, 0o600)
        os.chmod(sifre_dosyasi, 0o600)
    sifre = sifre_dosyasi.read_text().strip()
    ham = base64.b64encode(p12.read_bytes())
    _sonuc(*await calistir(["gh", "secret", "set", "ATOLYE_IMZA_P12", "--repo", depo], sure=60, girdi=ham))
    _sonuc(*await calistir(["gh", "secret", "set", "ATOLYE_IMZA_SIFRE", "--repo", depo], sure=60,
                           girdi=sifre.encode()))
    return {"yedek": str(p12)}


async def derleme_baslat(cwd: Path) -> dict:
    if not (cwd / DERLEME_AKISI).is_file():
        raise ValueError(_t("önce derleme iş akışını ekle"))
    _, dal, _ = await calistir(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd, 15)
    args = ["gh", "workflow", "run", Path(DERLEME_AKISI).name]
    if dal.strip() and dal.strip() != "HEAD":
        args += ["--ref", dal.strip()]
    kod, out, err = await calistir(args, cwd, 60)
    if kod != 0:
        hata = (err or out).strip()
        if "could not find" in hata.lower() or "not found" in hata.lower():
            hata = _t("iş akışı GitHub'da yok: önce commit edip push et. (") + kisa(hata, 300) + ")"
        raise RuntimeError(hata)
    return {"cikti": (out + err).strip()}


async def derleme_indir(cwd: Path, calisma: int) -> dict:
    hedef = EV / "derlemeler" / str(int(calisma))
    if hedef.exists():
        shutil.rmtree(hedef)
    hedef.mkdir(parents=True)
    _sonuc(*await calistir(["gh", "run", "download", str(int(calisma)), "-n", "apk", "-D", str(hedef)], cwd, 600))
    apkler = sorted(str(a) for a in hedef.rglob("*.apk"))
    if not apkler:
        raise RuntimeError(_t("yapıtta APK yok"))
    return {"apkler": [{"yol": a, "boyut": Path(a).stat().st_size} for a in apkler]}


SSH_ANAHTAR = Path.home() / ".ssh" / "id_ed25519"


def kota_birlestir(onceki: list[dict] | None, yeni: list[dict], tam: bool, simdi_: float) -> list[dict]:
    """Aynı ajanın kotası iki yerden gelir: tur sırasında ajanın olayı (yalnız ana pencereler) ve tam okuma
    (/usage; model başına pencereler de var, yuvarlaması farklı). Biri ötekini ezmesin:
    - olayda ([tam] değil) bulunmayan pencere, sıfırlanmadıysa kalır;
    - bir pencere sıfırlanana dek kullanım azalmaz: 1-2 puanlık geri gidiş yuvarlama farkıdır, eskisi kalır."""
    eski = {w.get("ad"): w for w in onceki or [] if isinstance(w, dict)}
    out = []
    for w in yeni:
        w, e = dict(w), eski.pop(w.get("ad"), None)
        if e:
            es, ys = e.get("sifirlanma") or 0, w.get("sifirlanma") or 0
            if not ys and es > simdi_:
                w["sifirlanma"] = ys = es
            fark = (e.get("kullanim") or 0) - (w.get("kullanim") or 0)
            if es > simdi_ and abs(es - ys) <= 1800 and 0 < fark <= 2:
                w["kullanim"] = e["kullanim"]
        out.append(w)
    if not tam:
        out += [e for e in eski.values() if not e.get("sifirlanma") or e["sifirlanma"] > simdi_]
    return out


def kota_hesabi(ajan: str) -> str | None:
    """Ajanın bu makinede hangi hesapla girdiğinin kısa özeti (hesap bilgisi değil, karması). Aynı hesap birkaç
    makinede açıksa sınır ortaktır: uygulama en son okunanı her yerde gösterir."""
    try:
        if ajan == "claude":
            h = json.loads((Path.home() / ".claude.json").read_text()).get("oauthAccount") or {}
            kimlik = h.get("accountUuid") and f"{h['accountUuid']}/{h.get('organizationUuid')}"
        elif ajan == "codex":
            ev = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
            kimlik = (json.loads((ev / "auth.json").read_text()).get("tokens") or {}).get("account_id")
        else:
            return None
    except (OSError, ValueError, AttributeError):
        return None
    return hashlib.sha256(f"atolye:{ajan}:{kimlik}".encode()).hexdigest()[:16] if kimlik else None


def codex_kota_pencereleri(lim: dict) -> list[dict]:
    pencereler = []
    # Bazı modellerin sınırı ayrıdır (limitId "codex" değil): ana sınırın üstüne yazılmasın, adıyla dursun.
    ayri = lim.get("limitId") not in (None, "", "codex")
    ek = f" · {lim.get('limitName') or lim['limitId']}" if ayri else ""
    for k in ("primary", "secondary"):
        w = lim.get(k)
        if w and w.get("usedPercent") is not None:
            dk = w.get("windowDurationMins") or 0
            pencereler.append({"ad": {300: "5 saat", 10080: "hafta"}.get(dk, f"{dk // 60} saat") + ek,
                               "kullanim": round(w["usedPercent"]), "sifirlanma": w.get("resetsAt")})
    return pencereler


def claude_sifirlanma(satir: str) -> int | None:
    """"resets Dec 17, 8:20pm (Europe/Istanbul)" → epoch saniye (yıl verilmez: geçmişte kalıyorsa gelecek yıl)."""
    e = re.search(r"resets\s+([A-Z][a-z]{2})\s+(\d{1,2}),\s*(\d{1,2})(?::(\d{2}))?\s*([ap]m)\s*(?:\(([^)]+)\))?", satir)
    if not e:
        return None
    import datetime as _dt
    try:
        from zoneinfo import ZoneInfo
        bolge = ZoneInfo(e.group(6)) if e.group(6) else None
    except Exception:  # noqa: BLE001 — bilinmeyen bölge: yerel saat
        bolge = None
    ay = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].index(e.group(1)) + 1
    saat = int(e.group(3)) % 12 + (12 if e.group(5) == "pm" else 0)
    simdi = _dt.datetime.now(bolge)
    for yil in (simdi.year, simdi.year + 1):
        t = _dt.datetime(yil, ay, int(e.group(2)), saat, int(e.group(4) or 0), tzinfo=bolge)
        if t.timestamp() > time.time() - 86400:
            return int(t.timestamp())
    return None


def agy_kota_pencereleri(gruplar: list) -> list[dict]:
    """agy usage --json grupları → kota pencereleri ("5 saat · Gemini", "hafta · Claude/GPT"). 5 saatlik
    pencere adı "5" ile başlar: uygulama kısa sınırı buradan tanır."""
    pencereler = []
    for g in gruplar:
        ad = str(g.get("name") or "")
        kisa_ad = "Gemini" if "gemini" in ad.lower() else "Claude/GPT" if "claude" in ad.lower() else ad
        for b in g.get("buckets") or []:
            kalan = b.get("remaining_fraction")
            if kalan is None:
                continue
            pencere = {"5h": "5 saat", "weekly": "hafta"}.get(b.get("window"), str(b.get("window") or ""))
            sifir = None
            if b.get("reset_time"):
                try:
                    sifir = int(__import__("datetime").datetime.fromisoformat(str(b["reset_time"]).replace("Z", "+00:00")).timestamp())
                except ValueError:
                    pass
            pencereler.append({"ad": f"{pencere} · {kisa_ad}", "kullanim": round((1 - float(kalan)) * 100),
                               "sifirlanma": sifir})
    # grup içinde önce 5 saatlik, sonra haftalık (Claude ve Codex'teki sıra)
    return sorted(pencereler, key=lambda w: (w["ad"].split(" · ")[1], not w["ad"].startswith("5")))


# ---------------------------------------------------------------- kota hasadı
#
# Haftalık kota sıfırlanınca kullanılmayan kısmı boşa gider. "Hasat" görevleri (kuyrukta "yalnız boşa gidecek
# kotayla" işaretli) ancak ajanın bir penceresi yakında sıfırlanacakken ve yeterince boşken başlar. 5 saatlik
# pencere isteğe bağlıdır: onu harcamak haftalık kotadan da yer, haftalık sınırın altında kalınıyorsa açılır.
HASAT_VARSAYILAN = {"hafta_saat": 24, "hafta_bos": 15, "bes_saat": False, "bes_dk": 90, "bes_bos": 40,
                    "hafta_tavan": 75, "haber": True}
HASAT_TAZE_SN = 45 * 60  # kota bundan eskiyse hasat kararı verilmez, önce yeniden okunur


def hasat_ayari() -> dict:
    try:
        d = json.loads((EV / "hasat.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        d = {}
    return {**HASAT_VARSAYILAN, **{k: v for k, v in (d if isinstance(d, dict) else {}).items()
                                   if k in HASAT_VARSAYILAN}}


def hasat_firsati(pencereler: list[dict] | None, ayar: dict, simdi_: float) -> dict | None:
    """Ajanın yakında sıfırlanacak, boşta duran kotası: {pencere, bos (%), kalan (sn), sifirlanma}; yoksa None.
    Dolu (%100) bir pencere varsa iş başlamaz zaten: fırsat yok."""
    pencereler = [w for w in pencereler or [] if isinstance(w, dict)]
    if not pencereler or any((w.get("kullanim") or 0) >= 100 for w in pencereler):
        return None

    def aile(w):  # agy: "hafta · Gemini" → Gemini; Claude/Codex: tek aile
        return str(w.get("ad") or "").partition(" · ")[2]

    def kalan(w):
        s = w.get("sifirlanma")
        return (s - simdi_) if isinstance(s, (int, float)) and s else None

    adaylar = []
    for w in pencereler:
        ad, k, bos = str(w.get("ad") or ""), kalan(w), 100 - (w.get("kullanim") or 0)
        if k is None or k <= 0:
            continue
        if ad.startswith("hafta") and k <= ayar["hafta_saat"] * 3600 and bos >= ayar["hafta_bos"]:
            # aynı ailenin 5 saatlik penceresi neredeyse doluysa şimdi başlamanın anlamı yok
            if all((x.get("kullanim") or 0) < 95 for x in pencereler
                   if str(x.get("ad") or "").startswith("5") and aile(x) == aile(w)):
                adaylar.append((k, w, bos))
        elif (ad.startswith("5") and ayar["bes_saat"] and k <= ayar["bes_dk"] * 60 and bos >= ayar["bes_bos"]
              and all((x.get("kullanim") or 0) < ayar["hafta_tavan"] for x in pencereler
                      if str(x.get("ad") or "").startswith("hafta") and aile(x) == aile(w))):
            adaylar.append((k, w, bos))
    if not adaylar:
        return None
    k, w, bos = min(adaylar, key=lambda a: a[0])
    return {"pencere": w.get("ad"), "bos": bos, "kalan": int(k), "sifirlanma": w.get("sifirlanma")}


def sure_metni(sn: float) -> str:
    sn = max(0, int(sn))
    if sn >= 3600:
        return _t("{s} saat", s=round(sn / 3600)) if sn >= 3 * 3600 else _t("{s} saat {d} dk", s=sn // 3600,
                                                                            d=(sn % 3600) // 60)
    return _t("{d} dk", d=max(1, sn // 60))


def izin_ozeti(izinler: dict) -> str:
    """Codex'in istediği ek izinler (item/permissions/requestApproval), okunur biçimde."""
    parca = []
    if (izinler.get("network") or {}).get("enabled"):
        parca.append(_t("ağ erişimi"))
    fs = izinler.get("fileSystem") or {}
    erisim = {"read": _t("okuma"), "write": _t("yazma"), "deny": _t("engel")}
    for g in fs.get("entries") or []:
        y = g.get("path") or {}
        hedef = y.get("path") or y.get("pattern") or (y.get("value") or {}).get("kind") or "?"
        parca.append(f"{erisim.get(g.get('access'), g.get('access'))}: {hedef}")
    for tur in ("read", "write"):
        for y in fs.get(tur) or []:
            parca.append(f"{erisim[tur]}: {y}")
    return ", ".join(parca) or _t("ek izin")


def _ara_norm(s: str) -> str:
    """Aramada büyük/küçük harf farkı yok; Türkçe i/ı/İ/I aynı sayılır (uzunluk korunur)."""
    return s.replace("İ", "i").replace("I", "i").replace("ı", "i").lower()


# --- Tailscale yolu: kayıtta Tailscale adresi (tailscale_ip ya da tailscale adı) varsa köprü ona ulaşabildiği
# sürece onu kullanır, ulaşamazsa (telefonda Tailscale kapalı gibi) kayıtlı normal adrese düşer. Kullanıcı adres
# seçmez; yol ts_dongusu'nun yoklamasıyla kendiliğinden değişir.
TS_YOL: dict[str, bool] = {}  # sunucu adı → Tailscale adresine şu an ulaşılıyor mu


def ts_hedef(s: dict) -> str | None:
    return s.get("tailscale_ip") or s.get("tailscale") or None


def etkin(s: dict) -> dict:
    """Bağlanırken kullanılacak kayıt: Tailscale yolu açıksa adres/port onunkiyle değişir, atlama kalkar."""
    if not s or s.get("_ts") or not ts_hedef(s) or not TS_YOL.get(s.get("ad")):
        return s
    e = {k: v for k, v in s.items() if k not in ("_atlama", "_atlama_hata", "uzerinden")}
    e.update(host=ts_hedef(s), port=int(s.get("tailscale_port") or 22), _ts=True)
    return e


async def ts_yokla(s: dict, sure: float = 2.5) -> bool:
    """Tailscale adresinin SSH portuna bu cihazdan ulaşılıyor mu; sonucu TS_YOL'a yazar."""
    h = ts_hedef(s)
    ok = False
    if h:
        try:
            _, w = await asyncio.wait_for(asyncio.open_connection(h, int(s.get("tailscale_port") or 22)), sure)
            w.close()
            ok = True
        except (OSError, asyncio.TimeoutError, ValueError):
            ok = False
    TS_YOL[s.get("ad")] = ok
    return ok


def _ssh_adres(s: dict) -> str:
    return f"{s['kullanici']}@{s['host']}" if s.get("kullanici") else s["host"]


def _atlama_secenegi(s: dict) -> list[str]:
    """Sunucuya başka bir sunucu üzerinden (atlama) gidilecekse ProxyCommand seçeneği.
    -J yerine ProxyCommand: aradaki bağlantı da BatchMode ve aynı ayarlarla kurulsun
    (-J komut satırındaki -o seçeneklerini aradaki makineye geçirmez)."""
    a = s.get("_atlama")
    if not a:
        return []
    a = etkin(a)  # aradaki makineye de Tailscale'den gidilebilir
    ara = ["ssh", *_atlama_secenegi(a), "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new",
           "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=30",
           "-W", f"[{s['host']}]:{int(s.get('port') or 22)}" if ":" in s["host"] else f"{s['host']}:{int(s.get('port') or 22)}",
           "-p", str(a.get("port") or 22), _ssh_adres(a)]
    if WINDOWS:  # Windows OpenSSH ProxyCommand'i kabuksuz çalıştırır: tam yol ve Windows tırnaklaması
        ara[0] = _win_bul("ssh") or "ssh"
        return ["-o", "ProxyCommand=" + subprocess.list2cmdline(ara).replace("%", "%%")]
    return ["-o", "ProxyCommand=" + shlex.join(ara).replace("%", "%%")]


def ssh_hedef(s: dict) -> list[str]:
    s = etkin(s)
    if s.get("_atlama_hata"):
        raise RuntimeError(s["_atlama_hata"])
    return ["ssh", "-T", *_atlama_secenegi(s), "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=30",
            "-p", str(s.get("port") or 22), _ssh_adres(s)]


def sunuculari_coz(liste: list[dict]) -> dict[str, dict]:
    """sunucular.json kayıtları; "uzerinden" verilmişse o sunucunun bilgisi `_atlama`
    olarak eklenir (zincir olabilir, döngü ya da eksik kayıt atlanmaz: hata verir)."""
    hepsi = {x["ad"]: dict(x) for x in liste if isinstance(x, dict) and x.get("ad")}
    for x in hepsi.values():
        o = x.pop("tailscale_onceki", None)
        if isinstance(o, dict) and o.get("host"):  # 0.37–0.38: adres Tailscale'inkiyle değiştirilmişti
            x.setdefault("tailscale", x["host"])
            x.setdefault("tailscale_port", x.get("port") or 22)
            x["host"], x["port"] = o["host"], o.get("port") or 22
            if o.get("uzerinden"):
                x["uzerinden"] = o["uzerinden"]

    def coz(ad: str, yol: tuple) -> dict:
        s = hepsi[ad]
        ara = s.get("uzerinden")
        if ara and "_atlama" not in s:
            if ara in yol or ara not in hepsi:
                s["_atlama_hata"] = (_t("{ad}: aradaki sunucu ({ara}) bulunamadı", ad=ad, ara=ara) if ara not in hepsi
                                     else _t("{ad}: sunucular birbirinin üzerinden tanımlanmış (döngü)", ad=ad))
            else:
                s["_atlama"] = coz(ara, yol + (ad,))
        return s
    for ad in list(hepsi):
        coz(ad, ())
    return hepsi


# --- SSH hataları: ssh'nin İngilizce çıktısı anlaşılır bir Türkçe açıklamaya ve
# uygulamanın çözüm sunabileceği bir türe çevrilir.

class AyrintiliHata(RuntimeError):
    """Uygulamaya `hata_ayrinti` ile giden hata: uygulama ayrıntıya göre çözüm sunar."""

    def __init__(self, mesaj: str, ayrinti: dict):
        super().__init__(mesaj)
        self.ayrinti = ayrinti


# Bağlı uygulamalarla sözleşmenin sürümü (sdk/BELGE.md). Eski uygulamaları bozacak bir değişiklikte artar;
# yeni alan ve işlem eklemek bozmaz.
DIS_PROTOKOL = 1


class DisHata(RuntimeError):
    """Bağlı uygulamaya giden hata. [kod] sabittir ve dile göre değişmez: uygulama metne değil ona bakar."""

    def __init__(self, kod: str, mesaj: str):
        super().__init__(mesaj)
        self.kod = kod


def dis_hata_kodu(e: Exception) -> str:
    if isinstance(e, DisHata):
        return e.kod
    if isinstance(e, PermissionError):
        return "islem_kapali"
    return "gecersiz_istek" if isinstance(e, ValueError) else "ajan_hatasi"


def dis_oneri(d: dict) -> dict:
    """Uygulamanın izin isterken kendini tanıtması: istediği ajanlar, önerdiği model, ne için kullandığı.
    Yalnız tanınan alanlar, sınırlı uzunlukta."""
    out = {}
    ajanlar = d.get("ajanlar")
    if isinstance(ajanlar, str):
        ajanlar = ajanlar.split(",")
    if isinstance(ajanlar, list):
        ajanlar = [a for a in (str(x).strip() for x in ajanlar) if a in AJAN_ADLARI][:6]
        if ajanlar:
            out["ajanlar"] = ajanlar
    if (m := str(d.get("model") or "")) and re.fullmatch(r"[\w.:\[\]][\w.:\[\]\-/]{0,79}", m):
        out["model"] = m
    if (e := str(d.get("effort") or "")) and re.fullmatch(r"[a-z]{1,20}", e):
        out["effort"] = e
    if a := " ".join(str(d.get("aciklama") or "").split()):
        out["aciklama"] = a[:200]
    return out


def baglanan_program(port: int) -> str | None:
    """127.0.0.1'e [port]'tan bağlanan programın yolu (Linux, aynı kullanıcı): izin penceresinde uygulamanın
    söylediği adın yanında gösterilir. Bulunamazsa None."""
    try:
        inode = next((p[9] for f in ("/proc/net/tcp", "/proc/net/tcp6") for p in
                      (x.split() for x in Path(f).read_text().splitlines()[1:])
                      if len(p) > 9 and int(p[1].rsplit(":", 1)[1], 16) == port and p[3] == "01"), None)
        if not inode or inode == "0":
            return None
        for fd in Path("/proc").glob("[0-9]*/fd/*"):
            try:
                if os.readlink(fd) == f"socket:[{inode}]":
                    return os.readlink(fd.parent.parent / "exe")
            except OSError:
                continue
    except (OSError, ValueError):
        pass
    return None


class SshHatasi(AyrintiliHata):
    """SSH hatası (tür, sunucu, parmak izleri)."""


SSH_HATALARI = [
    (("REMOTE HOST IDENTIFICATION HAS CHANGED", "Host key verification failed",
      "Host key for", "host key mismatch"), "anahtar_degisti",
     "Sunucunun kimlik anahtarı değişmiş. Sunucu yeniden kurulduysa ya da SSH anahtarları "
     "yenilendiyse bu beklenir; değilse araya biri girmiş olabilir. Parmak izini kontrol edip "
     "yeni anahtara güvenebilirsin."),
    (("Permission denied", "Too many authentication failures"), "yetki",
     "Sunucu bu telefonun SSH anahtarını kabul etmedi. Anahtarı sunucuya gönder."),
    (("Connection refused",), "reddedildi",
     "Sunucu bağlantıyı reddetti: SSH hizmeti kapalı ya da port yanlış."),
    (("Could not resolve hostname", "Name or service not known", "nodename nor servname",
      "Temporary failure in name resolution"), "adres",
     "Sunucu adresi bulunamadı: adı yanlış yazılmış ya da internet yok."),
    (("No route to host", "Network is unreachable"), "ag",
     "Sunucuya ulaşılamıyor: telefonun ağ bağlantısını, VPN'i ya da sunucunun açık olduğunu kontrol et."),
    (("timed out", "Operation timed out", "zaman asimi"), "zaman_asimi",
     "Sunucu yanıt vermedi: kapalı, uykuda ya da başka bir ağda olabilir."),
    (("Connection closed by", "Connection reset", "kex_exchange_identification"), "kapandi",
     "Sunucu bağlantıyı kesti: SSH hizmeti yeniden başlıyor ya da bu adres engellenmiş olabilir."),
]


def ssh_hata_turu(err: str) -> tuple[str, str] | None:
    for arananlar, tur, mesaj in SSH_HATALARI:
        if any(a in err for a in arananlar):
            return tur, _t(mesaj)
    return None


BILINEN_HOSTLAR = Path.home() / ".ssh" / "known_hosts"


def _host_adi(s: dict) -> str:
    port = int(s.get("port") or 22)
    return s["host"] if port == 22 else f"[{s['host']}]:{port}"


_PARMAK = re.compile(r"(SHA256:\S+).*\((\w+)\)\s*$")


async def _parmak(satir: str) -> tuple[str, str] | None:
    """Bir known_hosts/keyscan satırının parmak izi ve anahtar türü."""
    kod, out, _ = await calistir(["ssh-keygen", "-lf", "-"], sure=10, girdi=(satir + "\n").encode())
    m = _PARMAK.search(out.strip()) if kod == 0 else None
    return (m.group(1), m.group(2)) if m else None


async def sunucu_anahtarlari(s: dict) -> list[dict]:
    """Sunucunun şu an sunduğu kimlik anahtarları: [{tur, parmak, satir}]."""
    s = etkin(s)
    tara = ["ssh-keyscan", "-T", "8", "-p", str(s.get("port") or 22), s["host"]]
    if s.get("_atlama"):  # sunucuya yalnız aradaki makine ulaşabilir: taramayı orada yap
        tara = ssh_hedef(s["_atlama"]) + ["--", shlex.join(tara)]
    kod, out, _ = await calistir(tara, sure=30)
    sonuc = []
    for satir in out.splitlines():
        if not satir.strip() or satir.startswith("#"):
            continue
        p = await _parmak(satir)
        if p:
            sonuc.append({"parmak": p[0], "tur": p[1], "satir": satir})
    return sonuc


async def kayitli_parmaklar(s: dict) -> list[dict]:
    """known_hosts'ta bu sunucu için kayıtlı (eski) anahtarların parmak izleri."""
    s = etkin(s)
    if not BILINEN_HOSTLAR.exists():
        return []
    kod, out, _ = await calistir(["ssh-keygen", "-F", _host_adi(s), "-l", "-f", str(BILINEN_HOSTLAR)], sure=10)
    sonuc = []
    for satir in out.splitlines():
        if satir.startswith("#"):
            continue
        # Yeni OpenSSH: "host ED25519 SHA256:…"; eskisi: "256 SHA256:… host (ED25519)"
        m = _PARMAK.search(satir)
        if m:
            sonuc.append({"parmak": m.group(1), "tur": m.group(2)})
        elif m := re.search(r"\s(\S+)\s+(SHA256:\S+)\s*$", satir):
            sonuc.append({"parmak": m.group(2), "tur": m.group(1)})
    return sonuc


async def ssh_hatasi(s: dict, err: str, varsayilan: str) -> Exception:
    """ssh'nin hata çıktısını SshHatasi'na çevirir; tanınmazsa düz hata."""
    s = etkin(s)
    err = (err or "").strip()
    t = ssh_hata_turu(err)
    if not t:
        return RuntimeError(kisa(err, 400) or varsayilan)
    ayrinti = {"tur": t[0], "sunucu": s.get("ad"), "host": s["host"],
               "port": int(s.get("port") or 22), "ham": kisa(err, 1500)}
    mesaj = t[1]
    if s.get("uzerinden"):
        ayrinti["uzerinden"] = s["uzerinden"]
        mesaj += (_t(" Bağlantı {uzerinden} üzerinden kuruluyor; sorun telefonla {uzerinden} arasında da, {uzerinden} ile "
                     "bu sunucu arasında da olabilir.", uzerinden=s['uzerinden']))
    if t[0] == "anahtar_degisti":
        ayrinti["eski"] = await kayitli_parmaklar(s)
        ayrinti["yeni"] = [{"tur": a["tur"], "parmak": a["parmak"]} for a in await sunucu_anahtarlari(s)]
    return SshHatasi(mesaj, ayrinti)


async def anahtara_guven(s: dict, parmak: str) -> dict:
    """Sunucunun yeni kimlik anahtarına güven: kullanıcının gördüğü parmak izi şu an
    sunulanla aynıysa eski kayıt silinir, yenisi known_hosts'a yazılır."""
    anahtarlar = await sunucu_anahtarlari(s)
    uyan = [a for a in anahtarlar if a["parmak"] == parmak]
    if not uyan:
        if not anahtarlar:
            raise RuntimeError(_t("sunucuya ulaşılamadı, anahtar okunamadı"))
        raise RuntimeError(_t("sunucunun anahtarı gösterilenle aynı değil; yeniden dene"))
    bilinen = BILINEN_HOSTLAR
    bilinen.parent.mkdir(mode=0o700, exist_ok=True)
    if bilinen.exists():
        await calistir(["ssh-keygen", "-R", _host_adi(s), "-f", str(bilinen)], sure=10)
        Path(str(bilinen) + ".old").unlink(missing_ok=True)
    with open(bilinen, "a", encoding="utf-8") as f:
        for a in uyan:
            f.write(a["satir"] + "\n")
    return {"tamam": True, "parmak": parmak}


# Giriş kabuğu ~/.local/bin'i PATH'e her zaman koymaz (çoğu dağıtımda yalnız .bashrc
# ekler); claude'un kurulum betiği oraya kurduğu için başa eklenir.
UZAK_PATH = 'export PATH="$HOME/.local/bin:$HOME/bin:$HOME/.opencode/bin:$PATH"; '


def proje_anahtari(sunucu: str | None, uzak_klasor: str | None, cwd: str | Path | None) -> str | None:
    """Proje izinlerinin anahtarı: bu cihazda klasörün tam yolu, uzakta "sunucu:klasör"."""
    if sunucu:
        return f"{sunucu}:{(uzak_klasor or '~').strip() or '~'}"
    if cwd is None:
        return None
    return str(guvenli_yol(cwd))


def uzak_bash(ic: str) -> str:
    """Uzak makinede giriş kabuğuyla (PATH yüklensin) çalışacak komut satırı."""
    return shlex.join(["bash", "-lc", UZAK_PATH + ic])


def uzak_komut(s: dict, klasor: str, args: list[str]) -> list[str]:
    """Uzak makinede giriş kabuğuyla klasöre geçip komutu çalıştır."""
    ic = f"cd {_uzak_hedef(klasor)} && exec {shlex.join(args)}"
    return ssh_hedef(s) + ["--", uzak_bash(ic)]


# ---------------------------------------------------------------- kimlik kanalı
#
# Kimlikler (GitHub, Claude'un uzun ömürlü giriş anahtarı, API anahtarları) yalnız bu köprüde durur; sunuculara
# yazılmaz. Atölye bir sunucuda komut ya da ajan çalıştırırken SSH bir Unix soketi iletir (ssh -R): sunucudaki
# küçük yardımcı (atolye-kimlik) gerektiği an kimliği o soketten ister, kimlik yalnız o işin belleğinde durur.
# SSH ajan iletimi gibi: bağlantı açıkken sunucudaki root soketi kullanabilir, kalıcı bir şey alamaz. Sunucunun
# kendi girişleri (gh, ~/.git-credentials, ~/.claude) varsa önce onlar kullanılır; hiçbirine dokunulmaz.

KIMLIK_DOSYASI = "kimlik.json"
KIMLIK_ANAHTARLARI = ("ANTHROPIC_API_KEY", "OPENAI_API_KEY", "OPENROUTER_API_KEY", "GEMINI_API_KEY",
                      "DEEPSEEK_API_KEY")
KIMLIK_SURUMU = "3"
UZAK_ATOLYE_BIN = '"$HOME/.atolye/bin"'

# Sunucudaki yardımcı: git'in kimlik yardımcısı ("get") ya da adla (gh, claude, env) bir kimlik ister. Soket
# ATOLYE_KIMLIK'te ya da (sunucudaki köprünün ajanları için) /tmp'deki sahibine ait iletilmiş soketlerde aranır.
UZAK_KIMLIK_YARDIMCI = r"""#!/bin/sh
# surum KIMLIK_SURUMU - Atölye kimlik yardımcısı: kimliği bağlı Atölye köprüsünden ister, diske yazmaz.
al() {
  # Windows'taki köprünün soketi .atolye-kw-<anahtar>.sock: istek o anahtarı taşır
  k=""; case "$1" in *.atolye-kw-*) k="${1##*.atolye-kw-}"; k="?k=${k%.sock}";; esac
  if command -v curl >/dev/null 2>&1; then
    curl -fsS --max-time 20 --unix-socket "$1" "http://atolye/$2$k" 2>/dev/null
  else
    python3 -c 'import socket,sys
s=socket.socket(socket.AF_UNIX); s.settimeout(20); s.connect(sys.argv[1])
s.sendall(("GET /"+sys.argv[2]+sys.argv[3]+" HTTP/1.0\r\n\r\n").encode())
d=b"".join(iter(lambda: s.recv(65536), b""))
h,_,b=d.partition(b"\r\n\r\n")
sys.exit(0 if h.split(b" ")[1:2]==[b"200"] and not sys.stdout.buffer.write(b) else 1)' "$1" "$2" "$k" 2>/dev/null
  fi
}
iste() {
  if [ -n "${ATOLYE_KIMLIK:-}" ] && [ -S "$ATOLYE_KIMLIK" ]; then al "$ATOLYE_KIMLIK" "$1"; return; fi
  for s in $(ls -t /tmp/.atolye-k-*.sock /tmp/.atolye-kw-*.sock 2>/dev/null); do
    [ -S "$s" ] && [ -O "$s" ] || continue
    if al "$s" "$1"; then return 0; fi
  done
  return 1
}
case "${1:-}" in
  get)
    h=""; while IFS= read -r l && [ -n "$l" ]; do case "$l" in host=*) h="${l#host=}";; esac; done
    [ "$h" = github.com ] && iste git
    exit 0 ;;
  store|erase) cat >/dev/null; exit 0 ;;
  "") exit 2 ;;
  *) iste "$1" ;;
esac
""".replace("KIMLIK_SURUMU", KIMLIK_SURUMU)

# gh sarmalayıcı: sunucuda gh girişi yoksa jetonu yalnız bu çağrı için ister (GH_TOKEN), sonra asıl gh'yi çalıştırır.
UZAK_GH_SARMAL = r"""#!/bin/sh
# surum KIMLIK_SURUMU - Atölye: gh, sunucuda giriş yoksa bağlı köprünün GitHub kimliğiyle
d="$(cd "$(dirname "$0")" && pwd)"
p="$(printf '%s' "$PATH" | tr ':' '\n' | grep -vx "$d" | paste -sd: -)"
g="$(PATH="$p" command -v gh)" || { echo "gh kurulu değil" >&2; exit 127; }
if [ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ] && ! "$g" auth token -h github.com >/dev/null 2>&1; then
  t="$("$d/atolye-kimlik" gh)" && [ -n "$t" ] && GH_TOKEN="$t" && export GH_TOKEN
fi
exec "$g" "$@"
""".replace("KIMLIK_SURUMU", KIMLIK_SURUMU)


def kimlik_yerel_soket(ad: str, ev: Path = EV) -> Path:
    """Bu köprünün o sunucu için dinlediği soket (aynı yol köprüde ve makineler MCP'sinde hesaplanır)."""
    ad_ = hashlib.sha1(ad.encode()).hexdigest()[:12] + ".sock"
    yol = ev / "kimlik" / ad_
    if len(str(yol)) > 100:  # Unix soket yolu ~108 bayt sınırlı
        yol = Path(tempfile.gettempdir()) / f"atolye-kimlik-{os.getuid()}" / ad_
    return yol


def _uzak_kimlik_kur() -> str:
    """Sunucuda yardımcıyı ~/.atolye/bin'e koyan (sürümü eskiyse yenileyen) kabuk parçası; sır içermez."""
    b = UZAK_ATOLYE_BIN
    return (f'[ "$(sed -n 2p {b}/atolye-kimlik 2>/dev/null | cut -d" " -f3)" = {KIMLIK_SURUMU} ] || '
            f'{{ mkdir -p {b} && printf %s {shlex.quote(UZAK_KIMLIK_YARDIMCI)} > {b}/atolye-kimlik && '
            f'printf %s {shlex.quote(UZAK_GH_SARMAL)} > {b}/gh && chmod 755 {b}/atolye-kimlik {b}/gh; }} 2>/dev/null; '
            f'export PATH={b}:"$PATH" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.https://github.com.helper '
            f'GIT_CONFIG_VALUE_0="!$HOME/.atolye/bin/atolye-kimlik"; ')


# Ajan başlarken: sunucuda Claude girişi yoksa köprünün uzun ömürlü anahtarı, tanımlı olmayan API anahtarları.
UZAK_AJAN_KIMLIGI = (
    'if [ -z "${CLAUDE_CODE_OAUTH_TOKEN:-}${ANTHROPIC_API_KEY:-}" ] && '
    '[ ! -f "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json" ]; then '
    'ATOLYE_T="$(atolye-kimlik claude 2>/dev/null)" && [ -n "$ATOLYE_T" ] && '
    'export CLAUDE_CODE_OAUTH_TOKEN="$ATOLYE_T"; fi; unset ATOLYE_T; '
    'eval "$(atolye-kimlik env 2>/dev/null)"; ')


def kimlik_yerel_tcp(ad: str, ev: Path = EV) -> Path:
    """Windows: Unix soket yok; köprü o sunucu için 127.0.0.1'de dinler, "port anahtar" bu dosyada."""
    return ev / "kimlik" / (hashlib.sha1(ad.encode()).hexdigest()[:12] + ".tcp")


def kimlik_iletimi(s: dict, ev: Path = EV) -> tuple[str, str] | None:
    """ssh -R için (yerel uç, uzak soket yolu); kanal kapalıysa ya da köprü dinlemiyorsa None. Windows'ta yerel
    uç 127.0.0.1:PORT (aynı makinedeki başkaları da bağlanabilir): uzak soketin adı anahtarı taşır, köprü yalnız
    o anahtarla gelen isteğe yanıt verir."""
    if s.get("kimlik") is False:
        return None
    if WINDOWS:
        try:
            port, anahtar = kimlik_yerel_tcp(s.get("ad") or "", ev).read_text(encoding="utf-8").split()
        except (OSError, ValueError):
            return None
        return f"127.0.0.1:{int(port)}", f"/tmp/.atolye-kw-{anahtar}.sock"
    yerel = kimlik_yerel_soket(s.get("ad") or "", ev)
    if not yerel.is_socket():
        return None
    return str(yerel), f"/tmp/.atolye-k-{secrets.token_hex(8)}.sock"


def kimlik_ssh(s: dict, hedef: list[str], ev: Path = EV) -> tuple[list[str], str]:
    """SSH komutuna kimlik kanalı: (-R'li ssh argümanları, uzak komutun önüne gelecek kabuk parçası). Sunucu
    için kanal kapatıldıysa ya da köprü dinlemiyorsa (soket yok) olduğu gibi döner."""
    ilet = kimlik_iletimi(s, ev)
    if not ilet:
        return hedef, ""
    yerel, uzak = ilet
    on = f"export ATOLYE_KIMLIK={uzak}; " + _uzak_kimlik_kur()
    return [hedef[0], "-o", "ExitOnForwardFailure=no", "-R", f"{uzak}:{yerel}", *hedef[1:]], on


def kimlikli_komut(s: dict, klasor: str, args: list[str], ajan: bool = False, ev: Path = EV) -> list[str]:
    """uzak_komut gibi; kimlik kanalıyla. ajan=True: Claude anahtarı ve API anahtarları da (yoksa) verilir."""
    hedef, on = kimlik_ssh(s, ssh_hedef(s), ev)
    if not on:
        return hedef + ["--", uzak_bash(f"cd {_uzak_hedef(klasor)} && exec {shlex.join(args)}")]
    if ajan:
        on += UZAK_AJAN_KIMLIGI
    # exec değil: iş bitince iletilen soket silinsin (sshd onu kendisi silmez).
    return hedef + ["--", uzak_bash(on + f"cd {_uzak_hedef(klasor)} && {shlex.join(args)}; k=$?; "
                                         'rm -f "$ATOLYE_KIMLIK"; exit $k')]


def kimlik_oku(ev: Path = EV) -> dict:
    try:
        d = json.loads((ev / KIMLIK_DOSYASI).read_text())
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def kimlik_yaz(d: dict, ev: Path = EV):
    ev.mkdir(parents=True, exist_ok=True)
    gecici = ev / (KIMLIK_DOSYASI + ".yeni")
    fd = os.open(gecici, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(d, f)
    os.replace(gecici, ev / KIMLIK_DOSYASI)


def kimlik_soketlerini_temizle():
    """/tmp'de bu kullanıcının bayatlamış iletilmiş soketleri (dinleyeni kalmamış: bağlantı reddedilir) silinir."""
    for p in [*Path("/tmp").glob(".atolye-k-*.sock"), *Path("/tmp").glob(".atolye-kw-*.sock")]:
        try:
            if p.lstat().st_uid != os.getuid() or not p.is_socket():
                continue
            with socket.socket(socket.AF_UNIX) as k:
                k.settimeout(3)
                k.connect(str(p))
        except ConnectionRefusedError:
            p.unlink(missing_ok=True)
        except OSError:
            pass


def kimlik_istemcisi(istek: str) -> str | None:
    """Bu makinede (sunucudaki köprüde) çalışan ajan için: iletilmiş bir kimlik soketinden kimlik ister."""
    adaylar = []
    for p in [*Path("/tmp").glob(".atolye-k-*.sock"), *Path("/tmp").glob(".atolye-kw-*.sock")]:
        try:
            st = p.lstat()
        except OSError:
            continue
        if st.st_uid == os.getuid() and p.is_socket():
            adaylar.append((st.st_mtime, p))
    for _, p in sorted(adaylar, reverse=True):
        try:
            with socket.socket(socket.AF_UNIX) as k:
                k.settimeout(10)
                k.connect(str(p))
                ek = f"?k={p.name[len('.atolye-kw-'):-len('.sock')]}" if p.name.startswith(".atolye-kw-") else ""
                k.sendall(f"GET /{istek}{ek} HTTP/1.0\r\n\r\n".encode())
                veri = b"".join(iter(lambda: k.recv(65536), b""))
        except OSError:
            continue
        bas, _, govde = veri.partition(b"\r\n\r\n")
        if bas.split(b" ")[1:2] == [b"200"]:
            return govde.decode(errors="replace")
    return None


def yerel_kimlik_ortami(ajan: str) -> dict[str, str]:
    """Sunucudaki köprünün başlattığı ajana: git/gh yardımcısı her zaman; Claude anahtarı ve API anahtarları
    bu makinede kendi girişi yoksa, bağlı köprü (telefon) kimlik soketini iletiyorsa."""
    # Yalnız bu makine bir sunucu olarak kullanılıyorsa (bağlı bir köprü kimlik iletiyorsa): telefonda ve
    # kendi masaüstünde ajanların PATH'i ve git ayarı değişmez.
    def benim(p: Path) -> bool:
        try:
            return p.lstat().st_uid == os.getuid()
        except OSError:
            return False
    if TERMUX or WINDOWS or not any(benim(p) for p in [*Path("/tmp").glob(".atolye-k-*.sock"),
                                                       *Path("/tmp").glob(".atolye-kw-*.sock")]):
        return {}
    ev_bin = EV / "bin"
    env = {}
    if (ev_bin / "atolye-kimlik").exists():
        env.update({"PATH": f"{ev_bin}:{os.environ.get('PATH', '')}", "GIT_CONFIG_COUNT": "1",
                    "GIT_CONFIG_KEY_0": "credential.https://github.com.helper",
                    "GIT_CONFIG_VALUE_0": f"!{ev_bin / 'atolye-kimlik'}"})
    if ajan == "claude" and not (os.environ.get("CLAUDE_CODE_OAUTH_TOKEN") or os.environ.get("ANTHROPIC_API_KEY")) \
            and not giris_var("claude"):
        if t := (kimlik_istemcisi("claude") or "").strip():
            env["CLAUDE_CODE_OAUTH_TOKEN"] = t
    for satir in (kimlik_istemcisi("env-satir") or "").splitlines():
        k, _, v = satir.partition("=")
        if k in KIMLIK_ANAHTARLARI and v and not os.environ.get(k) and not (
                k == "ANTHROPIC_API_KEY" and "CLAUDE_CODE_OAUTH_TOKEN" in env):
            env[k] = v
    return env


def yerel_kimlik_yardimcisi_kur():
    """Sunucudaki köprü: yardımcıyı ~/.atolye/bin'e koyar (ajanların git/gh'si iletilen kimliği kullanabilsin)."""
    if TERMUX:  # telefon sunucu olarak kullanılmaz
        return
    b = EV / "bin"
    try:
        b.mkdir(parents=True, exist_ok=True)
        for ad, icerik in (("atolye-kimlik", UZAK_KIMLIK_YARDIMCI), ("gh", UZAK_GH_SARMAL)):
            p = b / ad
            if not p.exists() or p.read_text() != icerik:
                p.write_text(icerik)
                p.chmod(0o755)
    except OSError:
        pass


# --- sunucuya ajan kurulumu ve girişi
#
# Ajanlar SSH'li sunucuda çalışır; orada kurulu ve girişli olmaları gerekir. Kurulum root
# istemez: her şey ~/.local/bin'e (Claude ve Antigravity resmi kurulum betikleriyle, Codex
# GitHub sürümünden). Giriş, bu cihazdaki giriş akışının aynısıdır; komut SSH ile sunucuda
# çalışır, adres ve kod uygulamaya gelir.

SUNUCU_AJANLARI = ("claude", "codex", "agy", "opencode")

# Sunucu kurulumunun (ajan ya da Tailscale) en uzun süresi, saniye; aşılınca süreç kapatılır.
SUNUCU_KUR_SURE = 20 * 60

SUNUCU_KUR_BETIK = r"""
set -u
# curl … | bash: curl başarısız olursa (ağ, 404) boru da başarısız sayılsın; yoksa yutulur.
set -o pipefail
export PATH="$HOME/.local/bin:$HOME/bin:$PATH"
adim() { echo "==> $*"; }
tamam() { echo "✓ $*"; }
uyar() { echo "! $*"; }
if ! command -v curl >/dev/null 2>&1; then
  uyar "Sunucuda curl yok. Önce kur: sudo apt install curl (ya da dağıtımın paket yöneticisiyle)."
  exit 1
fi
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64|Linux-amd64) mimari=x86_64 ;;
  Linux-aarch64|Linux-arm64) mimari=aarch64 ;;
  *) uyar "Desteklenmeyen sistem: $(uname -sm). Yalnız Linux x86_64 ve arm64."; exit 1 ;;
esac
mkdir -p "$HOME/.local/bin"
hata=0
# Root gereken adım: root'uz, parolasız sudo ya da uygulamada sorulan parola (ATOLYE_P; kurulum betiklerine geçmez).
P="${ATOLYE_P:-}"; unset ATOLYE_P
kok() {
  if [ "$(id -u)" = 0 ]; then "$@"
  elif sudo -n true 2>/dev/null; then sudo -n "$@"
  elif [ -n "$P" ]; then printf '%s\n' "$P" | LC_ALL=C sudo -S -p "" "$@"
  else echo ATOLYE_PAROLA_GEREK; exit 5; fi
}
# Kurulu ajan nasıl kurulduysa öyle güncellenir: yanına ikinci bir kopya konmaz. 0: güncellendi, 1: güncellenemedi,
# 2: paketle ya da npm ile kurulmamış (aşağıdaki resmi kurulum günceller).
paketle_guncelle() {
  yol="$(command -v "$1" 2>/dev/null)" || return 2
  gercek="$(readlink -f "$yol")"
  case "$gercek" in "$HOME"/*) case "$gercek" in */node_modules/*) ;; *) return 2 ;; esac ;; esac
  case "$gercek" in */node_modules/*)
    case "$1" in claude) npmad=@anthropic-ai/claude-code ;; codex) npmad=@openai/codex ;; opencode) npmad=opencode-ai ;; *) return 2 ;; esac
    command -v npm >/dev/null 2>&1 || return 2
    adim "$1 güncelleniyor (npm)"
    if [ -w "$(npm root -g)" ]; then npm install -g "$npmad@latest" --no-fund --no-audit
    else kok npm install -g "$npmad@latest" --no-fund --no-audit; fi
    return $? ;;
  esac
  if command -v pacman >/dev/null 2>&1 && paket="$(pacman -Qoq "$gercek" 2>/dev/null)"; then
    if ! pacman -Si "$paket" >/dev/null 2>&1; then
      adim "$1 sistem paketi ($paket)"
      echo "Bu paketi LifeOS Mağaza'sı güncelliyor (Mağaza › Güncellemeler); üreticinin kararlı sürümünü izler."
      return 0
    fi
    adim "$1 güncelleniyor (pacman: $paket)"
    kok pacman -Sy --needed --noconfirm "$paket"; return $?
  fi
  if command -v dpkg >/dev/null 2>&1 && paket="$(dpkg -S "$gercek" 2>/dev/null | head -1 | cut -d: -f1)" && [ -n "$paket" ]; then
    adim "$1 güncelleniyor (apt: $paket)"
    kok apt-get update -q && kok env DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade "$paket"; return $?
  fi
  if command -v rpm >/dev/null 2>&1 && paket="$(rpm -qf --qf '%{NAME}' "$gercek" 2>/dev/null)"; then
    adim "$1 güncelleniyor (dnf: $paket)"
    kok dnf upgrade -y "$paket"; return $?
  fi
  return 2
}
for ajan in $ATOLYE_AJANLAR; do
  paketle_guncelle "$ajan" </dev/null; sonuc=$?
  if [ $sonuc = 0 ]; then hash -r; tamam "$ajan $("$ajan" --version 2>/dev/null </dev/null | head -1)"; continue; fi
  if [ $sonuc = 1 ] || [ $sonuc -gt 2 ]; then uyar "$ajan güncellenemedi"; hata=1; continue; fi
  case "$ajan" in
    claude)
      adim "Claude Code kuruluyor (resmi kurulum)"
      if curl -fsSL https://claude.ai/install.sh | bash && command -v claude >/dev/null 2>&1; then
        tamam "Claude Code $(claude --version 2>/dev/null | head -1)"
      else uyar "Claude Code kurulamadı"; hata=1; fi ;;
    codex)
      adim "Codex kuruluyor (GitHub sürümü, $mimari)"
      t="$(mktemp -d)"; ad="codex-$mimari-unknown-linux-musl"
      if curl -fsSL -o "$t/codex.tgz" "https://github.com/openai/codex/releases/latest/download/$ad.tar.gz" \
         && tar xzf "$t/codex.tgz" -C "$t" && [ -f "$t/$ad" ] \
         && install -m 755 "$t/$ad" "$HOME/.local/bin/codex.yeni" \
         && mv -f "$HOME/.local/bin/codex.yeni" "$HOME/.local/bin/codex"; then
        tamam "Codex $("$HOME/.local/bin/codex" --version 2>/dev/null | head -1)"
      else uyar "Codex kurulamadı"; hata=1; fi
      rm -rf "$t" ;;
    agy)
      adim "Antigravity kuruluyor (resmi kurulum)"
      if curl -fsSL https://antigravity.google/cli/install.sh | bash && [ -x "$HOME/.local/bin/agy" ]; then
        tamam "Antigravity $("$HOME/.local/bin/agy" --version 2>/dev/null | head -1)"
      else uyar "Antigravity kurulamadı"; hata=1; fi ;;
    opencode)
      adim "OpenCode kuruluyor (resmi kurulum)"
      if curl -fsSL https://opencode.ai/install | bash -s -- --no-modify-path \
         && [ -x "$HOME/.opencode/bin/opencode" ] && ln -sf "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode"; then
        tamam "OpenCode $("$HOME/.local/bin/opencode" --version 2>/dev/null | head -1)"
      else uyar "OpenCode kurulamadı"; hata=1; fi ;;
  esac
done
exit $hata
"""

def sunucu_kur_komutu(ajanlar: list[str]) -> str:
    """Ajanları kuran ya da güncelleyen komut (sunucuda SSH ile, köprünün makinesinde doğrudan). sudo parolası (varsa)
    stdin'in ilk satırıdır: komut satırında ve kayıtta görünmez."""
    b64 = base64.b64encode(SUNUCU_KUR_BETIK.encode()).decode()
    return (f'IFS= read -r ATOLYE_P; export ATOLYE_P ATOLYE_AJANLAR={shlex.quote(" ".join(ajanlar))}; '
            f'exec bash -c "$(printf %s {b64} | base64 -d)"')


# Ajanların yayımlanan son sürümü (uygulamada "yeni sürüm var"): paket kaydına yalnız paketin adı gider.
AJAN_KAYITLARI = {"claude": "https://registry.npmjs.org/@anthropic-ai/claude-code/latest",
                  "codex": "https://registry.npmjs.org/@openai/codex/latest",
                  "opencode": "https://registry.npmjs.org/opencode-ai/latest"}
CLAUDE_KARARLI = "https://downloads.claude.ai/claude-code-releases/stable"
_SON_SURUMLER: dict = {}  # "zaman", ajan → sürüm


def surum_sayilari(metin: str | None) -> tuple[int, ...] | None:
    e = re.search(r"(\d+)\.(\d+)\.(\d+)", metin or "")
    return tuple(int(x) for x in e.groups()) if e else None


def _son_surumleri_oku() -> dict:
    import urllib.request
    out = {}

    def al(adres: str) -> str:
        with urllib.request.urlopen(adres, timeout=8) as y:
            return y.read(200000).decode()
    for ad, adres in AJAN_KAYITLARI.items():
        try:
            out[ad] = str(json.loads(al(adres))["version"])
        except Exception:  # noqa: BLE001 — ağ yok: sürüm uyarısı da yok
            pass
    # LifeOS'un claude-code paketi üreticinin kararlı kanalını izler: ondan yenisi oraya henüz gelmez
    if not TERMUX and shutil.which("pacman") and shutil.which("claude"):
        r = subprocess.run(["pacman", "-Qoq", os.path.realpath(shutil.which("claude"))], capture_output=True, text=True)
        if r.returncode == 0:
            try:
                out["claude_yerel"] = al(CLAUDE_KARARLI).strip()
            except Exception:  # noqa: BLE001
                out["claude_yerel"] = None
    return out


async def son_surumler() -> dict:
    """Son sürümler (6 saat saklanır); ilk çağrı beklemez, arka planda okunur."""
    if time.monotonic() - _SON_SURUMLER.get("zaman", -1e9) > (6 * 3600 if len(_SON_SURUMLER) > 1 else 300):
        _SON_SURUMLER["zaman"] = time.monotonic()

        async def oku():
            _SON_SURUMLER.update(await asyncio.to_thread(_son_surumleri_oku))
        _SON_SURUMLER["gorev"] = asyncio.create_task(oku())
    return _SON_SURUMLER


def yeni_surum(ajan: str, kurulu: str | None, son: dict, yerel: bool = False) -> str | None:
    """Kurulu olandan yeni sürüm varsa o. Termux'un Codex paketi npm'den geç gelir: orada söylenmez."""
    if yerel and TERMUX and ajan == "codex":
        return None
    aday = son["claude_yerel"] if yerel and ajan == "claude" and "claude_yerel" in son else son.get(ajan)
    k, y = surum_sayilari(kurulu), surum_sayilari(aday)
    return aday if k and y and y > k else None


# Sunucuda hangi araçlar var, hangi ajanlara giriş yapılmış (kimlik dosyası ya da anahtar).
SUNUCU_DENE_BETIK = (
    'echo "ATOLYE_SSHPORT ${SSH_CONNECTION##* }"; '
    "echo ATOLYE_OK; PATH=\"$PATH:$HOME/.opencode/bin\"; command -v claude codex agy opencode git gh lifeos lifeos-folio lifeos_folio; "
    # GitHub: gh girişi ya da (gh yoksa) git'in kimlik deposundaki github.com kaydı
    '{ gh auth token -h github.com >/dev/null 2>&1 || grep -qs "@github.com" "$HOME/.git-credentials"; } '
    '&& echo "ATOLYE_GIRIS github"; '
    'for a in "claude:${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json" '
    '"codex:${CODEX_HOME:-$HOME/.codex}/auth.json" '
    '"agy:$HOME/.config/antigravity/credential-user-scope" '
    '"opencode:${XDG_DATA_HOME:-$HOME/.local/share}/opencode/auth.json"; do '
    '[ -f "${a#*:}" ] && echo "ATOLYE_GIRIS ${a%%:*}"; done; '
    'for a in claude codex agy opencode; do command -v $a >/dev/null 2>&1 && { v="$(timeout 10 $a --version 2>/dev/null </dev/null | head -1)"; echo "ATOLYE_SURUM $a $v"; } & done; wait; '
    '[ -n "${ANTHROPIC_API_KEY:-}${CLAUDE_CODE_OAUTH_TOKEN:-}" ] && echo "ATOLYE_GIRIS claude"; '
    '[ -n "${OPENAI_API_KEY:-}" ] && echo "ATOLYE_GIRIS codex"; '
    '[ -n "${GEMINI_API_KEY:-}" ] && echo "ATOLYE_GIRIS agy"; '
    '[ -n "${ANTHROPIC_API_KEY:-}${OPENAI_API_KEY:-}${OPENROUTER_API_KEY:-}" ] && echo "ATOLYE_GIRIS opencode"; '
    # Tailscale: kurulu mu, bağlı mı (BackendState), makinenin tailnet adı ve adresi
    'if command -v tailscale >/dev/null 2>&1; then j="$(tailscale status --json --peers=false 2>/dev/null)"; export LC_ALL=C; '
    'echo "ATOLYE_TS $(printf %s "$j" | grep -o \'"BackendState": *"[A-Za-z]*"\' | head -1 | sed \'s/.*: *"//; s/"$//\')'
    '|$(printf %s "$j" | grep -o \'"DNSName": *"[^"]*"\' | head -1 | sed \'s/.*: *"//; s/"$//\')'
    '|$(tailscale ip -4 2>/dev/null | head -1)'
    '|$(printf %s "$j" | grep -o \'"KeyExpiry": *"[^"]*"\' | head -1 | sed \'s/.*: *"//; s/"$//\')"; fi; true')


# Sunucuya Tailscale kurup tailnet'e bağlar (root olarak çalışır). `tailscale up` hesap girişi için
# bir adres yazar; köprü onu yakalayıp uygulamaya iletir, giriş tarayıcıda yapılır.
TAILSCALE_BETIK = r"""
# Türkçe yerel ayarda grep/sed'in [A-Za-z] aralığı "Running"i eşleştirmiyor: C yerelinde çalış.
export LC_ALL=C
K="${ATOLYE_KULLANICI:-}"
durum() { tailscale status --json 2>/dev/null | grep -o '"BackendState": *"[A-Za-z]*"' | head -1 | sed 's/.*: *"//; s/"$//'; }
if ! command -v tailscale >/dev/null 2>&1; then
  echo "==> Tailscale kuruluyor"
  # Arch ve türevleri (LifeOS, Manjaro, EndeavourOS…): paket resmi depoda. Tailscale'in betiği
  # yalnız tanıdığı dağıtım adlarında çalışır (ID=lifeos'u tanımaz), o yüzden önce pacman.
  if command -v pacman >/dev/null 2>&1; then pacman -S --noconfirm --needed tailscale
  elif command -v curl >/dev/null 2>&1; then curl -fsSL https://tailscale.com/install.sh | sh
  elif command -v wget >/dev/null 2>&1; then wget -qO- https://tailscale.com/install.sh | sh
  else echo "! curl ya da wget yok"; exit 3; fi
  command -v tailscale >/dev/null 2>&1 || { echo "! Tailscale kurulamadı"; exit 3; }
fi
echo "✓ Tailscale kurulu"
tailscale version 2>/dev/null | head -1
if command -v systemctl >/dev/null 2>&1; then systemctl enable --now tailscaled >/dev/null 2>&1 || true; fi
if [ "$(durum)" = Running ]; then
  echo "✓ Zaten Tailscale ağına bağlı"
else
  echo "==> Tailscale hesabına giriş bekleniyor"
  op=""; if [ -n "$K" ] && [ "$K" != root ]; then op="--operator=$K"; fi
  tailscale up --timeout=15m $op 2>&1 || { echo "! Tailscale'e bağlanılamadı"; exit 4; }
  echo "✓ Tailscale ağına bağlandı"
fi
# tailscale komutları bundan sonra sudo'suz da çalışsın
if [ -n "$K" ] && [ "$K" != root ]; then tailscale set --operator="$K" >/dev/null 2>&1 || true; fi
j="$(tailscale status --json --peers=false 2>/dev/null)"
echo "ATOLYE_TS $(durum)|$(printf %s "$j" | grep -o '"DNSName": *"[^"]*"' | head -1 | sed 's/.*: *"//; s/"$//')|$(tailscale ip -4 2>/dev/null | head -1)|$(printf %s "$j" | grep -o '"KeyExpiry": *"[^"]*"' | head -1 | sed 's/.*: *"//; s/"$//')"
"""


def tailscale_uzak_komut() -> str:
    """Betiği root olarak çalıştıran uzak komut. Parola (varsa) stdin'in ilk satırıdır; komut satırına
    yazılmaz. root ya da parolasız sudo ise parola gerekmez; gerekip verilmediyse ATOLYE_PAROLA_GEREK."""
    b64 = base64.b64encode(TAILSCALE_BETIK.encode()).decode()
    return ('IFS= read -r P; B="$(printf %s ' + b64 + ' | base64 -d)"; U="$(id -un)"; '
            'echo "ATOLYE_SSHPORT ${SSH_CONNECTION##* }"; '
            'if [ "$(id -u)" = 0 ]; then exec bash -c "$B"; fi; '
            'if sudo -n true 2>/dev/null; then exec sudo -n env ATOLYE_KULLANICI="$U" bash -c "$B"; fi; '
            '[ -n "$P" ] || { echo ATOLYE_PAROLA_GEREK; exit 5; }; '
            'printf "%s\\n" "$P" | sudo -S -p "" env ATOLYE_KULLANICI="$U" bash -c "$B"')


def yerel_tailscale_destek() -> bool:
    """Köprünün makinesine Tailscale buradan kurulabilir mi (Linux masaüstü/sunucu; Termux'ta
    telefonun Tailscale uygulaması kullanılır)."""
    return sys.platform.startswith("linux") and not TERMUX


async def yerel_tailscale_durumu() -> dict:
    """Köprünün makinesindeki Tailscale: kurulu mu, bağlı mı, tailnet adı ve adresi."""
    d = {"destek": yerel_tailscale_destek(), "makine": socket.gethostname(), "kurulu": False,
         "bagli": False, "durum": None, "ad": None, "ip": None, "bitis": None}
    yol = shutil.which("tailscale") if d["destek"] else None
    if not yol:
        return d
    d["kurulu"] = True
    kod, out, _ = await calistir([yol, "status", "--json", "--peers=false"], sure=10)
    try:
        j = json.loads(out)
    except ValueError:
        return d
    d["durum"] = j.get("BackendState")
    d["bagli"] = d["durum"] == "Running"
    kendi = j.get("Self") or {}
    d["bitis"] = kendi.get("KeyExpiry") or None
    d["ad"] = (kendi.get("DNSName") or "").rstrip(".") or None
    d["ip"] = next((x for x in (j.get("TailscaleIPs") or kendi.get("TailscaleIPs") or []) if "." in x), None)
    return d


def tailscale_satiri(satir: str) -> dict:
    """"ATOLYE_TS durum|ad|ip|bitis" satırı → {"durum", "ad", "ip", "bitis"} (ad sonundaki nokta olmadan;
    bitis: girişin (anahtarın) sona ereceği an, ISO; süre kapatıldıysa None)."""
    p = (satir.split(" ", 1)[1] if " " in satir else "").split("|")
    p += [""] * (4 - len(p))
    return {"durum": p[0].strip() or None, "ad": p[1].strip().rstrip(".") or None, "ip": p[2].strip() or None,
            "bitis": p[3].strip() or None}


async def sunucu_durumu(s: dict, sure: float = 25) -> tuple[int, str, str, dict]:
    """(kod, out, err, {"araclar": [...], "ajanlar": [{ad, kurulu, giris}]})"""
    kod, out, err = await calistir(ssh_hedef(s) + ["--", uzak_bash(SUNUCU_DENE_BETIK)], sure=sure)
    araclar = [Path(x).name for x in out.split() if x.startswith("/")]
    girisli = {x.split()[1] for x in out.splitlines() if x.startswith("ATOLYE_GIRIS ") and len(x.split()) > 1}
    # OpenCode'un ücretsiz modelleri girişsiz çalışır: kuruluysa kullanılabilir
    surum = {x.split(" ", 2)[1]: x.split(" ", 2)[2] for x in out.splitlines()
             if x.startswith("ATOLYE_SURUM ") and len(x.split(" ", 2)) == 3}
    son = await son_surumler()
    ajanlar = [{"ad": a, "kurulu": a in araclar, "giris": a in girisli or (a == "opencode" and a in araclar),
                "surum": surum.get(a) or None, "yeni_surum": yeni_surum(a, surum.get(a), son)}
               for a in SUNUCU_AJANLARI]
    github = {"kurulu": "gh" in araclar, "giris": "github" in girisli}
    ts = next((tailscale_satiri(x) for x in out.splitlines() if x.startswith("ATOLYE_TS ")), None)
    port = next((x.split()[1] for x in out.splitlines() if x.startswith("ATOLYE_SSHPORT ") and len(x.split()) > 1), "")
    tailscale = {"kurulu": ts is not None, "bagli": bool(ts and ts["durum"] == "Running"),
                 "durum": ts and ts["durum"], "ad": ts and ts["ad"], "ip": ts and ts["ip"],
                 "bitis": ts and ts["bitis"], "port": int(port) if port.isdigit() else None}
    return kod, out, err, {"araclar": araclar, "ajanlar": ajanlar, "github": github, "tailscale": tailscale}


async def uzak_giris_var(s: dict, ajan: str) -> bool:
    try:
        kod, out, _, d = await sunucu_durumu(s, sure=20)
    except Exception:
        return False
    return kod == 0 and any(a["ad"] == ajan and a["giris"] for a in d["ajanlar"])


def _uzak_hedef(klasor: str) -> str:
    if klasor == "~" or klasor.startswith("~/"):  # tırnak içinde ~ açılmaz
        return '"$HOME"' + (shlex.quote(klasor[1:]) if len(klasor) > 1 else "")
    return shlex.quote(klasor)


async def uzak_listele(s: dict, klasor: str, yeni: str | None = None) -> dict:
    """Uzak makinede bir klasörün alt klasörleri (seçici için). [yeni] verilirse
    önce o adla bir alt klasör oluşturulur."""
    klasor = (klasor or "~").strip() or "~"
    ic = f"cd {_uzak_hedef(klasor)} || exit 3; "
    if yeni:
        ad = yeni.strip()
        if not ad or "/" in ad or ad in (".", ".."):
            raise ValueError(_t("geçersiz klasör adı"))
        ic += f"mkdir -p -- {shlex.quote(ad)} && cd -- {shlex.quote(ad)} || exit 4; "
    ic += ('echo "ATOLYE_YOL=$PWD"; [ -d .git ] && echo ATOLYE_GIT; '
           'for d in .[!.]* *; do [ -d "$d" ] && printf "%s\\n" "$d"; done 2>/dev/null')
    kod, out, err = await calistir(ssh_hedef(s) + ["--", shlex.join(["sh", "-c", ic])], sure=25)
    if kod == 3:
        raise RuntimeError(_t("{klasor}: klasör yok ya da açılamıyor", klasor=klasor))
    if kod == 4:
        raise RuntimeError(_t("klasör oluşturulamadı"))
    if "ATOLYE_YOL=" not in out:
        raise await ssh_hatasi(s, err, _t("bağlanılamadı"))
    yol, git, klasorler = "", False, []
    for satir in out.splitlines():
        if satir.startswith("ATOLYE_YOL="):
            yol = satir[len("ATOLYE_YOL="):]
        elif satir == "ATOLYE_GIT":
            git = True
        elif satir and yol:
            klasorler.append(satir)
    klasorler.sort(key=lambda a: (a.startswith("."), a.lower()))
    return {"yol": yol, "git": git, "klasorler": klasorler[:2000]}


# Uzak oturumun dosya paneli: klasör SSH ile gezilir, açılan dosya bu cihazdaki
# önbelleğe indirilir (önizleyiciler yerel dosya okur); düzenleyiciden kaydedilen
# önbellek dosyası sunucuya geri yazılır.
UZAK_ONBELLEK_ADI = ".atolye/uzak"
UZAK_INDIRME_SINIRI = 60 * 1024 * 1024

_UZAK_GEZ_PY = (
    "import os,sys\n"
    "for e in os.scandir('.'):\n"
    "  try:\n"
    "    s=e.stat(); n=e.name.replace('\\t',' ').replace('\\n',' ')\n"
    "    print('d' if e.is_dir() else 'f', s.st_size, s.st_mtime, n, sep='\\t')\n"
    "  except OSError: pass\n"
)


async def uzak_gez(s: dict, klasor: str) -> dict:
    """Uzak klasörün içeriği, yerel `listele` ile aynı biçimde."""
    klasor = (klasor or "~").strip() or "~"
    ic = (f"cd {_uzak_hedef(klasor)} || exit 3; echo \"ATOLYE_YOL=$PWD\"; "
          f"if command -v python3 >/dev/null 2>&1; then python3 -c {shlex.quote(_UZAK_GEZ_PY)}; "
          "else find . -mindepth 1 -maxdepth 1 -printf '%y\\t%s\\t%T@\\t%f\\n' | sed 's/^\\([^d]\\)/f/'; fi")
    kod, out, err = await calistir(ssh_hedef(s) + ["--", shlex.join(["sh", "-c", ic])], sure=30)
    if kod == 3:
        raise RuntimeError(_t("{klasor}: klasör yok ya da açılamıyor", klasor=klasor))
    if "ATOLYE_YOL=" not in out:
        raise await ssh_hatasi(s, err, _t("bağlanılamadı"))
    yol, ogeler = "", []
    for satir in out.splitlines():
        if satir.startswith("ATOLYE_YOL="):
            yol = satir[len("ATOLYE_YOL="):]
            continue
        p = satir.split("\t", 3)
        if len(p) != 4 or not yol:
            continue
        try:
            ogeler.append({"ad": p[3], "yol": posixpath.join(yol, p[3]), "klasor": p[0] == "d",
                           "boyut": int(p[1]), "degisme": float(p[2])})
        except ValueError:
            continue
    ogeler.sort(key=lambda x: (not x["klasor"], x["ad"].lower()))
    return {"yol": yol, "ust": posixpath.dirname(yol) if yol not in ("/", "") else None,
            "ogeler": ogeler[:3000]}


async def uzak_stat(s: dict, yol: str) -> tuple[int, float] | None:
    """Uzak dosyanın boyutu ve değişme zamanı; yoksa None."""
    kod, out, _ = await calistir(ssh_hedef(s) + ["--", f"stat -c '%s %Y' -- {_uzak_hedef(yol)}"], sure=20)
    if kod != 0:
        return None
    try:
        b, m = out.split()
        return int(b), float(m)
    except ValueError:
        return None


def uzak_onbellek_kok() -> Path:
    return KOK / UZAK_ONBELLEK_ADI


def uzak_onbellek_yolu(sunucu: str, yol: str) -> Path:
    """Uzak dosyanın bu cihazdaki önbellek yolu (sunucu/yol yapısıyla)."""
    if not re.match(r"^[\w.\-]+$", sunucu or ""):
        raise ValueError(_t("geçersiz sunucu adı"))
    parca = [x for x in yol.split("/") if x and x != "."]
    if ".." in parca or not parca:
        raise ValueError(_t("geçersiz uzak yol"))
    return guvenli_yol(uzak_onbellek_kok() / sunucu / "/".join(parca))


def uzak_onbellekten(yol: Path) -> tuple[str, str] | None:
    """Önbellekteki dosya hangi sunucunun hangi dosyası? Önbellekte değilse None."""
    try:
        goreli_ = yol.resolve().relative_to(uzak_onbellek_kok().resolve())
    except ValueError:
        return None
    parca = goreli_.parts
    if len(parca) < 2:
        return None
    sunucu, ic = parca[0], "/".join(parca[1:])
    return sunucu, ic if ic.startswith("~") else "/" + ic


async def uzak_indir(s: dict, sunucu: str, yol: str) -> dict:
    """Uzak dosyayı önbelleğe indirir; yerel dosyanın değişme zamanı uzaktakiyle
    aynı yapılır (düzenleyicinin çakışma denetimi bunu kullanır)."""
    st = await uzak_stat(s, yol)
    if st is None:
        raise FileNotFoundError(_t("{yol}: uzak dosya bulunamadı", yol=yol))
    if st[0] > UZAK_INDIRME_SINIRI:
        raise ValueError(_t("dosya önizleme için çok büyük ({st} MB)", st=st[0] // (1024 * 1024)))
    hedef = uzak_onbellek_yolu(sunucu, yol)
    hedef.parent.mkdir(parents=True, exist_ok=True)
    gecici = hedef.with_name(f".{hedef.name}.atolye-indir")
    with open(gecici, "wb") as f:
        p = await asyncio.create_subprocess_exec(
            *ssh_hedef(s), "--", f"cat -- {_uzak_hedef(yol)}",
            stdin=asyncio.subprocess.DEVNULL, stdout=f, stderr=asyncio.subprocess.PIPE)
        try:
            _, err = await asyncio.wait_for(p.communicate(), 600)
        except asyncio.TimeoutError:
            p.kill()
            err = b"zaman asimi"
    if p.returncode != 0:
        gecici.unlink(missing_ok=True)
        raise await ssh_hatasi(s, err.decode(errors="replace"), "indirilemedi")
    os.replace(gecici, hedef)
    os.utime(hedef, (st[1], st[1]))
    return {"yol": str(hedef), "uzak": yol, "boyut": st[0]}


async def uzak_geri_yaz(s: dict, yerel: Path, yol: str, once: float | None, zorla: bool) -> float:
    """Önbellekteki dosyayı sunucuya yazar; uzaktaki dosya okunduktan sonra
    değiştiyse zorlanmadıkça yazmaz. Yeni değişme zamanını döndürür."""
    if once is not None and not zorla:
        st = await uzak_stat(s, yol)
        if st is not None and abs(st[1] - float(once)) > 1:
            raise RuntimeError(_t("degisti: dosya sunucuda sen düzenlerken değişti"))
    kod, _, err = await calistir(ssh_hedef(s) + ["--", f"cat > {_uzak_hedef(yol)}"], sure=300,
                                 girdi=yerel.read_bytes())
    if kod != 0:
        raise await ssh_hatasi(s, err, _t("sunucuya yazılamadı"))
    st = await uzak_stat(s, yol)
    return st[1] if st else time.time()


async def ssh_anahtari_hazirla() -> str:
    """Bu cihazın SSH açık anahtarı; yoksa oluşturulur."""
    if not SSH_ANAHTAR.exists():
        SSH_ANAHTAR.parent.mkdir(mode=0o700, exist_ok=True)
        kod, out, err = await calistir(["ssh-keygen", "-t", "ed25519", "-N", "", "-C",
                                        f"atolye@{socket.gethostname()}", "-f", str(SSH_ANAHTAR)], sure=30)
        if kod != 0:
            raise RuntimeError(err.strip() or out.strip() or _t("anahtar oluşturulamadı"))
    return SSH_ANAHTAR.with_suffix(".pub").read_text().strip()


async def anahtar_gonder(s: dict, parola: str) -> dict:
    """Bu cihazın açık anahtarını sunucunun ~/.ssh/authorized_keys dosyasına ekler (ssh-copy-id gibi).
    Parola bir kez SSH_ASKPASS ile verilir: komut satırında görünmez, hiçbir yere yazılmaz."""
    s = etkin(s)
    pub = await ssh_anahtari_hazirla()
    k = shlex.quote(pub)
    betik = ("umask 077; mkdir -p ~/.ssh && f=~/.ssh/authorized_keys && touch \"$f\" && "
             f"if grep -qxF {k} \"$f\"; then echo ATOLYE_VARDI; else "
             "if [ -s \"$f\" ] && [ -n \"$(tail -c1 \"$f\")\" ]; then echo >> \"$f\"; fi; "
             f"printf '%s\\n' {k} >> \"$f\" && echo ATOLYE_EKLENDI; fi")
    hedef = _ssh_adres(s)
    args = ["ssh", "-T", *_atlama_secenegi(s), "-o", "StrictHostKeyChecking=accept-new", "-o", "ConnectTimeout=15",
            "-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=keyboard-interactive,password",
            "-o", "NumberOfPasswordPrompts=1", "-p", str(s.get("port") or 22), hedef,
            "--", shlex.join(["sh", "-c", betik])]
    fd, yardimci = tempfile.mkstemp(prefix="askpass-", dir=str(EV), suffix=".cmd" if WINDOWS else "")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            if WINDOWS:  # parola echo ile değil Python'la: & | % ^ gibi işaretler cmd'de bozulmasın
                f.write(f'@"{sys.executable}" -c "import os,sys;sys.stdout.write(os.environ[\'ATOLYE_SSH_PAROLA\']'
                        f'+chr(10))"\r\n')
            else:
                f.write('#!/bin/sh\nprintf \'%s\\n\' "$ATOLYE_SSH_PAROLA"\n')
        os.chmod(yardimci, 0o700)
        kod, out, err = await calistir(args, sure=40, ortam={
            "SSH_ASKPASS": yardimci, "SSH_ASKPASS_REQUIRE": "force", "DISPLAY": os.environ.get("DISPLAY", ":0"),
            "ATOLYE_SSH_PAROLA": parola})
    finally:
        try:
            os.unlink(yardimci)
        except OSError:
            pass
    if "ATOLYE_EKLENDI" in out or "ATOLYE_VARDI" in out:
        return {"tamam": True, "vardi": "ATOLYE_VARDI" in out, "anahtar": pub}
    hata = (err or out).strip()
    if "Permission denied" in hata:
        raise RuntimeError(_t("parola kabul edilmedi (ya da sunucuda parolayla giriş kapalı)"))
    raise RuntimeError(kisa(hata, 400) or _t("gönderilemedi (çıkış {kod})", kod=kod))


# --- başka bir makinedeki Atölye köprüsüne bağlanmak (köprü profili)
#
# Uygulama bir sunucu kaydı üzerinden o makinenin köprüsüne bağlanabilir: bu köprü SSH ile köprüyü orada
# hazırlar (yoksa kurar ve başlatır), oranın anahtarını okur ve bir tünel (ssh -L) açar; uygulama tünelin bu
# cihazdaki ucuna bağlanır. Tünel yalnız tünel açabilen ayrı bir anahtarla kurulur (KOPRU_ANAHTAR): karşı
# makinede authorized_keys'e restrict,port-forwarding,permitopen="127.0.0.1:PORT",command="false" ile eklenir;
# telefon kaybolsa bile o anahtarla orada komut çalıştırılamaz, yalnız köprünün portuna tünel açılabilir.

KOPRU_ANAHTAR = EV / "kopru_anahtari"
KOPRU_ANAHTAR_ETIKET = "atolye-kopru@"


def cihaz_adi() -> str:
    """Bu cihazın okunur adı: Android'de model (getprop), başka yerde makine adı."""
    if os.environ.get("ATOLYE_CIHAZ"):
        return os.environ["ATOLYE_CIHAZ"]
    if TERMUX and shutil.which("getprop"):
        try:
            ad = subprocess.run(["getprop", "ro.product.model"], capture_output=True, text=True,
                                timeout=5).stdout.strip()
            if ad:
                return ad
        except (OSError, subprocess.SubprocessError):
            pass
    return socket.gethostname()


async def kopru_anahtari_hazirla() -> str:
    """Tünel anahtarının açık yarısı; yoksa oluşturulur. Etiketi cihazın adını taşır (karşıda listelenir)."""
    if not KOPRU_ANAHTAR.exists():
        EV.mkdir(parents=True, exist_ok=True)
        etiket = KOPRU_ANAHTAR_ETIKET + re.sub(r"[^\w.-]+", "-", cihaz_adi()).strip("-")
        kod, out, err = await calistir(["ssh-keygen", "-t", "ed25519", "-N", "", "-C", etiket,
                                        "-f", str(KOPRU_ANAHTAR)], sure=30)
        if kod != 0:
            raise RuntimeError(err.strip() or out.strip() or _t("tünel anahtarı oluşturulamadı"))
    return KOPRU_ANAHTAR.with_suffix(".pub").read_text().strip()


# Karşı makinede çalışır. Köprü betiği stdin'den gelir. Köprü çalışmıyorsa betiği yerine koyar, websockets'li
# bir Python bulur (yoksa ~/.atolye/venv kurar) ve köprüyü systemd kullanıcı servisi olarak (olmazsa nohup ile)
# başlatır; tünel anahtarını kısıtlı olarak authorized_keys'e ekler; sonunda anahtarı ve makine adını yazar.
UZAK_KOPRU_KURULUM = r"""
set -e
PORT="$1"; PUB="$2"; EVD="${3:-$HOME/.atolye}"; AK="${4:-$HOME/.ssh/authorized_keys}"; SERVIS="${5:-1}"; YENILE="${6:-0}"
mkdir -p "$EVD/kopru"
# Aynı anda iki güncelleme (iki dokunuş, otomatik yeniden deneme) birbirinin dosyasını ezmesin: kilit ve her
# çalıştırmaya ayrı ara dosya.
exec 9>"$EVD/kopru/.guncelleme.kilit"
command -v flock >/dev/null 2>&1 && { flock -w 90 9 || true; }
YENI="$(mktemp "$EVD/kopru/.atolye_kopru.XXXXXX")"
trap 'rm -f "$YENI"' EXIT
cat > "$YENI"
acik() { (ss -tln 2>/dev/null || netstat -tln 2>/dev/null) | grep -q "127.0.0.1:$PORT "; }
YENILENDI=0
# Güncelleme: çalışan köprü durdurulur, aşağıda yenisiyle başlar (servisse servis yeniden başlatılır).
if [ "$YENILE" = 1 ] && acik; then
  if systemctl --user is-active --quiet atolye-kopru.service 2>/dev/null; then
    chmod 644 "$YENI"; mv -f "$YENI" "$EVD/kopru/atolye_kopru.py"
    # Bir ajan çalışıyorsa (derleme, test…) köprü şimdi yeniden başlamaz: işi ve çocuk süreçleri kesilmesin
    # (21.12.2026: güncelleme çalışan derlemelerin ortasında köprüyü yeniden başlattı). Yeni dosya yerinde;
    # köprü işler bitince kendisi yeniden başlar.
    mesgul="$( (curl -s -m 3 "http://127.0.0.1:$PORT/mesgul" || python3 -c "import urllib.request as u;print(u.urlopen('http://127.0.0.1:$PORT/mesgul',timeout=3).read().decode())") 2>/dev/null)"
    case "$mesgul" in
      evet*)
        : > "$EVD/kopru/.yeniden_bekliyor"
        echo ATOLYE_DURUM=ertelendi
        YENILE=ertelendi
        ;;
    esac
  fi
  if [ "$YENILE" = ertelendi ]; then
    YENILENDI=1
  elif systemctl --user is-active --quiet atolye-kopru.service 2>/dev/null; then
    systemctl --user restart atolye-kopru.service
    i=0; while ! acik && [ $i -lt 120 ]; do sleep 0.25; i=$((i+1)); done
    if ! acik; then
      echo ATOLYE_HATA=baslamadi
      journalctl --user -u atolye-kopru.service -n 5 --no-pager 2>/dev/null || true
      exit 3
    fi
    YENILENDI=1
    echo ATOLYE_DURUM=yenilendi
  else
    pkill -f "atolye_kopru.py --port $PORT" 2>/dev/null || true
    i=0; while acik && [ $i -lt 40 ]; do sleep 0.25; i=$((i+1)); done
  fi
fi
if [ "$YENILENDI" = 1 ] || acik; then
  [ "$YENILE" = 1 ] || echo ATOLYE_DURUM=calisiyordu
else
  chmod 644 "$YENI"; mv -f "$YENI" "$EVD/kopru/atolye_kopru.py"
  # Köprü websockets 13+ ister (websockets.asyncio); dağıtımın eski paketi yetmez.
  ws() { "$1" -c 'import websockets.asyncio.server' 2>/dev/null; }
  py=python3
  if ! ws python3; then
    py="$EVD/venv/bin/python"
    if ! ws "$py"; then
      # Yarım kalmış (pip'siz) venv bir sonraki denemeyi de bozar: sıfırdan kurulur.
      [ -x "$EVD/venv/bin/pip" ] || rm -rf "$EVD/venv"
      if ! python3 -m venv "$EVD/venv" >/dev/null 2>&1; then
        rm -rf "$EVD/venv"
        # Debian/Ubuntu venv modülünü ayrı pakette tutar; root (ya da parolasız sudo) ise kurulur.
        sd=""; [ "$(id -u)" = 0 ] || sd="sudo -n"
        if command -v apt-get >/dev/null && { [ -z "$sd" ] || sudo -n true 2>/dev/null; }; then
          pv="python3-venv"; v="$(python3 -c 'import sys;print("%d.%d"%sys.version_info[:2])')" && pv="python$v-venv"
          DEBIAN_FRONTEND=noninteractive $sd apt-get install -y -q "$pv" >/dev/null 2>&1 ||
            { DEBIAN_FRONTEND=noninteractive $sd apt-get update -q >/dev/null 2>&1 &&
              DEBIAN_FRONTEND=noninteractive $sd apt-get install -y -q "$pv" >/dev/null 2>&1; } || true
        fi
        if ! python3 -m venv "$EVD/venv" >/dev/null 2>&1; then
          rm -rf "$EVD/venv"
          echo ATOLYE_HATA=python
          echo "Sunucuda Python sanal ortam modülü yok. Sunucuda şunu çalıştırıp yeniden dene: sudo apt install python3-venv"
          exit 3
        fi
      fi
      pipc="$("$EVD/venv/bin/pip" install -q --upgrade websockets 2>&1)" || true
      if ! ws "$py"; then
        echo ATOLYE_HATA=python
        echo "websockets kurulamadı: $(printf '%s' "$pipc" | tail -3)"
        exit 3
      fi
    fi
  fi
  kok="$HOME/projeler"; [ -d "$HOME/Projeler" ] && kok="$HOME/Projeler"
  if [ "$SERVIS" = 1 ] && command -v systemctl >/dev/null && systemctl --user show-environment >/dev/null 2>&1; then
    mkdir -p "$HOME/.config/systemd/user"
    printf '%s\n' '[Unit]' 'Description=Atölye köprüsü' '' '[Service]' "Environment=ATOLYE_KOK=$kok"       "ExecStart=$py $EVD/kopru/atolye_kopru.py --port $PORT" 'Restart=on-failure' 'RestartSec=5' 'RestartPreventExitStatus=4' 'MemoryHigh=45%' 'MemoryMax=65%' 'OOMScoreAdjust=300' ''       '[Install]' 'WantedBy=default.target' > "$HOME/.config/systemd/user/atolye-kopru.service"
    systemctl --user daemon-reload
    systemctl --user enable --now atolye-kopru.service >/dev/null 2>&1
    loginctl enable-linger "$(id -un)" >/dev/null 2>&1 && echo ATOLYE_LINGER=1 || echo ATOLYE_LINGER=0
    echo ATOLYE_DURUM=servis
  else
    ATOLYE_EV="$EVD" ATOLYE_KOK="$kok" nohup "$py" "$EVD/kopru/atolye_kopru.py" --port "$PORT" >>"$EVD/kopru.log" 2>&1 9>&- &
    echo ATOLYE_DURUM=nohup
  fi
  i=0; while ! acik && [ $i -lt 40 ]; do sleep 0.25; i=$((i+1)); done
  if ! acik; then
    echo ATOLYE_HATA=baslamadi
    if [ -f "$HOME/.config/systemd/user/atolye-kopru.service" ] && systemctl --user is-enabled --quiet atolye-kopru.service 2>/dev/null; then
      # Servis çöküp durmadan yeniden başlamasın; neden ekrana gelsin (kullanıcı günlüğü çoğu sunucuda tutulmaz).
      systemctl --user disable --now atolye-kopru.service >/dev/null 2>&1 || true
      journalctl --user -u atolye-kopru.service -n 5 --no-pager -o cat 2>/dev/null | grep -v '^-- ' || true
      ATOLYE_EV="$EVD" timeout 10 "$py" "$EVD/kopru/atolye_kopru.py" --port "$PORT" 2>&1 | tail -5 || true
    else
      tail -5 "$EVD/kopru.log" 2>/dev/null || true
    fi
    exit 3
  fi
fi
umask 077; f="$AK"; mkdir -p "$(dirname "$f")"; touch "$f"
# restrict tek başına komut çalıştırmayı engellemez: sabit komut (false) her oturumu hemen kapatır, tünel (-N)
# oturum açmadığı için etkilenmez. Eski biçimde (komutsuz) eklenmiş satır yenisiyle değiştirilir.
satir="$(printf 'restrict,port-forwarding,permitopen="127.0.0.1:%s",command="false" %s' "$PORT" "$PUB")"
if ! grep -qxF "$satir" "$f"; then
  grep -vF "$PUB" "$f" > "$f.yeni" || true
  if [ -s "$f.yeni" ] && [ -n "$(tail -c1 "$f.yeni")" ]; then echo >> "$f.yeni"; fi
  printf '%s\n' "$satir" >> "$f.yeni" && cat "$f.yeni" > "$f" && rm -f "$f.yeni"
fi
i=0; while [ ! -s "$EVD/token" ] && [ $i -lt 20 ]; do sleep 0.25; i=$((i+1)); done
echo "ATOLYE_TOKEN=$(cat "$EVD/token")"
echo "ATOLYE_AD=$(hostname)"
"""


async def uzak_kopru_hazirla(s: dict, port: int = 8765, ev: str = "", ak: str = "", servis: bool = True,
                             yenile: bool = False) -> dict:
    """Sunucudaki köprüyü hazırlar (gerekirse kurar ve başlatır), tünel anahtarını kısıtlı ekler;
    {token, ad, durum, linger} döndürür. ev/ak/servis yalnız denemeler için (varsayılan: ~/.atolye,
    ~/.ssh/authorized_keys, systemd servisi). yenile: çalışan köprüyü bu cihazdaki sürümle değiştir."""
    pub = await kopru_anahtari_hazirla()
    betik = Path(__file__).resolve().read_bytes()
    args = [*ssh_hedef(s), "--", shlex.join(["sh", "-c", UZAK_KOPRU_KURULUM, "atolye", str(port), pub, ev, ak,
                                              "1" if servis else "0", "1" if yenile else "0"])]
    kod, out, err = await calistir(args, sure=240, girdi=betik)
    alan = dict(re.findall(r"^ATOLYE_(\w+)=(.*)$", out, re.M))
    if kod != 0 or not alan.get("TOKEN"):
        hata = alan.get("HATA")
        if hata:
            ayrinti = out.split(f"ATOLYE_HATA={hata}", 1)[-1].strip() or err.strip()
            if hata == "python":
                raise RuntimeError(kisa(ayrinti, 400) or _t("sunucuda Python ortamı hazırlanamadı"))
            raise RuntimeError(_t("köprü orada başlatılamadı: ") + (kisa(ayrinti, 400) or _t("sebep okunamadı (köprü hemen kapandı)")))
        raise await ssh_hatasi(s, err or out, _t("köprü orada hazırlanamadı"))
    return {"token": alan["TOKEN"].strip(), "ad": alan.get("AD", "").strip() or s.get("ad"),
            "durum": alan.get("DURUM", ""), "linger": alan.get("LINGER") == "1", "port": port}


# Atölye'yi sunucudan kaldırır: servis, köprü süreçleri, ~/.atolye (köprü, venv, yardımcılar, geçmiş), Atölye'nin
# git kayıtları (refs/atolye/*, turların bilinen depolarında), /tmp'deki kimlik soketleri ve bu cihazın tünel
# anahtarının authorized_keys satırı. Sunucunun kendi girişlerine (~/.claude, ~/.codex, gh) ve kullanıcının SSH
# anahtarına dokunmaz.
UZAK_KOPRU_KALDIR = r"""
set -u
EVD="$HOME/.atolye"; PUB="${1:-}"
if command -v systemctl >/dev/null 2>&1; then
  systemctl --user disable --now atolye-kopru.service >/dev/null 2>&1 || true
fi
rm -f "$HOME/.config/systemd/user/atolye-kopru.service"
command -v systemctl >/dev/null 2>&1 && systemctl --user daemon-reload >/dev/null 2>&1 || true
for p in $(ps -eo pid=,args= | awk -v k="$EVD/kopru/atolye_kopru.py" '$2 ~ /python/ && index($0, k) {print $1}'); do
  kill "$p" 2>/dev/null || true
done
if [ -d "$EVD/turlar" ] && command -v python3 >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
  python3 - "$EVD/turlar" <<'PY' || true
import glob, json, os, subprocess, sys
depolar = set()
for f in glob.glob(os.path.join(sys.argv[1], "*.json")):
    try:
        depolar.update(x["ust"] for x in json.load(open(f)) if isinstance(x, dict) and x.get("ust"))
    except Exception:
        pass
for d in depolar:
    r = subprocess.run(["git", "-C", d, "for-each-ref", "--format=%(refname)", "refs/atolye/"],
                       capture_output=True, text=True)
    for ref in r.stdout.split():
        subprocess.run(["git", "-C", d, "update-ref", "-d", ref], capture_output=True)
PY
fi
rm -rf "$EVD"
for d in "$HOME/projeler" "$HOME/Projeler"; do rmdir "$d" 2>/dev/null || true; done  # yalnız boşsa
find /tmp -maxdepth 1 -name '.atolye-k*-*.sock' -user "$(id -u)" -exec rm -f {} + 2>/dev/null || true
f="$HOME/.ssh/authorized_keys"
if [ -n "$PUB" ] && [ -f "$f" ] && grep -qF "$PUB" "$f"; then
  grep -vF "$PUB" "$f" > "$f.atolye" || true
  cat "$f.atolye" > "$f"; rm -f "$f.atolye"
fi
[ -e "$EVD" ] && { echo "ATOLYE_HATA=$EVD silinemedi"; exit 3; }
echo ATOLYE_TAMAM
"""


async def uzak_kopru_kaldir(s: dict) -> dict:
    pub = KOPRU_ANAHTAR.with_suffix(".pub")
    pub_metin = " ".join(pub.read_text().split()[:2]) if pub.exists() else ""
    kod, out, err = await calistir(ssh_hedef(s) + ["--", shlex.join(["sh", "-c", UZAK_KOPRU_KALDIR, "atolye",
                                                                         pub_metin])], sure=120)
    alan = dict(re.findall(r"^ATOLYE_(\w+)=(.*)$", out, re.M))
    if "ATOLYE_TAMAM" not in out:
        if alan.get("HATA"):
            raise RuntimeError(alan["HATA"])
        raise await ssh_hatasi(s, err or out, _t("Atölye sunucudan kaldırılamadı"))
    return {}


def bos_port() -> int:
    with socket.socket() as k:
        k.bind(("127.0.0.1", 0))
        return k.getsockname()[1]


async def port_acik(port: int) -> bool:
    try:
        _, w = await asyncio.wait_for(asyncio.open_connection("127.0.0.1", port), 1)
        w.close()
        return True
    except (OSError, asyncio.TimeoutError):
        return False


# ---------------------------------------------------------------- Tailscale'den doğrudan bağlantı
#
# Köprü, ayarı açıksa (EV/ts_dinle) kendi Tailscale adresinde de dinler: telefon SSH tüneli kurmadan
# ws://<makine>.<tailnet>.ts.net:PORT ile bağlanır. Tailnet'ten gelen her bağlantının sahibi `tailscale whois`
# ile sorulur; yalnız bu makineyle aynı Tailscale hesabının (etiketsiz) cihazları kabul edilir. Anahtarı
# olmayan cihaz "ts_esles" ile anahtarı alır (kendi telefonun); başka hesabın cihazı hiçbir şey yapamaz.
TS_DINLE_DOSYASI = EV / "ts_dinle"
TS_AGLARI = (ipaddress.ip_network("100.64.0.0/10"), ipaddress.ip_network("fd7a:115c:a1e0::/48"))


def tailnet_adresi(ip: str | None) -> bool:
    try:
        a = ipaddress.ip_address((ip or "").split("%", 1)[0])
    except ValueError:
        return False
    return any(a in ag for ag in TS_AGLARI)


async def tailscale_json(*args: str, sure: float = 10) -> dict | None:
    yol = shutil.which("tailscale")
    if not yol:
        return None
    # Go'nun bayrak ayrıştırıcısı ilk konumsal argümanda durur: --json alt komuttan hemen sonra
    kod, out, _ = await calistir([yol, args[0], "--json", *args[1:]], sure=sure)
    try:
        return json.loads(out) if kod == 0 else None
    except ValueError:
        return None


def tailscale_makineleri(j: dict) -> list[dict]:
    """`tailscale status --json` → bilgisayarlar (telefon ve tabletler dışında), bu makine başta."""
    def makine(d: dict, kendi: bool) -> dict:
        return {"ad": d.get("HostName") or "", "adres": (d.get("DNSName") or "").rstrip(".") or None,
                "ip": next((x for x in d.get("TailscaleIPs") or [] if "." in x), None),
                "os": d.get("OS") or "", "cevrimici": bool(d.get("Online")) or kendi, "kendi": kendi,
                "ts_ssh": bool(d.get("sshHostKeys"))}
    out = [makine(j.get("Self") or {}, True)]
    for d in (j.get("Peer") or {}).values():
        if (d.get("OS") or "").lower() in ("android", "ios", "tvos"):
            continue
        out.append(makine(d, False))
    out[1:] = sorted(out[1:], key=lambda m: (not m["cevrimici"], m["ad"].casefold()))
    return out


def tailscale_ayni_hesap(whois: dict | None, kendi_kullanici) -> bool:
    """whois yanıtı bu makinenin sahibiyle aynı hesabın etiketsiz bir cihazı mı."""
    if not whois or kendi_kullanici in (None, ""):
        return False
    dugum = whois.get("Node") or {}
    if dugum.get("Tags"):
        return False
    return (whois.get("UserProfile") or {}).get("ID") == kendi_kullanici


# Güvenlik duvarı: Linux'ta firewalld açıksa (LifeOS, Fedora…) tailscale0 bir bölgeye atanmamışsa varsayılan
# bölgeye (çoğunlukla public) düşer ve köprünün portu reddedilir; telefon "No route to host" alır. Bölge
# dosyaları herkesçe okunur (firewall-cmd'nin sorguları oturumsuz süreçte polkit'te takılır), kural ise
# sudo ile yalnız Tailscale ağından (100.64.0.0/10) gelenlere açılır.
FIREWALLD_KOK = Path("/etc/firewalld")
FIREWALLD_SISTEM = Path("/usr/lib/firewalld")
TS_DUVAR_KAYNAGI = "100.64.0.0/10"


def _port_kapsar(tanim: str | None, port: int) -> bool:
    a, _, b = (tanim or "").partition("-")
    try:
        return int(a) <= port <= int(b or a)
    except ValueError:
        return False


def firewalld_bolgesi(arayuz: str = "tailscale0", kok: Path = FIREWALLD_KOK) -> str:
    """Arayüzün kalıcı ayardaki bölgesi; atanmamışsa varsayılan bölge."""
    for f in sorted((kok / "zones").glob("*.xml")):
        try:
            if any(i.get("name") == arayuz for i in ET.parse(f).getroot().iter("interface")):
                return f.stem
        except (ET.ParseError, OSError):
            continue
    try:
        m = re.search(r"^\s*DefaultZone\s*=\s*(\S+)", (kok / "firewalld.conf").read_text(), re.M)
    except OSError:
        m = None
    return m.group(1) if m else "public"


def duvar_izinli(xml: str, port: int) -> bool:
    """Bölge tanımı Tailscale'den bu TCP portuna geleni kabul ediyor mu (hedef ACCEPT, port ya da
    kaynağı Tailscale ağını kapsayan/kaynaksız kabul kuralı)."""
    try:
        kok = ET.fromstring(xml)
    except ET.ParseError:
        return False
    if (kok.get("target") or "").upper() == "ACCEPT":
        return True
    if any(x.get("protocol") == "tcp" and _port_kapsar(x.get("port"), port) for x in kok.findall("port")):
        return True
    ts = ipaddress.ip_network(TS_DUVAR_KAYNAGI)
    for k in kok.findall("rule"):
        if k.find("accept") is None or (k.get("family") or "ipv4") != "ipv4":
            continue
        pt = k.find("port")
        if pt is None or pt.get("protocol") != "tcp" or not _port_kapsar(pt.get("port"), port):
            continue
        kaynak = k.find("source")
        if kaynak is None:
            return True
        if kaynak.get("invert") in ("true", "yes"):
            continue
        try:
            if ts.subnet_of(ipaddress.ip_network(kaynak.get("address") or "", strict=False)):
                return True
        except (ValueError, TypeError):
            continue
    return False


def duvar_kurali(port: int) -> str:
    return f"rule family=ipv4 source address={TS_DUVAR_KAYNAGI} port port={int(port)} protocol=tcp accept"


def duvar_durumu(port: int, kok: Path = FIREWALLD_KOK, sistem: Path = FIREWALLD_SISTEM,
                 etkin: bool | None = None) -> dict | None:
    """firewalld açıksa {engelli, bolge, komut}; değilse None."""
    if etkin is None:
        etkin = (sys.platform.startswith("linux") and not TERMUX and bool(shutil.which("firewall-cmd"))
                 and subprocess.run(["systemctl", "is-active", "--quiet", "firewalld"],
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0)
    if not etkin:
        return None
    bolge = firewalld_bolgesi(kok=kok)
    xml = ""
    for d in (kok, sistem):
        try:
            xml = (d / "zones" / f"{bolge}.xml").read_text()
            break
        except OSError:
            continue
    komut = (f"sudo firewall-cmd --permanent --zone={shlex.quote(bolge)} "
             f"--add-rich-rule={shlex.quote(duvar_kurali(port))} && sudo firewall-cmd --reload")
    return {"engelli": not duvar_izinli(xml, port), "bolge": bolge, "komut": komut}


DUVAR_BETIGI = (
    'IFS= read -r P; C=\'firewall-cmd --permanent --zone="$Z" --add-rich-rule="$R" && firewall-cmd --reload\'; '
    'if [ "$(id -u)" = 0 ]; then exec bash -c "$C"; fi; '
    'if sudo -n true 2>/dev/null; then exec sudo -n env Z="$Z" R="$R" bash -c "$C"; fi; '
    '[ -n "$P" ] || { echo ATOLYE_PAROLA_GEREK; exit 5; }; '
    'printf "%s\\n" "$P" | sudo -S -p "" env Z="$Z" R="$R" bash -c "$C"')


# ---------------------------------------------------------------- telefonun adb'si
#
# Telefonda (Termux) android-tools'un adb'si kablosuz hata ayıklamayla telefonun kendisine bağlanır; bu adb
# sunucusu (127.0.0.1:5037) ters SSH tüneliyle kullanıcının seçtiği makineye (ör. ofis köprüsü) açılır. O
# makinedeki ajanlar ADB_SERVER_SOCKET=tcp:127.0.0.1:PORT ile telefonu bağlı bir cihaz gibi kullanır: flutter
# run, logcat, adb install. Tünel kopuk anahtarla (permitopen yalnız -L'yi sınırlar) açılır; makinede yalnız
# 127.0.0.1'den erişilir.
ADB_SUNUCU_PORTU = 5037
ADB_UZAK_PORTLAR = range(15037, 15047)


def adb_cihazlari(cikti: str) -> list[dict]:
    """`adb devices -l` çıktısı → [{seri, durum, model}]."""
    out = []
    for satir in cikti.splitlines()[1:]:
        p = satir.split()
        if len(p) < 2 or p[0].startswith("*"):
            continue
        model = next((x.split(":", 1)[1] for x in p[2:] if x.startswith("model:")), "")
        out.append({"seri": p[0], "durum": p[1], "model": model.replace("_", " ")})
    return out


def adb_baglanti_portlari(cikti: str) -> list[int]:
    """`adb mdns services` çıktısından kablosuz hata ayıklamanın bağlantı portları (_adb-tls-connect)."""
    return [int(m.group(1)) for m in re.finditer(r"_adb-tls-connect\._tcp\.?\s+[\d.]+:(\d+)", cikti)]


ADB_PARCA = 64 * 1024


ADBD_UID = 2000  # Android'de adbd "shell" kullanıcısıyla çalışır


def adb_eslesme_portlari(cikti: str) -> list[int]:
    """`adb mdns services` çıktısından açık eşleştirme penceresinin portları (_adb-tls-pairing)."""
    return [int(m.group(1)) for m in re.finditer(r"_adb-tls-pairing\._tcp\.?\s+[\d.]+:(\d+)", cikti)]


SISTEM_UID = 1000  # eşleştirme penceresinin sunucusu system_server'da çalışır


def adbd_dinleme_portlari(metinler: list[str], haric: set[int] = frozenset(), uid_: int = ADBD_UID) -> list[int]:
    """/proc/net/tcp ve tcp6 içeriğinden adbd'nin (uid 2000) dinlediği portlar: kablosuz hata ayıklamanın
    bağlantı portu; [uid_] SISTEM_UID ise eşleştirme penceresininki. Termux (hedef API 28) bu dosyaları
    okuyabilir. Yalnız her adresten ya da 127.0.0.1'den erişilenler: telefona hep kendi içinden bağlanılır,
    Ayarlar'ın gösterdiği IP (VPN açıkken Tailscale'inki) önemsizdir."""
    out = []
    for metin in metinler:
        for satir in metin.splitlines()[1:]:
            p = satir.split()
            if len(p) < 8 or p[3] != "0A":  # 0A: LISTEN
                continue
            try:
                adres, port_ = p[1].rsplit(":", 1)
                port, uid = int(port_, 16), int(p[7])
            except (ValueError, IndexError):
                continue
            if adres.strip("0") and adres not in ("0100007F", "0000000000000000FFFF00000100007F"):
                continue
            if uid == uid_ and port not in haric and port not in out:
                out.append(port)
    return out


async def acik_yerel_portlar(aralik: range, esz: int = 400, sure: float = 0.4) -> list[int]:
    """127.0.0.1'de bağlantı kabul eden portlar (yedek yol: /proc/net okunamazsa)."""
    sinir = asyncio.Semaphore(esz)
    bulunan: list[int] = []

    async def dene(p: int):
        async with sinir:
            try:
                _, w = await asyncio.wait_for(asyncio.open_connection("127.0.0.1", p), sure)
                w.close()
                bulunan.append(p)
            except (OSError, asyncio.TimeoutError):
                pass
    await asyncio.gather(*(dene(p) for p in aralik))
    return sorted(bulunan)


class AdbKanali:
    """Telefonda: adb sunucusunu (127.0.0.1:5037) Atölye köprülerinin kendi bağlantısıyla bir makineye açar. Telefonun
    köprüsü o makinenin köprüsüne WebSocket'le bağlanır (SSH tünelinin ucundan ya da Tailscale'den doğrudan;
    uygulama o anki adresi verir). Makinedeki köprü 127.0.0.1:PORT'ta dinler, her TCP bağlantısını bu kanaldan
    telefona taşır: {"ac": n} / {"kapat": n} ve ikili çerçeveler (4 bayt akış no + veri). Kanal koparsa (Wi-Fi
    değişti, makine yeniden başladı) kapat() denene dek 5 sn arayla yeniden bağlanır."""

    def __init__(self, host: str, port: int, token: str, cihaz: str):
        self.host, self.hport, self.token, self.cihaz = host, port, token, cihaz
        self.port: int | None = None  # makinedeki adb portu
        self.hata = ""
        self._ws = None
        self._gorev: asyncio.Task | None = None
        self._kapali = False

    @property
    def acik(self) -> bool:
        return self._ws is not None and self.port is not None

    async def _baglan(self):
        from websockets.asyncio.client import connect
        ws = await connect(f"ws://{self.host}:{self.hport}", max_size=64 * 1024 * 1024, open_timeout=10,
                           ping_interval=20, ping_timeout=60)
        await ws.send(json.dumps({"no": 1, "op": "hello", "token": self.token, "abone": False,
                                  "adb_kanal": {"cihaz": self.cihaz}}))
        y = json.loads(await asyncio.wait_for(ws.recv(), 15))
        port = (y.get("sonuc") or {}).get("port")
        if y.get("hata") or not port:
            await ws.close()
            raise RuntimeError(y.get("hata") or _t("makinedeki köprü adb kanalını tanımıyor: köprüyü güncelle"))
        self._ws, self.port, self.hata = ws, int(port), ""

    async def ac(self) -> int:
        await self._baglan()
        self._gorev = asyncio.create_task(self._dongu())
        return self.port

    async def _dongu(self):
        while not self._kapali:
            try:
                if self._ws is None:
                    await self._baglan()
                await self._tasi(self._ws)
            except Exception as e:
                self.hata = kisa(str(e) or type(e).__name__, 200)
            self._ws, self.port = None, None
            if not self._kapali:
                await asyncio.sleep(5)

    async def _tasi(self, ws):
        akislar: dict[int, asyncio.StreamWriter] = {}

        async def pompala(no: int, okuyucu: asyncio.StreamReader):
            try:
                while veri := await okuyucu.read(ADB_PARCA):
                    await ws.send(struct.pack(">I", no) + veri)
            except (ConnectionClosed, OSError):
                pass
            finally:
                if akislar.pop(no, None) is not None:
                    with contextlib.suppress(ConnectionClosed):
                        await ws.send(json.dumps({"kapat": no}))

        async def ac(no: int):
            try:
                okuyucu, yazici = await asyncio.open_connection("127.0.0.1", ADB_SUNUCU_PORTU)
            except OSError:
                with contextlib.suppress(ConnectionClosed):
                    await ws.send(json.dumps({"kapat": no}))
                return
            akislar[no] = yazici
            asyncio.create_task(pompala(no, okuyucu))

        try:
            async for m in ws:
                if isinstance(m, bytes):
                    if len(m) >= 4 and (w := akislar.get(struct.unpack(">I", m[:4])[0])):
                        w.write(m[4:])
                        await w.drain()
                    continue
                j = json.loads(m)
                if "ac" in j:
                    await ac(int(j["ac"]))
                elif "kapat" in j and (w := akislar.pop(int(j["kapat"]), None)):
                    w.close()
        finally:
            for w in akislar.values():
                w.close()

    async def kapat(self):
        self._kapali = True
        if self._ws is not None:
            with contextlib.suppress(Exception):
                await self._ws.close()
        if self._gorev:
            self._gorev.cancel()
        self._ws, self.port = None, None


class Tunel:
    """Bir sunucudaki köprüye tünel (ssh -N -L): kapanırsa yeniden açılır, kapat() denene dek."""

    def __init__(self, s: dict, uzak_port: int):
        self.s = s
        self.uzak_port = uzak_port
        self.yerel_port = bos_port()
        self.surec: asyncio.subprocess.Process | None = None
        self.son_hata = ""
        self._gorev: asyncio.Task | None = None
        self._kapali = False
        self.yol_ts = False

    def _args(self) -> list[str]:
        s = etkin(self.s)
        self.yol_ts = bool(s.get("_ts"))
        # Kimlik kanalı: sunucudaki köprünün ajanları git/gh ve (girişleri yoksa) Claude anahtarını bu köprüden
        # alır. Sunucu soket iletimine izin vermezse tünel yine açılır (ExitOnForwardFailure=no; -L'yi ac()
        # bağlantıyla doğrular).
        ilet = kimlik_iletimi(s)
        kimlik = ["-R", f"{ilet[1]}:{ilet[0]}"] if ilet else []
        return ["ssh", "-N", *_atlama_secenegi(s), "-i", str(KOPRU_ANAHTAR), "-o", "IdentitiesOnly=yes",
                "-o", "BatchMode=yes", "-o", f"ExitOnForwardFailure={'no' if kimlik else 'yes'}", *kimlik,
                "-o", "StrictHostKeyChecking=accept-new",
                "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
                "-L", f"127.0.0.1:{self.yerel_port}:127.0.0.1:{self.uzak_port}",
                "-p", str(s.get("port") or 22), _ssh_adres(s)]

    async def ac(self):
        """İlk bağlantı: tünel hazır olana dek bekler; olmazsa SSH hatasını fırlatır."""
        self.surec = await asyncio.create_subprocess_exec(*self._args(), stdin=asyncio.subprocess.DEVNULL,
                                                          stdout=asyncio.subprocess.DEVNULL,
                                                          stderr=asyncio.subprocess.PIPE)
        for _ in range(60):
            if await port_acik(self.yerel_port):
                self._gorev = asyncio.create_task(self._izle())
                return
            if self.surec.returncode is not None:
                break
            await asyncio.sleep(0.25)
        err = (await self.surec.stderr.read()).decode(errors="replace") if self.surec.stderr else ""
        if self.surec.returncode is None:
            self.surec.kill()
        raise await ssh_hatasi(self.s, err, _t("tünel açılamadı"))

    async def _izle(self):
        bekle = 2
        while not self._kapali:
            if self.surec:
                err = await self.surec.stderr.read() if self.surec.stderr else b""
                await self.surec.wait()
                self.son_hata = kisa(err.decode(errors="replace").strip(), 300)
            if self._kapali:
                return
            await asyncio.sleep(bekle)
            bekle = min(bekle * 2, 30)
            try:
                self.surec = await asyncio.create_subprocess_exec(
                    *self._args(), stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.DEVNULL,
                    stderr=asyncio.subprocess.PIPE)
                for _ in range(40):
                    if await port_acik(self.yerel_port):
                        bekle = 2
                        break
                    if self.surec.returncode is not None:
                        break
                    await asyncio.sleep(0.25)
            except OSError as e:
                self.son_hata = str(e)
                self.surec = None

    async def kapat(self):
        self._kapali = True
        if self._gorev:
            self._gorev.cancel()
        if self.surec and self.surec.returncode is None:
            self.surec.terminate()
            try:
                await asyncio.wait_for(self.surec.wait(), 3)
            except asyncio.TimeoutError:
                self.surec.kill()


# ---------------------------------------------------------------- oturum


# ---------------------------------------------------------------- bilgisayardaki Claude sohbetleri
#
# Claude Desktop'un Code sekmesi ve Claude Code (CLI) sohbetlerini ~/.claude/projects/<klasör>/<kimlik>.jsonl'de tutar.
# Atölye bunları listeler, seçileni kendi sohbeti olarak sürdürür: `claude --resume <kimlik> --fork-session` ile bir
# kopya açılır (masaüstündeki sohbet o an açık olsa da iki yazar aynı dosyayı bozmaz). Masaüstü uygulaması kapansa ya
# da ekranına ulaşılamasa da yarım iş telefondan sürer (21.12.2026: Claude Desktop bellekten kapandı).
CLAUDE_PROJELERI = Path.home() / ".claude" / "projects"


def _jsonl_satirlari(yol: Path, bas: int = 0, boy: int = 262144) -> list[dict]:
    konum = 0
    try:
        with open(yol, "rb") as f:
            if bas < 0:
                konum = max(0, yol.stat().st_size + bas)
                f.seek(konum)
            ham = f.read(boy)
    except OSError:
        return []
    satirlar = ham.split(b"\n")
    if konum > 0:
        satirlar = satirlar[1:]  # ortadan okununca yarım kalan ilk satır
    out = []
    for s_ in satirlar:
        try:
            j = json.loads(s_)
        except ValueError:
            continue
        if isinstance(j, dict):
            out.append(j)
    return out


def _claude_ileti_metni(e: dict) -> str | None:
    """Kullanıcının ya da Claude'un düz metni; araç sonucu, sistem notu, iç mesaj değilse."""
    m = e.get("message") or {}
    icerik = m.get("content")
    if isinstance(icerik, str):
        metin = icerik
    elif isinstance(icerik, list):
        if any(isinstance(c, dict) and c.get("type") == "tool_result" for c in icerik):
            return None
        metin = "\n".join(c.get("text") or "" for c in icerik if isinstance(c, dict) and c.get("type") == "text")
    else:
        return None
    metin = metin.strip()
    if not metin or metin.startswith("<") or e.get("isMeta") or e.get("isSidechain"):
        return None
    return metin


def claude_oturum_ozeti(yol: Path) -> dict | None:
    bas = _jsonl_satirlari(yol, 0, 262144)
    son = _jsonl_satirlari(yol, -524288, 524288)
    cwd = next((e.get("cwd") for e in bas + son if e.get("cwd")), None)
    if not cwd:
        return None
    baslik = next((e.get("customTitle") for e in reversed(son) if e.get("type") == "custom-title"
                   and e.get("customTitle")), None) or next(
        (e.get("summary") for e in reversed(son) if e.get("type") == "summary" and e.get("summary")), None)
    if not baslik:
        ilk = next((t for e in bas if e.get("type") == "user" and (t := _claude_ileti_metni(e))), None)
        baslik = " ".join((ilk or Path(cwd).name).split())
    son_ileti = next((t for e in reversed(son) if e.get("type") in ("user", "assistant")
                      and (t := _claude_ileti_metni(e))), "")
    try:
        st = yol.stat()
    except OSError:
        return None
    return {"sid": yol.stem, "cwd": cwd, "baslik": kisa(baslik, 80), "son": kisa(" ".join(son_ileti.split()), 160),
            "nereden": next((e.get("entrypoint") for e in bas if e.get("entrypoint")), None),
            "guncelleme": st.st_mtime, "boyut": st.st_size}


def claude_oturumlari(sinir: int = 40) -> list[dict]:
    """Bu makinedeki Claude Code sohbetleri, en yeni başta (geçici klasörlerdekiler ve boşlar dışında)."""
    try:
        dosyalar = [f for d in CLAUDE_PROJELERI.iterdir() if d.is_dir() and not d.name.startswith("-tmp")
                    for f in d.glob("*.jsonl") if f.stat().st_size > 2048]
    except OSError:
        return []
    out = []
    for f in sorted(dosyalar, key=lambda f: f.stat().st_mtime, reverse=True):
        o = claude_oturum_ozeti(f)
        if o and Path(o["cwd"]).is_dir():
            out.append(o)
        if len(out) >= sinir:
            break
    return out


def claude_son_iletiler(yol: Path, sayi: int = 30) -> list[tuple[str, str]]:
    """Sohbetin son iletileri: [("kullanici" | "ajan", metin)], eskiden yeniye."""
    out = []
    for e in _jsonl_satirlari(yol, -2097152, 2097152):
        if e.get("type") in ("user", "assistant") and (t := _claude_ileti_metni(e)):
            out.append(("kullanici" if e["type"] == "user" else "ajan", t))
    return out[-sayi:]


class Oturum:
    """Bir sohbet: bir ajan, bir çalışma klasörü, CLI'ın kendi oturum kimliği."""

    def __init__(self, kopru: "Kopru", veri: dict):
        self.k = kopru
        self.id: str = veri["id"]
        self.ajan: str = veri["ajan"]
        self.cwd = Path(veri["cwd"])
        self.baslik: str = veri.get("baslik") or self.cwd.name
        self.sid: str | None = veri.get("sid")
        if veri.get("catal"):
            self._catal = True
        if veri.get("kaynak_sid"):
            self.kaynak_sid = veri["kaynak_sid"]
        self.mod: str = veri.get("mod", "otomatik")
        self.model: str | None = veri.get("model")
        self.effort: str | None = veri.get("effort")
        self.sunucu: str | None = veri.get("sunucu")  # uzak sunucu adı (yoksa bu cihaz)
        self.uzak_klasor: str | None = veri.get("uzak_klasor")
        self.asistan: bool = bool(veri.get("asistan"))  # projeden bağımsız Asistan oturumu
        # Yankı modu: Codex konuşur ve yönetir, işi "claude_sor" ile Claude yapar (Asistan hep böyle)
        self.yanki: bool = self.asistan or bool(veri.get("yanki"))
        self.claude_model: str | None = veri.get("claude_model")  # Yankı'daki Claude'un modeli (yoksa opus)
        self.claude_effort: str | None = veri.get("claude_effort")
        # Yankı'da işi yapan: "codex" (Codex kendisi) ya da claude_sor ile "claude", "opencode", "agy"
        self.isci: str = veri.get("isci") if veri.get("isci") in ISCILER else "claude"
        # Yazılı mesajları kim yanıtlar: "codex" (ses ajanının thread'i) ya da "claude" (doğrudan)
        self.yazili: str = veri.get("yazili") or "codex"
        self.yazili_model: str | None = veri.get("yazili_model")
        self.yazili_effort: str | None = veri.get("yazili_effort")
        # Ses açıkken Claude'un durumu sese bildirilsin mi: kapali | onemli | hepsi
        self.durum_notu: str = veri.get("durum_notu") or "onemli"
        self.claude_sid: str | None = veri.get("claude_sid")  # Asistan'ın "Claude'a sor" sohbeti
        self.isci_sidleri: dict[str, str] = veri.get("isci_sidleri") or {}  # OpenCode/agy işçisinin sohbeti
        self.cihaz: str | None = veri.get("cihaz")  # Asistan'ın denetlediği kayıtlı sunucu
        self.cihaz_mcp: dict[str, list[str]] = veri.get("cihaz_mcp") or {}  # ad → o cihazdaki komut
        # Başka bir uygulamanın (ör. Folio) açtığı oturum: o uygulamanın paket adı. Atölye'de görünmez,
        # olayları yalnız o uygulamaya gider.
        self.istemci: str | None = veri.get("istemci")
        # Bağlı uygulamanın ajana verdiği kendi MCP'sinin adı (ör. "folio"): mesajları köprü üzerinden o
        # uygulamaya taşınır (--istemci-mcp).
        self.dis_mcp: str | None = veri.get("dis_mcp")
        # Başka bir oturumun ajanının başlattığı alt oturum: ana oturumun kimliği. Bitince ana oturuma rapor gider.
        self.ana_oturum: str | None = veri.get("ana_oturum")
        # Çapraz inceleme: {"ajan", "model", "effort", "bicim": "oto"|"rapor", "tur"}; yoksa kapalı.
        self.inceleme: dict | None = veri.get("inceleme")
        self.inceleyen: str | None = veri.get("inceleyen")  # bu oturumu inceleyen gizli oturum
        self.incelenen: str | None = veri.get("incelenen")  # inceleyen oturumsa incelediği oturum
        self._inc_sayac = 0  # kullanıcının son mesajından beri yapılan inceleme sayısı
        self._inc_once: asyncio.Future | None = None  # tur başındaki çalışma ağacı (git)
        self._inc_durdu = False
        self._inc_istek = ""  # kullanıcının son isteği (inceleyene bağlam)
        self._inc_son: dict | None = None  # son turun farkı ("İncelet" düğmesi için)
        self._inc_bekleyen: dict | None = None  # düzeltmesi istenen inceleme (döngü kapanışı için)
        # Yazan ajan incelemeyi kendisi istediyse ("incelet" aracı): beklenen rapor ve bu turdaki son sonuç.
        self._inc_arac: asyncio.Future | None = None
        self._inc_arac_son: dict | None = None
        # Plan akışı: bu turda Claude'un ExitPlanMode'la sunduğu plan; incelemesi süren plan; plana geçmeden
        # önceki kip ("Uygula" buna döner).
        self.son_plan: str | None = None
        self._plan_bekleyen: str | None = None
        self.plan_oncesi: str | None = veri.get("plan_oncesi")
        self.son_cevap: str = veri.get("son_cevap") or ""  # ajanın son yanıtı (rapor için)
        self.raporlar: list[str] = veri.get("raporlar") or []  # ana oturum meşgulken bekleyen raporlar
        self.olusturma: float = veri.get("olusturma", simdi())
        self.guncelleme: float = veri.get("guncelleme", self.olusturma)
        # Ajanın son yanıtının başı: oturum listesinde "ne yapıldı" özeti olarak görünür.
        self.son_metin: str = veri.get("son_metin") or ""
        self.durum = "bos"  # bos | calisiyor
        self.surec: asyncio.subprocess.Process | None = None
        self.onaylar: dict[str, dict] = {}  # bekleyen onaylar: rid → olay
        self.hep_izin: set[str] = set()
        self.goruntu: dict[str, float] | None = None
        self.bildirilen: set[str] = set()
        self._okuyucu: asyncio.Task | None = None

    def veri(self) -> dict:
        return {
            "id": self.id, "ajan": self.ajan, "cwd": str(self.cwd), "baslik": self.baslik,
            "sid": self.sid, "mod": self.mod, "model": self.model, "effort": self.effort,
            "olusturma": self.olusturma, "guncelleme": self.guncelleme,
            "sunucu": self.sunucu, "uzak_klasor": self.uzak_klasor,
            "asistan": self.asistan, "yanki": self.yanki, "claude_sid": self.claude_sid,
            "isci_sidleri": self.isci_sidleri,
            "claude_model": self.claude_model, "claude_effort": self.claude_effort, "isci": self.isci,
            "yazili": self.yazili, "yazili_model": self.yazili_model, "yazili_effort": self.yazili_effort,
            "durum_notu": self.durum_notu,
            "cihaz": self.cihaz, "cihaz_mcp": self.cihaz_mcp, "son_metin": self.son_metin,
            "istemci": self.istemci, "dis_mcp": self.dis_mcp, "ana_oturum": self.ana_oturum, "son_cevap": self.son_cevap,
            "raporlar": self.raporlar,
            "inceleme": self.inceleme, "inceleyen": self.inceleyen, "incelenen": self.incelenen,
            "plan_oncesi": self.plan_oncesi,
            # bilgisayardaki bir Claude sohbetinden alındı ve ilk turu henüz çatal olarak açılmadı (--fork-session)
            **({"catal": True} if getattr(self, "_catal", False) else {}),
            **({"kaynak_sid": self.kaynak_sid} if getattr(self, "kaynak_sid", None) else {}),
        }

    def ozet(self) -> dict:
        d = self.veri()
        d.pop("son_cevap", None)
        d.pop("raporlar", None)
        d["durum"] = self.durum
        if getattr(self, "baglam", None):
            d["baglam"] = self.baglam
        altlar = getattr(self, "altlar", None)
        if altlar:  # çalışan alt ajanlar (Claude'un Agent aracı): listede oturumun altında görünür
            d["alt_ajanlar"] = [dict(v, aid=k) for k, v in altlar.items()]
        if self.ana_oturum:
            ana = self.k.oturumlar.get(self.ana_oturum)
            d["ana_baslik"] = ana.baslik if ana else None
        if self.asistan:
            d["goreli"] = f"Asistan · {self.cihaz}" if self.cihaz else "Asistan"
        elif self.sunucu:
            d["goreli"] = f"{self.sunucu}:{self.uzak_klasor}"
        else:
            d["goreli"] = goreli(str(self.cwd), KOK.resolve())
        return d

    # --- olay yayını

    def yay(self, olay: dict, kaydet: bool = True):
        if self.incelenen and olay.get("ev") == "onay" and olay.get("rid"):
            # İnceleyen yalnız okur: sorulan her adım (düzenleme, yazan komut) sessizce reddedilir.
            asyncio.ensure_future(self.onayla(olay["rid"], "red"))
            return
        olay = {"oturum": self.id, "zaman": simdi(), **olay}
        if kaydet:
            self.k.kayda_yaz(self.id, olay)
            if olay.get("ev") == "metin" and (olay.get("metin") or "").strip():
                self.son_metin = kisa(" ".join(olay["metin"].split()), 240)
                self.son_cevap = kisa(olay["metin"].strip(), 6000)
        self.k.yayinla(olay)

    def durum_ver(self, durum: str):
        if self.durum != durum:
            self.durum = durum
            self.yay({"ev": "durum", "durum": durum}, kaydet=False)
            self.k.oturumlari_kaydet()

    # --- dosya değişikliği

    def inceleme_acik(self) -> bool:
        i = self.inceleme or {}
        return (i.get("ajan") in SURUCULER and not self.sunucu and not self.yanki and not self.istemci
                and not self.incelenen and not self.ana_oturum)

    def tur_kaydi_acik(self) -> bool:
        return not (self.sunucu or self.incelenen or self.istemci or self.asistan)

    def _turlar_yolu(self) -> Path:
        return EV / "turlar" / f"{self.id}.json"

    def turlar(self) -> list[dict]:
        try:
            return json.loads(self._turlar_yolu().read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return []

    def _turlari_yaz(self, liste: list[dict]):
        self._turlar_yolu().parent.mkdir(parents=True, exist_ok=True)
        self._turlar_yolu().write_text(json.dumps(liste, ensure_ascii=False), encoding="utf-8")

    def tur_basi(self):
        self._tur_once = None
        if self.tur_kaydi_acik():
            ust = git_kok(self.cwd)
            if ust:  # ajan dosyaya dokunmadan önce: mesaj bundan sonra gider
                self._tur_once = (ust, anlik_goruntu(ust, f"Atölye: {self.baslik} turundan önce"))
        self._tur_bas = time.time()  # turda yapılan commit'ler incelemeye girsin
        self._inc_arac_son = None
        self._inc_durdu = False
        self.son_plan = None
        self._inc_once = asyncio.ensure_future(git_agaci(self.cwd)) if self.inceleme_acik() else None
        if self.sunucu:  # uzak klasör buradan taranamaz
            self.goruntu = None
            return
        self.goruntu = tara(self.cwd)
        self.ciktilar = cikti_tara(self.cwd)
        self.bildirilen = set()

    def dosya(self, yol: str | None, eylem: str = "degisti"):
        if not yol:
            return
        tam = yol if os.path.isabs(yol) else str(self.cwd / yol)
        tam = os.path.normpath(tam)
        if tam in self.bildirilen:
            return
        self.bildirilen.add(tam)
        self.yay({"ev": "dosya", "yol": tam, "goreli": goreli(tam, self.cwd), "eylem": eylem})

    async def ciktilari_gonder(self, yeni: list[tuple[str, int]]):
        """Turda derlenen paketler (APK, deb…) kullanıcıya: teslim klasörüne kopyalanır (sonraki derleme ezmesin),
        sohbete ve sağ paneldeki Çıktılar'a düşer."""
        gonderilen = getattr(self, "gonderilen", set())
        for yol, boyut in yeni:
            if str(Path(yol).resolve()) in gonderilen:
                continue  # ajan kullaniciya_gonder ile zaten verdi: ikinci kart olmasın
            try:
                kaynak = Path(yol)
                tid = uuid.uuid4().hex[:10]
                klasor = EV / "teslim"
                klasor.mkdir(parents=True, exist_ok=True)
                hedef = klasor / f"{tid}-{re.sub(r'[^A-Za-z0-9_.-]', '_', kaynak.name)}"
                await asyncio.to_thread(shutil.copyfile, kaynak, hedef)
                self.yay({"ev": "teslim", "id": tid, "ad": kaynak.name, "boyut": boyut, "aciklama": "",
                          "yol": str(hedef), "apk": kaynak.suffix.lower() == ".apk", "cikis": "derleme",
                          "goreli": goreli(yol, self.cwd)})
            except OSError as e:
                self.yay({"ev": "uyari", "metin": _t("Derleme çıktısı alınamadı ({name}): {e}", name=Path(yol).name, e=e)})

    def tur_sonu(self):
        """Bash ya da Python ile üretilen dosyalar araç olaylarında görünmez: farkı bul."""
        self._turu_kaydet()
        if self.goruntu is None:
            return
        once, sonra = self.goruntu, tara(self.cwd)
        self.goruntu = None
        c_once, self.ciktilar = getattr(self, "ciktilar", None), None
        if c_once is not None:
            yeni = [(y, b) for y, (mt, b) in cikti_tara(self.cwd).items() if c_once.get(y, (None,))[0] != mt]
            if yeni:
                asyncio.ensure_future(self.ciktilari_gonder(sorted(yeni)[:5]))
        for yol, mt in sonra.items():
            if yol not in once:
                self.dosya(yol, "yeni")
            elif once[yol] != mt:
                self.dosya(yol, "degisti")
        for yol in once.keys() - sonra.keys():
            self.dosya(yol, "silindi")

    def _turu_kaydet(self):
        """Turun sonrasının görüntüsü; turda dosya değiştiyse kayıt ve "geri al" için olay."""
        once, self._tur_once = getattr(self, "_tur_once", None), None
        if not once or not once[1]:
            return
        ust, bas = once
        son = anlik_goruntu(ust, f"Atölye: {self.baslik} turundan sonra")
        if not son:
            return
        dosyalar = tur_dosyalari(ust, bas, son)
        if not dosyalar:
            return
        liste = self.turlar()
        no = (liste[-1]["no"] + 1) if liste else 1
        for ek, c in (("once", bas), ("sonra", son)):
            _git(ust, "update-ref", f"refs/atolye/tur/{self.id}/{no}-{ek}", c)
        liste.append({"no": no, "ust": ust, "once": bas, "sonra": son, "zaman": simdi(),
                      "dosyalar": dosyalar[:500], "sayi": len(dosyalar)})
        for eski in liste[:-TUR_SINIRI]:  # en eskiler budanır
            for ek in ("once", "sonra"):
                _git(eski["ust"], "update-ref", "-d", f"refs/atolye/tur/{self.id}/{eski['no']}-{ek}")
        self._turlari_yaz(liste[-TUR_SINIRI:])
        self.yay({"ev": "tur_kaydi", "tur_no": no, "sayi": len(dosyalar),
                  "dosyalar": [goreli(os.path.join(ust, f), self.cwd) for f in dosyalar[:30]]})

    async def tur_geri_al(self, no: int, ileri: bool = False) -> dict:
        """[no]. turun değiştirdiği dosyaları turun öncesine döndürür; [ileri] ise geri almayı geri alır."""
        if self.durum == "calisiyor":
            raise RuntimeError(_t("ajan çalışıyor; tur bitince geri al"))
        liste = self.turlar()
        k = next((x for x in liste if x["no"] == no), None)
        if not k:
            raise ValueError(_t("tur kaydı bulunamadı (en çok son 50 tur saklanır)"))
        ust = k["ust"]
        if ileri:
            if not k.get("yedek"):
                raise ValueError(_t("bu turda geri alınmış bir şey yok"))
            await asyncio.to_thread(dosyalari_dondur, ust, k["yedek"], k["dosyalar"])
            k.pop("yedek", None)
        else:
            yedek = await asyncio.to_thread(anlik_goruntu, ust, f"Atölye: {no}. tur geri alınmadan önce")
            if not yedek:
                raise RuntimeError(_t("geri almadan önce yedek alınamadı; hiçbir şey değişmedi"))
            _git(ust, "update-ref", f"refs/atolye/tur/{self.id}/{no}-yedek", yedek)
            await asyncio.to_thread(dosyalari_dondur, ust, k["once"], k["dosyalar"])
            k["yedek"] = yedek
        self._turlari_yaz(liste)
        self.yay({"ev": "tur_geri_alindi", "tur_no": no, "ileri": ileri, "sayi": k["sayi"]})
        return {"tur_no": no, "sayi": k["sayi"], "geri_alindi": not ileri}

    # --- süreç

    def komut(self, ad: str) -> str:
        """Ajan CLI'ının yolu: bu cihazda tam yol, uzakta yalın ad."""
        return ad if self.sunucu else (shutil.which(ad) or ad)

    async def _baslat(self, args: list[str]):
        env = dict(os.environ)
        env.setdefault("TERM", "dumb")
        env["DEBIAN_FRONTEND"] = "noninteractive"  # ajanın apt/pkg kurulumları soru sormasın
        env["ATOLYE_OTURUM"] = self.id  # süreç grubunun bu oturuma ait olduğu buradan doğrulanır
        if self.sunucu:
            s = self.k.sunucular().get(self.sunucu)
            if not s:
                raise ValueError(_t("sunucu bulunamadı: {sunucu}", sunucu=self.sunucu))
            args = kimlikli_komut(s, self.uzak_klasor or "~", args, ajan=True)
        elif not self.istemci:
            # Bu makine bir sunucuysa ve bağlı köprü kimlik iletiyorsa (git/gh, Claude anahtarı, API anahtarları).
            env.update(await asyncio.to_thread(yerel_kimlik_ortami, self.ajan))
        self.surec = await asyncio.create_subprocess_exec(
            *args, cwd=str(self.cwd), env=env,
            stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
            limit=64 * 1024 * 1024, start_new_session=True,  # kapanırken MCP'leriyle birlikte kapansın
        )
        self._okuyucu = asyncio.create_task(self._oku())
        asyncio.create_task(self._hata_oku(self.surec))

    async def _oku(self):
        surec = self.surec
        assert surec and surec.stdout
        while True:
            satir = await surec.stdout.readline()
            if not satir:
                break
            try:
                olay = json.loads(satir)
            except ValueError:
                continue
            try:
                await self.isle(olay)
            except Exception as e:  # bir olayın bozukluğu oturumu düşürmesin
                self.yay({"ev": "uyari", "metin": _t("olay işlenemedi: {e}", e=e)}, kaydet=False)
        await surec.wait()
        if self.surec is surec:
            self.surec = None
            if self.durum == "calisiyor":
                self.tur_sonu()
                self.yay({"ev": "bitti", "hata": _t("süreç kapandı (çıkış {returncode})", returncode=surec.returncode)})
                self.durum_ver("bos")
            for rid in list(self.onaylar):
                self.onay_kapandi(rid)
            if getattr(self, "ses", False):
                self.ses = False
                self.yay({"ev": "ses", "tur": "kapandi", "neden": _t("süreç kapandı")}, kaydet=False)

    async def _hata_oku(self, surec):
        son = []
        while surec.stderr:
            s = await surec.stderr.readline()
            if not s:
                break
            son = (son + [s.decode(errors="replace").rstrip()])[-20:]
        if surec.returncode not in (0, None) and son:
            metin = "\n".join(son)[-1500:]
            s = self.k.sunucular().get(self.sunucu) if self.sunucu else None
            # ssh'nin kendi hatası (255): anlaşılır açıklama ve çözüm düğmesi için ayrıntı.
            if s and surec.returncode == 127:
                self.yay({"ev": "uyari", "metin": _t("{ajan} {sunucu} sunucusunda kurulu değil. Ayarlar › Sunucular › {sunucu} bölümünden kurabilirsin.", ajan=ajanin_adi(self.ajan), sunucu=self.sunucu),
                          "kur": {"sunucu": self.sunucu, "ajan": self.ajan}})
            elif s and surec.returncode == 255 and ssh_hata_turu(metin):
                h = await ssh_hatasi(s, metin, "")
                self.yay({"ev": "uyari", "metin": str(h), "ssh": h.ayrinti})
            else:
                self.yay({"ev": "uyari", "metin": metin})

    async def yaz(self, nesne: dict):
        if not self.surec or not self.surec.stdin:
            return
        self.surec.stdin.write((json.dumps(nesne, ensure_ascii=False) + "\n").encode())
        await self.surec.stdin.drain()

    async def kapat(self, tam: bool = True):
        """Ajanı kapatır. tam=True (oturum silinince, köprü kapanırken): ajanın başlattığı her şey
        (MCP sunucuları, arka plana atılmış komutlar) birlikte kapanır. tam=False (ayar değişti, aynı
        oturum yeniden açılacak): yalnız ajan kapanır; ajanın arka planda başlattığı geliştirme sunucusu
        gibi süreçler yaşamaya devam eder (stdio MCP'ler girdileri kapanınca kendileri çıkar)."""
        s = self.surec
        self.surec = None
        eski = getattr(self, "_eski_gruplar", [])
        if tam:
            # Ayar değişikliklerinde yaşatılan önceki grupların artıkları da (ör. geliştirme sunucusu).
            self._eski_gruplar = []
            for pid in eski:
                uyeler = _grup_uyeleri(pid, self.id)
                for u in uyeler:
                    _surece_sinyal(u, signal.SIGTERM)
                if uyeler:
                    await asyncio.sleep(0.5)
                    for u in _grup_uyeleri(pid, self.id):
                        _surece_sinyal(u, signal.SIGKILL)
        if not s:
            return
        if tam:
            await grubu_kapat(s)
            return
        self._eski_gruplar = [*eski, s.pid][-20:]
        if s.returncode is None:
            try:
                s.terminate()
                await asyncio.wait_for(s.wait(), 5)
            except (ProcessLookupError, asyncio.TimeoutError):
                try:
                    s.kill()
                except ProcessLookupError:
                    pass

    def onay_kapandi(self, rid: str):
        if self.onaylar.pop(rid, None) is not None:
            self.yay({"ev": "onay_kapandi", "rid": rid})

    # --- köprünün kendi onayları: Atölye'nin araçları (makineler → başka makinedeki MCP'nin değiştiren
    # aracı) çalışmadan önce kullanıcıya sorar. Kart, bildirim, widget ve Yankı'da sesle onay aynı yoldan.

    async def kopru_onayi(self, arac: str, ozet: str, girdi, her_zaman_sor: bool = False) -> str:
        """her_zaman_sor: serbest kipte ve "hep izin ver"den sonra da kart çıkar (kullanıcının başka yerde
        verdiği bir kararı geri alacak eylemler için)."""
        if not her_zaman_sor and (self.mod == "serbest" or self.izinli(arac)):
            return "hep"
        self._kopru_no = getattr(self, "_kopru_no", 0) + 1
        rid = f"kp{self._kopru_no}{uuid.uuid4().hex[:4]}"
        f = asyncio.get_running_loop().create_future()
        self.onaylar[rid] = {"arac": arac, "_tur": "kopru", "_f": f, "_hep": arac}
        self.yay({"ev": "onay", "rid": rid, "arac": kart_basligi(arac), "ozet": kisa(ozet, 300),
                  "girdi": kisa(girdi, 60000), "neden": ""})
        try:
            return await asyncio.wait_for(asyncio.shield(f), 900)
        except asyncio.TimeoutError:
            self.onay_kapandi(rid)
            return "red"

    def kopru_karari(self, rid: str, karar: str) -> bool:
        istek = self.onaylar.get(rid)
        if not istek or istek.get("_tur") != "kopru":
            return False
        if karar == "proje":
            self.projede_hep(istek["arac"])
            karar = "hep"
        if karar == "hep":
            self.hep_izin.add(istek["arac"])
        if not istek["_f"].done():
            istek["_f"].set_result(karar)
        self.onay_kapandi(rid)
        return True

    def kopru_onaylarini_reddet(self):
        for rid, istek in list(self.onaylar.items()):
            if istek.get("_tur") == "kopru":
                self.kopru_karari(rid, "red")

    # --- proje başına izinler (EV/proje_izinleri.json)

    def proje_anahtari(self) -> str | None:
        """İzinlerin bağlı olduğu proje: bu cihazda klasör yolu, uzakta sunucu:klasör.
        Asistan bir projeye bağlı değildir."""
        if self.asistan:
            return None
        return proje_anahtari(self.sunucu, self.uzak_klasor, self.cwd)

    def izinli(self, ad: str | None) -> bool:
        """Bu araç/tür bu oturumda ya da bu projede "hep izinli" mi?"""
        if not ad:
            return False
        if ad in self.hep_izin:
            return True
        hep = (self.k.proje_izni(self.proje_anahtari()).get("hep") or {}).get(self.ajan) or []
        return ad in hep

    def projede_hep(self, ad: str | None):
        """"Bu projede hep": bu oturumda da, projenin sonraki oturumlarında da sorma."""
        if not ad:
            return
        self.hep_izin.add(ad)
        anahtar = self.proje_anahtari()
        if anahtar:
            self.k.proje_izni_guncelle(anahtar, ekle=(self.ajan, ad))

    # alt sınıflar
    async def gonder(self, metin: str, ekler: list[str]): ...
    async def durdur(self): ...
    async def onayla(self, rid: str, karar: str): ...
    async def isle(self, olay: dict): ...


# ---------------------------------------------------------------- Claude


class ClaudeOturum(Oturum):
    def __init__(self, *a):
        super().__init__(*a)
        self._akis: dict[int, str] = {}  # akış blok sırası → metin anahtarı
        self._mesaj = ""
        self._acik: list[str] = []  # akışta başlayıp henüz tamamlanmamış metin anahtarları
        self._dusAcik: list[str] = []  # aynısı, düşünme blokları için
        self._yazacak: dict[str, str] = {}  # araç kimliği → yazacağı dosya (sonuç gelince bildirilir)
        self._bayrak: set[str] = set()  # bu Claude'un desteklediği yeni bayraklar (--help'ten)
        self._kontroller: dict[str, asyncio.Future] = {}  # control_request kimliği → yanıt bekleyen
        self._ana_model: str | None = None  # Claude'un bildirdiği asıl model (yedeğe geçişi fark etmek için)
        self._yedek_uyarildi = False
        self._sonra_kapat = False  # tur bitince yeniden açılsın (canlı değişmeyen ayar)
        self._gizli: set[str] = set()  # sohbette gösterilmeyen araç çağrıları (StructuredOutput)
        self._gorevler: dict[str, str] = {}  # alt ajan görev kimliği → başlatan araç kimliği
        self.yapili: dict | None = None  # --json-schema ile gelen yapılı yanıt (inceleme kararı)
        self.altlar: dict[str, dict] = {}  # çalışan alt ajanlar: başlatan araç kimliği → açıklama, tür, arka

    def _model_kimligi(self) -> str | None:
        return self.model if self.sunucu else claude_model_kimligi(self.model, self.komut("claude"))

    def _altlari_yay(self):
        self.k.yayinla({"ev": "oturum", "oturum": self.id, "ozet": self.ozet()})

    def _args(self):
        a = [self.komut("claude"), "-p",
             "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
             "--include-partial-messages", "--permission-prompt-tool", "stdio",
             "--permission-mode", CLAUDE_MOD.get(self.mod, "default")]
        if self.model:
            a += ["--model", self._model_kimligi()]
        elif (m_ := self._model_kimligi()):
            a += ["--model", m_]
        if self.effort:
            a += ["--effort", self.effort]
        if "--fallback-model" in self._bayrak:
            # Seçilen model meşgulse iş hata vermesin, yedekle sürsün (her turda önce asıl model denenir).
            a += ["--fallback-model", claude_yedek_modeli(self.model)]
        if (self.mod != "inceleme" and not self.incelenen and "--prompt-suggestions" in self._bayrak
                and not isinstance(self, Yardimci)):
            a += ["--prompt-suggestions", "true"]  # tur sonunda olası sonraki mesaj (uygulamada çip)
        if self.mod == "inceleme" and "--json-schema" in self._bayrak:
            # İnceleme kararı metinden ayıklanmaz: Claude onu şemaya uyan bir nesne olarak verir.
            a += ["--json-schema", json.dumps(_t_aciklama(INCELEME_SEMASI), ensure_ascii=False)]
        rehber = self.rehber()
        if (not_ := atolye_notu(self)):
            rehber = not_ + (f"\n\n{rehber}" if rehber else "")
        tanim = {**oturum_mcp_tanimi(self), **ekran_mcp_tanimi(self), **telefon_mcp_tanimi(self)}
        dis = istemci_mcp_tanimi(self)
        mak = makine_mcp_tanimi(self)
        if tanim or dis or mak:
            a += ["--mcp-config", json.dumps({"mcpServers": {
                ad: {"type": "stdio", **t} for ad, t in {**tanim, **dis, **mak}.items()}}, ensure_ascii=False)]
            # Atölye'nin kendi araçları Claude'a da sorulmadan açık (değiştiren adımı köprü kendi kartıyla sorar).
            a += ["--allowedTools", *(f"mcp__{ad}" for ad in {**tanim, **dis, **mak})]
        if tanim:
            rehber = (rehber + "\n\n" if rehber else "") + _t(OTURUMLAR_NOTU)
        if mak:
            rehber = (rehber + "\n\n" if rehber else "") + makine_notu(self)
        if rehber:
            a += ["--append-system-prompt", rehber]
        if self.sid:
            a += ["--resume", self.sid]
            if getattr(self, "_catal", False) and "--fork-session" in self._bayrak:
                a += ["--fork-session"]  # çatal: aynı konuşmadan yeni bir oturum kimliği
        return a

    def rehber(self) -> str | None:
        return None if self.sunucu else ajan_rehberi()

    async def gonder(self, metin, ekler):
        if ekler:
            metin += _t("\n\nEkler (Read aracıyla bakabilirsin):\n") + "\n".join(f"- {e}" for e in ekler)
        if not self.surec:
            self._bayrak = await claude_bayraklari(self.k, self.sunucu, self.komut("claude"))
            await self._baslat(self._args())
        if self.durum != "calisiyor":
            self.tur_basi()
            self._yedek_uyarildi = False
        self.yapili = None
        self.durum_ver("calisiyor")
        await self.yaz({"type": "user", "message": {"role": "user", "content": metin}})

    async def sikistir(self):
        """Bağlamı şimdi özetletir (Claude Code'un /compact komutu). Sohbete kullanıcı mesajı düşmez;
        sonunda compact_boundary gelir, tur "bitti" ile kapanır."""
        if self.durum == "calisiyor":
            raise ValueError(_t("ajan çalışırken sıkıştırılamaz; iş bitince yeniden dene"))
        if not self.surec:
            self._bayrak = await claude_bayraklari(self.k, self.sunucu, self.komut("claude"))
            await self._baslat(self._args())
        self.tur_basi()
        self.yapili = None
        self.durum_ver("calisiyor")
        await self.yaz({"type": "user", "message": {"role": "user", "content": "/compact"}})

    async def durdur(self):
        if self.surec:
            await self.yaz({"type": "control_request", "request_id": uuid.uuid4().hex,
                            "request": {"subtype": "interrupt"}})

    async def _kontrol(self, istek: dict, sure: float = 6.0) -> dict | None:
        """Çalışan Claude'a control_request gönderir; başarılıysa yanıtını, değilse None döndürür."""
        if not self.surec or self.surec.returncode is not None:
            return None
        rid = uuid.uuid4().hex
        f = asyncio.get_running_loop().create_future()
        self._kontroller[rid] = f
        try:
            await self.yaz({"type": "control_request", "request_id": rid, "request": istek})
            return await asyncio.wait_for(f, sure)
        except Exception:
            return None
        finally:
            self._kontroller.pop(rid, None)

    async def _baglam_oku(self):
        """Tur bitince bağlamın doluluğu (get_context_usage): uygulamada çubuk olarak görünür."""
        sonra, self._sonra_jeton = getattr(self, "_sonra_jeton", None), None
        b = getattr(self, "baglam", None)
        if sonra and b and b.get("ust"):
            # Sıkıştırmanın hemen ardından get_context_usage eski (özet öncesi) değeri verir: özet sonrasını göster.
            self.baglam = {**b, "kullanilan": sonra, "yuzde": round(sonra * 100 / b["ust"])}
            self.yay({"ev": "baglam", **self.baglam}, kaydet=False)
            return
        y = await self._kontrol({"subtype": "get_context_usage"})
        if not y or not y.get("maxTokens"):
            return
        self.baglam = {"kullanilan": y.get("totalTokens"), "ust": y.get("maxTokens"),
                       "yuzde": y.get("percentage"), "sikistirma": y.get("autoCompactThreshold")}
        self.yay({"ev": "baglam", **self.baglam}, kaydet=False)

    async def canli_ayar(self, degisen: set[str]) -> bool:
        """Kip, model ve effort'u Claude'u yeniden başlatmadan değiştirir. Olmayanı tur bitince
        yeniden açarak uygular; False: hemen yeniden açılmalı (boşta, kayıp yok)."""
        if not self.surec or self.surec.returncode is not None:
            return True  # çalışan süreç yok: sonraki başlatma yeni ayarla açılır
        tamam = True
        if "mod" in degisen:
            tamam = await self._kontrol({"subtype": "set_permission_mode",
                                         "mode": CLAUDE_MOD.get(self.mod, "default")}) is not None and tamam
        if "model" in degisen:
            m_ = self._model_kimligi()
            y = await self._kontrol({"subtype": "set_model", **({"model": m_} if m_ else {})})
            if y is not None and y.get("model"):
                self._ana_model = y["model"]
            tamam = y is not None and tamam
        if "effort" in degisen:
            # effort'un canlı değiştiği doğrulanmadı: çalışırken dene, tur bitince yine de yeniden aç.
            if self.durum == "calisiyor" and self.effort:
                await self._kontrol({"subtype": "apply_flag_settings", "settings": {"effortLevel": self.effort}})
            tamam = False
        if tamam:
            return True
        if self.durum == "calisiyor":
            self._sonra_kapat = True  # süren işi öldürme: tur bitince yeni ayarla açılır
            return True
        return False

    async def onayla(self, rid, karar):
        if self.kopru_karari(rid, karar):
            return
        istek = self.onaylar.get(rid)
        if not istek:
            return
        if karar == "proje":
            self.projede_hep(istek["arac"])
            karar = "hep"
        if karar in ("izin", "hep"):
            if karar == "hep":
                self.hep_izin.add(istek["arac"])
            yanit = {"behavior": "allow", "updatedInput": istek.get("_girdi", {})}
        else:
            yanit = {"behavior": "deny", "message": _t("Kullanıcı reddetti.")}
        await self.yaz({"type": "control_response", "response": {
            "subtype": "success", "request_id": rid, "response": yanit}})
        self.onay_kapandi(rid)

    async def isle(self, ev):
        t = ev.get("type")
        if t == "system" and ev.get("subtype") == "init":
            self._catal = False  # çatallandıysa yeni kimlik bu
            if ev.get("session_id") and ev["session_id"] != self.sid:
                self.sid = ev["session_id"]
                self.k.oturumlari_kaydet()
            self._ana_model = ev.get("model") or self._ana_model
            claude_modelini_ogren(self.model, ev.get("model"))
            self.yay({"ev": "bilgi", "model": ev.get("model"), "araclar": len(ev.get("tools") or [])}, kaydet=False)
        elif t == "prompt_suggestion" and ev.get("suggestion"):
            self.yay({"ev": "oneri", "metin": kisa(str(ev["suggestion"]), 300)}, kaydet=False)
        elif t == "control_response":
            r = ev.get("response") or {}
            f = self._kontroller.get(r.get("request_id"))
            if f and not f.done():
                f.set_result((r.get("response") or {}) if r.get("subtype") == "success" else None)
        elif t == "system" and ev.get("subtype") == "status" and ev.get("status") == "compacting":
            self.yay({"ev": "sikistiriliyor"}, kaydet=False)
        elif t == "system" and ev.get("subtype") == "compact_boundary":
            # Claude Code bağlamı özetledi (elle /compact ya da eşikte kendiliğinden): sohbette satır olur.
            md = ev.get("compact_metadata") or {}
            self.yay({"ev": "sikistirildi", "tetik": md.get("trigger") or "auto",
                      "once": md.get("pre_tokens"), "sonra": md.get("post_tokens")})
            self._sonra_jeton = md.get("post_tokens")
        elif t == "system" and ev.get("subtype") == "api_retry":
            # API yanıt vermedi, Claude bekleyip yeniden deniyor: kullanıcı "takıldı mı" diye beklemesin.
            self.yay({"ev": "yeniden", "deneme": ev.get("attempt"), "ust": ev.get("max_retries"),
                      "bekleme": ev.get("retry_delay_ms"), "hata": ev.get("error_status") or ev.get("error")},
                     kaydet=False)
        elif t == "system" and ev.get("subtype") in ("task_started", "task_progress", "task_notification"):
            st, gid = ev["subtype"], ev.get("task_id") or ""
            aid = ev.get("tool_use_id") or self._gorevler.get(gid)
            if st == "task_started" and aid:
                self._gorevler[gid] = aid
                if aid in self.altlar:
                    self.altlar[aid]["arka"] = bool(ev.get("is_backgrounded"))
            if not aid:
                return
            if st == "task_notification":
                self._gorevler.pop(gid, None)
                if self.altlar.pop(aid, None) is not None:
                    self._altlari_yay()
            self.yay({"ev": "alt_ajan", "aid": aid,
                      "durum": {"task_started": "basladi", "task_progress": "ilerliyor"}.get(st, "bitti"),
                      "aciklama": kisa(ev.get("description") or ev.get("summary") or "", 120),
                      "tur": ev.get("subagent_type"), "arka": bool(ev.get("is_backgrounded")),
                      "son_arac": ev.get("last_tool_name"),
                      "basarili": (ev.get("status") or "completed") == "completed"}, kaydet=False)
        elif t == "stream_event" and ev.get("parent_tool_use_id"):
            pass  # alt ajanın akan metni sohbete karışmasın
        elif t == "stream_event":
            e = ev.get("event") or {}
            et = e.get("type")
            if et == "message_start":
                self._mesaj = (e.get("message") or {}).get("id") or uuid.uuid4().hex
                self._akis = {}
            elif et == "content_block_start" and (e.get("content_block") or {}).get("type") in ("text", "thinking"):
                anahtar = f"{self._mesaj}#{e.get('index')}"
                self._akis[e.get("index")] = anahtar
                (self._acik if e["content_block"]["type"] == "text" else self._dusAcik).append(anahtar)
            elif et == "content_block_delta" and (e.get("delta") or {}).get("type") == "text_delta":
                anahtar = self._akis.get(e.get("index"))
                if anahtar:
                    self.yay({"ev": "parca", "anahtar": anahtar, "metin": e["delta"].get("text", "")}, kaydet=False)
            elif et == "content_block_delta" and (e.get("delta") or {}).get("type") == "thinking_delta":
                anahtar = self._akis.get(e.get("index"))
                if anahtar:
                    self.yay({"ev": "dusunce_parca", "anahtar": anahtar,
                              "metin": e["delta"].get("thinking", "")}, kaydet=False)
        elif t == "assistant":
            ust = ev.get("parent_tool_use_id")  # alt ajanın mesajıysa onu başlatan araç
            mesaj = ev.get("message") or {}
            model = mesaj.get("model")
            if (not ust and model and self._ana_model and model != self._ana_model
                    and not model.startswith("<") and not self._yedek_uyarildi):
                self._yedek_uyarildi = True
                self.yay({"ev": "uyari", "bilgi": True,
                          "metin": _t("{_ana_model} şu an meşgul; bu tur yedek modelle ({model}) sürüyor.", _ana_model=self._ana_model, model=model)})
            for c in mesaj.get("content") or []:
                ct = c.get("type")
                if ust:
                    # Alt ajanın yalnız araçları gösterilir (kod şehrinde kendi robotu); metni sohbete karışmaz.
                    if ct == "tool_use" and c.get("name") == "SubagentHandback":
                        self._gizli.add(c.get("id"))  # alt ajanın raporunu teslim etmesi: adım değil
                        continue
                    if ct == "tool_use":
                        girdi = c.get("input") or {}
                        self.yay({"ev": "arac", "aid": c.get("id"), "ad": c.get("name"), "alt": ust,
                                  "ozet": arac_ozeti(c.get("name", ""), girdi, self.cwd),
                                  "girdi": kisa(girdi, 60000)})
                        if c.get("name") in ("Write", "Edit", "MultiEdit", "NotebookEdit"):
                            yol = girdi.get("file_path") or girdi.get("notebook_path")
                            if yol:
                                self._yazacak[c.get("id")] = yol
                    continue
                if ct == "tool_use" and c.get("name") == "StructuredOutput":
                    self.yapili = c.get("input") if isinstance(c.get("input"), dict) else None
                    self._gizli.add(c.get("id"))
                    continue
                if ct == "text" and c.get("text", "").strip():
                    anahtar = self._acik.pop(0) if self._acik else uuid.uuid4().hex
                    self.yay({"ev": "metin", "anahtar": anahtar, "metin": c["text"]})
                elif ct == "thinking":
                    anahtar = self._dusAcik.pop(0) if self._dusAcik else uuid.uuid4().hex
                    self.yay({"ev": "dusunce", "anahtar": anahtar, "metin": c.get("thinking") or ""})
                elif ct == "tool_use":
                    girdi = c.get("input") or {}
                    if c.get("name") in ("Agent", "Task"):
                        self.altlar[c.get("id")] = {"aciklama": kisa(girdi.get("description") or "", 80),
                                                    "tur": girdi.get("subagent_type"), "arka": False}
                        self._altlari_yay()
                    self.yay({"ev": "arac", "aid": c.get("id"), "ad": c.get("name"),
                              "ozet": arac_ozeti(c.get("name", ""), girdi, self.cwd), "girdi": kisa(girdi, 60000)})
                    if c.get("name") in ("Write", "Edit", "MultiEdit", "NotebookEdit"):
                        yol = girdi.get("file_path") or girdi.get("notebook_path")
                        if yol:
                            self._yazacak[c.get("id")] = yol
        elif t == "user":
            icerik = (ev.get("message") or {}).get("content")
            if isinstance(icerik, list):
                for c in icerik:
                    if c.get("type") == "tool_result":
                        if c.get("tool_use_id") in self._gizli:
                            self._gizli.discard(c.get("tool_use_id"))
                            continue
                        alt = self.altlar.get(c.get("tool_use_id"))
                        if alt is not None and not alt.get("arka"):
                            self.altlar.pop(c.get("tool_use_id"), None)
                            self._altlari_yay()
                        cikti = c.get("content")
                        if isinstance(cikti, list):
                            cikti = "\n".join(x.get("text", "") for x in cikti if isinstance(x, dict))
                        self.yay({"ev": "arac_sonuc", "aid": c.get("tool_use_id"),
                                  "hata": bool(c.get("is_error")), "cikti": kisa(cikti or ""),
                                  **({"alt": ev["parent_tool_use_id"]} if ev.get("parent_tool_use_id") else {})})
                        yol = self._yazacak.pop(c.get("tool_use_id"), None)
                        if yol and not c.get("is_error"):
                            self.dosya(yol)
        elif t == "control_request":
            istek = ev.get("request") or {}
            if istek.get("subtype") != "can_use_tool":
                await self.yaz({"type": "control_response", "response": {
                    "subtype": "error", "request_id": ev.get("request_id"), "error": "desteklenmiyor"}})
                return
            rid, arac, girdi = ev.get("request_id"), istek.get("tool_name", "?"), istek.get("input") or {}
            if (arac == "ExitPlanMode" and self.mod == "plan" and plan_akisi_acik()
                    and isinstance(girdi.get("plan"), str) and girdi["plan"].strip()):
                # Plan akışında plan onayı Atölye'nin plan kartındadır: plan saklanır, Claude turu bitirir.
                self.son_plan = girdi["plan"].strip()
                await self.yaz({"type": "control_response", "response": {
                    "subtype": "success", "request_id": rid, "response": {
                        "behavior": "deny", "message": _t(
                            "Plan Atölye'de kullanıcıya gösterildi; onayı oradaki plan kartından verecek. Şimdi "
                            "başka araç çağırmadan turu tek kısa cümleyle bitir. Kullanıcı onaylayınca ayrı bir "
                            "mesajla uygulamanı isteyecek.")}}})
                return
            self.onaylar[rid] = {"arac": arac, "_girdi": girdi}
            sunucu = arac.split("__")[1] if arac.startswith("mcp__") else None
            if (self.izinli(arac) or sorulmayan_mcp(sunucu) or (sunucu and sunucu == self.dis_mcp)
                    or mcp_okuma(arac)
                    or (arac == "Bash" and self.mod != "sor" and okuma_komutu(girdi.get("command")))):
                await self.onayla(rid, "izin")
                return
            self.yay({"ev": "onay", "rid": rid, "arac": arac, "ozet": arac_ozeti(arac, girdi, self.cwd),
                      "girdi": kisa(girdi, 60000), "neden": istek.get("decision_reason") or ""})
        elif t == "control_cancel_request":
            self.onay_kapandi(ev.get("request_id"))
        elif t == "rate_limit_event":
            bilgi = ev.get("rate_limit_info") or {}
            pencereler = []
            for k, ad in (("five_hour", "5 saat"), ("seven_day", "hafta")):
                w = (bilgi.get("unifiedWindows") or {}).get(k)
                if w and w.get("utilization") is not None:
                    dolu = w.get("status") == "rejected"
                    pencereler.append({"ad": ad, "kullanim": 100 if dolu else round(float(w["utilization"]) * 100),
                                       "sifirlanma": w.get("resetsAt")})
            if pencereler:
                self.k.kota_ver("claude", pencereler)
        elif t == "result":
            if ev.get("session_id") and ev["session_id"] != self.sid:
                self.sid = ev["session_id"]
            if isinstance(ev.get("structured_output"), dict):
                self.yapili = ev["structured_output"]
            if any(not v.get("arka") for v in self.altlar.values()):
                self.altlar = {k: v for k, v in self.altlar.items() if v.get("arka")}
                self._altlari_yay()
            self._acik.clear()
            self._dusAcik.clear()
            self.tur_sonu()
            hata = (ev.get("result") or ev.get("subtype") or "hata") if ev.get("is_error") else None
            u = ev.get("usage") or {}
            jeton = sum(int(u.get(k) or 0) for k in ("input_tokens", "output_tokens", "cache_creation_input_tokens",
                                                     "cache_read_input_tokens")) or None
            self.yay({"ev": "bitti", "hata": hata, "maliyet": ev.get("total_cost_usd"),
                      "sure": ev.get("duration_ms"), "jeton": jeton,
                      "jetonlar": jetonlar(giris=u.get("input_tokens"), cikis=u.get("output_tokens"),
                                           onbellek_okuma=u.get("cache_read_input_tokens"),
                                           onbellek_yazma=u.get("cache_creation_input_tokens")),
                      "reddedilen": [d.get("tool_name") for d in ev.get("permission_denials") or []]})
            self.guncelleme = simdi()
            self.durum_ver("bos")
            asyncio.create_task(self._baglam_oku())
            if self._sonra_kapat:
                # Canlı değişmeyen ayar (effort ya da eski Claude): oturumu sürdürerek yeni ayarla aç.
                self._sonra_kapat = False
                asyncio.create_task(self.kapat(tam=False))


# ---------------------------------------------------------------- Asistan
#
# Projeden bağımsız sohbet: Codex konuşur ve basit işleri (MCP araçlarıyla)
# kendisi yapar; ağır işi "claude_sor" aracıyla Claude Code'a (Opus) verir.
# Claude aynı sohbette çalışır: araçları ve onayları Asistan sohbetinde
# görünür, son cevabı Codex'e araç sonucu olarak döner. MCP sunucuları her
# CLI'ın kendi ayarındakilerdir; başka bir makinedekiler SSH üzerinden
# bağlanır (MCP ekranında "Nerede çalışsın").

CLAUDE_SOR = "claude_sor"
YANKI_ALANLARI = ("yazili", "yazili_model", "yazili_effort", "durum_notu")
ASISTAN_CLAUDE_MODELI = "opus"

ASISTAN_REHBERI = (
    "Adın Yankı. Atölye uygulamasında kullanıcının genel asistanısın; bir yazılım projesinde değilsin. "
    "Türkçe, kısa ve net cevap ver. Basit işleri (bilgi, hesap, ajanda, not, makinelerin durumu, "
    "kısa aramalar) kendin yap: MCP araçların (LifeOS, LifeOS Folio ve kullanıcının eklediği "
    "sunucular) ve web araman var. Uzun inceleme, belge ya da dilekçe taslağı, birçok dosyayı "
    "okuyup değerlendirme, kod yazma ve araştırma gibi ağır işleri claude_sor aracıyla Claude'a ver; "
    "kullanıcı \"Claude'a sor\" derse de ver. Claude'a işi, kullanıcının kendi sözleriyle ve gereken "
    "bütün ayrıntıyla eksiksiz anlat. Claude'un cevabını değiştirmeden aktar, gerekirse kısaca özetle. "
    "Bir şey değiştiren araçlardan önce ne yapacağını söyle."
)

YANKI_CODEX_REHBERI = (
    "Yankı modundasın ve bu projede işi kendin yapıyorsun: kullanıcı seni sesli ya da yazılı "
    "yönetiyor. claude_sor aracını kullanma. Türkçe konuş, yaptığını kısa ve doğru aktar."
)

YANKI_REHBERI = (
    "Yankı modundasın: bu projede kullanıcıyla konuşan ve işi yöneten sensin, işi yapan Claude Code. "
    "Dosya düzenleme, kod yazma, yeni dosya üretme, yeniden düzenleme, test yazıp çalıştırma ve "
    "uzun incelemeleri claude_sor aracıyla Claude'a ver; ona işi kullanıcının sözleriyle, dosya "
    "adlarıyla ve bütün ayrıntısıyla anlat. Kendin yalnız kısa okumalar ve kontroller yap, dosya "
    "değiştirme. Claude'un yaptığını kullanıcıya kısa ve doğru aktar. Türkçe konuş."
)

CLAUDE_SOR_ARACI = {
    "type": "function",
    "name": CLAUDE_SOR,
    "description": (
        "Bir işi Claude Code'a verir ve cevabını döndürür. Claude çalışma klasöründe dosya okuyup "
        "yazabilir, komut çalıştırabilir, MCP araçlarına ve web'e erişir. Düzenleme, üretme, kod, "
        "uzun inceleme, taslak ve araştırma için kullan. Dakikalar sürebilir; beklerken kullanıcıya "
        "kısaca söyle. Aynı sohbetteki önceki Claude işleri hatırlanır."
    ),
    "inputSchema": {
        "type": "object",
        "properties": {"soru": {"type": "string",
                                "description": "Claude'dan istenen iş, kullanıcının sözleri ve bütün ayrıntılarıyla."}},
        "required": ["soru"],
    },
}

CLAUDE_ASISTAN_REHBERI = (
    "Atölye'nin Asistan'ında (adı Yankı), sesli ya da yazılı konuşan bir Codex ajanının sana devrettiği ağır işi "
    "yapıyorsun; cevabın ona araç sonucu olarak döner ve kullanıcıya okunabilir. Türkçe yaz. "
    "MCP araçlarını (LifeOS, LifeOS Folio ve eklenen sunucular) kullan; seçili cihazda Linux komutu "
    "gerekirse cihaz_kabuk aracını, başka bir kayıtlı makine ya da sunucu için makineler aracını (komut, "
    "mcp_listesi, mcp_cagir) kullan; kullanıcıdan cihaz seçmesini isteme (değiştiren komutlardan önce kullanıcıya sorulmadıysa yapma, "
    "ne yapılması gerektiğini yaz). Son mesajın, işin "
    "kendisi ya da kısa ve eksiksiz sonucu olsun; ara açıklama yazma."
)


MAKINELER_NOTU = (
    "Kullanıcının kayıtlı makineleri ve sunucuları: {liste}. Bunlara makineler MCP aracıyla doğrudan "
    "ulaşırsın: makineler (liste), komut (makinede SSH ile kabuk komutu), mcp_listesi (makinede hangi MCP'ler "
    "ve araçları var), mcp_cagir (o makinedeki bir MCP aracını çağır). Kullanıcı bir makine ya da sunucu adı "
    "verdiğinde, \"sunucuya bak\" ya da \"bilgisayarımda\" dediğinde ondan cihaz seçmesini, bağlantı kurmasını "
    "ya da Asistan sayfasına gitmesini isteme: doğru makineyi listeden kendin seç ve bu araçlarla hemen bak. "
    "Ad tam uymuyorsa en yakınını seç; gerçekten belirsizse kısaca hangisi olduğunu sor. Okuma işlerini "
    "(durum, log, disk, süreç, servis, dosya okuma, MCP araçlarını listeleme) sormadan yap. Bir makinedeki "
    "MCP'nin değişiklik yapan araçları (ekle, güncelle, gönder, sil…) çalışmadan önce kullanıcıya Atölye'de "
    "onay kartıyla (Yankı'da sesle) sorulur: sen ayrıca yazıyla sorma, aracı çağır; reddedilirse yapma ve "
    "kullanıcıya söyle. Kullanıcının istemediği yıkıcı bir kabuk komutu (silme, yeniden başlatma, güvenlik "
    "duvarı, kapatma) gerekirse önce sor. SSH'yi kendi "
    "kabuğundan elle çalıştırma, bu araçları kullan."
)

KABUK_NOTU = (
    "{cihaz} makinesinde Linux komutu çalıştırmak için cihaz_kabuk aracının komut işlevi var "
    "(SSH, kullanıcının hesabıyla, bash -lc). Makinede bir şey bilmen ya da yapman gerektiğinde "
    "sorup beklemeden bu araçla kendin bak ve yap; \"erişimim yok\" deme, aracı çalıştır. Okuma "
    "komutlarını (durum, log, disk, süreç, dosya okuma) çekinmeden çalıştır. Kullanıcının istediği "
    "değişikliği (paket kurma, servis yeniden başlatma, dosya düzenleme) doğrudan yap: araç çağrısı "
    "ayrıca onaylatılmaz, yazıyla da onay isteme. Kullanıcının istemediği "
    "yıkıcı bir adım (silme, yeniden başlatma, güvenlik duvarı) gerekirse önce sor. Araç hata verirse "
    "çıktıyı oku, düzeltip yeniden dene. sudo parola ister; önce sudo -n dene, olmazsa kullanıcıya "
    "söyle. Etkileşimli komutlar (vim, top, less) çalışmaz; tek seferlik biçimlerini kullan."
)

# Seçilen cihazda aranan MCP programları: ad → (aranacak komutlar, argümanlar).
CIHAZ_MCP = {
    "lifeos": (["lifeos"], ["mcp", "serve"]),
    "folio": (["/opt/lifeos-folio/lifeos_folio", "lifeos-folio", "lifeos_folio"], ["--mcp", "--dis"]),
    "asistan": (["lifeos-asistan"], ["--mcp"]),
}
# Not: LifeOS Server'da `lifeos mcp serve` sunucu araçlarını da verir (bileşen, güvenlik duvarı,
# ağ, siteler, yedekler); değiştirenler onay ister, root değilse polkit parolası gerekir.


async def cihaz_mcp_bul(s: dict) -> dict[str, list[str]]:
    """Kayıtlı sunucuda hangi LifeOS MCP'lerinin kurulu olduğuna SSH ile bak."""
    aranan = [k for komutlar, _ in CIHAZ_MCP.values() for k in komutlar]
    betik = "; ".join(f"command -v {shlex.quote(k)} || true" for k in aranan) + "; echo ATOLYE_OK"
    kod, out, err = await calistir(ssh_hedef(s) + ["--", uzak_bash(betik)], sure=25)
    if kod != 0 or "ATOLYE_OK" not in out:
        raise RuntimeError(kisa(err.strip(), 400) or _t("cihaza bağlanılamadı"))
    bulunan = {Path(x).name: x for x in out.split() if x.startswith("/")}
    bulunan.update({x: x for x in out.split() if x.startswith("/opt/")})
    sonuc = {}
    for ad, (komutlar, args) in CIHAZ_MCP.items():
        for k in komutlar:
            yol = k if k.startswith("/") and k in bulunan else bulunan.get(k)
            if yol:
                sonuc[ad] = [yol, *args]
                break
    return sonuc


def cihaz_mcp_tanimlari(o: "Oturum") -> dict[str, dict]:
    """Asistan'ın ve Yankı'nın MCP'leri: kayıtlı bütün makinelere ulaşan "makineler" aracı ve (seçildiyse)
    denetlenen cihazdaki MCP'ler, bu cihazdan SSH ile çalıştırılacak biçimde."""
    tanim = makine_mcp_tanimi(o)
    if not o.cihaz:
        return tanim
    s = o.k.sunucular().get(o.cihaz)
    if not s:
        return tanim
    # LifeOS kurulu olsun olmasın: cihazda SSH ile kabuk komutu çalıştıran araç.
    tanim["cihaz_kabuk"] = {"command": sys.executable,
                            "args": [*kendi_komutu()[1:], "--kabuk-mcp", o.cihaz, str(EV.resolve()),
                                     dil_argumani()]}
    for ad, komut in (o.cihaz_mcp or {}).items():
        args = uzak_komut(s, "~", komut)
        tanim[f"cihaz_{ad}"] = {"command": args[0], "args": args[1:]}
    return tanim


OTURUMLAR_NOTU = (
    "Atölye'de yan oturum açabilirsin: oturumlar MCP aracının oturum_baslat işleviyle bir işi (ör. ayrı bir "
    "modülün testleri, bir inceleme, başka bir projedeki değişiklik) Claude ya da Codex'e ayrı bir oturumda "
    "verirsin; o oturum Atölye'nin listesinde görünür, kullanıcı da içine yazabilir. Görevi tek başına "
    "anlaşılacak kadar eksiksiz yaz (dosyalar, amaç, bitti sayılacak durum). Yan oturum bitince sonucu sana "
    "\"[Yan oturum raporu]\" diye yeni bir mesaj olarak gelir; beklemek için araç çağırma, kendi işine devam et "
    "ya da turunu bitir. oturumlar (liste), oturum_durumu, oturuma_yaz ve oturumu_durdur ile yönetirsin. Yalnız "
    "gerçekten ayrı ve paralel yürüyebilecek işler için aç; küçük işleri kendin yap.\n"
    "Başka bir ajana (Claude, Codex, Antigravity = agy, OpenCode = opencode) işi yalnız kullanıcı isterse ver "
    "(ör. \"bunu agy'ye yaptır\", \"OpenCode'da deepseek ile yap\"). Kullanıcı yalnız ajanı söylerse model ve "
    "effort verme: kullanıcının Ayarlar'da o ajan için seçtiği görev modeli kullanılır. Belirli bir model "
    "söylerse ajan_modelleri ile o ajanın modellerine bak, tam kimliğini model alanına yaz; emin değilsen "
    "kullanıcıya sor. Yan oturum aynı klasörde çalışır: beklerken onun dosyalarına dokunma; rapor gelince "
    "sonucu kendin doğrula.\n\n"
    "sudo, parola, giriş ya da etkileşim isteyen bir komut gerekirse (ör. sudo pacman -S paket) kullanıcıdan "
    "kopyalayıp çalıştırmasını isteme: oturumlar aracının kullaniciya_calistir işleviyle komutu kullanıcının "
    "Atölye terminaline hazırla. Kullanıcı Enter'a basıp parolasını girer, çıkış kodu ve çıktı sana döner; "
    "sonra işine devam et. Kullanıcı bir komutu kendisinin çalıştırması gerektiğini söylerse de bunu kullan.\n\n"
    "Kullanıcıya bir dosya vermen gerekirse (derlediğin APK, rapor, çıktı) oturumlar aracının kullaniciya_gonder "
    "işlevini kullan: dosya kullanıcının Atölye'sine (telefonda APK kurulumu) ya da söylediği kayıtlı makineye "
    "gider. Kullanıcıdan yeniden derlemesini ya da dosyayı kendisinin çekmesini isteme."
)


ATOLYE_NOTU = (
    "Atölye'de çalışıyorsun: kullanıcı seni Atölye uygulamasından (çoğu zaman telefondan) yönetiyor. Senin "
    "terminalini ve bu makinenin ekranını görmez; sohbeti, onay kartlarını ve sağ paneli görür. Bu yüzden:\n"
    "- Derleme, test, kurulum gibi komutları kendin çalıştır; kullanıcıya \"şu komutu yaz\" ya da \"şu düğmeye "
    "bas\" deme. Komutu ancak sudo, parola ya da etkileşim gerekiyorsa kullaniciya_calistir ile ona bırak.\n"
    "- Ürettiğin dosyalar kendiliğinden kullanıcıya ulaşır: oluşturduğun resimler, belgeler (PDF, Word, Excel…) "
    "sağ paneldeki Çıktılar'da önizlenir; derlediğin paketler (APK, AAB, deb, exe…) build klasöründe oluşunca "
    "tur sonunda telefona gelir, APK \"Kur\" ile kurulur. Derledikten sonra kullanıcıya yalnız ne derlediğini "
    "söyle; dosyayı indirmesini, yeniden derlemesini ya da yolunu bulmasını isteme. Build klasörü dışında bir "
    "dosyayı vermek ya da başka bir makineye göndermek için kullaniciya_gonder aracını kullan.\n"
    "- Yanıtların telefonda okunur: kısa tut, uzun çıktıları yapıştırma, özetle."
)
ATOLYE_UZAK_NOTU = (
    "Atölye'de çalışıyorsun: kullanıcı seni Atölye uygulamasından (çoğu zaman telefondan) bu sunucuda yönetiyor; "
    "senin terminalini görmez, sohbeti ve onay kartlarını görür. Derleme, test, kurulum gibi komutları kendin "
    "çalıştır, kullanıcıya \"şu komutu yaz\" deme. Yanıtların telefonda okunur: kısa tut, özetle."
)


TELEFON_ADB_NOTU = (
    "Kullanıcının Android telefonu Atölye üzerinden adb ile bu makineye bağlanabilir. Bağlıysa {dosya} dosyasının "
    "ilk satırında adb adresi yazar (ör. tcp:127.0.0.1:15037): telefon gereken her işte (flutter run, adb install, "
    "logcat, ekran görüntüsü, uygulamayı açma) komutu ADB_SERVER_SOCKET=$(head -1 {dosya}) ile çalıştır; bu "
    "makinenin kendi adb'si ve mobile MCP telefonu bu değişken olmadan görmez. Dosya yoksa telefon bağlı değildir: "
    "kullanıcıdan IP, port ya da eşleştirme kodu isteme, kendin eşleştirmeye çalışma; Atölye'de Ayarlar › Ajanlar ve "
    "izinler › \"Telefonu makineye bağla (adb)\" bölümünü açmasını söyle, bağlanınca sana not gelir. adb kill-server ya da adb disconnect "
    "çalıştırma: telefonun bağlantısını koparır."
)

TASARIM_NOTU = (
    "HTML mockup ya da ekran tasarımı hazırlarsan oturumlar aracının tasarim_goster işleviyle kullanıcıya "
    "göster: Atölye'de cihaz çerçevesinde önizler, sayfaya not bırakabilir. Yalnız göstermek için PNG'ye çevirme."
    " Bir sistemin yapısını, bir akışı ya da yaptığın değişikliği anlatırken diyagram_goster ile animasyonlu, "
    "dokunulabilir bir diyagram göster; ASCII çizim yapma."
)


HAFIZA_NOTU = (
    "Projenin ortak hafızası .atolye/hafiza.md (Claude, Codex ve Antigravity paylaşır; yeni sohbetin başında sana "
    "verilir). Kalıcı bir karar alındığında (kullanıcının tercihi, seçilen yol, yapılmayacak iş) ya da sonraki "
    "ajanın bilmesi gereken bir şey öğrendiğinde (derleme/test komutu, tuzak, ortam gerçeği) oturumlar aracının "
    "hafizaya_yaz işleviyle tek satır ekle. Sıradan iş adımlarını, geçici durumu ve kodda zaten görüneni yazma; "
    "çalışılan dosyaları Atölye kendisi kaydeder."
)


MASAUSTU_NOTU = (
    "Bu bilgisayarın masaüstünde iş yaparken: bir uygulamayı açmak için `kstart --application <.desktop kimliği>` "
    "kullan (LifeOS'ta lifeos MCP'sinin app_open aracı); setsid, nohup, gio launch ya da gtk-launch ile açma: köprünün "
    "içinden açılan uygulama köprü yeniden başlayınca kapanır. Kullanıcının uygulamalarının ve sisteminin ayarlarını "
    "(ör. Claude Desktop'un ayarları) yalnız açıkça istediğinde değiştir; ne istediğinden emin değilsen dokunmadan "
    "sor. Ağır işler (Gradle, Android derlemesi, ekran görüntüsü testleri) belleği doldurup masaüstünü kapatabilir: "
    "Android emülatörü çalıştırma, aynı anda tek ağır iş çalıştır."
)
LIFEOS_NOTU = (
    "Bu bilgisayar LifeOS: bilgisayarda bir şey yapmak (uygulama açmak, ekranı görmek, tıklamak, yazmak) için önce "
    "lifeos MCP'sinin araçlarını kullan (app_open, screen_shot, screen_elements, screen_click, screen_type…); izin "
    "penceresi çıkmaz. Kullanıcı bir iş isterse (hesap makinesi, not, takvim…) önce LifeOS'un kendi uygulamasını "
    "kullan; paket kurmayı ancak öyle bir uygulama yoksa ve kullanıcı isterse öner."
)


def atolye_notu(o: "Oturum") -> str:
    """Kodlama oturumunun ajanına Atölye ortamı: kullanıcı neyi görür, çıktılar ona nasıl ulaşır."""
    if o.asistan or o.yanki or o.incelenen or o.istemci or isinstance(o, Yardimci) or o.mod == "inceleme":
        return ""
    if o.sunucu:
        return _t(ATOLYE_UZAK_NOTU)
    return (_t(ATOLYE_NOTU) + ("\n- " + _t(TASARIM_NOTU) + "\n- " + _t(HAFIZA_NOTU) if oturum_mcp_tanimi(o) else "")
            + ("" if TERMUX else "\n- " + _t(TELEFON_ADB_NOTU, dosya=str(EV / "telefon_adb")))
            + ("\n- " + _t(TELEFON_MCP_NOTU) if telefon_mcp_tanimi(o) else "")
            + ("" if TERMUX or WINDOWS or not sys.platform.startswith("linux") else "\n- " + _t(MASAUSTU_NOTU))
            + ("\n- " + _t(LIFEOS_NOTU) if not TERMUX and shutil.which("lifeos") else ""))


def oturum_mcp_tanimi(o: "Oturum") -> dict[str, dict]:
    """Bu cihazdaki ana oturumlara yan oturum açma aracı (oturumlar MCP'si). Yan oturumlar, uzak
    oturumlar, başka uygulamaların oturumları ve Asistan'ın Claude yardımcısı almaz (iç içe açılmasın)."""
    if o.sunucu or o.istemci or o.ana_oturum or o.incelenen or isinstance(o, Yardimci) or not o.k.port:
        return {}
    return {"oturumlar": {"command": sys.executable,
                          "args": [*kendi_komutu()[1:], "--oturumlar-mcp", str(EV.resolve()),
                                   str(o.k.port), o.id, dil_argumani()]}}


def makine_mcp_tanimi(o: "Oturum") -> dict[str, dict]:
    """Bu cihazdaki kodlama oturumları da kayıtlı makinelere (Ayarlar > Sunucular) ulaşsın. Uzak oturum (ajan
    sunucunun kendisinde), başka uygulamanın oturumu ve Asistan'ın Claude yardımcısı almaz."""
    if o.sunucu or o.istemci or isinstance(o, Yardimci) or not o.k.sunucular():
        return {}
    return {"makineler": {"command": sys.executable,
                          "args": [*kendi_komutu()[1:], "--makineler-mcp", str(EV.resolve()),
                                   *([str(o.k.port), o.id] if o.k.port else []), dil_argumani()]}}


def makine_notu(o: "Oturum") -> str:
    """Kodlama oturumuna kısa not: hangi makineler var, onlara nasıl ulaşılır."""
    if not makine_mcp_tanimi(o):
        return ""
    liste = ", ".join(f"{s['ad']} ({_makine_ozeti(s)['adres']})" for s in o.k.sunucular().values())
    return (_t("Kullanıcının Atölye'de kayıtlı makineleri ve sunucuları: ") + liste + _t(". İş başka bir makinede bir şey "
            "gerektirirse (log, servis durumu, dağıtım, veritabanı, orada komut) makineler MCP aracını kullan: "
            "komut (SSH ile kabuk komutu), mcp_listesi, mcp_cagir. Atölye'nin SSH anahtarını ve atlama ayarlarını o "
            "bilir; kendi kabuğundan ssh çalıştırma. Değiştiren komutlar oturumun izin kipine göre kullanıcıya "
            "onay kartıyla sorulur; reddedilirse yapma ve söyle."))


# Çalışma alanının "kod şehri": projenin metin dosyaları ve satır sayıları (en büyük 180 dosya).
HARITA_ATLA = {".git", "build", "node_modules", ".dart_tool", "venv", ".venv", "__pycache__", ".atolye", ".gradle",
               "Pods", ".idea", ".vscode", "dist", ".next", "target", ".cache", "ephemeral", ".pub-cache"}
HARITA_UZANTI = {".dart", ".py", ".kt", ".java", ".swift", ".js", ".ts", ".tsx", ".jsx", ".go", ".rs", ".c", ".cc",
                 ".cpp", ".h", ".hpp", ".cs", ".rb", ".php", ".sh", ".md", ".yaml", ".yml", ".json", ".toml", ".html",
                 ".css", ".scss", ".sql", ".gradle", ".kts", ".xml", ".vue", ".svelte", ".lua", ".txt", ".cmake"}


def proje_haritasi(kok: Path, sinir: int = 180) -> dict:
    dosyalar = []
    for dizin, altlar, adlar in os.walk(kok):
        altlar[:] = [a for a in altlar if a not in HARITA_ATLA and not a.startswith(".")]
        for ad in adlar:
            p = Path(dizin) / ad
            if p.suffix.lower() not in HARITA_UZANTI:
                continue
            try:
                if p.stat().st_size > 2_000_000:
                    continue
                satir = p.read_bytes().count(b"\n") + 1
            except OSError:
                continue
            dosyalar.append([p.relative_to(kok).as_posix(), satir])
        if len(dosyalar) > 6000:
            break
    toplam = len(dosyalar)
    dosyalar.sort(key=lambda d: -d[1])
    return {"kok": str(kok), "dosyalar": dosyalar[:sinir], "toplam": toplam}


async def uzak_proje_haritasi(s: dict, klasor: str, sinir: int = 180) -> dict:
    atla = " ".join(f"-name {shlex.quote(a)} -prune -o" for a in sorted(HARITA_ATLA))
    uz = " -o ".join(f"-name '*{u}'" for u in sorted(HARITA_UZANTI))
    betik = (f"cd {_uzak_hedef(klasor)} && find . {atla} -type f \\( {uz} \\) -size -2M -print 2>/dev/null "
             f"| head -3000 | tr '\\n' '\\0' | xargs -0 wc -l 2>/dev/null | sort -rn | head -{sinir + 1}")
    kod, out, err = await calistir(ssh_hedef(s) + ["--", uzak_bash(betik)], sure=40)
    dosyalar = []
    for satir in out.splitlines():
        parca = satir.strip().split(None, 1)
        if len(parca) == 2 and parca[0].isdigit() and parca[1] != "total":
            dosyalar.append([parca[1].removeprefix("./"), int(parca[0])])
    return {"kok": klasor, "dosyalar": dosyalar[:sinir], "toplam": len(dosyalar)}


def istemci_mcp_tanimi(o: "Oturum") -> dict[str, dict]:
    """Bağlı uygulamanın (Folio) kendi araçları: ajanın MCP mesajları köprü üzerinden o uygulamaya gider."""
    if not (o.istemci and o.dis_mcp and o.k.port):
        return {}
    return {o.dis_mcp: {"command": sys.executable,
                        "args": [*kendi_komutu()[1:], "--istemci-mcp", str(EV.resolve()),
                                 str(o.k.port), o.id, dil_argumani()]}}


def mcp_okuma(arac: str | None) -> bool:
    """mcp__sunucu__arac biçimindeki bir MCP aracı yalnız okuyor mu: önce aracın beyanı, yoksa adı."""
    if not arac or not arac.startswith("mcp__"):
        return False
    parca = arac.split("__")
    sunucu, ad = (parca[1] if len(parca) > 2 else ""), parca[-1]
    return not degistiren_arac(ad, (_MCP_SALT.get(sunucu) or {}).get(ad))


def sorulmayan_mcp(sunucu: str | None) -> bool:
    """Atölye'nin kendi makine araçları (her makineye SSH, denetlenen cihazın kabuğu ve MCP'leri): her
    çağrısı ayrıca onaylatılmaz. Kullanıcının istemediği yıkıcı adımları ajan önce sorar; LifeOS'un
    değiştiren araçları kendi onayını yine ister."""
    return bool(sunucu) and (sunucu in ("makineler", "oturumlar") or sunucu.startswith("cihaz_"))


def _toml(v) -> str:
    if isinstance(v, list):
        return "[" + ", ".join(_toml(x) for x in v) + "]"
    return json.dumps(v, ensure_ascii=False)


CLAUDE_YANKI_REHBERI = (
    "Atölye'nin Yankı modundasın: kullanıcıyla sesli ya da yazılı konuşan bir Codex ajanı bu "
    "projedeki işi sana devretti; son mesajın ona araç sonucu olarak döner ve kullanıcıya "
    "okunabilir. İşi eksiksiz yap, sonra son mesajında ne yaptığını (değişen dosyalar, sonuç) "
    "kısa ve açık Türkçe yaz."
)


class Yardimci:
    """Yankı'da ve Asistan'da sesle ya da yazıyla istenen işi yapan ajan ("claude_sor" aracı): bir Codex
    sohbetinin içinde çalışır. Olayları (araçlar, onaylar) aynı sohbete yayılır; metinleri yayılmaz, son
    metni aracın sonucudur. Durum ana sohbetindir. Claude Code, OpenCode ya da Antigravity olabilir."""

    ana: "CodexOturum"

    def _yardimci_kur(self, ana: "CodexOturum"):
        self.ana = ana
        self._son = ""
        self._bekle: asyncio.Future | None = None
        self.dogrudan = False  # yazılı mesaj doğrudan işçiye: metinleri sohbette görünsün
        self._son_not = 0.0

    @property
    def ad(self) -> str:
        return ajanin_adi(self.ajan)

    def tur_basi(self):
        # İşçi Codex'in turunun içinde çalışır: değişen dosyaları Codex'in tur sonu bildirir.
        self.goruntu = None

    def _altlari_yay(self):
        pass  # kimliği ana sohbetinki: özeti yayınlamak ana sohbetin özetini ezer

    def durum_ver(self, durum: str):
        self.durum = durum  # yayılmaz: sohbetin durumu ana sohbetin

    def _sid_sakla(self):
        a = self.ana
        if isinstance(self, ClaudeYardimci):
            if self.sid and self.sid != a.claude_sid:
                a.claude_sid = self.sid
                self.k.oturumlari_kaydet()
        elif self.sid and a.isci_sidleri.get(self.ajan) != self.sid:
            a.isci_sidleri[self.ajan] = self.sid
            self.k.oturumlari_kaydet()

    def _sese_bildir(self, metin: str, hep: bool = False):
        """Ses açıkken işçinin durumunu sese ilet (ayara göre)."""
        a = self.ana
        if not a.ses or a.durum_notu == "kapali" or (hep and a.durum_notu != "hepsi"):
            return
        if hep:  # her adımı söylemek konuşmayı boğmasın: en çok 8 sn'de bir
            if simdi() - self._son_not < 8:
                return
            self._son_not = simdi()
        asyncio.create_task(a.ses_metin(_t("[Atölye durum bilgisi, kullanıcıya kısaca söyle] {metin}", metin=metin)))

    def yay(self, olay: dict, kaydet: bool = True):
        ev = olay.get("ev")
        if ev == "onay":
            self.ana.onayi_sese(olay, self.ad)
        elif ev == "arac":
            self._sese_bildir(_t("{isci} şimdi: {ad} {ozet}", isci=self.ad, ad=olay.get('ad'),
                                 ozet=kisa(olay.get('ozet') or '', 100)), hep=True)
        if ev == "metin":
            if (olay.get("metin") or "").strip():
                self._son = olay["metin"]
            if not self.dogrudan:
                return
        if ev in ("parca", "dusunce", "dusunce_parca") and not self.dogrudan:
            return
        if ev == "bilgi":
            return
        olay = {**olay, "kaynak": self.ajan}  # sohbette işçinin başlığıyla görünsün
        if ev == "bitti":
            # Sohbette ayrı bir "bitti" görünmez, ama tüketim kullanım ekranına girsin.
            if olay.get("jeton") or olay.get("maliyet"):
                self.k.kayda_yaz(self.ana.id, {
                    "oturum": self.ana.id, "zaman": simdi(), "ev": "kullanim", "kaynak": self.ajan, "rol": "yanki",
                    **{k: olay.get(k) for k in ("jeton", "jetonlar", "maliyet", "sure") if olay.get(k) is not None}})
            self._sid_sakla()
            f = self._bekle
            if f and not f.done():
                f.set_result((olay.get("hata"), self._son))
            return
        super().yay(olay, kaydet)

    async def sor(self, soru: str) -> str:
        if self._bekle and not self._bekle.done():
            raise RuntimeError(_t("{ad} önceki işi yapıyor", ad=self.ad))
        self._son = ""
        self._bekle = asyncio.get_running_loop().create_future()
        await self.gonder(soru, [])
        hata, metin = await self._bekle
        if hata and not metin.strip():
            raise RuntimeError(hata)
        return metin.strip() or _t("{ad} bir cevap yazmadı.", ad=self.ad)


class ClaudeYardimci(Yardimci, ClaudeOturum):
    def __init__(self, ana: "CodexOturum"):
        super().__init__(ana.k, {"id": ana.id, "ajan": "claude", "cwd": str(ana.cwd), "mod": ana.mod,
                                 "model": ana.claude_model or ASISTAN_CLAUDE_MODELI,
                                 "effort": ana.claude_effort, "sid": ana.claude_sid,
                                 "sunucu": ana.sunucu, "uzak_klasor": ana.uzak_klasor})
        self._yardimci_kur(ana)

    def rehber(self):
        if self.ana.asistan:
            return _t(CLAUDE_ASISTAN_REHBERI)
        yerel = None if self.sunucu else ajan_rehberi()
        return _t(CLAUDE_YANKI_REHBERI) + (f"\n\n{yerel}" if yerel else "")

    def _args(self):
        a = super()._args()
        tanim = {} if self.sunucu else {**cihaz_mcp_tanimlari(self.ana), **ekran_mcp_tanimi(self.ana)}
        if tanim:
            a += ["--mcp-config", json.dumps({"mcpServers": {
                ad: {"type": "stdio", **t} for ad, t in tanim.items()}}, ensure_ascii=False),
                  "--allowedTools", *(f"mcp__{ad}" for ad in tanim)]
        return a


def isci_adi(o: "Oturum") -> str:
    return ajanin_adi(o.isci)


def isciye_gore(metin: str, o: "Oturum") -> str:
    """Claude'u anan Yankı yönergesi: işi yapan başka bir ajansa onun adıyla."""
    if o.isci in ("claude", "codex"):
        return metin
    ad = isci_adi(o)
    return metin.replace("Claude Code", ad).replace("Claude", ad)


# ---------------------------------------------------------------- Codex


class CodexOturum(Oturum):
    def __init__(self, *a):
        super().__init__(*a)
        self._rid = 0
        self._bekleyen: dict[int, asyncio.Future] = {}
        self._soru_grup: dict = {}  # çok sorulu kullanıcı girdisi: istek no → bekleyen sorular, cevaplar
        self._hazir: asyncio.Future | None = None
        self.tur: str | None = None
        self._ogeler: dict[str, dict] = {}
        self.ses = False  # sesli konuşma açık mı (thread/realtime)
        self.yardimci: Yardimci | None = None  # Yankı'nın ve Asistan'ın işçisi (Claude, OpenCode, agy)
        self.isci_notu = False
        self._geri_al = False  # yazılı turun modeli bitince ses ajanınınkine dön
        self.sesle_onay = False  # sesli konuşmada "onayla / reddet" sözleri bekleyen onaya uygulanır
        self._jeton_toplam: int | None = None  # thread'in toplam jetonu (Codex bildirir)
        self._jeton_bas: int | None = None  # tur başındaki toplam
        self._ayri_toplam: dict | None = None  # thread'in toplamı, parça parça (tokenUsage.total)
        self._ayri_bas: dict | None = None
        self._tur_bas_zaman = 0.0

    def yay(self, olay: dict, kaydet: bool = True):
        super().yay(olay, kaydet)
        if olay.get("ev") == "onay":
            self.onayi_sese(olay, "Codex")

    def onayi_sese(self, olay: dict, kim: str):
        """Ses açıkken bekleyen onayı sese bildir: sesle onay açıksa kullanıcıya sorulsun."""
        if not self.ses:
            return
        ne = f"{olay.get('arac')} — {kisa(olay.get('ozet') or '', 160)}"
        if self.sesle_onay:
            metin = (_t("[Atölye: {kim} onay bekliyor: {ne}. Kullanıcıya kısaca ne için olduğunu söyle ve onaylıyor musun "
                        "diye sor; onayla, hep onayla ya da reddet diyebilir.]", kim=kim, ne=ne))
        elif self.durum_notu != "kapali":
            metin = _t("[Atölye durum bilgisi, kullanıcıya kısaca söyle] {kim} onay bekliyor: {ne}. Kullanıcı ekrandan "
                       "onaylamalı.", kim=kim, ne=ne)
        else:
            return
        asyncio.create_task(self.ses_metin(metin))

    def sesli_onay(self, metin: str):
        """Kullanıcının sesli sözü bekleyen ilk onaya karar mı? Öyleyse uygula."""
        bekleyen = self.bekleyen_onaylar()
        if not self.sesle_onay or not bekleyen:
            return
        karar = sesli_karar(metin)
        if not karar:
            return
        rid = bekleyen[0]
        istek = self.onaylar.get(rid) or (self.yardimci.onaylar.get(rid) if self.yardimci else None) or {}
        ad = {"izin": _t("izin verildi"), "hep": _t("bu oturumda hep izin verildi"), "red": _t("reddedildi")}[karar]
        asyncio.create_task(self.onayla(rid, karar))
        self.yay({"ev": "uyari", "bilgi": True, "metin": _t("Sesle {ad}: {arac}", ad=ad, arac=istek.get('arac') or _t('onay'))})
        kalan = len(bekleyen) - 1
        asyncio.create_task(self.ses_metin(
            _t("[Atölye: kullanıcının sesli kararı uygulandı, {ad}. Bunu kısaca doğrula", ad=ad)
            + (_t("; {kalan} onay daha bekliyor.", kalan=kalan) if kalan else ".") + _t(" İşi Codex'e devretme.]")))

    async def _rpc(self, yontem, params=None, bildirim=False):
        m = {"jsonrpc": "2.0", "method": yontem}
        if params is not None:
            m["params"] = params
        if bildirim:
            await self.yaz(m)
            return None
        self._rid += 1
        m["id"] = self._rid
        no = self._rid
        f = asyncio.get_running_loop().create_future()
        self._bekleyen[no] = f
        try:
            await self.yaz(m)
            return await f
        finally:
            self._bekleyen.pop(no, None)  # iptal ya da hata: bekleyen kayıt kalmasın

    def _politika(self):
        onay, sandbox = CODEX_MOD.get(self.mod, CODEX_MOD["otomatik"])
        if TERMUX and not self.sunucu:
            # Android'de bubblewrap çalışmaz (namespace izni yok); Termux zaten
            # Android'in uygulama kumunda. Onaylar politikaya göre yine sorulur.
            sandbox = "danger-full-access"
        return onay, sandbox

    async def _hazirla(self):
        if self.surec:
            return
        args = [self.komut("codex"), "app-server"]
        # Uzak oturumda Codex o makinede çalışır: bu cihazın kabuk MCP'si orada yoktur.
        mcp = {} if self.sunucu or self.istemci else cihaz_mcp_tanimlari(self)
        mcp.update(oturum_mcp_tanimi(self))
        mcp.update(ekran_mcp_tanimi(self))
        mcp.update(telefon_mcp_tanimi(self))
        mcp.update(istemci_mcp_tanimi(self))
        for ad, t in mcp.items():
            # default_tools_approval_mode: Codex Atölye'nin kendi araçları (makineler, oturumlar, cihaz_*,
            # bağlı uygulama) için hiç onay sormaz. Sorup köprünün yanıtlamasına güvenmek kırılgandı: telefonda
            # her Kira sorgusu onlarca kart çıkarıyordu. Değiştiren uzak araçları köprü kendi kartıyla sorar.
            args += ["-c", f"mcp_servers.{ad}={{command={_toml(t['command'])}, args={_toml(t['args'])}, "
                           f"startup_timeout_sec=30, tool_timeout_sec=600, default_tools_approval_mode=\"approve\"}}"]
        await self._baslat(args)
        # experimentalApi: sesli konuşma (thread/realtime/*) bu yetenekle açılır.
        await self._rpc("initialize", {"clientInfo": {"name": "atolye", "version": SURUM},
                                       "capabilities": {"experimentalApi": True}})
        await self._rpc("initialized", bildirim=True)
        onay, sandbox = self._politika()
        prm = {"cwd": self.uzak_klasor if self.sunucu else str(self.cwd), "approvalPolicy": onay, "sandbox": sandbox}
        if self.model:
            prm["model"] = self.model
        if self.asistan:
            prm["developerInstructions"] = isciye_gore(_t(ASISTAN_REHBERI), self)
            prm["config"] = {"web_search": "live"}
        elif self.yanki:
            yerel = None if self.sunucu else ajan_rehberi()
            ana = isciye_gore(_t(YANKI_CODEX_REHBERI if self.isci == "codex" else YANKI_REHBERI), self)
            prm["developerInstructions"] = ana + (f"\n\n{yerel}" if yerel else "")
        if self.asistan and self.isci == "codex":
            prm["developerInstructions"] += _t(" Bu sohbette claude_sor kapalı: işleri kendin yap.")
        if self.yanki:
            prm["developerInstructions"] += "\n\n" + self._cihaz_notu()
        if atolye_notu(self):
            prm["developerInstructions"] = (atolye_notu(self) + "\n\n" + prm.get("developerInstructions", "")).strip()
        if not self.yanki and makine_notu(self):
            prm["developerInstructions"] = (prm.get("developerInstructions", "") + "\n\n" + makine_notu(self)).strip()
        alt_notu = _t(OTURUMLAR_NOTU) if oturum_mcp_tanimi(self) else ""
        if alt_notu:
            prm["developerInstructions"] = (prm.get("developerInstructions", "") + "\n\n" + alt_notu).strip()
        sonuc = None
        if self.sid:
            try:
                sonuc = await self._rpc("thread/resume", dict(prm, threadId=self.sid))
            except RuntimeError as e:
                self.yay({"ev": "uyari", "metin": _t("oturum sürdürülemedi, yeni başlıyor: {e}", e=e)})
        if sonuc is None:
            if self.yanki:
                prm["dynamicTools"] = [_t_aciklama(CLAUDE_SOR_ARACI)]
            else:
                rehber = None if self.sunucu else ajan_rehberi()
                parcalar = [atolye_notu(self), rehber or "", makine_notu(self), alt_notu]
                if any(parcalar):
                    prm["developerInstructions"] = "\n\n".join(p for p in parcalar if p)
            sonuc = await self._rpc("thread/start", prm)
        self.sid = sonuc["thread"]["id"]
        self.k.oturumlari_kaydet()

    async def sikistir(self):
        """Bağlamı şimdi özetletir (app-server thread/compact/start); sıkıştırma ayrı bir tur olarak yürür."""
        if self.durum == "calisiyor":
            raise ValueError(_t("ajan çalışırken sıkıştırılamaz; iş bitince yeniden dene"))
        if not self.sid:  # hiç mesaj gönderilmemiş: boş bir sıkıştırma turu açılmasın
            raise ValueError(_t("Henüz sıkıştırılacak bir konuşma yok"))
        await self._hazirla()
        self._elle_sikistir = True
        self.tur_basi()
        self.durum_ver("calisiyor")
        try:
            await self._rpc("thread/compact/start", {"threadId": self.sid})
        except RuntimeError as e:
            self._elle_sikistir = False
            self.yay({"ev": "bitti", "hata": str(e)})
            self.durum_ver("bos")

    async def gonder(self, metin, ekler):
        if self.yanki and self.yazili == "claude":
            if self.durum == "calisiyor":
                raise RuntimeError(_t("çalışan bir iş var; bitmesini bekle ya da durdur"))
            if not self.sunucu and not shutil.which("claude"):
                raise RuntimeError(_t("Claude Code kurulu değil"))
            self.tur_basi()
            self.durum_ver("calisiyor")
            asyncio.create_task(self._claude_yazili(metin, ekler))
            return
        await self._hazirla()
        if self.isci_notu and self.yanki:
            self.isci_notu = False
            metin = (_t("[Atölye notu: işi yapan değişti. ") + (
                isciye_gore(_t("Bundan sonra işleri claude_sor ile Claude'a ver."), self) if self.isci != "codex"
                else _t("Bundan sonra işi sen yapıyorsun; claude_sor kapalı, Claude çalışmıyor.")) + "]\n\n" + metin)
        girdi = [{"type": "text", "text": metin}]
        for e in ekler:
            if Path(e).suffix.lower() in (".png", ".jpg", ".jpeg", ".gif", ".webp"):
                girdi.append({"type": "localImage", "path": e})
            else:
                girdi[0]["text"] += f"\n\nEk: {e}"
        if self.durum == "calisiyor" and self.tur:
            try:
                await self._rpc("turn/steer", {"threadId": self.sid, "expectedTurnId": self.tur, "input": girdi})
                return
            except RuntimeError:
                pass  # tur bu arada bitti: yeni tur aç
        self.tur_basi()
        self.durum_ver("calisiyor")
        onay, sandbox = self._politika()
        pol = {"type": {"read-only": "readOnly", "danger-full-access": "dangerFullAccess"}.get(sandbox, "workspaceWrite")}
        if pol["type"] == "workspaceWrite":
            pol["networkAccess"] = True
        prm = {"threadId": self.sid, "input": girdi, "cwd": self.uzak_klasor if self.sunucu else str(self.cwd),
               "approvalPolicy": onay, "sandboxPolicy": pol}
        if self.model:
            prm["model"] = self.model
        if self.effort:
            prm["effort"] = self.effort
        if self.yanki and (self.yazili_model or self.yazili_effort):
            # Yazılı mesajın kendi modeli; tur bitince ses ajanının modeline dönülür.
            if self.yazili_model:
                prm["model"] = self.yazili_model
            if self.yazili_effort:
                prm["effort"] = self.yazili_effort
            self._geri_al = True
        prm["summary"] = "auto"  # düşünme özetleri akışta görünsün
        try:
            sonuc = await self._rpc("turn/start", prm)
            self.tur = sonuc["turn"]["id"]
        except RuntimeError as e:
            self.yay({"ev": "bitti", "hata": str(e)})
            self.durum_ver("bos")

    # --- sesli konuşma (Codex realtime, WebRTC)
    #
    # Ses doğrudan telefonla OpenAI arasında WebRTC ile akar; köprü yalnızca
    # SDP teklifini Codex'e iletip yanıtını geri verir. Ses bu sohbetin
    # thread'ine bağlıdır: konuşmada istenen iş Codex'e devredilir, Codex aynı
    # proje klasöründe çalışır, araçlar ve onaylar sohbette her zamanki gibi görünür.

    async def ses_baslat(self, sdp: str, ses: str | None = None, dil: str | None = None,
                         model: str | None = None, sesle_onay: bool = False):
        if not sdp:
            raise ValueError(_t("SDP teklifi yok"))
        await self._hazirla()
        self.sesle_onay = sesle_onay
        if self.ses:
            try:
                await self._rpc("thread/realtime/stop", {"threadId": self.sid})
            except RuntimeError:
                pass
        prm = {"threadId": self.sid, "version": "v3", "outputModality": "audio",
               "transport": {"type": "webrtc", "sdp": sdp},
               "codexResponseHandoffMode": "bemTags", "includeStartupContext": True,
               "clientManagedHandoffs": False,
               "initialItems": [{"role": "developer",
                                 "text": isciye_gore(ses_tanitimi(dil, self.asistan, self.yanki, sesle_onay), self)}]}
        if ses:
            prm["voice"] = ses
        if model:
            prm["model"] = model  # yalnız bu konuşma için realtime modeli
        self.ses = True
        self._ses_prm = prm
        try:
            await self._rpc("thread/realtime/start", prm)
        except RuntimeError:
            self.ses = False
            raise
        # Yanıt SDP'si "thread/realtime/sdp" bildirimiyle gelir (bazen saniyeler sonra).

    async def _ses_yeniden(self, prm: dict):
        try:
            await self._rpc("thread/realtime/start", prm)
        except RuntimeError as e:
            self.ses = False
            self.yay({"ev": "ses", "tur": "hata", "metin": kisa(str(e), 1000)}, kaydet=False)

    async def ses_metin(self, metin: str):
        if self.ses and metin:
            await self._rpc("thread/realtime/appendText", {"threadId": self.sid, "text": metin})

    async def ses_bitir(self):
        if not self.ses:
            return
        self.ses = False
        try:
            await self._rpc("thread/realtime/stop", {"threadId": self.sid})
        except RuntimeError:
            pass

    async def ses_sesleri(self) -> list[str]:
        await self._hazirla()
        r = await self._rpc("thread/realtime/listVoices", {})
        v = r.get("voices") or {}
        return list(v.get("v3") or v.get("v2") or []) if isinstance(v, dict) else list(v)

    async def durdur(self):
        if self.yardimci and self.yardimci.durum == "calisiyor":
            await self.yardimci.durdur()
        if self.surec and self.tur:
            try:
                await self._rpc("turn/interrupt", {"threadId": self.sid, "turnId": self.tur})
            except RuntimeError:
                pass

    async def kapat(self, tam: bool = True):
        if self.yardimci:
            await self.yardimci.kapat(tam)
            self.yardimci = None
        await super().kapat(tam)

    def _cihaz_notu(self) -> str:
        """Ajan hangi makinelere ulaşabildiğini bilsin: kayıtlı bütün makineler ve (seçildiyse) denetlenen cihaz."""
        sunucular = {} if self.sunucu else self.k.sunucular()
        if sunucular:
            liste = ", ".join(f"{s['ad']} ({_makine_ozeti(s)['adres']})" for s in sunucular.values())
            makineler = _t(MAKINELER_NOTU, liste=liste)
        else:
            makineler = (_t("Kayıtlı makine ya da sunucu yok. Kullanıcı başka bir makineye bakmanı isterse, Atölye "
                         "Ayarlar > Sunucular'dan bir kez eklemesi gerektiğini söyle; eklenince doğrudan ulaşırsın."))
        cihaz = self._cihaz_notu_eski()
        return makineler + (f"\n\n{cihaz}" if cihaz else "")

    def _cihaz_notu_eski(self) -> str:
        if self.cihaz:
            kabuk = _t(KABUK_NOTU, cihaz=self.cihaz)
            if self.cihaz_mcp:
                adlar = ", ".join(f"cihaz_{a}" for a in self.cihaz_mcp)
                return (_t("Denetlenen cihaz: {cihaz} (SSH). Bu makinenin MCP araçları: {adlar}. LifeOS, sunucu, Folio "
                           "isteklerini önce bu araçlarla yap. ", cihaz=self.cihaz, adlar=adlar) + kabuk)
            return (_t("Denetlenen cihaz: {cihaz} (SSH); orada LifeOS MCP programı bulunamadı. ", cihaz=self.cihaz) + kabuk)
        return ""

    async def cihaz_sec(self, cihaz: str | None):
        """Asistan'ın denetlediği cihazı değiştir. Codex ve Claude yeniden başlar,
        sohbet kaldığı yerden sürer (thread/resume, --resume)."""
        if self.durum == "calisiyor":
            raise RuntimeError(_t("Asistan çalışırken cihaz değiştirilemez"))
        mcp = {}
        if cihaz:
            s = self.k.sunucular().get(cihaz)
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            mcp = await cihaz_mcp_bul(s)
        if self.ses:
            self.ses = False
            self.yay({"ev": "ses", "tur": "kapandi", "neden": _t("cihaz değişti")}, kaydet=False)
        await self.kapat()
        self.cihaz, self.cihaz_mcp = cihaz, mcp
        self.k.oturumlari_kaydet()
        self.yay({"ev": "uyari", "bilgi": True, "metin": _t("Cihaz: {cihaz}", cihaz=cihaz or _t('yok'))
                  + (_t(" · araçlar: {mcp}", mcp=', '.join(mcp)) if mcp else (_t(" · LifeOS MCP bulunamadı") if cihaz else ""))})
        return mcp

    async def _ayar_geri(self, prm: dict):
        try:
            await self._rpc("thread/settings/update", {k: v for k, v in prm.items() if v is not None or k == "model"})
        except RuntimeError:
            pass

    def bekleyen_onaylar(self) -> list[str]:
        return list(self.onaylar) + (list(self.yardimci.onaylar) if self.yardimci else [])

    async def _yardimci_al(self, model: str | None, effort: str | None, ajan: str | None = None) -> "Yardimci":
        """Bu sohbetin işçisi (Claude, OpenCode ya da agy), istenen model ve güçle. Değiştiyse süreç yeniden
        başlar, işçinin sohbeti kaldığı yerden sürer (sesle ve yazıyla verilen işler aynı sohbette)."""
        ajan = ajan or (self.isci if self.isci in YARDIMCI_SINIFLARI else "claude")
        if ajan == "claude":
            model = model or ASISTAN_CLAUDE_MODELI
        y = self.yardimci
        if y and y.ajan != ajan:
            if y.durum == "calisiyor":
                raise RuntimeError(_t("{ad} önceki işi yapıyor", ad=y.ad))
            await y.kapat(tam=False)
            self.yardimci = y = None
        if not y:
            self.yardimci = y = YARDIMCI_SINIFLARI[ajan](self)
        if (y.model, y.effort) != (model, effort):
            await y.kapat(tam=False)
            y.model, y.effort = model, effort
        return y

    async def _claude_yazili(self, metin: str, ekler: list[str]):
        """Yankı'da yazılı mesaj doğrudan Claude'a: Codex hiç çalışmaz."""
        y = self.yardimci
        hata = None
        try:
            # seçilmediyse işi yapan Claude'un modeli ve gücü
            isci_claude = self.isci == "claude"  # işçinin modeli yalnız işçi de Claude'sa geçerli
            y = await self._yardimci_al(self.yazili_model or (self.claude_model if isci_claude else None),
                                        self.yazili_effort if self.yazili_model else
                                        (self.yazili_effort or (self.claude_effort if isci_claude else None)),
                                        ajan="claude")
            if ekler:
                metin += _t("\n\nEkler (Read aracıyla bakabilirsin):\n") + "\n".join(f"- {e}" for e in ekler)
            y.dogrudan = True
            sonuc = await y.sor(metin)
            if self.ses:
                y._sese_bildir(_t("Claude yazılı işi bitirdi: {sonuc}", sonuc=kisa(sonuc, 300)))
        except Exception as e:
            hata = str(e)
        finally:
            if y:
                y.dogrudan = False
        self.tur_sonu()
        self.yay({"ev": "bitti", "hata": hata})
        self.guncelleme = simdi()
        self.durum_ver("bos")

    async def _arac_cagrisi(self, rid, prm: dict):
        """Codex'in bize verdiği araç (dynamicTools) çağrıldı."""
        try:
            if prm.get("tool") != CLAUDE_SOR or not self.yanki:
                raise RuntimeError(_t("bilinmeyen araç: {tool}", tool=prm.get('tool')))
            if self.isci not in YARDIMCI_SINIFLARI:
                raise RuntimeError(_t("Bu sohbette işi sen yapıyorsun; claude_sor kapalı"))
            soru = str((prm.get("arguments") or {}).get("soru") or "").strip()
            if not soru:
                raise RuntimeError(_t("soru boş"))
            if not self.sunucu and not shutil.which(self.komut(self.isci)):
                raise RuntimeError(_t("{ad} kurulu değil", ad=isci_adi(self)))
            y = await self._yardimci_al(self.claude_model, self.claude_effort)
            metin, basari = await y.sor(soru), True
        except Exception as e:
            metin, basari = _t("Araç hata verdi: {e}", e=e), False
        await self.yaz({"jsonrpc": "2.0", "id": rid, "result": {
            "success": basari, "contentItems": [{"type": "inputText", "text": kisa(metin, 60000)}]}})

    def _hep_mi(self, anahtar: str) -> bool:
        """Kullanıcı bu türü "Bu oturumda hep" ile açtıysa sormadan onayla."""
        istek = self.onaylar.get(anahtar) or {}
        if not self.izinli(istek.get("_hep")):
            return False
        asyncio.create_task(self.onayla(anahtar, "hep"))
        return True

    async def onayla(self, rid, karar):
        if self.kopru_karari(rid, karar):
            return
        if self.yardimci and rid in self.yardimci.onaylar:
            await self.yardimci.onayla(rid, karar)
            return
        istek = self.onaylar.get(rid)
        if not istek:
            return
        if karar == "proje":
            self.projede_hep(istek.get("_hep"))
            karar = "hep"
        if karar == "hep" and istek.get("_hep"):
            self.hep_izin.add(istek["_hep"])
        if istek.get("_tur") == "izinler":
            # Codex'in istediği ek izinler (ağ, klasör dışına yazma); "hep" bu oturum boyunca
            sonuc = ({"permissions": istek.get("_izinler") or {}, "scope": "session" if karar == "hep" else "turn"}
                     if karar in ("izin", "hep") else {"permissions": {}})
            await self.yaz({"jsonrpc": "2.0", "id": istek["_id"], "result": sonuc})
            self.onay_kapandi(rid)
            return
        if istek.get("_tur") == "mcp":
            sonuc = {"action": "accept", "content": {}} if karar in ("izin", "hep") else {"action": "decline"}
            if karar == "hep" and "session" in (istek.get("_kalici") or []):
                sonuc["_meta"] = {"persist": "session"}  # Codex de bu oturumda bir daha sormasın
            await self.yaz({"jsonrpc": "2.0", "id": istek["_id"], "result": sonuc})
            self.onay_kapandi(rid)
            return
        if istek.get("_tur") == "soru":
            sec = istek.get("_secenek") or []
            def bul(*sozler):
                return next((o for o in sec if any(z in o.lower() for z in sozler)), None)
            if karar == "hep":
                cevap = bul("session", "oturum") or bul("allow", "run", "izin") or (sec[0] if sec else "")
            elif karar == "izin":
                cevap = bul("run the tool", "allow", "run", "izin", "yes") or (sec[0] if sec else "")
            else:
                cevap = bul("cancel", "decline", "deny", "iptal", "no") or (sec[-1] if sec else "")
            grup = self._soru_grup.get(istek["_id"])
            if grup is None:  # tek soru (eski biçim)
                grup = {"kalan": {rid}, "cevap": {}}
            grup["cevap"][istek.get("_soru")] = {"answers": [cevap]}
            grup["kalan"].discard(rid)
            self.onay_kapandi(rid)
            if not grup["kalan"]:
                self._soru_grup.pop(istek["_id"], None)
                await self.yaz({"jsonrpc": "2.0", "id": istek["_id"], "result": {"answers": grup["cevap"]}})
            return
        decision = {"izin": "accept", "hep": "acceptForSession"}.get(karar, "decline")
        await self.yaz({"jsonrpc": "2.0", "id": istek["_id"], "result": {"decision": decision}})
        self.onay_kapandi(rid)

    async def isle(self, j):
        rid, yontem = j.get("id"), j.get("method")
        if rid is not None and not yontem:  # bizim isteğimize yanıt
            f = self._bekleyen.pop(rid, None)
            if f and not f.done():
                if j.get("error"):
                    f.set_exception(RuntimeError(j["error"].get("message", str(j["error"]))))
                else:
                    f.set_result(j.get("result") or {})
            return
        prm = j.get("params") or {}
        if rid is not None:  # sunucudan istek
            if yontem in ("item/commandExecution/requestApproval", "item/fileChange/requestApproval"):
                anahtar = f"cx{rid}"
                if yontem.startswith("item/commandExecution"):
                    arac, ozet = "Komut", prm.get("command") or ""
                    girdi = {"command": prm.get("command"), "cwd": prm.get("cwd")}
                else:
                    oge = self._ogeler.get(prm.get("itemId"), {})
                    arac = "Dosya değişikliği"
                    yollar = [c.get("path") for c in oge.get("changes") or []]
                    ozet = ", ".join(goreli(y, self.cwd) for y in yollar if y)
                    girdi = {"changes": oge.get("changes")}
                self.onaylar[anahtar] = {"arac": arac, "_id": rid, "_hep": arac}
                if arac == "Komut" and self.mod != "sor" and okuma_komutu(prm.get("command")):
                    # Yalnız okuyan komut (ls, cat, ssh ofis 'df -h'…): kart çıkmaz.
                    asyncio.create_task(self.onayla(anahtar, "izin"))
                    return
                if not self._hep_mi(anahtar):
                    self.yay({"ev": "onay", "rid": anahtar, "arac": arac, "ozet": kisa(ozet, 300),
                              "girdi": kisa(girdi, 60000), "neden": prm.get("reason") or ""})
            elif yontem == "item/tool/call":
                asyncio.create_task(self._arac_cagrisi(rid, prm))
            elif yontem == "mcpServer/elicitation/request" and prm.get("mode") in ("form", "openai/form", "openaiForm"):
                # MCP aracı onayı (ör. LifeOS'un değiştiren araçları) ya da sunucunun sorusu
                anahtar = f"cx{rid}"
                meta = prm.get("_meta") or {}
                # "Bu oturumda hep" o sunucunun o aracına verilir (sorusuna değil)
                hep = (f"MCP:{prm.get('serverName')}:{meta.get('tool_name')}"
                       if meta.get("codex_approval_kind") == "mcp_tool_call" else None)
                self.onaylar[anahtar] = {"arac": f"MCP: {prm.get('serverName') or '?'}", "_id": rid, "_tur": "mcp",
                                         "_hep": hep, "_kalici": meta.get("persist") or []}
                if meta.get("codex_approval_kind") == "mcp_tool_call" and (
                        sorulmayan_mcp(prm.get("serverName"))
                        or (self.dis_mcp and prm.get("serverName") == self.dis_mcp)
                        or mcp_okuma(f"mcp__{prm.get('serverName')}__{meta.get('tool_name') or ''}")):
                    # Atölye'nin makine araçları: her çağrıda sorulmaz (yıkıcı adımı ajan önce sorar).
                    asyncio.create_task(self.onayla(anahtar, "izin"))
                    return
                if self._hep_mi(anahtar):
                    return
                ozet = prm.get("message") or ""
                if meta.get("codex_approval_kind") == "mcp_tool_call":
                    # "Allow the X MCP server to run tool Y?" yerine ne yapılacağı görünsün.
                    tp = meta.get("tool_params") or {}
                    if prm.get("serverName") == "cihaz_kabuk" and tp.get("komut"):
                        ozet = f"{self.cihaz or 'cihaz'} $ {tp['komut']}"
                    else:
                        degerler = ", ".join(f"{d.get('display_name') or d.get('name')}: {d.get('value')}"
                                             for d in meta.get("tool_params_display") or [])
                        ozet = f"{meta.get('tool_name') or _t('araç')}" + (f" ({degerler})" if degerler else "")
                self.yay({"ev": "onay", "rid": anahtar, "arac": f"MCP: {prm.get('serverName') or '?'}",
                          "ozet": kisa(ozet, 300), "girdi": kisa(prm, 60000), "neden": ""})
            elif yontem == "item/tool/requestUserInput" and prm.get("questions"):
                # Bir istekte birden çok soru olabilir: her biri ayrı kart; hepsi cevaplanınca tek yanıt gider.
                sorular = prm["questions"]
                grup = {"kalan": set(), "cevap": {}}
                self._soru_grup[rid] = grup
                for i, q in enumerate(sorular):
                    secenek = [o.get("label", "") for o in q.get("options") or []]
                    anahtar = f"cx{rid}" if i == 0 else f"cx{rid}.{i}"
                    grup["kalan"].add(anahtar)
                    self.onaylar[anahtar] = {"arac": q.get("header") or "Soru", "_id": rid, "_tur": "soru",
                                             "_soru": q.get("id"), "_secenek": secenek,
                                             "_hep": f"Soru:{q.get('header') or ''}:{q.get('question') or ''}"}
                for i, q in enumerate(sorular):
                    anahtar = f"cx{rid}" if i == 0 else f"cx{rid}.{i}"
                    if self._hep_mi(anahtar):
                        continue
                    secenek = self.onaylar[anahtar]["_secenek"]
                    baslik = q.get("header") or _t("Onay")
                    if len(sorular) > 1:
                        baslik += f" ({i + 1}/{len(sorular)})"
                    self.yay({"ev": "onay", "rid": anahtar, "arac": baslik,
                              "ozet": kisa(q.get("question") or "", 300),
                              "girdi": kisa({"seçenekler": secenek}, 4000), "neden": ""})
            elif yontem == "item/permissions/requestApproval":
                # Kum içindeki Codex ağ ya da çalışma klasörü dışına erişim istiyor (ör. ssh, ~/.ssh).
                izinler = prm.get("permissions") or {}
                anahtar = f"cx{rid}"
                self.onaylar[anahtar] = {"arac": "Ek izin", "_id": rid, "_tur": "izinler", "_izinler": izinler,
                                         "_hep": "Ek izin:" + json.dumps(izinler, sort_keys=True)}
                if self._hep_mi(anahtar):
                    return
                self.yay({"ev": "onay", "rid": anahtar, "arac": _t("Ek izin"), "ozet": kisa(izin_ozeti(izinler), 300),
                          "girdi": kisa(izinler, 8000), "neden": prm.get("reason") or ""})
            else:
                # Sessizce reddetmek Codex'i "yapamıyorum"a düşürür: en azından görünsün.
                self.yay({"ev": "uyari", "metin": _t("Codex'in bir isteği desteklenmiyor ve reddedildi: {yontem}", yontem=yontem)})
                await self.yaz({"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": "desteklenmiyor"}})
            return

        oge = prm.get("item") or {}
        tur = oge.get("type")
        if yontem == "item/agentMessage/delta":
            self.yay({"ev": "parca", "anahtar": prm.get("itemId"), "metin": prm.get("delta", "")}, kaydet=False)
        elif yontem in ("item/reasoning/summaryTextDelta", "item/reasoning/textDelta"):
            self.yay({"ev": "dusunce_parca", "anahtar": prm.get("itemId"), "metin": prm.get("delta", "")}, kaydet=False)
        elif yontem == "item/reasoning/summaryPartAdded" and prm.get("summaryIndex"):
            self.yay({"ev": "dusunce_parca", "anahtar": prm.get("itemId"), "metin": "\n\n"}, kaydet=False)
        elif yontem == "item/started":
            self._ogeler[oge.get("id")] = oge
            if tur == "contextCompaction":
                self._sikistiriliyor = True  # bu sırada gelen token ölçümü sıkıştırmanın kendisinin, bağlamın değil
                self.yay({"ev": "sikistiriliyor"}, kaydet=False)
            if tur == "commandExecution":
                komut = oge.get("command", "")
                m = re.match(r"^\S*?(?:ba|z)?sh -lc '(.*)'$", komut, re.S)
                # commandActions: Codex komutun ne yaptığını ayrıca bildirir (read/search/listFiles/unknown);
                # kod şehri okuma ve aramayı gerçek dosyaya/bölgeye götürür.
                eylemler = [{k: x.get(k) for k in ("type", "path", "query", "name") if x.get(k) is not None}
                            for x in oge.get("commandActions") or [] if isinstance(x, dict)]
                self.yay({"ev": "arac", "aid": oge.get("id"), "ad": "Komut", "ozet": kisa(m.group(1) if m else komut, 200),
                          "girdi": kisa({"command": komut, **({"eylemler": eylemler[:20]} if eylemler else {})})})
            elif tur == "fileChange":
                yollar = [goreli(c.get("path", ""), self.cwd) for c in oge.get("changes") or []]
                self.yay({"ev": "arac", "aid": oge.get("id"), "ad": "Düzenle", "ozet": ", ".join(yollar),
                          "girdi": kisa({"changes": oge.get("changes")}, 60000)})
            elif tur == "dynamicToolCall" and oge.get("tool") == CLAUDE_SOR:
                soru = (oge.get("arguments") or {}).get("soru") if isinstance(oge.get("arguments"), dict) else None
                self.yay({"ev": "arac", "aid": oge.get("id"),
                          "ad": "Claude'a sor" if self.isci == "claude" else _t("İş: {ad}", ad=isci_adi(self)),
                          "ozet": kisa(soru or "", 200), "girdi": kisa(oge.get("arguments"))})
            elif tur in ("mcpToolCall", "webSearch", "dynamicToolCall"):
                ad = {"mcpToolCall": oge.get("server") or "MCP", "webSearch": "Web araması"}.get(tur, tur)
                self.yay({"ev": "arac", "aid": oge.get("id"), "ad": ad,
                          "ozet": kisa(oge.get("query") or oge.get("tool") or "", 200), "girdi": kisa(oge)})
        elif yontem == "item/completed":
            self._ogeler.pop(oge.get("id"), None)
            if tur == "agentMessage" and (oge.get("text") or "").strip():
                self.yay({"ev": "metin", "anahtar": oge.get("id"), "metin": oge["text"]})
            elif tur == "commandExecution":
                self.yay({"ev": "arac_sonuc", "aid": oge.get("id"),
                          "hata": oge.get("exitCode") not in (0, None) or oge.get("status") == "failed",
                          "cikti": kisa(oge.get("aggregatedOutput") or "")})
            elif tur == "fileChange":
                for c in oge.get("changes") or []:
                    self.dosya(c.get("path"))
                self.yay({"ev": "arac_sonuc", "aid": oge.get("id"), "hata": oge.get("status") == "failed", "cikti": ""})
            elif tur in ("mcpToolCall", "webSearch", "dynamicToolCall"):
                cikti = oge.get("result") or oge.get("error") or ""
                if tur == "dynamicToolCall":
                    cikti = "\n".join(c.get("text", "") for c in oge.get("contentItems") or [] if isinstance(c, dict))
                self.yay({"ev": "arac_sonuc", "aid": oge.get("id"),
                          "hata": oge.get("status") == "failed" or oge.get("success") is False,
                          "cikti": kisa(cikti)})
            elif tur == "reasoning":
                parcalar = oge.get("summary") or oge.get("content") or []
                metin = "\n\n".join(p if isinstance(p, str) else (p or {}).get("text", "") for p in parcalar)
                self.yay({"ev": "dusunce", "anahtar": oge.get("id"), "metin": metin})
            elif tur == "imageGeneration" and oge.get("savedPath"):
                self.dosya(oge["savedPath"], "yeni")
            elif tur == "contextCompaction":
                # Codex bağlamı özetledi (elle "Sıkıştır" ya da eşikte kendiliğinden): sohbette satır olur.
                once = (getattr(self, "baglam", None) or {}).get("kullanilan")
                self.yay({"ev": "sikistirildi", "tetik": "manual" if getattr(self, "_elle_sikistir", False) else "auto",
                          "once": once, "sonra": None})
                self._elle_sikistir = False
                self._sikistiriliyor = False
        elif yontem == "serverRequest/resolved":
            r = prm.get("requestId")
            self.onay_kapandi(f"cx{r}")
        elif yontem == "thread/tokenUsage/updated":
            tu = prm.get("tokenUsage") or {}
            toplam = int((tu.get("total") or {}).get("totalTokens") or 0)
            if self._jeton_bas is None:
                self._jeton_bas = toplam - int((tu.get("last") or {}).get("totalTokens") or 0)
            self._jeton_toplam = toplam
            t, son = tu.get("total") or {}, tu.get("last") or {}
            if self._ayri_bas is None:
                self._ayri_bas = {k: int(t.get(k) or 0) - int(son.get(k) or 0) for k in t}
            self._ayri_toplam = {k: int(t.get(k) or 0) for k in t}
            # Bağlam doluluğu (uygulamadaki yüzde çipi): son isteğin girdisi + çıktısı ≈ bağlamdaki token.
            # Codex ayar yoksa bağlamın %90'ında kendiliğinden sıkıştırır.
            ust = tu.get("modelContextWindow") or prm.get("modelContextWindow")
            kul = int(son.get("totalTokens") or 0)
            if ust and kul and not getattr(self, "_sikistiriliyor", False):
                self.baglam = {"kullanilan": kul, "ust": int(ust), "yuzde": round(kul * 100 / int(ust)),
                               "sikistirma": int(int(ust) * 0.9)}
                self.yay({"ev": "baglam", **self.baglam}, kaydet=False)
        elif yontem == "account/rateLimits/updated":
            pencereler = codex_kota_pencereleri(prm.get("rateLimits") or {})
            if pencereler:
                self.k.kota_ver("codex", pencereler)
        elif yontem == "error" and not prm.get("willRetry"):
            self.yay({"ev": "uyari", "metin": kisa((prm.get("error") or {}).get("message", ""), 1000)})
        elif yontem.startswith("thread/realtime/"):
            if prm.get("threadId") not in (None, self.sid):
                return
            alt = yontem[len("thread/realtime/"):]
            if alt == "sdp":
                self.yay({"ev": "ses", "tur": "sdp", "sdp": prm.get("sdp", "")}, kaydet=False)
            elif alt == "started":
                self.yay({"ev": "ses", "tur": "basladi"}, kaydet=False)
            elif alt == "transcript/delta":
                self.yay({"ev": "ses", "tur": "parca", "rol": prm.get("role"), "metin": prm.get("delta", "")},
                         kaydet=False)
            elif alt == "transcript/done":
                metin = (prm.get("text") or "").strip()
                rol = prm.get("role")
                self.yay({"ev": "ses", "tur": "bitti", "rol": rol, "metin": metin}, kaydet=False)
                if metin and rol == "user" and self.asistan and self.baslik == "Asistan":
                    self.k.baslik_ver(self, metin)
                if metin and rol == "user":
                    self.sesli_onay(metin)
                if metin:  # konuşma sohbet geçmişine de yazılsın
                    self.yay({"ev": "kullanici", "metin": metin, "ekler": [], "sesli": True} if rol == "user"
                             else {"ev": "metin", "anahtar": f"ses{simdi()}", "metin": metin, "sesli": True})
            elif alt == "error":
                ileti = prm.get("message") or ""
                eski = getattr(self, "_ses_prm", None)
                if eski and eski.get("voice") and "voice" in ileti and "not supported" in ileti:
                    # Seçilen ses bu protokolde yok: aynı teklifle varsayılan sesle yeniden başlat.
                    yeni = {k: v for k, v in eski.items() if k != "voice"}
                    self._ses_prm = yeni
                    self.yay({"ev": "ses", "tur": "bilgi",
                              "metin": _t("{voice} sesi desteklenmiyor; varsayılan ses kullanılıyor.", voice=eski['voice'])},
                             kaydet=False)
                    asyncio.create_task(self._ses_yeniden(yeni))
                    return
                self.yay({"ev": "ses", "tur": "hata", "metin": kisa(ileti, 1000)}, kaydet=False)
            elif alt == "closed":
                self.ses = False
                self.yay({"ev": "ses", "tur": "kapandi", "neden": prm.get("reason")}, kaydet=False)
        elif yontem == "turn/started":
            # Sesli konuşmadan devredilen işler turu bizim dışımızda başlatır.
            t = prm.get("turn") or {}
            if t.get("id"):
                self.tur = t["id"]
            self._jeton_bas = self._jeton_toplam
            self._ayri_bas = self._ayri_toplam
            self._tur_bas_zaman = simdi()
            if self.durum != "calisiyor":
                self.tur_basi()
                self.durum_ver("calisiyor")
        elif yontem == "turn/completed":
            t = prm.get("turn") or {}
            hata = None
            if t.get("status") == "failed":
                hata = ((t.get("error") or {}).get("message")) or _t("tur başarısız")
            elif t.get("status") == "interrupted":
                hata = "durduruldu"
            self.tur = None
            if self._geri_al:
                self._geri_al = False
                geri = {"threadId": self.sid, "model": self.model, "effort": self.effort}
                asyncio.create_task(self._ayar_geri(geri))
            self.tur_sonu()
            jeton = (self._jeton_toplam - self._jeton_bas
                     if self._jeton_toplam is not None and self._jeton_bas is not None else None)
            self._jeton_bas = self._jeton_toplam
            ayri = None
            if self._ayri_toplam is not None and self._ayri_bas is not None:
                f = {k: v - self._ayri_bas.get(k, 0) for k, v in self._ayri_toplam.items()}
                # Codex'te inputTokens önbellekten gelenleri de içerir.
                ayri = jetonlar(giris=f.get("inputTokens", 0) - f.get("cachedInputTokens", 0),
                                cikis=f.get("outputTokens"), onbellek_okuma=f.get("cachedInputTokens"),
                                onbellek_yazma=f.get("cacheWriteInputTokens"), akil=f.get("reasoningOutputTokens"))
            self._ayri_bas = self._ayri_toplam
            sure = int((simdi() - self._tur_bas_zaman) * 1000) if self._tur_bas_zaman else None
            self.yay({"ev": "bitti", "hata": hata, "jeton": jeton or None, "jetonlar": ayri, "sure": sure})
            self.guncelleme = simdi()
            self.durum_ver("bos")


def cli_mcp_sunuculari() -> dict[str, dict]:
    """Bu cihazda Claude'un (~/.claude.json) ve Codex'in (~/.codex/config.toml) ayarlarındaki stdio MCP'ler."""
    sonuc: dict[str, dict] = {}

    def ekle(ad, t):
        if not isinstance(t, dict) or not t.get("command") or t.get("url") or t.get("type") not in (None, "stdio"):
            return
        sonuc.setdefault(ad, {"command": str(t["command"]), "args": [str(x) for x in t.get("args") or []],
                              "env": dict(t.get("env") or {})})
    try:
        ev = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home())
        for ad, t in (json.loads((ev / ".claude.json").read_text()).get("mcpServers") or {}).items():
            ekle(ad, t)
    except (OSError, ValueError):
        pass
    try:
        import tomllib
        ev = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
        for ad, t in (tomllib.loads((ev / "config.toml").read_text()).get("mcp_servers") or {}).items():
            ekle(ad, t)
    except (OSError, ValueError, ImportError):
        pass
    return sonuc


def cli_varsayilani(ajan: str) -> tuple[str | None, str | None]:
    """Ajanın kendi ayarındaki model ve düşünme düzeyi: Claude ~/.claude/settings.json, Codex
    ~/.codex/config.toml, Antigravity ~/.gemini/antigravity-cli/settings.json ("Ad (Düzey)")."""
    try:
        if ajan == "claude":
            ev = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
            d = json.loads((ev / "settings.json").read_text())
            return d.get("model") or os.environ.get("ANTHROPIC_MODEL"), d.get("effortLevel")
        if ajan == "codex":
            import tomllib
            ev = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
            d = tomllib.loads((ev / "config.toml").read_text())
            return d.get("model"), d.get("model_reasoning_effort")
        if ajan == "opencode":
            ev = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "opencode"
            for ad in ("opencode.json", "opencode.jsonc", "config.json"):
                if (ev / ad).is_file():
                    metin = re.sub(r"^\s*//.*$", "", (ev / ad).read_text(), flags=re.M)
                    return json.loads(metin).get("model"), None
            return None, None
        if ajan == "agy":
            d = json.loads((Path.home() / ".gemini" / "antigravity-cli" / "settings.json").read_text())
            ad = str(d.get("model") or "")
            m = re.match(r"^(.*?)\s*\((\w+)\)$", ad)
            return (m.group(1), m.group(2).lower()) if m else (ad or None, None)
    except (OSError, ValueError, ImportError):
        pass
    return None, None


_AGY_MODELLER: tuple[float, list] | None = None
_OPENCODE_MODELLER: tuple[float, list] | None = None


async def opencode_modelleri() -> list[dict]:
    """`opencode models`: girişi yapılmış sağlayıcıların "sağlayıcı/model" satırları."""
    global _OPENCODE_MODELLER
    if _OPENCODE_MODELLER and simdi() - _OPENCODE_MODELLER[0] < 600:
        return _OPENCODE_MODELLER[1]
    yol = shutil.which("opencode")
    if not yol:
        return []
    kod, out, _ = await calistir([yol, "models"], sure=60)
    if kod != 0:
        return []
    liste = []
    for satir in ANSI.sub("", out).splitlines():
        kimlik = satir.strip()
        if not re.match(r"^[\w.-]+/\S+$", kimlik):
            continue
        saglayici, model = kimlik.split("/", 1)
        liste.append({"id": kimlik, "ad": model, "aciklama": saglayici, "effortlar": [],
                      "varsayilan_effort": None})
    _OPENCODE_MODELLER = (simdi(), liste)
    return liste


def surumlu_ad(kimlik: str, ad: str) -> str:
    """Adında sürüm yoksa kimliktekini ekler: gemini-4-neon "Gemini Neon" → "Gemini 4 Neon"."""
    if re.search(r"\d", ad):
        return ad
    e = re.match(r"^([a-z]+)-(\d+(?:[.-]\d+)?)-", kimlik)
    if not e:
        return ad
    surum = e.group(2).replace("-", ".")
    ilk, _, kalan = ad.partition(" ")
    return f"{ilk} {surum} {kalan}".strip() if ilk.lower() == e.group(1) else f"{ad} {surum}"


async def agy_modelleri() -> list[dict]:
    """`agy models`: "gemini-4-neon-high<TAB>Gemini 4 Neon (High)" satırları; düşünme düzeyi adın sonunda.
    Model başına bir satır, düzeyleri effort olarak."""
    global _AGY_MODELLER
    if _AGY_MODELLER and simdi() - _AGY_MODELLER[0] < 600:
        return _AGY_MODELLER[1]
    yol = shutil.which("agy")
    if not yol:
        return []
    kod, out, _ = await calistir([yol, "models"], sure=40)
    modeller: dict[str, dict] = {}
    for satir in out.splitlines():
        if "\t" not in satir:
            continue
        kimlik, ad = satir.split("\t", 1)
        m = re.match(r"^(.*)-(low|medium|high|xhigh|max)$", kimlik.strip())
        taban, duzey = (m.group(1), m.group(2)) if m else (kimlik.strip(), None)
        x = modeller.setdefault(taban, {"id": taban, "ad": re.sub(r"\s*\(.*\)$", "", ad.strip()),
                                         "aciklama": "Antigravity", "effortlar": [], "varsayilan_effort": None})
        if duzey and duzey not in x["effortlar"]:
            x["effortlar"].append(duzey)
    for x in modeller.values():
        x["varsayilan_effort"] = "high" if "high" in x["effortlar"] else (x["effortlar"] or [None])[0]
        x["ad"] = surumlu_ad(x["id"], x["ad"])
    _AGY_MODELLER = (simdi(), list(modeller.values()))
    return _AGY_MODELLER[1]


# --- Antigravity (agy): Agent Client Protocol (ACP) üzerinden. `agy acp` stdio'da JSON-RPC konuşur:
# session/new|load, session/prompt (tur sonunda döner), session/update bildirimleri (metin, düşünce, araç
# çağrıları), session/request_permission istekleri (Allow / Deny), session/cancel.

AGY_MOD = {"sor": "default", "duzenle": "accept-edits", "otomatik": "auto", "plan": "plan", "serbest": "auto",
           "inceleme": "default"}
# agy'nin araç adları → Atölye'nin bildiği adlar (sohbet, kod şehri ve izinler aynı adı kullanır)
AGY_ARAC = {
    "write_file": "Write", "write_to_file": "Write", "create_file": "Write",
    "edit_file": "Edit", "replace_file_content": "Edit", "multi_replace_file_content": "Edit",
    "read_file": "Read", "view_file": "Read", "view_file_outline": "Read",
    "list_dir": "LS", "list_directory": "LS", "grep_search": "Grep", "find_by_name": "Glob", "codebase_search": "Grep",
    "run_command": "Bash", "send_command_input": "Bash",
    "search_web": "WebSearch", "read_url_content": "WebFetch", "browser": "WebFetch",
}


def agy_girdi(args: dict, konumlar: list) -> dict:
    """agy'nin araç argümanlarını Atölye'nin anahtarlarına çevirir (file_path, command, content…)."""
    a = args or {}
    yol = (a.get("Path") or a.get("TargetFile") or a.get("AbsolutePath") or a.get("FilePath")
           or a.get("SearchPath") or a.get("DirectoryPath")
           or ((konumlar or [{}])[0].get("path") if konumlar else None))
    g = {}
    if yol:
        g["file_path"] = yol
    for kaynak, hedef in (("CommandLine", "command"), ("Content", "content"), ("CodeContent", "content"),
                          ("Query", "query"), ("Pattern", "pattern"), ("Url", "url")):
        if a.get(kaynak):
            g[hedef] = a[kaynak]
    if "ReplacementChunks" in a:
        chunks = a.get("ReplacementChunks") or []
        g["old_string"] = "\n".join(str(c.get("TargetContent", "")) for c in chunks if isinstance(c, dict))
        g["new_string"] = "\n".join(str(c.get("ReplacementContent", "")) for c in chunks if isinstance(c, dict))
    elif a.get("TargetContent") is not None:
        g["old_string"], g["new_string"] = a.get("TargetContent"), a.get("ReplacementContent", "")
    return g or dict(a)


class AcpOturum(Oturum):
    """Agent Client Protocol (ACP) konuşan ajanların ortak sürücüsü. Alt sınıf komutu, kipi, modeli
    ve araç adlarını verir (Antigravity, OpenCode)."""

    def __init__(self, k, veri):
        super().__init__(k, veri)
        self._rid = 0
        self._bekleyen: dict[int, asyncio.Future] = {}
        self._soru_grup: dict = {}  # çok sorulu kullanıcı girdisi: istek no → bekleyen sorular, cevaplar
        self._yukleniyor = False
        self._metin_anahtar: str | None = None
        self._metin = ""
        self._dusunce_anahtar: str | None = None
        self._dusunce = ""
        self._gorulen: set[str] = set()
        self._tur_gorevi: asyncio.Task | None = None

    async def _rpc(self, yontem, params=None, bildirim=False):
        m = {"jsonrpc": "2.0", "method": yontem, "params": params or {}}
        if bildirim:
            await self.yaz(m)
            return None
        self._rid += 1
        m["id"] = self._rid
        no = self._rid
        f = asyncio.get_running_loop().create_future()
        self._bekleyen[no] = f
        try:
            await self.yaz(m)
            return await f
        finally:
            self._bekleyen.pop(no, None)  # iptal ya da hata: bekleyen kayıt kalmasın

    async def _oku(self):
        await super()._oku()
        for f in self._bekleyen.values():  # süreç kapandı: bekleyen istekler boşa beklemesin
            if not f.done():
                f.set_exception(RuntimeError(_t("{ajan} kapandı", ajan=ajanin_adi(self.ajan))))
        self._bekleyen.clear()

    def _mcp(self) -> list[dict]:
        # Antigravity, Claude'un ve Codex'in ayarlarındaki MCP'leri (Kira, Folio, LifeOS…) okumaz: bu cihazdaki
        # oturumda onlar da verilir. Uzakta agy o makinenin kendi ayarıyla çalışır.
        tanim = {} if self.sunucu or self.istemci else cli_mcp_sunuculari()
        tanim.update({} if self.sunucu or self.istemci else cihaz_mcp_tanimlari(self))
        tanim.update(oturum_mcp_tanimi(self))
        tanim.update(ekran_mcp_tanimi(self))
        tanim.update(telefon_mcp_tanimi(self))
        tanim.update(istemci_mcp_tanimi(self))
        return [{"name": ad, "command": t["command"], "args": t["args"],
                 "env": [{"name": k, "value": str(v)} for k, v in (t.get("env") or {}).items()]}
                for ad, t in tanim.items()]

    async def _hazirla(self):
        if self.surec:
            return
        cwd = str(self.cwd)
        if self.sunucu:  # ACP mutlak yol ister: uzaktaki klasörün tam yolu
            s = self.k.sunucular().get(self.sunucu)
            if not s:
                raise ValueError(_t("sunucu bulunamadı: {sunucu}", sunucu=self.sunucu))
            kod, out, err = await calistir(uzak_komut(s, self.uzak_klasor or "~", ["pwd"]), sure=25)
            if kod != 0:
                raise RuntimeError(kisa(err.strip(), 300) or _t("uzak klasör bulunamadı"))
            cwd = out.strip().splitlines()[-1]
        await self._baslat(self._acp_komut())
        await self._rpc("initialize", {"protocolVersion": 1, "clientInfo": {"name": "atolye", "version": SURUM},
                                       "clientCapabilities": {"fs": {"readTextFile": False, "writeTextFile": False},
                                                              "terminal": False}})
        prm = {"cwd": cwd, "mcpServers": self._mcp()}
        self._acp_sonuc: dict = {}  # session/new|load yanıtı (OpenCode: configOptions, şu anki model)
        if self.sid:
            self._yukleniyor = True  # eski konuşma yeniden oynatılır: sohbette zaten var
            try:
                self._acp_sonuc = await self._rpc("session/load", dict(prm, sessionId=self.sid)) or {}
            except RuntimeError as e:
                self.yay({"ev": "uyari", "metin": _t("oturum sürdürülemedi, yeni başlıyor: {e}", e=e)})
                self.sid = None
            finally:
                self._yukleniyor = False
        if not self.sid:
            r = await self._rpc("session/new", prm)
            self._acp_sonuc = r or {}
            self.sid = r.get("sessionId")
            self._ilk_not = atolye_notu(self)  # ACP'de sistem istemi yok: ilk mesajın başına eklenir
            self.k.oturumlari_kaydet()
        await self._oturum_ayarla()

    def _acp_komut(self) -> list[str]:
        return [self.komut("agy"), "acp"]

    def _arac_adi(self, ad: str, baslik: str, tur: str) -> str:
        """Ajanın araç adı → Atölye'nin bildiği ad (sohbet, kod şehri ve izinler aynı adı kullanır)."""
        return AGY_ARAC.get(ad, ad or baslik or "Araç")

    def _girdi(self, args: dict, konumlar: list, tur: str = "") -> dict:
        return agy_girdi(args, konumlar)

    async def _oturum_ayarla(self):
        try:
            await self._rpc("session/set_mode", {"sessionId": self.sid, "modeId": AGY_MOD.get(self.mod, "default")})
        except RuntimeError:
            pass
        if self.model:
            model = f"{self.model}-{self.effort}" if self.effort and not self.model.endswith(f"-{self.effort}") else self.model
            try:
                await self._rpc("session/set_model", {"sessionId": self.sid, "modelId": model})
            except RuntimeError as e:
                self.yay({"ev": "uyari", "metin": _t("model seçilemedi ({model}): {e}", model=model, e=e)})

    async def gonder(self, metin, ekler):
        if self.durum == "calisiyor":
            raise RuntimeError(_t("çalışan bir iş var; bitmesini bekle ya da durdur"))
        if ekler:
            metin += "\n\nEkler (okuyabilirsin):\n" + "\n".join(f"- {e}" for e in ekler)
        self.tur_basi()
        self.durum_ver("calisiyor")
        self._tur_gorevi = asyncio.create_task(self._tur(metin))

    async def _tur(self, metin):
        hata, kullanim, bas = None, {}, simdi()
        try:
            await self._hazirla()
            if (not_ := getattr(self, "_ilk_not", "")):
                self._ilk_not = ""
                metin = _t("[Atölye'nin notu, kullanıcı görmez]\n{not_}\n\n[Kullanıcının mesajı]\n{metin}", not_=not_, metin=metin)
            r = await self._rpc("session/prompt", {"sessionId": self.sid, "prompt": [{"type": "text", "text": metin}]})
            kullanim = r.get("usage") or {}
            if r.get("stopReason") not in (None, "end_turn", "cancelled"):
                hata = f"durdu: {r.get('stopReason')}"
        except Exception as e:
            hata = str(e) or type(e).__name__
        self._metni_kapat()
        for rid in list(self.onaylar):
            self.onay_kapandi(rid)
        self.tur_sonu()
        jeton = kullanim.get("totalTokens") or (kullanim.get("inputTokens", 0) + kullanim.get("outputTokens", 0))
        ayri = jetonlar(giris=(kullanim["inputTokens"] - (kullanim.get("cachedReadTokens") or 0)
                               if kullanim.get("inputTokens") is not None else None),
                        cikis=kullanim.get("outputTokens"), onbellek_okuma=kullanim.get("cachedReadTokens"),
                        onbellek_yazma=kullanim.get("cachedWriteTokens"), akil=kullanim.get("thoughtTokens"))
        # sure öteki ajanlar gibi milisaniye (önceden saniyeydi; kullanım ekranı ms toplar)
        self.yay({"ev": "bitti", "hata": hata, "jeton": jeton or None, "jetonlar": ayri,
                  "sure": int((simdi() - bas) * 1000)})
        self.durum_ver("bos")

    async def durdur(self):
        if self.surec and self.sid:
            for rid, istek in list(self.onaylar.items()):
                await self.yaz({"jsonrpc": "2.0", "id": istek["_id"], "result": {"outcome": {"outcome": "cancelled"}}})
                self.onay_kapandi(rid)
            await self._rpc("session/cancel", {"sessionId": self.sid}, bildirim=True)

    def _metni_kapat(self):
        if self._dusunce:
            self.yay({"ev": "dusunce", "anahtar": self._dusunce_anahtar, "metin": self._dusunce})
        if self._metin:
            self.yay({"ev": "metin", "anahtar": self._metin_anahtar, "metin": self._metin})
        self._metin = self._dusunce = ""
        self._metin_anahtar = self._dusunce_anahtar = None

    def _guncelleme(self, u: dict):
        t = u.get("sessionUpdate")
        if t == "agent_message_chunk":
            parca = (u.get("content") or {}).get("text") or ""
            if self._dusunce:
                self.yay({"ev": "dusunce", "anahtar": self._dusunce_anahtar, "metin": self._dusunce})
                self._dusunce, self._dusunce_anahtar = "", None
            if self._metin_anahtar is None:
                self._metin_anahtar = uuid.uuid4().hex[:10]
            self._metin += parca
            self.yay({"ev": "parca", "anahtar": self._metin_anahtar, "metin": parca}, kaydet=False)
        elif t == "agent_thought_chunk":
            parca = (u.get("content") or {}).get("text") or ""
            if self._dusunce_anahtar is None:
                self._dusunce_anahtar = uuid.uuid4().hex[:10]
            self._dusunce += parca
            self.yay({"ev": "dusunce_parca", "anahtar": self._dusunce_anahtar, "metin": parca}, kaydet=False)
        elif t in ("tool_call", "tool_call_update"):
            aid = u.get("toolCallId") or ""
            ad = self._arac_adi(u.get("name") or "", u.get("title") or "", u.get("kind") or "")
            girdi = self._girdi(u.get("args") or u.get("rawInput") or {}, u.get("locations") or [], u.get("kind") or "")
            if aid not in self._gorulen and u.get("status") == "pending" and not (u.get("args") or u.get("rawInput")):
                return  # girdisi henüz yok (OpenCode önce boş bildirir): dolunca gösterilir
            if aid not in self._gorulen:
                self._gorulen.add(aid)
                self._metni_kapat()
                if ad == "call_mcp_tool":
                    a = u.get("args") or {}
                    ad = f"mcp__{a.get('ServerName', '?')}__{a.get('ToolName', '?')}"
                self.yay({"ev": "arac", "aid": aid, "ad": ad,
                          "ozet": arac_ozeti(ad, girdi, self.cwd) or kisa(u.get("title") or "", 200),
                          "girdi": kisa(girdi, 60000)})
            durum = u.get("status")
            if durum in ("completed", "failed"):
                cikti = u.get("rawOutput")
                if isinstance(cikti, dict):
                    cikti = cikti.get("output") or cikti.get("error") or json.dumps(cikti, ensure_ascii=False)
                self.yay({"ev": "arac_sonuc", "aid": aid, "hata": durum == "failed", "cikti": kisa(cikti or "")})
                if durum == "completed" and (u.get("kind") == "edit" or ad in ("Write", "Edit")):
                    self.dosya(girdi.get("file_path"))
        elif t == "session_info_update" and u.get("title") and self.baslik == self.cwd.name:
            self.k.baslik_ver(self, u["title"])

    def _izin(self, no, prm: dict):
        tc = prm.get("toolCall") or {}
        args = tc.get("args") or tc.get("rawInput") or {}
        ad = self._arac_adi(tc.get("name") or "", tc.get("title") or "", tc.get("kind") or "")
        girdi = self._girdi(args, tc.get("locations") or [], tc.get("kind") or "")
        if ad == "call_mcp_tool":
            ad = f"mcp__{args.get('ServerName', '?')}__{args.get('ToolName', '?')}"
        anahtar = f"agy{no}"
        self.onaylar[anahtar] = {"arac": ad, "_id": no, "_secenek": prm.get("options") or []}
        sunucu = ad.split("__")[1] if ad.startswith("mcp__") else None
        if (self.mod == "serbest" or self.izinli(ad) or sorulmayan_mcp(sunucu)
                or (sunucu and sunucu == self.dis_mcp) or mcp_okuma(ad)
                or (ad == "Bash" and self.mod != "sor" and okuma_komutu(girdi.get("command")))):
            asyncio.create_task(self.onayla(anahtar, "izin"))
            return
        self.yay({"ev": "onay", "rid": anahtar, "arac": ad,
                  "ozet": arac_ozeti(ad, girdi, self.cwd) or kisa(tc.get("title") or "", 300),
                  "girdi": kisa(girdi, 60000), "neden": ""})

    async def onayla(self, rid, karar):
        if self.kopru_karari(rid, karar):
            return
        istek = self.onaylar.get(rid)
        if not istek:
            return
        if karar == "proje":
            self.projede_hep(istek["arac"])
            karar = "hep"
        if karar == "hep":
            self.hep_izin.add(istek["arac"])
        turler = {"izin": ["allow_once", "allow_always"], "hep": ["allow_always", "allow_once"]}.get(
            karar, ["reject_once", "reject_always"])
        secim = next((o for t in turler for o in istek["_secenek"] if o.get("kind") == t), None)
        sonuc = ({"outcome": {"outcome": "selected", "optionId": secim["optionId"]}} if secim
                 else {"outcome": {"outcome": "cancelled"}})
        await self.yaz({"jsonrpc": "2.0", "id": istek["_id"], "result": sonuc})
        self.onay_kapandi(rid)

    async def isle(self, j):
        if "id" in j and "method" not in j:
            f = self._bekleyen.pop(j["id"], None)
            if f and not f.done():
                if j.get("error"):
                    f.set_exception(RuntimeError(j["error"].get("message") or str(j["error"])))
                else:
                    f.set_result(j.get("result") or {})
            return
        yontem, prm = j.get("method"), j.get("params") or {}
        if yontem == "session/update":
            if not self._yukleniyor:
                self._guncelleme(prm.get("update") or {})
        elif yontem == "session/request_permission" and "id" in j:
            self._izin(j["id"], prm)
        elif "id" in j:
            await self.yaz({"jsonrpc": "2.0", "id": j["id"], "error": {"code": -32601, "message": "desteklenmiyor"}})

    async def kapat(self, tam: bool = True):
        if self._tur_gorevi and not self._tur_gorevi.done():
            self._tur_gorevi.cancel()
        await super().kapat(tam)


AgyOturum = AcpOturum  # Antigravity: tabanın kendi davranışı


# --- OpenCode: `opencode acp` (ACP). Kip ve izinler OPENCODE_CONFIG_CONTENT ile verilir (oturum
# başına süreç, ayar değişince yeniden açılır); model "sağlayıcı/model" adıyla config'te. Sağlayıcı
# girişi OpenCode'un kendisinde (`opencode auth login`, uygulamada terminal açılır).

# Atölye kipi → (OpenCode ajanı, izinler). Okuma komutlarını köprü kendisi onaylar (okuma_komutu).
OPENCODE_MOD = {
    "sor": ("build", {"edit": "ask", "bash": "ask", "webfetch": "ask"}),
    "duzenle": ("build", {"edit": "allow", "bash": "ask", "webfetch": "ask"}),
    "otomatik": ("build", {"edit": "allow", "bash": "ask", "webfetch": "allow"}),
    "serbest": ("build", {"edit": "allow", "bash": "allow", "webfetch": "allow"}),
    "plan": ("plan", {"edit": "deny", "bash": "ask", "webfetch": "allow"}),
    "inceleme": ("build", {"edit": "deny", "bash": "ask", "webfetch": "allow"}),
}
OPENCODE_ARAC = {
    "read": "Read", "edit": "Edit", "multiedit": "MultiEdit", "patch": "Edit", "apply_patch": "Edit",
    "write": "Write", "bash": "Bash", "shell": "Bash", "grep": "Grep", "glob": "Glob", "list": "LS", "ls": "LS",
    "webfetch": "WebFetch", "websearch": "WebSearch", "codesearch": "WebSearch", "todowrite": "TodoWrite",
    "todoread": "TodoWrite", "task": "Task",
}
OPENCODE_TUR = {"read": "Read", "edit": "Edit", "execute": "Bash", "search": "Grep", "fetch": "WebFetch"}


def opencode_girdi(args: dict, konumlar: list, tur: str = "") -> dict:
    """OpenCode'un araç argümanları (camelCase) → Atölye'nin anahtarları."""
    a = args if isinstance(args, dict) else {}
    g = dict(a)
    for kaynak, hedef in (("filePath", "file_path"), ("oldString", "old_string"), ("newString", "new_string"),
                          ("command", "command"), ("pattern", "pattern"), ("url", "url"), ("content", "content"),
                          ("query", "query")):
        if a.get(kaynak) is not None:
            g[hedef] = a[kaynak]
    if a.get("path") and "file_path" not in g and tur in ("read", "edit", "delete"):
        g["file_path"] = a["path"]  # okuma ve düzenleme: yol dosyanın kendisi (aramada klasör)
    if "file_path" not in g and konumlar and tur in ("read", "edit", "delete"):
        yol = (konumlar[0] or {}).get("path")
        if yol:
            g["file_path"] = yol
    return g


def opencode_ayari(o: "Oturum") -> dict:
    ajan_adi, izin = OPENCODE_MOD.get(o.mod, OPENCODE_MOD["otomatik"])
    d = {"$schema": "https://opencode.ai/config.json", "permission": izin}
    if o.model:
        d["model"] = o.model
    return d


# OpenCode'a sağlayıcı girişi: `opencode serve`in integration API'si (v2). Köprü sunucuyu gerektiğinde
# 127.0.0.1'de, rastgele parolayla açar; cihaz girişinde bağlantı ve kod uygulamaya gider, anahtar
# yapıştırılabilir. Kimlik bilgisi OpenCode'un kendi veritabanına yazılır, köprü saklamaz.
OPENCODE_ONCELIKLI = ["opencode", "github-copilot", "openai", "anthropic", "openrouter", "google", "xai",
                      "deepseek", "groq", "mistral"]


def acp_secenek(sonuc: dict, kimlik: str) -> str | None:
    """ACP configOptions içindeki bir seçeneğin şu anki değeri (ör. "model")."""
    for c in (sonuc or {}).get("configOptions") or []:
        if isinstance(c, dict) and (c.get("id") == kimlik or c.get("category") == kimlik):
            return c.get("currentValue")
    return None


def opencode_varsayilani_kaydet(model: str):
    try:
        yol = EV / "opencode-varsayilan.json"
        if not yol.is_file() or json.loads(yol.read_text()).get("model") != model:
            yol.write_text(json.dumps({"model": model, "zaman": simdi()}))
    except (OSError, ValueError):
        pass


async def opencode_varsayilani() -> str | None:
    """OpenCode'un ayarı yoksa kendi seçtiği model: son oturumdan öğrenilen; hiç yoksa OpenCode'a kısa bir
    ACP bağlantısıyla sorulur (oturum açıp currentValue okunur, süreç kapatılır)."""
    try:
        return json.loads((EV / "opencode-varsayilan.json").read_text()).get("model")
    except (OSError, ValueError):
        pass
    yol = shutil.which("opencode")
    if not yol:
        return None
    p = await asyncio.create_subprocess_exec(yol, "acp", cwd=str(Path.home()), stdin=asyncio.subprocess.PIPE,
                                             stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
                                             limit=16 * 1024 * 1024, start_new_session=True)
    try:
        async def rpc(no, yontem, prm):
            p.stdin.write((json.dumps({"jsonrpc": "2.0", "id": no, "method": yontem, "params": prm}) + "\n").encode())
            await p.stdin.drain()
            while True:
                j = json.loads(await p.stdout.readline() or b"{}")
                if not j:
                    return {}
                if j.get("id") == no and "method" not in j:
                    return j.get("result") or {}
        await asyncio.wait_for(rpc(1, "initialize", {"protocolVersion": 1, "clientCapabilities": {}}), 60)
        r = await asyncio.wait_for(rpc(2, "session/new", {"cwd": str(Path.home()), "mcpServers": []}), 60)
        model = acp_secenek(r, "model")
        if model:
            opencode_varsayilani_kaydet(model)
        return model
    except (asyncio.TimeoutError, ValueError, OSError):
        return None
    finally:
        await grubu_kapat(p)


class OpencodeGiris:
    def __init__(self):
        self.surec: asyncio.subprocess.Process | None = None
        self.port = 0
        self.parola = ""
        self.son = 0.0
        self._bekci: asyncio.Task | None = None

    async def _http(self, yontem: str, yol: str, govde=None, sure: float = 30) -> tuple[int, dict]:
        import urllib.request
        import urllib.error
        istek = urllib.request.Request(
            f"http://127.0.0.1:{self.port}{yol}", method=yontem,
            data=None if govde is None else json.dumps(govde).encode(),
            headers={"Authorization": "Basic " + base64.b64encode(f"opencode:{self.parola}".encode()).decode(),
                     "Content-Type": "application/json"})

        def yap():
            try:
                with urllib.request.urlopen(istek, timeout=sure) as y:
                    ham = y.read()
                    return y.status, (json.loads(ham) if ham else {})
            except urllib.error.HTTPError as e:
                try:
                    return e.code, json.loads(e.read() or b"{}")
                except ValueError:
                    return e.code, {}
        return await asyncio.to_thread(yap)

    async def hazir(self):
        self.son = simdi()
        if self.surec and self.surec.returncode is None:
            return
        yol = shutil.which("opencode")
        if not yol:
            raise RuntimeError(_t("OpenCode bu makinede kurulu değil"))
        with socket.socket() as k:
            k.bind(("127.0.0.1", 0))
            self.port = k.getsockname()[1]
        self.parola = secrets.token_urlsafe(24)
        self.surec = await asyncio.create_subprocess_exec(
            yol, "serve", "--hostname", "127.0.0.1", "--port", str(self.port), cwd=str(Path.home()),
            env={**os.environ, "OPENCODE_SERVER_PASSWORD": self.parola},
            stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL,
            start_new_session=True)
        for _ in range(120):  # ilk açılış sağlayıcı kataloğunu da yükler
            await asyncio.sleep(0.5)
            if self.surec.returncode is not None:
                raise RuntimeError(_t("OpenCode sunucusu açılamadı"))
            try:
                kod, _ = await self._http("GET", "/api/integration", sure=5)
                if kod == 200:
                    break
            except OSError:
                continue
        else:
            await self.kapat()
            raise RuntimeError(_t("OpenCode sunucusu yanıt vermedi"))
        if not self._bekci or self._bekci.done():
            self._bekci = asyncio.create_task(self._bekle())
        # OpenCode 1.19 giriş API'sini değiştirdi (inputs, /api/integration/attempt/...): şemadan anla.
        try:
            kod, doc = await self._http("GET", "/doc", sure=10)
            self.yeni_api = kod == 200 and "/api/integration/attempt/{attemptID}" in (doc.get("paths") or {})
        except (OSError, ValueError):
            self.yeni_api = False

    async def _bekle(self):
        while self.surec and self.surec.returncode is None:
            await asyncio.sleep(60)
            if simdi() - self.son > 900:  # 15 dk kullanılmadıysa kapat
                await self.kapat()

    async def kapat(self):
        s, self.surec = self.surec, None
        if s:
            await grubu_kapat(s)

    async def _api(self, yontem: str, yol: str, govde=None) -> dict:
        await self.hazir()
        kod, d = await self._http(yontem, yol, govde)
        if kod == 404 and "NotFound" in str(d.get("_tag")):
            await self._http("GET", "/api/integration")  # katalog tembel yüklenir: bir kez listele, yeniden dene
            kod, d = await self._http(yontem, yol, govde)
        if kod >= 400:
            raise RuntimeError(d.get("message") or _t("OpenCode yanıtı {kod}", kod=kod))
        return d.get("data", d) if isinstance(d, dict) else {}

    async def entegrasyonlar(self) -> list[dict]:
        liste = []
        ham = await self._api("GET", "/api/integration") or []
        # Açılışta önce yalnız katalog (anahtar) gelir; cihaz/tarayıcı girişini eklentiler biraz sonra ekler.
        def girisliler(h):
            return {x.get("id") for x in h if any(m.get("type") == "oauth" for m in x.get("methods") or [])}
        onceki = girisliler(ham)
        for _ in range(20):  # cihaz/tarayıcı yöntemleri gelip iki okumada değişmeyene dek (en çok ~10 sn)
            await asyncio.sleep(0.5)
            ham = await self._api("GET", "/api/integration") or []
            simdiki = girisliler(ham)
            if simdiki and simdiki == onceki:
                break
            onceki = simdiki
        for x in ham:
            yontemler = []
            for m in x.get("methods") or []:
                if m.get("type") == "key":
                    yontemler.append({"tur": "anahtar", "etiket": m.get("label") or _t("API anahtarı"),
                                      "form": opencode_formu(m)})
                elif m.get("type") == "oauth":
                    yontemler.append({"tur": "oauth", "id": m.get("id"), "etiket": m.get("label") or _t("Giriş"),
                                      "form": opencode_formu(m)})
            if yontemler:
                liste.append({"id": x["id"], "ad": x.get("name") or x["id"], "yontemler": yontemler,
                              "bagli": any(c.get("type") == "credential" for c in x.get("connections") or [])})
        sira = {k: i for i, k in enumerate(OPENCODE_ONCELIKLI)}
        liste.sort(key=lambda e: (sira.get(e["id"], 99), e["ad"].lower()))
        return liste

    async def anahtar(self, eid: str, anahtar: str, cevap: dict | None):
        if not anahtar.strip():
            raise ValueError(_t("anahtar boş"))
        govde = {"key": anahtar.strip()}
        if cevap and not getattr(self, "yeni_api", False):
            govde["answer"] = cevap  # 1.19 öncesi; yenisi fazladan alanı reddeder
        await self._api("POST", f"/api/integration/{urllib.parse.quote(eid)}/connect/key", govde)

    async def baslat(self, eid: str, yontem: str, cevap: dict | None) -> dict:
        if getattr(self, "yeni_api", False):
            govde = {"methodID": yontem, "inputs": {k: str(v) for k, v in (cevap or {}).items()}}
        else:
            govde = {"methodID": yontem, **({"answer": cevap} if cevap else {})}
        d = await self._api("POST", f"/api/integration/{urllib.parse.quote(eid)}/connect/oauth", govde)
        talimat = d.get("instructions") or ""
        m = re.search(r"code:?\s*([A-Z0-9][A-Z0-9-]{3,})", talimat, re.I)
        return {"deneme": d.get("attemptID"), "url": d.get("url"), "talimat": talimat,
                "kod": m.group(1) if m else None, "mod": d.get("mode"), "yapistir": bool(d.get("paste"))}

    def _deneme_yolu(self, eid: str, deneme: str) -> str:
        if getattr(self, "yeni_api", False):
            return f"/api/integration/attempt/{urllib.parse.quote(deneme)}"
        return f"/api/integration/{urllib.parse.quote(eid)}/connect/oauth/{urllib.parse.quote(deneme)}"

    async def durum(self, eid: str, deneme: str) -> dict:
        d = await self._api("GET", self._deneme_yolu(eid, deneme))
        return {"durum": d.get("status"), "mesaj": d.get("message")}

    async def tamamla(self, eid: str, deneme: str, kod: str | None):
        govde = {"code": kod} if kod or not getattr(self, "yeni_api", False) else {}
        await self._api("POST", self._deneme_yolu(eid, deneme) + "/complete", govde)

    async def iptal(self, eid: str, deneme: str):
        try:
            await self._api("DELETE", self._deneme_yolu(eid, deneme))
        except RuntimeError:
            pass


def opencode_formu(m: dict) -> list[dict]:
    """Yöntemin sorduğu ek bilgiler, uygulamanın beklediği biçimde ({key, title, placeholder, options, when}).
    OpenCode 1.19 öncesi "form", sonrası "prompts" ({type: text|select, key, message, options[label,value,hint]})."""
    if m.get("form"):
        return m["form"]
    out = []
    for p in m.get("prompts") or []:
        if not p.get("key"):
            continue
        f = {"key": p["key"], "title": p.get("message") or p["key"]}
        if p.get("placeholder"):
            f["placeholder"] = p["placeholder"]
        if p.get("type") == "select":
            f["options"] = [{"label": o.get("label") or o.get("value"), "value": o.get("value"),
                             **({"description": o["hint"]} if o.get("hint") else {})} for o in p.get("options") or []]
        if p.get("when"):
            f["when"] = p["when"]
        out.append(f)
    return out


OPENCODE_GIRIS = OpencodeGiris()


class OpencodeOturum(AcpOturum):
    def _acp_komut(self) -> list[str]:
        # env ile: yerelde de SSH'li sunucuda da aynı biçimde çalışır
        return ["env", "OPENCODE_CONFIG_CONTENT=" + json.dumps(opencode_ayari(self), ensure_ascii=False),
                self.komut("opencode"), "acp"]

    def _arac_adi(self, ad: str, baslik: str, tur: str) -> str:
        b = (ad or baslik or "").strip()
        return OPENCODE_ARAC.get(b.lower()) or OPENCODE_TUR.get(tur) or b or "Araç"

    def _girdi(self, args: dict, konumlar: list, tur: str = "") -> dict:
        return opencode_girdi(args, konumlar, tur)

    async def _oturum_ayarla(self):
        # OpenCode'un kendi seçtiği model (ayarda model yoksa): uygulama "Varsayılan" yerine adını göstersin
        su_an = acp_secenek(self._acp_sonuc, "model")
        if su_an and not self.model:
            opencode_varsayilani_kaydet(su_an)
        ajan_adi = OPENCODE_MOD.get(self.mod, OPENCODE_MOD["otomatik"])[0]
        for secenek, deger in (("mode", ajan_adi), ("model", self.model), ("effort", self.effort)):
            if not deger:
                continue
            try:  # sürdürülen oturum kendi kayıtlı seçimiyle açılır: seçim her açılışta yeniden verilir
                await self._rpc("session/set_config_option",
                                {"sessionId": self.sid, "configId": secenek, "value": deger})
            except RuntimeError as e:
                if secenek == "model":
                    self.yay({"ev": "uyari", "metin": _t("model seçilemedi ({deger}): {e}", deger=deger, e=e)})


SURUCULER = {"claude": ClaudeOturum, "codex": CodexOturum, "agy": AgyOturum, "opencode": OpencodeOturum}

SES_DILLERI = {
    "tr": "Yalnızca Türkçe konuş; kullanıcı başka dilde konuşsa da Türkçe cevap ver.",
    "en": "Speak only English, even if the user speaks another language.",
    "": "Kullanıcı hangi dilde konuşuyorsa o dilde cevap ver.",
}


_RED = ("reddet", "onaylama", "izin verme", "iptal", "vazgeç", "yapma", "etme", "durdur", "hayır", "istemiyorum",
        "deny", "cancel", "reject")
_IZIN = ("onayla", "onaylıyorum", "onay ver", "izin ver", "kabul ediyorum", "kabul et", "approve", "allow")
_KISA_EVET = ("evet", "tamam", "olur", "yap", "devam", "yes", "ok", "okay")
_KISA_HAYIR = ("hayır", "yok", "no")


def sesli_karar(metin: str) -> str | None:
    """Kullanıcının sesli sözünden onay kararı: "izin", "hep", "red" ya da None.
    Açık sözler her uzunlukta, "evet/hayır" gibi kısa cevaplar yalnız en çok üç
    kelimelik bir söz olarak sayılır (uzun cümlenin içindeki "evet" sayılmaz)."""
    t = metin.replace("I", "ı").replace("İ", "i").lower()
    t = re.sub(r"[^\wçğıöşü ]+", " ", t)
    kelimeler = t.split()
    if not kelimeler:
        return None
    t = " " + " ".join(kelimeler) + " "
    # "onaylama" içinde "onayla" geçer: önce ret sözlerine bak
    if any(f" {s}" in t for s in _RED) or (len(kelimeler) <= 3 and set(kelimeler) & set(_KISA_HAYIR)):
        return "red"
    hep = any(s in t for s in (" hep ", " her zaman", " oturum boyunca", " hepsine", " hepsini", " always "))
    if any(f" {s}" in t for s in _IZIN) or (len(kelimeler) <= 3 and set(kelimeler) & set(_KISA_EVET)):
        return "hep" if hep else "izin"
    return None


def ses_tanitimi(dil: str | None, asistan: bool = False, yanki: bool = False, sesle_onay: bool = False) -> str:
    return _ses_tanitimi(dil, asistan, yanki) + (
        _t(" Atölye sana \"onay bekliyor\" diye bildirdiğinde kullanıcıya kısaca ne için onay istendiğini söyle "
        "ve \"onaylıyor musun?\" diye sor. Kullanıcının onayla, hep onayla ya da reddet cevabını Atölye kendisi "
        "uygular; bu cevabı Codex'e iş olarak devretme, yalnız kısaca karşılık ver.")
        if sesle_onay else "")


def _ses_tanitimi(dil: str | None, asistan: bool = False, yanki: bool = False) -> str:
    if asistan:
        return (
            _t("Adın Yankı. Atölye uygulamasında kullanıcının genel asistanı olarak sesli konuşuyorsun; bir projede "
            "değilsin. ")
            + SES_DILLERI.get(dil or "tr", SES_DILLERI["tr"])
            + _t(" Kısa ve doğal konuş. Bilgi, ajanda, not, makinelerin ve sunucuların durumu gibi işleri Codex'e "
            "devret; Codex kullanıcının kayıtlı bütün makinelerine ve sunucularına SSH ile, oradaki MCP'lere "
            "(LifeOS, LifeOS Folio…) doğrudan ulaşır ve web araması yapar, ağır işleri Claude'a verir. Kullanıcıdan "
            "cihaz seçmesini ya da bağlanmasını isteme; makine adını Codex'e aynen ilet. "
            "Uzun işlerde kullanıcıya beklediğini kısaca söyle. Onay gereken adımları kullanıcı ekrandan onaylar.")
        )
    if yanki:
        return (
            _t("Adın Yankı. Atölye uygulamasında, bir yazılım projesinde kullanıcıyla sesli konuşuyorsun. ")
            + SES_DILLERI.get(dil or "tr", SES_DILLERI["tr"])
            + _t(" Kısa ve doğal konuş; kod, yol ya da uzun çıktı okuma, özetle. İstenen her işi Codex'e "
            "devret; Codex dosya düzenleme ve üretme işlerini Claude'a yaptırır, bu dakikalar sürebilir, "
            "kullanıcıya beklediğini kısaca söyle. Yapılanlar ekranda sohbette görünür; onayları kullanıcı "
            "ekrandan verir.")
        )
    return (
        _t("Atölye uygulamasında, telefondaki bir yazılım projesinde kullanıcıyla sesli konuşuyorsun. ")
        + SES_DILLERI.get(dil or "tr", SES_DILLERI["tr"])
        + _t(" Kısa ve doğal konuş; kod, yol ya da uzun çıktı okuma, özetle. "
        "Dosya okuma, kod yazma, komut çalıştırma gibi işleri Codex'e devret; "
        "Codex'in yaptıkları ekranda sohbette görünür. Onay gereken adımları kullanıcı ekrandan onaylar.")
    )

# --- Gemini Live sesi: Codex'in realtime sesine ücretsiz katmanı olan seçenek. Ses doğrudan uygulamayla
# Google arasında akar; anahtar köprüde kalır (Ayarlar > Kimlikler, GEMINI_API_KEY). Köprü her oturum için
# bir kez kullanılan kısa ömürlü bir jeton alır; oturumun bütün ayarı (yönerge, araçlar, ses) jetona kilitlidir.
# Gemini işi kendisi yapmaz: "ise_ver" ile sohbetin ajanına verir, sonucu Atölye ona yazıyla bildirir.

GEMINI_SES_MODELI = os.environ.get("ATOLYE_GEMINI_SES_MODELI") or "gemini-live-1"
GEMINI_JETON_ADRESI = "https://generativelanguage.googleapis.com/v1beta/auth_tokens"
GEMINI_SES_ADRESI = ("wss://generativelanguage.googleapis.com/ws/"
                     "google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained")


def gemini_anahtari() -> str | None:
    return (kimlik_oku().get("anahtarlar") or {}).get("GEMINI_API_KEY") or os.environ.get("GEMINI_API_KEY") or None


def gemini_tanitimi(o: "Oturum", dil: str | None, sesle_onay: bool) -> str:
    ajan = ajanin_adi(o.ajan)
    if o.yanki and o.isci != "codex":
        ajan = _t("{ajan} (işi {isci} yapar)", ajan=ajan, isci=isci_adi(o))
    metin = (
        _t("Adın Yankı. Atölye uygulamasında kullanıcıyla sesli konuşuyorsun. ")
        + _t(SES_DILLERI.get(dil or "tr", SES_DILLERI["tr"]))
        + _t(" Kısa ve doğal konuş; kod, dosya yolu ya da uzun çıktı okuma, özetle. Bu sohbetin ajanı {ajan}. "
             "Kullanıcının istediği her işi (dosya, kod, komut, bilgisayarı ya da telefonu kullanma, makineler, "
             "sunucular, araştırma, bu projeyle ilgili sorular) ise_ver aracıyla, kullanıcının sözleriyle ve bütün "
             "ayrıntısıyla ajana ver; kendin yapmaya çalışma, sonuç uydurma. Aracı çağırınca kullanıcıya kısaca "
             "işi verdiğini söyle. Ajan çalışırken yeni bir iş gelirse onu da ise_ver ile ver, sıraya girer; "
             "kullanıcı vazgeçerse durdur aracını çağır. Atölye sana \"[Atölye]\" ile başlayan bilgiler yollar: "
             "işin bittiğini ve sonucunu, onay beklendiğini, hatayı. Bunları kullanıcıya iki üç kısa cümleyle "
             "söyle; liste ya da kod okuma, gerekirse ayrıntının sohbette olduğunu söyle. Selamlaşma, saat, "
             "genel sohbet gibi kısa şeyleri kendin cevapla.", ajan=ajan))
    if sesle_onay:
        metin += _t(" Onay beklendiğinde ne için istendiğini kısaca söyle ve \"onaylıyor musun?\" diye sor; "
                    "kullanıcının cevabını onay_ver aracıyla ilet (izin, hep ya da red). Emin değilsen tekrar sor.")
    else:
        metin += _t(" Onay gereken adımları kullanıcı ekrandan dokunarak verir; sen onay verme.")
    return metin


def gemini_kurulumu(o: "Oturum", ses: str | None, dil: str | None, sesle_onay: bool, model: str) -> dict:
    araclar = [
        {"name": "ise_ver",
         "description": _t("İşi sohbetin ajanına verir; hemen döner. Sonucu Atölye sonra \"[Atölye]\" iletisiyle "
                           "bildirir."),
         "parameters": {"type": "object", "properties": {
             "istek": {"type": "string", "description": _t("Kullanıcının istediği iş, onun sözleriyle ve bütün "
                                                           "ayrıntısıyla.")}},
             "required": ["istek"]}},
        {"name": "durdur", "description": _t("Ajanın şu an yaptığı işi durdurur."),
         "parameters": {"type": "object", "properties": {}}},
    ]
    if sesle_onay:
        araclar.append({"name": "onay_ver", "description": _t("Bekleyen onaya kullanıcının cevabını verir."),
                        "parameters": {"type": "object", "properties": {
                            "karar": {"type": "string", "enum": ["izin", "hep", "red"]}}, "required": ["karar"]}})
    gen: dict = {"responseModalities": ["AUDIO"]}
    if ses:
        gen["speechConfig"] = {"voiceConfig": {"prebuiltVoiceConfig": {"voiceName": ses}}}
    return {"model": f"models/{model}", "generationConfig": gen,
            "systemInstruction": {"parts": [{"text": gemini_tanitimi(o, dil, sesle_onay)}]},
            "tools": [{"functionDeclarations": araclar}],
            # televizyon ya da odadaki başka bir konuşma soru sayılmasın
            "realtimeInputConfig": {"automaticActivityDetection": {"startOfSpeechSensitivity": "START_SENSITIVITY_LOW"}},
            "inputAudioTranscription": {}, "outputAudioTranscription": {}}


def _gemini_zaman(saniye: float) -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + saniye))


def gemini_jetonu_al(anahtar: str, kurulum: dict) -> str:
    """Bir kez kullanılan, 30 dakikalık Live jetonu (yeni oturum 2 dakika içinde açılmalı)."""
    import urllib.error
    import urllib.request
    govde = {"uses": 1, "expireTime": _gemini_zaman(30 * 60), "newSessionExpireTime": _gemini_zaman(120),
             "bidiGenerateContentSetup": kurulum}
    istek = urllib.request.Request(GEMINI_JETON_ADRESI, data=json.dumps(govde, ensure_ascii=False).encode(),
                                   method="POST", headers={"x-goog-api-key": anahtar,
                                                           "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(istek, timeout=20) as y:
            d = json.loads(y.read().decode())
    except urllib.error.HTTPError as e:
        try:
            ileti = (json.loads(e.read().decode()).get("error") or {}).get("message") or str(e)
        except ValueError:
            ileti = str(e)
        raise RuntimeError(_t("Gemini jeton vermedi: {e}", e=kisa(ileti, 300))) from None
    except OSError as e:
        raise RuntimeError(_t("Gemini'ye ulaşılamadı: {e}", e=e)) from None
    if not d.get("name"):
        raise RuntimeError(_t("Gemini jeton vermedi"))
    return d["name"]


EFFORT_ADLARI = {"low": "Düşük", "medium": "Orta", "high": "Yüksek", "xhigh": "Çok yüksek",
                 "max": "En yüksek", "ultra": "Ultra", "minimal": "En az", "none": "Yok"}

CLAUDE_MODELLERI = [
    {"id": "opus", "ad": "Opus", "aciklama": "En güçlü, karmaşık işler"},
    {"id": "sonnet", "ad": "Sonnet", "aciklama": "Hızlı ve dengeli"},
    {"id": "fable", "ad": "Fable", "aciklama": "Uzun ve derin işler"},
    {"id": "haiku", "ad": "Haiku", "aciklama": "En hızlı, basit işler"},
]
# Bağlı uygulamaların Claude modeli; kullanıcı Ayarlar › Bağlı uygulamalar'dan değiştirir. Folio (dilekçe, dosya):
# kullanıcının isteğiyle (22.12.2026) en güçlü model, yüksek eforla.
DIS_MODELLER = {p: {"model": "opus", "effort": "high"} for p in ("com.erkanoz.evrak_convert", "com.erkanoz.lifeos_ofis")}
CLAUDE_EFFORTLARI = ["low", "medium", "high", "xhigh", "max"]


# ---------------------------------------------------------------- köprü


AKIS_SINIRI = 4 * 1024 * 1024


class _AcpYardimci(Yardimci):
    """ACP konuşan işçi (OpenCode, Antigravity). ACP'de sistem istemi yok: rehber ilk mesajın başına eklenir."""

    def _acp_yardimci_veri(self, ana: "CodexOturum", ajan: str) -> dict:
        return {"id": ana.id, "ajan": ajan, "cwd": str(ana.cwd), "mod": ana.mod, "model": ana.claude_model,
                "effort": ana.claude_effort, "sid": ana.isci_sidleri.get(ajan),
                "sunucu": ana.sunucu, "uzak_klasor": ana.uzak_klasor}

    def rehber(self) -> str:
        r = _t(CLAUDE_ASISTAN_REHBERI if self.ana.asistan else CLAUDE_YANKI_REHBERI)
        yerel = None if self.sunucu or self.ana.asistan else ajan_rehberi()
        return r + (f"\n\n{yerel}" if yerel else "")

    def _mcp(self) -> list[dict]:
        a = self.ana
        tanim = {} if self.sunucu else {**cli_mcp_sunuculari(), **cihaz_mcp_tanimlari(a), **ekran_mcp_tanimi(a)}
        return [{"name": ad, "command": t["command"], "args": t["args"],
                 "env": [{"name": k, "value": str(v)} for k, v in (t.get("env") or {}).items()]}
                for ad, t in tanim.items()]

    async def _hazirla(self):
        yeni = not self.surec and not self.sid
        await super()._hazirla()
        if yeni:
            self._ilk_not = "\n\n".join(p for p in (self.rehber(), getattr(self, "_ilk_not", "")) if p)


class OpencodeYardimci(_AcpYardimci, OpencodeOturum):
    def __init__(self, ana: "CodexOturum"):
        super().__init__(ana.k, self._acp_yardimci_veri(ana, "opencode"))
        self._yardimci_kur(ana)


class AgyYardimci(_AcpYardimci, AcpOturum):
    def __init__(self, ana: "CodexOturum"):
        super().__init__(ana.k, self._acp_yardimci_veri(ana, "agy"))
        self._yardimci_kur(ana)


YARDIMCI_SINIFLARI: dict[str, type] = {"claude": ClaudeYardimci, "opencode": OpencodeYardimci,
                                       "agy": AgyYardimci}
ISCILER = ("codex", *YARDIMCI_SINIFLARI)


class _BosTasima:
    """Devralınmış bağlantının yerine websockets'e verilen taşıma: yazılanlar ve abort() boşa düşer."""

    def can_write_eof(self):
        return False

    def is_closing(self):
        return True

    def get_extra_info(self, ad, varsayilan=None):
        return varsayilan

    def __getattr__(self, ad):
        return lambda *a, **k: None


async def dosya_akit(tr, p: Path, boyut: int, basliklar: Headers):
    """Büyük dosyayı HTTP yanıtı olarak parça parça yazar (akış denetimiyle); bitince bağlantıyı düzgün kapatır
    (close: tampon boşalınca FIN, abort gibi veri atmaz)."""
    try:
        bas = "HTTP/1.1 200 OK\r\n" + "".join(f"{k}: {v}\r\n" for k, v in basliklar.raw_items())
        tr.write((bas + f"Content-Length: {boyut}\r\nConnection: close\r\n\r\n").encode())
        with open(p, "rb") as f:
            while (parca := await asyncio.to_thread(f.read, 1 << 20)):
                if tr.is_closing():
                    return
                tr.write(parca)
                while tr.get_write_buffer_size() > (4 << 20) and not tr.is_closing():
                    await asyncio.sleep(0.05)
        tr.close()
    except Exception:
        tr.abort()


class Kopru:
    def __init__(self, token: str):
        self.token = token
        # Dosya/sayfa adreslerindeki anahtar: ana anahtardan türetilir ama ondan geri çıkarılamaz. Önizlenen
        # HTML'deki betik adresi okusa da köprüyü yönetemez, yalnız çalışma kökündeki dosyaları okuyabilir.
        self.onizleme = hashlib.sha256(f"atolye-onizleme:{token}".encode()).hexdigest()[:32]
        self.port: int | None = None  # ana() verir; yan oturum aracı köprüye bununla bağlanır
        self.istemciler: set = set()
        # Atölye'nin izniyle bağlanan başka uygulamaların bağlantıları: ws → paket adı.
        self.dis: dict = {}
        self._mcp_no = 0
        self._mcp_bekleyen: dict[int, tuple[str, asyncio.Future]] = {}  # no → (oturum, cevap)
        self._tek_turlar: dict[tuple[int, object], asyncio.subprocess.Process] = {}  # (id(ws), no) → süreç
        # Olay sırası: her yayına artan bir numara verilir, son olaylar tamponda
        # durur. Bağlantısı kopan uygulama "son gördüğüm şu" der, arası yeniden
        # gönderilir. Kimlik köprü her açıldığında değişir (sıra baştan başlar).
        self.kimlik = secrets.token_hex(6)
        self.sira = 0
        self.tampon: deque[tuple[int, str]] = deque()
        self._tampon_boy = 0
        self._kilitler: dict = {}  # istemci → gönderim kilidi (sıra bozulmasın)
        self._cihaz_bekleyen: dict[str, asyncio.Future] = {}  # telefon kontrolü: rid → uygulamanın yanıtı
        EKRAN.durdur_cb = self.ekran_durdur
        # Bekleyen onaylar: (oturum, rid) → onay olayı. Uygulama yeniden
        # açılınca ya da bağlanınca bu listeyle bildirimi ve widget'ı tazeler.
        self.acik_onaylar: dict[tuple, dict] = {}
        self.oturumlar: dict[str, Oturum] = {}
        self.kotalar: dict[str, list] = {}
        self._kota_okundu = 0.0
        self._kota_gorevi: asyncio.Task | None = None
        self._codex_modelleri: tuple[float, list] | None = None
        self._kur: dict | None = None      # çalışan ya da son biten kurulum
        self._skur: dict[str, dict] = {}   # sunucu adı → çalışan ya da son biten sunucu kurulumu
        self._giris: dict | None = None    # çalışan ya da son biten giriş akışı
        # Ajan → (hata, zaman): bir oturum giriş hatasıyla düştüyse (anahtar iptal, 401…). Dosya var diye
        # "giriş var" görünmesin; başarılı bir tur ya da yeniden giriş bunu siler.
        self.giris_sorunlari: dict[str, tuple[str, float]] = {}
        self.terminaller: dict[str, Terminal] = {}
        self.tuneller: dict[str, Tunel] = {}  # sunucu adı → başka makinedeki köprüye tünel
        self.adb_kanali: AdbKanali | None = None  # telefonda: adb'yi bir makineye açan kanal (köprüler arası)
        self._adb_kilidi = asyncio.Lock()
        self._uygulama_izinleri: dict[str, asyncio.Future] = {}  # sorulan uygulama izni (kimlik → kullanıcının kararı)
        self._adb_izin_verildi = False  # Atölye'nin kablosuz hata ayıklamayı kendisi açma izni (bu çalışmada verildi)
        self._adb_sunulan: dict | None = None  # makinede: telefondan gelen adb kanalı {port, ws}
        self._ts_sunucu = None  # Tailscale adresindeki dinleyici (websockets Server)
        self._ts_ip: str | None = None
        self._ts_kimlik: dict[str, tuple[float, bool]] = {}  # tailnet IP → (zaman, aynı hesap mı)
        (EV / "kayit").mkdir(parents=True, exist_ok=True)
        KOK.mkdir(parents=True, exist_ok=True)
        self._yukle()
        self._kotalari_yukle()

    # --- kalıcılık

    def _yukle(self):
        f = EV / "oturumlar.json"
        try:
            for v in json.loads(f.read_text()):
                if v.get("ajan") in SURUCULER:
                    self.oturumlar[v["id"]] = SURUCULER[v["ajan"]](self, v)
        except (OSError, ValueError):
            pass

    def _kotalari_yukle(self):
        try:
            v = json.loads((EV / "kotalar.json").read_text())
            if isinstance(v, dict):
                self.kotalar = {k: p for k, p in v.items() if isinstance(p, list)}
        except (OSError, ValueError):
            pass

    # --- zamanlanmış işler
    #
    # Belirli saatte (seçilen günlerde) yeni bir oturum açıp istemi gönderir.
    # Sonuç her zamanki gibi sohbete ve bildirime düşer. Kayıt: EV/zamanlanmis.json
    # [{id, ad, saat "SS:DD", gunler [0=Pzt..6=Paz], ajan, cwd, sunucu, uzak_klasor,
    #   mod, metin, acik, son}]

    def zamanlanmislar(self) -> list[dict]:
        try:
            return json.loads((EV / "zamanlanmis.json").read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return []

    def _zaman_yaz(self, liste: list[dict]):
        f = EV / "zamanlanmis.json"
        gecici = f.with_suffix(".tmp")
        gecici.write_text(json.dumps(liste, ensure_ascii=False, indent=1), encoding="utf-8")
        gecici.replace(f)

    def zaman_kaydet(self, is_: dict) -> dict:
        if not re.match(r"^([01]\d|2[0-3]):[0-5]\d$", is_.get("saat") or ""):
            raise ValueError(_t("saat SS:DD biçiminde olmalı"))
        if is_.get("ajan") not in SURUCULER:
            raise ValueError(_t("bilinmeyen ajan"))
        if not (is_.get("metin") or "").strip():
            raise ValueError(_t("istem boş"))
        gunler = sorted({int(g) for g in is_.get("gunler") or range(7) if 0 <= int(g) <= 6})
        if not is_.get("sunucu"):
            guvenli_yol(is_.get("cwd") or KOK)
        temiz = {"id": is_.get("id") or uuid.uuid4().hex[:10], "ad": (is_.get("ad") or "").strip() or _t("İş"),
                 "saat": is_["saat"], "gunler": gunler or list(range(7)), "ajan": is_["ajan"],
                 "cwd": is_.get("cwd") or str(KOK), "sunucu": is_.get("sunucu") or None,
                 "uzak_klasor": is_.get("uzak_klasor") or None, "mod": is_.get("mod") or "otomatik",
                 "metin": is_["metin"].strip(), "acik": is_.get("acik", True) is not False}
        liste = self.zamanlanmislar()
        eski = next((x for x in liste if x.get("id") == temiz["id"]), None)
        # Bugünün vakti geçtiyse kaydedince hemen çalışmasın: ilk çalışma bir sonraki vakitte.
        sa, dk = (int(x) for x in temiz["saat"].split(":"))
        t = time.localtime()
        if t.tm_hour * 60 + t.tm_min > sa * 60 + dk:
            temiz["son"] = time.strftime("%Y-%m-%d ", t) + temiz["saat"]
        elif eski:
            temiz["son"] = eski.get("son")
        if eski:
            liste[liste.index(eski)] = temiz
        else:
            liste.append(temiz)
        self._zaman_yaz(liste)
        return temiz

    # --- Bildirim (ntfy): uygulama kapalıyken iş bitti, onay bekliyor, hata, kota uyarısı. İsteğe bağlı; yalnız
    # kısa bir özet gider (kod ve sohbet içeriği gitmez). Konu adı uzun ve rastgele.

    def bildirim_ayari(self) -> dict:
        try:
            d = json.loads((EV / "bildirim.json").read_text(encoding="utf-8"))
            return d if isinstance(d, dict) else {}
        except (OSError, ValueError):
            return {}

    def bildirim_kaydet(self, d: dict):
        EV.mkdir(parents=True, exist_ok=True)
        gecici = EV / "bildirim.json.yeni"
        gecici.write_text(json.dumps(d, ensure_ascii=False, indent=1), encoding="utf-8")
        os.chmod(gecici, 0o600)
        os.replace(gecici, EV / "bildirim.json")

    async def bildir(self, baslik: str, metin: str, tur: str = "bitti", zorla: bool = False) -> bool:
        a = self.bildirim_ayari()
        if not zorla:
            if not a.get("acik") or tur not in (a.get("olaylar") or ["bitti", "onay", "hata", "kota"]):
                return False
            if a.get("yalniz_kapaliyken", True) and any(ws not in self.dis for ws in self.istemciler):
                return False  # uygulama açık: kendi bildirimi var
        sunucu, konu = (a.get("sunucu") or "https://ntfy.sh").rstrip("/"), a.get("konu") or ""
        if not konu:
            return False
        import urllib.request
        # JSON ile yayın (sunucunun köküne): başlık ve metin UTF-8 kalır (HTTP başlıkları Türkçe taşımaz).
        govde = {"topic": konu, "title": baslik, "message": metin, "priority": 4 if tur in ("onay", "hata") else 3,
                 "tags": [{"bitti": "white_check_mark", "onay": "raised_hand", "hata": "x",
                           "kota": "warning"}.get(tur, "bell")]}
        istek = urllib.request.Request(sunucu, data=json.dumps(govde, ensure_ascii=False).encode(), method="POST",
                                       headers={"Content-Type": "application/json"})
        if a.get("anahtar"):
            istek.add_header("Authorization", f"Bearer {a['anahtar']}")

        def gonder():
            try:
                with urllib.request.urlopen(istek, timeout=15) as y:
                    return 200 <= y.status < 300
            except Exception:
                return False
        return await asyncio.to_thread(gonder)

    def _olay_bildirimi(self, olay: dict):
        ev, o = olay.get("ev"), self.oturumlar.get(olay.get("oturum") or "")
        if o is None or o.incelenen or o.istemci:
            return
        if ev == "bitti":
            hata = olay.get("hata")
            asyncio.create_task(self.bildir(f"Atölye · {kisa(o.baslik, 50)}",
                                            _t("Hata: {hata}", hata=kisa(str(hata), 140)) if hata else _t("İş bitti."),
                                            "hata" if hata else "bitti"))
        elif ev == "onay":
            asyncio.create_task(self.bildir(f"Atölye · {kisa(o.baslik, 50)}",
                                            _t("Onay bekliyor: {arac}", arac=olay.get('arac') or _t('araç')), "onay"))

    def _kota_bildirimi(self, ajan: str, pencereler: list):
        """Bir pencere %80'i geçince bir kez uyar (sıfırlanana dek)."""
        uyarildi = self.__dict__.setdefault("_kota_uyarildi", set())
        for w in pencereler:
            anahtar = (ajan, w.get("ad"))
            k = w.get("kullanim") or 0
            if k >= 80 and anahtar not in uyarildi:
                uyarildi.add(anahtar)
                metin = _t("{ajan} {ad} kotası %{k}", ajan=AJAN_ADLARI.get(ajan, ajan), ad=w.get('ad'), k=k) + (
                    _t(" (doldu)") if k >= 100 else "")
                self.yayinla({"ev": "kota_uyari", "ajan": ajan, "pencere": w.get("ad"), "kullanim": k})
                asyncio.create_task(self.bildir(_t("Atölye · kota"), metin, "kota"))
            elif k < 80:
                uyarildi.discard(anahtar)

    # --- Görev kuyruğu: görevler sırayla (en çok [paralel] tanesi aynı anda) yeni oturumlarda çalışır; telefon
    # kapalıyken de sürer (köprü sunucuda çalışıyorsa). Ajanın kotası doluysa yedek ajana geçer ya da bekler.

    def kuyruk(self) -> dict:
        try:
            d = json.loads((EV / "kuyruk.json").read_text(encoding="utf-8"))
            return d if isinstance(d, dict) else {"gorevler": []}
        except (OSError, ValueError):
            return {"gorevler": []}

    def kuyruk_kaydet(self, d: dict, yay: bool = True):
        EV.mkdir(parents=True, exist_ok=True)
        gecici = EV / "kuyruk.json.yeni"
        gecici.write_text(json.dumps(d, ensure_ascii=False, indent=1), encoding="utf-8")
        os.replace(gecici, EV / "kuyruk.json")
        if yay:
            self.yayinla({"ev": "kuyruk", "kuyruk": d})

    def kota_dolu(self, ajan: str) -> int | None:
        """Ajanın bir kota penceresi dolduysa sıfırlanma zamanı (unix), değilse None."""
        for w in self.kotalar.get(ajan) or []:
            if (w.get("kullanim") or 0) >= 100:
                return int(w.get("sifirlanma") or 0) or 1
        return None

    async def kuyruk_dongusu(self):
        d = self.kuyruk()
        for g in d["gorevler"]:  # köprü yeniden başladı: yarıda kalanlar
            if g.get("durum") == "calisiyor" and g.get("oturum") not in self.oturumlar:
                g["durum"], g["sonuc"] = "hata", _t("köprü yeniden başladı; görev yarıda kaldı")
        self.kuyruk_kaydet(d, yay=False)
        while True:
            await asyncio.sleep(5)
            try:
                await self._kuyruk_adim()
            except Exception as e:
                print("kuyruk:", e, file=sys.stderr)

    async def _kuyruk_adim(self):
        d = self.kuyruk()
        if d.get("duraklat"):
            return
        degisti = False
        for g in d["gorevler"]:  # çalışanlar: oturum bitti mi
            if g.get("durum") != "calisiyor":
                continue
            o = self.oturumlar.get(g.get("oturum") or "")
            if o is None:
                g["durum"], g["sonuc"], degisti = "hata", _t("oturum silindi"), True
            elif o.durum != "calisiyor" and simdi() - g.get("baslama", 0) > 5:
                g["durum"] = "bitti"
                g["sonuc"] = kisa((o.son_cevap or o.son_metin or "").strip(), 400)
                g["bitis"] = simdi()
                degisti = True
        calisan = sum(1 for g in d["gorevler"] if g.get("durum") == "calisiyor")
        for g in d["gorevler"]:
            if calisan >= max(1, int(d.get("paralel") or 1)):
                break
            if g.get("durum") != "bekliyor":
                continue
            ajan = g["ajan"]
            if g.get("hasat"):
                secilen = next((a for a in (g["ajan"], g.get("yedek_ajan")) if a and self.hasat_firsati(a)), None)
                if secilen is None:
                    if g.get("not") != "hasat":
                        g["not"], degisti = "hasat", True
                    continue
                if secilen != g["ajan"]:
                    ajan = secilen
                    g["devredildi"] = True
                f = self.hasat_firsati(ajan)
                g["hasat_firsat"] = f
                asyncio.create_task(self.bildir(_t("Atölye · kota hasadı"), _t(
                    "{ajan}: {pencere} kotasının %{bos}'i {sure} içinde sıfırlanacak; «{baslik}» başlatıldı.",
                    ajan=ajanin_adi(ajan), pencere=f["pencere"], bos=f["bos"], sure=sure_metni(f["kalan"]),
                    baslik=kisa(g.get("baslik") or g["metin"].splitlines()[0], 60)), "kota"))
            dolu = self.kota_dolu(ajan)
            if dolu and g.get("yedek_ajan") and not self.kota_dolu(g["yedek_ajan"]):
                ajan = g["yedek_ajan"]
                g["devredildi"] = True
            elif dolu:
                if g.get("not") != "kota":
                    g["not"], degisti = "kota", True
                    g["bekleme"] = dolu
                continue
            try:
                r = await self.istek(None, {"op": "oturum_ac", "ajan": ajan, "cwd": g.get("cwd"),
                                            "sunucu": g.get("sunucu"), "uzak_klasor": g.get("uzak_klasor"),
                                            "mod": g.get("mod") or "otomatik",
                                            "model": g.get("model") if ajan == g["ajan"] else None,
                                            "effort": g.get("effort") if ajan == g["ajan"] else None,
                                            "baslik": f"☰ {kisa(g.get('baslik') or g['metin'].splitlines()[0], 50)}"})
                oid = r["oturum"]["id"]
                self.yayinla({"ev": "oturum", "oturum": oid, "ozet": r["oturum"], "yeni": True})
                await self.istek(None, {"op": "gonder", "oturum": oid, "metin": g["metin"]})
                g.update({"durum": "calisiyor", "oturum": oid, "baslama": simdi(), "calisan_ajan": ajan})
                g.pop("not", None)
                calisan += 1
            except Exception as e:
                g["durum"], g["sonuc"] = "hata", kisa(str(e), 300)
            degisti = True
        if degisti:
            self.kuyruk_kaydet(d)

    def hasat_firsati(self, ajan: str) -> dict | None:
        """Ajanın şu an hasat edilebilir kotası (kota bilgisi tazeyse)."""
        pencereler = self.kotalar.get(ajan) or []
        if not pencereler or time.time() - min((w.get("okundu") or 0) for w in pencereler) > HASAT_TAZE_SN:
            return None
        return hasat_firsati(pencereler, hasat_ayari(), time.time())

    async def hasat_dongusu(self):
        """Hasat görevi bekliyorsa (ya da boşa gidecek kota haberi açıksa) kotaları uygulama kapalıyken de
        tazeler; kuyrukta hasat görevi yokken boşa gidecek kota için bir kez haber verir."""
        haber_verilen: set = set()
        while True:
            await asyncio.sleep(600)
            try:
                ayar = hasat_ayari()
                bekleyen = [g for g in self.kuyruk()["gorevler"] if g.get("hasat") and g.get("durum") == "bekliyor"]
                if not bekleyen and not ayar["haber"]:
                    continue
                if time.time() - self._kota_okundu > 20 * 60:
                    self.kotalari_tazele(zorla=True)
                    if self._kota_gorevi:
                        await asyncio.wait({self._kota_gorevi}, timeout=180)
                if bekleyen or not ayar["haber"]:
                    continue
                for ajan in list(self.kotalar):
                    f = self.hasat_firsati(ajan)
                    if not f or f["bos"] < 20:
                        continue
                    anahtar = (ajan, f["pencere"], f["sifirlanma"])
                    if anahtar in haber_verilen:
                        continue
                    haber_verilen.add(anahtar)
                    metin = _t("{ajan}: {pencere} kotasının %{bos}'i {sure} içinde sıfırlanacak ve kullanılmazsa boşa "
                               "gidecek. Kuyruğa \"yalnız boşa gidecek kotayla\" bir iş eklersen kendiliğinden başlar.",
                               ajan=ajanin_adi(ajan), pencere=f["pencere"], bos=f["bos"], sure=sure_metni(f["kalan"]))
                    self.yayinla({"ev": "hasat_firsati", "ajan": ajan, **f, "metin": metin})
                    asyncio.create_task(self.bildir(_t("Atölye · kota hasadı"), metin, "kota"))
            except Exception as e:
                print("hasat:", e, file=sys.stderr)

    async def kuyruk_islem(self, op: str, m: dict) -> dict:
        d = self.kuyruk()
        L = d["gorevler"]
        if op == "kuyruk_ekle":
            if m.get("ajan") not in SURUCULER or not (m.get("metin") or "").strip():
                raise ValueError(_t("ajan ve görev metni gerekli"))
            L.append({"id": uuid.uuid4().hex[:10], "ajan": m["ajan"], "metin": m["metin"].strip(),
                      "baslik": (m.get("baslik") or "").strip() or None, "cwd": m.get("cwd"),
                      "sunucu": m.get("sunucu") or None, "uzak_klasor": m.get("uzak_klasor") or None,
                      "mod": m.get("mod") or "otomatik", "model": m.get("model") or None,
                      "effort": m.get("effort") or None,
                      "yedek_ajan": m.get("yedek_ajan") if m.get("yedek_ajan") in SURUCULER else None,
                      "hasat": bool(m.get("hasat")) or None,
                      "durum": "bekliyor", "eklenme": simdi()})
        elif op == "kuyruk_sil":
            g = next((x for x in L if x["id"] == m.get("id")), None)
            if g and g.get("durum") == "calisiyor" and (o := self.oturumlar.get(g.get("oturum") or "")):
                await o.durdur()
            d["gorevler"] = [x for x in L if x["id"] != m.get("id")]
        elif op == "kuyruk_tasi":
            i = next((i for i, x in enumerate(L) if x["id"] == m.get("id")), None)
            j = None if i is None else i + (-1 if m.get("yon") == "yukari" else 1)
            if i is not None and 0 <= j < len(L):
                L[i], L[j] = L[j], L[i]
        elif op == "kuyruk_ayar":
            if "duraklat" in m:
                d["duraklat"] = bool(m["duraklat"])
            if "paralel" in m:
                d["paralel"] = max(1, min(3, int(m["paralel"] or 1)))
        elif op == "kuyruk_temizle":
            d["gorevler"] = [x for x in L if x.get("durum") in ("bekliyor", "calisiyor")]
        elif op == "hasat_ayar":
            EV.mkdir(parents=True, exist_ok=True)
            yeni = {**hasat_ayari(), **{k: m[k] for k in HASAT_VARSAYILAN if k in m}}
            for k, v in HASAT_VARSAYILAN.items():
                yeni[k] = bool(yeni[k]) if isinstance(v, bool) else max(1, min(168 if k == "hafta_saat" else 100
                                                                              if k != "bes_dk" else 300, int(yeni[k])))
            (EV / "hasat.json").write_text(json.dumps(yeni), encoding="utf-8")
        if op not in ("kuyruk_listesi", "hasat_ayar"):
            self.kuyruk_kaydet(d)
        return {"kuyruk": d, "hasat": hasat_ayari(),
                "firsatlar": {a: f for a in list(self.kotalar) if (f := self.hasat_firsati(a))}}

    # --- Sunucudaki geliştirme sunucusunu önizleme (SSH yerel tüneli) ve sunucuda derleme

    async def uzak_portlar(self, sunucu: str) -> list[dict]:
        s = self._sunucu(sunucu)
        kod, out, err = await calistir(ssh_hedef(s) + ["--", uzak_bash("ss -ltnH 2>/dev/null || netstat -ltn")],
                                       sure=25)
        if kod != 0:
            raise RuntimeError(kisa((err or out).strip(), 300) or _t("portlar okunamadı"))
        portlar: dict[int, str] = {}
        for satir in out.splitlines():
            for parca in satir.split():
                m = re.match(r"^(\[?[0-9a-fA-F:.*]+\]?|\*):(\d+)$", parca)
                if m and ("LISTEN" in satir or satir.startswith("tcp")):
                    port = int(m.group(2))
                    if port not in (22,) and port < 65536:
                        portlar.setdefault(port, m.group(1).strip("[]"))
                    break
        return [{"port": p, "adres": a} for p, a in sorted(portlar.items())]

    async def onizleme_tuneli_ac(self, sunucu: str, port: int) -> dict:
        tuneller = self.__dict__.setdefault("_tuneller", {})
        var = tuneller.get((sunucu, port))
        if var and var[0].returncode is None:
            return {"yerel": var[1]}
        s = self._sunucu(sunucu)
        with socket.socket() as k:
            k.bind(("127.0.0.1", 0))
            yerel = k.getsockname()[1]
        args = ssh_hedef(s)
        args = [args[0], "-N", "-o", "ExitOnForwardFailure=yes", "-L", f"127.0.0.1:{yerel}:127.0.0.1:{port}",
                *[x for x in args[1:] if x != "-T"]]
        p = await asyncio.create_subprocess_exec(*args, stdin=asyncio.subprocess.DEVNULL,
                                                 stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.PIPE)
        for _ in range(40):
            await asyncio.sleep(0.25)
            if p.returncode is not None:
                hata = (await p.stderr.read()).decode(errors="replace").strip()
                raise RuntimeError(kisa(hata, 300) or _t("tünel açılamadı"))
            try:
                with socket.create_connection(("127.0.0.1", yerel), timeout=0.5):
                    break
            except OSError:
                continue
        tuneller[(sunucu, port)] = (p, yerel)
        return {"yerel": yerel}

    async def onizleme_tuneli_kapat(self, sunucu: str, port: int):
        var = self.__dict__.setdefault("_tuneller", {}).pop((sunucu, port), None)
        if var and var[0].returncode is None:
            var[0].terminate()

    async def uzak_derle(self, sunucu: str, klasor: str, komut: str | None):
        """Sunucuda derler; günlük "uzak_derleme" olaylarıyla akar, bitince APK bu makineye çekilir."""
        s = self._sunucu(sunucu)
        if not komut:
            kod, out, _ = await calistir(uzak_komut(s, klasor, ["bash", "-lc",
                                         "test -f pubspec.yaml && echo flutter || { test -x gradlew && echo gradle; }"]),
                                         sure=25)
            komut = {"flutter": "flutter build apk --release",
                     "gradle": "./gradlew assembleRelease"}.get(out.strip().splitlines()[-1] if out.strip() else "")
            if not komut:
                raise ValueError(_t("derleme komutu bulunamadı (Flutter ya da Gradle projesi değil); komutu yaz"))
        temel = {"ev": "uzak_derleme", "sunucu": sunucu, "klasor": klasor}
        self.yayinla({**temel, "tur": "basladi", "komut": komut})

        async def is_():
            try:
                p = await asyncio.create_subprocess_exec(
                    *kimlikli_komut(s, klasor, ["bash", "-lc", komut + " 2>&1"]), stdin=asyncio.subprocess.DEVNULL,
                    stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT, limit=4 * 1024 * 1024)
                son = 0.0
                tampon: list[str] = []
                while (satir := await p.stdout.readline()):
                    tampon.append(ANSI.sub("", satir.decode(errors="replace")).rstrip())
                    if simdi() - son > 0.7:
                        self.yayinla({**temel, "tur": "satir", "satirlar": tampon[-40:]})
                        tampon, son = [], simdi()
                if tampon:
                    self.yayinla({**temel, "tur": "satir", "satirlar": tampon[-40:]})
                if await p.wait() != 0:
                    raise RuntimeError(_t("derleme başarısız (çıkış {returncode})", returncode=p.returncode))
                kod, out, _ = await calistir(uzak_komut(s, klasor, ["bash", "-lc",
                    "ls -t build/app/outputs/flutter-apk/*.apk app/build/outputs/apk/*/*.apk 2>/dev/null | head -1"]),
                    sure=25)
                apk = out.strip().splitlines()[-1] if out.strip() else ""
                if not apk:
                    raise RuntimeError(_t("derleme bitti ama APK bulunamadı"))
                hedef = EV / "derleme" / f"{re.sub(r'[^A-Za-z0-9_.-]', '_', sunucu)}-{Path(apk).name}"
                hedef.parent.mkdir(parents=True, exist_ok=True)
                with open(hedef, "wb") as f:
                    c = await asyncio.create_subprocess_exec(*uzak_komut(s, klasor, ["cat", apk]),
                                                             stdout=f, stderr=asyncio.subprocess.DEVNULL)
                    if await c.wait() != 0:
                        raise RuntimeError(_t("APK sunucudan alınamadı"))
                self.yayinla({**temel, "tur": "bitti", "apk": str(hedef), "boyut": hedef.stat().st_size})
            except Exception as e:
                self.yayinla({**temel, "tur": "hata", "hata": kisa(str(e), 400)})
        asyncio.create_task(is_())
        return {"komut": komut}

    async def zaman_calistir(self, is_: dict) -> str:
        """İşi şimdi çalıştır: yeni oturum aç, istemi gönder. Oturum kimliğini döndürür."""
        r = await self.istek(None, {"op": "oturum_ac", "ajan": is_["ajan"], "cwd": is_.get("cwd"),
                                    "sunucu": is_.get("sunucu"), "uzak_klasor": is_.get("uzak_klasor"),
                                    "mod": is_.get("mod") or "otomatik",
                                    "baslik": f"⏰ {is_.get('ad') or _t('Zamanlanmış iş')}"})
        oid = r["oturum"]["id"]
        self.yayinla({"ev": "oturum", "oturum": oid, "ozet": r["oturum"], "yeni": True})
        # Normal gönderim yolundan: talimat sohbet geçmişine de yazılsın.
        await self.istek(None, {"op": "gonder", "oturum": oid, "metin": is_["metin"]})
        return oid

    async def zamanlayici(self):
        """Dakikada bir bakar; vakti gelen açık işleri çalıştırır (günde bir kez)."""
        while True:
            await asyncio.sleep(30 - time.time() % 30)
            simdi_ = time.localtime()
            dakika = simdi_.tm_hour * 60 + simdi_.tm_min
            liste = self.zamanlanmislar()
            degisti = False
            for is_ in liste:
                try:
                    sa, dk = (int(x) for x in is_.get("saat", "").split(":"))
                except ValueError:
                    continue
                # Telefon uyurken köprü o dakikayı kaçırabilir: 30 dakikaya kadar geç de olsa çalışır.
                damga = time.strftime("%Y-%m-%d ", simdi_) + is_["saat"]
                if (not is_.get("acik", True) or not 0 <= dakika - (sa * 60 + dk) < 30
                        or simdi_.tm_wday not in (is_.get("gunler") or range(7)) or is_.get("son") == damga):
                    continue
                is_["son"] = damga
                degisti = True
                try:
                    await self.zaman_calistir(is_)
                except Exception as e:
                    self.yayinla({"ev": "uyari", "metin": _t("Zamanlanmış iş çalıştırılamadı ({ad}): {e}", ad=is_.get('ad'), e=e)})
            if degisti:
                self._zaman_yaz(liste)

    def oturumlari_kaydet(self):
        f = EV / "oturumlar.json"
        gecici = f.with_suffix(".tmp")
        gecici.write_text(json.dumps([o.veri() for o in self.oturumlar.values()], ensure_ascii=False, indent=1))
        gecici.replace(f)

    def kayda_yaz(self, oid: str, olay: dict):
        with open(EV / "kayit" / f"{oid}.jsonl", "a", encoding="utf-8") as f:
            f.write(json.dumps(olay, ensure_ascii=False) + "\n")

    def kullanim(self, gun: int = 30) -> dict:
        """Son [gun] günün kullanımı: gün ve ajan başına tur, süre, jeton, maliyet
        (oturum kayıtlarındaki "bitti" olaylarından) ve kota geçmişi."""
        sinir = time.time() - gun * 86400
        gunler: dict[str, dict] = {}
        for o in self.oturumlar.values():
            if o.guncelleme < sinir:
                continue
            try:
                satirlar = (EV / "kayit" / f"{o.id}.jsonl").read_text(encoding="utf-8").splitlines()
            except OSError:
                continue
            # Rol: ana iş, çapraz inceleme, yan oturum ya da Yankı'nın Claude'u (ayrı "kullanim" satırı).
            rol_o = "inceleme" if o.incelenen else "yan" if o.ana_oturum else "ana"
            for satir in satirlar:
                if '"bitti"' not in satir and '"kullanim"' not in satir:
                    continue
                try:
                    e = json.loads(satir)
                except ValueError:
                    continue
                z = e.get("zaman") or 0
                if e.get("ev") not in ("bitti", "kullanim") or z < sinir:
                    continue
                ajan = e.get("kaynak") or o.ajan
                g = time.strftime("%Y-%m-%d", time.localtime(z))
                a = gunler.setdefault(g, {}).setdefault(ajan, {"tur": 0, "maliyet": 0.0, "jeton": 0, "sure": 0})
                a["tur"] += 1
                a["maliyet"] += float(e.get("maliyet") or 0)
                a["jeton"] += int(e.get("jeton") or 0)
                a["sure"] += int(e.get("sure") or 0)
                for k, v in (e.get("jetonlar") or {}).items():
                    if k in JETON_ALANLARI:
                        a[k] = a.get(k, 0) + int(v or 0)
                rol = e.get("rol") or rol_o
                roller = a.setdefault("roller", {})
                roller[rol] = roller.get(rol, 0) + int(e.get("jeton") or 0)
        kota = []
        try:
            for satir in (EV / "kota_gecmisi.jsonl").read_text(encoding="utf-8").splitlines()[-3000:]:
                try:
                    k = json.loads(satir)
                except ValueError:
                    continue
                if k.get("zaman", 0) >= sinir:
                    kota.append(k)
        except OSError:
            pass
        return {"gunler": [{"gun": g, **v} for g, v in sorted(gunler.items())], "kota": kota,
                "kotalar": self.kotalar}

    def ara(self, sorgu: str, en_cok: int = 60) -> list[dict]:
        """Bütün oturumların kayıtlarında (kullanıcı mesajları ve ajan yanıtları)
        metin arar; en yeni oturumlar önce, oturum başına en çok 3 sonuç."""
        q = _ara_norm(sorgu).strip()
        if len(q) < 2:
            return []
        out = []
        for o in sorted(self.oturumlar.values(), key=lambda x: -x.guncelleme):
            try:
                satirlar = (EV / "kayit" / f"{o.id}.jsonl").read_text(encoding="utf-8").splitlines()
            except OSError:
                continue
            bulunan = 0
            for satir in reversed(satirlar):
                if q not in _ara_norm(satir):  # hızlı ön eleme
                    continue
                try:
                    olay = json.loads(satir)
                except ValueError:
                    continue
                if olay.get("ev") not in ("kullanici", "metin"):
                    continue
                metin = " ".join((olay.get("metin") or "").split())
                i = _ara_norm(metin).find(q)
                if i < 0:
                    continue
                bas = max(0, i - 60)
                out.append({"oturum": o.id, "baslik": o.baslik, "ajan": o.ajan, "ev": olay["ev"],
                            "zaman": olay.get("zaman"),
                            "parca": ("…" if bas else "") + metin[bas:i + len(q) + 100],
                            "konum": i - bas + (1 if bas else 0)})
                bulunan += 1
                if bulunan >= 3:
                    break
            if len(out) >= en_cok:
                break
        return out

    def gecmis(self, oid: str, son: int = 2000) -> list[dict]:
        try:
            satirlar = (EV / "kayit" / f"{oid}.jsonl").read_text(encoding="utf-8").splitlines()[-son:]
        except OSError:
            return []
        out = []
        for s in satirlar:
            try:
                out.append(json.loads(s))
            except ValueError:
                pass
        return out

    # --- yayın

    TAMPON_SINIRI = 2_000_000  # yeniden gönderim için tutulan olaylar (bayt)

    def yayinla(self, olay: dict):
        ev, oid = olay.get("ev"), olay.get("oturum")
        sahip = getattr(self.oturumlar.get(oid), "istemci", None) if oid else None
        inceleyen = self.oturumlar.get(oid) if oid else None
        if inceleyen is not None and getattr(inceleyen, "incelenen", None):
            # Gizli inceleyen oturum: olayları uygulamaya gitmez (sonucu ana sohbette kart olarak görünür).
            if ev == "bitti":
                asyncio.create_task(self.tur_bitti(inceleyen, olay))
            elif ev == "arac":
                # Kod şehri inceleyeni gösterebilsin: yalnız ne açtığı, yazan oturumun adına; kaydedilmez.
                self.yayinla({"ev": "inceleme_arac", "oturum": inceleyen.incelenen, "zaman": olay.get("zaman"),
                              "ad": olay.get("ad"), "ozet": kisa(olay.get("ozet") or "", 300),
                              "girdi": kisa(olay.get("girdi") or "", 1200)})
            return
        if sahip:
            # Başka bir uygulamanın oturumu: olay yalnız ona gider; Atölye'nin sırasına ve tamponuna girmez.
            veri = json.dumps(olay, ensure_ascii=False)
            for ws, ad in list(self.dis.items()):
                if ad == sahip:
                    asyncio.create_task(self._gonder(ws, veri))
            return
        if ev == "onay" and olay.get("rid"):
            self.acik_onaylar[(oid, olay["rid"])] = olay
        elif ev == "onay_kapandi":
            self.acik_onaylar.pop((oid, olay.get("rid")), None)
        if ev in ("bitti", "onay") and oid:
            self._olay_bildirimi(olay)
        if ev == "bitti" and oid:
            # Uygulama da tur bitince oturumun onaylarını düşürür.
            for k in [k for k in self.acik_onaylar if k[0] == oid]:
                del self.acik_onaylar[k]
            o = self.oturumlar.get(oid)
            if o is not None:
                asyncio.create_task(self.tur_bitti(o, olay))
                if not o.sunucu:  # uzaktaki ajanın girişi bu makinenin girişi değil
                    hata = str(olay.get("hata") or "")
                    if hata and GIRIS_HATASI.search(hata):
                        self.giris_sorunlari[o.ajan] = (kisa(hata, 300), simdi())
                    elif not hata:
                        self.giris_sorunlari.pop(o.ajan, None)
        self.sira += 1
        veri = json.dumps({**olay, "sira": self.sira}, ensure_ascii=False)
        self.tampon.append((self.sira, veri))
        self._tampon_boy += len(veri)
        while self._tampon_boy > self.TAMPON_SINIRI and len(self.tampon) > 1:
            self._tampon_boy -= len(self.tampon.popleft()[1])
        for ws in list(self.istemciler):
            # Başka uygulamalara yalnız kota olayı gider (gizli bilgi yok): kendi sayaçlarını gösterirler.
            if ws not in self.dis or ev == "kota":
                asyncio.create_task(self._gonder(ws, veri))

    async def _gonder(self, ws, veri):
        kilit = self._kilitler.get(ws)
        try:
            if kilit is None:
                await ws.send(veri)
            else:
                async with kilit:
                    await ws.send(veri)
        except ConnectionClosed:
            self.istemciler.discard(ws)

    def kacanlar(self, kimlik, son) -> list[str] | None:
        """İstemcinin kaçırdığı olaylar; tamamı tamponda değilse None (baştan yüklesin)."""
        if kimlik != self.kimlik or not isinstance(son, int) or isinstance(son, bool) or son > self.sira:
            return None
        if son == self.sira:
            return []
        if not self.tampon or self.tampon[0][0] > son + 1:
            return None
        return [v for s, v in self.tampon if s > son]

    def baslik_ver(self, o, metin: str):
        """Oturumun başlığı ilk mesajdan (Asistan'da ilk söylenenden) gelir."""
        o.baslik = kisa(metin.strip().splitlines()[0], 60)
        self.oturumlari_kaydet()
        self.yayinla({"ev": "oturum", "oturum": o.id, "ozet": o.ozet()})

    def kota_ver(self, ajan, pencereler, tam: bool = False):
        hesap = kota_hesabi(ajan)
        for w in pencereler:
            w.setdefault("okundu", int(time.time()))
            if hesap:
                w["hesap"] = hesap
        onceki = self.kotalar.get(ajan)
        if onceki and hesap and any(w.get("hesap") not in (None, hesap) for w in onceki):
            onceki = None  # başka hesapla girildi: eski hesabın değerleri karışmasın
        pencereler = kota_birlestir(onceki, pencereler, tam, time.time())
        self.kotalar[ajan] = pencereler
        try:
            (EV / "kotalar.json").write_text(json.dumps(self.kotalar, ensure_ascii=False))
            # Kullanım ekranındaki eğri için: yalnız değer değişince bir satır
            if [w.get("kullanim") for w in onceki or []] != [w.get("kullanim") for w in pencereler]:
                with open(EV / "kota_gecmisi.jsonl", "a", encoding="utf-8") as f:
                    f.write(json.dumps({"zaman": int(time.time()), "ajan": ajan,
                                        "pencereler": [{"ad": w.get("ad"), "kullanim": w.get("kullanim")}
                                                       for w in pencereler]}, ensure_ascii=False) + "\n")
        except OSError:
            pass
        self.yayinla({"ev": "kota", "ajan": ajan, "pencereler": pencereler})
        self._kota_bildirimi(ajan, pencereler)

    async def _kotalari_izle(self):
        """Uygulama bağlıyken kotalar 10 dakikada bir tazelenir: ajanlar Atölye dışında kullanılsa da (Claude
        Code, Codex, Antigravity'nin kendi uygulamaları) değerler eskimesin."""
        while self.istemciler:
            self.kotalari_tazele()
            await asyncio.sleep(600)

    def kotalari_tazele(self, zorla: bool = False):
        """Claude ve Codex'in kullanım sınırlarını arka planda okur (token harcamaz).
        Bir tur bitince de ajanlar kendileri bildirir; bu, açılışta ve elle yenilemede
        ikisinin de görünmesi için."""
        if self._kota_gorevi and not self._kota_gorevi.done():
            return
        if not zorla and time.time() - self._kota_okundu < 300:
            return
        self._kota_okundu = time.time()
        self._kota_gorevi = asyncio.create_task(self._kotalari_oku())

    async def _kotalari_oku(self):
        await asyncio.gather(self._claude_kota(), self._codex_kota(), self._agy_kota(), return_exceptions=True)

    async def _agy_kota(self):
        """Antigravity'nin hesap kotası (agy usage --json): model grubu başına 5 saatlik ve haftalık sınır."""
        if TERMUX or not shutil.which("agy"):
            return
        kod, out, _ = await calistir(["agy", "usage", "--json"], sure=60)
        if kod != 0:
            return
        try:
            gruplar = ((json.loads(out).get("command") or {}).get("data") or {}).get("groups") or []
        except ValueError:
            return
        pencereler = agy_kota_pencereleri(gruplar)
        if pencereler:
            self.kota_ver("agy", pencereler, tam=True)

    async def _claude_kota(self):
        if not shutil.which("claude"):
            return
        kod, out, _ = await calistir(["claude", "-p", "/usage", "--no-session-persistence",
                                      "--output-format", "json"], cwd=EV, sure=60, girdi=b"")
        if kod != 0:
            return
        try:
            metin = json.loads(out).get("result") or ""
        except ValueError:
            metin = out
        pencereler = []
        # "Current session: 11% used · 43m of 5h · resets Dec 17, 8:20pm (Europe/Istanbul)"
        for desen, ad in ((r"Current session:\s*(\d+)%[^\n]*", "5 saat"),
                          (r"Current week \(all models\):\s*(\d+)%[^\n]*", "hafta"),
                          (r"Current week \((?!all models)([^)]+)\):\s*(\d+)%[^\n]*", None)):
            for e in re.finditer(desen, metin):
                ad_, yuzde = (f"hafta · {e.group(1)}", e.group(2)) if ad is None else (ad, e.group(1))
                pencereler.append({"ad": ad_, "kullanim": int(yuzde),
                                   "sifirlanma": claude_sifirlanma(e.group(0))})
        if pencereler:
            self.kota_ver("claude", pencereler, tam=True)

    async def _codex_kota(self):
        yol = shutil.which("codex")
        if not yol:
            return
        p = await asyncio.create_subprocess_exec(yol, "app-server", stdin=asyncio.subprocess.PIPE,
                                                 stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
                                                 start_new_session=True)

        async def yaz(o):
            p.stdin.write((json.dumps(o) + "\n").encode())
            await p.stdin.drain()

        async def bekle(no):
            while True:
                satir = await p.stdout.readline()
                if not satir:
                    raise RuntimeError(_t("codex yanıt vermedi"))
                try:
                    j = json.loads(satir)
                except ValueError:
                    continue
                if j.get("id") == no:
                    return j

        try:
            await yaz({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                       "params": {"clientInfo": {"name": "atolye", "version": SURUM}}})
            await asyncio.wait_for(bekle(1), 20)
            await yaz({"jsonrpc": "2.0", "method": "initialized"})
            await yaz({"jsonrpc": "2.0", "id": 2, "method": "account/rateLimits/read"})
            yanit = await asyncio.wait_for(bekle(2), 30)
        finally:
            await grubu_kapat(p)
        sonuc = yanit.get("result") or {}
        ana = sonuc.get("rateLimits") or {}
        pencereler = codex_kota_pencereleri(ana)
        for lid, lim in (sonuc.get("rateLimitsByLimitId") or {}).items():
            if isinstance(lim, dict) and lid not in ("codex", ana.get("limitId")):
                pencereler += codex_kota_pencereleri({"limitId": lid, **lim})
        if pencereler:
            self.kota_ver("codex", pencereler, tam=True)

    # --- istekler

    # --- kurulum betiği

    async def kur_baslat(self, betik: str, ajanlar: list[str], asama: str):
        if WINDOWS:
            return await self._windows_kur(ajanlar)
        if not TERMUX:
            # kur.sh Termux'a özgü (pkg, $PREFIX); masaüstünde ve sunucularda ajanlar kendi yollarıyla kurulur.
            raise ValueError(_t("Bu kurulum yalnız Termux'ta çalışır; bu makinede ajanları kendi kurulum yollarıyla kur."))
        if self._kur and not self._kur["bitti"]:
            raise ValueError(_t("Bir kurulum zaten sürüyor."))
        if asama not in ("onyukleme", "paketler", "hepsi"):
            raise ValueError(_t("bilinmeyen kurulum aşaması"))
        if not betik or len(betik) > 512 * 1024:
            raise ValueError(_t("kurulum betiği boş ya da çok büyük"))
        ajanlar = [a for a in ajanlar if a in SURUCULER]
        EV.mkdir(parents=True, exist_ok=True)
        dosya = EV / "kur.sh"
        gecici = dosya.with_suffix(".yeni")
        gecici.write_text(betik, encoding="utf-8")
        os.chmod(gecici, 0o700)
        gecici.replace(dosya)
        env = {**os.environ, **KOMUT_ORTAMI, "DEBIAN_FRONTEND": "noninteractive"}
        surec = await asyncio.create_subprocess_exec(
            "bash", str(dosya), "--asama", asama, "--ajan", ",".join(ajanlar),
            stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT, env=env, start_new_session=True, limit=16 * 1024 * 1024)
        durum = {"surec": surec, "satirlar": deque(maxlen=300), "adim": "", "adimlar": [],
                 "bitti": False, "kod": None, "ajanlar": ajanlar, "asama": asama}
        self._kur = durum
        self.yayinla({"ev": "kurulum", "tur": "basladi", "ajanlar": ajanlar, "asama": asama})
        asyncio.create_task(self._kur_oku(durum))

    async def _windows_kur(self, ajanlar: list[str]):
        """Windows: geliştirme araçları winget ile, ajanlar kendi resmi kurucularıyla (PowerShell). Çıktı kur.sh
        ile aynı biçimde (==> adım, ✓ tamam, ! uyarı) akar."""
        if self._kur and not self._kur["bitti"]:
            raise ValueError(_t("Bir kurulum zaten sürüyor."))
        ajanlar = [a for a in ajanlar if a in SURUCULER]
        EV.mkdir(parents=True, exist_ok=True)
        dosya = EV / "kur.ps1"
        dosya.write_text(WINDOWS_KUR_BETIK, encoding="utf-8-sig")  # BOM: PowerShell 5 UTF-8 okusun
        surec = await asyncio.create_subprocess_exec(
            "powershell.exe", "-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
            "-File", str(dosya), "-Ajanlar", ",".join(ajanlar) or "-",
            stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT, env={**os.environ, **KOMUT_ORTAMI}, limit=16 * 1024 * 1024)
        durum = {"surec": surec, "satirlar": deque(maxlen=300), "adim": "", "adimlar": [],
                 "bitti": False, "kod": None, "ajanlar": ajanlar, "asama": "hepsi"}
        self._kur = durum
        self.yayinla({"ev": "kurulum", "tur": "basladi", "ajanlar": ajanlar, "asama": "hepsi"})
        asyncio.create_task(self._kur_oku(durum))

    async def _kur_oku(self, durum: dict):
        surec = durum["surec"]
        kalan = ""
        while True:
            parca = await surec.stdout.read(4096)
            if not parca:
                break
            kalan += parca.decode(errors="replace")
            *satirlar, kalan = kalan.split("\n")
            if len(kalan) > 4000:   # satır sonu gelmeyen uzun çıktı
                satirlar.append(kalan)
                kalan = ""
            for ham in satirlar:
                satir = temiz(ham).rstrip()
                if not satir.strip():
                    continue
                satir = satir[:400]
                tur = olay_turu(satir)
                metin = satir[4:] if tur == "adim" else satir[2:] if tur in ("tamam", "uyari") else satir
                if tur == "adim":
                    durum["adim"] = metin
                    durum["adimlar"].append(metin)
                durum["satirlar"].append({"tur": tur, "metin": metin})
                self.yayinla({"ev": "kurulum", "tur": tur, "metin": metin})
        kod = await surec.wait()
        windows_path_tazele()  # yeni kurulan araçlar köprü yeniden başlamadan bulunsun
        durum["bitti"], durum["kod"] = True, kod
        self.yayinla({"ev": "kurulum", "tur": "bitti", "kod": kod, "ajanlar": durum["ajanlar"],
                      "asama": durum["asama"]})

    def kur_durum(self) -> dict:
        d = self._kur
        if not d:
            return {"var": False}
        return {"var": True, "calisiyor": not d["bitti"], "bitti": d["bitti"], "kod": d["kod"],
                "adim": d["adim"], "adimlar": d["adimlar"][-40:], "satirlar": list(d["satirlar"])[-120:],
                "ajanlar": d["ajanlar"], "asama": d["asama"]}

    def kur_iptal(self):
        d = self._kur
        if d and not d["bitti"]:
            try:
                os.killpg(d["surec"].pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass

    # --- sunucuya ajan kurulumu (SSH ile; çıktı "sunucu_kurulum" olayı olarak akar)

    def _sunucu(self, ad: str) -> dict:
        s = self.sunucular().get(ad)
        if not s:
            raise ValueError(_t("sunucu bulunamadı"))
        return s

    async def sunucu_kur(self, ad: str, ajanlar: list[str], parola: str | None = None):
        """Ajanları kurar ya da günceller: [ad] sunucusunda, boşsa köprünün kendi makinesinde (Termux'un kendi kurulum
        betiği var). sudo gerekirse "bitti" olayı parola=True ile döner, uygulama sorup yeniden başlatır."""
        if not ad and (TERMUX or not sys.platform.startswith("linux")):
            raise ValueError(_t("Bu makinede ajanlar buradan güncellenemez."))
        s = self._sunucu(ad) if ad else None
        if parola and ("\n" in parola or len(parola) > 500):
            raise ValueError(_t("geçersiz parola"))
        ajanlar = [a for a in dict.fromkeys(ajanlar) if a in SUNUCU_AJANLARI]
        if not ajanlar:
            raise ValueError(_t("kurulacak ajan seçilmedi"))
        d = self._skur.get(ad)
        if d and not d["bitti"]:
            raise ValueError(_t("Bu sunucuda bir kurulum zaten sürüyor."))
        komut = sunucu_kur_komutu(ajanlar)
        argv = [*ssh_hedef(s), "--", uzak_bash(komut)] if s else ["bash", "-c", komut]
        surec = await asyncio.create_subprocess_exec(
            *argv, stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT,
            env={**os.environ, **KOMUT_ORTAMI}, start_new_session=True, limit=16 * 1024 * 1024)
        durum = {"surec": surec, "satirlar": deque(maxlen=200), "adim": "", "bitti": False, "kod": None,
                 "ajanlar": ajanlar}
        self._skur[ad] = durum
        self.yayinla({"ev": "sunucu_kurulum", "sunucu": ad, "tur": "basladi", "ajanlar": ajanlar})
        surec.stdin.write(((parola or "") + "\n").encode())
        await surec.stdin.drain()
        surec.stdin.close()
        asyncio.create_task(self._sunucu_kur_oku(ad, durum))

    async def sunucu_tailscale(self, ad: str, parola: str | None = None):
        """Sunucuya Tailscale kurar ve bağlar; ilerleme "sunucu_kurulum" olayıyla (is=tailscale) akar,
        giriş adresi tur=url olarak gelir. sudo parolası gerekirse bitti olayında parola=True döner."""
        # ad boşsa köprünün kendi makinesi: aynı betik SSH'sız, yerelde çalışır.
        if ad:
            argv = ssh_hedef(self._sunucu(ad)) + ["--", uzak_bash(tailscale_uzak_komut())]
        elif not yerel_tailscale_destek():
            raise ValueError(_t("Bu makineye Tailscale buradan kurulamaz (yalnız Linux)."))
        else:
            argv = ["bash", "-c", tailscale_uzak_komut()]
        d = self._skur.get(ad)
        if d and not d["bitti"]:
            raise ValueError(_t("Bu sunucuda bir kurulum zaten sürüyor."))
        if parola and ("\n" in parola or len(parola) > 500):
            raise ValueError(_t("geçersiz parola"))
        surec = await asyncio.create_subprocess_exec(
            *argv, stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT,
            env={**os.environ, **KOMUT_ORTAMI}, start_new_session=True, limit=16 * 1024 * 1024)
        durum = {"surec": surec, "satirlar": deque(maxlen=200), "adim": "", "bitti": False, "kod": None,
                 "ajanlar": [], "is": "tailscale", "url": None, "tailscale": None}
        self._skur[ad] = durum
        self.yayinla({"ev": "sunucu_kurulum", "sunucu": ad, "tur": "basladi", "ajanlar": [], "is": "tailscale"})
        surec.stdin.write(((parola or "") + "\n").encode())
        await surec.stdin.drain()
        surec.stdin.close()
        asyncio.create_task(self._sunucu_kur_oku(ad, durum))

    def _tailscale_satiri(self, ad: str, durum: dict, satir: str) -> bool:
        """Kurulumun özel satırları (sudo parolası; Tailscale'inkiler); işlendiyse True (ekranda gösterilmez)."""
        if satir.startswith("ATOLYE_TS "):
            durum["tailscale"] = tailscale_satiri(satir)
            return True
        if satir.startswith("ATOLYE_SSHPORT "):
            durum["ssh_port"] = int(satir.split()[1]) if satir.split()[1:] and satir.split()[1].isdigit() else None
            return True
        if satir.strip() == "ATOLYE_PAROLA_GEREK":
            durum["parola"] = "gerek"
            return True
        if "incorrect password" in satir or "Sorry, try again" in satir or "no password was provided" in satir:
            durum["parola"] = "yanlis"
            return True
        if durum.get("is") == "tailscale" and durum["url"] is None and (m := re.search(r"https://\S+/a/\S+|https://login\.tailscale\.com/\S+", satir)):
            durum["url"] = m.group(0)
            self.yayinla({"ev": "sunucu_kurulum", "sunucu": ad, "tur": "url", "url": durum["url"]})
            return True
        return False

    async def tailscale_kaydet(self, ad: str, ts: dict | None, port: int | None = None):
        """Sunucu tailnet'teyse Tailscale adresini kayda yazar (normal adres korunur) ve yolu hemen yoklar.
        Bağlantı bundan sonra ulaşılabildikçe Tailscale'den gider."""
        if not ad or not ts or not (ts.get("ip") or ts.get("ad")):
            return
        hepsi = self.sunucular()
        s = hepsi.get(ad)
        if not s:
            return
        yeni = {"tailscale": ts.get("ad") or ts.get("ip"), "tailscale_ip": ts.get("ip"),
                "tailscale_port": int(port or s.get("tailscale_port") or 22)}
        if any(s.get(k) != v for k, v in yeni.items()):
            s.update({k: v for k, v in yeni.items() if v})
            self.sunuculari_yaz(hepsi)
        await self.ts_yol_tazele(s)

    async def ts_yol_tazele(self, s: dict):
        """Bir sunucunun yolunu yoklar; değiştiyse açık tüneli yeni yolla yeniden açtırır."""
        eski = TS_YOL.get(s["ad"])
        yeni = await ts_yokla(s)
        t = self.tuneller.get(s["ad"])
        if t and not t._kapali and t.yol_ts != yeni and t.surec and t.surec.returncode is None:
            t.surec.terminate()  # _izle yeniden açar; _args yolu yeniden seçer
        if eski != yeni:
            self.yayinla({"ev": "sunucu_yol", "sunucu": s["ad"], "yol": "tailscale" if yeni else "internet"})

    async def ts_dongusu(self):
        """Tailscale adresi olan sunucuların yolunu düzenli yoklar (telefonda Tailscale açılıp kapanınca
        bağlantı kendiliğinden doğru yoldan sürer)."""
        while True:
            try:
                await asyncio.gather(*(self.ts_yol_tazele(s) for s in self.sunucular().values() if ts_hedef(s)))
            except Exception:
                pass
            await asyncio.sleep(20)

    async def ts_dinleyici_dongusu(self):
        while True:
            try:
                await self.ts_dinleyici_esitle()
            except Exception:
                pass
            await asyncio.sleep(30)

    async def ts_dinleyici_esitle(self) -> dict:
        """Ayara göre Tailscale adresindeki dinleyiciyi açar ya da kapatır (adres değiştiyse yeniden açar)."""
        istenen = TS_DINLE_DOSYASI.exists() and not TERMUX and bool(shutil.which("tailscale")) and bool(self.port)
        ip = None
        if istenen:
            kod, out, _ = await calistir(["tailscale", "ip", "-4"], sure=10)
            ip = out.strip().splitlines()[0] if kod == 0 and out.strip() else None
        if self._ts_sunucu is not None and (not istenen or ip != self._ts_ip):
            self._ts_sunucu.close()
            try:
                await asyncio.wait_for(self._ts_sunucu.wait_closed(), 5)
            except asyncio.TimeoutError:
                pass
            self._ts_sunucu, self._ts_ip = None, None
        if istenen and ip and self._ts_sunucu is None:
            self._ts_sunucu = await serve(self.baglanti, ip, self.port, process_request=self.http,
                                          max_size=64 * 1024 * 1024, ping_interval=20, ping_timeout=60)
            self._ts_ip = ip
        return await self.ts_dinle_durumu()

    async def ts_dinle_durumu(self) -> dict:
        j = await tailscale_json("status", "--peers=false") if shutil.which("tailscale") else None
        kendi = (j or {}).get("Self") or {}
        return {"kurulu": bool(shutil.which("tailscale")), "bagli": (j or {}).get("BackendState") == "Running",
                "acik": TS_DINLE_DOSYASI.exists(), "dinliyor": self._ts_sunucu is not None,
                "adres": (kendi.get("DNSName") or "").rstrip(".") or None, "ip": self._ts_ip, "port": self.port,
                "makine": socket.gethostname(),
                "duvar": await asyncio.to_thread(duvar_durumu, self.port) if self.port else None}

    async def ts_duvar_ac(self, parola: str | None) -> dict:
        """Güvenlik duvarında köprünün portunu Tailscale ağına açar (sudo; parola gerekirse ayrıntıyla döner)."""
        d = await asyncio.to_thread(duvar_durumu, self.port) if self.port else None
        if not d or not d["engelli"]:
            return await self.ts_dinle_durumu()
        if not re.fullmatch(r"[A-Za-z0-9_.-]+", d["bolge"]):
            raise ValueError(_t("geçersiz güvenlik duvarı bölgesi"))
        if parola and ("\n" in parola or len(parola) > 500):
            raise ValueError(_t("geçersiz parola"))
        kod, out, err = await calistir(["bash", "-c", DUVAR_BETIGI], sure=60, girdi=((parola or "") + "\n").encode(),
                                       ortam={"Z": d["bolge"], "R": duvar_kurali(self.port)})
        metin = out + err
        if "ATOLYE_PAROLA_GEREK" in metin:
            raise AyrintiliHata(_t("Güvenlik duvarını değiştirmek için sudo parolası gerekiyor."), {"parola": "gerek"})
        if "incorrect password" in metin or "Sorry, try again" in metin or "no password was provided" in metin:
            raise AyrintiliHata(_t("sudo parolası yanlış."), {"parola": "yanlis"})
        if kod != 0:
            raise RuntimeError(_t("Güvenlik duvarı değiştirilemedi: {e}", e=(metin.strip().splitlines() or ["?"])[-1]))
        return await self.ts_dinle_durumu()

    async def ts_ayni_hesap(self, ip: str) -> bool:
        """Tailnet'ten gelen bağlantının cihazı bu makinenin sahibinin mi (5 dk önbellekte)."""
        k = self._ts_kimlik.get(ip)
        if k and time.monotonic() - k[0] < 300:
            return k[1]
        kendi = ((await tailscale_json("status", "--peers=false")) or {}).get("Self") or {}
        ok = tailscale_ayni_hesap(await tailscale_json("whois", ip), kendi.get("UserID"))
        self._ts_kimlik[ip] = (time.monotonic(), ok)
        return ok

    async def _sunucu_kur_oku(self, ad: str, durum: dict):
        surec = durum["surec"]
        try:
            # Takılan kurulum (yanıt vermeyen ağ, bekleyen istem) sonsuza dek "sürüyor" kalmasın.
            await asyncio.wait_for(self._sunucu_kur_satirlar(ad, durum), SUNUCU_KUR_SURE)
        except asyncio.TimeoutError:
            durum["zaman_asimi"] = True
            try:
                os.killpg(surec.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
        kod = await surec.wait()
        durum["bitti"], durum["kod"] = True, kod
        hata = (None if kod == 0 else _t("İptal edildi.") if durum.get("iptal") else
                _t("Kurulum {dk} dakikada bitmedi; durduruldu.", dk=SUNUCU_KUR_SURE // 60)
                if durum.get("zaman_asimi") else
                _t("SSH bağlantısı kurulamadı.") if kod == 255 else _t("Kurulum tamamlanamadı."))
        olay = {"ev": "sunucu_kurulum", "sunucu": ad, "tur": "bitti", "kod": kod, "hata": hata}
        if not durum.get("zaman_asimi"):
            if kod != 0 and durum.get("parola"):
                olay["parola"] = True
                olay["hata"] = (_t("Sunucuda sudo parolası gerekiyor.") if durum["parola"] == "gerek"
                                else _t("sudo parolası yanlış."))
            elif kod == 4 and durum.get("is") == "tailscale":
                olay["hata"] = _t("Tailscale'e bağlanılamadı: giriş yapılmadı ya da süre doldu.")
        if durum.get("is") == "tailscale":
            olay.update({"is": "tailscale", "tailscale": durum.get("tailscale")})
            if kod == 0 and ad:
                try:
                    await self.tailscale_kaydet(ad, durum.get("tailscale"), durum.get("ssh_port"))
                except Exception:
                    pass
        self.yayinla(olay)

    async def _sunucu_kur_satirlar(self, ad: str, durum: dict):
        surec, kalan = durum["surec"], ""
        while True:
            parca = await surec.stdout.read(4096)
            if not parca:
                break
            kalan += parca.decode(errors="replace")
            *satirlar, kalan = kalan.split("\n")
            if len(kalan) > 4000:
                satirlar.append(kalan)
                kalan = ""
            for ham in satirlar:
                satir = temiz(ham).rstrip()[:400]
                if not satir.strip() or set(satir.strip()) <= set("#=-. %0123456789"):
                    continue  # boş ve yalnız ilerleme çubuğu olan satırlar
                if self._tailscale_satiri(ad, durum, satir):
                    continue
                tur = olay_turu(satir)
                metin = satir[4:] if tur == "adim" else satir[2:] if tur in ("tamam", "uyari") else satir
                if durum.get("is") == "tailscale" and tur != "satir":
                    metin = _t(metin)
                if tur == "adim":
                    durum["adim"] = metin
                durum["satirlar"].append({"tur": tur, "metin": metin})
                self.yayinla({"ev": "sunucu_kurulum", "sunucu": ad, "tur": tur, "metin": metin})

    def sunucu_kur_durum(self, ad: str) -> dict:
        d = self._skur.get(ad)
        if not d:
            return {"var": False}
        return {"var": True, "calisiyor": not d["bitti"], "bitti": d["bitti"], "kod": d["kod"], "adim": d["adim"],
                "satirlar": list(d["satirlar"])[-80:], "ajanlar": d["ajanlar"], "is": d.get("is"),
                "url": d.get("url"), "tailscale": d.get("tailscale")}

    def sunucu_kur_iptal(self, ad: str):
        d = self._skur.get(ad)
        if d and not d["bitti"]:
            d["iptal"] = True
            try:
                os.killpg(d["surec"].pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass

    # --- ajan girişi (tarayıcıda hesap girişi; adres ve kod uygulamaya iletilir)

    async def giris_baslat(self, ajan: str, sunucu: str | None = None):
        """Ajanın hesap girişi. [sunucu] verilirse giriş komutu SSH ile o sunucuda çalışır."""
        if ajan == "claude_jeton" and not sunucu:
            self.giris_iptal()
            return await self._claude_jeton_al()
        if ajan not in GIRIS_KOMUT:
            raise ValueError(_t("bilinmeyen ajan"))
        self.giris_iptal()
        komut = GIRIS_KOMUT[ajan]
        # Tarayıcıyı CLI değil uygulama açar (adres olay olarak gelir).
        env = {**os.environ, "BROWSER": "true", "NO_COLOR": "1"}
        if sunucu:
            s = self._sunucu(sunucu)
            if ajan not in SUNUCU_AJANLARI:
                raise ValueError(_t("bu ajanın sunucuda girişi yok"))
            if ajan == "agy":
                return await self._agy_giris(None, s)
            # CLI'ın giriş komutu önce eski girişten çıkış yapar ve bu, anahtarı sunucu tarafında iptal eder;
            # aynı anahtar başka bir cihazda da kullanılıyorsa orada da giriş düşer. Bu yüzden eski kimlik
            # dosyası yalnız kenara alınır; yeni giriş olmazsa geri konur.
            dosya = {"codex": '"${CODEX_HOME:-$HOME/.codex}/auth.json"',
                     "claude": '"${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json"'}[ajan]
            # İptal edilince bağlantı kopar (HUP): o zaman da giriş komutu durdurulur ve eski dosya geri konur.
            ic = (f'echo ATOLYE_PID=$$; f={dosya}; [ -f "$f" ] && mv -f "$f" "$f.atolye-onceki"; cd ~; '
                  'geri() { if [ -f "$f" ]; then rm -f "$f.atolye-onceki"; '
                  'elif [ -f "$f.atolye-onceki" ]; then mv -f "$f.atolye-onceki" "$f"; fi; }; '
                  'trap \'kill "$p" 2>/dev/null; geri; exit 1\' HUP TERM INT PIPE; '
                  f"BROWSER=true NO_COLOR=1 {shlex.join(komut)} <&0 & p=$!; wait \"$p\"; k=$?; geri; exit $k")
            argv = ssh_hedef(s) + ["--", uzak_bash(ic)]
        else:
            yol = shutil.which(komut[0])
            if not yol:
                raise RuntimeError(_t("{ajan} kurulu değil; önce kur.", ajan=ajan))
            if ajan == "agy":
                return await self._agy_giris(yol)
            argv = [yol, *komut[1:]]
        surec = await asyncio.create_subprocess_exec(
            *argv, stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT, env=env, start_new_session=True)
        durum = {"surec": surec, "ajan": ajan, "url": None, "kod": None, "kod_iste": False,
                 "bitti": False, "basarili": None, "satirlar": deque(maxlen=60),
                 "sunucu": self.sunucular().get(sunucu) if sunucu else None}
        self._giris = durum
        self.yayinla({"ev": "giris", "tur": "basladi", "ajan": ajan, "sunucu": sunucu})
        asyncio.create_task(self._giris_oku(durum))
        asyncio.get_running_loop().call_later(GIRIS_SURESI, self._giris_zaman_asimi, durum)

    async def _agy_giris(self, yol: str | None, s: dict | None = None):
        """Antigravity'nin girişi: `agy -p` adresi verip yalnız 60 sn bekliyor (telefonda tarayıcıya gidip
        dönmeye yetmiyor). Etkileşimli agy ise süresiz bekler: onu geniş bir sanal terminalde açar, "Google
        OAuth"u seçer, adresi okur, yapıştırılan kodu yazar; kimlik dosyası oluşunca kapatırız."""
        if (await uzak_giris_var(s, "agy")) if s else giris_var("agy"):
            # zaten girişli: etkileşimli agy giriş ekranı göstermez
            self.yayinla({"ev": "giris", "tur": "basladi", "ajan": "agy", "sunucu": s and s["ad"]})
            self._giris = {"ajan": "agy", "url": None, "kod": None, "kod_iste": False, "bitti": True,
                           "basarili": True, "surec": None}
            if not s:  # bu makinenin girişi
                self.giris_sorunlari.pop("agy", None)
            self.yayinla({"ev": "giris", "tur": "bitti", "ajan": "agy", "basarili": True, "hata": None})
            return
        klasor = Path(tempfile.mkdtemp(prefix="agy-giris-"))
        env = {**os.environ, "BROWSER": "true", "TERM": "xterm-256color",
               "SSH_CONNECTION": "127.0.0.1 1 127.0.0.1 22", "SSH_CLIENT": "127.0.0.1 1 22"}
        if s:  # sunucuda: ssh -tt bu sanal terminalin boyutunu karşıya iletir, SSH_CONNECTION orada zaten var
            argv = [("-tt" if x == "-T" else x) for x in ssh_hedef(s)] + [
                "--", uzak_bash('d="$(mktemp -d)"; cd "$d" && BROWSER=true agy; cd ~; rm -rf "$d"')]
        else:
            argv = [yol]
        kuyruk: asyncio.Queue = asyncio.Queue()
        surec = SanalTTY(argv, klasor, env, 3000, 60, kuyruk.put_nowait)  # geniş: adres tek satırda gelsin
        durum = {"surec": surec, "kuyruk": kuyruk, "ajan": "agy", "url": None, "kod": None, "kod_iste": False, "pty": True,
                 "bitti": False, "basarili": None, "satirlar": deque(maxlen=60), "sunucu": s, "_son_bakis": 0.0}
        self._giris = durum
        self.yayinla({"ev": "giris", "tur": "basladi", "ajan": "agy", "sunucu": s and s["ad"]})
        asyncio.create_task(self._agy_giris_oku(durum, klasor))
        asyncio.get_running_loop().call_later(GIRIS_SURESI, self._giris_zaman_asimi, durum)

    async def _agy_giris_oku(self, durum: dict, klasor: Path):
        surec, kuyruk = durum["surec"], durum["kuyruk"]
        tampon, secildi, hata = "", False, None
        try:
            while not durum["bitti"]:
                try:
                    veri = await asyncio.wait_for(kuyruk.get(), 1.0)
                except asyncio.TimeoutError:
                    veri = None
                if veri == b"" or surec.kod() is not None:
                    break
                if (durum["url"] or secildi) and await self._agy_girisli(durum):
                    break  # giriş tamam
                if not veri:
                    continue
                duz = re.sub(r"\x1b\[[0-9;?<>=]*[a-zA-Z~]|\x1b\][^\x07]*\x07|\x1b[=>78()]", "\n",
                             veri.decode(errors="replace"))
                tampon = (tampon + duz)[-20000:]
                if not secildi and "Google OAuth" in tampon:
                    secildi = True
                    surec.yaz(b"\r")  # 1. Google OAuth
                if durum["url"] is None and (m := re.search(r"https://accounts\.google\.com/[^\s\x07]+(?=\s)", tampon)):
                    durum["url"] = m.group(0)
                    self.yayinla({"ev": "giris", "tur": "url", "ajan": "agy", "url": durum["url"]})
                    durum["kod_iste"] = True
                    self.yayinla({"ev": "giris", "tur": "kod_iste", "ajan": "agy"})
                if (m := re.search(r"Got an error:\s*\n*\s*([^\n]+)", tampon)):
                    hata = m.group(1).strip()
                    break
        finally:
            basarili = hata is None and await self._agy_girisli(durum, zorla=True)
            await surec.kapat()
            shutil.rmtree(klasor, ignore_errors=True)
            durum["bitti"], durum["basarili"] = True, basarili
            if not basarili:
                if "Malformed" in (hata or "") or "invalid_grant" in (hata or ""):
                    hata = _t("Kod kabul edilmedi (eksik ya da eski kod). Yeniden dene; yeni adresin kodunu yapıştır.")
                elif hata:
                    hata = _t("Giriş tamamlanamadı: {hata}", hata=hata)
                else:
                    hata = (_t("Süre doldu.") if durum.get("zaman_asimi") else
                            _t("İptal edildi.") if durum.get("iptal") else _t("Giriş tamamlanamadı."))
            if basarili and not durum.get("sunucu"):
                self.giris_sorunlari.pop("agy", None)
            self.yayinla({"ev": "giris", "tur": "bitti", "ajan": "agy", "basarili": basarili, "hata": hata})

    async def _claude_jeton_al(self):
        """Sunucular için Claude'un uzun ömürlü giriş anahtarı (`claude setup-token`): bu cihazın girişini
        değiştirmez, ayrı bir anahtar üretir; köprü onu kimlik.json'da tutar, sunuculara kimlik kanalıyla verir.
        Etkileşimli komut geniş bir sanal terminalde açılır (adres ve anahtar tek satırda gelsin)."""
        yol = shutil.which("claude")
        if not yol:
            raise RuntimeError(_t("Claude bu cihazda kurulu değil."))
        env = {**os.environ, "BROWSER": "true", "TERM": "xterm-256color"}
        kuyruk: asyncio.Queue = asyncio.Queue()
        surec = SanalTTY([yol, "setup-token"], Path.home(), env, 3000, 60, kuyruk.put_nowait)
        durum = {"surec": surec, "kuyruk": kuyruk, "ajan": "claude_jeton", "url": None, "kod": None, "kod_iste": False, "pty": True,
                 "bitti": False, "basarili": None, "satirlar": deque(maxlen=60), "sunucu": None}
        self._giris = durum
        self.yayinla({"ev": "giris", "tur": "basladi", "ajan": "claude_jeton", "sunucu": None})
        asyncio.create_task(self._claude_jeton_oku(durum))
        asyncio.get_running_loop().call_later(GIRIS_SURESI, self._giris_zaman_asimi, durum)

    async def _claude_jeton_oku(self, durum: dict):
        surec, kuyruk = durum["surec"], durum["kuyruk"]
        tampon, enter, jeton, hata = "", 0, None, None
        temizle = re.compile(r"\x1b\[[0-9;?<>=]*[a-zA-Z~]|\x1b\][^\x07]*\x07|\x1b[=>78()]")
        jeton_ara = re.compile(r"sk-ant-oat\d+-[A-Za-z0-9_\-]{20,}")
        try:
            while not durum["bitti"]:
                try:
                    veri = await asyncio.wait_for(kuyruk.get(), 1.0)
                except asyncio.TimeoutError:
                    veri = None
                if veri:  # süreç anahtarı yazıp hemen kapanabilir: son parça da okunur
                    duz = temizle.sub("\n", veri.decode(errors="replace"))
                    tampon = (tampon + duz)[-30000:]
                    if m := jeton_ara.search(tampon):
                        jeton = m.group(0)
                        break
                    if m := re.search(r"(?i)oauth error:?\s*([^\n]{0,300})", tampon):
                        hata = m.group(1).strip()
                        break
                if veri == b"" or surec.kod() is not None:
                    break
                if not veri:
                    continue
                if durum["url"] is None and (m := re.search(r"https://\S*(?:oauth|authorize)\S*", tampon)):
                    durum["url"] = m.group(0).rstrip(".,)")
                    self.yayinla({"ev": "giris", "tur": "url", "ajan": "claude_jeton", "url": durum["url"]})
                    durum["kod_iste"] = True
                    self.yayinla({"ev": "giris", "tur": "kod_iste", "ajan": "claude_jeton"})
                elif durum["url"] is None and enter < 5 and re.search(r"(?i)enter to (confirm|continue)", duz):
                    enter += 1  # ilk açılış ekranları (tema vb.): varsayılanla geç
                    surec.yaz(b"\r")
        finally:
            await surec.kapat()
            if jeton:
                d = kimlik_oku()
                d["claude"] = jeton
                kimlik_yaz(d)
            basarili = bool(jeton)
            durum["bitti"], durum["basarili"] = True, basarili
            if not basarili:
                son = " ".join(x.strip() for x in tampon.splitlines() if len(x.strip()) > 3)[-300:]
                if hata and ("wasn't accepted" in hata or "invalid" in hata.lower()):
                    hata = (_t("Kod kabul edilmedi (eksik, süresi dolmuş ya da önceki bir denemeden). "
                            "Yeniden dene; açılan yeni sayfanın kodunu yapıştır."))
                hata = (_t("Süre doldu.") if durum.get("zaman_asimi") else _t("İptal edildi.") if durum.get("iptal") else
                        _t("Anahtar alınamadı: {hata}", hata=hata) if hata else
                        _t("Anahtar alınamadı. Claude'un son mesajı: {son}", son=son) if son else _t("Anahtar alınamadı."))
            self.yayinla({"ev": "giris", "tur": "bitti", "ajan": "claude_jeton", "basarili": basarili,
                          "hata": None if basarili else hata})

    async def _agy_girisli(self, durum: dict, zorla: bool = False) -> bool:
        s = durum.get("sunucu")
        if not s:
            return giris_var("agy")
        # sunucuda SSH ile bakılır: adres geldikten sonra 3 sn'de bir
        if not zorla and (not durum["url"] or time.monotonic() - durum["_son_bakis"] < 3):
            return False
        durum["_son_bakis"] = time.monotonic()
        return await uzak_giris_var(s, "agy")

    def _giris_zaman_asimi(self, durum: dict):
        if not durum["bitti"]:
            durum["zaman_asimi"] = True
            self.giris_iptal()

    async def _giris_oku(self, durum: dict):
        surec, ajan = durum["surec"], durum["ajan"]
        tampon = ""
        while True:
            parca = await surec.stdout.read(2048)
            if not parca:
                break
            tampon = (tampon + parca.decode(errors="replace"))[-8000:]
            satirlar = [temiz(x).rstrip() for x in tampon.split("\n")]
            for satir in satirlar:
                if satir.startswith("ATOLYE_PID=") and satir[11:].strip().isdigit():
                    durum["uzak_pid"] = int(satir[11:].strip())
                    continue
                if durum["url"] is None and (m := URL.search(satir)):
                    durum["url"] = m.group(0).rstrip(".,)")
                    self.yayinla({"ev": "giris", "tur": "url", "ajan": ajan, "url": durum["url"]})
                if durum["kod"] is None and (m := CIHAZ_KODU.match(satir) or CIHAZ_KODU_SATIRDA.search(satir)):
                    durum["kod"] = m.group(1)
                    self.yayinla({"ev": "giris", "tur": "kod", "ajan": ajan, "kod": durum["kod"]})
                kucuk = satir.lower()
                if not durum["kod_iste"] and ("paste code" in kucuk or (ajan == "agy" and durum["url"] and (
                        "code" in kucuk or "kod" in kucuk))):
                    durum["kod_iste"] = True
                    self.yayinla({"ev": "giris", "tur": "kod_iste", "ajan": ajan})
        kod = await surec.wait()
        if durum.get("sunucu"):
            basarili = kod == 0 and await uzak_giris_var(durum["sunucu"], ajan)
        else:
            basarili = kod == 0 and (giris_var(ajan) if ajan in ("claude", "codex") else True)
        if basarili and ajan == "gh":
            # git push/clone de GitHub CLI'ın kimliğini kullansın
            await calistir(["gh", "auth", "setup-git"], sure=30)
        durum["bitti"], durum["basarili"] = True, basarili
        hata = None
        if not basarili:
            hata = _t("Süre doldu.") if durum.get("zaman_asimi") else \
                _t("İptal edildi.") if durum.get("iptal") else _t("Giriş tamamlanamadı (çıkış {kod}).", kod=kod)
        if basarili and not durum.get("sunucu"):
            self.giris_sorunlari.pop(ajan, None)
        self.yayinla({"ev": "giris", "tur": "bitti", "ajan": ajan, "basarili": basarili, "hata": hata})

    async def giris_kod_gonder(self, kod: str):
        d = self._giris
        if not d or d["bitti"] or (not getattr(d["surec"], "stdin", None) and d.get("pty") is None):
            raise ValueError(_t("Çalışan bir giriş yok."))
        kod = kod.strip()
        if not kod or len(kod) > 2000 or "\n" in kod:
            raise ValueError(_t("geçersiz kod"))
        if d.get("pty") is not None:  # agy: sanal terminale yazılır, Enter ile gönderilir
            d["surec"].yaz(kod.encode() + b"\r")
            return
        d["surec"].stdin.write((kod + "\n").encode())
        await d["surec"].stdin.drain()

    def giris_iptal(self):
        d = self._giris
        if d and not d["bitti"]:
            d["iptal"] = True
            # Sunucudaki giriş: SSH kopunca uzak komut haber almaz; PID'iyle durdur (eski kimlik geri konur).
            if d.get("sunucu") and d.get("uzak_pid"):
                asyncio.ensure_future(calistir(ssh_hedef(d["sunucu"]) + ["--", f"kill -TERM {int(d['uzak_pid'])}"],
                                               sure=20))
            try:
                os.killpg(d["surec"].pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass

    def giris_durum(self) -> dict:
        d = self._giris
        if not d:
            return {"var": False}
        return {"var": True, "ajan": d["ajan"], "calisiyor": not d["bitti"], "url": d["url"], "kod": d["kod"],
                "kod_iste": d["kod_iste"], "basarili": d["basarili"]}

    # --- köprünün kendini güncellemesi

    # --- terminal

    def terminal_ac(self, cwd, sutun: int = 80, satir: int = 24, sunucu: str | None = None,
                    klasor: str | None = None) -> Terminal:
        """Bu makinede bir kabuk ya da kayıtlı bir sunucuya SSH terminali (ssh -tt, giriş kabuğu)."""
        if sunucu:
            s = self.sunucular().get(sunucu)
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            hedef, on = kimlik_ssh(s, [("-tt" if x == "-T" else x) for x in ssh_hedef(s)])
            ic = on + f"cd {_uzak_hedef(klasor or '~')} 2>/dev/null; exec \"${{SHELL:-bash}}\" -l"
            t = Terminal(self, Path.home(), sutun, satir, argv=hedef + ["--", uzak_bash(ic)],
                         baslik=f"{sunucu}:{klasor or '~'}")
        else:
            t = Terminal(self, guvenli_yol(cwd or KOK), sutun, satir)
        self.terminaller[t.id] = t
        return t

    async def kullaniciya_calistir(self, o: "Oturum", komut: str, neden: str) -> dict:
        """Ajanın "kullaniciya_calistir" aracı: parola ya da etkileşim isteyen bir komutu oturumun makinesinde
        açılan terminale hazır yazar; kullanıcı Enter'a basar, parolasını girer. Komut bitince çıkış kodu ve
        çıktı ajana döner (parola ekrana yansımaz, çıktıda yoktur)."""
        komut = (komut or "").strip()
        if not komut or "\n" in komut:
            raise ValueError(_t("tek satırlık bir komut ver"))
        t = self.terminal_ac(o.cwd, 100, 30, sunucu=o.sunucu, klasor=o.uzak_klasor if o.sunucu else None)
        if WINDOWS and not o.sunucu:  # PowerShell: $? doğru/yanlış; dış komutun kodu $LASTEXITCODE
            isaret = "[atolye: cikis $k]"  # ASCII: konsol kod sayfası Türkçe harfleri bozmasın
            yazi = f"{komut}; $k = if ($?) {{0}} elseif ($LASTEXITCODE) {{$LASTEXITCODE}} else {{1}}; " \
                   f"echo \"{isaret}\""
        else:
            isaret = "[atölye: çıkış $?]"
            yazi = f"{komut}; echo \"{isaret}\""
        tampon: list[str] = []
        bitti: asyncio.Future = asyncio.get_running_loop().create_future()
        desen = re.compile(r"\[at[öo]lye: (?:çıkış|cikis) (\d+)\]")

        def dinle(veri):
            if bitti.done():
                return
            if veri is None:
                bitti.set_result(None)
                return
            tampon.append(veri)
            duz = ANSI.sub("", "".join(tampon)[-20000:])
            if (m := desen.search(duz)):
                bitti.set_result(int(m.group(1)))
        t.dinleyiciler.append(dinle)
        asyncio.get_running_loop().call_later(1.2, t.yaz, yazi)
        istek = {"ev": "terminal_istek", "tid": t.id, "komut": komut, "neden": neden, "sunucu": o.sunucu,
                 "durum": "bekliyor"}
        o.yay(istek)
        # ajan aracı iptal ederse (kullanıcı başka bir şey yazdı) bekleyiş biter, kart "iptal" olur
        o.__dict__.setdefault("_terminal_bekleyen", []).append(bitti)
        try:
            kod = await asyncio.wait_for(asyncio.shield(bitti), 570)
        except asyncio.TimeoutError:
            o.yay({**istek, "durum": "zaman_asimi"})
            return {"durum": "bekliyor", "metin": _t("Kullanıcı 9,5 dakikada komutu çalıştırmadı. Terminal açık "
                                                  "duruyor; kullanıcıya çalıştırmasını hatırlat ve turu bitir.")}
        finally:
            if dinle in t.dinleyiciler:
                t.dinleyiciler.remove(dinle)
            with contextlib.suppress(ValueError):
                o._terminal_bekleyen.remove(bitti)
        if kod == "iptal":
            o.yay({**istek, "durum": "iptal"})
            return {"durum": "iptal", "metin": _t("İptal edildi.")}
        if kod is None:
            o.yay({**istek, "durum": "kapandi"})
            return {"durum": "kapandi", "metin": _t("Kullanıcı terminali komutu çalıştırmadan kapattı.")}
        # kabuğun görünmez dizileri (OSC: başlık, komut işaretleri) ve renkler atılır
        duz = ANSI.sub("", re.sub(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)", "", "".join(tampon))).replace("\r", "")
        # yalnız komutun çıktısı: hazır yazılan satırın yankısından sonra, gerçek işaretten önce
        ilk = duz.find(isaret)
        bas = duz.find("\n", ilk) + 1 if ilk >= 0 else 0
        m = desen.search(duz, bas)
        cikti = duz[bas:m.start() if m else len(duz)].strip()
        o.yay({**istek, "durum": "bitti", "kod": kod})
        return {"durum": "bitti", "kod": kod,
                "metin": _t("Kullanıcı komutu çalıştırdı; çıkış kodu {kod}.\nÇıktı (son kısım):\n{cikti}", kod=kod, cikti=kisa(cikti[-4000:], 4000))}

    async def ekran_durdur(self, telefon: bool = False):
        """Kullanıcı ekran kontrolünü durdurdu (masaüstünde şerit, telefonda kayan düğme): ekranı kullanan ajanlar
        durur, izinler geri alınır, uzaktan kontrol oturumu kapanır. telefon: bilgisayardaki köprüye bağlı
        telefonun şeridinden: yalnız telefonu kullanan ajanlar durur, bilgisayarın ekranına dokunulmaz."""
        if telefon:
            for o in list(self.oturumlar.values()):
                if getattr(o, "telefon_izinli", False):
                    o.telefon_izinli = False
                    if o.durum == "calisiyor":
                        with contextlib.suppress(Exception):
                            await o.durdur()
                    o.yay({"ev": "uyari", "bilgi": True,
                           "metin": _t("Telefon kontrolünü durdurdun; ajan durduruldu.")})
            return
        for o in list(self.oturumlar.values()):
            if getattr(o, "ekran_izinli", False):
                o.ekran_izinli = False
                if o.durum == "calisiyor":
                    try:
                        await o.durdur()
                    except Exception:  # noqa: BLE001 — biri durmasa da ötekiler dursun
                        pass
                o.yay({"ev": "uyari", "bilgi": True, "metin": _t("Ekran kontrolünü durdurdun; ajan durduruldu.")})
        await EKRAN.kapat()
        if (lifeos := lifeos_ekrani()) is not None:
            # LifeOS'un portal oturumu ve yardımcısı hemen kapanır; ayar açık kalır
            await calistir([lifeos, "ekran", "denetim", "durdur"], sure=15, ortam=masaustu_ortami())

    async def ekran_istegi(self, op: str, m: dict) -> dict:
        """Ekran MCP'sinden (bu makinenin ekranı) ya da telefon MCP'sinden (hedef=telefon: bilgisayardaki ajan
        bağlı telefonu kullanır) gelen istek."""
        if m.get("hedef") != "telefon" or TERMUX:
            return await self._ekran_istegi(op, m)
        o = self.oturumlar.get(str(m.get("ana") or ""))
        if not o:
            raise ValueError(_t("oturum bulunamadı"))
        TELEFON_HEDEF.set(True)
        if not ANDROID_EKRAN:
            for _ in range(20):  # ajan başka uygulama açınca Atölye'nin bağlantısı kısa süre kopabilir
                await asyncio.sleep(0.5)
                if ANDROID_EKRAN:
                    break
            else:
                raise RuntimeError(_t(
                    "Telefon bu makineye bağlı değil: telefonda Atölye açık olmalı ve Ayarlar › Ajanlar ve izinler › "
                    "\"Bu telefonu ajanlara aç\" açık olmalı (Android'de Erişilebilirlik › Atölye telefon kontrolü de). "
                    "Kullanıcıya bunu söyle."))
        if not getattr(o, "telefon_izinli", False):
            karar = await o.kopru_onayi(_t("Telefon kontrolü"),
                                        _t("{ajan} telefonunun ekranını görmek, dokunmak ve yazmak istiyor",
                                           ajan=ajanin_adi(o.ajan)), {})
            if karar not in ("izin", "hep"):
                raise PermissionError(_t("Kullanıcı telefon kontrolüne izin vermedi; telefonu kullanma."))
            o.telefon_izinli = True
        # Bilgisayarın ekranıyla telefonun ölçeği karışmasın
        o.ekran_olcek, o._tel_olcek = getattr(o, "_tel_olcek", None), getattr(o, "ekran_olcek", None)
        try:
            adimlar = (m.get("adimlar") if op == "ekran_toplu" else [{**m, "eylem": m.get("eylem")}]) \
                if op in ("ekran_toplu", "ekran_eylem") else []
            for adim in adimlar if isinstance(adimlar, list) else []:
                if isinstance(adim, dict) and adim.get("eylem") == "tikla":
                    await self._telefon_dokunus_denetimi(o, adim)
            r = await self._ekran_istegi(op, m)
        finally:
            o._tel_olcek, o.ekran_olcek = getattr(o, "ekran_olcek", None), o._tel_olcek
        agac = r.get("metin") or r.get("agac")
        if isinstance(agac, str) and agac.strip():
            o._tel_agac = agac
        return r

    async def _telefon_dokunus_denetimi(self, o: "Oturum", adim: dict):
        """Ödeme düğmesine dokunulmaz; gönderme/silme gibi adımlar telefonun üstündeki onayla yapılır."""
        agac = getattr(o, "_tel_agac", "") or ""
        if adim.get("oge") is not None:
            yazi = telefon_oge_yazisi(agac, no=int(adim["oge"]))
        else:
            try:
                yazi = telefon_oge_yazisi(agac, x=float(adim.get("x")), y=float(adim.get("y")))
            except (TypeError, ValueError):
                yazi = ""
        if not yazi:
            return
        if ODEME_DESENI.search(yazi):
            raise PermissionError(_t("«{yazi}» bir ödeme adımı: Atölye ödeme, satın alma ve para gönderme adımlarına "
                                     "dokunmaz. Kullanıcıya bu son adımı kendisinin yapmasını söyle.", yazi=kisa(yazi, 60)))
        if ONAYLI_DESENI.search(yazi):
            try:
                y = await self.cihaz_istegi("onay", {"metin": _t("{ajan} «{yazi}» düğmesine dokunmak istiyor.",
                                                                ajan=ajanin_adi(o.ajan), yazi=kisa(yazi, 60))},
                                            sure=75)
                evet = (y.get("sonuc") if isinstance(y, dict) else y) is True
            except RuntimeError as e:
                if "MissingPlugin" in str(e) or "notImplemented" in str(e) or "No implementation" in str(e):
                    evet = await o.kopru_onayi(_t("Telefon kontrolü"), _t("«{yazi}» düğmesine dokunulsun mu?",
                                                                         yazi=kisa(yazi, 60)), {}) in ("izin", "hep")
                else:
                    raise
            if not evet:
                raise PermissionError(_t("Kullanıcı «{yazi}» adımını onaylamadı; yapma ve ne yapmak istediğini "
                                         "sor.", yazi=kisa(yazi, 60)))

    async def _ekran_istegi(self, op: str, m: dict) -> dict:
        """Ajanın ekran MCP'sinden: görüntü ya da eylem. İlk kullanımda onay kartı; koordinatlar modelin gördüğü
        (küçültülmüş) görüntüden masaüstü akışının boyutuna çevrilir."""
        o = self.oturumlar.get(str(m.get("ana") or ""))
        if not o:
            raise ValueError(_t("oturum bulunamadı"))
        if not TELEFON_HEDEF.get() and not ekran_ayari().get("acik"):
            raise PermissionError(_t("Telefon kontrolü kapalı: kullanıcı Atölye'de Ayarlar › Ajanlar ve izinler › "
                                     "Telefon kontrolü'nü açmalı (ve Android'de Erişilebilirlik › Atölye telefon "
                                     "kontrolü hizmetini).") if TERMUX else
                                  _t("Bilgisayar kontrolü kapalı: kullanıcı Atölye'de Ayarlar › Ajanlar ve izinler › "
                                     "Bilgisayar kontrolü'nü açmalı."))
        if not TELEFON_HEDEF.get() and not getattr(o, "ekran_izinli", False):
            karar = await o.kopru_onayi(_t("Bilgisayar kontrolü"),
                                        _t("{ajan} ekranını görmek, fareyi ve klavyeyi kullanmak istiyor",
                                           ajan=ajanin_adi(o.ajan)), {})
            if karar not in ("izin", "hep"):
                raise PermissionError(_t("Kullanıcı bilgisayar kontrolüne izin vermedi; ekranı kullanma."))
            o.ekran_izinli = True
        if not TELEFON_HEDEF.get() and (lifeos := lifeos_ekrani()) is not None:
            return await self._lifeos_ekran(o, lifeos, op, m)
        if TERMUX and not ANDROID_EKRAN:
            # Ajan başka bir uygulama açınca Atölye arka plana düşer; bağlantısı kısa süre kopabilir: geri gelsin
            for _ in range(30):
                await asyncio.sleep(0.5)
                if ANDROID_EKRAN:
                    break
            else:
                raise RuntimeError(_t("Atölye uygulaması köprüye bağlı değil (arka planda kapatılmış ya da "
                                      "bağlantısı kopmuş olabilir). Ayar ve izinler açık; kullanıcıdan Atölye'yi "
                                      "bir kez öne getirmesini iste, sonra yeniden dene."))
        if op == "ekran_ogeleri":
            return {"metin": await self._ogeler_metni(o)}
        if op == "ekran_toplu":
            adimlar = m.get("adimlar")
            if not isinstance(adimlar, list) or not adimlar:
                raise ValueError(_t("adimlar boş"))
            acilan = []
            for i, adim in enumerate(adimlar[:25], 1):
                if not isinstance(adim, dict):
                    raise ValueError(_t("adım bir nesne olmalı"))
                eylem = str(adim.get("eylem") or "")
                if eylem == "bekle":
                    await asyncio.sleep(max(0.1, min(5.0, float(adim.get("sure") or 1))))
                    continue
                try:
                    y = await self._ekran_eylemi(o, {**adim, "eylem": eylem})
                except Exception as e:  # noqa: BLE001
                    sonra = await self._ekran_sonrasi(o, m)
                    raise RuntimeError(_t("{i}. adımda durdu ({eylem}): {e}", i=i, eylem=eylem, e=e)
                                       + ("\n\n" + sonra["metin"] if sonra.get("metin") else ""))
                if y.get("acilan"):
                    acilan.append(y["acilan"])
                if i < min(len(adimlar), 25) or eylem == "uygulama_ac":  # sonuncudan sonra _ekran_sonrasi bekler
                    await self._ekran_dursun(eylem)
            return {**await self._ekran_sonrasi(o, m), "acilan": ", ".join(acilan) or None}
        if op == "ekran_goruntusu":
            return await self._ekran_goruntusu(o)
        y = await self._ekran_eylemi(o, m)
        if y.get("acilan") and not await self._telefon_sakin(400, 300, 4000, olay_bekle=1500):
            await asyncio.sleep(1.5)  # uygulama açılsın
        return {**y, **await self._ekran_sonrasi(o, m)}

    LIFEOS_EYLEM = {"tikla": ("screen_click", "click"), "tasi": ("screen_move", "move"),
                    "kaydir": ("screen_scroll", "scroll"), "surukle": ("screen_drag", "drag"),
                    "yaz": ("screen_type", "type"), "tus": ("screen_key", "key"),
                    "uygulama_ac": ("app_open", "open_app"), "bekle": (None, "wait")}

    @staticmethod
    def _lifeos_argumanlari(m: dict) -> dict:
        """Atölye'nin ekran eylemi alanları LifeOS aracının alanlarına (adım için de aynı)."""
        a = {"element": m.get("oge"), "x": m.get("x"), "y": m.get("y"), "x2": m.get("x2"), "y2": m.get("y2"),
             "text": m.get("metin"), "keys": m.get("tuslar"), "amount": m.get("miktar"), "name": m.get("ad"),
             "button": {"sol": "left", "sag": "right", "orta": "middle"}.get(m.get("dugme") or ""),
             "double": m.get("cift"), "terminal": m.get("terminal"), "seconds": m.get("sure")}
        return {k: v for k, v in a.items() if v is not None and v != ""}

    async def _lifeos_ekran(self, o, exe: str, op: str, m: dict) -> dict:
        """LifeOS'ta ekran istekleri LifeOS'un ekran araçlarına gider (lifeos mcp sun); cevabı (metin ve resim)
        ajana olduğu gibi döner. LifeOS'ta bilgisayar kontrolünü yalnız kullanıcı açar: LifeOS "kapalı" derse
        (Yankı'dan ya da komut satırından kapatılmış olabilir) kendiliğinden açılmaz, Atölye'de kullanıcıya sorulur;
        izin verirse açılıp istek bir kez yinelenir (kapalıyken araç hiçbir şey yapmadan reddettiği için güvenli)."""
        if op == "ekran_ogeleri":
            ad, a = "screen_elements", {}
        elif op == "ekran_goruntusu":
            ad, a = "screen_shot", {}
        elif op == "ekran_toplu":
            adimlar = m.get("adimlar")
            if not isinstance(adimlar, list) or not adimlar:
                raise ValueError(_t("adimlar boş"))
            steps = []
            for adim in adimlar[:25]:
                if not isinstance(adim, dict):
                    raise ValueError(_t("adım bir nesne olmalı"))
                eylem = self.LIFEOS_EYLEM.get(str(adim.get("eylem") or ""))
                if not eylem:
                    raise ValueError(_t("bilinmeyen ekran eylemi"))
                steps.append({"action": eylem[1], **self._lifeos_argumanlari(adim)})
            ad, a = "screen_batch", {"steps": steps, "screenshot": bool(m.get("goruntu"))}
        else:
            eylem = self.LIFEOS_EYLEM.get(str(m.get("eylem") or ""))
            if not eylem or not eylem[0]:
                raise ValueError(_t("bilinmeyen ekran eylemi"))
            ad, a = eylem[0], {**self._lifeos_argumanlari(m), **({"screenshot": True} if m.get("goruntu") else {})}
        try:
            return {"icerik": await LIFEOS_EKRAN.cagir(exe, ad, a)}
        except RuntimeError as e:
            if "ekran denetim aç" not in str(e):
                raise
        karar = await o.kopru_onayi(_t("LifeOS bilgisayar kontrolü"),
                                    _t("Bilgisayar kontrolü LifeOS'ta kapalı. {ajan} için açılsın mı?",
                                       ajan=ajanin_adi(o.ajan)), {}, her_zaman_sor=True)
        if karar not in ("izin", "hep"):
            raise PermissionError(_t("Bilgisayar kontrolü LifeOS'ta kapalı ve kullanıcı açmadı; ekranı kullanma."))
        await calistir([exe, "ekran", "denetim", "aç"], sure=15, ortam=masaustu_ortami())
        return {"icerik": await LIFEOS_EKRAN.cagir(exe, ad, a)}

    async def _telefon_sakin(self, en_az: int, sessiz: int, en_cok: int, agac: bool = False, olay_bekle: int = 500):
        """Telefonda ekran duruluncaya dek bekler: eylemin yol açtığı değişiklik başlayıp pencere olayları kesilince
        (ağaç istenirse iki okumada aynı olunca); sabit beklemeden hızlı. Eski uygulama bunu bilmiyorsa None:
        çağıran sabit beklemeye döner (5 dakika sonra yeniden denenir)."""
        if ekran_destegi() != "android" or time.monotonic() - getattr(self, "_sakin_yok", -1e9) < 300:
            return None
        try:
            y = await self.cihaz_istegi("sakin_agac" if agac else "sakin",
                                        {"en_az": en_az, "sessiz": sessiz, "en_cok": en_cok, "olay_bekle": olay_bekle},
                                        sure=en_cok / 1000 + 20)
        except RuntimeError as e:
            if "MissingPlugin" in str(e) or "notImplemented" in str(e) or "No implementation" in str(e):
                self._sakin_yok = time.monotonic()
                return None
            raise
        return y.get("sonuc") if agac else True

    async def _ekran_dursun(self, eylem: str):
        """Toplu adımlar arası: telefonda ekran duruluncaya dek, bilgisayarda kısa sabit bekleme."""
        if eylem == "uygulama_ac":
            if not await self._telefon_sakin(400, 300, 4000, olay_bekle=1500):
                await asyncio.sleep(1.5)
        elif not await self._telefon_sakin(100, 120, 1500, olay_bekle=400):
            await asyncio.sleep(0.2)

    async def _ekran_sonrasi(self, o: "Oturum", m: dict) -> dict:
        """Eylemden sonra: ekranın güncel öğeleri (metin; ayrı bir görüntü turu gerekmesin), istenirse görüntü.
        Telefonda ekran duruluncaya dek beklenir ve ağaç aynı istekte gelir."""
        d: dict = {}
        try:
            if ekran_destegi() == "android":
                metin = await self._telefon_sakin(150, 150, 2500, agac=True)
                if metin is None:
                    await asyncio.sleep(0.4)
                    metin = await self._ogeler_metni(o)
            else:
                metin = await self._ogeler_metni(o, await self._masaustu_sakin())
            d["metin"] = str(metin)
        except Exception as e:  # noqa: BLE001
            d["metin"] = _t("(öğeler okunamadı: {e})", e=kisa(str(e), 200))
        if m.get("goruntu"):
            d.update(await self._ekran_goruntusu(o, ogeler=False))
        return d

    async def _masaustu_sakin(self) -> dict:
        """Bilgisayarda eylemden sonra: öğe listesi değişmeyi bırakınca (iki ardışık okuma aynı) döner, sabit
        beklemeden hızlı. Liste boşsa (tarayıcı içeriği, oyun) ya da okuma yavaşsa değişim görülemez: 0,4 sn."""
        bas = time.monotonic()
        await asyncio.sleep(0.12)
        onceki = None
        while True:
            t = time.monotonic()
            y = await EKRAN.iste({"op": "ogeler"})
            liste = y.get("liste") or {}
            gecen = time.monotonic() - bas
            if not liste.get("ogeler") or time.monotonic() - t > 0.25:
                if gecen >= 0.4:
                    return y
                await asyncio.sleep(0.4 - gecen)
                return await EKRAN.iste({"op": "ogeler"})
            if liste == onceki or gecen >= 1.5:
                return y
            onceki = liste
            await asyncio.sleep(0.08)

    async def _ogeler_metni(self, o: "Oturum", y: dict | None = None) -> str:
        if ekran_destegi() == "android":
            return str((await self.cihaz_istegi("agac", {}, sure=20)).get("sonuc") or "")
        y = y or await EKRAN.iste({"op": "ogeler"})
        liste = y.get("liste") or {}
        olcek = getattr(o, "ekran_olcek", None)
        aw, ay = y.get("genislik"), y.get("yukseklik")
        if not olcek and aw and ay:  # görüntü alınmadan: ekran_goruntusu'nun vereceği ölçek
            gw = min(aw, EKRAN_EN)
            olcek = o.ekran_olcek = (gw, round(ay * gw / aw), aw, ay)
        return ogeleri_yaz(liste, olcek)

    async def _ekran_goruntusu(self, o: "Oturum", ogeler: bool = True) -> dict:
        if ekran_destegi() == "android":
            return await self.telefon_ekran(o, "ekran_goruntusu", {})
        akis = await EKRAN.iste({"op": "baslat"})  # ilk seferde masaüstü izin penceresi
        d = None
        if not WINDOWS and time.monotonic() - getattr(self, "_akis_yok", -1e9) > 600:
            # Linux: portalın ekran akışından (hızlı, masaüstünden bağımsız); olmazsa spectacle/grim
            try:
                y = await EKRAN.iste({"op": "goruntu", "en": EKRAN_EN})
                o.ekran_olcek = (y["genislik"], y["yukseklik"], akis.get("genislik") or y["kare_genislik"],
                                 akis.get("yukseklik") or y["kare_yukseklik"])
                d = {k: y[k] for k in ("veri", "tur", "genislik", "yukseklik")}
            except RuntimeError as e:
                print(f"ekran akışı kullanılamadı, eski yola dönülüyor: {e}", file=sys.stderr, flush=True)
                self._akis_yok = time.monotonic()
        o.ekran_birlesik = False
        if d is None:
            png, w, h = await ekran_goruntusu_al()
            veri, tur, gw, gy = await asyncio.to_thread(ekran_goruntusu_hazirla, png, w, h)
            aw, ay = akis.get("genislik") or w, akis.get("yukseklik") or h
            o.ekran_olcek = (gw, gy, aw, ay)
            # Yedek yol (spectacle -f) bütün ekranları birleşik alır, portalın akışı (koordinatlar) tek ekrandır:
            # oranlar uyuşmuyorsa birden çok ekran var, görüntüdeki konum akıştakine çevrilemez.
            o.ekran_birlesik = abs(w / h - aw / ay) > 0.02
            d = {"veri": veri, "tur": tur, "genislik": gw, "yukseklik": gy}
        if ogeler:
            try:
                d["agac"] = await self._ogeler_metni(o)
            except Exception:  # noqa: BLE001 — öğeler yoksa yalnız görüntü
                pass
        if o.ekran_birlesik:
            d["agac"] = _t("Bu görüntü birden çok ekranı birleşik gösteriyor: koordinatla tıklanamaz, "
                           "ekran_ogeleri listesindeki öğe numarasını (no) kullan.") + "\n" + (d.get("agac") or "")
        return d

    async def _ekran_eylemi(self, o: "Oturum", m: dict) -> dict:
        """Tek eylem: koordinatla ya da öğe numarasıyla (no)."""
        if ekran_destegi() == "android":
            if m.get("oge") is not None:
                eylem = str(m.get("eylem") or "")
                if eylem not in ("tikla", "yaz"):
                    raise ValueError(_t("Öğe numarası (no) yalnız tikla ve yaz ile kullanılır; ötekilerde x/y ver."))
                await self.cihaz_istegi("oge", {"no": int(m["oge"]), "eylem": eylem, "uzun": m.get("dugme") == "sag",
                                                "metin": str(m.get("metin") or "")[:5000]})
                return {}
            return await self.telefon_ekran(o, "ekran_eylem", m)
        eylem = str(m.get("eylem") or "")
        if m.get("oge") is not None and eylem in ("tikla", "yaz"):
            istek = {"op": "oge_tikla" if eylem == "tikla" else "yaz", "no": int(m["oge"])}
            if eylem == "tikla":
                istek.update(dugme=m.get("dugme") or "sol", cift=bool(m.get("cift")))
            else:
                istek.update(metin=str(m.get("metin") or "")[:5000], terminal=bool(m.get("terminal")))
            await EKRAN.iste(istek)
            return {}
        if eylem == "uygulama_ac":
            bulunan = (windows_uygulamasi if WINDOWS else masaustu_uygulamasi)(str(m.get("ad") or ""))
            if not bulunan:
                raise ValueError(_t("Bu adla bir uygulama bulunamadı: {ad}", ad=m.get("ad")))
            if WINDOWS:
                try:
                    os.startfile(bulunan[0])  # noqa: S606 — kullanıcının Başlat menüsündeki kısayol
                except OSError as e:
                    raise RuntimeError(_t("Uygulama açılamadı: {e}", e=kisa(str(e), 300)))
                return {"acilan": bulunan[1]}
            env = masaustu_ortami()
            # NO_AT_BRIDGE'siz: GTK uygulaması öğelerini yayınlasın (ekran_ogeleri onları görsün)
            kod, out, err = await calistir(masaustu_baslatma_komutu(bulunan[0]), sure=15,
                                           ortam={**{k: env[k] for k in env if os.environ.get(k) != env[k]},
                                                  "NO_AT_BRIDGE": None})
            if kod != 0:
                raise RuntimeError(_t("Uygulama açılamadı: {e}", e=kisa((err or out).strip(), 300)))
            return {"acilan": bulunan[1]}
        istek = {"op": eylem}
        noktalar = (("x", "y"), ("x2", "y2")) if eylem == "surukle" else (("x", "y"),) \
            if eylem in ("tikla", "tasi", "kaydir") else ()
        olcek = getattr(o, "ekran_olcek", None)
        if noktalar and not olcek:
            raise ValueError(_t("Önce ekran_goruntusu ya da ekran_ogeleri al; koordinatlar ona göre verilir."))
        if noktalar and getattr(o, "ekran_birlesik", False):
            raise ValueError(_t("Bu görüntü birden çok ekranı birleşik gösteriyor: koordinatla tıklanamaz, "
                                "ekran_ogeleri listesindeki öğe numarasını (no) kullan."))
        gw, gy, aw, ay = olcek or (1, 1, 1, 1)
        for kx, ky in noktalar:
            if m.get(kx) is None or m.get(ky) is None:
                raise ValueError(_t("x ve y (ya da no) gerekli"))
            x, y = float(m.get(kx)), float(m.get(ky))
            if not (0 <= x <= gw and 0 <= y <= gy):
                raise ValueError(_t("Koordinat görüntünün dışında ({g}x{y})", g=gw, y=gy))
            istek.update({kx: x * aw / gw, ky: y * ay / gy})
        if eylem == "tikla":
            istek.update(dugme=m.get("dugme") or "sol", cift=bool(m.get("cift")))
        elif eylem == "kaydir":
            istek["miktar"] = max(-10, min(10, int(m.get("miktar") or 3)))
        elif eylem == "yaz":
            istek["metin"] = str(m.get("metin") or "")[:5000]
            istek["terminal"] = bool(m.get("terminal"))
        elif eylem == "tus":
            tus_keysymleri(str(m.get("tuslar") or ""))  # geçersizse burada hata
            istek["tuslar"] = str(m.get("tuslar") or "")
        elif eylem not in ("tasi", "surukle"):
            raise ValueError(_t("bilinmeyen ekran eylemi"))
        await EKRAN.iste(istek)
        return {}

    async def telefon_ekran(self, o: "Oturum", op: str, m: dict) -> dict:
        """Telefonda ekran araçları: Atölye uygulamasının erişilebilirlik hizmeti yapar. Koordinatlar uygulamanın
        verdiği (küçültülmüş) görüntünün ölçeğinde gider; uygulama ekran pikseline kendisi çevirir."""
        if op == "ekran_goruntusu":
            d = await self.cihaz_istegi("goruntu", {}, sure=30)
            o.ekran_olcek = (d.get("genislik"), d.get("yukseklik"), d.get("genislik"), d.get("yukseklik"))
            return {k: d.get(k) for k in ("veri", "tur", "genislik", "yukseklik", "agac")}
        olcek = getattr(o, "ekran_olcek", None)
        if not olcek:
            raise ValueError(_t("Önce ekran_goruntusu al; koordinatlar ona göre verilir."))
        gw, gy = olcek[0], olcek[1]
        eylem = str(m.get("eylem") or "")
        if eylem == "uygulama_ac":
            return await self.cihaz_istegi("uygulama_ac", {"ad": str(m.get("ad") or "")})
        for kx, ky in ((("x", "y"), ("x2", "y2")) if eylem == "surukle" else (("x", "y"),)
                       if eylem in ("tikla", "kaydir") else ()):
            if not (0 <= float(m.get(kx)) <= gw and 0 <= float(m.get(ky)) <= gy):
                raise ValueError(_t("Koordinat görüntünün dışında ({g}x{y})", g=gw, y=gy))
        x, y = float(m.get("x") or 0), float(m.get("y") or 0)
        if eylem == "tikla":
            for _ in range(2 if m.get("cift") else 1):
                await self.cihaz_istegi("dokun", {"x": x, "y": y, "uzun": m.get("dugme") == "sag"})
        elif eylem == "kaydir":
            await self.cihaz_istegi("kaydir", {"x": x, "y": y,
                                               "miktar": max(-10, min(10, int(m.get("miktar") or 3)))})
        elif eylem == "surukle":
            await self.cihaz_istegi("surukle", {"x": x, "y": y, "x2": float(m.get("x2")), "y2": float(m.get("y2"))})
        elif eylem == "yaz":
            await self.cihaz_istegi("yaz", {"metin": str(m.get("metin") or "")[:5000]})
        elif eylem == "tus":
            await self.cihaz_istegi("tus", {"tus": str(m.get("tuslar") or "")})
        elif eylem == "tasi":
            raise ValueError(_t("Telefonda imleç yok: dokunmak için tikla kullan."))
        else:
            raise ValueError(_t("bilinmeyen ekran eylemi"))
        return {}

    async def _adb(self, *args, sure: float = 30) -> tuple[int, str, str]:
        return await calistir(["adb", *args], sure=sure)

    async def _adb_cihazlari(self) -> list[dict]:
        kod, out, _ = await self._adb("devices", "-l", sure=15)
        return adb_cihazlari(out) if kod == 0 else []

    async def _adb_temizle(self) -> list[dict]:
        """Telefonun adb'sindeki ölü ve çift kayıtları siler, kalanları döner. Kablosuz hata ayıklama kapanıp
        açılınca port değişir; eski porttaki kayıt "offline" kalır ve düz `adb` komutları "more than one
        device" der. adb'nin mDNS'le kendisinin eklediği kayıt da aynı telefonu ikinci kez gösterir."""
        cihazlar = await self._adb_cihazlari()
        yerel = [c for c in cihazlar if c["seri"].startswith("127.0.0.1:")]
        bagli = [c["seri"] for c in yerel if c["durum"] == "device"]
        sil = [c["seri"] for c in yerel if c["durum"] != "device" and (
            bagli or not await acik_yerel_portlar(range(int(c["seri"].rsplit(":", 1)[1]),
                                                        int(c["seri"].rsplit(":", 1)[1]) + 1)))]
        sil += bagli[1:]
        if bagli:
            sil += [c["seri"] for c in cihazlar if "_adb-tls-connect" in c["seri"]]
        for seri in sil:
            await self._adb("disconnect", seri, sure=10)
        return [c for c in cihazlar if c["seri"] not in sil]

    async def adb_durumu(self) -> dict:
        t = self.adb_kanali
        d = {"kurulu": bool(shutil.which("adb")), "cihazlar": [], "kendi_izni": self._adb_izin_verildi,
             "paylasim": ({"port": t.port, "hedef": t.host} if t and t.acik else None),
             "paylasim_hatasi": (t.hata or None) if t and not t.acik else None}
        if d["kurulu"]:
            d["cihazlar"] = await self._adb_temizle()
        return d

    async def _adb_uygulama_izni(self) -> None:
        """Bağlanınca bir kez: Atölye kablosuz hata ayıklamayı kendisi açabilsin (WRITE_SECURE_SETTINGS yalnız
        adb ile verilir). Olmazsa sorun değil: anahtarı kullanıcı açar."""
        if self._adb_izin_verildi:
            return
        seri = next((c["seri"] for c in await self._adb_cihazlari() if c["durum"] == "device"), None)
        if seri:
            kod, out, err = await self._adb("-s", seri, "shell", "pm", "grant", "tr.com.lifeos.atolye",
                                            "android.permission.WRITE_SECURE_SETTINGS", sure=20)
            self._adb_izin_verildi = kod == 0 and "exception" not in (out + err).lower()

    async def _adb_baglan_porta(self, port: int) -> tuple[bool, str]:
        seri = f"127.0.0.1:{port}"
        kod, out, err = await self._adb("connect", seri, sure=15)
        metin = (out + err).strip()
        ok = kod == 0 and "connected" in metin and "cannot" not in metin and "failed" not in metin
        if ok:  # "connected" dese de el sıkışma sonradan düşebilir: cihaz listede mi
            for _ in range(6):
                await asyncio.sleep(0.4)
                if any(c["seri"] == seri and c["durum"] == "device" for c in await self._adb_cihazlari()):
                    return True, metin
            ok = False
        await self._adb("disconnect", seri, sure=10)  # denenen yanlış port kayıt bırakmasın
        return ok, metin

    async def _adb_port_adaylari(self, eslesme: bool = False) -> list[int]:
        """Bağlantı (ya da açık eşleştirme penceresinin) portu, olasılık sırasıyla: mDNS, /proc/net'te sahibinin
        dinlediği portlar, son çare yerel port taraması."""
        _, out, _ = await self._adb("mdns", "services", sure=8)
        adaylar = adb_eslesme_portlari(out) if eslesme else adb_baglanti_portlari(out)
        metinler = []
        for f in ("/proc/net/tcp6", "/proc/net/tcp"):
            try:
                metinler.append(Path(f).read_text())
            except OSError:
                pass
        adaylar += [p for p in adbd_dinleme_portlari(metinler, {ADB_SUNUCU_PORTU},
                                                     SISTEM_UID if eslesme else ADBD_UID) if p not in adaylar]
        if not adaylar:
            # /proc/net okunamadı: Android'in geçici port aralığında açık olanlar
            adaylar = [p for p in await acik_yerel_portlar(range(30000, 61000)) if p != ADB_SUNUCU_PORTU]
        return adaylar[:12]

    async def _adb_kendine_baglan(self) -> None:
        """Kablosuz hata ayıklamanın bağlantı portunu bulup bağlanır; kullanıcıdan port istenmez. Bağlı bir
        cihaz varsa bir şey yapılmaz."""
        if any(c["durum"] == "device" for c in await self._adb_temizle()):
            return
        son = ""
        for p in await self._adb_port_adaylari():
            ok, son = await self._adb_baglan_porta(p)
            if ok:
                await self._adb_temizle()
                return
        if not son:
            raise AyrintiliHata(_t("Kablosuz hata ayıklama kapalı görünüyor."), {"tur": "adb_kapali"})
        raise AyrintiliHata(_t("Telefon bu Atölye'yi tanımadı: bir kez eşleştirmek gerekiyor. ({m})", m=kisa(son, 200)),
                            {"tur": "adb_eslesme_gerek"})

    async def _adb_esles(self, port: int | None, kod_: str) -> None:
        if not re.fullmatch(r"\d{6}", kod_):
            raise ValueError(_t("6 haneli eşleştirme kodu gerekli"))
        # Ekrandan okunan port önce; değilse (kod bildirimden yazıldıysa) açık pencerenin portu bulunur.
        adaylar = [port] if port else await self._adb_port_adaylari(eslesme=True)
        son = ""
        for p in adaylar:
            kod, out, err = await self._adb("pair", f"127.0.0.1:{p}", kod_, sure=12)
            son = (out + err).strip()
            if kod == 0 and "success" in son.lower():
                return
        if not adaylar:
            raise RuntimeError(_t("Eşleştirme penceresi açık değil: kod ekranı açıkken dene."))
        raise RuntimeError(_t("eşleşme olmadı: {m}", m=kisa(son, 300)))

    async def adb_islem(self, op: str, m: dict) -> dict:
        """Telefonda (Termux) adb: kur, kablosuz hata ayıklamayla eşleş ve bağlan, bir makineye aç. İşler sırayla:
        uygulamanın arka plandaki denetimiyle kullanıcının dokunuşu çakışmasın."""
        if not TERMUX:
            raise ValueError(_t("yalnız telefondaki köprüde"))
        async with self._adb_kilidi:
            return await self._adb_islem(op, m)

    async def _adb_islem(self, op: str, m: dict) -> dict:
        if op == "adb_durum":
            return await self.adb_durumu()
        if op == "adb_kur":
            kod, out, err = await calistir(["sh", "-c", "yes | pkg install -y android-tools"], sure=900,
                                           ortam={"DEBIAN_FRONTEND": "noninteractive"})
            if kod != 0 or not shutil.which("adb"):
                raise RuntimeError(_t("android-tools kurulamadı: {m}", m=kisa((err or out).strip(), 400)))
            return await self.adb_durumu()
        if op == "adb_paylas" and not m.get("acik"):  # kapatma adb kurulu olmasa da çalışır
            if self.adb_kanali:
                await self.adb_kanali.kapat()
                self.adb_kanali = None
            return await self.adb_durumu()
        if not shutil.which("adb"):
            raise RuntimeError(_t("adb kurulu değil"))
        if op == "adb_esle":
            v = str(m.get("port") or "").strip().rsplit(":", 1)[-1]  # "192.168.1.5:37145" de olur, IP kullanılmaz
            if v and not (v.isdigit() and 1 <= int(v) <= 65535):
                raise ValueError(_t("port bir sayı olmalı"))
            await self._adb_esles(int(v) if v else None, re.sub(r"\s", "", str(m.get("kod") or "")))
            await asyncio.sleep(1)  # eşleşen cihaza adb kendisi de bağlanabilir
        if op in ("adb_esle", "adb_baglan"):
            for deneme in range(3 if op == "adb_esle" else 1):
                try:
                    await self._adb_kendine_baglan()
                    break
                except AyrintiliHata:  # yeni eşleşti: adbd anahtarı bir iki saniye sonra tanıyabilir
                    if op == "adb_baglan" or deneme == 2:
                        raise
                    await asyncio.sleep(1.5)
            await self._adb_uygulama_izni()
            return await self.adb_durumu()
        # adb_paylas: adb sunucusunu seçilen makineye aç
        h = m.get("hedef") or {}
        if not h.get("host") or not h.get("port") or not h.get("token"):
            raise ValueError(_t("hedef köprü eksik: uygulamayı güncelle"))
        yeni = (str(h["host"]), int(h["port"]), str(h["token"]))
        if (k := self.adb_kanali) and k.acik and (k.host, k.hport, k.token) == yeni:
            return await self.adb_durumu()  # zaten açık: çalışan kurulum ya da flutter run kopmasın
        if self.adb_kanali:
            await self.adb_kanali.kapat()
            self.adb_kanali = None
        await self._adb("start-server", sure=20)
        k = AdbKanali(*yeni, str(m.get("cihaz") or "")[:60])
        await k.ac()
        self.adb_kanali = k
        return await self.adb_durumu()

    async def adb_kanali_sun(self, ws, ilk: dict):
        """Makinede: telefondan gelen adb kanalı. 127.0.0.1'de boş bir ADB_UZAK_PORTLAR portunda dinlenir; her
        TCP bağlantısı kanaldan telefonun adb sunucusuna taşınır. Adres EV/telefon_adb'ye yazılır (ajanlar oradan
        okur); kanal kapanınca dinleyici kapanır, dosya silinir. Aynı anda tek telefon: yenisi eskisini kapatır."""
        eski = self._adb_sunulan
        if eski:
            with contextlib.suppress(Exception):
                await eski["ws"].close()
        akislar: dict[int, asyncio.StreamWriter] = {}
        sayac = itertools.count(1)

        async def gelen(okuyucu: asyncio.StreamReader, yazici: asyncio.StreamWriter):
            no = next(sayac)
            akislar[no] = yazici
            try:
                await ws.send(json.dumps({"ac": no}))
                while veri := await okuyucu.read(ADB_PARCA):
                    await ws.send(struct.pack(">I", no) + veri)
            except (ConnectionClosed, OSError):
                pass
            finally:
                if akislar.pop(no, None) is not None:
                    with contextlib.suppress(ConnectionClosed):
                        await ws.send(json.dumps({"kapat": no}))
                yazici.close()

        sunucu, port = None, None
        for p in ADB_UZAK_PORTLAR:
            try:
                sunucu = await asyncio.start_server(gelen, "127.0.0.1", p)
                port = p
                break
            except OSError:
                continue
        if sunucu is None:
            await ws.send(json.dumps({"no": ilk.get("no"), "hata": _t("makinede adb için boş port yok")}))
            return
        f = EV / "telefon_adb"
        adres = f"tcp:127.0.0.1:{port}"
        cihaz = re.sub(r"[^\w .-]", "", str(ilk["adb_kanal"].get("cihaz") or ""))[:60]
        f.write_text(adres + ("\n" + cihaz if cihaz else "") + "\n")
        self._adb_sunulan = kendi = {"port": port, "ws": ws}
        try:
            await ws.send(json.dumps({"no": ilk.get("no"), "sonuc": {"surum": SURUM, "port": port}}))
            async for m in ws:
                if isinstance(m, bytes):
                    if len(m) >= 4 and (w := akislar.get(struct.unpack(">I", m[:4])[0])):
                        w.write(m[4:])
                        await w.drain()
                    continue
                j = json.loads(m)
                if "kapat" in j and (w := akislar.pop(int(j["kapat"]), None)):
                    w.close()
        except (ConnectionClosed, ValueError):
            pass
        finally:
            sunucu.close()
            for w in akislar.values():
                w.close()
            if self._adb_sunulan is kendi:
                self._adb_sunulan = None
                with contextlib.suppress(OSError):
                    if f.read_text().split("\n", 1)[0].strip() == adres:
                        f.unlink()

    def telefon_adb_ayarla(self, m: dict) -> dict:
        """Ofis makinesinde: telefonun adb'si bu makinede 127.0.0.1:PORT'ta (uygulama telefondan bildirir).
        Ajanlar adresi EV/telefon_adb dosyasından okur (atolye_notu söyler); port yoksa dosya silinir."""
        f = EV / "telefon_adb"
        port = m.get("port")
        if not port:
            f.unlink(missing_ok=True)
            return {"adres": None}
        port = int(port)
        if port not in ADB_UZAK_PORTLAR:
            raise ValueError(_t("geçersiz adb portu"))
        adres = f"tcp:127.0.0.1:{port}"
        cihaz = re.sub(r"[^\w .-]", "", str(m.get("cihaz") or ""))[:60]
        f.write_text(adres + ("\n" + cihaz if cihaz else "") + "\n")
        return {"adres": adres}

    # --- canlı uzak masaüstü: telefon kareyi kendi hızında ister (elindeki karenin işaretiyle: ekran değişmediyse veri
    # gitmez), dokunuşlar LifeOS'un sanal fare ve klavyesine gider. Kullanıcının kendisi kullanır: ajan onayı
    # sorulmaz; LifeOS'ta bilgisayar kontrolü açık olmalı.
    async def canli_masaustu(self, op: str, m: dict) -> dict:
        exe = await asyncio.to_thread(lifeos_ekrani) if LIFEOS_CANLI.p is None else shutil.which(
            os.environ.get("ATOLYE_LIFEOS") or "lifeos")
        if exe is None:
            raise RuntimeError(_t("Canlı masaüstü şimdilik yalnız LifeOS'ta (güncel lifeos paketiyle) çalışıyor."))
        if op == "canli_masaustu_ac":
            kod, out, err = await calistir([exe, "ekran", "denetim", "aç"], sure=15, ortam=masaustu_ortami())
            if kod != 0:
                raise RuntimeError(kisa((err or out).strip(), 300) or _t("Bilgisayar kontrolü açılamadı"))
            return {"acik": True}
        if op == "canli_masaustu_kapat":
            await LIFEOS_CANLI.kapat()
            return {}
        if op == "canli_masaustu_girdi":
            await LIFEOS_CANLI.iste(exe, {"op": "girdi", "olaylar": m.get("olaylar")}, sure=40)
            return {}
        return await LIFEOS_CANLI.iste(exe, {"op": "kare", "en": int(m.get("en") or 1280), "kalite": int(m.get("kalite") or 60),
                                             "son": m.get("son"), "bekle": int(m.get("bekle") or 0)})

    async def masaustu_ajani_ac(self, kimlik: str, yeniden: bool) -> dict:
        """Masaüstündeki yapay zekâ uygulamasını açar; yeniden=True ise çalışanı kapatıp yeniden açar. Ekran
        kontrolü gerekmez: uygulama masaüstü oturumunda başlatılır (systemd-run ile ayrı bir birim; köprü yeniden
        başlasa da uygulama kapanmaz)."""
        if kimlik not in dict(MASAUSTU_AJANLARI):
            raise ValueError(_t("bilinmeyen uygulama"))
        dosya = _desktop_dosyasi(kimlik)
        program = _desktop_programi(dosya) if dosya else None
        if not program:
            raise ValueError(_t("{ad} bu makinede kurulu değil", ad=dict(MASAUSTU_AJANLARI)[kimlik]))
        surecler = masaustu_ajan_surecleri(program)
        if surecler and yeniden:
            for pid in surecler:
                with contextlib.suppress(OSError):
                    os.kill(pid, signal.SIGTERM)
            for _ in range(40):  # 10 sn: kapansın
                await asyncio.sleep(0.25)
                if not masaustu_ajan_surecleri(program):
                    break
            else:
                for pid in masaustu_ajan_surecleri(program):
                    with contextlib.suppress(OSError):
                        os.kill(pid, signal.SIGKILL)
                await asyncio.sleep(1)
        elif surecler:
            return {"calisiyor": True, "acildi": False}
        env = masaustu_ortami()
        komut = masaustu_baslatma_komutu(str(dosya))
        if komut[:2] == ["systemd-run", "--user"]:  # --scope ön planda kalır: beklenmez
            subprocess.Popen(komut, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=True, env={**os.environ, **env})
            komut = ["true"]
        kod, out, err = await calistir(komut, sure=20, ortam={k: env[k] for k in env if os.environ.get(k) != env[k]})
        if kod != 0:
            raise RuntimeError(_t("Uygulama açılamadı: {e}", e=kisa((err or out).strip(), 300)))
        for _ in range(60):  # 15 sn: süreç görünsün
            await asyncio.sleep(0.25)
            if masaustu_ajan_surecleri(program):
                return {"calisiyor": True, "acildi": True}
        raise RuntimeError(_t("{ad} başlatıldı ama açılmadı (bellek dolu olabilir).", ad=dict(MASAUSTU_AJANLARI)[kimlik]))

    def hafiza_yolu(self, o: "Oturum") -> Path | None:
        """Oturumun projesinin ortak hafıza dosyası; hafızası olmayan oturumda (uzak, Yankı, Asistan, inceleme,
        yan uygulama) None."""
        if (o.sunucu or o.istemci or o.incelenen or isinstance(o, Yardimci) or getattr(o, "yanki", False)
                or getattr(o, "asistan", False) or o.mod == "inceleme"):
            return None
        kok = getattr(o, "_hafiza_kok", None)
        if kok is None:
            kok = o._hafiza_kok = Path(git_kok(o.cwd) or o.cwd)
        return kok / HAFIZA_DOSYASI

    @staticmethod
    def _hafiza_oku(yol: Path) -> str:
        try:
            return yol.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            return ""

    def hafiza_notu(self, o: "Oturum") -> str:
        """Ajana gidecek mesajın başına eklenecek hafıza notu. Yeni ajan bağlamında (henüz oturum kimliği yok)
        hafızanın tamamı ve kayıtlı plan; sürerken yalnız başka ajanların yeni eklediği karar ve bilgiler."""
        yol = self.hafiza_yolu(o)
        if yol is None:
            return ""
        metin = self._hafiza_oku(yol)
        maddeler = set(hafiza_bolum_maddeleri(metin))
        gorulen = getattr(o, "_hafiza_gorulen", None)
        o._hafiza_gorulen = (gorulen or set()) | maddeler
        if gorulen is None:
            if o.sid:  # köprü yeniden başladı, sohbet sürüyor: ajan hafızayı zaten aldı
                return ""
            parca = []
            if (ajana := hafiza_ajana(metin)):
                parca.append(_t("Bu projenin ortak hafızası ({yol}; Claude, Codex ve Antigravity paylaşır, "
                                "önceki sohbetlerden kalan kararlar ve bilgiler):", yol=str(HAFIZA_DOSYASI))
                             + "\n" + ajana)
            plan = yol.parent.parent / PLAN_DOSYASI
            if plan.is_file():
                parca.append(_t("Kayıtlı bir plan var: {yol} (iş onunla ilgiliyse oku).", yol=str(PLAN_DOSYASI)))
            if not parca:
                return ""
            return _t("[Atölye'nin notu, kullanıcı görmez]\n{not_}\n[Not sonu]\n\n", not_="\n\n".join(parca))
        yeni = [x for x in hafiza_bolum_maddeleri(metin) if x not in gorulen]
        if not yeni:
            return ""
        temiz = "\n".join(re.sub(r"\s*<!--.*?-->", "", x) for x in yeni[-10:])
        return _t("[Atölye'nin notu, kullanıcı görmez: bu sohbet sürerken başka bir ajan proje hafızasına "
                  "ekledi]\n{satirlar}\n[Not sonu]\n\n", satirlar=temiz)

    def hafizaya_yaz(self, o: "Oturum", tur: str, metin: str) -> str:
        """Ajanın hafizaya_yaz aracı: karar ya da bilgi maddesi ekler."""
        yol = self.hafiza_yolu(o)
        if yol is None:
            raise ValueError(_t("bu sohbetin proje hafızası yok"))
        if tur not in ("karar", "bilgi"):
            raise ValueError(_t("tur karar ya da bilgi olmalı"))
        metin = " ".join(str(metin or "").split())
        if not metin:
            raise ValueError(_t("boş madde"))
        satir = f"{time.strftime('%Y-%m-%d')} · {ajanin_adi(o.ajan)}: {metin}"
        yol.parent.mkdir(parents=True, exist_ok=True)
        yeni = hafiza_ekle(self._hafiza_oku(yol), tur, satir)
        yol.write_text(yeni, encoding="utf-8")
        o._hafiza_gorulen = (getattr(o, "_hafiza_gorulen", None) or set()) | set(hafiza_bolum_maddeleri(yeni))
        return _t("Proje hafızasına yazıldı ({yol}).", yol=str(HAFIZA_DOSYASI))

    def hafiza_calisma(self, o: "Oturum"):
        """Tur sonu: dosya değiştiren sohbetin "Son çalışmalar" satırını yazar (yapay zekâsız)."""
        yol = self.hafiza_yolu(o)
        if yol is None or not o.bildirilen:
            return
        kok = yol.parent.parent
        dosyalar = sorted({goreli(y, kok) for y in o.bildirilen} - {str(HAFIZA_DOSYASI), str(PLAN_DOSYASI)})
        dosyalar = [d for d in dosyalar if not d.startswith(".atolye/") and not d.startswith("..")]
        if not dosyalar:
            return
        onceki = getattr(o, "_hafiza_dosyalar", set())
        o._hafiza_dosyalar = tum = onceki | set(dosyalar)
        liste = sorted(tum)
        ozet = ", ".join(liste[:4]) + (f" (+{len(liste) - 4})" if len(liste) > 4 else "")
        satir = f"{time.strftime('%Y-%m-%d %H:%M')} · {ajanin_adi(o.ajan)} · «{kisa(o.baslik, 60)}» · {ozet}"
        yol.parent.mkdir(parents=True, exist_ok=True)
        yol.write_text(hafiza_ekle(self._hafiza_oku(yol), "calisma", satir, anahtar=o.id), encoding="utf-8")

    def telefon_adb_notu(self, o: "Oturum") -> str:
        """Telefonun adb bağlantısı açıldı ya da kapandıysa sohbetin bir sonraki mesajına eklenecek not. Sohbet
        önce başlamış olsa da (Codex ve Antigravity yeniden başlarken talimatları yeniden almaz) ajan bilsin.
        Her sohbete her değişiklikte bir kez; köprü yeniden başlarsa bağlıysa bir kez daha söylenir."""
        if TERMUX or o.sunucu or o.istemci or isinstance(o, Yardimci):
            return ""
        try:
            adres = (EV / "telefon_adb").read_text().split("\n", 1)[0].strip() or None
        except OSError:
            adres = None
        once = getattr(o, "_adb_bildirilen", "_ilk")
        if adres == once:
            return ""
        o._adb_bildirilen = adres
        if adres is None and once == "_ilk":
            # Köprü açıldıktan sonra sohbetin ilk mesajı, telefon bağlı değil: ajan bu yolu bilsin (sürdürülen
            # Codex/Antigravity sohbetleri başlangıç talimatlarını yeniden almaz).
            return _t("[Atölye'nin notu, kullanıcı görmez: kullanıcının Android telefonu Atölye üzerinden adb ile bu "
                      "makineye bağlanabilir; şu an bağlı değil. Telefonda bir şey gerekirse kullanıcıdan IP, port ya "
                      "da eşleştirme kodu isteme; Atölye'de Ayarlar › Ajanlar ve izinler › \"Telefonu makineye bağla (adb)\" bölümünü açmasını "
                      "söyle. Bağlanınca sana adresiyle not gelir.]\n\n")
        if adres:
            return _t("[Atölye'nin notu, kullanıcı görmez: kullanıcının Android telefonu adb ile bu makineye bağlandı. "
                      "Telefon gereken her işte (flutter run, adb install, logcat, ekran görüntüsü, uygulamayı açma) "
                      "komutu ADB_SERVER_SOCKET={adres} ile çalıştır; bu makinenin kendi adb'si ve mobile MCP telefonu "
                      "bu değişken olmadan görmez. Adres değişirse {dosya} dosyasının ilk satırında. adb kill-server ya "
                      "da adb disconnect çalıştırma. Kullanıcı istemedikçe bundan söz etme.]\n\n",
                      adres=adres, dosya=str(EV / "telefon_adb"))
        return _t("[Atölye'nin notu, kullanıcı görmez: kullanıcının telefonunun adb bağlantısı kapandı; telefonu adb ile "
                  "kullanma.]\n\n")

    async def tasarim_goster(self, o: "Oturum", yollar, baslik: str, cihaz: str) -> dict:
        """Ajanın "tasarim_goster" aracı: HTML mockup'ları (ya da görselleri) kullanıcının sohbetine önizleme
        kartı olarak koyar; kullanıcı Atölye'de cihaz çerçevesinde gezer, sayfaya not bırakıp ajana gönderir."""
        if isinstance(yollar, str):
            yollar = [yollar]
        if not isinstance(yollar, list) or not yollar:
            raise ValueError(_t("gösterilecek dosyaların yollarını ver"))
        out = []
        for y in yollar[:40]:
            k = Path(os.path.expanduser(str(y or "").strip()))
            if not k.is_absolute():
                k = Path(o.cwd) / k
            k = k.resolve()
            if k.is_dir():
                adaylar = sorted((x for x in k.iterdir() if x.suffix.lower() in (".html", ".htm")), key=dogal_sira)
            else:
                adaylar = [k]
            for a in adaylar:
                if not a.is_file():
                    raise ValueError(_t("dosya yok: {yol}", yol=y))
                if a.suffix.lower() not in TASARIM_UZANTI:
                    raise ValueError(_t("önizlenmez: {ad} (HTML ya da görsel olmalı)", ad=a.name))
                try:
                    _sunulur(a)
                except (PermissionError, OSError):
                    raise PermissionError(_t("bu dosya sunulmaz: {yol}", yol=y))
                if str(a) not in out:
                    out.append(str(a))
        if not out:
            raise ValueError(_t("klasörde HTML yok"))
        cihaz = cihaz if cihaz in ("telefon", "katlanir_ic", "katlanir_dis", "tablet", "masaustu") else ""
        o.yay({"ev": "onizleme", "id": uuid.uuid4().hex[:10], "baslik": kisa(baslik or "", 80),
               "yollar": out[:40], "cihaz": cihaz})
        return {"metin": _t("{n} tasarım kullanıcının sohbetinde önizleme kartı olarak duruyor; Atölye'de cihaz "
                            "çerçevesinde açar, dosyayı değiştirdikçe önizleme kendiliğinden yenilenir. PNG'ye "
                            "çevirmene gerek yok. Kullanıcı sayfaya not bırakırsa \"[Önizleme notları]\" mesajı "
                            "olarak gelir.", n=len(out))}

    async def diyagram_goster(self, o: "Oturum", veri, baslik: str, ad: str) -> dict:
        """Ajanın "diyagram_goster" aracı: JSON'dan animasyonlu, dokunulabilir bir HTML diyagram üretir ve
        tasarım önizlemesinde gösterir. Aynı adla yeniden çağrılırsa dosya değişir, açık önizleme yenilenir."""
        v = diyagram_verisi(veri)
        if baslik and not v.get("baslik"):
            v["baslik"] = baslik
        ad = (ad or v.get("baslik") or "diyagram").strip().lower().translate(str.maketrans("çğıöşüâîû", "cgiosuaiu"))
        ad = re.sub(r"[^a-z0-9_]+", "-", ad).strip("-")[:48] or "diyagram"
        kok = EV / "teslim" / "diyagram"
        klasor = kok / re.sub(r"[^A-Za-z0-9_-]", "_", str(getattr(o, "id", "") or "oturum"))[:40]
        klasor.mkdir(parents=True, exist_ok=True)
        sinir = time.time() - 7 * 86400  # bir haftadan eski diyagramlar silinir
        for f in kok.rglob("*"):
            try:
                if f.is_file() and f.stat().st_mtime < sinir:
                    f.unlink()
            except OSError:
                pass
        yol, vy = klasor / f"{ad}.html", klasor / "veri" / f"{ad}.json"
        vy.parent.mkdir(exist_ok=True)
        yeni = not yol.exists() or ad not in getattr(o, "diyagramlar", set())
        # Veri alt klasörde: önizleme yalnız aynı klasördeki dosyaların değişimine bakar, sayfa yeniden yüklenmez;
        # açık sayfa veri dosyasını okuyup yeni hâline dönüşerek geçer. Şablon eskiyse (köprü güncellendi) HTML de yazılır.
        for hedef, icerik in ((vy, json.dumps(v, ensure_ascii=False)), (yol, diyagram_html(v, f"veri/{ad}.json"))):
            if hedef == yol and not yeni and yol.exists() and f"<!--atolye-diyagram {SURUM}-->" in yol.read_text(encoding="utf-8", errors="replace")[:80]:
                continue
            tmp = hedef.with_suffix(".tmp")
            tmp.write_text(icerik, encoding="utf-8")
            os.replace(tmp, hedef)
        if not hasattr(o, "diyagramlar"):
            o.diyagramlar = set()
        o.diyagramlar.add(ad)
        n = len(v["kutular"])
        if yeni:
            await self.tasarim_goster(o, [str(yol)], v.get("baslik") or baslik or ad, "")
            return {"metin": _t("Diyagram ({n} kutu) kullanıcının sohbetinde önizleme kartı olarak duruyor: "
                                "animasyonlu, kutulara dokunulabilir. Değiştirmek için aynı ad ile yeniden çağır, "
                                "açık önizleme kendiliğinden yenilenir. Kullanıcı bir kutuya not bırakırsa "
                                "\"[Önizleme notları]\" mesajı olarak gelir; notta kutunun id'si kutu-<id> diye geçer.",
                                n=n)}
        return {"metin": _t("Diyagram güncellendi ({n} kutu); kullanıcının açık önizlemesinde yeni hâline dönüşerek geçer (yeni kutular doğar, silinenler dağılır).",
                            n=n)}

    async def kullaniciya_gonder(self, o: "Oturum", yol: str, aciklama: str, makine: str) -> dict:
        """Ajanın "kullaniciya_gonder" aracı: oturumun ürettiği bir dosyayı (APK, rapor, arşiv) kullanıcıya verir.
        Makine yoksa dosya köprünün teslim klasörüne kopyalanır, sohbete kart düşer: Android'de APK kurulur,
        başka dosya açılır ya da paylaşılır. Makine verilirse dosya o makinenin ~/Atolye-gelen klasörüne gider."""
        kaynak = Path(os.path.expanduser(str(yol or "").strip()))
        if not str(kaynak) or str(kaynak) == ".":
            raise ValueError(_t("gönderilecek dosyanın yolunu ver"))
        if not kaynak.is_absolute():
            kaynak = Path(o.cwd) / kaynak
        kaynak = kaynak.resolve()
        if not kaynak.is_file():
            raise ValueError(_t("dosya yok: {yol}", yol=yol))
        if gizli_yol(kaynak):
            raise PermissionError(_t("bu dosya gönderilmez (köprünün klasörü ya da SSH anahtarı)"))
        boyut = kaynak.stat().st_size
        makine = (makine or "").strip()
        if makine:
            s = self._sunucu(makine)
            karar = await o.kopru_onayi("Dosya gönder", f"{kaynak.name} → {makine}:~/Atolye-gelen/",
                                        {"dosya": str(kaynak), "makine": makine, "boyut": boyut})
            if karar not in ("izin", "hep"):
                return {"metin": _t("Kullanıcı göndermeyi reddetti.")}
            ad = shlex.quote(kaynak.name)
            betik = (f"mkdir -p ~/Atolye-gelen && cat > ~/Atolye-gelen/{ad}.part && "
                     f"mv -f ~/Atolye-gelen/{ad}.part ~/Atolye-gelen/{ad} && echo ~/Atolye-gelen/{ad}")
            with open(kaynak, "rb") as f:
                c = await asyncio.create_subprocess_exec(*uzak_komut(s, "~", ["sh", "-c", betik]), stdin=f,
                                                         stdout=asyncio.subprocess.PIPE,
                                                         stderr=asyncio.subprocess.PIPE)
                out, err = await asyncio.wait_for(c.communicate(), 1800)
            if c.returncode != 0:
                raise RuntimeError(_t("{makine} makinesine gönderilemedi: {strip}", makine=makine, strip=kisa(err.decode(errors='replace').strip(), 400)))
            hedef = out.decode(errors="replace").strip().splitlines()[-1] if out.strip() else "~/Atolye-gelen"
            o.yay({"ev": "teslim", "id": uuid.uuid4().hex[:10], "ad": kaynak.name, "boyut": boyut,
                   "aciklama": aciklama, "makine": makine, "hedef": hedef})
            return {"metin": _t("{name} ({boyut} bayt) {makine} makinesine gönderildi: {hedef}", name=kaynak.name, boyut=boyut, makine=makine, hedef=hedef)}
        klasor = EV / "teslim"
        klasor.mkdir(parents=True, exist_ok=True)
        for eski in klasor.iterdir():  # bir haftadan eskiler silinir
            try:
                if eski.is_file() and time.time() - eski.stat().st_mtime > 7 * 86400:
                    eski.unlink()
            except OSError:
                pass
        tid = uuid.uuid4().hex[:10]
        hedef = klasor / f"{tid}-{re.sub(r'[^A-Za-z0-9_.-]', '_', kaynak.name)}"
        await asyncio.to_thread(shutil.copyfile, kaynak, hedef)
        if not hasattr(o, "gonderilen"):
            o.gonderilen = set()
        o.gonderilen.add(str(kaynak))
        apk = kaynak.suffix.lower() == ".apk"
        o.yay({"ev": "teslim", "id": tid, "ad": kaynak.name, "boyut": boyut, "aciklama": aciklama,
               "yol": str(hedef), "apk": apk})
        return {"metin": (_t("{name} ({boyut} bayt) kullanıcının Atölye'sine gönderildi; sohbette ", name=kaynak.name, boyut=boyut)
                          + (_t("\"Kur\" düğmesiyle telefona kurulur.") if apk else _t("açma ve paylaşma düğmeleriyle durur."))
                          + _t(" Kullanıcıya ayrıca derle ya da indir demene gerek yok."))}

    async def terminal_islem(self, op: str, m: dict) -> dict:
        if op == "terminal_ac":
            t = self.terminal_ac(m.get("cwd"), int(m.get("sutun") or 80), int(m.get("satir") or 24),
                                 sunucu=m.get("sunucu") or None, klasor=m.get("klasor") or None)
            if m.get("on_yazi"):
                asyncio.get_running_loop().call_later(1.2, t.yaz, str(m["on_yazi"]))
            return t.ozet()
        if op == "terminal_liste":
            return {"terminaller": [t.ozet() for t in self.terminaller.values()]}
        t = self.terminaller.get(m.get("tid") or "")
        if not t:
            raise ValueError(_t("terminal yok"))
        if op == "terminal_yaz":
            t.yaz(m.get("veri") or "")
        elif op == "terminal_boyut":
            t.boyut(int(m.get("sutun") or 80), int(m.get("satir") or 24))
        elif op == "terminal_gecmis":
            return {"tid": t.id, "veri": "".join(t.gecmis), "canli": t.canli}
        elif op == "terminal_kapat":
            t.kapat()
            self.terminaller.pop(t.id, None)
        else:
            raise ValueError(_t("bilinmeyen işlem: {op}", op=op))
        return {}

    def mesgul(self) -> int:
        """Çalışan ajan sayısı (yan oturumlar, kuyruk ve Yankı'nın işçileri dahil)."""
        return sum(1 for o in self.oturumlar.values() if o.durum == "calisiyor")

    async def claude_desktop_bekcisi(self):
        """Claude Desktop çökerse (kullanıcı kapatmadıysa) yeniden açar ve haber verir; saatte en çok 3 kez."""
        if TERMUX or WINDOWS or not sys.platform.startswith("linux"):
            return
        dosya = _desktop_dosyasi("com.anthropic.Claude")
        program = _desktop_programi(dosya) if dosya else None
        if not program:
            return
        onceki, acilislar = None, []
        while True:
            await asyncio.sleep(30)
            try:
                calisiyor = bool(await asyncio.to_thread(masaustu_ajan_surecleri, program))
                if onceki and not calisiyor and await asyncio.to_thread(claude_desktop_coktu_mu):
                    acilislar = [t for t in acilislar if time.time() - t < 3600]
                    if len(acilislar) < 3:
                        acilislar.append(time.time())
                        await asyncio.sleep(3)
                        await self.masaustu_ajani_ac("com.anthropic.Claude", False)
                        metin = _t("Claude Desktop çöktü; Atölye yeniden açtı. Açık sohbetler kaldığı yerden sürer.")
                        calisiyor = True
                    else:
                        metin = _t("Claude Desktop bir saatte üç kez çöktü; artık kendiliğinden açılmıyor. "
                                   "Atölye'de başlangıç ekranından açabilirsin.")
                    print(f"bekçi: {metin}", file=sys.stderr, flush=True)
                    self.yayinla({"ev": "masaustu_ajani", "kimlik": "com.anthropic.Claude", "metin": metin})
                    asyncio.create_task(self.bildir(_t("Atölye · Claude Desktop"), metin, "hata", zorla=False))
                onceki = calisiyor
            except Exception as e:  # noqa: BLE001
                print(f"bekçi: {e}", file=sys.stderr, flush=True)

    async def cgroup_bekcisi(self):
        """Köprünün cgroup'una düşen masaüstü uygulamalarını (ajan setsid/nohup/gio ile açtıysa) yerlerine taşır."""
        if TERMUX or WINDOWS or not sys.platform.startswith("linux") or not os.environ.get("INVOCATION_ID"):
            return
        while True:
            try:
                for pid, hedef in await asyncio.to_thread(kopru_cgroup_kurtar):
                    print(f"cgroup: {pid} köprüden {hedef} yerine taşındı", file=sys.stderr, flush=True)
            except Exception as e:  # noqa: BLE001
                print(f"cgroup: {e}", file=sys.stderr, flush=True)
            await asyncio.sleep(20)

    async def ertelenen_yeniden_baslama(self):
        """Güncelleme bir ajan çalışırken geldiyse yeni dosya yerindedir: işler bitince köprü kendisi yeniden başlar."""
        bekleyen = Path(__file__).resolve().with_name(".yeniden_bekliyor")
        while True:
            await asyncio.sleep(15)
            if bekleyen.exists() and not self.mesgul() and not getattr(self, "_guncelleniyor", False):
                with contextlib.suppress(OSError):
                    bekleyen.unlink()
                print("güncelleme: işler bitti, köprü yeniden başlıyor", file=sys.stderr, flush=True)
                self._guncelleniyor = True
                kendini_yeniden_baslat()

    def kopru_yaz(self, kopru: str, rehber: str | None):
        if any(o.durum == "calisiyor" for o in self.oturumlar.values()):
            raise ValueError(_t("Bir ajan çalışıyor; bitince güncelle."))
        if "SURUM" not in kopru or "def main" not in kopru:
            raise ValueError(_t("geçersiz köprü dosyası"))
        compile(kopru, "atolye_kopru.py", "exec")     # sözdizimi hatası varsa dosyaya dokunma
        if getattr(self, "_guncelleniyor", False):
            raise ValueError(_t("Köprü zaten güncelleniyor; birkaç saniye içinde yeniden bağlanır."))
        yol = Path(__file__).resolve()
        # Her yazıma ayrı ara dosya: aynı anda gelen iki güncelleme (ya da SSH'li kurulum) yarım dosya bırakmasın.
        fd, ad = tempfile.mkstemp(dir=yol.parent, prefix=".atolye_kopru.", suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(kopru)
                f.flush()
                os.fsync(f.fileno())
            os.chmod(ad, 0o644)
            os.replace(ad, yol)
        except BaseException:
            try:
                os.unlink(ad)
            except OSError:
                pass
            raise
        self._guncelleniyor = True
        if rehber:
            r = yol.with_name("termux_rehberi.md")
            r.write_text(rehber, encoding="utf-8")
        # yanıt gittikten sonra aynı komut satırıyla yeniden başla
        asyncio.get_running_loop().call_later(0.6, kendini_yeniden_baslat)

    def dis_model(self, paket: str, istenen: dict | None = None) -> dict:
        """Kullanıcının bağlı uygulamaya verdiği Claude modeli: {model, effort}; boş model: uygulama kendisi seçer."""
        x = self.dis_istemci_listesi().get(paket) or {}
        if "model" in x:
            return {"model": x["model"] or None, "effort": x.get("effort") or None}
        if paket in DIS_MODELLER:
            return dict(DIS_MODELLER[paket])
        # Kullanıcı seçmediyse uygulamanın bu istekte verdiği, o da yoksa bağlanırken önerdiği model.
        for d in (istenen or {}, x.get("oneri") or {}):
            if d.get("model"):
                return {"model": d["model"], "effort": d.get("effort") or None}
        return {"model": None, "effort": None}

    async def modeller(self, ajan: str) -> list[dict]:
        """Seçilebilecek modeller; ajanın kendi ayarındaki varsayılan model işaretli (uygulama "Varsayılan
        model" yerine onun adını gösterir)."""
        liste = [dict(m) for m in await self._modeller(ajan)]
        model, effort = cli_varsayilani(ajan)
        if not model and ajan == "claude":
            model = claude_varsayilani()
        if not model and ajan == "opencode" and liste:
            model = await opencode_varsayilani()
        if not model:
            return liste
        anahtar = model.lower()

        def uyar(m):
            i, ad = str(m.get("id", "")).lower(), str(m.get("ad", "")).lower()
            return anahtar in (i, ad) or anahtar.startswith(i + "-") or anahtar.startswith(ad + " (") or (
                len(i) > 2 and i in anahtar)

        secili = next((m for m in liste if uyar(m)), None)
        if secili:
            for m in liste:
                m["varsayilan"] = m is secili
            if effort and effort in (secili.get("effortlar") or []):
                secili["varsayilan_effort"] = effort
        return liste

    async def _modeller(self, ajan: str) -> list[dict]:
        """Seçilebilecek modeller ve her birinin effort düzeyleri."""
        if ajan == "claude":
            surumler = claude_model_surumleri()
            return [dict(m, ad=" ".join(x for x in (m["ad"], surumler.get(m["id"])) if x), aciklama=_t(m["aciklama"]), effortlar=CLAUDE_EFFORTLARI, varsayilan_effort=None)
                    for m in CLAUDE_MODELLERI]
        if ajan == "agy":
            return await agy_modelleri()
        if ajan == "opencode":
            return await opencode_modelleri()
        if ajan != "codex":
            return []
        if self._codex_modelleri and simdi() - self._codex_modelleri[0] < 600:
            return self._codex_modelleri[1]
        yol = shutil.which("codex")
        if not yol:
            return []
        p = await asyncio.create_subprocess_exec(yol, "app-server", stdin=asyncio.subprocess.PIPE,
                                                 stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
                                                 start_new_session=True)

        async def yaz(o):
            p.stdin.write((json.dumps(o) + "\n").encode())
            await p.stdin.drain()

        async def bekle(no):
            while True:
                satir = await p.stdout.readline()
                if not satir:
                    raise RuntimeError(_t("codex yanıt vermedi"))
                try:
                    j = json.loads(satir)
                except ValueError:
                    continue
                if j.get("id") == no:
                    return j

        try:
            await yaz({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                       "params": {"clientInfo": {"name": "atolye", "version": SURUM}}})
            await asyncio.wait_for(bekle(1), 20)
            await yaz({"jsonrpc": "2.0", "method": "initialized"})
            await yaz({"jsonrpc": "2.0", "id": 2, "method": "model/list", "params": {}})
            yanit = await asyncio.wait_for(bekle(2), 30)
        finally:
            await grubu_kapat(p)
        out = []
        for m in (yanit.get("result") or {}).get("data") or []:
            if m.get("hidden"):
                continue
            effortlar = [e.get("reasoningEffort") if isinstance(e, dict) else e
                         for e in m.get("supportedReasoningEfforts") or []]
            out.append({"id": m.get("model") or m.get("id"), "ad": m.get("displayName") or m.get("id"),
                        "aciklama": m.get("description") or "", "varsayilan": bool(m.get("isDefault")),
                        "effortlar": [e for e in effortlar if e], "varsayilan_effort": m.get("defaultReasoningEffort")})
        self._codex_modelleri = (simdi(), out)
        return out

    # Termux geliştirme araçları: (komut, ad, Termux paketi, grup, açıklama[, python modülü]).
    # Paketi None olanlar pkg ile kurulmaz (ajan kendisi kurar).
    ARACLAR = [
        ("node", "Node.js", "nodejs-lts", "Diller", "JavaScript/TypeScript, npm"),
        ("python", "Python", "python", "Diller", "Python 3 ve pip"),
        ("java", "Java", "openjdk-21", "Diller", "OpenJDK 21"),
        ("kotlinc", "Kotlin", "kotlin", "Diller", "Kotlin derleyicisi"),
        ("dart", "Dart", "dart", "Diller", "Dart SDK"),
        ("flutter", "Flutter", None, "Diller", "Termux paketi yok; ajana kurdur"),
        ("rustc", "Rust", "rust", "Diller", "rustc ve cargo"),
        ("go", "Go", "golang", "Diller", "Go derleyicisi"),
        ("php", "PHP", "php", "Diller", "PHP yorumlayıcısı"),
        ("ruby", "Ruby", "ruby", "Diller", "Ruby ve gem"),
        ("clang", "Clang", "clang", "Derleme", "C/C++ derleyicisi"),
        ("make", "Make", "make", "Derleme", "Makefile ile derleme"),
        ("cmake", "CMake", "cmake", "Derleme", "C/C++ proje derleme"),
        ("gradle", "Gradle", "gradle", "Derleme", "Android/Java derleme"),
        ("git", "Git", "git", "Araçlar", "Sürüm denetimi"),
        ("gh", "GitHub CLI", "gh", "Araçlar", "Depo, PR, Actions"),
        ("rg", "ripgrep", "ripgrep", "Araçlar", "Hızlı kod arama; ajanlar çok kullanır"),
        ("fd", "fd", "fd", "Araçlar", "Hızlı dosya bulma"),
        ("jq", "jq", "jq", "Araçlar", "JSON işleme"),
        ("tmux", "tmux", "tmux", "Araçlar", "Uzun süren komutlar için oturum"),
        ("rsync", "rsync", "rsync", "Araçlar", "Dosya eşitleme, sunucuya kopyalama"),
        ("zip", "zip", "zip", "Araçlar", "Arşivleme (unzip ile)"),
        ("tree", "tree", "tree", "Araçlar", "Klasör ağacı"),
        ("nvim", "Neovim", "neovim", "Araçlar", "Terminal metin düzenleyici"),
        ("ssh", "OpenSSH", "openssh", "Araçlar", "SSH istemci ve sunucu"),
        ("magick", "ImageMagick", "imagemagick", "Görsel ve medya",
         "Resim dönüştürme, boyutlandırma, ikon üretme"),
        ("python", "Pillow", "python-pillow", "Görsel ve medya", "Python ile resim çizme/işleme", "PIL"),
        ("dot", "Graphviz", "graphviz", "Görsel ve medya", "Diyagram ve akış şeması çizme"),
        ("rsvg-convert", "librsvg", "librsvg", "Görsel ve medya", "SVG'yi PNG'ye çevirme"),
        ("pdftoppm", "Poppler", "poppler", "Görsel ve medya", "PDF'den resim ve metin"),
        ("ffmpeg", "FFmpeg", "ffmpeg", "Görsel ve medya", "Ses ve video işleme"),
        ("sqlite3", "SQLite", "sqlite", "Veritabanı", "Dosya tabanlı veritabanı"),
        ("psql", "PostgreSQL", "postgresql", "Veritabanı", "PostgreSQL sunucu ve istemci"),
        ("mariadb", "MariaDB", "mariadb", "Veritabanı", "MySQL uyumlu veritabanı"),
        ("redis-server", "Redis", "redis", "Veritabanı", "Bellek içi anahtar-değer deposu"),
        ("proot-distro", "proot-distro", "proot-distro", "Sistem", "Ubuntu/Debian gibi dağıtımlar"),
    ]

    # Termux dışındaki paket adları (yönetici → paket). Olmayanlar (None) o dağıtımın deposunda yok.
    DAGITIM_PAKETLERI = {
        "Node.js": {"pacman": "nodejs npm", "apt": "nodejs npm", "dnf": "nodejs npm"},
        "Python": {"pacman": "python python-pip", "apt": "python3 python3-pip", "dnf": "python3 python3-pip"},
        "Java": {"pacman": "jdk21-openjdk", "apt": "openjdk-21-jdk", "dnf": "java-21-openjdk-devel"},
        "Kotlin": {"pacman": "kotlin", "apt": "kotlin", "dnf": None},
        "Dart": {"pacman": "dart", "apt": None, "dnf": None},
        "Flutter": {},
        "Rust": {"pacman": "rust", "apt": "rustc cargo", "dnf": "rust cargo"},
        "Go": {"pacman": "go", "apt": "golang-go", "dnf": "golang"},
        "PHP": {"pacman": "php", "apt": "php-cli", "dnf": "php-cli"},
        "Ruby": {"pacman": "ruby", "apt": "ruby", "dnf": "ruby"},
        "Gradle": {"pacman": "gradle", "apt": "gradle", "dnf": None},
        "GitHub CLI": {"pacman": "github-cli", "apt": "gh", "dnf": "gh"},
        "fd": {"pacman": "fd", "apt": "fd-find", "dnf": "fd-find"},
        "zip": {"pacman": "zip unzip", "apt": "zip unzip", "dnf": "zip unzip"},
        "OpenSSH": {"pacman": "openssh", "apt": "openssh-client", "dnf": "openssh-clients"},
        "ImageMagick": {"pacman": "imagemagick", "apt": "imagemagick", "dnf": "ImageMagick"},
        "Pillow": {"pacman": "python-pillow", "apt": "python3-pil", "dnf": "python3-pillow"},
        "librsvg": {"pacman": "librsvg", "apt": "librsvg2-bin", "dnf": "librsvg2-tools"},
        "Poppler": {"pacman": "poppler", "apt": "poppler-utils", "dnf": "poppler-utils"},
        "FFmpeg": {"pacman": "ffmpeg", "apt": "ffmpeg", "dnf": "ffmpeg-free"},
        "SQLite": {"pacman": "sqlite", "apt": "sqlite3", "dnf": "sqlite"},
        "PostgreSQL": {"pacman": "postgresql", "apt": "postgresql", "dnf": "postgresql-server"},
        "MariaDB": {"pacman": "mariadb", "apt": "mariadb-server", "dnf": "mariadb-server"},
        "Redis": {"pacman": "valkey", "apt": "redis-server", "dnf": "valkey"},
    }
    # Windows'ta winget kimlikleri (olmayanlar winget'te yok; ajana kurdurulur).
    WINGET_PAKETLERI = {
        "Node.js": "OpenJS.NodeJS.LTS", "Python": "Python.Python.3.12", "Java": "Microsoft.OpenJDK.21",
        "Rust": "Rustlang.Rustup", "Go": "GoLang.Go", "Ruby": "RubyInstallerTeam.Ruby.3.3", "Clang": "LLVM.LLVM",
        "Make": "ezwinports.make", "CMake": "Kitware.CMake", "Git": "Git.Git", "GitHub CLI": "GitHub.cli",
        "ripgrep": "BurntSushi.ripgrep.MSVC", "fd": "sharkdp.fd", "jq": "jqlang.jq", "Neovim": "Neovim.Neovim",
        "ImageMagick": "ImageMagick.ImageMagick", "Graphviz": "Graphviz.Graphviz", "FFmpeg": "Gyan.FFmpeg",
        "SQLite": "SQLite.SQLite", "PostgreSQL": "PostgreSQL.PostgreSQL.17", "MariaDB": "MariaDB.Server",
    }
    # Dağıtımlarda komutun başka adı olabilir (Debian'da python3, fdfind; Arch'ta Redis yerine Valkey).
    ALTERNATIF_KOMUTLAR = {"python": ["python3"], "fd": ["fdfind"], "redis-server": ["valkey-server"],
                           "mariadb": ["mysql"]}

    def paket_adi(self, arac: tuple, yonetici: str | None) -> str | None:
        """Aracın bu makinedeki paket adı: Termux'ta tablodaki, dağıtımda DAGITIM_PAKETLERI'ndeki (yoksa aynı ad)."""
        if yonetici in (None, "pkg"):
            return arac[2]
        if yonetici == "winget":
            return self.WINGET_PAKETLERI.get(arac[1])
        if arac[2] is None:
            return None
        ozel = self.DAGITIM_PAKETLERI.get(arac[1])
        if ozel is not None:
            return ozel.get(yonetici)
        return arac[2]

    # Projede bu dosya varsa şu paketler önerilir.
    PROJE_ISARETLERI = [
        ("package.json", ["nodejs-lts"]), ("pubspec.yaml", ["dart"]),
        ("build.gradle", ["openjdk-21", "gradle"]), ("build.gradle.kts", ["openjdk-21", "gradle", "kotlin"]),
        ("settings.gradle.kts", ["openjdk-21", "gradle", "kotlin"]), ("Cargo.toml", ["rust"]),
        ("go.mod", ["golang"]), ("requirements.txt", ["python"]), ("pyproject.toml", ["python"]),
        ("composer.json", ["php"]), ("Gemfile", ["ruby"]), ("CMakeLists.txt", ["cmake", "clang"]),
        ("Makefile", ["make"]), ("docker-compose.yml", ["postgresql"]),
    ]
    # Her geliştirme kurulumunda işe yarayanlar.
    TEMEL_PAKETLER = ["git", "gh", "ripgrep", "jq", "openssh"]

    def paket_onerileri(self) -> dict[str, str]:
        """Paket → neden önerildiği (projelerdeki dosyalara ve temel ihtiyaca göre)."""
        oneri = {p: _t("temel araç") for p in self.TEMEL_PAKETLER}
        for proje in self.projeler()[:40]:
            yol = Path(proje["yol"])
            for dosya, paketler in self.PROJE_ISARETLERI:
                if (yol / dosya).exists() or (dosya.startswith("build.gradle") and any(yol.glob(f"*/{dosya}"))):
                    for p in paketler:
                        oneri.setdefault(p, _t("{ad} projesi ({dosya})", ad=proje['ad'], dosya=dosya))
        return oneri

    async def araclar(self) -> dict:
        """Kurulu geliştirme araçları ve sürümleri; önerilen paketler; Termux disk durumu."""
        async def surum(komut, modul=None):
            yol = next((y for k in [komut, *self.ALTERNATIF_KOMUTLAR.get(komut, [])] if (y := shutil.which(k))),
                       None)
            if not yol:
                return None
            if modul:  # python paketi: modül yüklenebiliyor mu
                kod, out, _ = await calistir([yol, "-c", f"import {modul} as m; print(getattr(m, '__version__', 'kurulu'))"],
                                             sure=15)
                return f"{modul} {out.strip()}"[:80] if kod == 0 else None
            for bayrak in (["--version"], ["version"], ["-version"]):
                kod, out, err = await calistir([yol, *bayrak], sure=8)
                satir = (out or err).strip().splitlines()
                if kod == 0 and satir:
                    return satir[0][:80]
            return "kurulu"
        sonuclar = await asyncio.gather(*(surum(a[0], a[5] if len(a) > 5 else None) for a in self.ARACLAR))
        oneri = self.paket_onerileri()
        disk = shutil.disk_usage(Path.home())
        yonetici = paket_yoneticisi()
        return {
            "termux": TERMUX,
            # {ad, kur, guncelle}: Termux dışında kurulum düğmeleri bu komutları köprünün terminaline yazar.
            "paket_yoneticisi": yonetici,
            "araclar": [{"komut": a[0], "ad": a[1], "paket": self.paket_adi(a, yonetici and yonetici["ad"]),
                         "grup": _t(a[3]), "aciklama": _t(a[4]), "surum": s,
                         # öneri Termux paket adıyla eşlenir (proje işaretleri o adları kullanır)
                         **({"oneri": oneri[a[2]]} if s is None and a[2] in oneri else {})}
                        for a, s in zip(self.ARACLAR, sonuclar)
                        if (TERMUX or a[0] != "proot-distro") and not (WINDOWS and a[0] in ("tmux", "rsync"))],
            "depolama": (Path.home() / "storage").exists(),
            "disk_bos": disk.free, "disk_toplam": disk.total,
        }

    def gorev_varsayilanlari(self) -> dict[str, dict]:
        """Ajan başına, başka bir ajan ona iş verdiğinde kullanılacak model ve effort (kullanıcının seçimi)."""
        try:
            d = json.loads((EV / "gorev-varsayilanlari.json").read_text(encoding="utf-8"))
            return {k: v for k, v in d.items() if isinstance(v, dict)} if isinstance(d, dict) else {}
        except (OSError, ValueError):
            return {}

    _surumler: dict = {}  # yol → ((gerçek yol, mtime), sürüm)

    async def _ajan_surumu(self, yol: str) -> str | None:
        """`ajan --version`; dosya değişmedikçe önbellekten (Termux'ta dört ajanı her seferinde çalıştırmak
        saniyeler sürüyordu). Ajan güncellenince gerçek dosyanın mtime'ı değişir, sürüm yeniden okunur."""
        try:
            gercek = os.path.realpath(yol)
            anahtar = (gercek, os.stat(gercek).st_mtime_ns)
        except OSError:
            anahtar = None
        if anahtar and (k := self._surumler.get(yol)) and k[0] == anahtar:
            return k[1]
        surum = None
        try:
            p = await asyncio.create_subprocess_exec(yol, "--version", stdout=asyncio.subprocess.PIPE,
                                                     stderr=asyncio.subprocess.DEVNULL)
            o, _ = await asyncio.wait_for(p.communicate(), 15)
            surum = o.decode().strip().splitlines()[0] if o else None
        except (OSError, asyncio.TimeoutError, IndexError):
            pass
        if anahtar and surum:
            self._surumler[yol] = (anahtar, surum)
        return surum

    async def ajanlar(self):
        kullanici_path_ekle()  # köprü açıkken kurulan ajan (ör. ~/.opencode/bin) yeniden başlatmadan bulunsun
        adlar = ("claude", "codex", "agy", "opencode")
        yollar = [shutil.which(ad) for ad in adlar]
        surumler = await asyncio.gather(*(self._ajan_surumu(y) if y else asyncio.sleep(0) for y in yollar))
        son = await son_surumler()
        out = []
        for ad, yol, surum in zip(adlar, yollar, surumler):
            sorun = self.giris_sorunlari.get(ad)
            out.append({"ad": ad, "kurulu": bool(yol), "surum": surum,
                        "yeni_surum": yeni_surum(ad, surum, son, yerel=True), "giris": giris_var(ad),
                        "hesap": giris_hesabi(ad), "giris_sorunu": sorun[0] if sorun else None})
        return out

    def _sunucu(self, ad: str | None) -> dict:
        s = self.sunucular().get(ad or "")
        if not s:
            raise ValueError(_t("sunucu bulunamadı: {ad}", ad=ad))
        return s

    async def uzak_git(self, op: str, m: dict) -> dict:
        s = self._sunucu(m.get("sunucu"))
        cwd = m.get("cwd") or "~"

        async def kos(args, sure=120):
            return await calistir(kimlikli_komut(s, cwd, args), sure=sure)
        if op == "git_durum":
            return await git_durum(cwd, kos)
        if op == "git_fark":
            return await git_fark(cwd, m["yol"], kos)
        if op == "git_init":
            return _sonuc(*await kos(["git", "init", "-b", "main"]))
        if op == "git_commit":
            mesaj = (m.get("mesaj") or "").strip()
            if not mesaj:
                raise ValueError(_t("commit mesajı boş"))
            kod, out, err = await kos(["git", "add", "-A", "--", *(m.get("yollar") or ["."])])
            if kod != 0:
                raise RuntimeError(err.strip())
            return _sonuc(*await kos(["git", "commit", "-m", mesaj]))
        if op == "git_push":
            kod, out, err = await kos(["git", "push"], 300)
            if kod != 0 and "no upstream" in (err + out):
                kod, out, err = await kos(["git", "push", "-u", "origin", "HEAD"], 300)
            return _sonuc(kod, out, err, _t("gönderildi"))
        if op == "git_pull":
            return _sonuc(*await kos(["git", "pull", "--ff-only"], 300), _t("güncel"))
        raise ValueError(_t("bilinmeyen işlem: {op}", op=op))

    def sunucular(self) -> dict[str, dict]:
        try:
            return sunuculari_coz(json.loads((EV / "sunucular.json").read_text()))
        except (OSError, ValueError):
            return {}

    # --- kimlik kanalı: her kayıtlı sunucu için bir Unix soketi; SSH (-R) onu sunucuya iletir.

    async def kimlik_dongusu(self):
        self._kimlik_soketleri: dict[str, asyncio.AbstractServer] = {}
        self.kimlik_son: dict[str, dict] = {}
        tur = 0
        while True:
            try:
                await self.kimlik_soketlerini_hazirla()
                if tur % 12 == 0:  # dakikada bir: bu makine bir sunucuysa bayat iletilmiş soketler
                    await asyncio.to_thread(kimlik_soketlerini_temizle)
            except Exception as e:
                print("kimlik:", e, file=sys.stderr)
            tur += 1
            await asyncio.sleep(5)

    async def kimlik_soketlerini_hazirla(self):
        adlar = set(self.sunucular())
        for ad in list(self._kimlik_soketleri):
            if ad not in adlar:
                self._kimlik_soketleri.pop(ad).close()
                kimlik_yerel_soket(ad).unlink(missing_ok=True)
                kimlik_yerel_tcp(ad).unlink(missing_ok=True)
                getattr(self, "_kimlik_anahtari", {}).pop(ad, None)
        if WINDOWS:
            # Unix soket yok: 127.0.0.1'de rastgele port; "port anahtar" dosyaya (makineler MCP'si de okur)
            self._kimlik_anahtari: dict[str, str] = getattr(self, "_kimlik_anahtari", {})
            for ad in adlar:
                dosya = kimlik_yerel_tcp(ad)
                if ad in self._kimlik_soketleri and dosya.exists():
                    continue
                if ad in self._kimlik_soketleri:
                    self._kimlik_soketleri.pop(ad).close()
                anahtar = secrets.token_hex(16)
                sunucu = await asyncio.start_server(
                    lambda r, w, ad=ad: self._kimlik_baglantisi(ad, r, w), host="127.0.0.1", port=0)
                port = sunucu.sockets[0].getsockname()[1]
                dosya.parent.mkdir(parents=True, exist_ok=True)
                dosya.write_text(f"{port} {anahtar}", encoding="utf-8")
                self._kimlik_anahtari[ad] = anahtar
                self._kimlik_soketleri[ad] = sunucu
            return
        for ad in adlar:
            yol = kimlik_yerel_soket(ad)
            if ad in self._kimlik_soketleri and yol.is_socket():
                continue
            if ad in self._kimlik_soketleri:
                self._kimlik_soketleri.pop(ad).close()
            yol.parent.mkdir(parents=True, exist_ok=True)
            os.chmod(yol.parent, 0o700)
            yol.unlink(missing_ok=True)
            sunucu = await asyncio.start_unix_server(
                lambda r, w, ad=ad: self._kimlik_baglantisi(ad, r, w), path=str(yol))
            os.chmod(yol, 0o600)
            self._kimlik_soketleri[ad] = sunucu

    async def _kimlik_baglantisi(self, ad: str, r: asyncio.StreamReader, w: asyncio.StreamWriter):
        try:
            ilk = (await asyncio.wait_for(r.readline(), 10)).decode(errors="replace").split()
            while (await asyncio.wait_for(r.readline(), 10)).strip():
                pass
            yol, _, sorgu = (ilk[1] if len(ilk) > 1 else "").partition("?")
            istek = yol.strip("/")
            if WINDOWS:  # TCP'ye aynı makinedeki herkes bağlanabilir: anahtar şart
                gelen = urllib.parse.parse_qs(sorgu).get("k", [""])[0]
                if not secrets.compare_digest(gelen, getattr(self, "_kimlik_anahtari", {}).get(ad, "") or "-"):
                    istek = ""
            govde = await self.kimlik_cevabi(ad, istek) if istek else None
            if govde is None:
                w.write(b"HTTP/1.0 404 Not Found\r\nContent-Length: 0\r\n\r\n")
            else:
                veri = govde.encode()
                w.write(b"HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nContent-Length: %d\r\n\r\n" % len(veri)
                        + veri)
            await w.drain()
        except (asyncio.TimeoutError, OSError, IndexError):
            pass
        finally:
            w.close()

    async def kimlik_cevabi(self, ad: str, istek: str) -> str | None:
        s = self.sunucular().get(ad)
        if not s or s.get("kimlik") is False:
            return None
        d = kimlik_oku()
        govde = None
        if istek in ("git", "gh") and d.get("github") is not False and shutil.which("gh"):
            kod, out, _ = await calistir(["gh", "auth", "token", "-h", "github.com"], sure=20)
            t = out.strip()
            if kod == 0 and t:
                govde = f"username=x-access-token\npassword={t}\n" if istek == "git" else t
        elif istek == "claude":
            govde = d.get("claude") or None
        elif istek in ("env", "env-satir"):
            anahtar = {k: v for k, v in (d.get("anahtarlar") or {}).items()
                       if k in KIMLIK_ANAHTARLARI and v and not (k == "ANTHROPIC_API_KEY" and d.get("claude"))}
            if istek == "env":
                govde = "".join(f'[ -n "${{{k}:-}}" ] || export {k}={shlex.quote(v)}\n' for k, v in anahtar.items())
            else:
                govde = "".join(f"{k}={v}\n" for k, v in anahtar.items())
        if govde:
            self.kimlik_son[ad] = {"tur": istek, "zaman": simdi()}
            self.yayinla({"ev": "kimlik_kullanildi", "sunucu": ad, "tur": istek})
        return govde

    def kimlik_durumu(self) -> dict:
        d = kimlik_oku()
        return {"github": d.get("github") is not False, "claude": bool(d.get("claude")),
                "anahtarlar": sorted(k for k, v in (d.get("anahtarlar") or {}).items() if v),
                "bilinen_anahtarlar": list(KIMLIK_ANAHTARLARI),
                "son": getattr(self, "kimlik_son", {})}

    # --- proje başına izinler: {anahtar: {"mod": ..., "hep": {ajan: [araç/tür, ...]}}}

    def proje_izinleri(self) -> dict[str, dict]:
        try:
            d = json.loads((EV / "proje_izinleri.json").read_text(encoding="utf-8"))
            return d if isinstance(d, dict) else {}
        except (OSError, ValueError):
            return {}

    def proje_izni(self, anahtar: str | None) -> dict:
        return (self.proje_izinleri().get(anahtar) or {}) if anahtar else {}

    def proje_izni_guncelle(self, anahtar: str, mod: str | None = None,
                            ekle: tuple[str, str] | None = None, sil: tuple[str, str] | None = None,
                            hepsini_sil: bool = False):
        d = self.proje_izinleri()
        p = d.get(anahtar) or {}
        if mod:
            p["mod"] = mod
        elif mod == "":  # kayıtlı kipi unut
            p.pop("mod", None)
        if ekle:
            liste = p.setdefault("hep", {}).setdefault(ekle[0], [])
            if ekle[1] not in liste:
                liste.append(ekle[1])
        if sil:
            liste = (p.get("hep") or {}).get(sil[0]) or []
            if sil[1] in liste:
                liste.remove(sil[1])
        p["hep"] = {a: l for a, l in (p.get("hep") or {}).items() if l}
        if hepsini_sil or (not p.get("mod") and not p["hep"]):
            d.pop(anahtar, None)
        else:
            p["guncelleme"] = simdi()
            d[anahtar] = p
        EV.mkdir(parents=True, exist_ok=True)
        gecici = EV / "proje_izinleri.json.yeni"
        gecici.write_text(json.dumps(d, ensure_ascii=False, indent=1), encoding="utf-8")
        gecici.replace(EV / "proje_izinleri.json")

    def sunuculari_yaz(self, sunucular: dict[str, dict]):
        temiz = [{k: v for k, v in x.items() if not k.startswith("_")} for x in sunucular.values()]
        (EV / "sunucular.json").write_text(json.dumps(temiz, ensure_ascii=False, indent=1))

    def projeler(self):
        out = []
        try:
            for e in os.scandir(KOK):
                if e.is_dir() and not e.name.startswith("."):
                    out.append({"ad": e.name, "yol": e.path, "degisme": e.stat().st_mtime})
        except OSError:
            pass
        return sorted(out, key=lambda x: -x["degisme"])

    def listele(self, yol):
        p = guvenli_yol(yol)
        ogeler = []
        with os.scandir(p) as it:
            for e in it:
                try:
                    st = e.stat()
                    ogeler.append({"ad": e.name, "yol": e.path, "klasor": e.is_dir(),
                                   "boyut": st.st_size, "degisme": st.st_mtime})
                except OSError:
                    pass
        ogeler.sort(key=lambda x: (not x["klasor"], x["ad"].lower()))
        return {"yol": str(p), "ust": str(p.parent) if p != KOK.resolve() else None, "ogeler": ogeler}

    def oku(self, yol):
        p = guvenli_yol(yol)
        st = p.stat()
        boyut = st.st_size
        tur = mimetypes.guess_type(p.name)[0] or ""
        if boyut > METIN_SINIRI:
            return {"yol": str(p), "boyut": boyut, "tur": tur, "buyuk": True}
        ham = p.read_bytes()
        try:
            return {"yol": str(p), "boyut": boyut, "tur": tur, "metin": ham.decode("utf-8"), "mtime": st.st_mtime}
        except UnicodeDecodeError:
            return {"yol": str(p), "boyut": boyut, "tur": tur, "ikili": True}

    def yaz(self, yol: str, metin: str, once: float | None, zorla: bool = False) -> dict:
        """Düzenleyiciden kaydet. Okunduktan sonra dosya değiştiyse (ajan da
        yazmış olabilir) zorlanmadıkça yazmaz."""
        p = guvenli_yol(yol)
        if p.exists():
            if p.is_dir():
                raise ValueError(_t("bu bir klasör"))
            if once is not None and not zorla and abs(p.stat().st_mtime - float(once)) > 1e-3:
                raise RuntimeError(_t("degisti: dosya sen düzenlerken değişti"))
        p.parent.mkdir(parents=True, exist_ok=True)
        gecici = p.with_name(f".{p.name}.atolye-{os.getpid()}")
        gecici.write_text(metin, encoding="utf-8")
        if p.exists():
            if not WINDOWS:  # Windows'ta kip yalnız salt-okunur bayrağı: kopyalanırsa os.replace reddedilir
                os.chmod(gecici, p.stat().st_mode & 0o7777)
        os.replace(gecici, p)
        st = p.stat()
        return {"yol": str(p), "boyut": st.st_size, "mtime": st.st_mtime}

    async def istek(self, ws, m: dict):
        if ws in self.dis:
            return await self.dis_istek(self.dis[ws], m, ws)
        op = m.get("op")
        if op == "istemci_mcp":
            return await self.istemci_mcp(m)
        if op == "kopru_onayi":
            o = self.oturumlar.get(m.get("oturum") or "")
            if not o:
                return {"karar": "red", "neden": _t("oturum bulunamadı")}
            if m.get("tur") == "komut":
                # Başka makinede kabuk komutu: Asistan/Yankı'da sorulmaz (ajan yıkıcıyı önce sorar); kodlama
                # oturumunda Bash gibi: okuyan komut "sor" kipi dışında serbest, gerisi kartla (serbest kipte sorulmaz).
                komut = str(m.get("ozet") or "")
                if o.yanki or (o.mod != "sor" and okuma_komutu(komut)):
                    return {"karar": "izin"}
            return {"karar": await o.kopru_onayi(str(m.get("arac") or "Araç"), str(m.get("ozet") or ""),
                                                 m.get("girdi") or {})}
        if op == "yan_terminal":
            ana = self.oturumlar.get(m.get("ana") or "")
            if not ana:
                raise ValueError(_t("ana oturum bulunamadı"))
            return await self.kullaniciya_calistir(ana, str(m.get("komut") or ""), str(m.get("neden") or ""))
        if op == "yan_terminal_iptal":
            ana = self.oturumlar.get(m.get("ana") or "")
            for f in list(getattr(ana, "_terminal_bekleyen", []) if ana else []):
                if not f.done():
                    f.set_result("iptal")
            return {}
        if op == "yan_teslim":
            ana = self.oturumlar.get(m.get("ana") or "")
            if not ana:
                raise ValueError(_t("ana oturum bulunamadı"))
            return await self.kullaniciya_gonder(ana, str(m.get("yol") or ""), str(m.get("aciklama") or ""),
                                                 str(m.get("makine") or ""))
        if op == "yan_onizleme":
            ana = self.oturumlar.get(m.get("ana") or "")
            if not ana:
                raise ValueError(_t("ana oturum bulunamadı"))
            return await self.tasarim_goster(ana, m.get("yollar"), str(m.get("baslik") or ""),
                                             str(m.get("cihaz") or ""))
        if op == "yan_hafiza":
            ana = self.oturumlar.get(m.get("ana") or "")
            if not ana:
                raise ValueError(_t("ana oturum bulunamadı"))
            return {"metin": self.hafizaya_yaz(ana, str(m.get("tur") or ""), str(m.get("metin") or ""))}
        if op == "hafiza_oku":
            o = self._oturum(m)
            yol = self.hafiza_yolu(o)
            if yol is None:
                return {"var": False, "destek": False, "metin": "", "yol": None}
            metin = self._hafiza_oku(yol)
            return {"var": bool(metin), "destek": True, "metin": metin or hafiza_bos(), "yol": str(yol)}
        if op == "hafiza_kaydet":
            o = self._oturum(m)
            yol = self.hafiza_yolu(o)
            if yol is None:
                raise ValueError(_t("bu sohbetin proje hafızası yok"))
            metin = str(m.get("metin") or "")
            if len(metin.encode()) > 256 * 1024:
                raise ValueError(_t("hafıza çok uzun"))
            yol.parent.mkdir(parents=True, exist_ok=True)
            yol.write_text(metin.rstrip() + "\n", encoding="utf-8")
            return {"yol": str(yol)}
        if op == "yan_diyagram":
            ana = self.oturumlar.get(m.get("ana") or "")
            if not ana:
                raise ValueError(_t("ana oturum bulunamadı"))
            return await self.diyagram_goster(ana, m.get("diyagram"), str(m.get("baslik") or ""),
                                              str(m.get("ad") or ""))
        if op == "yan_incele":
            ana = self.oturumlar.get(m.get("ana") or "")
            if not ana:
                raise ValueError(_t("ana oturum bulunamadı"))
            return await self.arac_incelet(ana, str(m.get("ozet") or ""), str(m.get("degerlendirme") or ""))
        if op in ("yan_ac", "yan_modeller", "yan_liste", "yan_durum", "yan_yaz", "yan_durdur"):
            return await self.yan_istek(m)
        if op == "dis_istemciler":
            return {"istemciler": [{k: v for k, v in x.items() if k != "token"} | self.dis_model(x["paket"]) | {
                "bagli": any(a == x["paket"] for a in self.dis.values()),
                "oturum": sum(1 for o in self.oturumlar.values() if o.istemci == x["paket"])}
                for x in self.dis_istemci_listesi().values()]}
        if op == "uygulama_izni_yanit":
            f = self._uygulama_izinleri.get(str(m.get("rid") or ""))
            if f and not f.done():
                f.set_result(m.get("izin") is True)
            return {"gecerli": f is not None}
        if op == "dis_istemci_model":
            hepsi = self.dis_istemci_listesi()
            x = hepsi.get(str(m.get("paket") or ""))
            if not x:
                raise ValueError(_t("bağlı uygulama yok"))
            x["model"], x["effort"] = m.get("model") or None, m.get("effort") or None
            if x["model"] and x["model"] not in {y["id"] for y in CLAUDE_MODELLERI}:
                raise ValueError(_t("geçersiz model adı"))
            if x["effort"] and x["effort"] not in CLAUDE_EFFORTLARI:
                raise ValueError(_t("geçersiz effort"))
            self._dis_yaz(hepsi)
            return self.dis_model(x["paket"])
        if op == "dis_istemci_kaldir":
            await self.dis_istemci_kaldir(str(m.get("paket") or ""))
            return {}
        if op == "durum":
            self.kotalari_tazele()
            return {"surum": SURUM, "kok": str(KOK.resolve()), "ajanlar": await self.ajanlar(),
                    "kotalar": self.kotalar, "termux": "com.termux" in os.environ.get("PREFIX", ""),
                    "yetenekler": YETENEKLER, "plan_akisi": plan_akisi_acik()}
        if op == "projeler":
            return {"projeler": self.projeler()}
        if op == "proje_ac":
            ad = re.sub(r"[^\w.\- ]", "", m.get("ad", "")).strip()
            if not ad:
                raise ValueError(_t("geçersiz ad"))
            p = guvenli_yol(KOK / ad)
            p.mkdir(parents=True, exist_ok=True)
            return {"yol": str(p)}
        if op == "oturumlar":
            return {"oturumlar": sorted((o.ozet() for o in self.oturumlar.values()
                                         if not o.istemci and not o.incelenen),
                                        key=lambda x: -x["guncelleme"])}
        if op == "oturum_ac":
            ajan = m.get("ajan")
            if ajan not in SURUCULER:
                raise ValueError(_t("bilinmeyen ajan"))
            sunucu = m.get("sunucu") or None
            if m.get("asistan"):
                if ajan != "codex":
                    raise ValueError(_t("Asistan Codex ile çalışır"))
                ASISTAN_KLASORU.mkdir(parents=True, exist_ok=True)
                o = CodexOturum(self, {"id": uuid.uuid4().hex[:12], "ajan": ajan, "cwd": str(ASISTAN_KLASORU),
                                       "mod": m.get("mod", "otomatik"), "model": m.get("model") or None,
                                       "effort": m.get("effort") or None, "baslik": "Asistan", "asistan": True,
                                       "claude_model": m.get("claude_model") or None,
                                       "claude_effort": m.get("claude_effort") or None,
                                       "isci": m.get("isci") or None,
                                       **{k: m.get(k) or None for k in YANKI_ALANLARI}})
                if m.get("cihaz"):  # bağlanılamazsa oturum açılmaz
                    await o.cihaz_sec(m["cihaz"])
                self.oturumlar[o.id] = o
                self.oturumlari_kaydet()
                return {"oturum": o.ozet()}
            if sunucu:
                if sunucu not in self.sunucular():
                    raise ValueError(_t("sunucu bulunamadı"))
                uzak = (m.get("uzak_klasor") or "~").strip()
                cwd = KOK.resolve()
                baslik = m.get("baslik") or f"{sunucu}:{uzak}"
            else:
                uzak = None
                cwd = guvenli_yol(m.get("cwd") or KOK)
                if not cwd.is_dir():
                    raise ValueError(_t("klasör yok"))
                baslik = m.get("baslik")
            if m.get("yanki") and ajan != "codex":
                raise ValueError(_t("Yankı modu Codex ile çalışır"))
            # İzin kipi: istenen; istenmediyse projenin kayıtlı kipi. "hatirla" ile
            # seçilen kip projenin kipi olur (başlangıç ekranı).
            anahtar = proje_anahtari(sunucu, uzak, cwd)
            mod = m.get("mod") or self.proje_izni(anahtar).get("mod") or "otomatik"
            if m.get("hatirla") and m.get("mod") and anahtar:
                self.proje_izni_guncelle(anahtar, mod=mod)
            o = SURUCULER[ajan](self, {"id": uuid.uuid4().hex[:12], "ajan": ajan, "cwd": str(cwd),
                                        "mod": mod, "model": m.get("model") or None,
                                        "effort": m.get("effort") or None, "yanki": bool(m.get("yanki")),
                                        "claude_model": m.get("claude_model") or None,
                                        "claude_effort": m.get("claude_effort") or None,
                                        "isci": m.get("isci") or None,
                                        **{k: m.get(k) or None for k in YANKI_ALANLARI},
                                        "baslik": baslik, "sunucu": sunucu, "uzak_klasor": uzak,
                                        "inceleme": inceleme_ayari(m.get("inceleme"))})
            self.oturumlar[o.id] = o
            self.oturumlari_kaydet()
            return {"oturum": o.ozet()}
        if op == "kullanim":
            return self.kullanim(int(m.get("gun") or 30))
        if op == "ara":
            return {"sonuclar": self.ara(m.get("sorgu") or "")}
        if op == "zaman_liste":
            return {"isler": self.zamanlanmislar()}
        if op == "zaman_kaydet":
            return {"is": self.zaman_kaydet(m.get("is") or {})}
        if op == "zaman_sil":
            self._zaman_yaz([x for x in self.zamanlanmislar() if x.get("id") != m.get("id")])
            return {}
        if op == "zaman_calistir":
            is_ = next((x for x in self.zamanlanmislar() if x.get("id") == m.get("id")), None)
            if not is_:
                raise ValueError(_t("iş bulunamadı"))
            return {"oturum": await self.zaman_calistir(is_)}
        if op == "inceleme_ayarla":
            o = self._oturum(m)
            if o.incelenen or o.istemci:
                raise ValueError(_t("bu oturumda inceleme yok"))
            o.inceleme = inceleme_ayari(m.get("inceleme"))
            self.oturumlari_kaydet()
            ozet = o.ozet()
            self.yayinla({"ev": "oturum", "oturum": o.id, "ozet": ozet})
            return {"oturum": ozet}
        if op == "incelet":
            await self.incelet(self._oturum(m), inceleme_ayari(m.get("inceleme")))
            return {}
        if op == "inceleme_ilet":
            await self.inceleme_ilet(self._oturum(m), notlar=bool(m.get("notlar")))
            return {}
        if op == "oturum_sil":
            o = self.oturumlar.pop(m.get("oturum"), None)
            if o and o.inceleyen and (r := self.oturumlar.pop(o.inceleyen, None)):
                await r.kapat()
                try:
                    (EV / "kayit" / f"{r.id}.jsonl").unlink()
                except OSError:
                    pass
            if o:
                await o.kapat()
                self.oturumlari_kaydet()
                try:
                    (EV / "kayit" / f"{o.id}.jsonl").unlink()
                except OSError:
                    pass
                for x in o.turlar():  # tur görüntülerinin ref'leri projeden kalkar
                    for ek in ("once", "sonra", "yedek"):
                        _git(x["ust"], "update-ref", "-d", f"refs/atolye/tur/{o.id}/{x['no']}-{ek}")
                try:
                    o._turlar_yolu().unlink()
                except OSError:
                    pass
            return {}
        if op == "gecmis":
            o = self._oturum(m)
            olaylar = self.gecmis(o.id)
            bekleyen = o.bekleyen_onaylar() if isinstance(o, CodexOturum) else list(o.onaylar)
            return {"oturum": o.ozet(), "olaylar": olaylar,
                    "bekleyen": [r for r in bekleyen if any(e.get("rid") == r for e in olaylar)]}
        if op == "gonder":
            o = self._oturum(m)
            metin = (m.get("metin") or "").strip()
            ekler = [str(guvenli_yol(e)) for e in m.get("ekler") or []]
            if not metin and not ekler:
                raise ValueError(_t("boş mesaj"))
            if o.baslik == o.cwd.name and metin and not self.gecmis(o.id, 1):
                self.baslik_ver(o, metin)
            elif getattr(o, "asistan", False) and o.baslik == "Asistan" and metin:
                self.baslik_ver(o, metin)
            if ws is None and m.get("_inceleme"):
                o.yay({"ev": "kullanici", "metin": metin, "ekler": ekler, "inceleme": m["_inceleme"]})
            else:
                o.yay({"ev": "kullanici", "metin": metin, "ekler": ekler})
                if ws is not None or not m.get("_ic"):
                    o._inc_sayac, o._inc_istek, o._inc_bekleyen = 0, metin, None
            try:
                hafiza = self.hafiza_notu(o)
            except Exception:
                hafiza = ""
            ajana = hafiza + self.telefon_adb_notu(o) + metin  # sohbette görünmez, yalnız ajana gider
            if o.inceleme_acik() and not m.get("_ic"):
                await o.gonder(inceleme_notu(o) + ajana, ekler)
            else:
                await o.gonder(ajana, ekler)
            return {}
        if op in ("ekran_goruntusu", "ekran_eylem", "ekran_ogeleri", "ekran_toplu"):
            return await self.ekran_istegi(op, m)
        if op == "ekran_durdur":
            await self.ekran_durdur(telefon=not TERMUX and ws in ANDROID_EKRAN)
            return {}
        if op == "cihaz_yanit":
            f = self._cihaz_bekleyen.get(str(m.get("rid") or ""))
            if f and not f.done():
                f.set_result(m)
            return {}
        if op == "plan_akisi":
            if "acik" in m:
                EV.mkdir(parents=True, exist_ok=True)
                (EV / "plan.json").write_text(json.dumps({"acik": bool(m.get("acik"))}), encoding="utf-8")
            return {"acik": plan_akisi_acik()}
        if op == "plan_kaydet":
            return {"yol": self.plan_kaydet(self._oturum(m), str(m.get("metin") or ""))}
        if op == "plan_uygula":
            await self.plan_uygula(self._oturum(m))
            return {}
        if op == "ekran_durum":
            return {"acik": bool(ekran_ayari().get("acik")), "destek": ekran_destegi()}
        if op == "ekran_ayar":
            EV.mkdir(parents=True, exist_ok=True)
            (EV / "ekran.json").write_text(json.dumps({"acik": bool(m.get("acik"))}), encoding="utf-8")
            if (lifeos := lifeos_ekrani()) is not None:
                # LifeOS'ta asıl anahtar LifeOS'unki: Atölye'deki düğme onu da açar ya da kapatır
                await calistir([lifeos, "ekran", "denetim", "aç" if m.get("acik") else "kapat"], sure=15,
                               ortam=masaustu_ortami())
            if not m.get("acik"):
                await EKRAN.kapat()
                await LIFEOS_EKRAN.kapat()
                for o in self.oturumlar.values():
                    o.ekran_izinli = False
            return {"acik": bool(m.get("acik")), "destek": ekran_destegi()}
        if op == "sikistir":
            o = self._oturum(m)
            if not isinstance(o, (ClaudeOturum, CodexOturum)) or (isinstance(o, ClaudeOturum) and o.asistan):
                raise ValueError(_t("bu oturumda sıkıştırma yok (yalnız Claude Code ve Codex)"))
            await o.sikistir()
            return {}
        if op == "durdur":
            o = self._oturum(m)
            o._inc_durdu = True
            o.ekran_izinli = False  # bilgisayar kontrolü yeniden onay ister
            o.kopru_onaylarini_reddet()
            await o.durdur()
            return {}
        if op == "yanki_ayar":
            o = self._oturum(m)
            if not isinstance(o, CodexOturum) or not o.yanki:
                raise ValueError(_t("bu oturum Yankı modunda değil"))
            if o.yardimci and o.yardimci.durum == "calisiyor":
                raise RuntimeError(_t("Claude çalışırken değiştirilemez"))
            if o.durum == "calisiyor" and m.get("isci") not in (None, o.isci):
                raise RuntimeError(_t("çalışırken işi yapan değiştirilemez"))
            for k in ("claude_model", "claude_effort", "yazili_model", "yazili_effort"):
                if k in m:
                    setattr(o, k, (m.get(k) or "").strip() or None)
            if m.get("yazili") in ("claude", "codex"):
                o.yazili = m["yazili"]
            if m.get("durum_notu") in ("kapali", "onemli", "hepsi"):
                o.durum_notu = m["durum_notu"]
            if m.get("isci") in ISCILER and m["isci"] != o.isci:
                o.isci = m["isci"]
                if "claude_model" not in m:  # önceki işçinin modeli yenisine geçmesin
                    o.claude_model = o.claude_effort = None
                # Codex'in yönergesi değişir: yeniden başlar, thread/resume ile kaldığı yerden sürer
                if o.ses:
                    o.ses = False
                    o.yay({"ev": "ses", "tur": "kapandi", "neden": _t("işi yapan değişti")}, kaydet=False)
                await o.kapat(tam=False)
                o.isci_notu = True  # eski konuşma Codex'i yanıltmasın: sonraki mesaja not düşülür
                o.yay({"ev": "uyari", "bilgi": True, "metin": _t("İşi yapan: ") + isci_adi(o)})
            if o.yardimci:  # yeni model bir sonraki işte; Claude sohbeti --resume ile sürer
                await o.yardimci.kapat(tam=False)
                o.yardimci = None
            self.oturumlari_kaydet()
            self.yayinla({"ev": "oturum", "oturum": o.id, "ozet": o.ozet()})
            return {"oturum": o.ozet()}
        if op == "asistan_cihaz":
            o = self._oturum(m)
            if not isinstance(o, CodexOturum) or not o.yanki:
                raise ValueError(_t("bu oturum Yankı modunda değil"))
            mcp = await o.cihaz_sec(m.get("cihaz") or None)
            self.yayinla({"ev": "oturum", "oturum": o.id, "ozet": o.ozet()})
            return {"oturum": o.ozet(), "araclar": list(mcp)}
        if op == "gemini_jeton":
            o = self._oturum(m)
            anahtar = gemini_anahtari()
            if not anahtar:
                raise RuntimeError(_t("Gemini API anahtarı yok: Ayarlar > Kimlikler'e GEMINI_API_KEY ekle"))
            model = (m.get("model") or "").strip() or GEMINI_SES_MODELI
            kurulum = gemini_kurulumu(o, (m.get("ses") or "").strip() or None, m.get("dil"),
                                      bool(m.get("sesle_onay")), model)
            jeton = await asyncio.to_thread(gemini_jetonu_al, anahtar, kurulum)
            return {"jeton": jeton, "adres": GEMINI_SES_ADRESI, "model": model}
        if op in ("ses_baslat", "ses_metin", "ses_bitir", "ses_sesleri"):
            o = self._oturum(m)
            if not isinstance(o, CodexOturum):
                raise ValueError(_t("sesli konuşma yalnızca Codex oturumlarında var"))
            if op == "ses_baslat":
                await o.ses_baslat(m.get("sdp") or "", m.get("ses") or None, m.get("dil"),
                                   (m.get("model") or "").strip() or None, bool(m.get("sesle_onay")))
            elif op == "ses_metin":
                await o.ses_metin((m.get("metin") or "").strip())
            elif op == "ses_bitir":
                await o.ses_bitir()
            else:
                return {"sesler": await o.ses_sesleri()}
            return {}
        if op == "onay":
            await self._oturum(m).onayla(m.get("rid"), m.get("karar", "red"))
            return {}
        if op == "uzak_kopru_hazirla":
            s = self.sunucular().get(m.get("sunucu") or "")
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            return await uzak_kopru_hazirla(s, int(m.get("port") or 8765), m.get("_ev") or "", m.get("_ak") or "",
                                            m.get("_servis", True) is not False, bool(m.get("yenile")))
        if op == "tunel_ac":
            ad = m.get("sunucu") or ""
            s = self.sunucular().get(ad)
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            uzak = int(m.get("port") or 8765)
            if ts_hedef(s):
                await ts_yokla(s)
            t = self.tuneller.get(ad)
            # Sunucunun adresi ya da yolu (Tailscale/internet) değiştiyse eski tünel kullanılmaz.
            ayni = (t and all(t.s.get(k) == s.get(k) for k in ("host", "port", "kullanici", "uzerinden",
                                                                 "tailscale", "tailscale_ip", "tailscale_port"))
                    and t.yol_ts == bool(etkin(s).get("_ts")))
            if ayni and t.uzak_port == uzak and not t._kapali and await port_acik(t.yerel_port):
                return {"port": t.yerel_port}
            if t:
                await t.kapat()
            if not KOPRU_ANAHTAR.exists():
                raise RuntimeError(_t("tünel anahtarı yok: önce bu sunucu için köprü profilini oluştur"))
            t = Tunel(s, uzak)
            await t.ac()
            self.tuneller[ad] = t
            return {"port": t.yerel_port}
        if op == "ts_dinle_durum":
            return await self.ts_dinle_durumu()
        if op == "ts_duvar_ac":
            if TERMUX:
                raise ValueError(_t("telefondaki köprü Tailscale'de dinlemez"))
            return await self.ts_duvar_ac(str(m.get("parola") or "") or None)
        if op == "ts_dinle_ayar":
            if TERMUX:
                raise ValueError(_t("telefondaki köprü Tailscale'de dinlemez"))
            if m.get("acik"):
                if not shutil.which("tailscale"):
                    raise RuntimeError(_t("Bu makinede Tailscale kurulu değil"))
                TS_DINLE_DOSYASI.touch()
            else:
                TS_DINLE_DOSYASI.unlink(missing_ok=True)
            d = await self.ts_dinleyici_esitle()
            if m.get("acik") and not d["dinliyor"]:
                raise RuntimeError(_t("Tailscale adresinde dinlenemedi: Tailscale bağlı mı?"))
            return d
        if op == "tailscale_makineler":
            j = await tailscale_json("status")
            if j is None:
                raise RuntimeError(_t("Bu makinede Tailscale yok ya da yanıt vermiyor"))
            return {"makineler": tailscale_makineleri(j), "bagli": j.get("BackendState") == "Running"}
        if op in ("adb_durum", "adb_kur", "adb_esle", "adb_baglan", "adb_paylas"):
            return await self.adb_islem(op, m)
        if op == "telefon_adb":
            return self.telefon_adb_ayarla(m)
        if op == "tunel_kapat":
            t = self.tuneller.pop(m.get("sunucu") or "", None)
            if t:
                await t.kapat()
            return {}
        if op == "kopru_cihazlari":
            # Bu köprüye tünelle bağlanabilen cihazlar: authorized_keys'teki tünel anahtarları.
            f = Path.home() / ".ssh" / "authorized_keys"
            cihazlar = []
            try:
                for satir in f.read_text(errors="replace").splitlines():
                    if KOPRU_ANAHTAR_ETIKET in satir and "permitopen=" in satir:
                        etiket = satir.rsplit(" ", 1)[-1]
                        cihazlar.append({"ad": etiket.removeprefix(KOPRU_ANAHTAR_ETIKET),
                                         "anahtar": satir.split()[-2][-16:]})
            except OSError:
                pass
            return {"cihazlar": cihazlar, "bu_cihaz": cihaz_adi()}
        if op == "kopru_cihazi_kaldir":
            f = Path.home() / ".ssh" / "authorized_keys"
            parca = m.get("anahtar") or ""
            if len(parca) < 16:
                raise ValueError(_t("anahtar eksik"))
            satirlar = f.read_text(errors="replace").splitlines()
            kalan = [x for x in satirlar if not (KOPRU_ANAHTAR_ETIKET in x and parca in x)]
            if len(kalan) == len(satirlar):
                raise ValueError(_t("cihaz bulunamadı"))
            f.write_text("\n".join(kalan) + "\n")
            return {}
        if op == "proje_izinleri":
            return {"projeler": [{"anahtar": a, **p} for a, p in
                                 sorted(self.proje_izinleri().items(), key=lambda x: -(x[1].get("guncelleme") or 0))]}
        if op == "proje_izni":
            try:
                anahtar = proje_anahtari(m.get("sunucu"), m.get("uzak_klasor"), m.get("cwd") or KOK)
            except (ValueError, OSError):
                return {"anahtar": None}
            return {"anahtar": anahtar, **self.proje_izni(anahtar)}
        if op == "proje_izni_sil":
            anahtar = m.get("anahtar") or ""
            if anahtar not in self.proje_izinleri():
                raise ValueError(_t("proje izni bulunamadı"))
            if m.get("ad"):
                self.proje_izni_guncelle(anahtar, sil=(m.get("ajan") or "", m["ad"]))
            elif m.get("mod_sil"):
                self.proje_izni_guncelle(anahtar, mod="")
            else:
                self.proje_izni_guncelle(anahtar, hepsini_sil=True)
            return {}
        if op in ("mod", "ayar"):
            o = self._oturum(m)
            degisen = set()
            if "mod" in m:
                if (m["mod"] or "otomatik") != o.mod:
                    degisen.add("mod")
                    if m["mod"] == "plan":
                        o.plan_oncesi = o.mod  # plan "Uygula"yla bu kipe döner
                o.mod = m["mod"] or "otomatik"
                # Oturumda seçilen kip projenin kipi olarak da hatırlanır.
                if (anahtar := o.proje_anahtari()) and not isinstance(o, Yardimci):
                    self.proje_izni_guncelle(anahtar, mod=o.mod)
            for k in ("model", "effort"):
                if k in m:
                    if (m[k] or None) != getattr(o, k):
                        degisen.add(k)
                    setattr(o, k, m[k] or None)
            # Claude ayarı çalışırken değiştirir; olmazsa (ya da başka ajansa) yeni ayarla, aynı oturumu
            # sürdürerek yeniden açılır.
            canli = getattr(o, "canli_ayar", None)
            if degisen and not (canli and await canli(degisen)):
                await o.kapat(tam=False)
            self.oturumlari_kaydet()
            ozet = o.ozet()
            self.yayinla({"ev": "oturum", "oturum": o.id, "ozet": ozet})
            return {"oturum": ozet}
        if op == "kur":
            await self.kur_baslat(m.get("betik") or "", list(m.get("ajanlar") or []), m.get("asama") or "paketler")
            return {}
        if op == "kur_durum":
            return self.kur_durum()
        if op == "kur_iptal":
            self.kur_iptal()
            return {}
        if op == "giris_baslat":
            await self.giris_baslat(m.get("ajan") or "", m.get("sunucu") or None)
            return {}
        if op == "giris_kod":
            await self.giris_kod_gonder(m.get("kod") or "")
            return {}
        if op == "giris_iptal":
            self.giris_iptal()
            return {}
        if op == "giris_durum":
            return self.giris_durum()
        if op == "kopru_guncelle":
            self.kopru_yaz(m.get("kopru") or "", m.get("rehber"))
            return {"yeniden": True}
        if op == "kota_oku":
            self.kotalari_tazele(zorla=True)
            if self._kota_gorevi:  # "Yenile": yanıt okunan değerlerle gelsin, eskisiyle değil
                await asyncio.wait({self._kota_gorevi}, timeout=50)
            return {"kotalar": self.kotalar}
        if op == "araclar":
            return await self.araclar()
        if op == "modeller":
            return {"modeller": await self.modeller(m.get("ajan", "claude")), "effort_adlari": {k: _t(v) for k, v in EFFORT_ADLARI.items()}}
        if op == "listele":
            return self.listele(m.get("yol") or KOK)
        if op == "proje_haritasi":
            o = self.oturumlar.get(m.get("oturum") or "")
            if o and o.sunucu:
                s = self.sunucular().get(o.sunucu)
                if not s:
                    raise ValueError(_t("sunucu bulunamadı"))
                return await uzak_proje_haritasi(s, o.uzak_klasor or "~")
            return await asyncio.to_thread(proje_haritasi, guvenli_yol(m.get("cwd") or (o.cwd if o else KOK)))
        if op == "oku":
            return self.oku(m["yol"])
        if op == "yaz":
            uzak = uzak_onbellekten(guvenli_yol(m["yol"]))
            if not uzak:
                return self.yaz(m["yol"], m.get("metin") or "", m.get("once"), bool(m.get("zorla")))
            # önbellekteki uzak dosya: önce sunucuya (çakışma denetimiyle), sonra önbelleğe
            sun = self._sunucu(uzak[0])
            p = guvenli_yol(m["yol"])
            gecici = p.with_name(f".{p.name}.atolye-gonder")
            gecici.write_text(m.get("metin") or "", encoding="utf-8")
            try:
                mtime = await uzak_geri_yaz(sun, gecici, uzak[1], m.get("once"), bool(m.get("zorla")))
            finally:
                gecici.unlink(missing_ok=True)
            sonuc = self.yaz(m["yol"], m.get("metin") or "", None, True)
            os.utime(p, (mtime, mtime))
            return {**sonuc, "mtime": mtime}
        if op == "uzak_gez":
            return await uzak_gez(self._sunucu(m.get("sunucu")), m.get("yol") or "~")
        if op == "uzak_indir":
            return await uzak_indir(self._sunucu(m.get("sunucu")), m["sunucu"], m["yol"])
        if op == "belge":
            return belge_oku(guvenli_yol(m["yol"]))

        if op.startswith("mcp_"):
            return await mcp_islem(op, m)
        if op.startswith("terminal_"):
            return await self.terminal_islem(op, m)

        # --- bulutta derleme
        if op.startswith("derleme_"):
            cwd = guvenli_yol(m.get("cwd") or KOK)
            if op == "derleme_durum":
                return await derleme_durum(cwd)
            if op == "derleme_sablon":
                return derleme_sablonu_yaz(cwd)
            if op == "derleme_imza":
                return await derleme_imza(cwd)
            if op == "derleme_baslat":
                return await derleme_baslat(cwd)
            if op == "derleme_indir":
                return await derleme_indir(cwd, int(m["calisma"]))

        # --- git (uzak oturumda komutlar SSH ile o sunucuda çalışır)
        if op.startswith("git_") and m.get("sunucu") and op != "git_klonla":
            return await self.uzak_git(op, m)
        if op.startswith("git_"):
            cwd = guvenli_yol(m.get("cwd") or KOK)
            if op == "git_durum":
                return await git_durum(cwd)
            if op == "git_fark":
                return await git_fark(cwd, m["yol"])
            if op == "git_init":
                return _sonuc(*await calistir(["git", "init", "-b", "main"], cwd))
            if op == "git_commit":
                mesaj = (m.get("mesaj") or "").strip()
                if not mesaj:
                    raise ValueError(_t("commit mesajı boş"))
                yollar = m.get("yollar")
                kod, out, err = await calistir(["git", "add", "-A", "--", *(yollar or ["."])], cwd)
                if kod != 0:
                    raise RuntimeError(err.strip())
                return _sonuc(*await calistir(["git", "commit", "-m", mesaj], cwd))
            if op == "git_push":
                kod, out, err = await calistir(["git", "push"], cwd, 300)
                if kod != 0 and "no upstream" in (err + out):
                    kod, out, err = await calistir(["git", "push", "-u", "origin", "HEAD"], cwd, 300)
                return _sonuc(kod, out, err, _t("gönderildi"))
            if op == "git_pull":
                return _sonuc(*await calistir(["git", "pull", "--ff-only"], cwd, 300), _t("güncel"))
            if op == "git_klonla":
                url = (m.get("url") or "").strip()
                if not re.match(r"^(https://|git@|ssh://)\S+$", url):
                    raise ValueError(_t("geçersiz depo adresi"))
                ad = re.sub(r"[^\w.\-]", "", m.get("ad") or url.rstrip("/").rsplit("/", 1)[-1].removesuffix(".git"))
                hedef = guvenli_yol(KOK / ad)
                if hedef.exists():
                    raise ValueError(_t("{ad} klasörü zaten var", ad=ad))
                _sonuc(*await calistir(["git", "clone", url, str(hedef)], KOK, 900))
                return {"yol": str(hedef)}
            raise ValueError(_t("bilinmeyen işlem: {op}", op=op))

        # --- GitHub
        if op == "gh_durum":
            return await gh_durum()
        if op == "gh_repolar":
            kod, out, err = await calistir(["gh", "repo", "list", "--limit", "100", "--json",
                                            "nameWithOwner,description,url,sshUrl,updatedAt,isPrivate"], sure=60)
            if kod != 0:
                raise RuntimeError(err.strip() or _t("GitHub depoları alınamadı"))
            return {"repolar": json.loads(out or "[]")}
        if op == "gh_pr":
            cwd = guvenli_yol(m["cwd"])
            args = ["gh", "pr", "create", "--title", m.get("baslik") or "Atölye", "--body", m.get("govde") or ""]
            kod, out, err = await calistir(args, cwd, 120)
            if kod != 0:
                raise RuntimeError(err.strip() or out.strip())
            return {"url": out.strip().splitlines()[-1] if out.strip() else ""}
        if op == "gh_anahtar_ekle":
            if not SSH_ANAHTAR.with_suffix(".pub").exists():
                raise ValueError(_t("önce SSH anahtarı oluştur"))
            return _sonuc(*await calistir(["gh", "ssh-key", "add", str(SSH_ANAHTAR.with_suffix(".pub")),
                                            "--title", f"atolye-{socket.gethostname()}"], sure=60), "eklendi")

        # --- SSH
        if op == "ssh_durum":
            pub = SSH_ANAHTAR.with_suffix(".pub")
            return {"anahtar": pub.read_text().strip() if pub.exists() else None,
                    "ssh": bool(shutil.which("ssh")),
                    "sunucular": [{**{k: v for k, v in x.items() if not k.startswith("_")},
                                   "yol": "tailscale" if etkin(x).get("_ts") else "internet"}
                                  for x in self.sunucular().values()]}
        if op == "ssh_anahtar_olustur":
            if SSH_ANAHTAR.exists():
                raise ValueError(_t("anahtar zaten var"))
            return {"anahtar": await ssh_anahtari_hazirla()}
        if op == "sunucu_kaydet":
            ad = re.sub(r"[^\w.\-]", "", m.get("ad") or "")
            host = (m.get("host") or "").strip()
            if not ad or not re.match(r"^[\w.\-:\[\]]+$", host):
                raise ValueError(_t("ad ve sunucu adresi gerekli"))
            kullanici = (m.get("kullanici") or "").strip()
            if kullanici and not re.match(r"^[\w.\-]+$", kullanici):
                raise ValueError(_t("geçersiz kullanıcı adı"))
            hepsi = self.sunucular()
            eski_ad = m.get("eski_ad")
            onceki = dict(hepsi.get(eski_ad or ad) or {})
            if eski_ad and eski_ad != ad and eski_ad in hepsi:
                if ad in hepsi:
                    raise ValueError(_t("{ad} adında bir sunucu zaten var", ad=ad))
                hepsi.pop(eski_ad)
                for x in hepsi.values():  # üzerinden geçenler yeni adı izlesin
                    if x.get("uzerinden") == eski_ad:
                        x["uzerinden"] = ad
            uzerinden = (m.get("uzerinden") or "").strip() or None
            if uzerinden and uzerinden == eski_ad:  # kendi eski adı: yeniden adlandırılırken
                uzerinden = ad
            if uzerinden:
                if uzerinden == ad or uzerinden not in hepsi:
                    raise ValueError(_t("aradaki sunucu kayıtlı değil"))
                zincir, x = set(), uzerinden
                while x:  # aradaki sunucu (dolaylı da olsa) bunun üzerinden gidiyorsa döngü olur
                    if x == ad or x in zincir:
                        raise ValueError(_t("{uzerinden} zaten {ad} üzerinden bağlanıyor", uzerinden=uzerinden, ad=ad))
                    zincir.add(x)
                    x = hepsi.get(x, {}).get("uzerinden")
            hepsi[ad] = {"ad": ad, "host": host, "kullanici": kullanici or None,
                         "port": int(m.get("port") or 22), "klasor": (m.get("klasor") or "~").strip()}
            if onceki.get("kimlik") is False:
                hepsi[ad]["kimlik"] = False
            for k in ("tailscale", "tailscale_ip", "tailscale_port"):
                if onceki.get(k):
                    hepsi[ad][k] = onceki[k]
            if uzerinden:
                hepsi[ad]["uzerinden"] = uzerinden
            self.sunuculari_yaz(hepsi)
            return {"sunucu": hepsi[ad]}
        if op == "sunucu_anahtar_gonder":
            s = self.sunucular().get(m.get("ad"))
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            if not m.get("parola"):
                raise ValueError(_t("parola gerekli"))
            return await anahtar_gonder(s, str(m["parola"]))
        if op == "sunucu_listele":
            s = self.sunucular().get(m.get("ad"))
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            return await uzak_listele(s, m.get("yol") or s.get("klasor") or "~", m.get("yeni"))
        if op == "sunucu_sil":
            hepsi = self.sunucular()
            bagli = [x["ad"] for x in hepsi.values() if x.get("uzerinden") == m.get("ad")]
            if bagli:
                raise ValueError(_t("önce {bagli} kaydından \"üzerinden\" seçimini kaldır", bagli=', '.join(bagli)))
            hepsi.pop(m.get("ad"), None)
            self.sunuculari_yaz(hepsi)
            return {}
        if op == "sunucu_dene":
            s = self.sunucular().get(m.get("ad"))
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            if ts_hedef(s):
                await ts_yokla(s)
            kod, out, err, d = await sunucu_durumu(s)
            if kod != 0 or "ATOLYE_OK" not in out:
                raise await ssh_hatasi(s, err, _t("bağlanılamadı"))
            ts = d.get("tailscale") or {}
            if ts.get("bagli"):  # sunucu tailnet'te: adresi kayda yaz, yol kendiliğinden seçilsin
                await self.tailscale_kaydet(s["ad"], ts, ts.get("port"))
            return {"tamam": True, **d, "kimlik": s.get("kimlik") is not False,
                    "yol": "tailscale" if etkin(s).get("_ts") else "internet"}
        if op == "uzak_kopru_kaldir":
            s = self.sunucular().get(m.get("ad"))
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            # Bu sunucuya açık tüneller kapansın (köprü artık orada yok).
            for anahtar, t in list(getattr(self, "tuneller", {}).items()):
                if getattr(t, "s", {}).get("ad") == s["ad"]:
                    await t.kapat()
                    self.tuneller.pop(anahtar, None)
            return await uzak_kopru_kaldir(s)
        if op == "kimlik_durum":
            return self.kimlik_durumu()
        if op == "kimlik_ayarla":
            d = kimlik_oku()
            if "github" in m:
                d["github"] = bool(m["github"])
            if "claude" in m:
                t = str(m.get("claude") or "").strip()
                if t and not re.fullmatch(r"sk-ant-[A-Za-z0-9_\-]{20,}", t):
                    raise ValueError(_t("Claude anahtarı sk-ant- ile başlamalı (claude setup-token çıktısı)."))
                if t:
                    d["claude"] = t
                else:
                    d.pop("claude", None)
            if m.get("anahtar"):
                k = str(m["anahtar"])
                if k not in KIMLIK_ANAHTARLARI:
                    raise ValueError(_t("bilinmeyen anahtar"))
                v = str(m.get("deger") or "").strip()
                if "\n" in v or len(v) > 500:
                    raise ValueError(_t("geçersiz anahtar"))
                a = d.setdefault("anahtarlar", {})
                if v:
                    a[k] = v
                else:
                    a.pop(k, None)
            kimlik_yaz(d)
            return self.kimlik_durumu()
        if op == "sunucu_kimlik":
            hepsi = self.sunucular()
            s = hepsi.get(m.get("ad"))
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            if m.get("acik") is False:
                s["kimlik"] = False
            else:
                s.pop("kimlik", None)
            self.sunuculari_yaz(hepsi)
            return {"kimlik": s.get("kimlik") is not False}
        if op == "sunucu_kur":
            await self.sunucu_kur(m.get("ad") or "", list(m.get("ajanlar") or []), str(m.get("parola") or "") or None)
            return {}
        if op == "sunucu_tailscale":
            await self.sunucu_tailscale(m.get("ad") or "", str(m.get("parola") or "") or None)
            return {}
        if op == "kopru_tailscale":
            await self.sunucu_tailscale("", str(m.get("parola") or "") or None)
            return {}
        if op == "tailscale_durum":
            return await yerel_tailscale_durumu()
        if op == "uzak_portlar":
            return {"portlar": await self.uzak_portlar(m.get("sunucu") or "")}
        if op == "onizleme_bilgi":
            return await asyncio.to_thread(onizleme_bilgisi, str(m.get("yol") or ""))
        if op == "onizleme_tuneli_ac":
            return await self.onizleme_tuneli_ac(m.get("sunucu") or "", int(m.get("port") or 0))
        if op == "onizleme_tuneli_kapat":
            await self.onizleme_tuneli_kapat(m.get("sunucu") or "", int(m.get("port") or 0))
            return {}
        if op == "uzak_derle":
            return await self.uzak_derle(m.get("sunucu") or "", m.get("klasor") or "~", m.get("komut") or None)
        if op.startswith("kuyruk_") or op == "hasat_ayar":
            return await self.kuyruk_islem(op, m)
        if op == "bildirim_ayari":
            a = self.bildirim_ayari()
            return {"ayar": {k: v for k, v in a.items() if k != "anahtar"} | {"anahtar_var": bool(a.get("anahtar"))}}
        if op == "bildirim_ayarla":
            a = self.bildirim_ayari()
            for k in ("acik", "sunucu", "konu", "olaylar", "yalniz_kapaliyken"):
                if k in m:
                    a[k] = m[k]
            if m.get("anahtar") is not None:
                a["anahtar"] = m["anahtar"] or None
            if a.get("acik") and not a.get("konu"):
                a["konu"] = "atolye-" + secrets.token_urlsafe(18).replace("_", "").replace("-", "")[:24]
            self.bildirim_kaydet(a)
            return {"ayar": {k: v for k, v in a.items() if k != "anahtar"} | {"anahtar_var": bool(a.get("anahtar"))}}
        if op == "bildirim_dene":
            if not await self.bildir("Atölye", _t("Deneme bildirimi: bildirimler çalışıyor."), "bitti", zorla=True):
                raise RuntimeError(_t("bildirim gönderilemedi (sunucu ya da konu ayarını kontrol et)"))
            return {}
        if op == "tur_geri_al":
            return await self._oturum(m).tur_geri_al(int(m.get("tur_no") or 0), bool(m.get("ileri")))
        if op == "tur_listesi":
            return {"turlar": [{k: v for k, v in x.items() if k not in ("ust", "once", "sonra")} | {
                "geri_alindi": bool(x.get("yedek"))} for x in self._oturum(m).turlar()]}
        if op in ("canli_masaustu_kare", "canli_masaustu_girdi", "canli_masaustu_ac", "canli_masaustu_kapat"):
            return await self.canli_masaustu(op, m)
        if op == "masaustu_ajanlari":
            if TERMUX or WINDOWS or not sys.platform.startswith("linux"):
                return {"uygulamalar": []}
            return {"uygulamalar": await asyncio.to_thread(masaustu_ajanlari)}
        if op == "masaustu_ajani_ac":
            return await self.masaustu_ajani_ac(str(m.get("kimlik") or ""), bool(m.get("yeniden")))
        if op == "claude_oturumlari":
            if TERMUX:
                return {"oturumlar": []}
            alinan = {getattr(x, "kaynak_sid", None) for x in self.oturumlar.values()} | {
                x.sid for x in self.oturumlar.values()}
            liste = await asyncio.to_thread(claude_oturumlari, int(m.get("sinir") or 40))
            return {"oturumlar": [{**o, "atolyede": o["sid"] in alinan} for o in liste]}
        if op == "claude_oturumu_al":
            sid = str(m.get("sid") or "")
            if not re.fullmatch(r"[0-9a-fA-F-]{8,64}", sid):
                raise ValueError(_t("geçersiz oturum kimliği"))
            yol = next(iter(CLAUDE_PROJELERI.glob(f"*/{sid}.jsonl")), None)
            ozet = await asyncio.to_thread(claude_oturum_ozeti, yol) if yol else None
            if not ozet:
                raise ValueError(_t("Bu Claude sohbeti bulunamadı"))
            cwd = guvenli_yol(ozet["cwd"])
            if not cwd.is_dir():
                raise ValueError(_t("klasör yok"))
            anahtar = proje_anahtari(None, None, cwd)
            o = ClaudeOturum(self, {"id": uuid.uuid4().hex[:12], "ajan": "claude", "cwd": str(cwd), "sid": sid,
                                    "mod": m.get("mod") or self.proje_izni(anahtar).get("mod") or "otomatik",
                                    "baslik": kisa("↺ " + ozet["baslik"], 60), "catal": True,
                                    "olusturma": simdi(), "guncelleme": simdi()})
            o.kaynak_sid = sid
            iletiler = await asyncio.to_thread(claude_son_iletiler, yol)
            with open(EV / "kayit" / f"{o.id}.jsonl", "w", encoding="utf-8") as f:
                for rol, metin in iletiler:
                    olay = ({"ev": "kullanici", "metin": metin, "ekler": []} if rol == "kullanici"
                            else {"ev": "metin", "anahtar": uuid.uuid4().hex, "metin": metin})
                    f.write(json.dumps({"oturum": o.id, "zaman": ozet["guncelleme"], **olay}, ensure_ascii=False) + "\n")
                f.write(json.dumps({"oturum": o.id, "zaman": simdi(), "ev": "uyari", "bilgi": True, "metin": _t(
                    "Bilgisayardaki Claude sohbetinden alındı: Claude konuşmanın tamamını biliyor, kaldığı yerden "
                    "sürer. Kopya olarak açılır; masaüstündeki sohbet olduğu gibi kalır.")}, ensure_ascii=False) + "\n")
            if iletiler:
                o.son_metin = kisa(" ".join(iletiler[-1][1].split()), 240)
            self.oturumlar[o.id] = o
            self.oturumlari_kaydet()
            ozet_o = o.ozet()
            self.yayinla({"ev": "oturum", "oturum": o.id, "ozet": ozet_o, "yeni": True})
            return {"oturum": ozet_o}
        if op == "oturum_catalla":
            o = self._oturum(m)
            if not isinstance(o, ClaudeOturum) or isinstance(o, ClaudeYardimci) or o.incelenen or not o.sid:
                raise ValueError(_t("yalnız konuşması başlamış Claude oturumları çatallanabilir"))
            if o.durum == "calisiyor":
                raise RuntimeError(_t("ajan çalışıyor; tur bitince çatalla"))
            v = {k: x for k, x in o.veri().items() if k not in ("inceleyen", "raporlar", "son_cevap")}
            yeni = ClaudeOturum(self, {**v, "id": uuid.uuid4().hex[:12], "baslik": kisa(_t("Çatal · ") + o.baslik, 60),
                                       "olusturma": simdi(), "guncelleme": simdi()})
            yeni._catal = True
            # Sohbet geçmişi de kopyalanır: çatal açılınca konuşma aynı yerden görünür.
            try:
                eski = (EV / "kayit" / f"{o.id}.jsonl").read_text(encoding="utf-8").splitlines()
                with open(EV / "kayit" / f"{yeni.id}.jsonl", "w", encoding="utf-8") as f:
                    for satir in eski:
                        try:
                            j = json.loads(satir)
                        except ValueError:
                            continue
                        if j.get("oturum") == o.id:
                            j["oturum"] = yeni.id
                        f.write(json.dumps(j, ensure_ascii=False) + "\n")
            except OSError:
                pass
            self.oturumlar[yeni.id] = yeni
            self.oturumlari_kaydet()
            ozet = yeni.ozet()
            self.yayinla({"ev": "oturum", "oturum": yeni.id, "ozet": ozet, "yeni": True})
            return {"oturum": ozet}
        if op == "gorev_varsayilanlari":
            return {"varsayilanlar": self.gorev_varsayilanlari()}
        if op == "gorev_varsayilani":
            ajan = m.get("ajan") or ""
            if ajan not in SURUCULER:
                raise ValueError(_t("bilinmeyen ajan"))
            d = self.gorev_varsayilanlari()
            yeni = {k: (m.get(k) or "").strip() or None for k in ("model", "effort")}
            if any(yeni.values()):
                d[ajan] = yeni
            else:
                d.pop(ajan, None)
            EV.mkdir(parents=True, exist_ok=True)
            gecici = EV / "gorev-varsayilanlari.json.yeni"
            gecici.write_text(json.dumps(d, ensure_ascii=False, indent=1), encoding="utf-8")
            os.replace(gecici, EV / "gorev-varsayilanlari.json")
            return {"varsayilanlar": d}
        if op.startswith("opencode_"):
            g, eid = OPENCODE_GIRIS, str(m.get("entegrasyon") or "")
            cevap = m.get("cevap") if isinstance(m.get("cevap"), dict) else None
            if op == "opencode_entegrasyonlar":
                return {"entegrasyonlar": await g.entegrasyonlar()}
            if op == "opencode_anahtar":
                await g.anahtar(eid, str(m.get("anahtar") or ""), cevap)
                return {}
            if op == "opencode_giris_baslat":
                return await g.baslat(eid, str(m.get("yontem") or ""), cevap)
            if op == "opencode_giris_durum":
                return await g.durum(eid, str(m.get("deneme") or ""))
            if op == "opencode_giris_tamamla":
                await g.tamamla(eid, str(m.get("deneme") or ""), m.get("kod") or None)
                return {}
            if op == "opencode_giris_iptal":
                await g.iptal(eid, str(m.get("deneme") or ""))
                return {}
            raise ValueError(_t("bilinmeyen istek"))
        if op == "sunucu_kur_durum":
            return self.sunucu_kur_durum(m.get("ad") or "")
        if op == "sunucu_kur_iptal":
            self.sunucu_kur_iptal(m.get("ad") or "")
            return {}
        if op == "sunucu_giris_aktar":
            # Kaldırıldı: bir cihazın girişini öbürüne kopyalamak iki cihazın aynı anahtarı paylaşmasına,
            # birinde yeniden giriş yapılınca ötekinin girişinin iptaline yol açıyordu.
            raise ValueError(_t("Giriş aktarma kaldırıldı; sunucuda kendi girişini yap."))
        if op == "sunucu_anahtar_guven":
            s = self.sunucular().get(m.get("ad"))
            if not s:
                raise ValueError(_t("sunucu bulunamadı"))
            if not str(m.get("parmak") or "").startswith("SHA256:"):
                raise ValueError(_t("parmak izi gerekli"))
            return await anahtara_guven(s, str(m["parmak"]))
        if op == "dil":
            dil_ayarla(m.get("dil"))
            return {}
        if op == "yukle":
            o = self._oturum(m)
            hedef_klasor = o.cwd / ".atolye" / "ekler"
            hedef_klasor.mkdir(parents=True, exist_ok=True)
            ad = re.sub(r"[^\w.\-]", "_", m.get("ad") or "ek")
            hedef = hedef_klasor / f"{int(simdi())}_{ad}"
            hedef.write_bytes(base64.b64decode(m["veri"]))
            return {"yol": str(hedef)}
        raise ValueError(_t("bilinmeyen işlem: {op}", op=op))

    def _oturum(self, m) -> Oturum:
        o = self.oturumlar.get(m.get("oturum"))
        if not o:
            raise ValueError(_t("oturum bulunamadı"))
        return o

    # --- bağlantı

    async def baglanti(self, ws):
        try:
            ilk = json.loads(await asyncio.wait_for(ws.recv(), 10))
        except (asyncio.TimeoutError, ValueError, ConnectionClosed):
            return
        uzak = (ws.remote_address or ("",))[0]
        if tailnet_adresi(uzak):
            # Tailscale'den doğrudan: yalnız bu makinenin sahibinin cihazları; anahtarı olmayan ts_esles ile alır.
            if not await self.ts_ayni_hesap(uzak):
                await ws.send(json.dumps({"no": ilk.get("no"), "hata": _t("Bu cihaz makinenin Tailscale hesabında değil")}))
                await ws.close(4403, "tailscale")
                return
            if ilk.get("op") == "ts_esles":
                await ws.send(json.dumps({"no": ilk.get("no"), "sonuc": {
                    "token": self.token, "surum": SURUM, "makine": socket.gethostname(), "port": self.port}}))
                await ws.close()
                return
        dis = None
        if ilk.get("op") == "hello" and not secrets.compare_digest(str(ilk.get("token", "")), self.token):
            dis = self.dis_istemci_bul(str(ilk.get("token", "")))
            if dis:
                await self.dis_baglanti(ws, ilk, dis)
                return
        if ilk.get("op") == "izin_iste":
            await self.uygulama_izni_iste(ws, ilk)
            return
        if ilk.get("op") != "hello" or not secrets.compare_digest(str(ilk.get("token", "")), self.token):
            await ws.send(json.dumps({"no": ilk.get("no"), "hata": "yetkisiz", "kod": "izin_yok"}))
            await ws.close(4401, "yetkisiz")
            return
        if ilk.get("abone") is False and isinstance(ilk.get("adb_kanal"), dict) and not TERMUX:
            await self.adb_kanali_sun(ws, ilk)
            return
        if ilk.get("abone") is False:
            # Köprünün kendi yardımcıları (ekran, yan oturum, onay MCP'leri): yalnız istek-yanıt. Olay yayınına
            # katılmaz; "uygulama açık" sayılmaz (bildirimler susmasın).
            try:
                await ws.send(json.dumps({"no": ilk.get("no"), "sonuc": {"surum": SURUM}}))
                async for ham in ws:
                    try:
                        m = json.loads(ham)
                    except ValueError:
                        continue
                    asyncio.create_task(self._yanitla(ws, m))
            except ConnectionClosed:
                pass
            return
        # Kilit tutulurken yeni olaylar bekler: önce selam, sonra kaçanlar,
        # sonra canlı olaylar, sırası bozulmadan.
        dil_ayarla(ilk.get("dil"))  # son bağlanan istemcinin dili geçerli
        kilit = self._kilitler[ws] = asyncio.Lock()
        async with kilit:
            kacan = self.kacanlar(ilk.get("kimlik"), ilk.get("son"))
            self.istemciler.add(ws)
            if not getattr(self, "_kota_dongusu", None) or self._kota_dongusu.done():
                self._kota_dongusu = asyncio.create_task(self._kotalari_izle())
            if (TERMUX and "ekran" in (ilk.get("cihaz") or [])) or (not TERMUX and "telefon" in (ilk.get("cihaz") or [])):
                ANDROID_EKRAN[ws] = time.monotonic()
                if not TERMUX and not TELEFON_AJAN_DOSYASI.exists():
                    with contextlib.suppress(OSError):
                        EV.mkdir(parents=True, exist_ok=True)
                        TELEFON_AJAN_DOSYASI.touch()
            try:
                await ws.send(json.dumps({"no": ilk.get("no"), "sonuc": {
                    "surum": SURUM, "kimlik": self.kimlik, "sira": self.sira,
                    "devam": kacan is not None, "onizleme": self.onizleme,
                    "onaylar": [v for k, v in self.acik_onaylar.items()
                                if not getattr(self.oturumlar.get(k[0]), "istemci", None)],
                }}, ensure_ascii=False))
                for v in kacan or []:
                    await ws.send(v)
            except ConnectionClosed:
                self.istemciler.discard(ws)
                self._kilitler.pop(ws, None)
                ANDROID_EKRAN.pop(ws, None)
                return
        try:
            async for ham in ws:
                try:
                    m = json.loads(ham)
                except ValueError:
                    continue
                asyncio.create_task(self._yanitla(ws, m))
        except ConnectionClosed:
            pass
        finally:
            self.istemciler.discard(ws)
            self._kilitler.pop(ws, None)
            ANDROID_EKRAN.pop(ws, None)

    async def cihaz_istegi(self, islem: str, arg: dict, sure: float = 30) -> dict:
        """Telefondaki Atölye uygulamasına iş (telefon kontrolü): olay olarak gider, uygulama "cihaz_yanit"
        ile döner."""
        if not ANDROID_EKRAN:
            raise RuntimeError(_t("Atölye uygulaması bu telefonda açık değil"))
        ws = max(ANDROID_EKRAN, key=ANDROID_EKRAN.get)
        rid = uuid.uuid4().hex[:12]
        f = asyncio.get_running_loop().create_future()
        self._cihaz_bekleyen[rid] = f
        try:
            async with self._kilitler.get(ws) or asyncio.Lock():
                await ws.send(json.dumps({"ev": "cihaz_istek", "rid": rid, "islem": islem, "arg": arg},
                                         ensure_ascii=False))
            y = await asyncio.wait_for(f, sure)
        except asyncio.TimeoutError:
            raise RuntimeError(_t("Telefon yanıt vermedi"))
        except ConnectionClosed:
            raise RuntimeError(_t("Atölye uygulamasıyla bağlantı koptu"))
        finally:
            self._cihaz_bekleyen.pop(rid, None)
        if y.get("hata"):
            raise RuntimeError(str(y["hata"]))
        return y.get("sonuc") if isinstance(y.get("sonuc"), dict) else {"sonuc": y.get("sonuc")}

    # --- yan oturumlar: bir oturumun ajanı (oturumlar MCP'siyle) başka bir oturum açar; o bitince ana oturuma
    # rapor gider. Ana oturum o an çalışıyorsa rapor bekler, turu bitince iletilir.

    async def tur_bitti(self, o: "Oturum", olay: dict):
        try:
            await asyncio.to_thread(self.hafiza_calisma, o)
        except Exception as e:
            print(f"hafıza yazılamadı: {e}", file=sys.stderr, flush=True)
        try:
            if o.incelenen:
                await self.inceleme_bitti(o, olay)
                return
            if self.plan_turu_mu(o, olay):
                await self.plan_turu(o)
            elif o.inceleme_acik() or o._inc_once is not None:
                await self.tur_incele(o, olay)
            if o.ana_oturum:
                ana = self.oturumlar.get(o.ana_oturum)
                if ana is not None:
                    durum = _t("hata verdi: ") + str(olay["hata"]) if olay.get("hata") else _t("bitti")
                    if o.onaylar:
                        durum += _t(" (onay bekleyen adımı var)")
                    ana.raporlar.append(
                        _t("[Yan oturum raporu] «{baslik}» ({ajan}, kimlik {id}) {durum}.\n\nSon yanıtı:\n{son_cevap}", baslik=o.baslik, ajan=o.ajan, id=o.id, durum=durum, son_cevap=o.son_cevap or _t('(yanıt yok)')))
                    self.oturumlari_kaydet()
                    await self.raporlari_ilet(ana)
            elif o.raporlar:
                await self.raporlari_ilet(o)
        except Exception as e:
            print(f"rapor iletilemedi: {e}", file=sys.stderr, flush=True)

    async def raporlari_ilet(self, ana: "Oturum"):
        await asyncio.sleep(0.5)  # turun kendi bitişi tamamlansın
        if ana.durum == "calisiyor" or not ana.raporlar or ana.id not in self.oturumlar:
            return
        # Raporlar ancak gönderim kabul edilince kuyruktan düşer; hata verirse kalır, ana oturumun bir sonraki
        # turu bitince yeniden denenir. Bu arada gelen yeni raporlar da korunur.
        giden = list(ana.raporlar)
        metin = "\n\n---\n\n".join(giden)
        await self.istek(None, {"op": "gonder", "oturum": ana.id, "metin": metin})
        ana.raporlar = ana.raporlar[len(giden):]
        self.oturumlari_kaydet()

    # --- çapraz inceleme: oturumun ajanı dosya değiştiren bir turu bitirince başka bir ajan (gizli, yalnız
    # okuyan bir oturum) o turun farkını inceler. "oto" biçiminde önemli bulgular yazana geri gider ve düzeltme
    # turu yeniden incelenir; ONAY ya da tur sınırında durur. "rapor" biçiminde yalnız kart çıkar.

    # --- plan akışı: plan kipinde biten turun planı karta çıkar ("plan" olayı). İncelemede "plan" seçiliyse
    # önce inceleyen planı eleştirir (en çok 5 dayanaklı itiraz, tek tur), itirazlar yazana gider, yazan planı
    # günceller; kart güncel planla çıkar.

    def plan_turu_mu(self, o: "Oturum", olay: dict) -> bool:
        return (o.mod == "plan" and plan_akisi_acik() and not olay.get("hata") and not o._inc_durdu
                and not (o.yanki or o.istemci or o.incelenen or o.ana_oturum))

    def plan_karti(self, o: "Oturum", metin: str):
        o.yay({"ev": "plan", "metin": kisa(metin, 30000), "kaynak": "arac" if o.son_plan else "metin",
               "id": uuid.uuid4().hex[:10]})

    async def plan_turu(self, o: "Oturum"):
        metin = (o.son_plan or o.son_cevap or "").strip()
        o._inc_once = None  # plan turunda kod incelemesi yok
        bekleyen, o._inc_bekleyen = o._inc_bekleyen, None
        if bekleyen:  # inceleme itirazlarıyla güncellenen plan
            o.yay({"ev": "inceleme", "durum": "bitti", "karar": "plan", "acik": bekleyen.get("acik", 0),
                   "notlar": bekleyen.get("notlar", 0), "ajan": bekleyen.get("ajan"),
                   "model": bekleyen.get("model"), "sayi": bekleyen.get("sayi"), "ust": bekleyen.get("ust")})
        if not metin:
            return
        i = o.inceleme or {}
        if not bekleyen and i.get("plan") and o.inceleme_acik() and o._inc_sayac == 0:
            o._plan_bekleyen = metin
            await self.inceleme_baslat(o, {"plan": metin, "istek": o._inc_istek, "yanit": metin, "dosyalar": []},
                                       {**i, "tur": 1})
            if o._plan_bekleyen is not None and o._inc_sayac == 0:  # inceleme başlayamadı
                o._plan_bekleyen = None
                self.plan_karti(o, metin)
            return
        self.plan_karti(o, metin)

    def plan_kaydet(self, o: "Oturum", metin: str) -> str:
        if o.sunucu:
            raise ValueError(_t("uzak sunucudaki oturumun planı buradan kaydedilemez"))
        metin = (metin or "").strip()
        if not metin:
            raise ValueError(_t("plan boş"))
        hedef = o.cwd / PLAN_DOSYASI
        hedef.parent.mkdir(parents=True, exist_ok=True)
        if hedef.exists():  # eski plan silinmez, planlar/ altına taşınır
            arsiv = hedef.parent / "planlar"
            arsiv.mkdir(exist_ok=True)
            hedef.replace(arsiv / time.strftime("plan-%Y%m%d-%H%M%S.md", time.localtime(hedef.stat().st_mtime)))
        bas = _t("# Plan\n\n> {zaman} · {ajan} · «{baslik}» sohbetinden\n", zaman=time.strftime("%Y-%m-%d %H:%M"),
                 ajan=ajanin_adi(o.ajan), baslik=o.baslik)
        if o._inc_istek:
            bas += _t("> İstek: {istek}\n", istek=" ".join(kisa(o._inc_istek, 400).split()))
        hedef.write_text(bas + "\n" + metin + "\n", encoding="utf-8")
        return str(PLAN_DOSYASI)

    async def plan_uygula(self, o: "Oturum"):
        if o.durum == "calisiyor":
            raise RuntimeError(_t("ajan çalışıyor; tur bitince uygula"))
        mod = o.plan_oncesi if o.plan_oncesi and o.plan_oncesi != "plan" else "otomatik"
        await self.istek(None, {"op": "mod", "oturum": o.id, "mod": mod})
        await self.istek(None, {"op": "gonder", "oturum": o.id, "metin": _t(
            "Plan onaylandı. Şimdi planı uygula. Plandan ayrılman gerekirse önce nedenini kısaca yaz.")})

    async def tur_incele(self, o: "Oturum", olay: dict):
        son_arac = o._inc_arac_son
        if son_arac is not None:
            # Ajan incelemeyi bu turda kendisi yürüttü: dışarıdan yeniden inceleme yok, yalnız sonuç satırı.
            o._inc_once, o._inc_arac_son = None, None
            karar = ("onay" if son_arac["karar"] == "onay" else
                     "sinir" if (son_arac.get("sayi") or 0) >= (son_arac.get("ust") or 3) else "itiraz")
            o.yay({"ev": "inceleme", "durum": "bitti", "karar": karar,
                   "acik": 0 if karar == "onay" else son_arac["acik"], "notlar": son_arac["notlar"],
                   "ajan": son_arac["ajan"], "model": son_arac["model"], "sayi": son_arac["sayi"],
                   "ust": son_arac["ust"]})
            return
        once_g, o._inc_once = o._inc_once, None
        once = await once_g if once_g is not None else None
        dosyalar = sorted(goreli(y, o.cwd) for y in o.bildirilen)
        bekleyen, o._inc_bekleyen = o._inc_bekleyen, None

        def kapat(karar: str):
            # Düzeltme turu incelemeye gitmeden bitti: döngünün sonucu yine görünsün.
            if bekleyen:
                o.yay({"ev": "inceleme", "durum": "bitti", "karar": karar, "acik": bekleyen.get("acik", 0),
                       "notlar": bekleyen.get("notlar", 0), "ajan": bekleyen.get("ajan"),
                       "model": bekleyen.get("model"), "sayi": bekleyen.get("sayi"), "ust": bekleyen.get("ust")})
        if olay.get("hata") or o._inc_durdu:
            kapat("durdu")
            return
        fark = ""
        if once:
            sonra = await git_agaci(o.cwd)
            if sonra and sonra[1] != once[1]:
                _, fark, _ = await calistir(["git", "diff", "-M", "--no-color", once[1], sonra[1]], once[0], 60)
                _, isimler, _ = await calistir(["git", "diff", "--name-only", once[1], sonra[1]], once[0], 30)
                dosyalar = [x for x in isimler.splitlines() if x.strip()] or dosyalar
            elif sonra:
                fark, dosyalar = "", []
        if not fark.strip():
            # Ajan oturum klasörünün dışında (başka bir depoda) çalışmış ya da bu turda yalnız commit etmiş
            # olabilir: bu turun ve geçmişte dokunduğu depolarda bu turdan beri yapılan commit'lere bak.
            yollar = set(o.bildirilen) | gecmisten_degisiklik(o)[0]
            if yollar:
                dis_fark, dis_dosyalar = await tur_farki(o, yollar=yollar)
                if dis_fark.strip():
                    fark, dosyalar = dis_fark, dis_dosyalar
        if not fark.strip() and not dosyalar:
            kapat("itiraz")  # yazan ajan bulguya katılmadı ya da değişiklik gerekmedi
            return  # bu turda dosya değişmedi: inceleme yok
        o._inc_son = {"fark": fark, "dosyalar": dosyalar, "istek": o._inc_istek, "yanit": o.son_cevap}
        if not o.inceleme_acik():
            kapat("kapandi")
            return
        ust = int((o.inceleme or {}).get("tur") or 3)
        if o._inc_sayac >= ust:
            kapat("sinir")
            return
        await self.inceleme_baslat(o, o._inc_son, dict(o.inceleme or {}))

    async def inceleme_baslat(self, o: "Oturum", son: dict, ayar: dict, elle: bool = False):
        ajan = ayar.get("ajan") if ayar.get("ajan") in SURUCULER else ("codex" if o.ajan == "claude" else "claude")
        r = self.oturumlar.get(o.inceleyen or "")
        if r is not None and (r.ajan != ajan or r.durum == "calisiyor"):
            if r.durum == "calisiyor":
                o.yay({"ev": "uyari", "metin": _t("Önceki inceleme sürüyor; bu tur incelenmedi."), "bilgi": True})
                return
            await r.kapat()
            self.oturumlar.pop(r.id, None)
            r = None
        if r is None:
            r = SURUCULER[ajan](self, {"id": uuid.uuid4().hex[:12], "ajan": ajan, "cwd": str(o.cwd),
                                       "mod": "inceleme", "model": ayar.get("model") or None,
                                       "effort": ayar.get("effort") or None,
                                       "baslik": kisa(_t("İnceleme · ") + o.baslik, 60), "incelenen": o.id})
            self.oturumlar[r.id] = r
            o.inceleyen = r.id
        elif (r.model, r.effort) != (ayar.get("model") or None, ayar.get("effort") or None):
            r.model, r.effort = ayar.get("model") or None, ayar.get("effort") or None
            await r.kapat()
        o._inc_sayac += 1
        ust = int(ayar.get("tur") or 3)
        r._inc_ayar = {**ayar, "ajan": ajan, "elle": elle, "sayi": o._inc_sayac, "ust": ust}
        self.oturumlari_kaydet()
        o.yay({"ev": "inceleme", "durum": "basladi", "ajan": ajan, "model": r.model, "sayi": o._inc_sayac,
               "ust": ust, "elle": elle, "dosyalar": [str(d) for d in (son.get("dosyalar") or [])[:60]],
               **({"degerlendirme": kisa(son["degerlendirme"], 4000)} if son.get("degerlendirme") else {})})
        r._inc_ayar["plan"] = bool(son.get("plan"))  # kod incelemesi, ayarda plan açık olsa da plan sayılmaz
        if son.get("plan"):
            parcalar = [
                _t("[Atölye plan incelemesi]"),
                _t("Başka bir ajan ({ajan}) bu projede bir isteği uygulamak için plan yazdı; henüz kod "
                   "değiştirilmedi. Sen plan eleştirmenisin: hiçbir dosyayı değiştirme. Kodun tamamını taramaya "
                   "kalkma; yalnız planın andığı ya da planın doğruluğu için gereken dosyaları oku.",
                   ajan=ajanin_adi(o.ajan)),
                _t("Kullanıcının isteği:\n") + kisa(son.get("istek") or _t("(bilinmiyor)"), 4000),
                _t("Plan:\n") + kisa(son["plan"], 30000),
                _t("Yalnız planı yanlış ya da eksik kılan şeyleri bildir: koda uymayan varsayım, atlanmış adım ya da "
                   "dosya, isteğe uymayan yön, veri kaybı ya da güvenlik riski, test edilmeyecek kritik yol. Zevk, "
                   "üslup ve \"şöyle de olabilir\" önerileri bulgu değildir. En çok 5 önemli bulgu yaz; her biri "
                   "kodda bir dosyaya (dosya:satır) ya da planın belirli bir adımına dayansın. Plan sağlamsa ONAY "
                   "ver.\n\nYanıtını TAM bu biçimde ver (başka giriş cümlesi yazma):\n"
                   "KARAR: ONAY   (önemli bulgu yoksa)  ya da  KARAR: DÜZELT\n"
                   "ÖZET: tek cümlelik genel değerlendirme\n"
                   "- [ÖNEMLİ] dosya:satır | kısa başlık\n"
                   "  Ayrıntı: plan böyle uygulanırsa ne olur.\n"
                   "- [NOT] dosya:satır | küçük öneri\n"
                   "  Ayrıntı: kısa açıklama."),
            ]
            await self.istek(None, {"op": "gonder", "oturum": r.id, "metin": "\n\n".join(parcalar), "_ic": True})
            return
        fark = son.get("fark") or ""
        kesildi = len(fark) > INCELEME_FARK_SINIRI
        parcalar = [
            _t("[Atölye kod incelemesi — {_inc_sayac}. inceleme]", _inc_sayac=o._inc_sayac),
            _t("Başka bir ajan ({ajan}) bu projede bir istek üzerine kod değiştirdi. Sen kod incelemecisisin: "
               "hiçbir dosyayı değiştirme, yalnız oku. Gerekirse dosyaları aç, okuma komutları çalıştır (test "
               "çalıştırmak serbest ama dosya yazan her adım reddedilir).", ajan=ajanin_adi(o.ajan)),
            _t("Kullanıcının isteği:\n") + (kisa(son.get("istek") or _t("(bilinmiyor)"), 4000)),
            _t("Ajanın son yanıtı:\n") + (kisa(son.get("yanit") or _t("(yok)"), 3000)),
        ]
        if son.get("degerlendirme"):
            parcalar.append(
                _t("Yazan ajanın önceki bulgularına yanıtı (her bulguyu doğrulayıp ne yaptığı ya da neden katılmadığı):\n")
                + kisa(son["degerlendirme"], 4000) + _t("\n\nİtirazı haklıysa o bulguyu yeniden yazma. Haklı değilse "
                "bulguyu koru ve başlığın sonuna kısaca neden haklı olmadığını ekle. Düzeltildiğini söylediği "
                "bulguların gerçekten düzeldiğini koddan doğrula."))
        if fark.strip():
            parcalar.append(_t("Bu turdaki değişiklik (git diff)") + (_t(" — çok uzun olduğu için kesildi, gerisini "
                            "dosyalardan oku") if kesildi else "") + ":\n```diff\n" + fark[:INCELEME_FARK_SINIRI]
                            + "\n```")
        else:
            parcalar.append(_t("Proje git deposu değil; bu turda değişen dosyalar (kendin oku):\n")
                            + "\n".join("- " + d for d in (son.get("dosyalar") or [])[:200]))
        parcalar.append(
            _t("Yalnız gerçek sorunları bildir: hata, eksik iş, isteğe uymayan davranış, güvenlik ve veri kaybı. "
            "Zevk ve stil tercihleri bulgu değildir. Her önemli bulguda dosya:satır ve hangi durumda neyin yanlış "
            "olacağını yaz. Önceki incelemelerde söyleyip düzeltilenleri tekrarlama.\n\n"
            "Yanıtını TAM bu biçimde ver (başka giriş cümlesi yazma). Başlık en çok 10 kelime; ayrıntı en çok iki "
            "kısa cümle: hangi durumda ne olur. En önemli bulgu en üstte; aynı kökten gelenleri birleştir:\n"
            "KARAR: ONAY   (önemli bulgu yoksa)  ya da  KARAR: DÜZELT\n"
            "ÖZET: tek cümlelik genel değerlendirme\n"
            "- [ÖNEMLİ] dosya:satır | kısa başlık\n"
            "  Ayrıntı: hangi durumda neyin yanlış olacağı.\n"
            "- [NOT] dosya:satır | küçük öneri (düzeltilmesi şart değil)\n"
            "  Ayrıntı: kısa açıklama."))
        await self.istek(None, {"op": "gonder", "oturum": r.id, "metin": "\n\n".join(parcalar), "_ic": True})

    async def inceleme_bitti(self, r: "Oturum", olay: dict):
        o = self.oturumlar.get(r.incelenen or "")
        ayar = getattr(r, "_inc_ayar", None) or {}
        if o is None:
            return
        temel = {"ev": "inceleme", "ajan": r.ajan, "model": r.model, "sayi": ayar.get("sayi"),
                 "ust": ayar.get("ust"), "inceleyen": r.id, **({"plan": True} if ayar.get("plan") else {})}
        if olay.get("hata"):
            o.yay({**temel, "durum": "hata", "hata": str(olay["hata"])})
            if ayar.get("plan") and o._plan_bekleyen:
                metin, o._plan_bekleyen = o._plan_bekleyen, None
                self.plan_karti(o, metin)
            g = getattr(o, "_inc_arac", None)
            if g is not None and not g.done():
                g.set_exception(RuntimeError(_t("inceleme yapılamadı: {hata}", hata=olay['hata'])))
            return
        yapili = yapili_rapor(getattr(r, "yapili", None))
        rapor = yapili or inceleme_raporu(r.son_cevap)
        if yapili and not (r.son_cevap or "").strip():
            r.son_cevap = rapor_metni(rapor)
        if rapor["karar"] is None:
            neden = _t("inceleyen geçerli bir karar vermedi") + (
                f": {kisa(r.son_cevap.strip(), 300)}" if (r.son_cevap or "").strip() else _t(" (boş yanıt)"))
            await self.inceleme_bitti(r, {"hata": neden})
            return
        o.yay({**temel, "durum": "rapor", **rapor, "metin": kisa(r.son_cevap, 8000)})
        onemli = [b for b in rapor["bulgular"] if b["onem"] == "onemli"]
        # Son rapor yazanın oturumunda kalır: "düzelttir" düğmesi sonradan iletebilsin.
        o._inc_son_rapor = {"rapor": rapor, "ajan": r.ajan, "model": r.model, "sayi": ayar.get("sayi"),
                            "ust": ayar.get("ust"), "iletildi": False, "plan": bool(ayar.get("plan"))}
        if ayar.get("plan"):
            oto = ayar.get("bicim", "oto") == "oto"
            if rapor["karar"] == "duzelt" and onemli and oto and o.durum != "calisiyor":
                o._plan_bekleyen = None
                await self.inceleme_ilet(o)  # yazan planı günceller; güncel plan kartla gelir
                return
            o.yay({**temel, "durum": "bitti", "karar": rapor["karar"] if oto or rapor["karar"] == "onay" else "rapor",
                   "acik": len(onemli) if rapor["karar"] == "duzelt" else 0,
                   "notlar": sum(1 for b in rapor["bulgular"] if b["onem"] == "not")})
            metin, o._plan_bekleyen = o._plan_bekleyen, None
            if metin:
                self.plan_karti(o, metin)
            return
        g = getattr(o, "_inc_arac", None)
        if g is not None and not g.done():
            # Yazan ajan kendisi istedi: rapor aracının sonucu olarak döner (o.yay ile kart da güncellendi).
            o._inc_son_rapor["iletildi"] = True
            o._inc_arac_son = {"karar": rapor["karar"], "ajan": r.ajan, "model": r.model, "sayi": ayar.get("sayi"),
                               "ust": ayar.get("ust"),
                               "acik": sum(1 for b in rapor["bulgular"] if b["onem"] == "onemli"),
                               "notlar": sum(1 for b in rapor["bulgular"] if b["onem"] == "not")}
            o.yay({"ev": "inceleme", "durum": "iletildi", "ajan": r.ajan})
            g.set_result(rapor)
            return
        # Elle başlatılan da döngüye girer: biçim "oto" ise bulgular yazana kendiliğinden gider.
        oto = ayar.get("bicim", "oto") == "oto"
        if rapor["karar"] == "duzelt" and onemli and oto and o._inc_sayac < int(ayar.get("ust") or 3):
            if o.durum == "calisiyor":
                o.yay({"ev": "uyari", "metin": _t("İnceleme bulguları geldi ama ajan çalışıyor; kartındaki "
                       "düğmeyle sonra iletebilirsin."), "bilgi": True})
            else:
                await self.inceleme_ilet(o)
            return
        acik = len(onemli) if rapor["karar"] == "duzelt" else 0
        karar = rapor["karar"] if oto or rapor["karar"] == "onay" else "rapor"
        o.yay({**temel, "durum": "bitti", "karar": karar, "acik": acik,
               "notlar": sum(1 for b in rapor["bulgular"] if b["onem"] == "not")})

    async def arac_incelet(self, o: "Oturum", ozet: str, degerlendirme: str = "") -> dict:
        """Yazan ajanın "incelet" aracı: bu turun farkını inceleyene verir, raporu bekler ve aracın sonucu
        olarak döndürür. Ajan bulguları aynı turda düzeltip yeniden isteyebilir; kart ve şehir ilerlemeyi gösterir."""
        if not o.inceleme_acik():
            raise ValueError(_t("Bu sohbette çapraz inceleme kapalı; kullanıcı açmadıkça incelet çağırma."))
        ayar = dict(o.inceleme or {})
        ust = int(ayar.get("tur") or 3)
        if o._inc_sayac >= ust:
            return {"karar": "sinir", "metin": _t("İnceleme sınırına gelindi ({ust}). Düzeltemediğin bulguları kullanıcıya açıkça bildir ve turu bitir.", ust=ust)}
        r = self.oturumlar.get(o.inceleyen or "")
        if r is not None and r.durum == "calisiyor":
            raise RuntimeError(_t("Önceki inceleme sürüyor; birazdan yeniden dene."))
        once_g = o._inc_once
        once = await once_g if once_g is not None else None
        fark, dosyalar = "", sorted(goreli(y, o.cwd) for y in o.bildirilen)
        if once:
            sonra = await git_agaci(o.cwd)
            if sonra and sonra[1] != once[1]:
                _, fark, _ = await calistir(["git", "diff", "-M", "--no-color", once[1], sonra[1]], once[0], 60)
                _, isimler, _ = await calistir(["git", "diff", "--name-only", once[1], sonra[1]], once[0], 30)
                dosyalar = [x for x in isimler.splitlines() if x.strip()] or dosyalar
        if not fark.strip():
            dis_fark, dis_dosyalar = await tur_farki(o, yollar=set(o.bildirilen) | gecmisten_degisiklik(o)[0])
            if dis_fark.strip():
                fark, dosyalar = dis_fark, dis_dosyalar
        if not fark.strip() and not dosyalar:
            return {"karar": "degisiklik_yok", "metin": _t("Bu turda incelenecek değişiklik bulunamadı.")}
        son = {"fark": fark, "dosyalar": dosyalar, "istek": o._inc_istek,
               "yanit": ozet or o.son_cevap, "degerlendirme": degerlendirme.strip()}
        o._inc_son = son
        gelecek = asyncio.get_running_loop().create_future()
        o._inc_arac = gelecek
        await self.inceleme_baslat(o, son, {**ayar, "bicim": "oto"})
        try:
            rapor = await asyncio.wait_for(asyncio.shield(gelecek), 540)
        except asyncio.TimeoutError:
            o._inc_arac = None  # sonuç gelince kart görünür; ajana mesaj olarak gitmez
            return {"karar": "suruyor", "metin": _t("İnceleme 9 dakikada bitmedi; sonucu kullanıcı kartta görecek. "
                                                 "Turu bitirip durumu kullanıcıya bildir.")}
        finally:
            if o._inc_arac is gelecek and gelecek.done():
                o._inc_arac = None
        sayi = o._inc_sayac
        satirlar = [f"KARAR: {'ONAY' if rapor['karar'] == 'onay' else 'DÜZELT'} ({sayi}/{ust}. inceleme)"]
        if rapor.get("ozet"):
            satirlar.append(f"ÖZET: {rapor['ozet']}")
        for b in rapor["bulgular"]:
            yer = f"{b['dosya']}:{b['satir']}" if b.get("dosya") and b.get("satir") else (b.get("dosya") or "")
            satirlar.append(f"- [{'ÖNEMLİ' if b['onem'] == 'onemli' else 'NOT'}] {yer + ' | ' if yer else ''}"
                            f"{b.get('baslik') or b.get('metin')}" + (f"\n  {b['ayrinti']}" if b.get("ayrinti") else ""))
        if rapor["karar"] != "onay":
            satirlar.append(_t("Bulgulara körü körüne uyma: inceleyen yanılabilir. Her bulguyu kodu okuyarak doğrula ve geçerli, kısmen geçerli ya da geçersiz diye karar ver. Yalnız geçerli olanları düzelt; geçersiz bulduğunu değiştirme. Sonra yeniden incelet çağır; degerlendirme alanına her bulgu "
                            "için ne yaptığını ya da neden katılmadığını yaz.")
                            if sayi < ust else
                            _t("Bu son incelemeydi. Bulgulara körü körüne uyma: inceleyen yanılabilir. Her bulguyu kodu okuyarak doğrula ve geçerli, kısmen geçerli ya da geçersiz diye karar ver. Yalnız geçerli olanları düzelt; geçersiz bulduğunu değiştirme. Yeniden incelet çağırma; düzeltmediğin ve anlaşamadığın "
                            "bulguları iki tarafın gerekçesiyle kullanıcıya bildir."))
        return {"karar": rapor["karar"], "metin": "\n".join(satirlar)}

    async def inceleme_ilet(self, o: "Oturum", notlar: bool = False):
        """Son incelemenin bulgularını yazan ajana gönderir (otomatik döngü ya da kartın "düzelttir" düğmesi).
        Düzeltme turu, oturumda inceleme açıksa yeniden incelenir."""
        son = getattr(o, "_inc_son_rapor", None)
        if not son:
            # Köprü yeniden başladıysa: kayıtlı geçmişteki son rapor (sonrasında iletilmemişse).
            for e in reversed(o.k.gecmis(o.id, 3000)):
                if e.get("ev") == "kullanici" and e.get("inceleme"):
                    break  # son rapor zaten iletilmiş
                if e.get("ev") == "inceleme" and e.get("durum") == "iletildi":
                    break
                if e.get("ev") == "inceleme" and e.get("durum") == "rapor":
                    bulgular = [b if b.get("baslik") else _bulgu(b.get("onem") or "not", b.get("metin") or "", [])
                                for b in (e.get("bulgular") or []) if isinstance(b, dict)]
                    son = {"rapor": {"karar": e.get("karar") or "duzelt", "ozet": e.get("ozet") or "",
                                     "bulgular": bulgular},
                           "ajan": e.get("ajan") or "codex", "model": e.get("model"), "sayi": e.get("sayi"),
                           "ust": e.get("ust"), "iletildi": False}
                    o._inc_son_rapor = son
                    break
        if not son:
            raise ValueError(_t("iletilecek inceleme raporu yok"))
        if son.get("iletildi"):
            raise ValueError(_t("bu rapor zaten iletildi"))
        if o.durum == "calisiyor":
            raise RuntimeError(_t("ajan çalışıyor; tur bitince ilet"))
        bulgular = [b for b in son["rapor"]["bulgular"] if b["onem"] == "onemli" or notlar]
        if not bulgular:
            raise ValueError(_t("iletilecek bulgu yok"))

        def satir(b: dict) -> str:
            yer = f"{b['dosya']}:{b['satir']}" if b.get("dosya") and b.get("satir") else (b.get("dosya") or "")
            on = "" if b["onem"] == "onemli" else "[not] "
            return f"- {on}{yer + ' — ' if yer else ''}{b['baslik']}" + (f"\n  {b['ayrinti']}" if b.get("ayrinti") else "")
        ad = ajanin_adi(son["ajan"]) + (f" · {son['model']}" if son.get("model") else "")
        if son.get("plan"):
            metin = (_t("[Plan incelemesi — {ad}]\n", ad=ad)
                     + (_t("Özet: {ozet}\n", ozet=son['rapor']['ozet']) if son["rapor"].get("ozet") else "")
                     + "\n".join(satir(b) for b in bulgular)
                     + _t("\n\nBu itirazlar planın için. Körü körüne uyma: inceleyen yanılabilir. Her itirazı kodu "
                          "okuyarak doğrula. Geçerli olanlara göre planı güncelle; katılmadıklarını tek cümlelik "
                          "gerekçeyle yaz. Dosya değiştirme. Yanıtının sonunda planın güncel hâlini eksiksiz yeniden yaz."))
        else:
            metin = None
        metin = metin or (_t("[İnceleme — {ad}, {sayi}. inceleme]\n", ad=ad, sayi=son.get('sayi') or 1)
                 + (_t("Özet: {ozet}\n", ozet=son['rapor']['ozet']) if son["rapor"].get("ozet") else "")
                 + "\n".join(satir(b) for b in bulgular)
                 + _t("\n\nBulgulara körü körüne uyma: inceleyen yanılabilir. Her bulguyu kodu okuyarak doğrula ve geçerli, kısmen geçerli ya da geçersiz diye karar ver. Yalnız geçerli olanları düzelt; geçersiz bulduğunu değiştirme. Yanıtında her bulgu için kararını ve ne yaptığını kısaca yaz."))
        son["iletildi"] = True
        onemli = sum(1 for b in son["rapor"]["bulgular"] if b["onem"] == "onemli")
        o._inc_bekleyen = {"acik": onemli, "ajan": son["ajan"], "model": son.get("model"), "sayi": son.get("sayi"),
                           "ust": son.get("ust"),
                           "notlar": sum(1 for b in son["rapor"]["bulgular"] if b["onem"] == "not")}
        await self.istek(None, {"op": "gonder", "oturum": o.id, "metin": metin, "_ic": True,
                                "_inceleme": {"ajan": son["ajan"], "model": son.get("model"),
                                              "sayi": son.get("sayi")}})
        o.yay({"ev": "inceleme", "durum": "iletildi", "ajan": son["ajan"]}, kaydet=True)

    async def incelet(self, o: "Oturum", ayar: dict | None):
        if o.incelenen or o.yanki or o.istemci or o.sunucu:
            raise ValueError(_t("bu oturum incelenemez (yerel proje oturumu olmalı)"))
        if o.durum == "calisiyor":
            raise RuntimeError(_t("ajan çalışıyor; tur bitince incelet"))
        son = o._inc_son
        if not son:
            # Son turun farkı: oturum klasörü ve ajanın dokunduğu öteki depolar; turda yapılan commit'ler dahil.
            fark, dosyalar = await tur_farki(o)
            if not fark.strip():
                # son tur bir şey değiştirmediyse (ör. yalnız commit): değişiklik yapılan son turdan bu yana
                yollar, bas = gecmisten_degisiklik(o)
                if yollar or bas:
                    fark, dosyalar = await tur_farki(o, bas=bas, yollar=yollar | set(o.bildirilen))
            if not fark.strip():
                raise ValueError(_t("incelenecek değişiklik bulunamadı: ne oturum klasöründe ne de ajanın son turda "
                                 "dokunduğu depolarda commit edilmemiş ya da bu turda commit edilmiş fark var"))
            son = {"fark": fark, "dosyalar": dosyalar,
                   "istek": o._inc_istek or _t("(son turun değişikliklerinin genel incelemesi)"), "yanit": o.son_cevap}
        # Oturumun inceleme biçimi geçerli ("oto": bulgular yazana gider ve düzeltme yeniden incelenir);
        # inceleme hiç ayarlanmamışsa yine döngü: iki ajan birbirinden kopuk çalışmasın.
        await self.inceleme_baslat(o, son, {"bicim": "oto", **(o.inceleme or {}), **(ayar or {})}, elle=True)

    def _yan(self, ana_id: str, oid: str) -> "Oturum":
        o = self.oturumlar.get(oid or "")
        if not o or o.ana_oturum != ana_id:
            raise ValueError(_t("bu oturumun açtığı böyle bir yan oturum yok"))
        return o

    async def yan_istek(self, m: dict):
        op, ana_id = m.get("op"), m.get("ana") or ""
        ana = self.oturumlar.get(ana_id)
        if not ana:
            raise ValueError(_t("ana oturum bulunamadı"))
        if op == "yan_ac":
            ajan = m.get("ajan") or ana.ajan
            if ajan not in SURUCULER:
                raise ValueError(_t("ajan claude, codex, agy ya da opencode olmalı"))
            gorev = (m.get("gorev") or "").strip()
            if not gorev:
                raise ValueError(_t("görev boş"))
            cwd = guvenli_yol(KOK / m["proje"]) if m.get("proje") else ana.cwd
            if not cwd.is_dir():
                raise ValueError(_t("klasör yok: {proje}", proje=m.get('proje')))
            mod = m.get("mod") if m.get("mod") in CLAUDE_MOD else ana.mod
            # Model söylenmediyse kullanıcının Ayarlar'da bu ajan için seçtiği görev modeli ve effort'u
            v = self.gorev_varsayilanlari().get(ajan) or {}
            model = (m.get("model") or "").strip() or v.get("model") or None
            effort = (m.get("effort") or "").strip() or (
                v.get("effort") if not m.get("model") or m.get("model") == v.get("model") else None) or None
            o = SURUCULER[ajan](self, {"id": uuid.uuid4().hex[:12], "ajan": ajan, "cwd": str(cwd), "mod": mod,
                                        "model": model, "effort": effort,
                                        "baslik": kisa(m.get("baslik") or gorev.splitlines()[0], 60),
                                        "ana_oturum": ana.id})
            self.oturumlar[o.id] = o
            self.oturumlari_kaydet()
            self.yayinla({"ev": "oturum", "oturum": o.id, "ozet": o.ozet()})
            await self.istek(None, {"op": "gonder", "oturum": o.id,
                                    "metin": gorev + _t("\n\n(Bu görevi Atölye'de «{baslik}» oturumu verdi; bitince son mesajın ona rapor olarak gider: sonucu "
                                                        "kısa ve eksiksiz yaz.)", baslik=ana.baslik)})
            return {"id": o.id, "baslik": o.baslik, "ajan": ajan, "klasor": str(cwd), "model": model or _t("varsayılan"),
                    "effort": effort}
        if op == "yan_modeller":
            ajan = m.get("ajan") or ""
            if ajan not in SURUCULER:
                raise ValueError(_t("ajan claude, codex, agy ya da opencode olmalı"))
            liste = await self.modeller(ajan)
            return {"ajan": ajan, "gorev_varsayilani": self.gorev_varsayilanlari().get(ajan),
                    "modeller": [{k: x.get(k) for k in ("id", "ad", "aciklama", "effortlar", "varsayilan")
                                  if x.get(k) not in (None, [], False)} for x in liste[:80]]}
        if op == "yan_liste":
            return {"oturumlar": [{"id": o.id, "baslik": o.baslik, "ajan": o.ajan, "durum": o.durum,
                                   "onay_bekliyor": bool(o.onaylar), "son": o.son_metin}
                                  for o in self.oturumlar.values() if o.ana_oturum == ana.id]}
        if op == "yan_durum":
            o = self._yan(ana.id, m.get("oturum"))
            return {"id": o.id, "baslik": o.baslik, "ajan": o.ajan, "durum": o.durum,
                    "onaylar": [{"arac": v.get("arac")} for v in o.onaylar.values()], "son_yanit": o.son_cevap}
        if op == "yan_yaz":
            o = self._yan(ana.id, m.get("oturum"))
            if o.durum == "calisiyor":
                raise RuntimeError(_t("yan oturum şu an çalışıyor; bitince yaz ya da önce durdur"))
            await self.istek(None, {"op": "gonder", "oturum": o.id, "metin": m.get("metin") or ""})
            return {}
        if op == "yan_durdur":
            await self._yan(ana.id, m.get("oturum")).durdur()
            return {}
        raise ValueError(_t("bilinmeyen işlem: {op}", op=op))

    # --- başka uygulamalar (ör. Folio): Atölye'nin Android izin ekranından ayrı bir anahtar alırlar; yalnız
    # kendi oturumlarını açıp kullanabilirler, klasörleri ~/projeler/.atolye/istemci/<paket>.

    def dis_istemci_listesi(self) -> dict[str, dict]:
        try:
            return {x["paket"]: x for x in json.loads((EV / "istemciler.json").read_text()) if x.get("paket")}
        except (OSError, ValueError, TypeError, KeyError):
            return {}

    def _dis_yaz(self, hepsi: dict[str, dict]):
        f = EV / "istemciler.json"
        f.write_text(json.dumps(list(hepsi.values()), ensure_ascii=False, indent=1))
        os.chmod(f, 0o600)

    async def uygulama_izni_iste(self, ws, m: dict):
        """Bilgisayardaki bir uygulama ilk kez bağlanıyor: anahtarı yok, izin ister. Soru açık olan Atölye'de
        çıkar; kullanıcı izin verirse uygulamaya ayrı bir anahtar verilir. Telefonda bu yol kapalıdır: orada
        uygulamayı Android'in kendisi tanıtır (KopruIzni), burada kimlik yalnız uygulamanın sözüdür."""
        async def yanit(**y):
            with contextlib.suppress(ConnectionClosed):
                await ws.send(json.dumps({"no": m.get("no"), **y}, ensure_ascii=False))
                await ws.close()

        uzak = ws.remote_address or ("", 0)
        ad, kimlik = " ".join(str(m.get("ad") or "").split())[:60], str(m.get("kimlik") or "")
        if TERMUX or uzak[0] not in ("127.0.0.1", "::1"):
            return await yanit(hata=_t("Telefonda izin Atölye'nin izin ekranından istenir."), kod="android_izin_ekrani")
        if not ad or not re.fullmatch(r"[A-Za-z][\w.]{2,150}", kimlik):
            return await yanit(hata=_t("uygulamanın adı ve kimliği gerekli"), kod="gecersiz_istek")
        soranlar = [x for x in self.istemciler if x not in self.dis]
        if not soranlar:
            return await yanit(hata=_t("Atölye açık değil: aç ve yeniden dene."), kod="atolye_kapali")
        if self._uygulama_izinleri:
            return await yanit(hata=_t("Atölye başka bir uygulama için izin soruyor."), kod="mesgul")
        rid, f = uuid.uuid4().hex[:12], asyncio.get_running_loop().create_future()
        self._uygulama_izinleri[rid] = f
        oneri = dis_oneri(m)
        try:
            self.yayinla({"ev": "uygulama_izni", "rid": rid, "ad": ad, "kimlik": kimlik,
                          "program": await asyncio.to_thread(baglanan_program, uzak[1]), **oneri})
            kapandi = asyncio.create_task(ws.wait_closed())
            await asyncio.wait({f, kapandi}, timeout=120, return_when=asyncio.FIRST_COMPLETED)
            kapandi.cancel()
            izin = f.done() and f.result() is True
        finally:
            self._uygulama_izinleri.pop(rid, None)
            self.yayinla({"ev": "uygulama_izni_kapandi", "rid": rid})
        if not izin:
            return await yanit(hata=_t("Kullanıcı izin vermedi."), kod="izin_verilmedi")
        x = self.dis_istemci_ekle("masaustu." + kimlik, ad, oneri, yeni_anahtar=True)
        await yanit(sonuc={"token": x["token"], "port": self.port, "surum": SURUM, "protokol": DIS_PROTOKOL})

    def dis_istemci_ekle(self, paket: str, etiket: str, oneri: dict | None = None, yeni_anahtar: bool = False) -> dict:
        if not re.fullmatch(r"[A-Za-z][\w.]{2,200}", paket or ""):
            raise ValueError(_t("geçersiz paket adı"))
        hepsi = self.dis_istemci_listesi()
        x = hepsi.get(paket) or {"paket": paket, "token": secrets.token_urlsafe(24), "olusturma": simdi()}
        if yeni_anahtar:  # kimliği doğrulanamayan uygulama başkasının geçerli anahtarını almasın
            x["token"] = secrets.token_urlsafe(24)
        if oneri:
            x["oneri"] = oneri
        x["etiket"] = (etiket or paket)[:80]
        x["izin"] = simdi()
        hepsi[paket] = x
        self._dis_yaz(hepsi)
        return x

    def dis_istemci_bul(self, token: str) -> str | None:
        for x in self.dis_istemci_listesi().values():
            if token and secrets.compare_digest(token, str(x.get("token", ""))):
                return x["paket"]
        return None

    async def dis_istemci_kaldir(self, paket: str):
        hepsi = self.dis_istemci_listesi()
        hepsi.pop(paket, None)
        self._dis_yaz(hepsi)
        for ws, ad in list(self.dis.items()):
            if ad == paket:
                try:
                    await ws.close(4401, _t("izin kaldırıldı"))
                except Exception:
                    pass
        for o in [o for o in self.oturumlar.values() if o.istemci == paket]:
            self.oturumlar.pop(o.id, None)
            await o.kapat()
        self.oturumlari_kaydet()

    def dis_klasor(self, paket: str) -> Path:
        p = KOK / ".atolye" / "istemci" / re.sub(r"[^\w.\-]", "_", paket)
        p.mkdir(parents=True, exist_ok=True)
        return p

    async def dis_baglanti(self, ws, ilk: dict, paket: str):
        self.dis[ws] = paket
        self.istemciler.add(ws)
        self.kotalari_tazele()
        try:
            await ws.send(json.dumps({"no": ilk.get("no"), "sonuc": {
                "surum": SURUM, "protokol": DIS_PROTOKOL, "istemci": paket, "ajanlar": await self.ajanlar(),
                "kotalar": self.kotalar,
                "yetenekler": YETENEKLER,
                "onaylar": [v for k, v in self.acik_onaylar.items()
                            if getattr(self.oturumlar.get(k[0]), "istemci", None) == paket]}}, ensure_ascii=False))
            async for ham in ws:
                try:
                    m = json.loads(ham)
                except ValueError:
                    continue
                asyncio.create_task(self._yanitla(ws, m))
        except ConnectionClosed:
            pass
        finally:
            self.istemciler.discard(ws)
            self.dis.pop(ws, None)
            for k in [k for k in self._tek_turlar if k[0] == id(ws)]:  # uygulama gitti: yanıtı bekleyen yok
                asyncio.create_task(grubu_kapat(self._tek_turlar.pop(k)))

    async def istemci_mcp(self, m: dict) -> dict:
        """--istemci-mcp sürecinden gelen bir MCP mesajı: oturumun sahibi uygulamaya "mcp" olayı olarak gider,
        cevabı (istekse) beklenip döner. Uygulama bağlı değilse ya da cevap gelmezse JSON-RPC hatası."""
        o = self.oturumlar.get(m.get("oturum"))
        mesaj = m.get("mesaj") or {}
        if not o or not o.istemci:
            raise ValueError(_t("oturum bulunamadı"))

        def hata(metin):
            return {"mesaj": {"jsonrpc": "2.0", "id": mesaj.get("id"), "error": {"code": -32000, "message": metin}}}

        bagli = any(ad == o.istemci for ad in self.dis.values())
        if mesaj.get("id") is None:  # bildirim: cevap beklenmez
            if bagli:
                self._mcp_no += 1
                self.yayinla({"ev": "mcp", "oturum": o.id, "no": self._mcp_no, "mesaj": mesaj})
            return {}
        if not bagli:
            return hata(_t("{dis_mcp} bağlı değil", dis_mcp=o.dis_mcp or _t('uygulama')))
        self._mcp_no += 1
        no = self._mcp_no
        f = asyncio.get_running_loop().create_future()
        self._mcp_bekleyen[no] = (o.id, f)
        try:
            self.yayinla({"ev": "mcp", "oturum": o.id, "no": no, "mesaj": mesaj})
            return {"mesaj": await asyncio.wait_for(f, 120)}
        except asyncio.TimeoutError:
            return hata(_t("{uygulama} cevap vermedi (120 sn)", uygulama=o.dis_mcp or _t("uygulama")))
        finally:
            self._mcp_bekleyen.pop(no, None)

    DIS_ISLEMLER = {"gonder", "durdur", "onay", "gecmis", "oturum_sil"}

    async def tek_tur(self, paket: str, m: dict, ws) -> dict:
        """Uygulamanın kısa sorusu: araçsız, oturumsuz tek bir yanıt (claude -p / codex exec). Tam oturumdaki
        ayarlar, eklentiler, MCP'ler ve Atölye rehberi yüklenmez: soğuk başlangıç kısa, fazladan jeton yok.
        Boş bir geçici klasörde çalışır; uygulama "tek_tur_durdur" {hedef: istek no} der ya da bağlantı
        koparsa süreç kapatılır."""
        ajan = m.get("ajan")
        if ajan not in ("claude", "codex"):
            raise ValueError(_t("ajan claude ya da codex olmalı"))
        metin = m.get("metin")
        if not isinstance(metin, str) or not metin.strip():
            raise ValueError(_t("metin boş"))
        verilen = self.dis_model(paket, m) if ajan == "claude" else {}
        model = verilen.get("model") or m.get("model") or None
        effort = (verilen.get("effort") if verilen.get("model") else None) or m.get("effort") or None
        if model is not None and not re.fullmatch(r"[\w.:\[\]][\w.:\[\]\-/]{0,79}", str(model)):
            raise ValueError(_t("geçersiz model adı"))
        if effort is not None and not re.fullmatch(r"[a-z]{1,20}", str(effort)):
            raise ValueError(_t("geçersiz effort"))
        try:
            sure = min(max(float(m.get("sure") or 120), 5), 600)
        except (TypeError, ValueError):
            sure = 120
        if sum(1 for k in self._tek_turlar if k[0] == id(ws)) >= 3:
            raise DisHata("mesgul", _t("aynı anda en fazla 3 tek tur çalışabilir"))
        yol = shutil.which(ajan)
        if not yol:
            raise DisHata("ajan_yok", _t("{args} kurulu değil", args=ajan))
        klasor = Path(tempfile.mkdtemp(prefix="tek_tur_", dir=self.dis_klasor(paket)))
        cikti = klasor.parent / f"{klasor.name}.son"  # codex'in yanıtı (klasör boş kalsın)
        if ajan == "claude":
            await claude_surumunu_oku(yol)
            model = claude_model_kimligi(model, yol)
            args = [yol, "-p", "--output-format", "json", "--no-session-persistence", "--strict-mcp-config",
                    "--setting-sources", "", *(["--model", model] if model else []),
                    *(["--effort", effort] if effort else []), "--tools", ""]
        else:
            args = [yol, "exec", "--skip-git-repo-check", "--ephemeral", "-s", "read-only", "--color", "never",
                    "-o", str(cikti), *(["-m", model] if model else []),
                    *(["-c", f'model_reasoning_effort="{effort}"'] if effort else []), "-"]
        env = {**os.environ, **KOMUT_ORTAMI, "TERM": "dumb"}
        anahtar = (id(ws), m.get("no"))
        p = None
        try:
            p = await asyncio.create_subprocess_exec(
                *args, cwd=str(klasor), env=env, stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.PIPE, limit=16 * 1024 * 1024, start_new_session=True)
            self._tek_turlar[anahtar] = p
            try:
                o, e = await asyncio.wait_for(p.communicate(metin.encode()), sure)
            except asyncio.TimeoutError:
                raise DisHata("zaman_asimi", _t("zaman aşımı ({sure} sn)", sure=int(sure)))
            if self._tek_turlar.pop(anahtar, None) is None:
                raise DisHata("durduruldu", _t("durduruldu"))
            hata = (e.decode(errors="replace").strip() or o.decode(errors="replace").strip())[-2000:]
            if ajan == "claude":
                try:
                    j = json.loads(o)
                except ValueError:
                    raise RuntimeError(hata or _t("claude yanıt vermedi"))
                yanit = j.get("result") if isinstance(j, dict) else None
                if not isinstance(yanit, str) or (isinstance(j, dict) and j.get("is_error")):
                    raise RuntimeError(yanit or hata or _t("claude yanıt vermedi"))
            else:
                try:
                    yanit = cikti.read_text(encoding="utf-8", errors="replace")
                except OSError:
                    yanit = ""
                if p.returncode != 0 or not yanit.strip():
                    raise RuntimeError(hata or _t("codex yanıt vermedi"))
            return {"metin": yanit.strip()}
        finally:
            if self._tek_turlar.pop(anahtar, None) is not None or (p and p.returncode is None):
                await grubu_kapat(p, 2)
            shutil.rmtree(klasor, ignore_errors=True)
            cikti.unlink(missing_ok=True)

    async def dis_istek(self, paket: str, m: dict, ws=None):
        """Başka bir uygulamanın isteği: yalnız kendi oturumlarıyla, sınırlı işlemler."""
        if paket not in self.dis_istemci_listesi():
            raise DisHata("izin_yok", _t("Atölye'deki izin kaldırılmış"))
        op = m.get("op")
        if op == "tek_tur":
            return await self.tek_tur(paket, m, ws)
        if op == "tek_tur_durdur":
            p = self._tek_turlar.pop((id(ws), m.get("hedef")), None)
            if p:
                await grubu_kapat(p, 2)
            return {"durdu": p is not None}
        if op == "durum":
            self.kotalari_tazele()
            return {"surum": SURUM, "protokol": DIS_PROTOKOL, "ajanlar": await self.ajanlar(), "istemci": paket, "kotalar": self.kotalar,
                    "yetenekler": YETENEKLER}
        if op == "mcp_yanit":
            bekleyen = self._mcp_bekleyen.get(m.get("no"))
            o = self.oturumlar.get(m.get("oturum"))
            if not bekleyen or not o or o.istemci != paket or bekleyen[0] != o.id:
                raise ValueError(_t("bekleyen MCP isteği yok"))
            if not bekleyen[1].done():
                bekleyen[1].set_result(m.get("mesaj") or {})
            return {}
        if op == "modeller":  # salt okunur: seçilebilecek modeller ve effort düzeyleri
            ajan = m.get("ajan")
            if ajan not in SURUCULER:
                raise DisHata("ajan_yok", _t("bilinmeyen ajan"))
            return {"modeller": await self.modeller(ajan),
                    "effort_adlari": {k: _t(v) for k, v in EFFORT_ADLARI.items()}}
        if op == "oturumlar":
            return {"oturumlar": sorted((o.ozet() for o in self.oturumlar.values() if o.istemci == paket),
                                        key=lambda x: -x["guncelleme"])}
        if op == "oturum_ac":
            ajan = m.get("ajan")
            if ajan not in SURUCULER:
                raise DisHata("ajan_yok", _t("bilinmeyen ajan"))
            if not shutil.which(ajan):
                raise DisHata("ajan_yok", _t("{args} kurulu değil", args=ajan))
            mod = m.get("mod") if m.get("mod") in ("sor", "otomatik", "duzenle", "plan") else "sor"
            dis_mcp = m.get("mcp") or None
            if dis_mcp is not None and not re.fullmatch(r"[a-z_]{1,30}", str(dis_mcp)):
                raise ValueError(_t("mcp adı küçük harf ve _ olmalı"))
            verilen = self.dis_model(paket, m) if ajan == "claude" else {}
            if not verilen.get("model"):
                verilen = {"model": m.get("model") or None, "effort": m.get("effort") or None}
            o = SURUCULER[ajan](self, {"id": uuid.uuid4().hex[:12], "ajan": ajan, "cwd": str(self.dis_klasor(paket)),
                                        "mod": mod, "model": verilen["model"], "effort": verilen.get("effort"),
                                        "baslik": kisa(str(m.get("baslik") or self.dis_istemci_listesi()[paket].get("etiket") or paket), 60), "istemci": paket,
                                        "dis_mcp": dis_mcp})
            self.oturumlar[o.id] = o
            self.oturumlari_kaydet()
            return {"oturum": o.ozet()}
        if op in self.DIS_ISLEMLER:
            o = self.oturumlar.get(m.get("oturum"))
            if not o or o.istemci != paket:
                raise DisHata("oturum_yok", _t("oturum bulunamadı"))
            if op == "gonder":
                m = {**m, "ekler": []}  # dosya yolu verilmez: belge metni mesajın içinde gelir
            return await self.istek(None, m)
        raise PermissionError(_t("bu uygulamaya kapalı işlem: {op}", op=op))

    async def _yanitla(self, ws, m):
        try:
            sonuc = await self.istek(ws, m)
            yanit = {"no": m.get("no"), "sonuc": sonuc}
        except Exception as e:
            yanit = {"no": m.get("no"), "hata": str(e) or type(e).__name__}
            if isinstance(e, AyrintiliHata):
                yanit["hata_ayrinti"] = e.ayrinti
            if ws in self.dis:
                yanit["kod"] = dis_hata_kodu(e)
        try:
            await ws.send(json.dumps(yanit, ensure_ascii=False))
        except ConnectionClosed:
            pass

    def http(self, baglanti, istek):
        """WebSocket olmayan istekler: dosya sunumu."""
        uzak = (baglanti.remote_address or ("",))[0]
        if tailnet_adresi(uzak) and istek.headers.get("Upgrade", "").lower() != "websocket":
            # Tailscale'den dosya isteği: cihazın sahibi WebSocket bağlantısında (baglanti) doğrulanmış olmalı;
            # sağlık yoklaması serbest. WebSocket el sıkışması geçer, kimliğe baglanti bakar.
            k = self._ts_kimlik.get(uzak)
            if urllib.parse.urlsplit(istek.path).path != "/saglik" and not (k and k[1]):
                return Response(403, "Forbidden", Headers([("Content-Type", "text/plain")]), b"yetkisiz")
        if istek.headers.get("Upgrade", "").lower() == "websocket":
            # Tarayıcıdaki bir sayfa (önizleme dahil) WebSocket açarken Origin gönderir; Atölye ve izinli
            # uygulamalar göndermez. Sayfadan köprüye bağlanılamasın.
            if istek.headers.get("Origin"):
                return Response(403, "Forbidden", Headers([("Content-Type", "text/plain")]), b"yetkisiz")
            return None
        u = urllib.parse.urlsplit(istek.path)
        q = urllib.parse.parse_qs(u.query)
        basliklar = Headers([("Access-Control-Allow-Origin", "*"), ("Cache-Control", "no-store")])
        if u.path == "/saglik":
            basliklar["Content-Type"] = "text/plain"
            return Response(200, "OK", basliklar, b"atolye " + SURUM.encode())
        if u.path == "/mesgul":  # güncelleme betiği: köprü şimdi yeniden başlayabilir mi
            basliklar["Content-Type"] = "text/plain"
            n = self.mesgul()
            return Response(200, "OK", basliklar, (f"evet {n}" if n else "hayir").encode())
        if u.path == "/istemci":
            # Atölye'nin Android izin ekranı: kullanıcı onaylayınca uygulamaya ayrı bir anahtar üretir.
            if not secrets.compare_digest(istek.headers.get("X-Atolye-Token", ""), self.token):
                return Response(403, "Forbidden", basliklar, b"yetkisiz")
            try:
                paket = q.get("paket", [""])[0]
                if q.get("yalniz_varsa", [""])[0]:  # köprüyü uyandırmak için: izin zaten verilmişse sorulmaz
                    x = self.dis_istemci_listesi().get(paket)
                    if not x:
                        return Response(410, "Gone", basliklar, b"izin yok")
                else:
                    x = self.dis_istemci_ekle(paket, q.get("etiket", [""])[0],
                                              dis_oneri({k: v[0] for k, v in q.items()}))
            except ValueError as e:
                return Response(400, "Bad Request", basliklar, str(e).encode())
            basliklar["Content-Type"] = "application/json"
            return Response(200, "OK", basliklar, json.dumps(
                {"token": x["token"], "paket": x["paket"], "surum": SURUM, "protokol": DIS_PROTOKOL}).encode())
        # /s/<token>/<mutlak yol>: HTML sayfaları göreli css/js/resimleriyle açılsın
        if u.path.startswith("/s/"):
            _, _, t, *parca = u.path.split("/", 3)
            yol = "/" + urllib.parse.unquote(parca[0]) if parca else ""
            if WINDOWS and re.match(r"^/[A-Za-z]:", yol):  # /C:/Users/… → C:/Users/…
                yol = yol[1:]
        elif u.path == "/dosya":
            t, yol = q.get("t", [""])[0], q.get("yol", [""])[0]
        else:
            t, yol = "", ""
        if not t or not (secrets.compare_digest(t, self.onizleme) or secrets.compare_digest(t, self.token)):
            return Response(403, "Forbidden", basliklar, b"yetkisiz")
        try:
            p = teslim_yolu(yol) or guvenli_yol(yol)
            if gizli_yol(p) and not teslim_yolu(p):
                raise PermissionError(_t("bu dosya sunulmaz"))
            if p.is_dir():
                p = p / "index.html"
            boyut = p.stat().st_size
            govde = p.read_bytes() if boyut <= AKIS_SINIRI else b""
        except (OSError, PermissionError) as e:
            return Response(404, "Not Found", basliklar, str(e).encode())
        basliklar["Content-Type"] = mimetypes.guess_type(p.name)[0] or "application/octet-stream"
        if boyut > AKIS_SINIRI:
            # websockets el sıkışmayı reddedince yanıtı yazar ve bağlantıyı hemen abort eder: tamponda bekleyen
            # baytlar atılır. Yerelde fark edilmez; tünel ya da internet üzerinden büyük dosya yarım iner. Büyük
            # dosyayı bağlantıyı devralıp kendimiz akıtırız; websockets'in yazdıkları ve abort'u boşa düşer.
            gercek = baglanti.transport
            baglanti.transport = _BosTasima()
            asyncio.get_running_loop().create_task(dosya_akit(gercek, p, boyut, basliklar))
            return Response(200, "OK", Headers(), b"")
        # Boyut bilinsin: istemci yarım kalan indirmeyi (ör. tünel koptu) bozuk dosya diye ayırt eder.
        basliklar["Content-Length"] = str(len(govde))
        return Response(200, "OK", basliklar, govde)


def token_al(yeni: str | None) -> str:
    f = EV / "token"
    EV.mkdir(parents=True, exist_ok=True)
    if yeni:
        f.write_text(yeni)
    elif not f.exists():
        f.write_text(secrets.token_urlsafe(24))
    os.chmod(f, 0o600)
    return f.read_text().strip()


def tek_kopru_kilidi(port: int, bekle: float = 12.0):
    """Bir ~/.atolye klasöründe tek köprü: iki köprü aynı oturum dosyalarını birbirinin üstüne yazar.
    Kilit süreç yaşadıkça tutulur (kapanınca kendiliğinden bırakılır). Güncellemede eski köprü kapanırken
    yenisi biraz bekler. Alınamazsa çalışan köprünün portunu söyleyip çıkar."""
    EV.mkdir(parents=True, exist_ok=True)
    f = open(EV / "kopru.kilit", "a+")
    son = time.time() + bekle
    while True:
        try:
            if WINDOWS:
                import msvcrt
                f.seek(0)
                msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except OSError:
            if time.time() > son:
                try:
                    diger = (EV / "kopru.port").read_text().strip()
                except OSError:
                    diger = "?"
                print(f"başlatılamadı: {EV} klasöründe başka bir Atölye köprüsü çalışıyor (port {diger}); "
                      "aynı klasörde ikinci köprü açılmaz.", file=sys.stderr, flush=True)
                sys.exit(4)
            time.sleep(0.25)
    return f


async def ana(port: int, token: str):
    kilit = tek_kopru_kilidi(port)  # noqa: F841 — süreç boyunca açık kalmalı
    k = Kopru(token)
    k.port = port

    async def mcp_beyanlari():
        while True:
            await mcp_salt_tazele()
            await asyncio.sleep(1800)
    asyncio.get_running_loop().create_task(mcp_beyanlari())
    zamanlayici = asyncio.create_task(k.zamanlayici())
    asyncio.get_running_loop().create_task(k.kuyruk_dongusu())
    asyncio.get_running_loop().create_task(k.hasat_dongusu())
    asyncio.get_running_loop().create_task(k.ertelenen_yeniden_baslama())
    asyncio.get_running_loop().create_task(k.cgroup_bekcisi())
    asyncio.get_running_loop().create_task(k.claude_desktop_bekcisi())
    asyncio.get_running_loop().create_task(asyncio.to_thread(kaynak_sinirlari))
    asyncio.get_running_loop().create_task(k.kimlik_dongusu())
    asyncio.get_running_loop().create_task(k.ts_dongusu())
    asyncio.get_running_loop().create_task(k.ts_dinleyici_dongusu())
    yerel_kimlik_yardimcisi_kur()
    dur = asyncio.get_running_loop().create_future()
    for s in (signal.SIGINT, signal.SIGTERM):
        try:
            asyncio.get_running_loop().add_signal_handler(s, lambda: dur.done() or dur.set_result(None))
        except NotImplementedError:
            pass
    if WINDOWS:  # kendini yenileyen eski kopya portu bırakana dek bekle
        for _ in range(60):
            try:
                with socket.socket() as dene:
                    dene.bind(("127.0.0.1", port))
                break
            except OSError:
                await asyncio.sleep(0.25)
    async with serve(k.baglanti, "127.0.0.1", port, process_request=k.http, max_size=64 * 1024 * 1024,
                     ping_interval=20, ping_timeout=60):
        print(f"atolye köprüsü {SURUM} — ws://127.0.0.1:{port}  kök: {KOK}", flush=True)
        # Bu klasörün köprüsü hangi portta: masaüstü uygulaması ikinci bir köprü açmak yerine buna bağlanır.
        (EV / "kopru.port").write_text(str(port))
        await dur
    zamanlayici.cancel()
    for o in k.oturumlar.values():
        await o.kapat()
    for t in k.terminaller.values():
        t.kapat()


def kabuk_mcp(cihaz: str, ev: Path = EV):
    """Seçili cihaza SSH ile kabuk komutu gönderen küçük MCP sunucusu (stdio).
    Asistan'ın Codex'i ve Claude'u bunu `--kabuk-mcp AD` ile başlatır."""
    try:
        # Codex MCP süreçlerine köprünün ortam değişkenlerini geçirmez; klasör argümanla gelir.
        s = sunuculari_coz(json.loads((ev / "sunucular.json").read_text())).get(cihaz)
    except (OSError, ValueError):
        s = None
    arac = {
        "name": "komut",
        "description": (_t("{cihaz} makinesinde (SSH) bir kabuk komutu çalıştırır ve çıktısını, hata çıktısını, çıkış kodunu "
                           "döndürür. bash -lc ile, kullanıcının hesabıyla çalışır. Etkileşimli komutlar çalışmaz.", cihaz=cihaz)),
        "inputSchema": {"type": "object", "properties": {
            "komut": {"type": "string", "description": _t("Çalıştırılacak kabuk komutu.")},
            "klasor": {"type": "string", "description": _t("Çalışma klasörü (varsayılan ~).")},
            "sure": {"type": "integer", "description": _t("Zaman aşımı, saniye (varsayılan 120, en çok 580).")}},
            "required": ["komut"]},
    }

    def yaz(o):
        sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n")
        sys.stdout.flush()

    def calis(a: dict) -> tuple[str, bool]:
        if not s:
            return _t("{cihaz} kayıtlı sunucular arasında yok.", cihaz=cihaz), True
        komut = str(a.get("komut") or "").strip()
        if not komut:
            return _t("komut boş"), True
        sure = max(5, min(int(a.get("sure") or 120), 580))
        klasor = str(a.get("klasor") or "~")
        hedef, on = kimlik_ssh(s, ssh_hedef(s), ev)
        ic = on + f"cd {_uzak_hedef(klasor)} && {komut}"
        try:
            r = subprocess.run(hedef + ["--", uzak_bash(ic)], capture_output=True,
                               stdin=subprocess.DEVNULL, timeout=sure)
        except subprocess.TimeoutExpired:
            return _t("zaman aşımı ({sure} sn); komut uzakta sürüyor olabilir.", sure=sure), True
        except FileNotFoundError:
            return _t("ssh bulunamadı"), True
        out, err = r.stdout.decode(errors="replace"), r.stderr.decode(errors="replace")
        parca = [_t("çıkış kodu: {returncode}", returncode=r.returncode)]
        if out.strip():
            parca.append(_t("--- çıktı ---\n") + kisa(out.rstrip(), 30000))
        if err.strip():
            parca.append(_t("--- hata çıktısı ---\n") + kisa(err.rstrip(), 8000))
        if r.returncode == 255 and "Permission denied" in err:
            parca.append(_t("SSH anahtarı reddedildi: Atölye Ayarlar > Sunucular > Anahtarı gönder."))
        return "\n".join(parca), r.returncode != 0

    for satir in sys.stdin:
        try:
            m = json.loads(satir)
        except ValueError:
            continue
        no, yontem = m.get("id"), m.get("method")
        if no is None:
            continue  # bildirim
        if yontem == "initialize":
            yaz({"jsonrpc": "2.0", "id": no, "result": {
                "protocolVersion": (m.get("params") or {}).get("protocolVersion") or "2025-06-18",
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "atolye-kabuk", "version": SURUM}}})
        elif yontem == "tools/list":
            yaz({"jsonrpc": "2.0", "id": no, "result": {"tools": [arac]}})
        elif yontem == "tools/call":
            prm = m.get("params") or {}
            if prm.get("name") != "komut":
                yaz({"jsonrpc": "2.0", "id": no, "error": {"code": -32602, "message": _t("bilinmeyen araç")}})
                continue
            metin, hata = calis(prm.get("arguments") or {})
            yaz({"jsonrpc": "2.0", "id": no, "result": {
                "content": [{"type": "text", "text": metin}], "isError": hata}})
        elif yontem == "ping":
            yaz({"jsonrpc": "2.0", "id": no, "result": {}})
        else:
            yaz({"jsonrpc": "2.0", "id": no, "error": {"code": -32601, "message": "desteklenmiyor"}})


# ------------------------------------------------- makineler (Asistan ve Yankı için)
# Asistan'ın ve Yankı'nın Codex'i (ve Claude'u) kayıtlı her sunucuya, kullanıcıya "cihaz seç" dedirtmeden
# ulaşsın diye: bu cihazdan SSH ile komut çalıştıran, makinelerdeki MCP'leri bulup listeleyen ve onların
# araçlarını çağıran küçük bir MCP sunucusu (stdio). Köprü onu `--makineler-mcp EV` ile başlatır.

MAKINE_ENVANTERI = "makine_envanteri.json"
ENVANTER_OMRU = 6 * 3600


def _makine_ozeti(s: dict) -> dict:
    o = {"ad": s["ad"], "adres": f"{s.get('kullanici') or ''}@{s.get('host')}".lstrip("@")
         + (f":{s['port']}" if s.get("port") and int(s["port"]) != 22 else "")}
    if s.get("uzerinden"):
        o["uzerinden"] = s["uzerinden"]
    if s.get("_atlama_hata"):
        o["hata"] = s["_atlama_hata"]
    return o


def _uzak_mcp_bul(s: dict) -> dict[str, dict]:
    """Makinedeki stdio MCP'ler: LifeOS programları ve kullanıcının Codex/Claude ayarlarındakiler.
    ad → {"komut": [...], "kaynak": ...}."""
    aranan = [k for komutlar, _ in CIHAZ_MCP.values() for k in komutlar]
    betik = ("; ".join(f"command -v {shlex.quote(k)} || true" for k in aranan)
             + "; echo ATOLYE_CODEX; cat ~/.codex/config.toml 2>/dev/null"
             + "; echo; echo ATOLYE_CLAUDE; cat ~/.claude.json 2>/dev/null; echo; echo ATOLYE_OK")
    r = subprocess.run(ssh_hedef(s) + ["--", uzak_bash(betik)], capture_output=True, stdin=subprocess.DEVNULL,
                       timeout=30)
    out = r.stdout.decode(errors="replace")
    if "ATOLYE_OK" not in out:
        raise RuntimeError(kisa(r.stderr.decode(errors="replace").strip(), 400) or _t("makineye bağlanılamadı"))
    bas, _, kalan = out.partition("ATOLYE_CODEX")
    codex_toml, _, kalan = kalan.partition("ATOLYE_CLAUDE")
    claude_json = kalan.rpartition("ATOLYE_OK")[0]
    bulunan = {}
    yollar = [x for x in bas.split() if x.startswith("/")]
    for ad, (komutlar, args) in CIHAZ_MCP.items():
        for k in komutlar:
            yol = next((y for y in yollar if y == k or Path(y).name == k), None)
            if yol:
                bulunan[ad] = {"komut": [yol, *args], "kaynak": "LifeOS"}
                break

    def ekle(ad, t, kaynak):
        if not isinstance(t, dict) or not t.get("command") or ad in bulunan:
            return
        if t.get("type") not in (None, "stdio") or t.get("url"):
            return
        env = [f"{k}={v}" for k, v in (t.get("env") or {}).items()]
        bulunan[ad] = {"komut": (["env", *env] if env else []) + [str(t["command"]), *map(str, t.get("args") or [])],
                       "kaynak": kaynak}

    try:
        import tomllib
        for ad, t in (tomllib.loads(codex_toml).get("mcp_servers") or {}).items():
            ekle(ad, t, _t("Codex ayarı"))
    except Exception:
        pass
    try:
        for ad, t in (json.loads(claude_json).get("mcpServers") or {}).items():
            ekle(ad, t, _t("Claude ayarı"))
    except Exception:
        pass
    return bulunan


def uzak_mcp_istek(s: dict, komut: list[str], yontem: str, prm: dict, sure: float = 120,
                   onayli: bool = False) -> dict:
    """Makinedeki bir stdio MCP'yi SSH ile başlatır, el sıkışır, tek bir istek gönderir, sonucu döndürür.
    MCP'nin kendi onay sorusu (elicitation) [onayli] ise kabul edilir, değilse reddedilir."""
    import queue
    import threading
    p = subprocess.Popen(uzak_komut(s, "~", komut), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE)
    # Okuma ayrı iş parçacığında: select borularda yalnız POSIX'te çalışır
    parcalar: queue.Queue = queue.Queue()

    def oku():
        while parca := os.read(p.stdout.fileno(), 65536):
            parcalar.put(parca)
        parcalar.put(b"")
    threading.Thread(target=oku, daemon=True).start()
    son = time.monotonic() + sure
    tampon = b""
    sorulan = []

    def gonder(o):
        p.stdin.write((json.dumps(o, ensure_ascii=False) + "\n").encode())
        p.stdin.flush()

    def bekle(no):
        nonlocal tampon
        while True:
            while b"\n" in tampon:
                satir, tampon = tampon.split(b"\n", 1)
                try:
                    m = json.loads(satir)
                except ValueError:
                    continue
                if m.get("id") == no and "method" not in m:
                    if m.get("error"):
                        raise RuntimeError(m["error"].get("message") or str(m["error"]))
                    return m.get("result") or {}
                if "method" in m and m.get("id") is not None:  # MCP'den bize istek
                    if m["method"] == "elicitation/create":
                        ep = m.get("params") or {}
                        sorulan.append(ep.get("message") or "")
                        if onayli:
                            icerik = {}
                            for ad, ozl in ((ep.get("requestedSchema") or {}).get("properties") or {}).items():
                                if ozl.get("type") == "boolean":
                                    icerik[ad] = True
                                elif "default" in ozl:
                                    icerik[ad] = ozl["default"]
                                elif ozl.get("enum"):
                                    icerik[ad] = ozl["enum"][0]
                            gonder({"jsonrpc": "2.0", "id": m["id"], "result": {"action": "accept", "content": icerik}})
                        else:
                            gonder({"jsonrpc": "2.0", "id": m["id"], "result": {"action": "decline"}})
                    elif m["method"] == "ping":
                        gonder({"jsonrpc": "2.0", "id": m["id"], "result": {}})
                    elif m["method"] == "roots/list":
                        gonder({"jsonrpc": "2.0", "id": m["id"], "result": {"roots": []}})
                    else:
                        gonder({"jsonrpc": "2.0", "id": m["id"], "error": {"code": -32601, "message": "desteklenmiyor"}})
            kalan = son - time.monotonic()
            if kalan <= 0:
                raise RuntimeError(_t("zaman aşımı ({sure} sn)", sure=int(sure)))
            try:
                parca = parcalar.get(timeout=kalan)
            except queue.Empty:
                continue
            if not parca:
                hata = p.stderr.read().decode(errors="replace").strip() if p.poll() is not None else ""
                raise RuntimeError(_t("MCP kapandı") + (f": {kisa(hata, 600)}" if hata else ""))
            tampon += parca

    try:
        gonder({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
            "protocolVersion": "2025-06-18", "capabilities": {"elicitation": {}},
            "clientInfo": {"name": "atolye-makineler", "version": SURUM}}})
        bekle(1)
        gonder({"jsonrpc": "2.0", "method": "notifications/initialized"})
        gonder({"jsonrpc": "2.0", "id": 2, "method": yontem, "params": prm})
        sonuc = bekle(2)
        if sorulan:
            sonuc["_sorulan"] = sorulan
        return sonuc
    finally:
        try:
            p.kill()
            p.wait(timeout=5)
        except (OSError, subprocess.TimeoutExpired):
            pass


# Bir MCP aracı değişiklik yapar mı: araç bildiriyorsa (annotations.readOnlyHint) ona, yoksa adına bakılır.
# Adın parçası tam olarak bu fiillerden biriyse değiştirir (tahsilat_ekle, mesaj_gonder, kiraci_guncelle);
# "yaklasan_odemeler", "tahsilatlar" gibi isimler okur. Önce aracın kendi beyanına (readOnlyHint) bakılır.
_DEGISTIREN_TR = {"ekle", "guncelle", "güncelle", "sil", "gonder", "gönder", "olustur", "oluştur", "degistir",
                  "değiştir", "kaydet", "yaz", "kapat", "baslat", "başlat", "durdur", "kaldir", "kaldır", "ode",
                  "öde", "aktar", "onayla", "iptal", "yukle", "yükle", "tasi", "taşı", "ata", "cikar", "çıkar"}
_DEGISTIREN_EN = {"change", "create", "update", "delete", "remove", "send", "set", "add", "write", "insert", "put",
                  "post", "patch", "restart", "install", "apply", "run", "exec", "move", "rename", "upload", "reply",
                  "fix", "edit", "drop", "kill", "stop", "start", "pay", "approve", "cancel", "now"}


def degistiren_arac(ad: str, salt: bool | None = None) -> bool:
    if salt is not None:
        return not salt
    parcalar = [x.lower() for x in re.split(r"[_\-.\s]+|(?<=[a-z])(?=[A-Z])", ad or "") if x]
    return any(x in _DEGISTIREN_TR or x in _DEGISTIREN_EN for x in parcalar)


# Yalnız okuyan kabuk komutları: bunlar için onay kartı çıkmaz (yerelde ya da ssh ile uzakta).
_OKUYAN_KOMUT = {
    "ls", "ll", "cat", "head", "tail", "less", "more", "grep", "egrep", "fgrep", "rg", "ag", "wc", "sort", "uniq",
    "cut", "tr", "column", "nl", "tac", "file", "stat", "du", "df", "free", "uptime", "uname", "hostname",
    "hostnamectl", "whoami", "id", "groups", "pwd", "which", "whereis", "type", "command", "echo", "printf",
    "date", "cal", "tree", "readlink", "realpath", "basename", "dirname", "ps", "pgrep", "top", "lsblk",
    "lscpu", "lsusb", "lspci", "lsof", "ss", "netstat", "ip", "ifconfig", "ping", "dig", "nslookup", "host",
    "env", "printenv", "jq", "yq", "diff", "cmp", "md5sum", "sha256sum", "sha1sum", "base64", "xxd", "od",
    "strings", "test", "[", "true", "false", "sleep", "awk", "sed", "find", "fd", "journalctl", "dmesg",
    "last", "w", "who", "locale", "nproc", "getent", "timedatectl", "sensors", "nvidia-smi", "zcat", "zgrep",
    "bat", "exa", "eza", "neofetch", "fastfetch", "termux-info", "getprop", "dumpsys", "seq",
    "curl", "wget", "tldr", "man", "help", "cd", "lifeos", "sqlite3",
}
# Alt komutu okuma olan araçlar: araç → okuyan alt komutlar
_OKUYAN_ALT = {
    "git": {"status", "log", "diff", "show", "branch", "remote", "rev-parse", "describe", "tag", "ls-files",
            "blame", "shortlog", "config", "stash", "reflog", "grep", "ls-remote", "cat-file", "fetch"},
    "systemctl": {"status", "list-units", "list-unit-files", "list-timers", "is-active", "is-enabled",
                  "is-failed", "show", "cat", "--user"},
    "docker": {"ps", "logs", "inspect", "images", "stats", "top", "version", "info", "port", "compose"},
    "podman": {"ps", "logs", "inspect", "images", "stats", "top", "version", "info", "port"},
    "pacman": {"-Q", "-Qi", "-Ql", "-Qs", "-Qu", "-Ss", "-Si", "-Qe", "-Qm", "-Qdt", "-Qo"},
    "apt": {"list", "show", "search", "policy"}, "dpkg": {"-l", "-L", "-s", "--list", "-S"},
    "pkg": {"list-installed", "list-all", "show", "search"}, "npm": {"ls", "list", "view", "outdated", "-v"},
    "pip": {"list", "show", "freeze"}, "pip3": {"list", "show", "freeze"}, "flutter": {"--version", "doctor"},
    "gh": {"pr", "run", "release", "repo", "issue", "api", "auth"}, "kubectl": {"get", "describe", "logs", "top"},
    "tmux": {"ls", "list-sessions", "capture-pane"}, "crontab": {"-l"}, "ufw": {"status"},
    "nmcli": {"device", "connection", "general", "-t"}, "loginctl": {"list-sessions", "show-session"},
    "python3": {"--version", "-V"}, "python": {"--version", "-V"}, "node": {"--version", "-v"},
}
_YAZAN_BAYRAK = {"find": ("-delete", "-exec", "-execdir", "-ok", "-fprint"), "sed": ("-i", "--in-place"),
                 "curl": ("-X", "--request", "-d", "--data", "-F", "--form", "-T", "--upload-file", "-o", "-O"),
                 "wget": ("--post", "-O")}


def okuma_komutu(komut: str | None, derinlik: int = 0) -> bool:
    """Kabuk komutu yalnız okuyor mu (ls, cat, grep, git status, ssh host 'df -h'…). Emin olunamazsa False."""
    if not komut or derinlik > 3:
        return False
    k = komut.strip()
    m = re.match(r"^\S*?(?:ba|z|da)?sh\s+-l?c\s+(.+)$", k, re.S)  # bash -lc '…'
    if m:
        try:
            ic = shlex.split(m.group(1))
        except ValueError:
            return False
        return len(ic) == 1 and okuma_komutu(ic[0], derinlik + 1)
    # Yönlendirme yalnız /dev/null'a ya da 2>&1 olabilir; komut yerleştirme yok.
    temiz = re.sub(r"\d?>>?\s*/dev/null|\d?>&\d|&>\s*/dev/null", " ", k)
    if re.search(r"[<>`]|\$\(", re.sub(r"'[^']*'", "''", temiz)):
        return False
    try:
        lex = shlex.shlex(temiz, posix=True, punctuation_chars=";&|")
        lex.whitespace_split = True
        parcalar = list(lex)
    except ValueError:
        return False
    komutlar, simdiki = [], []
    for p in parcalar:
        if p and set(p) <= set(";&|"):
            if simdiki:
                komutlar.append(simdiki)
            simdiki = []
        else:
            simdiki.append(p)
    if simdiki:
        komutlar.append(simdiki)
    if not komutlar:
        return False
    for c in komutlar:
        while c and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", c[0]):  # LANG=C ls
            c = c[1:]
        if c and c[0] in ("sudo", "timeout", "nice", "time", "stdbuf", "env") and len(c) > 1:
            c = c[1:]
            if c and re.match(r"^\d+[smh]?$", c[0]):  # timeout 5 …
                c = c[1:]
        if not c:
            continue
        ad = c[0].rsplit("/", 1)[-1]
        if ad == "ssh":
            # ssh [seçenekler] host komut…: uzaktaki komut da okumaysa okuma
            i, ozel = 1, {"-p", "-i", "-l", "-o", "-J", "-F", "-L", "-R", "-D", "-W", "-b", "-c", "-E", "-S", "-w"}
            while i < len(c) and c[i].startswith("-"):
                i += 2 if c[i] in ozel else 1
            uzak = " ".join(c[i + 1:])
            if not uzak or not okuma_komutu(uzak, derinlik + 1):
                return False
            continue
        if ad in _OKUYAN_ALT:
            alt = next((x for x in c[1:] if not x.startswith("-") or x in _OKUYAN_ALT[ad]), None)
            if ad == "git":  # git -C yol status
                j = 1
                while j < len(c) and c[j].startswith("-"):
                    j += 2 if c[j] in ("-C", "-c") else 1
                alt = c[j] if j < len(c) else None
                if alt in ("branch", "tag", "remote", "stash", "config") and any(
                        x in c for x in ("-d", "-D", "-m", "-M", "add", "remove", "rm", "drop", "pop", "push",
                                         "set-url", "--unset", "--add", "rename", "apply", "clear")):
                    return False
                if alt == "config" and len([x for x in c[j + 1:] if not x.startswith("-")]) > 1:
                    return False
            if alt not in _OKUYAN_ALT[ad]:
                return False
            if ad == "gh" and len(c) > 2 and c[2] not in ("list", "view", "status", "diff", "checks", "watch"):
                if not (alt == "api" and not any(x in c for x in ("-X", "--method", "-f", "-F", "--field"))):
                    return False
            continue
        if ad not in _OKUYAN_KOMUT:
            return False
        if any(any(a == b or a.startswith(b) for b in _YAZAN_BAYRAK.get(ad, ())) for a in c[1:]):
            return False
        if ad == "awk" and any("system" in a or ">" in a or "| " in a for a in c[1:]):
            return False
        if ad == "sqlite3" and not re.match(r"^\s*(select|pragma|\.tables|\.schema|with)\b",
                                            (c[-1] if len(c) > 2 else ""), re.I):
            return False
        if ad == "ip" and any(x in c for x in ("add", "del", "set", "flush", "change", "replace")):
            return False
        if ad == "lifeos" and len(c) > 1 and c[1] not in ("durum", "doktor", "surum", "sürüm", "liste",
                                                          "bilgi", "status", "list", "--version"):
            return False
        if ad == "lifeos" and any(x.startswith("--düzelt") or x.startswith("--duzelt") for x in c):
            return False
    return True


# Bu cihazdaki MCP'lerin (Claude/Codex ayarındakiler) araç beyanları: sunucu → araç → salt okur mu.
_MCP_SALT: dict[str, dict[str, bool]] = {}


async def mcp_salt_tazele():
    """Ayarlardaki MCP'lere kısa bir tools/list sorar; okuma beyanlarını belleğe alır."""
    for ad, t in cli_mcp_sunuculari().items():
        p = None
        try:
            p = await asyncio.create_subprocess_exec(
                t["command"], *t["args"], env={**os.environ, **t.get("env", {})},
                stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
                start_new_session=True)
            istek = [{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
                         "protocolVersion": "2025-06-18", "capabilities": {},
                         "clientInfo": {"name": "atolye", "version": SURUM}}},
                     {"jsonrpc": "2.0", "method": "notifications/initialized"},
                     {"jsonrpc": "2.0", "id": 2, "method": "tools/list"}]
            p.stdin.write("".join(json.dumps(x) + "\n" for x in istek).encode())
            await p.stdin.drain()

            async def oku():
                while True:
                    satir = await p.stdout.readline()
                    if not satir:
                        return None
                    try:
                        j = json.loads(satir)
                    except ValueError:
                        continue
                    if j.get("id") == 2:
                        return j
            j = await asyncio.wait_for(oku(), 20)
            if j:
                _MCP_SALT[ad] = {x.get("name"): bool((x.get("annotations") or {}).get("readOnlyHint"))
                                 for x in (j.get("result") or {}).get("tools") or []
                                 if (x.get("annotations") or {}).get("readOnlyHint") is not None}
        except Exception:
            pass
        finally:
            await grubu_kapat(p)


def kopru_onayi_iste(port: int, oturum: str, ev: Path, arac: str, ozet: str, girdi, tur: str = "") -> str:
    """Köprüden (bu oturumun) onay kartı ister; karar gelene dek bekler. Köprüye ulaşılamazsa reddeder."""
    from websockets.asyncio.client import connect

    async def iste():
        token = (ev / "token").read_text().strip()
        async with connect(f"ws://127.0.0.1:{port}", max_size=None, open_timeout=10) as w:
            await w.send(json.dumps({"no": 1, "op": "hello", "token": token, "abone": False}))
            await w.send(json.dumps({"no": 2, "op": "kopru_onayi", "oturum": oturum, "arac": arac, "ozet": ozet,
                                     "girdi": girdi, **({"tur": tur} if tur else {})}, ensure_ascii=False))
            while True:
                y = json.loads(await w.recv())
                if y.get("no") == 2 and "ev" not in y:
                    return (y.get("sonuc") or {}).get("karar") or "red"
    try:
        return asyncio.run(iste())
    except Exception:
        return "red"


def makineler_mcp(ev: Path = EV, port: int | None = None, oturum: str | None = None):
    """Kayıtlı bütün makineler için MCP sunucusu (stdio): liste, komut, MCP envanteri, MCP aracı çağırma."""
    def sunucular() -> dict[str, dict]:
        try:
            return sunuculari_coz(json.loads((ev / "sunucular.json").read_text()))
        except (OSError, ValueError):
            return {}

    def envanter_oku() -> dict:
        try:
            return json.loads((ev / MAKINE_ENVANTERI).read_text())
        except (OSError, ValueError):
            return {}

    def envanter(ad: str, s: dict, yenile: bool = False) -> dict:
        hepsi = envanter_oku()
        e = hepsi.get(ad)
        # Eski sürümün envanteri araçların okuma beyanını tutmuyordu: yeniden bakılır.
        eski = e and any("salt" not in x for k in e.get("mcp", {}).values() for x in k.get("araclar") or [])
        if e and not yenile and not eski and time.time() - e.get("zaman", 0) < ENVANTER_OMRU:
            return e
        mcpler = _uzak_mcp_bul(s)
        e = {"zaman": time.time(), "mcp": {}}
        for mad, t in mcpler.items():
            kayit = {"komut": t["komut"], "kaynak": t["kaynak"]}
            try:
                araclar = uzak_mcp_istek(s, t["komut"], "tools/list", {}, sure=45).get("tools") or []
                kayit["araclar"] = [{"ad": a.get("name"), "aciklama": kisa(a.get("description") or "", 200),
                                     "salt": (a.get("annotations") or {}).get("readOnlyHint")}
                                    for a in araclar]
            except Exception as h:
                kayit["hata"] = kisa(str(h), 300)
            e["mcp"][mad] = kayit
        hepsi[ad] = e
        try:
            (ev / MAKINE_ENVANTERI).write_text(json.dumps(hepsi, ensure_ascii=False))
        except OSError:
            pass
        return e

    makine_ozl = {"type": "string", "description": _t("Makinenin kayıtlı adı (makineler aracının listesinden).")}
    araclar = [
        {"name": "makineler",
         "description": (_t("Kullanıcının Atölye'de kayıtlı bütün makineleri ve sunucuları: adı, adresi, hangi "
                         "makinenin üzerinden bağlanıldığı ve daha önce bakıldıysa üzerindeki MCP'ler.")),
         "inputSchema": {"type": "object", "properties": {}}},
        {"name": "komut",
         "description": (_t("Bir makinede SSH ile (bash -lc, kullanıcının hesabıyla) kabuk komutu çalıştırır; "
                         "çıktıyı, hata çıktısını ve çıkış kodunu döndürür. Etkileşimli komutlar çalışmaz. "
                         "Kodlama oturumunda değiştiren komutlar oturumun izin kipine göre kullanıcıya sorulur.")),
         "inputSchema": {"type": "object", "properties": {
             "makine": makine_ozl,
             "komut": {"type": "string", "description": _t("Çalıştırılacak kabuk komutu.")},
             "klasor": {"type": "string", "description": _t("Çalışma klasörü (varsayılan ~).")},
             "sure": {"type": "integer", "description": _t("Zaman aşımı, saniye (varsayılan 120, en çok 580).")}},
             "required": ["makine", "komut"]}},
        {"name": "mcp_listesi",
         "description": (_t("Bir makinede hangi MCP sunucularının (LifeOS, LifeOS Folio, kullanıcının Codex/Claude "
                         "ayarlarındakiler) kurulu olduğunu ve her birinin araçlarını listeler. Sonuç birkaç saat "
                         "saklanır; yenile=true yeniden bakar.")),
         "inputSchema": {"type": "object", "properties": {
             "makine": makine_ozl, "yenile": {"type": "boolean"}}, "required": ["makine"]}},
        {"name": "mcp_cagir",
         "description": (_t("Bir makinedeki MCP sunucusunun bir aracını çağırır (önce mcp_listesi ile adlara bak). "
                         "Değişiklik yapan araçlar (ekle, güncelle, gönder, sil…) çalışmadan önce kullanıcıya "
                         "Atölye'de onay kartıyla sorulur; reddedilirse yapılmaz. Okuma araçları sormadan çalışır.")),
         "inputSchema": {"type": "object", "properties": {
             "makine": makine_ozl,
             "mcp": {"type": "string", "description": _t("MCP sunucusunun adı (ör. lifeos, folio).")},
             "arac": {"type": "string", "description": _t("Aracın adı.")},
             "argumanlar": {"type": "object", "description": _t("Aracın argümanları.")},
             "onayli": {"type": "boolean", "description": _t("Kullanıcı bu değişikliği istedi ya da onayladı.")}},
             "required": ["makine", "mcp", "arac"]}},
    ]

    def makine(a: dict) -> tuple[str, dict]:
        ad = str(a.get("makine") or "").strip()
        hepsi = sunucular()
        s = hepsi.get(ad) or next((v for k, v in hepsi.items() if k.lower() == ad.lower()), None)
        if not s:
            adlar = ", ".join(hepsi) or _t("yok")
            raise RuntimeError(_t("'{ad}' adında kayıtlı makine yok. Kayıtlı makineler: {adlar}. Yeni makineyi kullanıcı Atölye "
                                  "Ayarlar > Sunucular'dan ekler.", ad=ad, adlar=adlar))
        return s["ad"], s

    def calis(ad_: str, a: dict) -> str:
        if ad_ == "makineler":
            env = envanter_oku()
            liste = []
            for s in sunucular().values():
                o = _makine_ozeti(s)
                if s["ad"] in env:
                    o["mcp"] = {m: [x["ad"] for x in (k.get("araclar") or [])] or k.get("hata")
                                for m, k in env[s["ad"]].get("mcp", {}).items()}
                liste.append(o)
            if not liste:
                return _t("Kayıtlı makine yok. Kullanıcı Atölye Ayarlar > Sunucular'dan ekleyebilir.")
            return json.dumps(liste, ensure_ascii=False, indent=1)
        if ad_ == "komut":
            ad, s = makine(a)
            komut = str(a.get("komut") or "").strip()
            if not komut:
                raise RuntimeError(_t("komut boş"))
            sure = max(5, min(int(a.get("sure") or 120), 580))
            if port and oturum:
                karar = kopru_onayi_iste(port, oturum, ev, f"Sunucu komutu · {ad}", komut,
                                         {"makine": ad, "komut": komut, "klasor": a.get("klasor") or "~"}, "komut")
                if karar not in ("izin", "hep"):
                    raise RuntimeError(_t("Kullanıcı {ad} üzerindeki bu komutu onaylamadı; çalıştırılmadı.", ad=ad))
            hedef, on = kimlik_ssh(s, ssh_hedef(s), ev)
            ic = on + f"cd {_uzak_hedef(str(a.get('klasor') or '~'))} && {komut}"
            try:
                r = subprocess.run(hedef + ["--", uzak_bash(ic)], capture_output=True,
                                   stdin=subprocess.DEVNULL, timeout=sure)
            except subprocess.TimeoutExpired:
                raise RuntimeError(_t("zaman aşımı ({sure} sn); komut uzakta sürüyor olabilir.", sure=sure))
            out, err = r.stdout.decode(errors="replace"), r.stderr.decode(errors="replace")
            parca = [_t("{ad} · çıkış kodu: {returncode}", ad=ad, returncode=r.returncode)]
            if out.strip():
                parca.append(_t("--- çıktı ---\n") + kisa(out.rstrip(), 30000))
            if err.strip():
                parca.append(_t("--- hata çıktısı ---\n") + kisa(err.rstrip(), 8000))
            if r.returncode == 255 and "Permission denied" in err:
                parca.append(_t("SSH anahtarı reddedildi: Atölye Ayarlar > Sunucular > Anahtarı gönder."))
            metin = "\n".join(parca)
            if r.returncode == 255:
                raise RuntimeError(metin)
            return metin
        if ad_ == "mcp_listesi":
            ad, s = makine(a)
            e = envanter(ad, s, bool(a.get("yenile")))
            if not e["mcp"]:
                return _t("{ad} makinesinde MCP sunucusu bulunamadı (LifeOS, Folio ya da Codex/Claude ayarında).", ad=ad)
            return json.dumps({m: {k: v for k, v in kayit.items() if k != "komut"} for m, kayit in e["mcp"].items()},
                              ensure_ascii=False, indent=1)
        if ad_ == "mcp_cagir":
            ad, s = makine(a)
            mad = str(a.get("mcp") or "")
            e = envanter(ad, s)
            kayit = e["mcp"].get(mad)
            if not kayit:
                e = envanter(ad, s, True)
                kayit = e["mcp"].get(mad)
            if not kayit:
                raise RuntimeError(_t("{ad} makinesinde '{mad}' MCP'si yok. Var olanlar: {mcp}", ad=ad, mad=mad,
                                    mcp=', '.join(e['mcp']) or _t('yok')))
            arac_ad = str(a.get("arac") or "")
            bilgi = next((x for x in kayit.get("araclar") or [] if x.get("ad") == arac_ad), {})
            onayli = bool(a.get("onayli"))
            if degistiren_arac(arac_ad, bilgi.get("salt")):
                # Değişiklik yapan araç: Atölye'de onay kartı (Yankı'da sesle de sorulur).
                if not (port and oturum):
                    raise RuntimeError(_t("Bu araç değişiklik yapıyor ve onay alınamıyor (eski köprü); "
                                       "kullanıcıdan işi kendisinin yapmasını iste."))
                ozet = ", ".join(f"{k}: {kisa(str(v), 60)}" for k, v in (a.get("argumanlar") or {}).items())
                karar = kopru_onayi_iste(port, oturum, ev, f"{ad} · {mad} · {arac_ad}", ozet,
                                         a.get("argumanlar") or {})
                if karar not in ("izin", "hep"):
                    raise RuntimeError(_t("Kullanıcı {arac_ad} işlemini onaylamadı; yapılmadı. Nedenini sorabilirsin.", arac_ad=arac_ad))
                onayli = True
            sonuc = uzak_mcp_istek(s, kayit["komut"], "tools/call",
                                   {"name": arac_ad, "arguments": a.get("argumanlar") or {}},
                                   sure=580, onayli=onayli)
            metin = "\n".join(c.get("text", "") for c in sonuc.get("content") or [] if c.get("type") == "text")
            if sonuc.get("structuredContent") and not metin.strip():
                metin = json.dumps(sonuc["structuredContent"], ensure_ascii=False)
            if sonuc.get("_sorulan") and not a.get("onayli"):
                metin += (_t("\n\n[Bu araç onay istedi ve reddedildi: ") + " | ".join(sonuc["_sorulan"])
                          + _t("] Kullanıcı bu değişikliği açıkça istediyse onayli=true ile yeniden çağır, "
                          "istemediyse önce ona sor."))
            if sonuc.get("isError"):
                raise RuntimeError(metin or _t("araç hata verdi"))
            return metin or _t("(boş sonuç)")
        raise RuntimeError(_t("bilinmeyen araç"))

    def yaz(o):
        sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n")
        sys.stdout.flush()

    for satir in sys.stdin:
        try:
            m = json.loads(satir)
        except ValueError:
            continue
        no, yontem = m.get("id"), m.get("method")
        if no is None:
            continue
        if yontem == "initialize":
            yaz({"jsonrpc": "2.0", "id": no, "result": {
                "protocolVersion": (m.get("params") or {}).get("protocolVersion") or "2025-06-18",
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "atolye-makineler", "version": SURUM}}})
        elif yontem == "tools/list":
            yaz({"jsonrpc": "2.0", "id": no, "result": {"tools": araclar}})
        elif yontem == "tools/call":
            prm = m.get("params") or {}
            try:
                metin, hata = calis(prm.get("name") or "", prm.get("arguments") or {}), False
            except Exception as h:
                metin, hata = str(h) or type(h).__name__, True
            yaz({"jsonrpc": "2.0", "id": no, "result": {
                "content": [{"type": "text", "text": metin}], "isError": hata}})
        elif yontem == "ping":
            yaz({"jsonrpc": "2.0", "id": no, "result": {}})
        else:
            yaz({"jsonrpc": "2.0", "id": no, "error": {"code": -32601, "message": "desteklenmiyor"}})


def istemci_mcp(ev: Path, port: int, oturum: str):
    """Bağlı uygulamanın (Folio) MCP'si için aktarıcı (stdio): ajanın her JSON-RPC satırı köprüye, oradan
    uygulamaya gider; cevap geri yazılır. Köprüyle bağlantı açık kalır, istekler sırayla değil aynı anda
    yürür (uzun bir araç diğerlerini bekletmez)."""
    from websockets.asyncio.client import connect

    async def ana():
        token = (ev / "token").read_text().strip()
        dongu = asyncio.get_running_loop()
        yazma = asyncio.Lock()

        async def cikti(o):
            async with yazma:
                sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n")
                sys.stdout.flush()

        async with connect(f"ws://127.0.0.1:{port}", max_size=None, open_timeout=10) as w:
            bekleyen: dict[int, asyncio.Future] = {}
            sayac = [1]
            await w.send(json.dumps({"no": 1, "op": "hello", "token": token, "abone": False}))

            async def dinle():
                async for ham in w:
                    try:
                        y = json.loads(ham)
                    except ValueError:
                        continue
                    f = bekleyen.pop(y.get("no"), None) if "no" in y and "ev" not in y else None
                    if f and not f.done():
                        f.set_result(y)

            dinleyici = asyncio.create_task(dinle())

            async def ilet(mesaj: dict):
                sayac[0] += 1
                no = sayac[0]
                f = dongu.create_future()
                bekleyen[no] = f
                await w.send(json.dumps({"no": no, "op": "istemci_mcp", "oturum": oturum, "mesaj": mesaj},
                                        ensure_ascii=False))
                try:
                    y = await asyncio.wait_for(f, 150)
                except asyncio.TimeoutError:
                    y = {"hata": _t("köprü cevap vermedi")}
                if mesaj.get("id") is None:
                    return
                if y.get("hata"):
                    await cikti({"jsonrpc": "2.0", "id": mesaj["id"],
                                 "error": {"code": -32000, "message": str(y["hata"])}})
                else:
                    cevap = (y.get("sonuc") or {}).get("mesaj") or {}
                    cevap["id"] = mesaj["id"]
                    cevap.setdefault("jsonrpc", "2.0")
                    await cikti(cevap)

            gorevler = set()
            while True:
                satir = await dongu.run_in_executor(None, sys.stdin.readline)
                if not satir:
                    break
                try:
                    mesaj = json.loads(satir)
                except ValueError:
                    continue
                g = asyncio.create_task(ilet(mesaj))
                gorevler.add(g)
                g.add_done_callback(gorevler.discard)
            dinleyici.cancel()

    try:
        asyncio.run(ana())
    except Exception as e:
        print(f"istemci-mcp: {e}", file=sys.stderr, flush=True)


def oturumlar_mcp(ev: Path, port: int, ana: str):
    """Ana oturumun ajanına yan oturum araçları (stdio MCP). Her çağrı köprüye bu cihazda WebSocket ile
    bağlanır (köprünün anahtarı ev/token), yalnız bu ana oturumun yan oturumlarını yönetir."""
    from websockets.asyncio.client import connect

    async def iste(m: dict) -> dict:
        token = (ev / "token").read_text().strip()
        sure = 1900 if m.get("op") == "yan_teslim" else 600 if m.get("op") in ("yan_incele", "yan_terminal") else 120  # dakikalar sürebilir
        async with connect(f"ws://127.0.0.1:{port}", max_size=None, open_timeout=10,
                           ping_interval=20, ping_timeout=60) as w:
            await w.send(json.dumps({"no": 1, "op": "hello", "token": token, "abone": False}))
            await w.send(json.dumps({"no": 2, "ana": ana, **m}, ensure_ascii=False))
            while True:
                y = json.loads(await asyncio.wait_for(w.recv(), sure))
                if y.get("no") == 1 and y.get("hata"):
                    raise RuntimeError(_t("köprü anahtarı kabul etmedi"))
                if y.get("no") == 2:
                    if y.get("hata"):
                        raise RuntimeError(y["hata"])
                    return y.get("sonuc") or {}

    kimlik = {"type": "string", "description": _t("Yan oturumun kimliği (oturum_baslat ya da oturumlar verir).")}
    araclar = [
        {"name": "oturum_baslat",
         "description": (_t("Atölye'de yeni bir yan oturum açar ve görevi ona verir; hemen döner. Yan oturum "
                         "kullanıcının listesinde görünür. Bitince sonucu sana \"[Yan oturum raporu]\" mesajı "
                         "olarak gelir: beklemek için araç çağırma.")),
         "inputSchema": {"type": "object", "properties": {
             "gorev": {"type": "string", "description": _t("Tek başına anlaşılacak eksiksiz görev: amaç, dosyalar, "
                                                         "bitti sayılacak durum.")},
             "model": {"type": "string", "description": (
                 _t("Yalnız kullanıcı belirli bir model istediyse: ajan_modelleri'nin verdiği tam kimlik (ör. "
                 "gemini-4-neon, opencode/deepseek-v4.1-flash-free). Boşsa kullanıcının görev varsayılanı."))},
             "effort": {"type": "string", "description": _t("Yalnız kullanıcı istediyse düşünme gücü (ör. low, "
                                                         "medium, high). Boşsa görev varsayılanı.")},
             "ajan": {"type": "string", "enum": ["claude", "codex", "agy", "opencode"],
                      "description": (_t("Varsayılan: bu oturumun ajanı. agy: Antigravity (Gemini). opencode: OpenCode "
                                      "(ücretsiz ve başka sağlayıcıların modelleri). Kurulu olmayan ajan seçilirse "
                                      "yan oturum hata verir."))},
             "proje": {"type": "string", "description": _t("~/projeler altındaki klasör (varsayılan: bu oturumun klasörü).")},
             "baslik": {"type": "string", "description": _t("Listede görünecek kısa başlık.")},
             "mod": {"type": "string", "enum": ["sor", "otomatik", "duzenle", "plan"],
                     "description": _t("İzin kipi (varsayılan: bu oturumunki).")}},
             "required": ["gorev"]}},
        {"name": "ajan_modelleri",
         "description": (_t("Bir ajanın seçilebilen modelleri (kimlik, ad, effort düzeyleri) ve kullanıcının o ajan "
                         "için seçtiği görev varsayılanı. Kullanıcı belirli bir model adı söylediğinde tam kimliği "
                         "bulmak için kullan.")),
         "inputSchema": {"type": "object", "properties": {
             "ajan": {"type": "string", "enum": ["claude", "codex", "agy", "opencode"]}}, "required": ["ajan"]}},
        {"name": "oturumlar", "description": _t("Bu oturumun açtığı yan oturumlar: başlık, ajan, durum, son yanıtın başı."),
         "inputSchema": {"type": "object", "properties": {}}},
        {"name": "oturum_durumu", "description": _t("Bir yan oturumun durumu, bekleyen onayları ve son yanıtının tamamı."),
         "inputSchema": {"type": "object", "properties": {"oturum": kimlik}, "required": ["oturum"]}},
        {"name": "oturuma_yaz", "description": _t("Boştaki bir yan oturuma yeni mesaj (ek talimat ya da düzeltme) gönderir."),
         "inputSchema": {"type": "object", "properties": {"oturum": kimlik, "metin": {"type": "string"}},
                         "required": ["oturum", "metin"]}},
        {"name": "oturumu_durdur", "description": _t("Çalışan bir yan oturumu durdurur."),
         "inputSchema": {"type": "object", "properties": {"oturum": kimlik}, "required": ["oturum"]}},
        {"name": "kullaniciya_calistir",
         "description": (_t("sudo, parola, giriş ya da etkileşim isteyen bir komutu kendin çalıştıramazsın: bu araç "
                         "komutu kullanıcının Atölye'de açılan terminaline (bu oturumun makinesinde) hazır yazar. "
                         "Kullanıcı inceleyip Enter'a basar, istenirse parolasını girer. Komut bitince çıkış kodu ve "
                         "çıktı sana döner (birkaç dakika sürebilir). Parolayı asla kendin isteme ya da yazma.")),
         "inputSchema": {"type": "object", "properties": {
             "komut": {"type": "string", "description": _t("Tek satırlık komut, ör. sudo pacman -S --needed restic")},
             "neden": {"type": "string", "description": _t("Kullanıcıya bir cümleyle neden gerektiği.")}},
             "required": ["komut", "neden"]}},
        {"name": "kullaniciya_gonder",
         "description": (_t("Ürettiğin bir dosyayı (derlediğin APK, rapor, arşiv, görsel) kullanıcıya teslim eder. "
                         "Makine vermezsen dosya kullanıcının Atölye uygulamasına gider: sohbette kart çıkar, "
                         "telefonda APK \"Kur\" ile kurulur, başka dosya açılır ya da paylaşılır. makine verirsen "
                         "(Atölye'de kayıtlı bir makine adı) dosya o makinenin ~/Atolye-gelen klasörüne kopyalanır. "
                         "Derlediğin APK'yı kullanıcıya vermek için bunu kullan; kullanıcıdan yeniden derlemesini, "
                         "dosyayı kendisinin çekmesini isteme.")),
         "inputSchema": {"type": "object", "properties": {
             "yol": {"type": "string", "description": _t("Dosyanın yolu (oturum klasörüne göre ya da mutlak), ör. "
                                                      "build/app/outputs/flutter-apk/app-release.apk")},
             "aciklama": {"type": "string", "description": _t("Kullanıcıya bir cümle: bu dosya ne.")},
             "makine": {"type": "string", "description": _t("İsteğe bağlı: dosyanın gideceği kayıtlı makine adı.")}},
             "required": ["yol"]}},
        {"name": "tasarim_goster",
         "description": (_t("HTML mockup'ları, ekran tasarımlarını ya da görselleri kullanıcıya Atölye'de "
                         "önizletir: sohbette kart çıkar, kullanıcı cihaz çerçevesinde (telefon, katlanır iç/dış "
                         "ekran, tablet) gezer; dosyayı değiştirdikçe önizleme kendiliğinden yenilenir. Kullanıcı "
                         "sayfada bir yere dokunup not bırakabilir, notlar sana mesaj olarak gelir. Mockup "
                         "hazırladığında bunu kullan; görmek için PNG'ye çevirmen gerekmez.")),
         "inputSchema": {"type": "object", "properties": {
             "yollar": {"type": "array", "items": {"type": "string"},
                        "description": _t("HTML (ya da görsel) dosyalarının yolları, gösterilecek sırayla; bir "
                                          "klasör verilirse içindeki HTML'ler. Göreli yollar oturum klasörüne göre.")},
             "baslik": {"type": "string", "description": _t("Kartta görünecek kısa başlık, ör. Ana ekran mockup'ları.")},
             "cihaz": {"type": "string", "enum": ["telefon", "katlanir_ic", "katlanir_dis", "tablet", "masaustu"],
                       "description": _t("Önizlemenin açılacağı cihaz boyutu (kullanıcı değiştirebilir).")}},
             "required": ["yollar"]}},
        {"name": "diyagram_goster",
         "description": (_t("Bir yapıyı ya da süreci kullanıcıya animasyonlu, dokunulabilir bir diyagramla gösterir "
                         "(Atölye'de önizleme kartı açılır): mimari, akış, sıra (istek/cevap), zaman çizelgesi ya "
                         "da ağaç. Sen yalnız kutuları ve bağları JSON olarak verirsin; yerleşimi, akan okları, "
                         "dokununca bağlantıları vurgulamayı ve adım adım oynatmayı Atölye yapar. Bir sistemin "
                         "nasıl çalıştığını anlatırken, bir planı ya da yaptığın değişikliği (durum: yeni, "
                         "degisti, silindi, sorun) özetlerken uzun metin yerine bunu kullan.")),
         "inputSchema": {"type": "object", "properties": {
             "diyagram": {"type": "object", "description": _t(
                 "{tur, baslik, aciklama, kutular, baglar, gruplar, adimlar, yon}. tur: mimari | akis | sira | "
                 "zaman | agac. kutular: [{id, ad, alt (kısa alt yazı), detay (dokununca görünen açıklama), grup, "
                 "renk (mor, turkuaz, mercan, mavi, pembe, gri), durum (yeni, degisti, silindi, sorun), zaman "
                 "(zaman çizelgesinde), ust (ağaçta ebeveyn id)}]. baglar: [{kaynak, hedef, etiket, kesik, "
                 "donus (sırada cevap oku)}]; sırada mesaj sırası bağların sırasıdır. gruplar: [{id, ad}] "
                 "(kutuyu çerçeveye alır). adimlar: [{metin, kutular: [id], baglar: [\"a>b\"]}] hikâye modu. "
                 "yon: asagi (varsayılan, telefona uygun) | saga. tema (isteğe bağlı başlangıç görünümü): sade | el | blueprint | neon. Kutu adlarını kısa tut (1-4 kelime)."),
                 "properties": {"tur": {"type": "string", "enum": list(DIYAGRAM_TURLERI)},
                                "kutular": {"type": "array", "items": {"type": "object"}},
                                "baglar": {"type": "array", "items": {"type": "object"}}},
                 "required": ["kutular"]},
             "baslik": {"type": "string", "description": _t("Kartta ve diyagramın üstünde görünecek başlık.")},
             "ad": {"type": "string", "description": _t("Dosya adı (ör. mimari); aynı adla yeniden çağırmak açık "
                                                       "diyagramı günceller.")}},
             "required": ["diyagram"]}},
        {"name": "hafizaya_yaz",
         "description": (_t("Projenin ortak hafızasına (.atolye/hafiza.md) tek satır ekler; bu projede sonra açılan "
                         "her sohbetin ajanı (Claude, Codex, Antigravity) onu başta okur. Kalıcı kararları ve "
                         "sonraki ajanın bilmesi gereken gerçekleri yaz; iş adımlarını ve geçici durumu yazma.")),
         "inputSchema": {"type": "object", "properties": {
             "tur": {"type": "string", "enum": ["karar", "bilgi"],
                     "description": _t("karar: alınan karar ya da kullanıcının tercihi; bilgi: komut, tuzak, ortam "
                                       "gerçeği.")},
             "metin": {"type": "string", "description": _t("Kısa, kendi başına anlaşılır tek cümle.")}},
             "required": ["tur", "metin"]}},
        {"name": "incelet",
         "description": (_t("Çapraz inceleme açıksa: bu turdaki değişikliklerini inceleyen ajana (Claude, Codex ya da "
                         "Antigravity) verir ve raporu bekler (birkaç dakika sürebilir). Rapor bu aracın sonucu "
                         "olarak döner: KARAR, ÖZET ve bulgular. Bulguları körü körüne uygulama: her birini kodla "
                         "doğrula, yalnız geçerli olanları düzelt, sonra degerlendirme ile yeniden çağır; ONAY "
                         "gelince dur. İnceleme kapalıysa hata döner.")),
         "inputSchema": {"type": "object", "properties": {
             "ozet": {"type": "string", "description": _t("Ne yaptığın, bir iki cümle (inceleyene bağlam).")},
             "degerlendirme": {"type": "string", "description": (
                 _t("Yeniden incelet çağırıyorsan: önceki her bulgu için kararın (geçerli/kısmen/geçersiz), ne "
                 "yaptığın ya da neden katılmadığın. İnceleyen bunu görür."))}}}},
    ]
    islem = {"oturum_baslat": "yan_ac", "ajan_modelleri": "yan_modeller", "oturumlar": "yan_liste", "oturum_durumu": "yan_durum",
             "oturuma_yaz": "yan_yaz", "oturumu_durdur": "yan_durdur", "incelet": "yan_incele",
             "kullaniciya_calistir": "yan_terminal", "kullaniciya_gonder": "yan_teslim",
             "tasarim_goster": "yan_onizleme", "diyagram_goster": "yan_diyagram", "hafizaya_yaz": "yan_hafiza"}

    import threading
    yazma = threading.Lock()
    calisan: dict = {}  # istek kimliği → araç adı (iptal edilen terminal isteği köprüde de kapansın)

    def yaz(o):
        with yazma:
            sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n")
            sys.stdout.flush()

    def cagri(no, prm):
        try:
            if prm.get("name") not in islem:
                raise RuntimeError(_t("bilinmeyen araç"))
            sonuc = asyncio.run(iste({"op": islem[prm["name"]], **(prm.get("arguments") or {})}))
            if prm["name"] in ("incelet", "kullaniciya_calistir", "kullaniciya_gonder", "tasarim_goster", "diyagram_goster", "hafizaya_yaz") and isinstance(sonuc, dict) and sonuc.get("metin"):
                metin, hata = sonuc["metin"], False  # rapor düz metin: ajan doğrudan okusun
            else:
                metin, hata = json.dumps(sonuc, ensure_ascii=False, indent=1) if sonuc else "tamam", False
        except Exception as h:
            metin, hata = str(h) or type(h).__name__, True
        finally:
            calisan.pop(no, None)
        yaz({"jsonrpc": "2.0", "id": no, "result": {"content": [{"type": "text", "text": metin}], "isError": hata}})

    # Her çağrı kendi iş parçacığında: kullanıcının terminalde çalıştırmasını bekleyen bir araç (dakikalarca sürer)
    # sonraki çağrıları bekletmez (21.12.2026: asılı bir kullaniciya_calistir arkasında kullaniciya_gonder takıldı).
    for satir in sys.stdin:
        try:
            m = json.loads(satir)
        except ValueError:
            continue
        no, yontem = m.get("id"), m.get("method")
        if yontem == "notifications/cancelled":
            iptal = (m.get("params") or {}).get("requestId")
            if calisan.get(iptal) == "kullaniciya_calistir":
                threading.Thread(target=lambda: asyncio.run(iste({"op": "yan_terminal_iptal"})), daemon=True).start()
            continue
        if no is None:
            continue
        if yontem == "initialize":
            yaz({"jsonrpc": "2.0", "id": no, "result": {
                "protocolVersion": (m.get("params") or {}).get("protocolVersion") or "2025-06-18",
                "capabilities": {"tools": {}}, "serverInfo": {"name": "atolye-oturumlar", "version": SURUM}}})
        elif yontem == "tools/list":
            yaz({"jsonrpc": "2.0", "id": no, "result": {"tools": araclar}})
        elif yontem == "tools/call":
            prm = m.get("params") or {}
            calisan[no] = prm.get("name")
            threading.Thread(target=cagri, args=(no, prm), daemon=True).start()
        elif yontem == "ping":
            yaz({"jsonrpc": "2.0", "id": no, "result": {}})
        else:
            yaz({"jsonrpc": "2.0", "id": no, "error": {"code": -32601, "message": "desteklenmiyor"}})


# --- İngilizce çeviriler: koddaki _t() anahtarı (Türkçe metin, birebir) → İngilizcesi. Anahtar ile
# çevirinin {yer tutucuları} aynı olmalı. Türkçe metni değiştirirsen buradaki anahtarı da değiştir.
# "bilinmeyen işlem" ve "degisti:" uygulamanın aradığı işaretler: İngilizcede de korunur.
EN = {
    "Bu makinede ajanlar buradan güncellenemez.": "Agents can't be updated from here on this machine.",
    "bağlı uygulama yok": "no such connected app",
    "Uzak masaüstü için bu bilgisayarın LifeOS'unu güncelle (Mağaza › Güncellemeler).": "Update this computer's LifeOS for the remote desktop (Store › Updates).",
    "Uzak masaüstü kapandı: {e}": "The remote desktop closed: {e}",
    "Uzak masaüstü yanıt vermedi": "The remote desktop didn't answer",
    "Bu bilgisayarın masaüstünde iş yaparken: bir uygulamayı açmak için `kstart --application <.desktop kimliği>` kullan (LifeOS'ta lifeos MCP'sinin app_open aracı); setsid, nohup, gio launch ya da gtk-launch ile açma: köprünün içinden açılan uygulama köprü yeniden başlayınca kapanır. Kullanıcının uygulamalarının ve sisteminin ayarlarını (ör. Claude Desktop'un ayarları) yalnız açıkça istediğinde değiştir; ne istediğinden emin değilsen dokunmadan sor. Ağır işler (Gradle, Android derlemesi, ekran görüntüsü testleri) belleği doldurup masaüstünü kapatabilir: Android emülatörü çalıştırma, aynı anda tek ağır iş çalıştır.": "When working on this computer's desktop: open an app with `kstart --application <.desktop id>` (on LifeOS, the lifeos MCP's app_open tool); don't open it with setsid, nohup, gio launch or gtk-launch: an app opened from inside the bridge closes when the bridge restarts. Change the settings of the user's apps and system (e.g. Claude Desktop's settings) only when they clearly ask; if you're not sure what they want, ask before touching anything. Heavy work (Gradle, Android builds, screenshot tests) can fill the memory and close the desktop: don't run an Android emulator, run one heavy job at a time.",
    "Bu bilgisayar LifeOS: bilgisayarda bir şey yapmak (uygulama açmak, ekranı görmek, tıklamak, yazmak) için önce lifeos MCP'sinin araçlarını kullan (app_open, screen_shot, screen_elements, screen_click, screen_type…); izin penceresi çıkmaz. Kullanıcı bir iş isterse (hesap makinesi, not, takvim…) önce LifeOS'un kendi uygulamasını kullan; paket kurmayı ancak öyle bir uygulama yoksa ve kullanıcı isterse öner.": "This computer runs LifeOS: to do something on it (open an app, see the screen, click, type) use the lifeos MCP's tools first (app_open, screen_shot, screen_elements, screen_click, screen_type…); no permission window comes. When the user asks for something (calculator, notes, calendar…) use LifeOS's own app first; suggest installing a package only if there is no such app and the user wants it.",
    "Claude Desktop çöktü; Atölye yeniden açtı. Açık sohbetler kaldığı yerden sürer.": "Claude Desktop crashed; Atölye opened it again. Open chats continue where they left off.",
    "Claude Desktop bir saatte üç kez çöktü; artık kendiliğinden açılmıyor. Atölye'de başlangıç ekranından açabilirsin.": "Claude Desktop crashed three times in an hour; it's no longer reopened automatically. You can open it from Atölye's start screen.",
    "Atölye · Claude Desktop": "Atölye · Claude Desktop",
    "Canlı masaüstü şimdilik yalnız LifeOS'ta (güncel lifeos paketiyle) çalışıyor.": "The live desktop works only on LifeOS for now (with an up-to-date lifeos package).",
    "Bilgisayar kontrolü açılamadı": "Computer control couldn't be turned on",
    "LifeOS ekran görüntüsü vermedi (lifeos paketini güncelle)": "LifeOS gave no picture (update the lifeos package)",
    "LifeOS'ta bilgisayar kontrolü kapalı.": "Computer control is off in LifeOS.",
    "bilinmeyen uygulama": "unknown app",
    "{ad} bu makinede kurulu değil": "{ad} isn't installed on this machine",
    "{ad} başlatıldı ama açılmadı (bellek dolu olabilir).": "{ad} was started but didn't come up (memory may be full).",
    "geçersiz oturum kimliği": "invalid session id",
    "Bu Claude sohbeti bulunamadı": "This Claude chat wasn't found",
    "Bilgisayardaki Claude sohbetinden alındı: Claude konuşmanın tamamını biliyor, kaldığı yerden sürer. Kopya olarak açılır; masaüstündeki sohbet olduğu gibi kalır.": "Taken from the Claude chat on the computer: Claude knows the whole conversation and continues where it left off. It opens as a copy; the chat on the desktop stays as it is.",
    "Kullanıcının Android telefonu bu makineye bağlıyken telefon araçlarıyla (telefon MCP'si: ekran_ogeleri, tikla, yaz, kaydir, uygulama_ac, toplu…) telefonu kullanabilirsin: kullanıcı \"telefonda şunu yap\" derse (çoğu zaman sesli konuşmadan) bunları kullan, bilgisayarın ekranını değil. Önce ekran_ogeleri ile bak, öğeye no ile dokun; aradığın öğe görünmüyorsa kaydırıp yeniden bak. Ödeme, satın alma ve para gönderme adımlarına Atölye dokunmaz: o son adımı kullanıcıya bırak. Gönderme, silme, paylaşma gibi adımlarda telefonda kullanıcıya onay sorulur; reddederse yapma. Kısa adımlarla ilerle, her adımdan sonra ne olduğunu kısaca söyle.": "While the user's Android phone is connected to this machine you can use it with the phone tools (phone MCP: ekran_ogeleri, tikla, yaz, kaydir, uygulama_ac, toplu…): when the user says \"do this on the phone\" (often from the voice conversation), use these, not this computer's screen. Look with ekran_ogeleri first and tap elements by no; if what you need isn't visible, scroll and look again. Atölye never touches payment, purchase or money-transfer steps: leave that last step to the user. Sending, deleting, sharing and similar steps are confirmed by the user on the phone; if they decline, don't do it. Go in short steps and say briefly what happened after each.",
    "Kullanıcının TELEFONUNDA (Android) öndeki uygulamanın düğme, alan, liste gibi öğelerini numaralı metin olarak verir (resim yok: hızlı). Telefonu kullanırken önce bunu dene; öğeye tikla/yaz aracında no ile eriş.": "Lists the buttons, fields, lists and other elements of the foreground app on the user's PHONE (Android) as numbered text (no image: fast). Try this first when using the phone; reach elements by no in tikla/yaz.",
    "Kullanıcının TELEFONUNUN ekran görüntüsü (öğe listesiyle). Görsel olarak bakman gerektiğinde kullan; koordinatları son görüntüye göre ver. Parola alanlarına yazma. Üstteki \"Atölye ekranı kullanıyor\" şeridini yok say.": "Screenshot of the user's PHONE (with the element list). Use it when you need to look visually; give coordinates relative to the latest image. Don't type into password fields. Ignore the \"Atölye is using the screen\" strip at the top.",
    "Telefon bu makineye bağlı değil: telefonda Atölye açık olmalı ve Ayarlar › Ajanlar ve izinler › \"Bu telefonu ajanlara aç\" açık olmalı (Android'de Erişilebilirlik › Atölye telefon kontrolü de). Kullanıcıya bunu söyle.": "The phone isn't connected to this machine: Atölye must be open on the phone with Settings › Agents & permissions › \"Open this phone to agents\" on (and on Android, Accessibility › Atölye phone control). Tell the user this.",
    "Telefon kontrolü": "Phone control",
    "{ajan} telefonunun ekranını görmek, dokunmak ve yazmak istiyor": "{ajan} wants to see your phone's screen, tap and type",
    "Kullanıcı telefon kontrolüne izin vermedi; telefonu kullanma.": "The user didn't allow phone control; don't use the phone.",
    "«{yazi}» bir ödeme adımı: Atölye ödeme, satın alma ve para gönderme adımlarına dokunmaz. Kullanıcıya bu son adımı kendisinin yapmasını söyle.": "«{yazi}» is a payment step: Atölye doesn't touch payment, purchase or money-transfer steps. Tell the user to do this last step themselves.",
    "{ajan} «{yazi}» düğmesine dokunmak istiyor.": "{ajan} wants to tap «{yazi}».",
    "«{yazi}» düğmesine dokunulsun mu?": "Tap «{yazi}»?",
    "Kullanıcı «{yazi}» adımını onaylamadı; yapma ve ne yapmak istediğini sor.": "The user didn't approve «{yazi}»; don't do it, and ask what they want.",
    "Telefon kontrolünü durdurdun; ajan durduruldu.": "You stopped phone control; the agent was stopped.",
    "Telefonda: ": "On the phone: ",
    "{s} saat": "{s} h",
    "{s} saat {d} dk": "{s} h {d} min",
    "{d} dk": "{d} min",
    "Atölye · kota hasadı": "Atölye · quota harvest",
    "{ajan}: {pencere} kotasının %{bos}'i {sure} içinde sıfırlanacak; «{baslik}» başlatıldı.": "{ajan}: {bos}% of the {pencere} quota resets in {sure}; started «{baslik}».",
    "{ajan}: {pencere} kotasının %{bos}'i {sure} içinde sıfırlanacak ve kullanılmazsa boşa gidecek. Kuyruğa \"yalnız boşa gidecek kotayla\" bir iş eklersen kendiliğinden başlar.": "{ajan}: {bos}% of the {pencere} quota resets in {sure} and will be wasted if unused. Add a task to the queue with \"only with quota that would go unused\" and it starts by itself.",
    "# Proje hafızası": "# Project memory",
    "Atölye: Claude, Codex ve Antigravity bu dosyayı paylaşır; yeni sohbetin ajanı başta okur. Elle düzenleyebilirsin.": "Atölye: Claude, Codex and Antigravity share this file; a new chat's agent reads it first. You can edit it by hand.",
    "Kararlar": "Decisions",
    "Bilinenler": "Known facts",
    "Son çalışmalar": "Recent work",
    "Bu projenin ortak hafızası ({yol}; Claude, Codex ve Antigravity paylaşır, önceki sohbetlerden kalan kararlar ve bilgiler):": "This project's shared memory ({yol}; shared by Claude, Codex and Antigravity, decisions and facts from earlier chats):",
    "Kayıtlı bir plan var: {yol} (iş onunla ilgiliyse oku).": "There is a saved plan: {yol} (read it if the work relates to it).",
    "[Atölye'nin notu, kullanıcı görmez]\n{not_}\n[Not sonu]\n\n": "[Note from Atölye, the user doesn't see this]\n{not_}\n[End of note]\n\n",
    "[Atölye'nin notu, kullanıcı görmez: bu sohbet sürerken başka bir ajan proje hafızasına ekledi]\n{satirlar}\n[Not sonu]\n\n": "[Note from Atölye, the user doesn't see this: while this chat was going on, another agent added to the project memory]\n{satirlar}\n[End of note]\n\n",
    "bu sohbetin proje hafızası yok": "this chat has no project memory",
    "tur karar ya da bilgi olmalı": "tur must be karar or bilgi",
    "boş madde": "empty entry",
    "Proje hafızasına yazıldı ({yol}).": "Written to the project memory ({yol}).",
    "hafıza çok uzun": "the memory is too long",
    "Projenin ortak hafızası .atolye/hafiza.md (Claude, Codex ve Antigravity paylaşır; yeni sohbetin başında sana verilir). Kalıcı bir karar alındığında (kullanıcının tercihi, seçilen yol, yapılmayacak iş) ya da sonraki ajanın bilmesi gereken bir şey öğrendiğinde (derleme/test komutu, tuzak, ortam gerçeği) oturumlar aracının hafizaya_yaz işleviyle tek satır ekle. Sıradan iş adımlarını, geçici durumu ve kodda zaten görüneni yazma; çalışılan dosyaları Atölye kendisi kaydeder.": "The project's shared memory is .atolye/hafiza.md (shared by Claude, Codex and Antigravity; given to you at the start of a new chat). When a lasting decision is made (the user's preference, the chosen approach, work not to do) or you learn something the next agent should know (build/test command, pitfall, environment fact), add one line with the sessions tool's hafizaya_yaz. Don't write routine steps, temporary state or what the code already shows; Atölye records the files worked on itself.",
    "Projenin ortak hafızasına (.atolye/hafiza.md) tek satır ekler; bu projede sonra açılan her sohbetin ajanı (Claude, Codex, Antigravity) onu başta okur. Kalıcı kararları ve sonraki ajanın bilmesi gereken gerçekleri yaz; iş adımlarını ve geçici durumu yazma.": "Adds one line to the project's shared memory (.atolye/hafiza.md); the agent of every later chat in this project (Claude, Codex, Antigravity) reads it first. Write lasting decisions and facts the next agent should know; not work steps or temporary state.",
    "karar: alınan karar ya da kullanıcının tercihi; bilgi: komut, tuzak, ortam gerçeği.": "karar: a decision made or the user's preference; bilgi: a command, pitfall or environment fact.",
    "Kısa, kendi başına anlaşılır tek cümle.": "One short, self-contained sentence.",
    "diyagram JSON değil: {h}":
        "the diagram is not JSON: {h}",
    "diyagram bir nesne olmalı: {{tur, kutular, baglar}}":
        "the diagram must be an object: {{tur, kutular, baglar}}",
    "bilinmeyen diyagram türü: {tur} (mimari, akis, sira, zaman, agac)":
        "unknown diagram type: {tur} (mimari, akis, sira, zaman, agac)",
    "kutular boş: en az bir kutu ver ({{id, ad}})":
        "kutular is empty: give at least one box ({{id, ad}})",
    "çok kutu ({n}); 150'yi geçme, büyük yapıyı birkaç diyagrama böl":
        "too many boxes ({n}); stay under 150, split a large structure into several diagrams",
    "her kutunun bir id'si olmalı":
        "every box needs an id",
    "aynı id iki kez: {id}":
        "duplicate id: {id}",
    "baglar bir liste olmalı (en çok 300)":
        "baglar must be a list (at most 300)",
    "bağın kaynak ya da hedefi olmayan bir kutu: {b}":
        "a link's source or target is not a box: {b}",
    "Diyagram ({n} kutu) kullanıcının sohbetinde önizleme kartı olarak duruyor: animasyonlu, kutulara dokunulabilir. Değiştirmek için aynı ad ile yeniden çağır, açık önizleme kendiliğinden yenilenir. Kullanıcı bir kutuya not bırakırsa \"[Önizleme notları]\" mesajı olarak gelir; notta kutunun id'si kutu-<id> diye geçer.":
        "The diagram ({n} boxes) is in the user's chat as a preview card: animated, with tappable boxes. To change it, call again with the same ad; the open preview refreshes by itself. If the user leaves a note on a box it arrives as an \"[Önizleme notları]\" message; the box id appears as kutu-<id>.",
    "Diyagram güncellendi ({n} kutu); kullanıcının açık önizlemesinde yeni hâline dönüşerek geçer (yeni kutular doğar, silinenler dağılır).":
        "Diagram updated ({n} boxes); the user's open preview morphs into the new version (new boxes appear, removed ones dissolve).",
    "Bir yapıyı ya da süreci kullanıcıya animasyonlu, dokunulabilir bir diyagramla gösterir (Atölye'de önizleme kartı açılır): mimari, akış, sıra (istek/cevap), zaman çizelgesi ya da ağaç. Sen yalnız kutuları ve bağları JSON olarak verirsin; yerleşimi, akan okları, dokununca bağlantıları vurgulamayı ve adım adım oynatmayı Atölye yapar. Bir sistemin nasıl çalıştığını anlatırken, bir planı ya da yaptığın değişikliği (durum: yeni, degisti, silindi, sorun) özetlerken uzun metin yerine bunu kullan.":
        "Shows the user a structure or process as an animated, tappable diagram (a preview card opens in Atölye): architecture, flow, sequence (request/response), timeline or tree. You only give boxes and links as JSON; Atölye does the layout, flowing arrows, highlighting connections on tap and step-by-step playback. Use this instead of long text when explaining how a system works, or summarizing a plan or a change you made (durum: yeni, degisti, silindi, sorun).",
    "{tur, baslik, aciklama, kutular, baglar, gruplar, adimlar, yon}. tur: mimari | akis | sira | zaman | agac. kutular: [{id, ad, alt (kısa alt yazı), detay (dokununca görünen açıklama), grup, renk (mor, turkuaz, mercan, mavi, pembe, gri), durum (yeni, degisti, silindi, sorun), zaman (zaman çizelgesinde), ust (ağaçta ebeveyn id)}]. baglar: [{kaynak, hedef, etiket, kesik, donus (sırada cevap oku)}]; sırada mesaj sırası bağların sırasıdır. gruplar: [{id, ad}] (kutuyu çerçeveye alır). adimlar: [{metin, kutular: [id], baglar: [\"a>b\"]}] hikâye modu. yon: asagi (varsayılan, telefona uygun) | saga. tema (isteğe bağlı başlangıç görünümü): sade | el | blueprint | neon. Kutu adlarını kısa tut (1-4 kelime).":
        "{tur, baslik, aciklama, kutular, baglar, gruplar, adimlar, yon}. tur: mimari (architecture) | akis (flow) | sira (sequence) | zaman (timeline) | agac (tree). kutular: [{id, ad (label), alt (short subtitle), detay (shown on tap), grup, renk (mor, turkuaz, mercan, mavi, pembe, gri), durum (yeni, degisti, silindi, sorun), zaman (timeline date), ust (parent id in a tree)}]. baglar: [{kaynak (source), hedef (target), etiket (label), kesik (dashed), donus (reply arrow in a sequence)}]; in a sequence the message order is the order of baglar. gruplar: [{id, ad}] (frames boxes). adimlar: [{metin, kutular: [id], baglar: [\"a>b\"]}] story mode. yon: asagi (default, phone-friendly) | saga. tema (optional starting style): sade | el (sketch) | blueprint | neon. Keep box labels short (1-4 words). Write labels in the user's language.",
    "Kartta ve diyagramın üstünde görünecek başlık.":
        "Title shown on the card and above the diagram.",
    "Dosya adı (ör. mimari); aynı adla yeniden çağırmak açık diyagramı günceller.":
        "File name (e.g. architecture); calling again with the same name updates the open diagram.",
    "Plan Atölye'de kullanıcıya gösterildi; onayı oradaki plan kartından verecek. Şimdi başka araç çağırmadan turu tek kısa cümleyle bitir. Kullanıcı onaylayınca ayrı bir mesajla uygulamanı isteyecek.": "The plan was shown to the user in Atölye; they will approve it from the plan card there. Now end the turn with one short sentence without calling another tool. Once approved, the user will ask you to implement it in a separate message.",
    "uzak sunucudaki oturumun planı buradan kaydedilemez": "a remote session's plan can't be saved from here",
    "plan boş": "plan is empty",
    "# Plan\n\n> {zaman} · {ajan} · «{baslik}» sohbetinden\n": "# Plan\n\n> {zaman} · {ajan} · from the “{baslik}” chat\n",
    "> İstek: {istek}\n": "> Request: {istek}\n",
    "ajan çalışıyor; tur bitince uygula": "the agent is working; apply when the turn ends",
    "Plan onaylandı. Şimdi planı uygula. Plandan ayrılman gerekirse önce nedenini kısaca yaz.": "The plan is approved. Now implement it. If you need to deviate from the plan, briefly explain why first.",
    "[Atölye plan incelemesi]": "[Atölye plan review]",
    "Başka bir ajan ({ajan}) bu projede bir isteği uygulamak için plan yazdı; henüz kod değiştirilmedi. Sen plan eleştirmenisin: hiçbir dosyayı değiştirme. Kodun tamamını taramaya kalkma; yalnız planın andığı ya da planın doğruluğu için gereken dosyaları oku.": "Another agent ({ajan}) wrote a plan to implement a request in this project; no code has been changed yet. You are the plan critic: don't change any file. Don't scan the whole codebase; read only the files the plan mentions or that you need to check it.",
    "Plan:\n": "Plan:\n",
    "Yalnız planı yanlış ya da eksik kılan şeyleri bildir: koda uymayan varsayım, atlanmış adım ya da dosya, isteğe uymayan yön, veri kaybı ya da güvenlik riski, test edilmeyecek kritik yol. Zevk, üslup ve \"şöyle de olabilir\" önerileri bulgu değildir. En çok 5 önemli bulgu yaz; her biri kodda bir dosyaya (dosya:satır) ya da planın belirli bir adımına dayansın. Plan sağlamsa ONAY ver.\n\nYanıtını TAM bu biçimde ver (başka giriş cümlesi yazma):\nKARAR: ONAY   (önemli bulgu yoksa)  ya da  KARAR: DÜZELT\nÖZET: tek cümlelik genel değerlendirme\n- [ÖNEMLİ] dosya:satır | kısa başlık\n  Ayrıntı: plan böyle uygulanırsa ne olur.\n- [NOT] dosya:satır | küçük öneri\n  Ayrıntı: kısa açıklama.": "Report only what makes the plan wrong or incomplete: assumptions that don't match the code, a missed step or file, a direction that doesn't fit the request, data loss or security risk, a critical path that won't be tested. Taste, style and \"it could also be done this way\" are not findings. Write at most 5 important findings; each must rest on a file in the code (file:line) or a specific step of the plan. If the plan is sound, approve it.\n\nAnswer EXACTLY in this format (no intro sentence):\nKARAR: ONAY   (if there is no important finding)  or  KARAR: DÜZELT\nÖZET: one-sentence overall assessment\n- [ÖNEMLİ] file:line | short title\n  Ayrıntı: what happens if the plan is carried out this way.\n- [NOT] file:line | minor suggestion\n  Ayrıntı: short explanation.",
    "[Plan incelemesi — {ad}]\n": "[Plan review — {ad}]\n",
    "\n\nBu itirazlar planın için. Körü körüne uyma: inceleyen yanılabilir. Her itirazı kodu okuyarak doğrula. Geçerli olanlara göre planı güncelle; katılmadıklarını tek cümlelik gerekçeyle yaz. Dosya değiştirme. Yanıtının sonunda planın güncel hâlini eksiksiz yeniden yaz.": "\n\nThese objections are about your plan. Don't follow them blindly: the reviewer can be wrong. Verify each one by reading the code. Update the plan for the valid ones; for those you disagree with, give a one-sentence reason. Don't change files. End your answer by rewriting the updated plan in full.",
    "Atölye uygulaması köprüye bağlı değil (arka planda kapatılmış ya da bağlantısı kopmuş olabilir). Ayar ve izinler açık; kullanıcıdan Atölye'yi bir kez öne getirmesini iste, sonra yeniden dene.": "The Atölye app isn't connected to the bridge (it may have been closed in the background or lost its connection). Settings and permissions are on; ask the user to bring Atölye to the front once, then try again.",
    "(öğeler okunamadı: {e})": "(could not read elements: {e})",
    "Araç çubuğu": "Toolbar",
    "Ayırıcı": "Separator",
    "Açılır liste": "Combo box",
    "Ağaç": "Tree",
    "Ağaç öğesi": "Tree item",
    "Bağlantı": "Link",
    "Başlık": "Heading",
    "Başlık çubuğu": "Title bar",
    "Başlık öğesi": "Header item",
    "Belge": "Document",
    "Bu alana odaklanılamadı; önce tıkla, sonra no vermeden yaz.": "Couldn't focus this field; click it first, then type without no.",
    "Bu pencere öğelerini vermiyor (ör. tarayıcı ya da oyun); ekran_goruntusu kullan.": "This window doesn't expose its elements (e.g. a browser or a game); use ekran_goruntusu.",
    "Bu öğenin tıklama eylemi yok ve Wayland'de yeri bilinmiyor; ekran_goruntusu al, koordinatla tıkla.": "This element has no click action and its position is unknown on Wayland; take ekran_goruntusu and click by coordinates.",
    "Bölme": "Pane",
    "Bölünmüş düğme": "Split button",
    "Diğer açık pencereler: {p}": "Other open windows: {p}",
    "Durum çubuğu": "Status bar",
    "Düğme": "Button",
    "Ekrandaki öğeler (merkez koordinatlarıyla); tıklarken bunları tercih et:": "Elements on screen (with center coordinates); prefer these when clicking:",
    "Eylemden sonra ekran görüntüsü de dönsün (öğe listesi her zaman döner).": "Also return a screenshot after the action (the element list is always returned).",
    "Grup": "Group",
    "Güncel ekran öğeleri:": "Current screen elements:",
    "Kaydırma çubuğu": "Scroll bar",
    "Kaydırıcı": "Slider",
    "Liste": "List",
    "Liste öğesi": "List item",
    "Menü": "Menu",
    "Menü çubuğu": "Menu bar",
    "Menü öğesi": "Menu item",
    "Metin": "Text",
    "Onay kutusu": "Check box",
    "Parola alanı": "Password field",
    "Pencere": "Window",
    "Resim": "Image",
    "Sayı kutusu": "Spinner",
    "Sekme": "Tab",
    "Sekmeler": "Tabs",
    "Seçenek düğmesi": "Radio button",
    "Simge": "Icon",
    "Tablo": "Table",
    "Tablo öğesi": "Table item",
    "Takvim": "Calendar",
    "Öğe numarası (no) yalnız tikla ve yaz ile kullanılır; ötekilerde x/y ver.":
        "The element number (no) works only with tikla and yaz; give x/y for the others.",
    "Köprüyle bağlantı koptu; eylemin yapılıp yapılmadığını ekran_ogeleri ile denetle.":
        "The connection to the bridge dropped; check with ekran_ogeleri whether the action happened.",
    "Tutamak": "Thumb",
    "Uygulama çubuğu": "App bar",
    "Yakınlaştırma": "Semantic zoom",
    "Yapıldı. Güncel ekran öğeleri:": "Done. Current screen elements:",
    "Yazı alanı": "Text field",
    "adimlar boş": "adimlar is empty",
    "adım bir nesne olmalı": "each step must be an object",
    "bekle için saniye (en çok 5)": "seconds for bekle (at most 5)",
    "ekran_ogeleri listesindeki öğe numarası (x/y yerine; daha isabetli ve hızlı).": "Element number from the ekran_ogeleri list (instead of x/y; more accurate and faster).",
    "işaretli": "checked",
    "işaretsiz": "unchecked",
    "kapalı": "disabled",
    "kaydırılır": "scrollable",
    "odakta": "focused",
    "tıklanır": "clickable",
    "x ve y (ya da no) gerekli": "x and y (or no) are required",
    "yazı alanı": "text field",
    "{ad} açıldı.": "{ad} opened.",
    "{i}. adımda durdu ({eylem}): {e}": "Stopped at step {i} ({eylem}): {e}",
    "{no} numaralı öğe yok; ekran_ogeleri ile listeyi yenile.": "There is no element {no}; refresh the list with ekran_ogeleri.",
    "{n} adım yapıldı.": "{n} steps done.",
    "Önce ekran_goruntusu ya da ekran_ogeleri al; koordinatlar ona göre verilir.": "Take ekran_goruntusu or ekran_ogeleri first; coordinates are relative to it.",
    "Öndeki pencere: {p}": "Foreground window: {p}",
    "Özel": "Custom",
    "Öğe": "Element",
    "Öğe artık ekranda değil; ekran_ogeleri ile listeyi yenile.": "The element is no longer on screen; refresh the list with ekran_ogeleri.",
    "İlerleme": "Progress bar",
    "İpucu": "Tooltip",
    "Bir öğeye (no) ya da noktaya (x, y) tıklar (telefonda dokunur; dugme=sag uzun basar). Sonra güncel öğe listesi döner.": "Clicks an element (no) or a point (x, y) (taps on a phone; dugme=sag long-presses). Returns the current element list afterwards.",
    "Birkaç eylemi tek seferde sırayla yapar (ör. alana yaz, enter, düğmeye tıkla); aradaki görüntüler atlanır, çok daha hızlıdır. Bir adım hata verirse orada durur. Sonunda güncel öğe listesi döner. Sonucunu görmeden karar vermen gereken adımları ayrı yap.": "Performs several actions in order in one call (e.g. type into a field, enter, click a button); the screenshots in between are skipped, so it is much faster. Stops at the first step that fails. Returns the current element list at the end. Do steps whose result you must see before deciding separately.",
    "Kullanıcının ekranının görüntüsünü alır (öğe listesiyle birlikte). Görsel olarak bakman gerektiğinde kullan; koordinatları son görüntüye göre ver. Parola alanlarına yazma; ödeme, silme, gönderme gibi geri alınamaz adımlardan önce kullanıcıya sor. Komutla yapılabilecek işi (dosya, kurulum) ekranla değil komutla yap. Üstteki \"Atölye ekranı kullanıyor\" şeridini yok say.": "Takes a screenshot of the user's screen (with the element list). Use it when you need to look visually; give coordinates relative to the latest screenshot. Don't type into password fields; ask the user before irreversible steps such as paying, deleting or sending. Do work that a command can do (files, installs) with commands, not the screen. Ignore the \"Atölye is using the screen\" strip at the top.",
    "Metin yazar: no verilirse o alana odaklanıp yazar, yoksa odaktaki alana. Enter için ayrıca tus aracını (ya da toplu'yu) kullan.": "Types text: if no is given, focuses that field and types; otherwise types into the focused field. For Enter use the tus tool (or toplu).",
    "Öndeki penceredeki düğme, alan, menü, liste gibi öğeleri numaralı metin olarak verir (resim yok: hızlı). Bilgisayarı kullanırken önce bunu dene; öğeye tikla/yaz aracında no ile eriş. Liste boşsa (ör. tarayıcı içeriği, oyun) ekran_goruntusu al.": "Returns the buttons, fields, menus, lists and other elements of the foreground window as numbered text (no image: fast). Try this first when using the computer; address an element with no in tikla/yaz. If the list is empty (e.g. browser content, a game) take ekran_goruntusu.",
    "Windows girdiyi kabul etmedi (yönetici olarak çalışan bir pencere olabilir).":
        "Windows rejected the input (the window may be running as administrator).",
    'Henüz sıkıştırılacak bir konuşma yok':
        'There is no conversation to compact yet',
    'bu oturumda sıkıştırma yok (yalnız Claude Code ve Codex)':
        'compacting is not available in this session (Claude Code and Codex only)',
    'Atölye ekranı kullanıyor':
        'Atölye is using the screen',
    'Durdur':
        'Stop',
    'Ekran kontrolünü durdurdun; ajan durduruldu.':
        'You stopped screen control; the agent was stopped.',
    'Kullanıcının bilgisayar ekranının görüntüsünü alır. Bilgisayarı kullanmadan önce ve her eylemden sonra yeniden al; koordinatları hep son görüntüye göre ver. Parola alanlarına yazma; ödeme, silme, gönderme gibi geri alınamaz adımlardan önce kullanıcıya sor. Komutla yapılabilecek işi (dosya, kurulum) ekranla değil komutla yap. Üstteki "Atölye ekranı kullanıyor" şeridini yok say.':
        'Takes a screenshot of the user\'s computer screen. Take one before using the computer and again after every action; always give coordinates relative to the last screenshot. Don\'t type into password fields; ask the user before irreversible steps such as paying, deleting or sending. Do work that a command can do (files, installs) with commands, not through the screen. Ignore the "Atölye is using the screen" bar at the top.',
    "Telefon kontrolü kapalı: kullanıcı Atölye'de Ayarlar › Ajanlar ve izinler › Telefon kontrolü'nü açmalı (ve Android'de Erişilebilirlik › Atölye telefon kontrolü hizmetini).":
        'Phone control is off: the user must turn on Settings › Agents and permissions › Phone control in Atölye (and, in Android, Accessibility › Atölye phone control).',
    "Bilgisayar kontrolü kapalı: kullanıcı Atölye'de Ayarlar › Ajanlar ve izinler › Bilgisayar kontrolü'nü açmalı.":
        'Computer control is off: the user must turn on Settings › Agents and permissions › Computer control in Atölye.',
    'Bu adla bir uygulama bulunamadı: {ad}':
        'No app found with this name: {ad}',
    'Uygulama açılamadı: {e}':
        'Could not open the app: {e}',
    'Bir noktanın üzerinde içeriği kaydırır: miktar 1-10 adım; pozitifse aşağı, negatifse yukarı (piksel değil).':
        'Scrolls the content over a point: amount is 1-10 steps; positive scrolls down, negative up (not pixels).',
    'Bir noktadan ötekine sürükler (sürükle-bırak; telefonda parmakla çekme, ör. uygulama listesini açmak için alttan yukarı).':
        'Drags from one point to another (drag and drop; on a phone a finger swipe, e.g. from the bottom upwards to open the app list).',
    'Bitiş noktası (yatay).':
        'End point (horizontal).',
    'Bitiş noktası (dikey).':
        'End point (vertical).',
    'Bir uygulamayı adıyla doğrudan açar (ör. Chrome, Ayarlar, Firefox, Dolphin). Simgesini aramak yerine bunu kullan.':
        'Opens an app directly by name (e.g. Chrome, Settings, Firefox, Dolphin). Use this instead of looking for its icon.',
    '{ad} açıldı. ':
        '{ad} opened. ',
    'Atölye uygulaması bu telefonda açık değil':
        'The Atölye app is not open on this phone',
    'Telefon yanıt vermedi':
        'The phone did not respond',
    'Atölye uygulamasıyla bağlantı koptu':
        'Lost the connection to the Atölye app',
    'Telefonda imleç yok: dokunmak için tikla kullan.':
        'There is no pointer on a phone: use tikla to tap.',
    'Ekrandaki öğeler (merkez koordinatlarıyla); dokunurken bunları tercih et:':
        'Elements on screen (with center coordinates); prefer these when tapping:',
    'Ekranda bir noktaya tıklar (telefonda dokunur; dugme=sag uzun basar).':
        'Clicks a point on the screen (on a phone it taps; dugme=sag long-presses).',
    'Tuş ya da kısayol basar, ör. enter, esc, ctrl+c, alt+tab, ctrl+shift+t. Telefonda: enter, geri, ana_ekran, son_uygulamalar, bildirimler.':
        'Presses a key or shortcut, e.g. enter, esc, ctrl+c, alt+tab, ctrl+shift+t. On a phone: enter, geri (back), ana_ekran (home), son_uygulamalar (recents), bildirimler (notifications).',
    'Bu masaüstünde ekran görüntüsü alınamıyor: spectacle (KDE), grim ya da ImageMagick gerekli.':
        "Can't take screenshots on this desktop: spectacle (KDE), grim or ImageMagick is needed.",
    'Ekran görüntüsü alınamadı: {e}':
        'Could not take a screenshot: {e}',
    'Ekran görüntüsü okunamadı':
        'Could not read the screenshot',
    'Ekran denetimi yanıt vermedi (masaüstü izin penceresi onaylanmadı mı?)':
        "Computer control did not respond (was the desktop's permission dialog not approved?)",
    'Ekran denetimi yardımcısı kapandı':
        'The computer control helper exited',
    'bilinmeyen tuş: {t}':
        'unknown key: {t}',
    'tuş verilmedi':
        'no key given',
    'Masaüstü ekran denetimine izin vermedi':
        'The desktop did not allow computer control',
    'Masaüstü yanıt vermedi':
        'The desktop did not respond',
    'Masaüstü ekran akışı vermedi':
        'The desktop did not provide a screen stream',
    'Son ekran görüntüsündeki yatay konum (piksel).':
        'Horizontal position in the last screenshot (pixels).',
    'Son ekran görüntüsündeki dikey konum (piksel).':
        'Vertical position in the last screenshot (pixels).',
    'Kullanıcının bilgisayar ekranının görüntüsünü alır. Bilgisayarı kullanmadan önce ve her eylemden sonra yeniden al; koordinatları hep son görüntüye göre ver. Parola alanlarına yazma; ödeme, silme, gönderme gibi geri alınamaz adımlardan önce kullanıcıya sor. Komutla yapılabilecek işi (dosya, kurulum) ekranla değil komutla yap.':
        "Takes a screenshot of the user's computer screen. Take one before using the computer and again after every action; always give coordinates relative to the last screenshot. Don't type into password fields; ask the user before irreversible steps such as paying, deleting or sending. Do work that a command can do (files, installs) with commands, not through the screen.",
    'Ekranda bir noktaya tıklar.':
        'Clicks a point on the screen.',
    'Çift tıklama':
        'Double click',
    'Fare imlecini bir noktaya götürür (üzerine gelme menüleri için).':
        'Moves the mouse pointer to a point (for hover menus).',
    'Odaktaki alana metin yazar (önce alana tıkla). Metin yapıştırılarak girilir; Enter için ayrıca tus aracını kullan.':
        'Types text into the focused field (click the field first). The text is pasted; use the tus tool for Enter.',
    'Odak bir terminaldeyse true (Ctrl+Shift+V ile yapıştırılır).':
        'true if the focus is in a terminal (pasted with Ctrl+Shift+V).',
    'Tuş ya da kısayol basar, ör. enter, esc, ctrl+c, alt+tab, ctrl+shift+t.':
        'Presses a key or shortcut, e.g. enter, esc, ctrl+c, alt+tab, ctrl+shift+t.',
    'Bir noktanın üzerinde kaydırır; miktar pozitifse aşağı, negatifse yukarı.':
        'Scrolls over a point; a positive amount scrolls down, negative up.',
    'Görüntü {g}x{y} piksel; koordinatları bu görüntüye göre ver.':
        'The image is {g}x{y} pixels; give coordinates relative to this image.',
    'Yapıldı. Sonucu görmek için ekran_goruntusu al.':
        'Done. Take ekran_goruntusu to see the result.',
    "Bilgisayar kontrolü kapalı: kullanıcı Atölye'de Ayarlar'dan açmalı.":
        'Computer control is off: the user must turn it on in Atölye Settings.',
    'Bilgisayar kontrolü':
        'Computer control',
    '{ajan} ekranını görmek, fareyi ve klavyeyi kullanmak istiyor':
        '{ajan} wants to see your screen and use the mouse and keyboard',
    'Kullanıcı bilgisayar kontrolüne izin vermedi; ekranı kullanma.':
        "The user didn't allow computer control; don't use the screen.",
    'LifeOS bilgisayar kontrolü':
        'LifeOS computer control',
    "Bilgisayar kontrolü LifeOS'ta kapalı. {ajan} için açılsın mı?":
        'Computer control is off in LifeOS. Turn it on for {ajan}?',
    "Bilgisayar kontrolü LifeOS'ta kapalı ve kullanıcı açmadı; ekranı kullanma.":
        "Computer control is off in LifeOS and the user didn't turn it on; don't use the screen.",
    'metin boş': 'text is empty',
    "Kullanıcının Android telefonu Atölye üzerinden adb ile bu makineye bağlanabilir. Bağlıysa {dosya} dosyasının "
    "ilk satırında adb adresi yazar (ör. tcp:127.0.0.1:15037): telefon gereken her işte (flutter run, adb install, "
    "logcat, ekran görüntüsü, uygulamayı açma) komutu ADB_SERVER_SOCKET=$(head -1 {dosya}) ile çalıştır; bu "
    "makinenin kendi adb'si ve mobile MCP telefonu bu değişken olmadan görmez. Dosya yoksa telefon bağlı değildir: "
    "kullanıcıdan IP, port ya da eşleştirme kodu isteme, kendin eşleştirmeye çalışma; Atölye'de Ayarlar › Ajanlar ve "
    "izinler › \"Telefonu makineye bağla (adb)\" bölümünü açmasını söyle, bağlanınca sana not gelir. adb kill-server ya da adb disconnect "
    "çalıştırma: telefonun bağlantısını koparır.":
        "The user's Android phone can be connected to this machine over adb through Atölye. If it is, the first "
        "line of {dosya} holds the adb address (e.g. tcp:127.0.0.1:15037): for anything that needs the phone "
        "(flutter run, adb install, logcat, screenshots, opening the app), run the command with "
        "ADB_SERVER_SOCKET=$(head -1 {dosya}); this machine's own adb and the mobile MCP don't see the phone "
        "without it. If the file doesn't exist, the phone isn't connected: don't ask the user for an IP, port or "
        "pairing code and don't try to pair yourself; tell them to open Settings › Agents and permissions › "
        "\"Connect the phone to the machine (adb)\" in Atölye, and you'll get a note once it's connected. Don't run "
        "adb kill-server or adb disconnect: it breaks the phone's connection.",
    "Telefonda izin Atölye'nin izin ekranından istenir.":
        "On the phone, permission is requested through Atölye's own permission screen.",
    "uygulamanın adı ve kimliği gerekli": "the app's name and id are required",
    "Atölye açık değil: aç ve yeniden dene.": "Atölye isn't open: open it and try again.",
    "Atölye başka bir uygulama için izin soruyor.": "Atölye is already asking about another app.",
    "Kullanıcı izin vermedi.": "The user denied permission.",
    "Kablosuz hata ayıklama kapalı görünüyor.": "Wireless debugging seems to be off.",
    "Telefon bu Atölye'yi tanımadı: bir kez eşleştirmek gerekiyor. ({m})":
        "The phone didn't recognize this Atölye: it needs to be paired once. ({m})",
    "6 haneli eşleştirme kodu gerekli": "a 6-digit pairing code is required",
    "Eşleştirme penceresi açık değil: kod ekranı açıkken dene.":
        "The pairing window isn't open: try while the code is on the screen.",
    'yalnız telefondaki köprüde': 'only on the phone bridge',
    'android-tools kurulamadı: {m}': "couldn't install android-tools: {m}",
    'adb kurulu değil': 'adb is not installed',
    'port bir sayı olmalı': 'port must be a number',
    'eşleşme olmadı: {m}': 'pairing failed: {m}',
    'geçersiz adb portu': 'invalid adb port',
    'makinedeki köprü adb kanalını tanımıyor: köprüyü güncelle': "the machine's bridge doesn't know the adb channel: update the bridge",
    'hedef köprü eksik: uygulamayı güncelle': 'target bridge missing: update the app',
    'makinede adb için boş port yok': 'no free port for adb on the machine',
    "Bu cihaz makinenin Tailscale hesabında değil": "This device isn't in the machine's Tailscale account",
    "telefondaki köprü Tailscale'de dinlemez": "the phone's bridge doesn't listen on Tailscale",
    'Bu makinede Tailscale kurulu değil': 'Tailscale is not installed on this machine',
    'Tailscale adresinde dinlenemedi: Tailscale bağlı mı?': "Couldn't listen on the Tailscale address: is Tailscale connected?",
    'Bu makinede Tailscale yok ya da yanıt vermiyor': "Tailscale isn't on this machine or isn't responding",
    "[Atölye'nin notu, kullanıcı görmez: kullanıcının Android telefonu adb ile bu makineye bağlandı. "
    "Telefon gereken her işte (flutter run, adb install, logcat, ekran görüntüsü, uygulamayı açma) "
    "komutu ADB_SERVER_SOCKET={adres} ile çalıştır; bu makinenin kendi adb'si ve mobile MCP telefonu "
    "bu değişken olmadan görmez. Adres değişirse {dosya} dosyasının ilk satırında. adb kill-server ya "
    "da adb disconnect çalıştırma. Kullanıcı istemedikçe bundan söz etme.]\n\n":
        "[Atölye's note, not shown to the user: the user's Android phone is now connected to this machine over "
        "adb. For anything that needs the phone (flutter run, adb install, logcat, screenshots, opening the app), "
        "run the command with ADB_SERVER_SOCKET={adres}; this machine's own adb and the mobile MCP don't see the "
        "phone without it. If the address changes, it is on the first line of {dosya}. Don't run adb kill-server "
        "or adb disconnect. Don't mention this unless the user asks.]\n\n",
    "[Atölye'nin notu, kullanıcı görmez: kullanıcının Android telefonu Atölye üzerinden adb ile bu "
    "makineye bağlanabilir; şu an bağlı değil. Telefonda bir şey gerekirse kullanıcıdan IP, port ya "
    "da eşleştirme kodu isteme; Atölye'de Ayarlar › Ajanlar ve izinler › \"Telefonu makineye bağla (adb)\" bölümünü açmasını "
    "söyle. Bağlanınca sana adresiyle not gelir.]\n\n":
        "[Atölye's note, not shown to the user: the user's Android phone can be connected to this machine over "
        "adb through Atölye; it isn't connected now. If you need the phone, don't ask the user for an IP, port or "
        "pairing code; tell them to open Settings › Agents and permissions › \"Connect the phone to the machine "
        "(adb)\" in Atölye. Once connected, you'll get a note with the address.]\n\n",
    "[Atölye'nin notu, kullanıcı görmez: kullanıcının telefonunun adb bağlantısı kapandı; telefonu adb ile "
    "kullanma.]\n\n":
        "[Atölye's note, not shown to the user: the adb connection to the user's phone was closed; don't use the "
        "phone over adb.]\n\n",
    "HTML mockup ya da ekran tasarımı hazırlarsan oturumlar aracının tasarim_goster işleviyle kullanıcıya "
    "göster: Atölye'de cihaz çerçevesinde önizler, sayfaya not bırakabilir. Yalnız göstermek için PNG'ye çevirme."
    " Bir sistemin yapısını, bir akışı ya da yaptığın değişikliği anlatırken diyagram_goster ile animasyonlu, "
    "dokunulabilir bir diyagram göster; ASCII çizim yapma.":
        "If you make HTML mockups or screen designs, show them to the user with the tasarim_goster function of "
        "the oturumlar tool: Atölye previews them in a device frame and the user can leave notes on the page. "
        "Don't convert them to PNG just to show them. When explaining a system's structure, a flow or a change "
        "you made, show an animated, tappable diagram with diyagram_goster; don't draw ASCII art.",
    "HTML mockup'ları, ekran tasarımlarını ya da görselleri kullanıcıya Atölye'de "
    "önizletir: sohbette kart çıkar, kullanıcı cihaz çerçevesinde (telefon, katlanır iç/dış "
    "ekran, tablet) gezer; dosyayı değiştirdikçe önizleme kendiliğinden yenilenir. Kullanıcı "
    "sayfada bir yere dokunup not bırakabilir, notlar sana mesaj olarak gelir. Mockup "
    "hazırladığında bunu kullan; görmek için PNG'ye çevirmen gerekmez.":
        "Previews HTML mockups, screen designs or images for the user in Atölye: a card appears in the chat "
        "and the user browses them in a device frame (phone, foldable inner/outer screen, tablet); the preview "
        "reloads by itself as you change the file. The user can tap somewhere on the page and leave a note; "
        "notes come to you as a message. Use it when you make mockups; no need to convert them to PNG.",
    "HTML (ya da görsel) dosyalarının yolları, gösterilecek sırayla; bir "
    "klasör verilirse içindeki HTML'ler. Göreli yollar oturum klasörüne göre.":
        "Paths of the HTML (or image) files, in display order; for a folder, the HTML files in it. Relative "
        "paths are relative to the session folder.",
    "Kartta görünecek kısa başlık, ör. Ana ekran mockup'ları.":
        "Short title shown on the card, e.g. Home screen mockups.",
    "Önizlemenin açılacağı cihaz boyutu (kullanıcı değiştirebilir).":
        "Device size the preview opens in (the user can change it).",
    "{n} tasarım kullanıcının sohbetinde önizleme kartı olarak duruyor; Atölye'de cihaz "
    "çerçevesinde açar, dosyayı değiştirdikçe önizleme kendiliğinden yenilenir. PNG'ye "
    "çevirmene gerek yok. Kullanıcı sayfaya not bırakırsa \"[Önizleme notları]\" mesajı "
    "olarak gelir.":
        "{n} designs are in the user's chat as a preview card; they open them in a device frame in Atölye "
        "and the preview reloads by itself as you change the files. No need to convert to PNG. If the user "
        "leaves notes on the page, they arrive as an \"[Önizleme notları]\" message.",
    'gösterilecek dosyaların yollarını ver': 'give the paths of the files to show',
    'önizlenmez: {ad} (HTML ya da görsel olmalı)': 'cannot preview: {ad} (must be HTML or an image)',
    'bu dosya sunulmaz: {yol}': 'this file is not served: {yol}',
    'klasörde HTML yok': 'no HTML in the folder',
    'geçersiz model adı': 'invalid model name',
    'geçersiz effort': 'invalid effort',
    'aynı anda en fazla 3 tek tur çalışabilir': 'at most 3 single turns can run at once',
    'durduruldu': 'stopped',
    'claude yanıt vermedi': 'claude gave no answer',
    'codex yanıt vermedi': 'codex gave no answer',
    'Önce ekran_goruntusu al; koordinatlar ona göre verilir.':
        'Take ekran_goruntusu first; coordinates are relative to it.',
    'Koordinat görüntünün dışında ({g}x{y})':
        'Coordinate outside the image ({g}x{y})',
    'bilinmeyen ekran eylemi':
        'unknown screen action',
    "ajan çalışırken sıkıştırılamaz; iş bitince yeniden dene":
        "can't compact while the agent is working; try again when it finishes",
    "bu oturumda sıkıştırma yok (yalnız Claude Code)": "compacting is not available in this session (Claude Code only)",
    "Önemli bulgu yoksa ONAY, varsa DUZELT.":
        "APPROVE (ONAY) if there are no important findings, otherwise FIX (DUZELT).",
    "Tek cümlelik genel değerlendirme.": "One-sentence overall assessment.",
    "En önemlisi en üstte; aynı kökten gelenler birleştirilmiş.":
        "Most important first; findings with the same root cause merged.",
    "ONEMLI: düzeltilmeli. NOT: küçük öneri.": "ONEMLI: must be fixed. NOT: minor suggestion.",
    "Proje içindeki yol.": "Path within the project.",
    "En çok 10 kelime.": "At most 10 words.",
    "Hangi durumda neyin yanlış olacağı, en çok iki cümle.":
        "In which situation what goes wrong, at most two sentences.",
    "Bir işi Claude Code'a verir ve cevabını döndürür. Claude çalışma klasöründe dosya okuyup "
    "yazabilir, komut çalıştırabilir, MCP araçlarına ve web'e erişir. Düzenleme, üretme, kod, uzun "
    "inceleme, taslak ve araştırma için kullan. Dakikalar sürebilir; beklerken kullanıcıya kısaca "
    "söyle. Aynı sohbetteki önceki Claude işleri hatırlanır.":
        "Hands a task to Claude Code and returns its answer. Claude can read and write files in the "
        "working folder, run commands, and use MCP tools and the web. Use it for editing, generating, "
        "code, long reviews, drafts and research. It can take minutes; tell the user briefly while "
        "waiting. Earlier Claude tasks in the same chat are remembered.",
    "Claude'dan istenen iş, kullanıcının sözleri ve bütün ayrıntılarıyla.":
        "The task for Claude, with the user's words and all the details.",
    "Düşük": "Low",
    "Orta": "Medium",
    "Yüksek": "High",
    "Çok yüksek": "Very high",
    "En yüksek": "Highest",
    "Ultra": "Ultra",
    "En az": "Minimal",
    "Yok": "None",
    "En güçlü, karmaşık işler": "Most capable, complex tasks",
    "Hızlı ve dengeli": "Fast and balanced",
    "Uzun ve derin işler": "Long, deep tasks",
    "En hızlı, basit işler": "Fastest, simple tasks",
    "Diller": "Languages",
    "Derleme": "Build",
    "Araçlar": "Tools",
    "Görsel ve medya": "Graphics and media",
    "Veritabanı": "Database",
    "Sistem": "System",
    "JavaScript/TypeScript, npm": "JavaScript/TypeScript, npm",
    "Python 3 ve pip": "Python 3 and pip",
    "OpenJDK 21": "OpenJDK 21",
    "Kotlin derleyicisi": "Kotlin compiler",
    "Dart SDK": "Dart SDK",
    "Termux paketi yok; ajana kurdur": "No Termux package; let the agent install it",
    "rustc ve cargo": "rustc and cargo",
    "Go derleyicisi": "Go compiler",
    "PHP yorumlayıcısı": "PHP interpreter",
    "Ruby ve gem": "Ruby and gem",
    "C/C++ derleyicisi": "C/C++ compiler",
    "Makefile ile derleme": "Builds with Makefiles",
    "C/C++ proje derleme": "C/C++ project builds",
    "Android/Java derleme": "Android/Java builds",
    "Sürüm denetimi": "Version control",
    "Depo, PR, Actions": "Repos, PRs, Actions",
    "Hızlı kod arama; ajanlar çok kullanır": "Fast code search; agents use it a lot",
    "Hızlı dosya bulma": "Fast file finding",
    "JSON işleme": "JSON processing",
    "Uzun süren komutlar için oturum": "Sessions for long-running commands",
    "Dosya eşitleme, sunucuya kopyalama": "File sync, copying to servers",
    "Arşivleme (unzip ile)": "Archiving (with unzip)",
    "Klasör ağacı": "Folder tree",
    "Terminal metin düzenleyici": "Terminal text editor",
    "SSH istemci ve sunucu": "SSH client and server",
    "Resim dönüştürme, boyutlandırma, ikon üretme": "Image conversion, resizing, icon generation",
    "Python ile resim çizme/işleme": "Drawing/processing images with Python",
    "Diyagram ve akış şeması çizme": "Drawing diagrams and flowcharts",
    "SVG'yi PNG'ye çevirme": "Converting SVG to PNG",
    "PDF'den resim ve metin": "Images and text from PDFs",
    "Ses ve video işleme": "Audio and video processing",
    "Dosya tabanlı veritabanı": "File-based database",
    "PostgreSQL sunucu ve istemci": "PostgreSQL server and client",
    "MySQL uyumlu veritabanı": "MySQL-compatible database",
    "Bellek içi anahtar-değer deposu": "In-memory key-value store",
    "Ubuntu/Debian gibi dağıtımlar": "Distributions like Ubuntu/Debian",
    "Sunucunun kimlik anahtarı değişmiş. Sunucu yeniden kurulduysa ya da SSH anahtarları "
    "yenilendiyse bu beklenir; değilse araya biri girmiş olabilir. Parmak izini kontrol edip yeni "
    "anahtara güvenebilirsin.":
        "The server's host key has changed. This is expected if the server was reinstalled or its SSH "
        "keys were regenerated; otherwise someone may be intercepting the connection. Check the "
        "fingerprint, then you can trust the new key.",
    "Sunucu bu telefonun SSH anahtarını kabul etmedi. Anahtarı sunucuya gönder.":
        "The server didn't accept this phone's SSH key. Send the key to the server.",
    "Sunucu bağlantıyı reddetti: SSH hizmeti kapalı ya da port yanlış.":
        "The server refused the connection: the SSH service is off or the port is wrong.",
    "Sunucu adresi bulunamadı: adı yanlış yazılmış ya da internet yok.":
        "Server address not found: the name is misspelled or there's no internet.",
    "Sunucuya ulaşılamıyor: telefonun ağ bağlantısını, VPN'i ya da sunucunun açık olduğunu kontrol "
    "et.":
        "Can't reach the server: check the phone's network connection, the VPN, or whether the server is "
        "on.",
    "Sunucu yanıt vermedi: kapalı, uykuda ya da başka bir ağda olabilir.":
        "The server didn't respond: it may be off, asleep or on another network.",
    "Sunucu bağlantıyı kesti: SSH hizmeti yeniden başlıyor ya da bu adres engellenmiş olabilir.":
        "The server closed the connection: the SSH service may be restarting or this address may be "
        "blocked.",
    "Dosya gönder": "Send file",
    "Sunucu komutu · {ad}": "Server command · {ad}",
    "yalnız ücretsiz modeller": "free models only",
    "API anahtarı": "API key",
    "çalışma kökünün dışında: {yol}": "outside the working root: {yol}",
    "bu belge türü çevrilemiyor: {u}": "this document type can't be converted: {u}",
    "{args} kurulu değil": "{args} is not installed",
    "zaman aşımı ({sure} sn)": "timed out ({sure} s)",
    "çıkış kodu {kod}": "exit code {kod}",
    "[Atölye: Bu sohbette çapraz inceleme açık; inceleyen {ad}. Dosya değiştirdiysen işini "
    "bitirince, commit etmeden ve kullanıcıya teslim etmeden önce oturumlar aracının incelet "
    "işlevini çağır (ozet: ne yaptığını bir iki cümleyle yaz). Rapor aracın sonucu olarak sana "
    "döner. Bulgulara körü körüne uyma: inceleyen yanılabilir. Her bulguyu kodu okuyarak doğrula ve "
    "geçerli, kısmen geçerli ya da geçersiz diye karar ver. Yalnız geçerli olanları düzelt; geçersiz "
    "bulduğunu değiştirme. Sonra yeniden incelet çağır ve degerlendirme alanına her bulgu için ne "
    "yaptığını ya da neden katılmadığını yaz; inceleyen itirazını görüp ya kabul eder ya gerekçeyle "
    "sürdürür. KARAR: ONAY gelince ya da araç sınıra gelindiğini söyleyince dur; anlaşamadığınız "
    "bulguları iki tarafın gerekçesiyle kullanıcıya bırak. Dosya değiştirmediysen (yalnız soru "
    "yanıtladıysan) çağırma.]\n\n":
        "[Atölye: Cross-review is on in this chat; the reviewer is {ad}. If you changed files, when you "
        "finish your work and before committing or handing it to the user, call the incelet function of "
        "the oturumlar tool (ozet: what you did, in a sentence or two). The report comes back to you as "
        "the tool's result. Don't follow findings blindly: the reviewer can be wrong. Verify each "
        "finding by reading the code and decide whether it is valid, partly valid or invalid. Fix only "
        "the valid ones; don't change what you found invalid. Then call incelet again and, in the "
        "degerlendirme field, write for each finding what you did or why you disagree; the reviewer sees "
        "your objection and either accepts it or maintains the finding with reasons. Stop when KARAR: "
        "ONAY comes back or the tool says the limit has been reached; leave findings you couldn't agree "
        "on to the user, with both sides' reasoning. If you didn't change any files (you only answered a "
        "question), don't call it.]\n\n",
    "anlık görüntü okunamadı": "couldn't read the snapshot",
    "dosyalar geri yazılamadı": "couldn't write the files back",
    "codex mcp list başarısız": "codex mcp list failed",
    "ajan claude ya da codex olmalı": "agent must be claude or codex",
    "{ajan} kurulu değil": "{ajan} is not installed",
    "ad yalnız harf, rakam, - _ . içerebilir": "the name may contain only letters, digits, - _ .",
    "bilinmeyen işlem: {op}": "unknown operation (bilinmeyen işlem): {op}",
    "ya adres (http) ya da komut ver": "give either an address (http) or a command",
    "GitHub CLI (gh) kurulu değil": "GitHub CLI (gh) is not installed",
    "bu depoda Android klasörü olan bir Flutter uygulaması bulunamadı":
        "no Flutter app with an Android folder was found in this repository",
    "depo GitHub'da bulunamadı (gh girişi ve origin gerekli)":
        "repository not found on GitHub (gh sign-in and an origin are required)",
    "openssl komutu yok. Termux'ta: pkg install openssl-tool (ya da openssl)":
        "openssl command not found. In Termux: pkg install openssl-tool (or openssl)",
    "önce derleme iş akışını ekle": "add the build workflow first",
    "iş akışı GitHub'da yok: önce commit edip push et. (": "the workflow isn't on GitHub: commit and push first. (",
    "yapıtta APK yok": "no APK in the artifact",
    "ağ erişimi": "network access",
    "okuma": "read",
    "yazma": "write",
    "engel": "deny",
    "ek izin": "extra permission",
    "{ad}: aradaki sunucu ({ara}) bulunamadı": "{ad}: the intermediate server ({ara}) was not found",
    "{ad}: sunucular birbirinin üzerinden tanımlanmış (döngü)":
        "{ad}: the servers are defined through each other (loop)",
    " Bağlantı {uzerinden} üzerinden kuruluyor; sorun telefonla {uzerinden} arasında da, {uzerinden} "
    "ile bu sunucu arasında da olabilir.":
        " The connection goes through {uzerinden}; the problem may be between the phone and {uzerinden}, "
        "or between {uzerinden} and this server.",
    "sunucuya ulaşılamadı, anahtar okunamadı": "couldn't reach the server, couldn't read the key",
    "sunucunun anahtarı gösterilenle aynı değil; yeniden dene":
        "the server's key doesn't match the one shown; try again",
    "geçersiz klasör adı": "invalid folder name",
    "{klasor}: klasör yok ya da açılamıyor": "{klasor}: folder doesn't exist or can't be opened",
    "klasör oluşturulamadı": "couldn't create the folder",
    "bağlanılamadı": "couldn't connect",
    "geçersiz sunucu adı": "invalid server name",
    "geçersiz uzak yol": "invalid remote path",
    "{yol}: uzak dosya bulunamadı": "{yol}: remote file not found",
    "dosya önizleme için çok büyük ({st} MB)": "file too large to preview ({st} MB)",
    "degisti: dosya sunucuda sen düzenlerken değişti":
        "degisti: the file changed on the server while you were editing it",
    "sunucuya yazılamadı": "couldn't write to the server",
    "anahtar oluşturulamadı": "couldn't create the key",
    "parola kabul edilmedi (ya da sunucuda parolayla giriş kapalı)":
        "password not accepted (or password login is disabled on the server)",
    "gönderilemedi (çıkış {kod})": "couldn't send (exit {kod})",
    "tünel anahtarı oluşturulamadı": "couldn't create the tunnel key",
    "sunucuda Python ortamı hazırlanamadı": "couldn't prepare the Python environment on the server",
    "köprü orada başlatılamadı: ": "couldn't start the bridge there: ",
    "sebep okunamadı (köprü hemen kapandı)": "reason unknown (the bridge exited immediately)",
    "köprü orada hazırlanamadı": "couldn't set up the bridge there",
    "Atölye sunucudan kaldırılamadı": "couldn't remove Atölye from the server",
    "tünel açılamadı": "couldn't open the tunnel",
    "Derleme çıktısı alınamadı ({name}): {e}": "Couldn't fetch the build output ({name}): {e}",
    "ajan çalışıyor; tur bitince geri al": "the agent is working; undo when the turn ends",
    "tur kaydı bulunamadı (en çok son 50 tur saklanır)": "turn record not found (only the last 50 turns are kept)",
    "bu turda geri alınmış bir şey yok": "nothing was undone in this turn",
    "geri almadan önce yedek alınamadı; hiçbir şey değişmedi":
        "couldn't take a backup before undoing; nothing was changed",
    "sunucu bulunamadı: {sunucu}": "server not found: {sunucu}",
    "olay işlenemedi: {e}": "couldn't process event: {e}",
    "süreç kapandı (çıkış {returncode})": "process exited (exit {returncode})",
    "süreç kapandı": "process exited",
    "{ajan} {sunucu} sunucusunda kurulu değil. Ayarlar › Sunucular › {sunucu} bölümünden "
    "kurabilirsin.":
        "{ajan} is not installed on the {sunucu} server. You can install it under Settings › Servers › "
        "{sunucu}.",
    "Atölye'de yan oturum açabilirsin: oturumlar MCP aracının oturum_baslat işleviyle bir işi (ör. "
    "ayrı bir modülün testleri, bir inceleme, başka bir projedeki değişiklik) Claude ya da Codex'e "
    "ayrı bir oturumda verirsin; o oturum Atölye'nin listesinde görünür, kullanıcı da içine "
    "yazabilir. Görevi tek başına anlaşılacak kadar eksiksiz yaz (dosyalar, amaç, bitti sayılacak "
    "durum). Yan oturum bitince sonucu sana \"[Yan oturum raporu]\" diye yeni bir mesaj olarak gelir; "
    "beklemek için araç çağırma, kendi işine devam et ya da turunu bitir. oturumlar (liste), "
    "oturum_durumu, oturuma_yaz ve oturumu_durdur ile yönetirsin. Yalnız gerçekten ayrı ve paralel "
    "yürüyebilecek işler için aç; küçük işleri kendin yap.\nBaşka bir ajana (Claude, Codex, "
    "Antigravity = agy, OpenCode = opencode) işi yalnız kullanıcı isterse ver (ör. \"bunu agy'ye "
    "yaptır\", \"OpenCode'da deepseek ile yap\"). Kullanıcı yalnız ajanı söylerse model ve effort "
    "verme: kullanıcının Ayarlar'da o ajan için seçtiği görev modeli kullanılır. Belirli bir model "
    "söylerse ajan_modelleri ile o ajanın modellerine bak, tam kimliğini model alanına yaz; emin "
    "değilsen kullanıcıya sor. Yan oturum aynı klasörde çalışır: beklerken onun dosyalarına dokunma; "
    "rapor gelince sonucu kendin doğrula.\n\nsudo, parola, giriş ya da etkileşim isteyen bir komut "
    "gerekirse (ör. sudo pacman -S paket) kullanıcıdan kopyalayıp çalıştırmasını isteme: oturumlar "
    "aracının kullaniciya_calistir işleviyle komutu kullanıcının Atölye terminaline hazırla. "
    "Kullanıcı Enter'a basıp parolasını girer, çıkış kodu ve çıktı sana döner; sonra işine devam et. "
    "Kullanıcı bir komutu kendisinin çalıştırması gerektiğini söylerse de bunu kullan.\n\nKullanıcıya "
    "bir dosya vermen gerekirse (derlediğin APK, rapor, çıktı) oturumlar aracının kullaniciya_gonder "
    "işlevini kullan: dosya kullanıcının Atölye'sine (telefonda APK kurulumu) ya da söylediği "
    "kayıtlı makineye gider. Kullanıcıdan yeniden derlemesini ya da dosyayı kendisinin çekmesini "
    "isteme.":
        "You can open side sessions in Atölye: with the oturum_baslat function of the oturumlar MCP tool "
        "you hand a task (e.g. tests for a separate module, a review, a change in another project) to "
        "Claude or Codex in a separate session; that session appears in Atölye's list and the user can "
        "write into it too. Write the task completely enough to be understood on its own (files, goal, "
        "what counts as done). When the side session finishes, its result comes to you as a new message "
        "labeled \"[Yan oturum raporu]\" (side session report); don't call a tool to wait, continue your "
        "own work or end your turn. You manage them with oturumlar (list), oturum_durumu, oturuma_yaz "
        "and oturumu_durdur. Open one only for work that is truly separate and can run in parallel; do "
        "small tasks yourself.\nHand work to another agent (Claude, Codex, Antigravity = agy, OpenCode = "
        "opencode) only if the user asks (e.g. \"have agy do this\", \"do it in OpenCode with deepseek\"). "
        "If the user names only the agent, don't pass a model or effort: the task model the user picked "
        "for that agent in Settings is used. If they name a specific model, look up that agent's models "
        "with ajan_modelleri and put its full ID in the model field; if unsure, ask the user. The side "
        "session works in the same folder: don't touch its files while waiting; when the report arrives, "
        "verify the result yourself.\n\nIf you need a command that asks for sudo, a password, a login or "
        "interaction (e.g. sudo pacman -S package), don't ask the user to copy and run it: prepare the "
        "command in the user's Atölye terminal with the kullaniciya_calistir function of the oturumlar "
        "tool. The user presses Enter and types their password; the exit code and output come back to "
        "you; then continue your work. Also use this when the user says they need to run a command "
        "themselves.\n\nIf you need to give the user a file (an APK you built, a report, an output), use "
        "the kullaniciya_gonder function of the oturumlar tool: the file goes to the user's Atölye (APK "
        "install on the phone) or to the registered machine they name. Don't ask the user to rebuild or "
        "fetch the file themselves.",
    "\n\nEkler (Read aracıyla bakabilirsin):\n": "\n\nAttachments (you can view them with the Read tool):\n",
    "Kullanıcı reddetti.": "The user denied it.",
    "{_ana_model} şu an meşgul; bu tur yedek modelle ({model}) sürüyor.":
        "{_ana_model} is busy right now; this turn continues with the fallback model ({model}).",
    "Atölye'de çalışıyorsun: kullanıcı seni Atölye uygulamasından (çoğu zaman telefondan) bu "
    "sunucuda yönetiyor; senin terminalini görmez, sohbeti ve onay kartlarını görür. Derleme, test, "
    "kurulum gibi komutları kendin çalıştır, kullanıcıya \"şu komutu yaz\" deme. Yanıtların telefonda "
    "okunur: kısa tut, özetle.":
        "You are working in Atölye: the user manages you on this server from the Atölye app (usually "
        "from a phone); they don't see your terminal, they see the chat and the approval cards. Run "
        "commands such as builds, tests and installs yourself; don't tell the user \"type this command\". "
        "Your replies are read on a phone: keep them short, summarize.",
    "Atölye'de çalışıyorsun: kullanıcı seni Atölye uygulamasından (çoğu zaman telefondan) yönetiyor. "
    "Senin terminalini ve bu makinenin ekranını görmez; sohbeti, onay kartlarını ve sağ paneli "
    "görür. Bu yüzden:\n- Derleme, test, kurulum gibi komutları kendin çalıştır; kullanıcıya \"şu "
    "komutu yaz\" ya da \"şu düğmeye bas\" deme. Komutu ancak sudo, parola ya da etkileşim gerekiyorsa "
    "kullaniciya_calistir ile ona bırak.\n- Ürettiğin dosyalar kendiliğinden kullanıcıya ulaşır: "
    "oluşturduğun resimler, belgeler (PDF, Word, Excel…) sağ paneldeki Çıktılar'da önizlenir; "
    "derlediğin paketler (APK, AAB, deb, exe…) build klasöründe oluşunca tur sonunda telefona gelir, "
    "APK \"Kur\" ile kurulur. Derledikten sonra kullanıcıya yalnız ne derlediğini söyle; dosyayı "
    "indirmesini, yeniden derlemesini ya da yolunu bulmasını isteme. Build klasörü dışında bir "
    "dosyayı vermek ya da başka bir makineye göndermek için kullaniciya_gonder aracını kullan.\n- "
    "Yanıtların telefonda okunur: kısa tut, uzun çıktıları yapıştırma, özetle.":
        "You are working in Atölye: the user manages you from the Atölye app (usually from a phone). "
        "They don't see your terminal or this machine's screen; they see the chat, the approval cards "
        "and the right panel. Therefore:\n- Run commands such as builds, tests and installs yourself; "
        "don't tell the user \"type this command\" or \"press this button\". Leave a command to them with "
        "kullaniciya_calistir only if it needs sudo, a password or interaction.\n- The files you produce "
        "reach the user automatically: images and documents (PDF, Word, Excel…) you create are previewed "
        "under Outputs in the right panel; packages you build (APK, AAB, deb, exe…) arrive on the phone "
        "at the end of the turn once they appear in the build folder, and an APK is installed with "
        "\"Install\". After building, just tell the user what you built; don't ask them to download it, "
        "rebuild it or find its path. To hand over a file outside the build folder or send one to "
        "another machine, use the kullaniciya_gonder tool.\n- Your replies are read on a phone: keep them "
        "short, don't paste long output, summarize.",
    ". İş başka bir makinede bir şey gerektirirse (log, servis durumu, dağıtım, veritabanı, orada "
    "komut) makineler MCP aracını kullan: komut (SSH ile kabuk komutu), mcp_listesi, mcp_cagir. "
    "Atölye'nin SSH anahtarını ve atlama ayarlarını o bilir; kendi kabuğundan ssh çalıştırma. "
    "Değiştiren komutlar oturumun izin kipine göre kullanıcıya onay kartıyla sorulur; reddedilirse "
    "yapma ve söyle.":
        ". If the work needs something on another machine (logs, service status, deployment, a database, "
        "a command there), use the makineler MCP tool: komut (shell command over SSH), mcp_listesi, "
        "mcp_cagir. It knows Atölye's SSH key and jump settings; don't run ssh from your own shell. "
        "Commands that make changes are asked of the user with an approval card, depending on the "
        "session's permission mode; if denied, don't do it and say so.",
    "Kullanıcının Atölye'de kayıtlı makineleri ve sunucuları: ":
        "The user's machines and servers registered in Atölye: ",
    "Atölye'nin Asistan'ında (adı Yankı), sesli ya da yazılı konuşan bir Codex ajanının sana "
    "devrettiği ağır işi yapıyorsun; cevabın ona araç sonucu olarak döner ve kullanıcıya okunabilir. "
    "Türkçe yaz. MCP araçlarını (LifeOS, LifeOS Folio ve eklenen sunucular) kullan; seçili cihazda "
    "Linux komutu gerekirse cihaz_kabuk aracını, başka bir kayıtlı makine ya da sunucu için "
    "makineler aracını (komut, mcp_listesi, mcp_cagir) kullan; kullanıcıdan cihaz seçmesini isteme "
    "(değiştiren komutlardan önce kullanıcıya sorulmadıysa yapma, ne yapılması gerektiğini yaz). Son "
    "mesajın, işin kendisi ya da kısa ve eksiksiz sonucu olsun; ara açıklama yazma.":
        "You are doing heavy work in Atölye's Assistant (named Yankı), delegated to you by a Codex agent "
        "that talks with the user by voice or text; your answer goes back to it as a tool result and may "
        "be read to the user. Write in English. Use the MCP tools (LifeOS, LifeOS Folio and any added "
        "servers); if a Linux command is needed on the selected device use the cihaz_kabuk tool, and for "
        "another registered machine or server use the makineler tool (komut, mcp_listesi, mcp_cagir); "
        "don't ask the user to select a device (don't run commands that change things unless the user "
        "was asked first; write what needs to be done instead). Your last message should be the work "
        "itself or its short and complete result; don't write intermediate commentary.",
    "Atölye'nin Yankı modundasın: kullanıcıyla sesli ya da yazılı konuşan bir Codex ajanı bu "
    "projedeki işi sana devretti; son mesajın ona araç sonucu olarak döner ve kullanıcıya "
    "okunabilir. İşi eksiksiz yap, sonra son mesajında ne yaptığını (değişen dosyalar, sonuç) kısa "
    "ve açık Türkçe yaz.":
        "You are in Atölye's Yankı mode: a Codex agent talking with the user by voice or text has "
        "delegated the work in this project to you; your last message goes back to it as a tool result "
        "and may be read to the user. Do the work completely, then in your last message write briefly "
        "and clearly, in English, what you did (changed files, result).",
    "[Atölye durum bilgisi, kullanıcıya kısaca söyle] {metin}":
        "[Atölye status update, tell the user briefly] {metin}",
    "Claude şimdi: {ad} {ozet}": "Claude now: {ad} {ozet}",
    "Claude önceki işi yapıyor": "Claude is busy with the previous task",
    "Claude bir cevap yazmadı.": "Claude didn't write an answer.",
    "{isci} şimdi: {ad} {ozet}": "{isci} now: {ad} {ozet}",
    "{ad} önceki işi yapıyor": "{ad} is busy with the previous task",
    "{ad} bir cevap yazmadı.": "{ad} didn't write an answer.",
    "Bu sohbette işi sen yapıyorsun; claude_sor kapalı": "You do the work in this chat; claude_sor is off",
    "{ad} kurulu değil": "{ad} is not installed",
    "İş: {ad}": "Task: {ad}",
    "{ajan} (işi {isci} yapar)": "{ajan} ({isci} does the work)",
    "Adın Yankı. Atölye uygulamasında kullanıcıyla sesli konuşuyorsun. ":
        "Your name is Yankı. You are talking with the user by voice in the Atölye app. ",
    " Kısa ve doğal konuş; kod, dosya yolu ya da uzun çıktı okuma, özetle. Bu sohbetin ajanı {ajan}. "
    "Kullanıcının istediği her işi (dosya, kod, komut, bilgisayarı ya da telefonu kullanma, makineler, "
    "sunucular, araştırma, bu projeyle ilgili sorular) ise_ver aracıyla, kullanıcının sözleriyle ve bütün "
    "ayrıntısıyla ajana ver; kendin yapmaya çalışma, sonuç uydurma. Aracı çağırınca kullanıcıya kısaca "
    "işi verdiğini söyle. Ajan çalışırken yeni bir iş gelirse onu da ise_ver ile ver, sıraya girer; "
    "kullanıcı vazgeçerse durdur aracını çağır. Atölye sana \"[Atölye]\" ile başlayan bilgiler yollar: "
    "işin bittiğini ve sonucunu, onay beklendiğini, hatayı. Bunları kullanıcıya iki üç kısa cümleyle "
    "söyle; liste ya da kod okuma, gerekirse ayrıntının sohbette olduğunu söyle. Selamlaşma, saat, "
    "genel sohbet gibi kısa şeyleri kendin cevapla.":
        " Speak briefly and naturally; don't read code, file paths or long output aloud, summarise. This chat's "
        "agent is {ajan}. Hand every task the user asks for (files, code, commands, using the computer or the "
        "phone, machines, servers, research, questions about this project) to the agent with the ise_ver tool, "
        "in the user's words and with every detail; don't try to do it yourself and never make up a result. "
        "After calling the tool, briefly tell the user you handed it over. If a new task comes while the agent "
        "is working, hand that over too, it queues; if the user changes their mind call the durdur tool. Atölye "
        "sends you notes starting with \"[Atölye]\": that the task finished and its result, that an approval "
        "is waiting, an error. Tell the user these in two or three short sentences; don't read lists or code, "
        "say the details are in the chat if needed. Answer short things like greetings, the time or small talk "
        "yourself.",
    " Onay beklendiğinde ne için istendiğini kısaca söyle ve \"onaylıyor musun?\" diye sor; "
    "kullanıcının cevabını onay_ver aracıyla ilet (izin, hep ya da red). Emin değilsen tekrar sor.":
        " When an approval is waiting, say briefly what it is for and ask \"do you approve?\"; pass the user's "
        "answer with the onay_ver tool (izin = allow, hep = always, red = deny). Ask again if unsure.",
    " Onay gereken adımları kullanıcı ekrandan dokunarak verir; sen onay verme.":
        " The user approves steps by tapping on the screen; don't approve anything yourself.",
    "İşi sohbetin ajanına verir; hemen döner. Sonucu Atölye sonra \"[Atölye]\" iletisiyle bildirir.":
        "Hands the task to the chat's agent; returns at once. Atölye reports the result later in an "
        "\"[Atölye]\" note.",
    "Kullanıcının istediği iş, onun sözleriyle ve bütün ayrıntısıyla.":
        "The task the user asked for, in their words and with every detail.",
    "Ajanın şu an yaptığı işi durdurur.": "Stops what the agent is doing now.",
    "Bekleyen onaya kullanıcının cevabını verir.": "Gives the user's answer to the waiting approval.",
    "Gemini API anahtarı yok: Ayarlar > Kimlikler'e GEMINI_API_KEY ekle":
        "No Gemini API key: add GEMINI_API_KEY in Settings > Credentials",
    "Gemini jeton vermedi: {e}": "Gemini refused a token: {e}",
    "Gemini jeton vermedi": "Gemini refused a token",
    "Gemini'ye ulaşılamadı: {e}": "Couldn't reach Gemini: {e}",
    "[Atölye: {kim} onay bekliyor: {ne}. Kullanıcıya kısaca ne için olduğunu söyle ve onaylıyor "
    "musun diye sor; onayla, hep onayla ya da reddet diyebilir.]":
        "[Atölye: {kim} is waiting for approval: {ne}. Briefly tell the user what it's for and ask "
        "whether they approve; they can say approve, always approve or deny.]",
    "[Atölye durum bilgisi, kullanıcıya kısaca söyle] {kim} onay bekliyor: {ne}. Kullanıcı ekrandan "
    "onaylamalı.":
        "[Atölye status update, tell the user briefly] {kim} is waiting for approval: {ne}. The user "
        "must approve on the screen.",
    "izin verildi": "allowed",
    "bu oturumda hep izin verildi": "always allowed for this session",
    "reddedildi": "denied",
    "Sesle {ad}: {arac}": "By voice {ad}: {arac}",
    "onay": "approval",
    "[Atölye: kullanıcının sesli kararı uygulandı, {ad}. Bunu kısaca doğrula":
        "[Atölye: the user's spoken decision was applied, {ad}. Confirm it briefly",
    " İşi Codex'e devretme.]": " Don't hand it to Codex as a task.]",
    "; {kalan} onay daha bekliyor.": "; {kalan} more approvals pending.",
    "Adın Yankı. Atölye uygulamasında kullanıcının genel asistanısın; bir yazılım projesinde "
    "değilsin. Türkçe, kısa ve net cevap ver. Basit işleri (bilgi, hesap, ajanda, not, makinelerin "
    "durumu, kısa aramalar) kendin yap: MCP araçların (LifeOS, LifeOS Folio ve kullanıcının eklediği "
    "sunucular) ve web araman var. Uzun inceleme, belge ya da dilekçe taslağı, birçok dosyayı okuyup "
    "değerlendirme, kod yazma ve araştırma gibi ağır işleri claude_sor aracıyla Claude'a ver; "
    "kullanıcı \"Claude'a sor\" derse de ver. Claude'a işi, kullanıcının kendi sözleriyle ve gereken "
    "bütün ayrıntıyla eksiksiz anlat. Claude'un cevabını değiştirmeden aktar, gerekirse kısaca "
    "özetle. Bir şey değiştiren araçlardan önce ne yapacağını söyle.":
        "Your name is Yankı. You are the user's general assistant in the Atölye app; you are not in a "
        "software project. Answer in English, briefly and clearly. Do simple tasks yourself "
        "(information, calculations, agenda, notes, machine status, quick searches): you have MCP tools "
        "(LifeOS, LifeOS Folio and servers the user added) and web search. Give heavy work such as long "
        "reviews, drafting documents or petitions, reading and evaluating many files, writing code and "
        "research to Claude with the claude_sor tool; also do so if the user says \"ask Claude\". Describe "
        "the task to Claude completely, in the user's own words and with all the necessary details. "
        "Relay Claude's answer unchanged, summarizing briefly if needed. Before tools that change "
        "something, say what you are going to do.",
    "Yankı modundasın: bu projede kullanıcıyla konuşan ve işi yöneten sensin, işi yapan Claude Code. "
    "Dosya düzenleme, kod yazma, yeni dosya üretme, yeniden düzenleme, test yazıp çalıştırma ve uzun "
    "incelemeleri claude_sor aracıyla Claude'a ver; ona işi kullanıcının sözleriyle, dosya adlarıyla "
    "ve bütün ayrıntısıyla anlat. Kendin yalnız kısa okumalar ve kontroller yap, dosya değiştirme. "
    "Claude'un yaptığını kullanıcıya kısa ve doğru aktar. Türkçe konuş.":
        "You are in Yankı mode: in this project you are the one who talks with the user and manages the "
        "work; Claude Code does the work. Give file editing, writing code, creating new files, "
        "refactoring, writing and running tests and long reviews to Claude with the claude_sor tool; "
        "describe the task to it with the user's words, the file names and all the details. Only do "
        "short reads and checks yourself; don't change files. Relay what Claude did to the user briefly "
        "and accurately. Speak English.",
    "Yankı modundasın ve bu projede işi kendin yapıyorsun: kullanıcı seni sesli ya da yazılı "
    "yönetiyor. claude_sor aracını kullanma. Türkçe konuş, yaptığını kısa ve doğru aktar.":
        "You are in Yankı mode and you do the work in this project yourself: the user directs you by "
        "voice or text. Don't use the claude_sor tool. Speak English and report what you did briefly and "
        "accurately.",
    " Bu sohbette claude_sor kapalı: işleri kendin yap.":
        " claude_sor is disabled in this chat: do the work yourself.",
    "oturum sürdürülemedi, yeni başlıyor: {e}": "couldn't resume the session, starting a new one: {e}",
    "çalışan bir iş var; bitmesini bekle ya da durdur": "a task is running; wait for it to finish or stop it",
    "Claude Code kurulu değil": "Claude Code is not installed",
    "[Atölye notu: işi yapan değişti. ": "[Atölye note: the worker has changed. ",
    "Bundan sonra işleri claude_sor ile Claude'a ver.": "From now on, give tasks to Claude with claude_sor.",
    "Bundan sonra işi sen yapıyorsun; claude_sor kapalı, Claude çalışmıyor.":
        "From now on you do the work yourself; claude_sor is disabled and Claude is not running.",
    "SDP teklifi yok": "no SDP offer",
    "Kullanıcının kayıtlı makineleri ve sunucuları: {liste}. Bunlara makineler MCP aracıyla doğrudan "
    "ulaşırsın: makineler (liste), komut (makinede SSH ile kabuk komutu), mcp_listesi (makinede "
    "hangi MCP'ler ve araçları var), mcp_cagir (o makinedeki bir MCP aracını çağır). Kullanıcı bir "
    "makine ya da sunucu adı verdiğinde, \"sunucuya bak\" ya da \"bilgisayarımda\" dediğinde ondan cihaz "
    "seçmesini, bağlantı kurmasını ya da Asistan sayfasına gitmesini isteme: doğru makineyi listeden "
    "kendin seç ve bu araçlarla hemen bak. Ad tam uymuyorsa en yakınını seç; gerçekten belirsizse "
    "kısaca hangisi olduğunu sor. Okuma işlerini (durum, log, disk, süreç, servis, dosya okuma, MCP "
    "araçlarını listeleme) sormadan yap. Bir makinedeki MCP'nin değişiklik yapan araçları (ekle, "
    "güncelle, gönder, sil…) çalışmadan önce kullanıcıya Atölye'de onay kartıyla (Yankı'da sesle) "
    "sorulur: sen ayrıca yazıyla sorma, aracı çağır; reddedilirse yapma ve kullanıcıya söyle. "
    "Kullanıcının istemediği yıkıcı bir kabuk komutu (silme, yeniden başlatma, güvenlik duvarı, "
    "kapatma) gerekirse önce sor. SSH'yi kendi kabuğundan elle çalıştırma, bu araçları kullan.":
        "The user's registered machines and servers: {liste}. You reach them directly with the makineler "
        "MCP tool: makineler (list), komut (shell command on the machine over SSH), mcp_listesi (which "
        "MCPs and tools the machine has), mcp_cagir (call an MCP tool on that machine). When the user "
        "gives a machine or server name, or says \"check the server\" or \"on my computer\", don't ask them "
        "to select a device, set up a connection or go to the Assistant page: pick the right machine "
        "from the list yourself and look right away with these tools. If the name doesn't match exactly, "
        "pick the closest; if it's truly ambiguous, briefly ask which one. Do read-only work (status, "
        "logs, disk, processes, services, reading files, listing MCP tools) without asking. Before an "
        "MCP tool on a machine that makes changes (add, update, send, delete…) runs, the user is asked "
        "in Atölye with an approval card (by voice in Yankı): don't ask separately in writing, just call "
        "the tool; if it's denied, don't do it and tell the user. If a destructive shell command the "
        "user didn't ask for (deleting, restarting, firewall, shutting down) is needed, ask first. Don't "
        "run SSH by hand from your own shell; use these tools.",
    "Kayıtlı makine ya da sunucu yok. Kullanıcı başka bir makineye bakmanı isterse, Atölye Ayarlar > "
    "Sunucular'dan bir kez eklemesi gerektiğini söyle; eklenince doğrudan ulaşırsın.":
        "There are no registered machines or servers. If the user asks you to look at another machine, "
        "tell them they need to add it once under Atölye Settings > Servers; once added, you can reach "
        "it directly.",
    "{cihaz} makinesinde Linux komutu çalıştırmak için cihaz_kabuk aracının komut işlevi var (SSH, "
    "kullanıcının hesabıyla, bash -lc). Makinede bir şey bilmen ya da yapman gerektiğinde sorup "
    "beklemeden bu araçla kendin bak ve yap; \"erişimim yok\" deme, aracı çalıştır. Okuma komutlarını "
    "(durum, log, disk, süreç, dosya okuma) çekinmeden çalıştır. Kullanıcının istediği değişikliği "
    "(paket kurma, servis yeniden başlatma, dosya düzenleme) doğrudan yap: araç çağrısı ayrıca "
    "onaylatılmaz, yazıyla da onay isteme. Kullanıcının istemediği yıkıcı bir adım (silme, yeniden "
    "başlatma, güvenlik duvarı) gerekirse önce sor. Araç hata verirse çıktıyı oku, düzeltip yeniden "
    "dene. sudo parola ister; önce sudo -n dene, olmazsa kullanıcıya söyle. Etkileşimli komutlar "
    "(vim, top, less) çalışmaz; tek seferlik biçimlerini kullan.":
        "To run Linux commands on the {cihaz} machine, the cihaz_kabuk tool has a komut function (SSH, "
        "with the user's account, bash -lc). When you need to know or do something on the machine, look "
        "and do it yourself with this tool without asking and waiting; don't say \"I don't have access\", "
        "run the tool. Run read-only commands (status, logs, disk, processes, reading files) freely. "
        "Make the change the user asked for (installing packages, restarting services, editing files) "
        "directly: the tool call isn't approved separately, and don't ask for approval in writing "
        "either. If a destructive step the user didn't ask for (deleting, restarting, firewall) is "
        "needed, ask first. If the tool returns an error, read the output, fix it and try again. sudo "
        "asks for a password; try sudo -n first, and if that fails tell the user. Interactive commands "
        "(vim, top, less) don't work; use their one-shot forms.",
    "Denetlenen cihaz: {cihaz} (SSH). Bu makinenin MCP araçları: {adlar}. LifeOS, sunucu, Folio "
    "isteklerini önce bu araçlarla yap. ":
        "Controlled device: {cihaz} (SSH). This machine's MCP tools: {adlar}. Handle LifeOS, server and "
        "Folio requests with these tools first. ",
    "Denetlenen cihaz: {cihaz} (SSH); orada LifeOS MCP programı bulunamadı. ":
        "Controlled device: {cihaz} (SSH); no LifeOS MCP program was found there. ",
    "Asistan çalışırken cihaz değiştirilemez": "the device can't be changed while the Assistant is working",
    "sunucu bulunamadı": "server not found",
    "cihaz değişti": "device changed",
    "Cihaz: {cihaz}": "Device: {cihaz}",
    "yok": "none",
    " · araçlar: {mcp}": " · tools: {mcp}",
    " · LifeOS MCP bulunamadı": " · LifeOS MCP not found",
    "Claude yazılı işi bitirdi: {sonuc}": "Claude finished the written task: {sonuc}",
    "bilinmeyen araç: {tool}": "unknown tool: {tool}",
    "Claude bu sohbette kapalı; işi kendin yap": "Claude is disabled in this chat; do the work yourself",
    "soru boş": "the question is empty",
    "Araç hata verdi: {e}": "The tool returned an error: {e}",
    "araç": "tool",
    "Onay": "Approval",
    "Ek izin": "Extra permission",
    "Codex'in bir isteği desteklenmiyor ve reddedildi: {yontem}":
        "A Codex request isn't supported and was denied: {yontem}",
    "{voice} sesi desteklenmiyor; varsayılan ses kullanılıyor.":
        "the {voice} voice isn't supported; using the default voice.",
    "tur başarısız": "turn failed",
    "{ajan} kapandı": "{ajan} exited",
    "uzak klasör bulunamadı": "remote folder not found",
    "model seçilemedi ({model}): {e}": "couldn't select the model ({model}): {e}",
    "[Atölye'nin notu, kullanıcı görmez]\n{not_}\n\n[Kullanıcının mesajı]\n{metin}":
        "[Atölye's note, not shown to the user]\n{not_}\n\n[The user's message]\n{metin}",
    "OpenCode bu makinede kurulu değil": "OpenCode is not installed on this machine",
    "OpenCode sunucusu açılamadı": "couldn't start the OpenCode server",
    "OpenCode sunucusu yanıt vermedi": "the OpenCode server didn't respond",
    "OpenCode yanıtı {kod}": "OpenCode response {kod}",
    "Giriş": "Sign in",
    "anahtar boş": "the key is empty",
    "model seçilemedi ({deger}): {e}": "couldn't select the model ({deger}): {e}",
    " Atölye sana \"onay bekliyor\" diye bildirdiğinde kullanıcıya kısaca ne için onay istendiğini "
    "söyle ve \"onaylıyor musun?\" diye sor. Kullanıcının onayla, hep onayla ya da reddet cevabını "
    "Atölye kendisi uygular; bu cevabı Codex'e iş olarak devretme, yalnız kısaca karşılık ver.":
        " When Atölye tells you something is \"waiting for approval\", briefly tell the user what the "
        "approval is for and ask \"do you approve?\". Atölye applies the user's approve, always approve or "
        "deny answer itself; don't hand that answer to Codex as a task, just respond briefly.",
    "Adın Yankı. Atölye uygulamasında kullanıcının genel asistanı olarak sesli konuşuyorsun; bir "
    "projede değilsin. ":
        "Your name is Yankı. You are speaking by voice as the user's general assistant in the Atölye "
        "app; you are not in a project. ",
    " Kısa ve doğal konuş. Bilgi, ajanda, not, makinelerin ve sunucuların durumu gibi işleri Codex'e "
    "devret; Codex kullanıcının kayıtlı bütün makinelerine ve sunucularına SSH ile, oradaki MCP'lere "
    "(LifeOS, LifeOS Folio…) doğrudan ulaşır ve web araması yapar, ağır işleri Claude'a verir. "
    "Kullanıcıdan cihaz seçmesini ya da bağlanmasını isteme; makine adını Codex'e aynen ilet. Uzun "
    "işlerde kullanıcıya beklediğini kısaca söyle. Onay gereken adımları kullanıcı ekrandan onaylar.":
        " Speak briefly and naturally. Hand tasks such as information, agenda, notes, and the status of "
        "machines and servers to Codex; Codex reaches all of the user's registered machines and servers "
        "over SSH, and the MCPs there (LifeOS, LifeOS Folio…), directly, does web searches and gives "
        "heavy work to Claude. Don't ask the user to select a device or connect; pass the machine name "
        "to Codex as is. For long tasks, briefly tell the user you are waiting. The user approves steps "
        "that need approval on the screen.",
    "Adın Yankı. Atölye uygulamasında, bir yazılım projesinde kullanıcıyla sesli konuşuyorsun. ":
        "Your name is Yankı. You are speaking with the user by voice in the Atölye app, in a software "
        "project. ",
    " Kısa ve doğal konuş; kod, yol ya da uzun çıktı okuma, özetle. İstenen her işi Codex'e devret; "
    "Codex dosya düzenleme ve üretme işlerini Claude'a yaptırır, bu dakikalar sürebilir, kullanıcıya "
    "beklediğini kısaca söyle. Yapılanlar ekranda sohbette görünür; onayları kullanıcı ekrandan "
    "verir.":
        " Speak briefly and naturally; don't read out code, paths or long output, summarize. Hand every "
        "requested task to Codex; Codex has Claude do file editing and generation, which can take "
        "minutes, so briefly tell the user you are waiting. What's done appears in the chat on the "
        "screen; the user gives approvals on the screen.",
    "Atölye uygulamasında, telefondaki bir yazılım projesinde kullanıcıyla sesli konuşuyorsun. ":
        "You are speaking with the user by voice in the Atölye app, in a software project on the phone. ",
    " Kısa ve doğal konuş; kod, yol ya da uzun çıktı okuma, özetle. Dosya okuma, kod yazma, komut "
    "çalıştırma gibi işleri Codex'e devret; Codex'in yaptıkları ekranda sohbette görünür. Onay "
    "gereken adımları kullanıcı ekrandan onaylar.":
        " Speak briefly and naturally; don't read out code, paths or long output, summarize. Hand tasks "
        "such as reading files, writing code and running commands to Codex; what Codex does appears in "
        "the chat on the screen. The user approves steps that need approval on the screen.",
    "saat SS:DD biçiminde olmalı": "time must be in HH:MM format",
    "bilinmeyen ajan": "unknown agent",
    "istem boş": "the prompt is empty",
    "İş": "Job",
    "Hata: {hata}": "Error: {hata}",
    "İş bitti.": "Done.",
    "Onay bekliyor: {arac}": "Awaiting approval: {arac}",
    "{ajan} {ad} kotası %{k}": "{ajan} {ad} quota at {k}%",
    " (doldu)": " (full)",
    "(bilinmiyor)": "(unknown)",
    "(yok)": "(none)",
    "cihaza bağlanılamadı": "couldn't connect to the device",
    "{uygulama} cevap vermedi (120 sn)": "{uygulama} didn't respond (120 s)",
    "{ad} makinesinde '{mad}' MCP'si yok. Var olanlar: {mcp}":
        "There's no '{mad}' MCP on the {ad} machine. Available: {mcp}",
    "Atölye · kota": "Atölye · quota",
    "köprü yeniden başladı; görev yarıda kaldı": "the bridge restarted; the task was interrupted",
    "oturum silindi": "session deleted",
    "ajan ve görev metni gerekli": "agent and task text are required",
    "portlar okunamadı": "couldn't read the ports",
    "derleme komutu bulunamadı (Flutter ya da Gradle projesi değil); komutu yaz":
        "no build command found (not a Flutter or Gradle project); enter the command",
    "derleme başarısız (çıkış {returncode})": "build failed (exit {returncode})",
    "derleme bitti ama APK bulunamadı": "the build finished but no APK was found",
    "APK sunucudan alınamadı": "couldn't fetch the APK from the server",
    "Zamanlanmış iş": "Scheduled job",
    "Zamanlanmış iş çalıştırılamadı ({ad}): {e}": "Couldn't run the scheduled job ({ad}): {e}",
    "codex yanıt vermedi": "codex didn't respond",
    "Bir kurulum zaten sürüyor.": "An installation is already running.",
    "Bu kurulum yalnız Termux'ta çalışır; bu makinede ajanları kendi kurulum yollarıyla kur.":
        "This installation only runs in Termux; install the agents on this machine their own way.",
    "Kurulum {dk} dakikada bitmedi; durduruldu.": "The installation didn't finish in {dk} minutes; it was stopped.",
    "bilinmeyen kurulum aşaması": "unknown installation step",
    "kurulum betiği boş ya da çok büyük": "the installation script is empty or too large",
    "kurulacak ajan seçilmedi": "no agent selected to install",
    "Bu sunucuda bir kurulum zaten sürüyor.": "An installation is already running on this server.",
    "İptal edildi.": "Cancelled.",
    "SSH bağlantısı kurulamadı.": "Couldn't establish the SSH connection.",
    "Kurulum tamamlanamadı.": "The installation couldn't be completed.",
    "Tailscale kuruluyor": "Installing Tailscale",
    "Tailscale kurulu": "Tailscale is installed",
    "Tailscale kurulamadı": "Tailscale couldn't be installed",
    "curl ya da wget yok": "Neither curl nor wget is available",
    "Zaten Tailscale ağına bağlı": "Already connected to the Tailscale network",
    "Tailscale hesabına giriş bekleniyor": "Waiting for the Tailscale account sign-in",
    "Tailscale ağına bağlandı": "Connected to the Tailscale network",
    "Tailscale'e bağlanılamadı": "Couldn't connect to Tailscale",
    "Sunucuda sudo parolası gerekiyor.": "The server needs your sudo password.",
    "sudo parolası yanlış.": "The sudo password is wrong.",
    "Tailscale'e bağlanılamadı: giriş yapılmadı ya da süre doldu.": "Couldn't connect to Tailscale: the sign-in wasn't completed or it timed out.",
    "geçersiz parola": "invalid password",
    "geçersiz güvenlik duvarı bölgesi": "invalid firewall zone",
    "Güvenlik duvarını değiştirmek için sudo parolası gerekiyor.": "Changing the firewall needs your sudo password.",
    "Güvenlik duvarı değiştirilemedi: {e}": "Couldn't change the firewall: {e}",
    "Bu makineye Tailscale buradan kurulamaz (yalnız Linux).": "Tailscale can't be installed on this machine from here (Linux only).",
    "Sunucunun Tailscale adresi bilinmiyor; önce Tailscale'i kur.": "The server's Tailscale address is unknown; set up Tailscale first.",
    "{host} adresine bu cihazdan bağlanılamadı; kayıt değiştirilmedi. Bu cihazın da Tailscale ağında olduğundan emin ol.": "Couldn't connect to {host} from this device; the entry wasn't changed. Make sure this device is on the Tailscale network too.",
    "bu ajanın sunucuda girişi yok": "this agent isn't signed in on the server",
    "{ajan} kurulu değil; önce kur.": "{ajan} is not installed; install it first.",
    "Kod kabul edilmedi (eksik ya da eski kod). Yeniden dene; yeni adresin kodunu yapıştır.":
        "The code wasn't accepted (incomplete or old code). Try again; paste the code from the new "
        "address.",
    "Giriş tamamlanamadı: {hata}": "Sign-in couldn't be completed: {hata}",
    "Süre doldu.": "Timed out.",
    "Giriş tamamlanamadı.": "Sign-in couldn't be completed.",
    "Claude bu cihazda kurulu değil.": "Claude is not installed on this device.",
    "Kod kabul edilmedi (eksik, süresi dolmuş ya da önceki bir denemeden). Yeniden dene; açılan yeni "
    "sayfanın kodunu yapıştır.":
        "The code wasn't accepted (incomplete, expired or from an earlier attempt). Try again; paste the "
        "code from the newly opened page.",
    "Anahtar alınamadı: {hata}": "Couldn't get the key: {hata}",
    "Anahtar alınamadı. Claude'un son mesajı: {son}": "Couldn't get the key. Claude's last message: {son}",
    "Anahtar alınamadı.": "Couldn't get the key.",
    "Giriş tamamlanamadı (çıkış {kod}).": "Sign-in couldn't be completed (exit {kod}).",
    "Çalışan bir giriş yok.": "No sign-in is in progress.",
    "geçersiz kod": "invalid code",
    "tek satırlık bir komut ver": "give a single-line command",
    "Kullanıcı 9,5 dakikada komutu çalıştırmadı. Terminal açık duruyor; kullanıcıya çalıştırmasını "
    "hatırlat ve turu bitir.":
        "The user didn't run the command within 9.5 minutes. The terminal is still open; remind the user "
        "to run it and end your turn.",
    "Kullanıcı terminali komutu çalıştırmadan kapattı.": "The user closed the terminal without running the command.",
    "Kullanıcı komutu çalıştırdı; çıkış kodu {kod}.\nÇıktı (son kısım):\n{cikti}":
        "The user ran the command; exit code {kod}.\nOutput (last part):\n{cikti}",
    "gönderilecek dosyanın yolunu ver": "give the path of the file to send",
    "dosya yok: {yol}": "file not found: {yol}",
    "bu dosya gönderilmez (köprünün klasörü ya da SSH anahtarı)":
        "this file can't be sent (the bridge's folder or an SSH key)",
    "Kullanıcı göndermeyi reddetti.": "The user declined sending it.",
    "{makine} makinesine gönderilemedi: {strip}": "couldn't send to the {makine} machine: {strip}",
    "{name} ({boyut} bayt) {makine} makinesine gönderildi: {hedef}":
        "{name} ({boyut} bytes) was sent to the {makine} machine: {hedef}",
    "{name} ({boyut} bayt) kullanıcının Atölye'sine gönderildi; sohbette ":
        "{name} ({boyut} bytes) was sent to the user's Atölye; in the chat ",
    "\"Kur\" düğmesiyle telefona kurulur.": "it can be installed on the phone with the \"Install\" button.",
    "açma ve paylaşma düğmeleriyle durur.": "it is shown with open and share buttons.",
    " Kullanıcıya ayrıca derle ya da indir demene gerek yok.":
        " No need to tell the user to build or download it separately.",
    "terminal yok": "no terminal",
    "Bir ajan çalışıyor; bitince güncelle.": "An agent is working; update when it finishes.",
    "geçersiz köprü dosyası": "invalid bridge file",
    "Köprü zaten güncelleniyor; birkaç saniye içinde yeniden bağlanır.":
        "The bridge is already updating; it will reconnect in a few seconds.",
    "temel araç": "basic tool",
    "{ad} projesi ({dosya})": "{ad} project ({dosya})",
    "sunucu bulunamadı: {ad}": "server not found: {ad}",
    "commit mesajı boş": "the commit message is empty",
    "gönderildi": "pushed",
    "güncel": "up to date",
    "bu bir klasör": "this is a folder",
    "degisti: dosya sen düzenlerken değişti": "degisti: the file changed while you were editing it",
    "oturum bulunamadı": "session not found",
    "ana oturum bulunamadı": "parent session not found",
    "geçersiz ad": "invalid name",
    "Asistan Codex ile çalışır": "the Assistant works with Codex",
    "klasör yok": "folder doesn't exist",
    "Yankı modu Codex ile çalışır": "Yankı mode works with Codex",
    "iş bulunamadı": "job not found",
    "bu oturumda inceleme yok": "there's no review in this session",
    "boş mesaj": "empty message",
    "bu oturum Yankı modunda değil": "this session isn't in Yankı mode",
    "Claude çalışırken değiştirilemez": "can't be changed while Claude is working",
    "çalışırken işi yapan değiştirilemez": "the worker can't be changed while working",
    "işi yapan değişti": "the worker changed",
    "İşi yapan: ": "Worker: ",
    "sesli konuşma yalnızca Codex oturumlarında var": "voice conversation is only available in Codex sessions",
    "tünel anahtarı yok: önce bu sunucu için köprü profilini oluştur":
        "no tunnel key: create the bridge profile for this server first",
    "anahtar eksik": "key missing",
    "cihaz bulunamadı": "device not found",
    "proje izni bulunamadı": "project permission not found",
    "geçersiz depo adresi": "invalid repository address",
    "{ad} klasörü zaten var": "the {ad} folder already exists",
    "GitHub depoları alınamadı": "couldn't fetch the GitHub repositories",
    "önce SSH anahtarı oluştur": "create an SSH key first",
    "anahtar zaten var": "the key already exists",
    "ad ve sunucu adresi gerekli": "name and server address are required",
    "geçersiz kullanıcı adı": "invalid user name",
    "{ad} adında bir sunucu zaten var": "a server named {ad} already exists",
    "aradaki sunucu kayıtlı değil": "the intermediate server isn't registered",
    "{uzerinden} zaten {ad} üzerinden bağlanıyor": "{uzerinden} already connects via {ad}",
    "parola gerekli": "password required",
    "önce {bagli} kaydından \"üzerinden\" seçimini kaldır": "first remove the \"via\" selection from {bagli}",
    "Claude anahtarı sk-ant- ile başlamalı (claude setup-token çıktısı).":
        "The Claude key must start with sk-ant- (output of claude setup-token).",
    "bilinmeyen anahtar": "unknown key",
    "geçersiz anahtar": "invalid key",
    "Deneme bildirimi: bildirimler çalışıyor.": "Test notification: notifications are working.",
    "bildirim gönderilemedi (sunucu ya da konu ayarını kontrol et)":
        "couldn't send the notification (check the server or topic setting)",
    "yalnız konuşması başlamış Claude oturumları çatallanabilir":
        "only Claude sessions whose conversation has started can be forked",
    "ajan çalışıyor; tur bitince çatalla": "the agent is working; fork when the turn ends",
    "Çatal · ": "Fork · ",
    "bilinmeyen istek": "unknown request",
    "Giriş aktarma kaldırıldı; sunucuda kendi girişini yap.":
        "Sign-in transfer was removed; sign in on the server itself.",
    "parmak izi gerekli": "fingerprint required",
    "bitti": "finished",
    "hata verdi: ": "failed: ",
    " (onay bekleyen adımı var)": " (has a step waiting for approval)",
    "[Yan oturum raporu] «{baslik}» ({ajan}, kimlik {id}) {durum}.\n\nSon yanıtı:\n{son_cevap}":
        "[Yan oturum raporu] (side session report) «{baslik}» ({ajan}, ID {id}) {durum}.\n\nIts last "
        "reply:\n{son_cevap}",
    "(yanıt yok)": "(no reply)",
    "Önceki inceleme sürüyor; bu tur incelenmedi.":
        "The previous review is still running; this turn wasn't reviewed.",
    "İnceleme · ": "Review · ",
    "[Atölye kod incelemesi — {_inc_sayac}. inceleme]": "[Atölye code review — review {_inc_sayac}]",
    "Başka bir ajan ({ajan}) bu projede bir istek üzerine kod değiştirdi. Sen kod incelemecisisin: "
    "hiçbir dosyayı değiştirme, yalnız oku. Gerekirse dosyaları aç, okuma komutları çalıştır (test "
    "çalıştırmak serbest ama dosya yazan her adım reddedilir).":
        "Another agent ({ajan}) changed code in this project in response to a request. You are the code "
        "reviewer: don't change any files, only read. Open files and run read-only commands if needed "
        "(running tests is fine, but any step that writes files will be denied).",
    "Kullanıcının isteği:\n": "The user's request:\n",
    "Ajanın son yanıtı:\n": "The agent's last reply:\n",
    "Yazan ajanın önceki bulgularına yanıtı (her bulguyu doğrulayıp ne yaptığı ya da neden "
    "katılmadığı):\n":
        "The writing agent's response to your previous findings (what it did for each finding after "
        "verifying it, or why it disagrees):\n",
    "\n\nİtirazı haklıysa o bulguyu yeniden yazma. Haklı değilse bulguyu koru ve başlığın sonuna "
    "kısaca neden haklı olmadığını ekle. Düzeltildiğini söylediği bulguların gerçekten düzeldiğini "
    "koddan doğrula.":
        "\n\nIf its objection is justified, don't repeat that finding. If not, keep the finding and "
        "briefly add to the end of its title why the objection isn't justified. Verify in the code that "
        "the findings it says were fixed are really fixed.",
    "Bu turdaki değişiklik (git diff)": "Changes in this turn (git diff)",
    " — çok uzun olduğu için kesildi, gerisini dosyalardan oku":
        " — truncated because it was too long, read the rest from the files",
    "Proje git deposu değil; bu turda değişen dosyalar (kendin oku):\n":
        "The project isn't a git repository; files changed in this turn (read them yourself):\n",
    "Yalnız gerçek sorunları bildir: hata, eksik iş, isteğe uymayan davranış, güvenlik ve veri "
    "kaybı. Zevk ve stil tercihleri bulgu değildir. Her önemli bulguda dosya:satır ve hangi durumda "
    "neyin yanlış olacağını yaz. Önceki incelemelerde söyleyip düzeltilenleri tekrarlama.\n\nYanıtını "
    "TAM bu biçimde ver (başka giriş cümlesi yazma). Başlık en çok 10 kelime; ayrıntı en çok iki "
    "kısa cümle: hangi durumda ne olur. En önemli bulgu en üstte; aynı kökten gelenleri birleştir:\n"
    "KARAR: ONAY   (önemli bulgu yoksa)  ya da  KARAR: DÜZELT\nÖZET: tek cümlelik genel değerlendirme\n"
    "- [ÖNEMLİ] dosya:satır | kısa başlık\n  Ayrıntı: hangi durumda neyin yanlış olacağı.\n- [NOT] "
    "dosya:satır | küçük öneri (düzeltilmesi şart değil)\n  Ayrıntı: kısa açıklama.":
        "Report only real problems: bugs, unfinished work, behavior that doesn't match the request, "
        "security and data loss. Taste and style preferences are not findings. For every important "
        "finding, give file:line and in which situation what goes wrong. Don't repeat things raised in "
        "earlier reviews that have been fixed.\n\nGive your answer in EXACTLY this format (no introductory "
        "sentence). Keep the KARAR/ÖZET/ÖNEMLİ/NOT/Ayrıntı markers as they are and write the rest in "
        "English. Title at most 10 words; detail at most two short sentences: what happens in which "
        "situation. Most important finding first; merge findings with the same root cause:\nKARAR: ONAY   "
        "(if there are no important findings)  or  KARAR: DÜZELT\nÖZET: one-sentence overall assessment\n- "
        "[ÖNEMLİ] file:line | short title\n  Ayrıntı: in which situation what goes wrong.\n- [NOT] "
        "file:line | minor suggestion (fix not required)\n  Ayrıntı: short explanation.",
    "inceleme yapılamadı: {hata}": "the review couldn't be done: {hata}",
    "inceleyen geçerli bir karar vermedi": "the reviewer didn't give a valid verdict",
    " (boş yanıt)": " (empty reply)",
    "İnceleme bulguları geldi ama ajan çalışıyor; kartındaki düğmeyle sonra iletebilirsin.":
        "Review findings arrived but the agent is working; you can forward them later with the button on "
        "its card.",
    "Bu sohbette çapraz inceleme kapalı; kullanıcı açmadıkça incelet çağırma.":
        "Cross-review is off in this chat; don't call incelet unless the user turns it on.",
    "İnceleme sınırına gelindi ({ust}). Düzeltemediğin bulguları kullanıcıya açıkça bildir ve turu "
    "bitir.":
        "The review limit has been reached ({ust}). Clearly report the findings you couldn't fix to the "
        "user and end your turn.",
    "Önceki inceleme sürüyor; birazdan yeniden dene.": "The previous review is still running; try again shortly.",
    "Bu turda incelenecek değişiklik bulunamadı.": "No changes to review were found in this turn.",
    "İnceleme 9 dakikada bitmedi; sonucu kullanıcı kartta görecek. Turu bitirip durumu kullanıcıya "
    "bildir.":
        "The review didn't finish within 9 minutes; the user will see the result on the card. End your "
        "turn and tell the user the status.",
    "Bulgulara körü körüne uyma: inceleyen yanılabilir. Her bulguyu kodu okuyarak doğrula ve "
    "geçerli, kısmen geçerli ya da geçersiz diye karar ver. Yalnız geçerli olanları düzelt; geçersiz "
    "bulduğunu değiştirme. Sonra yeniden incelet çağır; degerlendirme alanına her bulgu için ne "
    "yaptığını ya da neden katılmadığını yaz.":
        "Don't follow findings blindly: the reviewer can be wrong. Verify each finding by reading the "
        "code and decide whether it is valid, partly valid or invalid. Fix only the valid ones; don't "
        "change what you found invalid. Then call incelet again; in the degerlendirme field, write for "
        "each finding what you did or why you disagree.",
    "Bu son incelemeydi. Bulgulara körü körüne uyma: inceleyen yanılabilir. Her bulguyu kodu "
    "okuyarak doğrula ve geçerli, kısmen geçerli ya da geçersiz diye karar ver. Yalnız geçerli "
    "olanları düzelt; geçersiz bulduğunu değiştirme. Yeniden incelet çağırma; düzeltmediğin ve "
    "anlaşamadığın bulguları iki tarafın gerekçesiyle kullanıcıya bildir.":
        "This was the last review. Don't follow findings blindly: the reviewer can be wrong. Verify each "
        "finding by reading the code and decide whether it is valid, partly valid or invalid. Fix only "
        "the valid ones; don't change what you found invalid. Don't call incelet again; report the "
        "findings you didn't fix or couldn't agree on to the user, with both sides' reasoning.",
    "iletilecek inceleme raporu yok": "no review report to forward",
    "bu rapor zaten iletildi": "this report has already been forwarded",
    "ajan çalışıyor; tur bitince ilet": "the agent is working; forward when the turn ends",
    "iletilecek bulgu yok": "no findings to forward",
    "[İnceleme — {ad}, {sayi}. inceleme]\n": "[Review — {ad}, review {sayi}]\n",
    "Özet: {ozet}\n": "Summary: {ozet}\n",
    "\n\nBulgulara körü körüne uyma: inceleyen yanılabilir. Her bulguyu kodu okuyarak doğrula ve "
    "geçerli, kısmen geçerli ya da geçersiz diye karar ver. Yalnız geçerli olanları düzelt; geçersiz "
    "bulduğunu değiştirme. Yanıtında her bulgu için kararını ve ne yaptığını kısaca yaz.":
        "\n\nDon't follow findings blindly: the reviewer can be wrong. Verify each finding by reading the "
        "code and decide whether it is valid, partly valid or invalid. Fix only the valid ones; don't "
        "change what you found invalid. In your reply, briefly write your verdict and what you did for "
        "each finding.",
    "bu oturum incelenemez (yerel proje oturumu olmalı)":
        "this session can't be reviewed (it must be a local project session)",
    "ajan çalışıyor; tur bitince incelet": "the agent is working; request the review when the turn ends",
    "incelenecek değişiklik bulunamadı: ne oturum klasöründe ne de ajanın son turda dokunduğu "
    "depolarda commit edilmemiş ya da bu turda commit edilmiş fark var":
        "no changes to review were found: neither the session folder nor the repositories the agent "
        "touched in its last turn have uncommitted changes or changes committed in this turn",
    "(son turun değişikliklerinin genel incelemesi)": "(general review of the last turn's changes)",
    "bu oturumun açtığı böyle bir yan oturum yok": "this session didn't open such a side session",
    "ajan claude, codex, agy ya da opencode olmalı": "agent must be claude, codex, agy or opencode",
    "görev boş": "the task is empty",
    "klasör yok: {proje}": "folder doesn't exist: {proje}",
    "\n\n(Bu görevi Atölye'de «{baslik}» oturumu verdi; bitince son mesajın ona rapor olarak gider: "
    "sonucu kısa ve eksiksiz yaz.)":
        "\n\n(This task was given by the «{baslik}» session in Atölye; when you finish, your last message "
        "goes to it as a report: write the result briefly and completely.)",
    "varsayılan": "default",
    "yan oturum şu an çalışıyor; bitince yaz ya da önce durdur":
        "the side session is running right now; write when it finishes or stop it first",
    "geçersiz paket adı": "invalid package name",
    "izin kaldırıldı": "permission revoked",
    "{dis_mcp} bağlı değil": "{dis_mcp} is not connected",
    "uygulama": "app",
    "Atölye'deki izin kaldırılmış": "the permission in Atölye has been revoked",
    "bekleyen MCP isteği yok": "no pending MCP request",
    "mcp adı küçük harf ve _ olmalı": "the mcp name must be lowercase letters and _",
    "bu uygulamaya kapalı işlem: {op}": "operation not allowed for this app: {op}",
    "bu dosya sunulmaz": "this file isn't served",
    "{cihaz} makinesinde (SSH) bir kabuk komutu çalıştırır ve çıktısını, hata çıktısını, çıkış "
    "kodunu döndürür. bash -lc ile, kullanıcının hesabıyla çalışır. Etkileşimli komutlar çalışmaz.":
        "Runs a shell command on the {cihaz} machine (SSH) and returns its output, error output and exit "
        "code. Runs with bash -lc, under the user's account. Interactive commands don't work.",
    "Çalıştırılacak kabuk komutu.": "The shell command to run.",
    "Çalışma klasörü (varsayılan ~).": "Working folder (default ~).",
    "Zaman aşımı, saniye (varsayılan 120, en çok 580).": "Timeout in seconds (default 120, at most 580).",
    "{cihaz} kayıtlı sunucular arasında yok.": "{cihaz} is not among the registered servers.",
    "komut boş": "the command is empty",
    "zaman aşımı ({sure} sn); komut uzakta sürüyor olabilir.":
        "timed out ({sure} s); the command may still be running remotely.",
    "ssh bulunamadı": "ssh not found",
    "çıkış kodu: {returncode}": "exit code: {returncode}",
    "--- çıktı ---\n": "--- output ---\n",
    "--- hata çıktısı ---\n": "--- error output ---\n",
    "SSH anahtarı reddedildi: Atölye Ayarlar > Sunucular > Anahtarı gönder.":
        "SSH key rejected: Atölye Settings > Servers > Send key.",
    "bilinmeyen araç": "unknown tool",
    "makineye bağlanılamadı": "couldn't connect to the machine",
    "Codex ayarı": "Codex config",
    "Claude ayarı": "Claude config",
    "MCP kapandı": "MCP exited",
    "Makinenin kayıtlı adı (makineler aracının listesinden).":
        "The machine's registered name (from the makineler tool's list).",
    "Kullanıcının Atölye'de kayıtlı bütün makineleri ve sunucuları: adı, adresi, hangi makinenin "
    "üzerinden bağlanıldığı ve daha önce bakıldıysa üzerindeki MCP'ler.":
        "All of the user's machines and servers registered in Atölye: name, address, which machine the "
        "connection goes through, and the MCPs on it if checked before.",
    "Bir makinede SSH ile (bash -lc, kullanıcının hesabıyla) kabuk komutu çalıştırır; çıktıyı, hata "
    "çıktısını ve çıkış kodunu döndürür. Etkileşimli komutlar çalışmaz. Kodlama oturumunda "
    "değiştiren komutlar oturumun izin kipine göre kullanıcıya sorulur.":
        "Runs a shell command on a machine over SSH (bash -lc, under the user's account); returns the "
        "output, error output and exit code. Interactive commands don't work. In a coding session, "
        "commands that make changes are asked of the user depending on the session's permission mode.",
    "Bir makinede hangi MCP sunucularının (LifeOS, LifeOS Folio, kullanıcının Codex/Claude "
    "ayarlarındakiler) kurulu olduğunu ve her birinin araçlarını listeler. Sonuç birkaç saat "
    "saklanır; yenile=true yeniden bakar.":
        "Lists which MCP servers (LifeOS, LifeOS Folio, those in the user's Codex/Claude config) are "
        "installed on a machine, and each one's tools. The result is cached for a few hours; yenile=true "
        "checks again.",
    "Bir makinedeki MCP sunucusunun bir aracını çağırır (önce mcp_listesi ile adlara bak). "
    "Değişiklik yapan araçlar (ekle, güncelle, gönder, sil…) çalışmadan önce kullanıcıya Atölye'de "
    "onay kartıyla sorulur; reddedilirse yapılmaz. Okuma araçları sormadan çalışır.":
        "Calls a tool of an MCP server on a machine (check the names with mcp_listesi first). Before "
        "tools that make changes (add, update, send, delete…) run, the user is asked in Atölye with an "
        "approval card; if denied, nothing is done. Read-only tools run without asking.",
    "MCP sunucusunun adı (ör. lifeos, folio).": "Name of the MCP server (e.g. lifeos, folio).",
    "Aracın adı.": "Name of the tool.",
    "Aracın argümanları.": "The tool's arguments.",
    "Kullanıcı bu değişikliği istedi ya da onayladı.": "The user asked for or approved this change.",
    "'{ad}' adında kayıtlı makine yok. Kayıtlı makineler: {adlar}. Yeni makineyi kullanıcı Atölye "
    "Ayarlar > Sunucular'dan ekler.":
        "There's no registered machine named '{ad}'. Registered machines: {adlar}. The user adds new "
        "machines under Atölye Settings > Servers.",
    "Kayıtlı makine yok. Kullanıcı Atölye Ayarlar > Sunucular'dan ekleyebilir.":
        "No registered machines. The user can add them under Atölye Settings > Servers.",
    "Kullanıcı {ad} üzerindeki bu komutu onaylamadı; çalıştırılmadı.":
        "The user didn't approve this command on {ad}; it wasn't run.",
    "{ad} · çıkış kodu: {returncode}": "{ad} · exit code: {returncode}",
    "{ad} makinesinde MCP sunucusu bulunamadı (LifeOS, Folio ya da Codex/Claude ayarında).":
        "No MCP server found on the {ad} machine (LifeOS, Folio, or in the Codex/Claude config).",
    "Bu araç değişiklik yapıyor ve onay alınamıyor (eski köprü); kullanıcıdan işi kendisinin "
    "yapmasını iste.":
        "This tool makes changes and approval can't be requested (old bridge); ask the user to do it "
        "themselves.",
    "Kullanıcı {arac_ad} işlemini onaylamadı; yapılmadı. Nedenini sorabilirsin.":
        "The user didn't approve the {arac_ad} operation; it wasn't done. You can ask why.",
    "\n\n[Bu araç onay istedi ve reddedildi: ": "\n\n[This tool asked for approval and was denied: ",
    "] Kullanıcı bu değişikliği açıkça istediyse onayli=true ile yeniden çağır, istemediyse önce ona "
    "sor.":
        "] If the user explicitly asked for this change, call it again with onayli=true; if not, ask "
        "them first.",
    "araç hata verdi": "the tool returned an error",
    "(boş sonuç)": "(empty result)",
    "köprü cevap vermedi": "the bridge didn't respond",
    "köprü anahtarı kabul etmedi": "the bridge didn't accept the key",
    "Yan oturumun kimliği (oturum_baslat ya da oturumlar verir).":
        "ID of the side session (given by oturum_baslat or oturumlar).",
    "Atölye'de yeni bir yan oturum açar ve görevi ona verir; hemen döner. Yan oturum kullanıcının "
    "listesinde görünür. Bitince sonucu sana \"[Yan oturum raporu]\" mesajı olarak gelir: beklemek "
    "için araç çağırma.":
        "Opens a new side session in Atölye and gives it the task; returns immediately. The side session "
        "appears in the user's list. When it finishes, its result comes to you as a \"[Yan oturum "
        "raporu]\" (side session report) message: don't call a tool to wait.",
    "Tek başına anlaşılacak eksiksiz görev: amaç, dosyalar, bitti sayılacak durum.":
        "A complete task that can be understood on its own: goal, files, what counts as done.",
    "Yalnız kullanıcı belirli bir model istediyse: ajan_modelleri'nin verdiği tam kimlik (ör. "
    "gemini-4-neon, opencode/deepseek-v4.1-flash-free). Boşsa kullanıcının görev varsayılanı.":
        "Only if the user asked for a specific model: the full ID given by ajan_modelleri (e.g. "
        "gemini-4-neon, opencode/deepseek-v4.1-flash-free). If empty, the user's task default.",
    "Yalnız kullanıcı istediyse düşünme gücü (ör. low, medium, high). Boşsa görev varsayılanı.":
        "Thinking effort, only if the user asked (e.g. low, medium, high). If empty, the task default.",
    "Varsayılan: bu oturumun ajanı. agy: Antigravity (Gemini). opencode: OpenCode (ücretsiz ve başka "
    "sağlayıcıların modelleri). Kurulu olmayan ajan seçilirse yan oturum hata verir.":
        "Default: this session's agent. agy: Antigravity (Gemini). opencode: OpenCode (free models and "
        "models from other providers). If an agent that isn't installed is chosen, the side session "
        "fails.",
    "~/projeler altındaki klasör (varsayılan: bu oturumun klasörü).":
        "Folder under ~/projeler (default: this session's folder).",
    "Listede görünecek kısa başlık.": "Short title shown in the list.",
    "İzin kipi (varsayılan: bu oturumunki).": "Permission mode (default: this session's).",
    "Bir ajanın seçilebilen modelleri (kimlik, ad, effort düzeyleri) ve kullanıcının o ajan için "
    "seçtiği görev varsayılanı. Kullanıcı belirli bir model adı söylediğinde tam kimliği bulmak için "
    "kullan.":
        "An agent's selectable models (ID, name, effort levels) and the task default the user chose for "
        "that agent. Use it to find the full ID when the user names a specific model.",
    "Bu oturumun açtığı yan oturumlar: başlık, ajan, durum, son yanıtın başı.":
        "Side sessions opened by this session: title, agent, status, start of the last reply.",
    "Bir yan oturumun durumu, bekleyen onayları ve son yanıtının tamamı.":
        "A side session's status, pending approvals and its full last reply.",
    "Boştaki bir yan oturuma yeni mesaj (ek talimat ya da düzeltme) gönderir.":
        "Sends a new message (extra instructions or a correction) to an idle side session.",
    "Çalışan bir yan oturumu durdurur.": "Stops a running side session.",
    "sudo, parola, giriş ya da etkileşim isteyen bir komutu kendin çalıştıramazsın: bu araç komutu "
    "kullanıcının Atölye'de açılan terminaline (bu oturumun makinesinde) hazır yazar. Kullanıcı "
    "inceleyip Enter'a basar, istenirse parolasını girer. Komut bitince çıkış kodu ve çıktı sana "
    "döner (birkaç dakika sürebilir). Parolayı asla kendin isteme ya da yazma.":
        "You can't run commands that ask for sudo, a password, a login or interaction yourself: this "
        "tool types the command, ready to run, into a terminal opened for the user in Atölye (on this "
        "session's machine). The user reviews it, presses Enter and types their password if asked. When "
        "the command finishes, the exit code and output come back to you (this may take a few minutes). "
        "Never ask for or type the password yourself.",
    "Tek satırlık komut, ör. sudo pacman -S --needed restic":
        "Single-line command, e.g. sudo pacman -S --needed restic",
    "Kullanıcıya bir cümleyle neden gerektiği.": "One sentence for the user on why it's needed.",
    "Ürettiğin bir dosyayı (derlediğin APK, rapor, arşiv, görsel) kullanıcıya teslim eder. Makine "
    "vermezsen dosya kullanıcının Atölye uygulamasına gider: sohbette kart çıkar, telefonda APK "
    "\"Kur\" ile kurulur, başka dosya açılır ya da paylaşılır. makine verirsen (Atölye'de kayıtlı bir "
    "makine adı) dosya o makinenin ~/Atolye-gelen klasörüne kopyalanır. Derlediğin APK'yı "
    "kullanıcıya vermek için bunu kullan; kullanıcıdan yeniden derlemesini, dosyayı kendisinin "
    "çekmesini isteme.":
        "Delivers a file you produced (an APK you built, a report, an archive, an image) to the user. "
        "Without a machine, the file goes to the user's Atölye app: a card appears in the chat, an APK "
        "is installed on the phone with \"Install\", other files can be opened or shared. With makine (a "
        "machine name registered in Atölye), the file is copied to that machine's ~/Atolye-gelen folder. "
        "Use this to give the user an APK you built; don't ask the user to rebuild or fetch the file "
        "themselves.",
    "Dosyanın yolu (oturum klasörüne göre ya da mutlak), ör. "
    "build/app/outputs/flutter-apk/app-release.apk":
        "Path of the file (relative to the session folder or absolute), e.g. "
        "build/app/outputs/flutter-apk/app-release.apk",
    "Kullanıcıya bir cümle: bu dosya ne.": "One sentence for the user: what this file is.",
    "İsteğe bağlı: dosyanın gideceği kayıtlı makine adı.":
        "Optional: registered machine name the file should go to.",
    "Çapraz inceleme açıksa: bu turdaki değişikliklerini inceleyen ajana (Claude, Codex ya da "
    "Antigravity) verir ve raporu bekler (birkaç dakika sürebilir). Rapor bu aracın sonucu olarak "
    "döner: KARAR, ÖZET ve bulgular. Bulguları körü körüne uygulama: her birini kodla doğrula, "
    "yalnız geçerli olanları düzelt, sonra degerlendirme ile yeniden çağır; ONAY gelince dur. "
    "İnceleme kapalıysa hata döner.":
        "If cross-review is on: hands this turn's changes to the reviewing agent (Claude, Codex or "
        "Antigravity) and waits for the report (may take a few minutes). The report comes back as this "
        "tool's result: KARAR (verdict), ÖZET (summary) and findings. Don't apply findings blindly: "
        "verify each against the code, fix only the valid ones, then call again with degerlendirme; stop "
        "when ONAY (approved) comes back. Returns an error if review is off.",
    "Ne yaptığın, bir iki cümle (inceleyene bağlam).":
        "What you did, in a sentence or two (context for the reviewer).",
    "Yeniden incelet çağırıyorsan: önceki her bulgu için kararın (geçerli/kısmen/geçersiz), ne "
    "yaptığın ya da neden katılmadığın. İnceleyen bunu görür.":
        "If you're calling incelet again: your verdict for each previous finding (valid/partly/invalid), "
        "what you did or why you disagree. The reviewer sees this.",
}


def kullanici_path_ekle():
    """Köprü systemd servisi ya da nohup ile başlayınca giriş kabuğunun PATH'i gelmez: claude, codex ve npm'in
    kullanıcıya kurduğu araçlar (~/.local/bin, ~/.npm-global/bin…) bulunamaz. Var olanlar PATH'in başına eklenir."""
    if WINDOWS:
        windows_path_tazele()
        return
    ev = Path.home()
    yollar = os.environ.get("PATH", "").split(os.pathsep)
    for d in (ev / ".local/bin", ev / "bin", ev / ".npm-global/bin", ev / ".bun/bin", ev / ".cargo/bin",
              ev / ".opencode/bin"):
        if d.is_dir() and str(d) not in yollar:
            yollar.insert(0, str(d))
    # Dağıtımın /etc/profile.d ile eklediği dizinler (ör. /opt/flutter/bin, /usr/lib/jvm/default/bin): giriş
    # kabuğunun PATH'i bir kez okunur, eksik olanlar sona eklenir (servisin kendi sırası korunur).
    for d in giris_kabugu_path():
        if d and d not in yollar and Path(d).is_dir():
            yollar.append(d)
    os.environ["PATH"] = os.pathsep.join(yollar)


_GIRIS_PATH: list[str] | None = None


def giris_kabugu_path() -> list[str]:
    """bash -l'nin PATH'i (Linux masaüstü/sunucu; Termux'ta gerekmez). Kabuk takılırsa ya da yoksa boş."""
    global _GIRIS_PATH
    if _GIRIS_PATH is None:
        _GIRIS_PATH = []
        if sys.platform.startswith("linux") and not TERMUX and shutil.which("bash"):
            try:
                r = subprocess.run(["bash", "-lc", 'printf %s "$PATH"'], capture_output=True, text=True,
                                   timeout=5, stdin=subprocess.DEVNULL)
                if r.returncode == 0:
                    _GIRIS_PATH = [d for d in r.stdout.strip().split(os.pathsep) if d.startswith("/")]
            except (OSError, subprocess.TimeoutExpired):
                pass
    return _GIRIS_PATH


def windows_hazirla():
    """Windows'ta metin her yerde UTF-8 (yoksa yerel kod sayfası, ör. cp1254, Türkçe karakterleri bozar);
    köprünün açtığı Python alt süreçleri de UTF-8 kipinde başlar."""
    os.environ["PYTHONUTF8"] = "1"
    os.environ["PYTHONIOENCODING"] = "utf-8"
    for akis in (sys.stdin, sys.stdout, sys.stderr):
        try:
            if akis is not None:
                akis.reconfigure(encoding="utf-8", errors="replace")
        except (AttributeError, ValueError):
            pass
    windows_path_tazele()


GUNLUK: str | None = None


# Köprünün (ve ajanlarının: derleme, test, Gradle…) belleği masaüstünü boğmasın. 21.12.2026: ajanın Android
# derlemeleri köprüyü 10,9 GB'a, takası 6,5/8 GB'a çıkardı; Claude Desktop'un GPU süreci açılamadı, uygulama kapandı.
# MemoryHigh'ta köprünün süreçleri yavaşlar ve belleğini geri verir, MemoryMax'ta en büyüğü (köprünün içinden)
# kapanır; bellek yine biterse çekirdek önce köprünün süreçlerini seçer (oom_score_adj), masaüstünü değil.
KOPRU_BELLEK = {"MemoryHigh": "45%", "MemoryMax": "65%"}
KOPRU_OOM = 300


def kaynak_sinirlari():
    if TERMUX or WINDOWS or not sys.platform.startswith("linux"):
        return
    try:
        with open("/proc/self/oom_score_adj", "r+") as f:
            if int(f.read().strip() or 0) < KOPRU_OOM:
                f.seek(0)
                f.write(str(KOPRU_OOM))
    except (OSError, ValueError):
        pass
    if not os.environ.get("INVOCATION_ID") or not shutil.which("systemctl"):
        return  # systemd servisi değil (elle başlatılmış)
    try:
        birim = subprocess.run(["systemctl", "--user", "show", "-p", "Id", "-p", "MemoryHigh", "-p", "MemoryMax",
                                "atolye-kopru.service"], capture_output=True, text=True, timeout=10).stdout
        if "Id=atolye-kopru.service" not in birim or "MemoryHigh=infinity" not in birim:
            return  # başka bir birim ya da sınır zaten konmuş (kullanıcının kendi değerine dokunulmaz)
        subprocess.run(["systemctl", "--user", "set-property", "atolye-kopru.service",
                        *(f"{k}={v}" for k, v in KOPRU_BELLEK.items())], capture_output=True, timeout=15)
    except (OSError, subprocess.SubprocessError):
        pass


def kendini_yeniden_baslat():
    """Aynı komut satırıyla yeniden başla (güncellemeden sonra). Windows'ta execv aynı süreci değiştirmez: yeni
    kopya ayrı süreç olarak (Job'dan çıkarak) başlar, port boşalınca dinler; bu süreç çıkar."""
    argv = [sys.executable, *sys.argv, *([f"--gunluk={GUNLUK}"] if GUNLUK else [])]
    if WINDOWS:
        subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, close_fds=True,
                         creationflags=DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_BREAKAWAY_FROM_JOB)
        os._exit(0)
    os.execv(sys.executable, argv)


def main():
    if WINDOWS:
        windows_hazirla()
    # Günlük dosyası: --gunluk=YOL (Windows'ta oturum açılışında pythonw ile başlar) ya da ATOLYE_GUNLUK.
    # Alt süreçlere (stdio MCP'leri) geçmez: onların stdout'u protokoldür.
    for a in [a for a in sys.argv[1:] if a.startswith("--gunluk=")]:
        sys.argv.remove(a)
        os.environ["ATOLYE_GUNLUK"] = a.split("=", 1)[1]
    if g := os.environ.pop("ATOLYE_GUNLUK", None):
        globals()["GUNLUK"] = g
        # Windows'ta köprü konsolsuz başlar: çıktı günlük dosyasına (Linux'ta servis/sh yönlendirir)
        try:
            f = open(g, "a", encoding="utf-8", buffering=1)  # noqa: SIM115 — süreç boyunca açık
            sys.stdout = sys.stderr = f
        except OSError:
            pass
    if sys.stdout is None:  # pythonw, günlüksüz
        sys.stdout = sys.stderr = open(os.devnull, "w", encoding="utf-8")  # noqa: SIM115
    kullanici_path_ekle()
    # MCP alt süreçleri köprünün etkin dilini --dil= ile alır (konuma bağlı argümanlardan önce ayıklanır).
    for a in [a for a in sys.argv[1:] if a.startswith("--dil=")]:
        sys.argv.remove(a)
        dil_ayarla(a.split("=", 1)[1])
    if len(sys.argv) in (3, 4) and sys.argv[1] == "--kabuk-mcp":
        kabuk_mcp(sys.argv[2], Path(sys.argv[3]) if len(sys.argv) == 4 else EV)
        return
    if len(sys.argv) == 5 and sys.argv[1] == "--istemci-mcp":
        istemci_mcp(Path(sys.argv[2]), int(sys.argv[3]), sys.argv[4])
        return
    if len(sys.argv) == 2 and sys.argv[1] == "--ekran-hud":
        ekran_hud_windows() if WINDOWS else ekran_hud()
        return
    if len(sys.argv) == 3 and sys.argv[1] == "--ekran-yardimci":
        ekran_yardimcisi_windows() if WINDOWS else ekran_yardimcisi(Path(sys.argv[2]))
        return
    if len(sys.argv) == 5 and sys.argv[1] == "--ekran-mcp":
        ekran_mcp(Path(sys.argv[2]), int(sys.argv[3]), sys.argv[4])
        return
    if len(sys.argv) == 5 and sys.argv[1] == "--telefon-mcp":
        ekran_mcp(Path(sys.argv[2]), int(sys.argv[3]), sys.argv[4], telefon=True)
        return
    if len(sys.argv) == 5 and sys.argv[1] == "--oturumlar-mcp":
        oturumlar_mcp(Path(sys.argv[2]), int(sys.argv[3]), sys.argv[4])
        return
    if len(sys.argv) in (2, 3, 5) and sys.argv[1] == "--makineler-mcp":
        makineler_mcp(Path(sys.argv[2]) if len(sys.argv) >= 3 else EV,
                      int(sys.argv[3]) if len(sys.argv) == 5 else None,
                      sys.argv[4] if len(sys.argv) == 5 else None)
        return
    ap = argparse.ArgumentParser(description="Atölye köprüsü")
    ap.add_argument("--port", type=int, default=int(os.environ.get("ATOLYE_PORT", 8765)))
    ap.add_argument("--token", help="uygulamanın verdiği erişim anahtarını kaydet")
    ap.add_argument("--token-goster", action="store_true")
    a = ap.parse_args()
    token = token_al(a.token)
    if a.token_goster:
        print(token)
        return
    if WINDOWS:
        _win_job_kur()
    try:
        asyncio.run(ana(a.port, token))
    except OSError as e:
        print(f"başlatılamadı: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
