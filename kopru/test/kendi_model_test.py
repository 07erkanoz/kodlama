#!/usr/bin/env python3
"""Kullanıcının kendi modeli: sahte Ollama, DeepSeek benzeri ve düz OpenAI uyumlu sunucuyla gerçek bir köprü. Sunucuyu
tanıma, modelleri okuma, sohbette dosya okutma, düşünme düzeyi, kabul edilmeyen özellikten vazgeçme, anahtarın başka
adrese gitmemesi. Ağ ve kota kullanılmaz.

Kullanım: python kopru/test/kendi_model_test.py
"""
from __future__ import annotations

import asyncio
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from websockets.asyncio.client import connect

DEPO = Path(__file__).resolve().parents[2]
GECICI = Path(tempfile.mkdtemp(prefix="atolye-kendi-"))
TOKEN = "ana-" + os.urandom(6).hex()
sys.path.insert(0, str(DEPO / "kopru"))
os.environ.update(ATOLYE_EV=str(GECICI / "birim"), ATOLYE_KIMLIK_YOK="1")
import atolye_kopru as K  # noqa: E402


class Sunucu(BaseHTTPRequestHandler):
    tur = "openai"
    istekler: list
    protocol_version = "HTTP/1.0"

    def log_message(self, *a):
        pass

    def _ver(self, d, kod=200):
        b = json.dumps(d).encode()
        self.send_response(kod)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        self.istekler.append((self.path, self.headers.get("Authorization"), None))
        if self.tur == "ollama" and self.path == "/api/tags":
            return self._ver({"models": [{"model": "qwen3:8b"}, {"model": "nomic-embed-text:latest"}, {"model": "gpt-oss:20b"}]})
        if self.tur == "llamacpp" and self.path in ("/api/tags", "/v1/models"):  # gerçeği de ikisini birden verir
            return self._ver({"models": [{"name": "qwen", "model": "qwen"}], "object": "list", "data": [{"id": "qwen"}]})
        if self.tur == "yonlendiren":
            self.send_response(302)
            self.send_header("Location", f"http://127.0.0.1:{self.hedef}/v1/models")
            return self.end_headers()
        if self.path == "/v1/models" and self.tur == "openai":
            return self._ver({"data": [{"id": "mistral-small"}, {"id": "bge-embed"},
                                       {"id": "derin", "name": "Derin", "context_window": 1048576, "input_modalities": ["text"],
                                        "effort": {"supported_levels": ["low", "high", "max"], "default_level": "high"}},
                                       {"id": "dar"}]})
        self._ver({"error": "not found"}, 404)

    def do_POST(self):
        g = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.istekler.append((self.path, self.headers.get("Authorization"), g))
        if self.path == "/api/show":
            ad = g["model"]
            return self._ver({"capabilities": ["embedding"] if "embed" in ad else ["completion", "tools", "thinking"],
                              "model_info": {"general.architecture": "q", "q.context_length": 131072 if "oss" in ad else 40960},
                              **({"thinking": {"values": ["low", "medium", "high"], "default": "medium"}} if "oss" in ad else
                                 {"thinking": {"values": [False, True], "default": True}} if "qwen" in ad else {})})
        son = g["messages"][-1]
        if self.tur == "yavas":  # uzun istemi işliyor: yanıtın başlığı bile gelmedi
            self.connection.settimeout(20)
            try:
                self.koptu.append(self.rfile.read(1) == b"")
            except OSError as e:
                self.koptu.append(not isinstance(e, TimeoutError))
            return
        if self.tur == "openai":
            if "KOPUK" in str(son["content"]) and len([1 for x in self.istekler if "KOPUK" in str(x)]) == 1:
                self.send_response(502)  # hata gövdesi yarım
                self.send_header("Content-Length", "5000")
                self.end_headers()
                return self.wfile.write(b"bad")
            if "SIZDIR" in str(son["content"]):
                return self._ver({"error": {"message": f"bad key {self.headers['Authorization'][7:]}"}}, 401)
            boy = len(json.dumps(g)) // 4
            if g["model"] == "dar" and boy > 20000:
                return self._ver({"error": {"message": f"This model's maximum context length is 20000 tokens. However, you "
                                                       f"requested {boy} tokens"}}, 400)
            if "chat_template_kwargs" in g:
                return self._ver({"error": {"message": "Unrecognized request argument: chat_template_kwargs"}}, 400)
            if "PENCERE" in str(son["content"]) and len([1 for x in self.istekler if "PENCERE" in str(x)]) == 1:
                return self._ver({"error": {"message": "This model's maximum context length is 20000 tokens. However, you "
                                                       "requested 90000 tokens"}}, 400)
            if g["model"] == "araçsız" or "stream_options" in g and g["model"] == "mistral-small":
                return self._ver({"error": {"message": "Unknown field stream_options"}}, 400)
        self.send_response(200)
        self.end_headers()
        sse = self.tur != "ollama"

        def yaz(d):
            self.wfile.write((f"data: {json.dumps(d)}\n\n" if sse else json.dumps(d) + "\n").encode())
        # Özet istenince de araç çağırmaya kalkan model
        arac = g.get("tools") and son["role"] == "user" and re.search("OKU|replaced by your summary", str(son["content"]))
        if not sse:
            yaz({"message": {"role": "assistant", "content": "", "thinking": "Bakayım"}, "done": False})
            if arac:
                yaz({"message": {"content": "", "tool_calls": [{"function": {"name": "Read", "arguments": {"file_path": "not.txt"}}}]},
                     "done": False})
            else:
                yaz({"message": {"content": "Yanıt: "}, "done": False})
                yaz({"message": {"content": str(son["content"])[-40:]}, "done": False})
            yaz({"message": {"content": ""}, "done": True, "done_reason": "stop", "prompt_eval_count": 50, "eval_count": 9})
            return
        d = lambda **k: yaz({"choices": [{"index": 0, "delta": k, "finish_reason": None}]})  # noqa: E731
        if g["model"] == "derin":
            d(reasoning_content="Önce ")
            d(reasoning_content="okurum.")
        else:
            d(content="<thi")
            d(content="nk>gizli</th")
            d(content="ink>\n")
        if "YARIM" in str(son["content"]) and len([1 for x in self.istekler if "YARIM" in str(x)]) == 1:
            return d(content="yarım kalan")  # sunucu akışın ortasında kapandı
        if arac:
            d(tool_calls=[{"index": 0, "id": "call_1", "type": "function", "function": {"name": "Read", "arguments": ""}}])
            d(tool_calls=[{"index": 0, "function": {"arguments": '{"file_path": '}}])
            d(tool_calls=[{"index": 0, "function": {"arguments": '"not.txt"}'}}])
            if kesik := re.search("KESIK|ENGEL", str(son["content"])):
                return yaz({"choices": [{"index": 0, "delta": {}, "finish_reason":
                                         "length" if kesik[0] == "KESIK" else "content_filter"}]})
        else:
            d(content="Yanıt: ")
            d(content=str(son["content"])[-40:])
        yaz({"choices": [{"index": 0, "delta": {}, "finish_reason": "tool_calls" if arac else "stop"}]})
        yaz({"choices": [], "usage": {"prompt_tokens": len(json.dumps(g)) // 4, "completion_tokens": 20,
                                      "completion_tokens_details": {"reasoning_tokens": 5}}})
        self.wfile.write(b"data: [DONE]\n\n")


def sunucu(tur: str, **ek):
    h = type("S", (Sunucu,), {"tur": tur, "istekler": [], **ek})
    s = ThreadingHTTPServer(("127.0.0.1", 0), h)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return s.server_port, h.istekler


def birim():
    assert K.kendi_ad("qwen3:8b") == "Qwen3 8B" and K.kendi_ad("openai/gpt-oss-20b") == "GPT OSS 20B"
    assert K.kendi_ad("gemma3:latest") == "Gemma3" and K.kendi_ad("hf.co/Qwen/Qwen3-8B-GGUF:Q5_K_M") == "Qwen3 8B Q5_K_M"
    assert K.kendi_adresi("192.168.1.20:1234/") == "http://192.168.1.20:1234"
    assert K.kendi_adresi("api.deepseek.com/chat/completions") == "https://api.deepseek.com"
    for kotu in ("", "ftp://x y", "http://a:b@c", "http://x:99999"):
        try:
            K.kendi_adresi(kotu)
        except ValueError:
            continue
        raise AssertionError(kotu)
    o = K.kendi_ozellik({"id": "x/y", "name": "Y", "context_length": 9000, "supported_parameters": ["tools", "reasoning"],
                         "architecture": {"input_modalities": ["text", "image"]}, "reasoning": {"supported_efforts": ["high", "low"]}})
    assert (o["effortlar"], o["arac"], o["gorsel"], o["sinir"]) == (["none", "low", "high"], True, True, 9000), o
    assert K.kendi_ozellik({"id": "duz"})["effortlar"] is None
    assert K.kendi_ozellik({"id": "m", "capabilities": {"reasoning": False, "function_calling": False}})["effortlar"] == []
    # istek gövdesi: düşünme her sunucuda kendi alanıyla
    g = lambda tur, e: K.kendi_govdesi(tur, {"id": "m", "sinir": 32768}, [], [], e, True)  # noqa: E731
    assert g("deepseek", "none")["thinking"] == {"type": "disabled"} and g("deepseek", "max")["reasoning_effort"] == "max"
    assert g("openrouter", "none")["reasoning"] == {"effort": "none"} and g("ollama", "on")["think"] is True
    assert g("ollama", None)["options"] == {"num_ctx": 32768} and "think" not in g("ollama", None)
    assert g("lmstudio", "on")["reasoning_effort"] == "medium" and g("lmstudio", "none")["reasoning_effort"] == "none"
    # geçmiş: araç çağrısı, sonucu ve resmi; Mistral'in kimlik ve sıra kuralı
    ic = [{"role": "user", "parts": [{"text": "bak"}]},
          {"role": "model", "parts": [{"thought": True, "thoughtSignature": "akil", "akil": {"tur": "deepseek", "metin": "hm"}},
                                      {"functionCall": {"id": "call_uzun_kimlik", "name": "Read", "args": {"file_path": "a"}}}]},
          {"role": "user", "parts": [{"functionResponse": {"id": "call_uzun_kimlik", "name": "Read", "response": {"output": "içerik"},
                                                           "parts": [{"inlineData": {"mimeType": "image/png", "data": "QUJD"}}]}}]}]
    m = K.kendi_iletileri("s", ic, "deepseek", True, True)
    assert [x["role"] for x in m] == ["system", "user", "assistant", "tool", "user"] and m[2]["reasoning_content"] == "hm"
    assert m[4]["content"][1]["image_url"]["url"] == "data:image/png;base64,QUJD" and m[3]["tool_call_id"] == "call_uzun_kimlik"
    m = K.kendi_iletileri("s", ic, "mistral", False, True)
    assert [x["role"] for x in m] == ["system", "user", "assistant", "tool", "assistant", "user"]
    assert len(m[3]["tool_call_id"]) == 9 and m[3]["tool_call_id"] == m[2]["tool_calls"][0]["id"] and "cannot see" in m[5]["content"]
    ic[1]["parts"][0]["akil"]["tur"] = "ollama"
    m = K.kendi_iletileri("s", ic, "ollama", True, True)
    assert m[2]["thinking"] == "hm" and "reasoning_content" not in m[2], "Ollama düşünmeyi kendi alanında bekler"
    assert m[2]["tool_calls"][0]["function"]["arguments"] == {"file_path": "a"} and m[3]["tool_name"] == "Read" and m[4]["images"] == ["QUJD"]
    # yanıtlanmadan durdurulan mesajın ardından gelen: art arda iki kullanıcı iletisi gitmez
    iki = [{"role": "user", "parts": [{"text": "bir"}, {"inlineData": {"mimeType": "image/png", "data": "QUJD"}}]},
           {"role": "user", "parts": [{"text": "iki"}]}]
    m = K.kendi_iletileri("s", iki, "openai", True, True)
    assert [x["role"] for x in m] == ["system", "user"] and [x.get("text") for x in m[1]["content"]] == ["bir", None, "iki"], m
    m = K.kendi_iletileri("s", iki[1:] + iki[1:], "openai", True, True)
    assert m[1:] == [{"role": "user", "content": "iki\n\niki"}], m
    m = K.kendi_iletileri("s", iki[1:] + iki[:1], "ollama", True, True)
    assert m[1:] == [{"role": "user", "content": "iki\n\nbir", "images": ["QUJD"]}], m
    # imzalı düşünme yalnız onu yazan modele döner
    im = [{"role": "model", "parts": [{"text": "a"}, {"thought": True, "akil": {"tur": "openrouter", "metin": "", "model": "x", "ayrinti": [1]}}]}]
    assert "reasoning_details" in K.kendi_iletileri("", im, "openrouter", True, True, "x")[0]
    assert "reasoning_details" not in K.kendi_iletileri("", im, "openrouter", True, True, "y")[0]
    # akış: bozuk araç argümanı yeniden istenir, sırasız ve eş zamanlı çağrılar karışmaz
    a = K.KendiAyristirici("openai")
    a.al({"choices": [{"delta": {"tool_calls": [{"id": "a", "function": {"name": "X", "arguments": '{"b": 1'}}]}}]})
    assert a.bitir()["candidates"][0]["finishReason"] == "MALFORMED_FUNCTION_CALL"
    a = K.KendiAyristirici("openai")
    for k, ad in (("a", "X"), ("b", "Y")):
        a.al({"choices": [{"delta": {"tool_calls": [{"id": k, "function": {"name": ad, "arguments": '{"n"'}}]}}]})
        a.al({"choices": [{"delta": {"tool_calls": [{"function": {"arguments": f': "{k}"}}'}}]}}]}) if k == "b" else \
            a.al({"choices": [{"delta": {"tool_calls": [{"id": k, "function": {"arguments": ': "a"}'}}]}}]})
    p = [x["functionCall"] for x in a.bitir()["candidates"][0]["content"]["parts"]]
    assert [(x["name"], x["args"]) for x in p] == [("X", {"n": "a"}), ("Y", {"n": "b"})], p
    # anahtar ve kimlik: aynı alan adının altındaki başka yol başka sunucudur
    kok = K.Kopru._kendi_koku
    assert kok("https://X.com/v1") == kok("https://x.com") == kok("https://x.com/") != kok("https://x.com/baska/v1")
    a = K.KendiAyristirici("openai", 1000)  # sayım vermeyen sunucu: tahmin kullanılır
    assert a.bitir()["usageMetadata"]["promptTokenCount"] == 1000
    a = K.KendiAyristirici("openai")
    p = [x for s in ("a <b", "> c") for x in a.al({"choices": [{"delta": {"content": s}}]})] + a.bitir()["candidates"][0]["content"]["parts"]
    assert "".join(x["text"] for x in p) == "a <b> c" and not any(x.get("thought") for x in p)


async def bekleyen_resim():
    """Parça parça özetlenirken yanıt bekleyen mesajın resmi kaybolmaz."""
    class O(K.KendiOturum):
        def __init__(self):
            self.icerik = [{"role": "user", "parts": [{"text": "eski " * 9000}]}, {"role": "model", "parts": [{"text": "tamam"}]},
                           {"role": "user", "parts": [{"text": "buna bak"}, {"inlineData": {"mimeType": "image/png", "data": "QUJD"}}]}]
        _model_bilgisi = lambda s: {"sinir": 8000}  # noqa: E731
        yay = lambda s, *a, **k: None  # noqa: E731
        _tm = lambda s, m, **k: m  # noqa: E731

        async def _ozet_iste(self, *a):
            return "özet"
        _baglami_bildir = lambda s: None  # noqa: E731

        async def _kaydet(self, **k):
            pass
    o = O()
    await o._ozetle(suren=True)
    assert [x["role"] for x in o.icerik] == ["user", "model", "user"] and "özet" in o.icerik[0]["parts"][0]["text"]
    assert o.icerik[-1]["parts"] == [{"text": "buna bak"}, {"inlineData": {"mimeType": "image/png", "data": "QUJD"}}], o.icerik


def begenilmeyen_sema():
    """Sunucunun şemasını kabul etmediği MCP aracı yalnız kendisi dolaylıya geçer; öteki araçlar açık kalır."""
    class O(K.KendiOturum):
        model = "m"

        def __init__(self):
            self._mcp_dolayli, self._kapali, self.uyari, self._sinirlar, self.icerik = set(), set(), [], {}, []
        _model_bilgisi = lambda s: {"sinir": 50000, "effortlar": ["high", "xhigh"]}  # noqa: E731
        yay = lambda s, e, **k: s.uyari.append(e)  # noqa: E731
    araclar = [{"name": "Read"}, {"name": "mcp__a__iyi"}, {"name": "mcp__a__Kotu"}]
    o = O()
    assert o._uyarla("Invalid schema for function 'mcp__a__Kotu': In context=(), bad type", araclar) == "mcp__a__Kotu"
    assert o._uyarla("tools[1].function.parameters: unsupported keyword", araclar) == "mcp__a__iyi"
    assert o._mcp_dolayli == {"mcp__a__Kotu", "mcp__a__iyi"} and not o._kapali and not o.uyari
    assert o._uyarla("tool call validation failed: parameters did not match", araclar) is None and not o._kapali
    assert o._uyarla("this model does not support tools", araclar) == "arac" and o.uyari
    # aracın uzun açıklaması "konuşma sığmıyor" sanılmaz
    uzun = "Invalid 'tools[1].function.description': string too long. Expected a string with maximum length 1024"
    assert not K._kendi_uzun_mu(uzun) and o._uyarla(uzun, araclar) == "mcp__a__iyi" and not o._sinirlar
    for k, n in (("The number of tokens to keep from the initial prompt is greater than the context length (n_keep: 9100 >= n_ctx: 8192)", 8192),
                 ("Range of input length should be [1, 30720]", 30720),
                 ("The input (9000 tokens) is longer than the model's context length (4096 tokens).", 4096),
                 ("This model's maximum context length is 20000 tokens. However, you requested 90000 tokens", 20000)):
        assert K._kendi_uzun_mu(k) and o._uyarla(k, araclar) == "baglam" and o._sinirlar["m"] == n, (k, o._sinirlar)
    # reddedilen düzey yalnız kendisi: başka düzey seçilince gider
    o = O()
    o.effort = "xhigh"
    o._giden_dusunme = None  # bu istekte düzey gönderilmemişti: suçlu o değil
    assert o._uyarla("unsupported reasoning", []) is None and o._dusunme() == "xhigh"
    o._giden_dusunme = "xhigh"
    assert o._uyarla("unsupported reasoning_effort: xhigh", []) == "dusunme" and o._dusunme() is None
    o.effort = "high"
    assert o._dusunme() == "high"


async def ozet_ve_sigdirma():
    """Sohbette öğrenilen "düşünmeden sür" özet isteğinde de geçer; sığmayan istek değişmeden yeniden gitmez."""
    class O(K.KendiOturum):
        model, effort = "m", None

        def __init__(self):
            self._mcp_dolayli, self._kapali, self._sinirlar = set(), {("m", "dusunmeden")}, {}
            self.icerik, self.giden, self.ozet = [], [], []
        _model_bilgisi = lambda s: {"sinir": 16384, "effortlar": ["none", "high"]}  # noqa: E731
        _bildirimler = lambda s: ([{"name": "Read"}], {}, "")  # noqa: E731

        async def _ac_akis(self, govde):
            self.giden.append(govde)
            yield {"candidates": [{"content": {"parts": [{"text": "özet"}]}, "finishReason": "STOP"}]}

        async def _ozetle(self, suren=False, elle=False):
            self.ozet.append(suren)
    o = O()
    await o._tek_istek({"contents": [{"role": "user", "parts": [{"text": "x"}]}]})
    assert o.giden[0]["generationConfig"] == {"thinkingConfig": "none"}, o.giden
    o.icerik = [{"role": r, "parts": [{"text": "x" * 4000}]} for r in ("user", "model", "user", "model", "user")]
    await o._sigdir()
    assert o.ozet == [True], "hafifletecek bir şey yoksa özetlenir"


async def erken_durdurma():
    """Yanıt daha başlamadan durdurulan iş sunucuda da durur (yerel model uzun istemi boşuna işlemesin)."""
    koptu: list = []
    yp, yi = sunucu("yavas", koptu=koptu)
    hat: dict = {}

    async def oku():
        async for _ in K.http_akisi(lambda: K._kendi_ac(K._kendi_istegi(f"http://127.0.0.1:{yp}/v1/chat/completions", None, {"messages": [{}]}), 60, hat),
                                    K._kendi_hatasi, K._kendi_ulasilamadi, hat=hat):
            pass
    g = asyncio.create_task(oku())
    for _ in range(100):
        if yi:
            break
        await asyncio.sleep(0.05)
    g.cancel()
    await asyncio.wait({g}, timeout=5)
    for _ in range(60):
        if koptu:
            break
        await asyncio.sleep(0.05)
    assert koptu == [True], "durdurulunca bağlantı kesilmedi"


async def acilamayan_arac():
    """Açılamayan MCP sonraki turda yeniden denenir, uyarısı yinelenmez."""
    acilis, uyari = [], []

    class M(K.McpIstemcisi):
        async def baslat(self, sure=60):
            acilis.append(self.ad)
            if len(acilis) < 3:
                raise RuntimeError("giriş gerek")
            self.hazir = True

    class O(K.GeminiOturum):
        def __init__(self):
            self._mcpler, self._mcp_isleri, self._mcp_uyarilari, self._sistem = {}, {}, set(), "x"
        _yukle = lambda s: None  # noqa: E731
        _mcp_tanimlari = lambda s: {"a": {"command": "x"}}  # noqa: E731
        _mcp_kendi = lambda s, ad: True  # noqa: E731
        yay = lambda s, e, **k: uyari.append(e)  # noqa: E731
    ilk, K.McpIstemcisi = K.McpIstemcisi, M
    try:
        o = O()
        for _ in range(4):
            await o._hazirla()
    finally:
        K.McpIstemcisi = ilk
    assert len(acilis) == 3 and len(uyari) == 1 and o._mcpler["a"].hazir, (acilis, uyari)


async def ana(port: int):
    op, oi = sunucu("openai")
    lp, li = sunucu("ollama")
    yp, yi = sunucu("yonlendiren", hedef=op)
    no = 0

    async with connect(f"ws://127.0.0.1:{port}", max_size=None) as ws:
        olaylar = []

        async def iste(islem, **p):
            nonlocal no
            no += 1
            await ws.send(json.dumps({"no": no, "op": islem, **p}))
            while True:
                y = json.loads(await asyncio.wait_for(ws.recv(), 30))
                if y.get("no") == no and "ev" not in y:
                    return y.get("sonuc", y)
                olaylar.append(y)

        async def sor(oid, metin):
            olaylar.clear()
            y = await iste("gonder", oturum=oid, metin=metin)
            assert "hata" not in y, y
            while not any(e.get("ev") == "bitti" for e in olaylar):
                olaylar.append(json.loads(await asyncio.wait_for(ws.recv(), 30)))
            son = next(e for e in olaylar if e.get("ev") == "bitti")
            return son, [e["metin"] for e in olaylar if e.get("ev") == "metin"]

        await iste("hello", token=TOKEN)
        assert "kendi" not in [a["ad"] for a in (await iste("durum"))["ajanlar"]], "eklenmeden görünmez"
        # --- OpenAI uyumlu
        d = await iste("kendi_incele", adres=f"127.0.0.1:{op}", anahtar="sk-gizli")
        assert d["adres"] == f"http://127.0.0.1:{op}/v1" and d["tur"] == "openai", d
        l = {x["id"]: x for x in d["modeller"]}
        assert not l["bge-embed"]["sohbet"] and not l["bge-embed"]["acik"] and l["mistral-small"]["belirsiz"]
        assert l["derin"]["effortlar"] == ["none", "low", "high", "max"] and l["derin"]["sinir"] == 1048576 and l["derin"]["ad"] == "Derin"
        l["mistral-small"]["effortlar"] = ["none", "on"]  # kullanıcı seçti
        b = await iste("kendi_kaydet", ad="Evdeki", adres=d["adres"], tur=d["tur"], anahtar="sk-gizli", modeller=d["modeller"])
        ev = b["id"]
        assert ev.startswith("evdeki-") and b["anahtar_var"] and "sk-gizli" not in json.dumps(b), b
        # inceleme yazılan yolun üstüne çıkmaz: orası başka bir hizmetin olabilir
        oi.clear()
        await iste("kendi_incele", adres=f"127.0.0.1:{op}/ekip/compatible-mode/v1", anahtar="sk-gizli")
        assert oi and all(x[0].startswith("/ekip/compatible-mode/") for x in oi), oi
        # kayıtlı anahtar yeniden incelemede kullanılır, başka adrese gitmez; yönlendirmeyle de taşınmaz
        oi.clear()
        await iste("kendi_incele", id=ev, adres=d["adres"])
        assert oi[-1][1] == "Bearer sk-gizli"
        oi.clear()
        assert "hata" in await iste("kendi_incele", id=ev, adres=f"127.0.0.1:{yp}", anahtar="sk-gizli")
        assert not oi, "anahtar yönlendirilen adrese gitti"
        await iste("kendi_incele", id=ev, adres=f"127.0.0.1:{yp}")
        assert yi[-1][1] is None, "anahtar başka adrese gitti"
        # llama.cpp Ollama'nın adresine de yanıt verir; sohbeti yalnız OpenAI biçiminde
        cp, _ = sunucu("llamacpp")
        d = await iste("kendi_incele", adres=f"127.0.0.1:{cp}")
        assert d["tur"] == "openai" and d["adres"] == f"http://127.0.0.1:{cp}/v1", d
        # adresinden gelen ad adresle birlikte değişir, kullanıcının verdiği ad kalır
        for ad, beklenen in ((None, "localhost"), ("Evim", "Evim")):
            x = await iste("kendi_kaydet", ad=ad, adres=d["adres"], tur="openai", modeller=d["modeller"])
            x = await iste("kendi_kaydet", id=x["id"], ad=x["ad"], adres=f"http://localhost:{cp}/v1", tur="openai", modeller=d["modeller"])
            assert x["ad"] == beklenen, x
            await iste("kendi_kaldir", id=x["id"])
        # --- Ollama
        d = await iste("kendi_incele", adres=f"http://127.0.0.1:{lp}/v1")
        assert d["tur"] == "ollama" and d["adres"] == f"http://127.0.0.1:{lp}", d
        l = {x["id"]: x for x in d["modeller"]}
        assert l["qwen3:8b"]["effortlar"] == ["none", "on"] and l["qwen3:8b"]["varsayilan_effort"] == "on" and l["qwen3:8b"]["sinir"] == 32768
        assert l["gpt-oss:20b"]["effortlar"] == ["low", "medium", "high"] and not l["nomic-embed-text:latest"]["acik"]
        ol = (await iste("kendi_kaydet", ad="Ollama", adres=d["adres"], tur="ollama", modeller=d["modeller"]))["id"]
        durum = await iste("durum")
        k = next(a for a in durum["ajanlar"] if a["ad"] == "kendi")
        assert k["giris"] and k["hesap"] == "Evdeki, Ollama", k
        m = await iste("modeller", ajan="kendi")
        assert [x["id"] for x in m["modeller"]] == [
            f"{ev}/mistral-small", f"{ev}/derin", f"{ev}/dar", f"{ol}/qwen3:8b", f"{ol}/gpt-oss:20b"], m
        assert m["modeller"][0]["varsayilan"] and m["effort_adlari"]["on"] == "Açık"

        # --- sohbetler: dosyayı okur, sonucu sunucuya döner
        p = GECICI / "kok" / "proje"
        p.mkdir(parents=True)
        (p / "not.txt").write_text("süt ve ekmek")

        async def ac(model, effort=None):
            return (await iste("oturum_ac", ajan="kendi", cwd=str(p), mod="otomatik", model=model, effort=effort))["oturum"]["id"]
        o = await ac(f"{ev}/derin", "max")
        oi.clear()
        son, metin = await sor(o, "dosyayı OKU")
        assert not son["hata"] and "süt ve ekmek" in metin[-1], (son, metin)
        g = [x[2] for x in oi if x[2]]
        assert g[0]["reasoning_effort"] == "max" and "You are the coding agent" in g[0]["messages"][0]["content"]
        assert "WebSearch" not in str([t["function"]["name"] for t in g[0]["tools"]])
        assert all(len(t["function"]["name"]) <= 64 for t in g[0]["tools"])
        assert g[1]["messages"][-1]["role"] == "tool" and g[1]["messages"][-2]["tool_calls"][0]["id"] == "call_1"
        assert g[1]["messages"][-2]["reasoning_content"] == "Önce okurum."
        assert any(e.get("ev") == "dusunce" and e["metin"] == "Önce okurum." for e in olaylar)
        assert son["jetonlar"]["giris"] == sum(len(json.dumps(x)) // 4 for x in g) and son["jetonlar"]["akil"] == 10, son
        # büyük çıktı pencereye göre kesilir; sunucunun söylediği sınır öğrenilir
        (p / "not.txt").write_text("x" * 50 * 3000 + "\n" + "y" * 200_000)
        oi.clear()
        son, metin = await sor(o, "yeniden OKU")
        assert not son["hata"], son
        (p / "not.txt").write_text("süt ve ekmek")
        oi.clear()
        son, metin = await sor(o, "PENCERE dolu")
        assert not son["hata"] and "PENCERE dolu" in metin[-1], (son, metin)
        # akış yarıda kesildi: yarım yanıt tamam sayılmaz, yeniden istenir
        oi.clear()
        son, metin = await sor(o, "YARIM")
        assert not son["hata"] and metin[-1].endswith("YARIM") and len(oi) >= 2, (son, metin)
        # hata yanıtı yarıda koptu: sohbet asılı kalmaz, yeniden denenir
        oi.clear()
        son, metin = await sor(o, "KOPUK")
        assert not son["hata"] and metin[-1].endswith("KOPUK"), (son, metin)
        # uzunluk sınırında kesilen yanıttaki araç çalıştırılmaz
        for ne in ("KESIK", "ENGEL"):
            oi.clear()
            son, metin = await sor(o, f"{ne} OKU")
            assert son["hata"] and len([x for x in oi if x[2]]) == 1 and "süt ve ekmek" not in json.dumps(olaylar, ensure_ascii=False), son
        # sunucu anahtarı hatada geri yazsa da ekrana ve sohbete gelmez
        son, metin = await sor(o, "SIZDIR")
        assert son["hata"] and "sk-gizli" not in json.dumps([son, olaylar]), son
        # elle özetleme: geçmiş özete döner, sohbet sürer
        olaylar.clear()
        oi.clear()
        assert "hata" not in await iste("sikistir", oturum=o)
        while not any(e.get("ev") == "bitti" for e in olaylar):
            olaylar.append(json.loads(await asyncio.wait_for(ws.recv(), 30)))
        assert any(e.get("ev") == "sikistirildi" and e["tetik"] == "manual" for e in olaylar), olaylar
        # model özet yerine araç çağırdı: araçsız ve çağrıları yazıya dökülmüş geçmişle yeniden istenir
        g = [x[2] for x in oi if x[2]]
        assert g[0].get("tools") and "tools" not in g[-1] and "[called Read" in str(g[-1]["messages"]), len(g)
        assert not any(m["role"] == "tool" or m.get("tool_calls") for m in g[-1]["messages"])
        oi.clear()
        son, metin = await sor(o, "devam")
        assert not son["hata"] and "Summary of our conversation" in str(oi[-1][2]["messages"][1]), son
        # dar pencere (sunucu boyunu söylemez, hatasından öğrenilir): sohbet uzadıkça kendiliğinden özetlenir, sunucuya sığar
        o2 = await ac(f"{ev}/dar")
        ozetlendi = 0
        for i in range(8):
            son, metin = await sor(o2, f"{i} " + "uzun metin " * 2200)
            assert not son["hata"], (i, son)
            ozetlendi += any("özetliyor" in str(e.get("metin")) for e in olaylar if e.get("ev") == "uyari")
        assert ozetlendi, "dar pencerede hiç özetlenmedi"
        b = [e for e in olaylar if e.get("ev") == "baglam"]
        assert all((e["kullanilan"]) <= 20000 for e in b), b
        # tek başına sığmayan mesaj: kesilmeden denenir, hatası söylenir, sonraki soruya karışmaz
        oi.clear()
        son, metin = await sor(o2, "DEV " + "uzun metin " * 12000 + "ASIL İSTEK")
        assert son["hata"] and "ASIL İSTEK" in json.dumps(oi[-1][2], ensure_ascii=False), son
        oi.clear()
        son, metin = await sor(o2, "kısa soru")
        assert not son["hata"] and "ASIL İSTEK" not in json.dumps(oi[-1][2], ensure_ascii=False), son
        # kabul edilmeyen özellikler (stream_options, chat_template_kwargs) bırakılıp sürülür; <think> metne karışmaz
        o = await ac(f"{ev}/mistral-small", "none")
        oi.clear()
        son, metin = await sor(o, "selam")
        assert not son["hata"] and len(metin) == 1 and metin[0].startswith("Yanıt: ") and metin[0].endswith("selam"), (son, metin)
        assert "chat_template_kwargs" not in oi[-1][2] and "stream_options" not in oi[-1][2]
        # Ollama: kendi API'si, pencere ve düşünme
        o = await ac(f"{ol}/qwen3:8b", "none")
        li.clear()
        son, metin = await sor(o, "dosyayı OKU")
        assert not son["hata"] and "süt ve ekmek" in metin[-1], (son, metin)
        g = [x[2] for x in li if x[0] == "/api/chat"]
        assert g[0]["options"] == {"num_ctx": 32768} and g[0]["think"] is False and g[1]["messages"][-1]["tool_name"] == "Read"
        boy = len(json.dumps(g[0])) // 4
        assert boy < 16000, f"ilk istek dar pencereye göre büyük: {boy} jeton"
        # seçilmemiş model: ilk model; kaldırılan model açıkça söylenir
        y = await iste("yan_ac", ajan="olmayan", gorev="x", ana=o)
        assert "hata" in y
        # seçilmeyen model ilk mesajda sabitlenir: bağlantı kaldırılınca sohbet sıradaki sunucuya gitmez
        o3 = await ac(None)
        son, metin = await sor(o3, "selam")
        assert not son["hata"], son
        assert next(x for x in (await iste("oturumlar"))["oturumlar"] if x["id"] == o3)["model"] == f"{ev}/mistral-small"
        # başka sunucuya taşınan bağlantı yeni kimlik alır, adı aynı kalan iki sunucu ayrı görünür
        op2, _ = sunucu("openai")
        b2 = await iste("kendi_kaydet", ad="Evdeki", adres=f"http://127.0.0.1:{op2}/v1", tur="openai",
                        modeller=[{"id": "derin", "acik": True}])
        gruplar = {x["grup"] for x in (await iste("modeller", ajan="kendi"))["modeller"]}
        assert {f"Evdeki (127.0.0.1:{op})", f"Evdeki (127.0.0.1:{op2})"} <= gruplar, gruplar
        op3, oi3 = sunucu("openai")
        o4 = await ac(f"{b2['id']}/derin")
        assert not (await sor(o4, "selam"))[0]["hata"]
        b3 = await iste("kendi_kaydet", id=b2["id"], ad="Evdeki", adres=f"http://127.0.0.1:{op3}/v1", tur="openai",
                        modeller=[{"id": "derin", "acik": True}])
        assert b3["id"] != b2["id"] and len((await iste("kendi_liste"))["baglantilar"]) == 3
        y = await iste("gonder", oturum=o4, metin="selam")
        assert "artık bağlı değil" in y.get("hata", "") and not oi3, (y, oi3)
        await iste("kendi_kaldir", id=b3["id"])
        await iste("kendi_kaldir", id=ol)
        y = await iste("gonder", oturum=o, metin="selam")
        assert "artık bağlı değil" in y.get("hata", ""), y
        if os.name != "nt":  # Windows'ta dosya kullanıcı klasörünün izinleriyle korunur
            assert (GECICI / "ev" / "kendi-modeller.json").stat().st_mode & 0o77 == 0
        await iste("kendi_kaldir", id=ev)
        assert "kendi" not in [a["ad"] for a in (await iste("durum"))["ajanlar"]]
    await bekleyen_resim()
    await acilamayan_arac()
    begenilmeyen_sema()
    await ozet_ve_sigdirma()
    await erken_durdurma()
    print("tamam")


def main():
    birim()
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    ev = GECICI / "ev"
    ev.mkdir()
    (GECICI / "kok").mkdir()
    (ev / "token").write_text(TOKEN)
    ortam = {"PATH": "/usr/bin:/bin", "HOME": str(GECICI), "ATOLYE_EV": str(ev), "ATOLYE_TOKEN": TOKEN,
             "ATOLYE_KOK": str(GECICI / "kok"), "ATOLYE_KIMLIK_YOK": "1", "LANG": "tr_TR.UTF-8"}
    if os.name == "nt":  # SystemRoot olmadan Windows'ta soket açılmaz
        ortam = {**os.environ, **ortam, "PATH": os.environ["PATH"], "USERPROFILE": str(GECICI)}
    p = subprocess.Popen([sys.executable, str(DEPO / "kopru" / "atolye_kopru.py"), "--port", str(port)], env=ortam,
                         stdout=open(GECICI / "gunluk", "w"), stderr=subprocess.STDOUT)
    try:
        import time
        for _ in range(100):
            with socket.socket() as s:
                if s.connect_ex(("127.0.0.1", port)) == 0:
                    break
            time.sleep(0.1)
        asyncio.run(ana(port))
    except BaseException:
        print((GECICI / "gunluk").read_text()[-3000:])
        raise
    finally:
        p.terminate()
        p.wait(10)


if __name__ == "__main__":
    main()
