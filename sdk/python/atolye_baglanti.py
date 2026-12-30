"""Atölye'nin ajanlarına bilgisayardaki bir Python uygulamasından soru sorar (gereken: pip install websockets).

    a = Atolye("Notlarım", "com.ornek.notlarim", aciklama="Notları özetler", ajanlar=["claude"])
    if not a.bagli:
        a.baglan()                      # izin penceresi Atölye'de açılır
    print(a.sor("Şu notu özetle: …"))   # sohbet; a.tek_tur(...) kısa sorular için daha hızlı

Anahtar ~/.config/<kimlik>/atolye.json içinde yalnız kullanıcının okuyabileceği biçimde durur.
"""
from __future__ import annotations

import hashlib
import hmac
import json
import os
import secrets
from pathlib import Path
from typing import Callable

from websockets.exceptions import ConnectionClosed
from websockets.sync.client import connect


class AtolyeHatasi(Exception):
    """kod sabittir (BELGE.md), dile göre değişmez."""

    def __init__(self, kod: str, mesaj: str):
        super().__init__(mesaj)
        self.kod = kod


class Atolye:
    def __init__(self, ad: str, kimlik: str, *, aciklama: str = "", ajanlar: list[str] | None = None,
                 model: str | None = None, effort: str | None = None, depo: Path | None = None):
        self.tanitim = {k: v for k, v in {"ad": ad, "kimlik": kimlik, "aciklama": aciklama, "model": model,
                                          "ajanlar": ajanlar or ["claude", "codex"], "effort": effort}.items() if v}
        ayar = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
        self.depo = depo or ayar / kimlik / "atolye.json"

    # --- izin

    def _anahtar(self) -> str | None:
        try:
            return json.loads(self.depo.read_text()).get("token")
        except (OSError, ValueError):
            return None

    @property
    def bagli(self) -> bool:
        return bool(self._anahtar())

    def unut(self) -> None:
        self.depo.unlink(missing_ok=True)

    def baglan(self) -> None:
        with self._ac() as ws:
            r = self._iste(ws, "izin_iste", self.tanitim, sure=130)
        self.depo.parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(self.depo, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump({"token": r["token"]}, f)

    # --- bağlantı

    @staticmethod
    def _ev() -> Path:
        return Path(os.environ.get("ATOLYE_EV") or Path.home() / ".atolye")

    @classmethod
    def _ac(cls):
        try:
            port = int((cls._ev() / "kopru.port").read_text())
        except (OSError, ValueError):
            port = 8765
        try:
            return connect(f"ws://127.0.0.1:{port}", open_timeout=10, max_size=None)
        except (OSError, TimeoutError) as e:
            raise AtolyeHatasi("kopru_kapali", "Atölye çalışmıyor: aç ve yeniden dene.") from e

    def _iste(self, ws, op: str, arg: dict, sure: float = 60, olay: Callable[[dict], None] | None = None) -> dict:
        ws.no = no = getattr(ws, "no", 0) + 1
        try:
            ws.send(json.dumps({"no": no, "op": op, **arg}))
            while True:
                m = json.loads(ws.recv(timeout=sure))
                if "ev" in m:
                    if olay:
                        olay(m)
                elif m.get("no") == no:
                    break
        except TimeoutError as e:
            raise AtolyeHatasi("zaman_asimi", "Atölye yanıt vermedi.") from e
        except ConnectionClosed as e:
            raise AtolyeHatasi("baglanti_kesildi", "Atölye ile bağlantı kesildi.") from e
        if m.get("hata"):
            raise AtolyeHatasi(m.get("kod") or "ajan_hatasi", str(m["hata"]))
        return m.get("sonuc") or {}

    def _gir(self, ws) -> dict:
        """Köprü anahtarı bildiğini kanıtlar, sonra biz: anahtarın kendisi gönderilmez (portu başka bir program
        tutuyor olabilir). Yalnız eski köprüye düz anahtar gider."""
        anahtar = self._anahtar() or ""

        def imza(*parca) -> str:
            return hmac.new(anahtar.encode(), "|".join(parca).encode(), hashlib.sha256).hexdigest()
        try:
            if not (anahtar.startswith("ak1_") or (self._ev() / "kanit").exists()):
                return self._iste(ws, "hello", {"token": anahtar})
            n = secrets.token_hex(16)
            y = self._iste(ws, "selam", {"iz": imza("atolye-iz")[:16], "n": n})
            if not hmac.compare_digest(str(y.get("kanit")).encode(), imza("kopru", n, str(y.get("n"))).encode()):
                raise AtolyeHatasi("kopru_kapali", "Yanıt veren program Atölye değil: Atölye'yi aç ve yeniden dene.")
            return self._iste(ws, "hello", {"kanit": imza("uygulama", n, str(y["n"]))})
        except AtolyeHatasi as e:
            if e.kod == "izin_yok":
                self.unut()
            raise

    # --- sorular

    def ajanlar(self) -> list[dict]:
        with self._ac() as ws:
            return [{k: a.get(k) for k in ("ad", "kurulu", "giris")} for a in self._gir(ws).get("ajanlar") or []]

    def tek_tur(self, metin: str, ajan: str = "claude", model: str | None = None, sure: int = 120) -> str:
        """Kısa soru: araçsız, geçmişsiz tek yanıt (claude ve codex)."""
        with self._ac() as ws:
            self._gir(ws)
            return self._iste(ws, "tek_tur", {"ajan": ajan, "metin": metin, "model": model, "sure": sure},
                              sure=sure + 15)["metin"]

    def sor(self, metin: str, ajan: str = "claude", model: str | None = None,
            onay: Callable[[str, str], bool] | None = None) -> str:
        """Bir sohbet turu; sohbet sonunda silinir. onay(araç, özet) ajanın izin istediği adıma karar verir;
        verilmezse hepsi reddedilir."""
        metinler: dict[str, str] = {}
        bitti: list[dict] = []
        kararlar: list[tuple[str, str]] = []

        def olay(e: dict) -> None:
            if e.get("oturum") != oid:
                return
            anahtar, ev = str(e.get("anahtar")), e["ev"]
            if ev == "parca":
                metinler[anahtar] = metinler.get(anahtar, "") + (e.get("metin") or "")
            elif ev == "metin":
                metinler[anahtar] = e.get("metin") or ""
            elif ev == "arac":
                metinler.clear()  # araçtan önceki ara sözler yanıt değildir
            elif ev == "onay":
                evet = bool(onay and onay(str(e.get("arac")), str(e.get("ozet"))))
                kararlar.append((e["rid"], "izin" if evet else "red"))
            elif ev == "bitti":
                bitti.append(e)

        with self._ac() as ws:
            self._gir(ws)
            oid = self._iste(ws, "oturum_ac", {"ajan": ajan, "mod": "sor", "model": model,
                                               "baslik": self.tanitim["ad"]})["oturum"]["id"]
            try:
                self._iste(ws, "gonder", {"oturum": oid, "metin": metin}, olay=olay)
                while not bitti:
                    while kararlar:
                        rid, karar = kararlar.pop(0)
                        self._iste(ws, "onay", {"oturum": oid, "rid": rid, "karar": karar}, olay=olay)
                    if bitti:
                        break
                    try:
                        m = json.loads(ws.recv(timeout=360))
                    except TimeoutError as e:
                        raise AtolyeHatasi("zaman_asimi", "Ajan uzun süredir yanıt vermiyor.") from e
                    except ConnectionClosed as e:
                        raise AtolyeHatasi("baglanti_kesildi", "Atölye ile bağlantı kesildi.") from e
                    if "ev" in m:
                        olay(m)
            finally:
                try:
                    self._iste(ws, "oturum_sil", {"oturum": oid})
                except AtolyeHatasi:
                    pass
        if bitti[0].get("hata"):
            raise AtolyeHatasi("ajan_hatasi", str(bitti[0]["hata"]))
        return "\n\n".join(metinler.values()).strip()
