package tr.com.lifeos.atolye

import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.ServerSocket
import java.net.Socket
import java.nio.file.Files
import java.util.zip.Deflater

class TailscaleTest {
    private val kapanacak = mutableListOf<AutoCloseable>()
    @After fun kapat() = kapanacak.forEach { runCatching { it.close() } }

    private fun sahte(yanit: ByteArray, yazilan: ByteArrayOutputStream = ByteArrayOutputStream()) =
        Tailscale { Hat(ByteArrayInputStream(yanit), yazilan) {} }

    private fun gercek(soket: String) = Tailscale {
        val p = ProcessBuilder("socat", "-t", "5", "-", "UNIX-CONNECT:$soket").redirectError(File("/dev/null")).start()
        Hat(p.inputStream, p.outputStream) { p.destroy() }
    }

    @Test fun listedeYalnizBilgisayarlarVeAcikOlanlarBasta() {
        val d = JSONObject("""{"Peer":{
            "a":{"HostName":"kapali","DNSName":"kapali.x.ts.net.","OS":"linux","TailscaleIPs":["100.64.0.1","fd7a::1"]},
            "b":{"HostName":"Ofis","DNSName":"ofis.x.ts.net.","OS":"windows","Online":true,"TailscaleIPs":["fd7a::2","100.64.0.2"],"sshHostKeys":["k"]},
            "c":{"HostName":"telefon","DNSName":"telefon.x.ts.net.","OS":"android","Online":true,"TailscaleIPs":["100.64.0.3"]},
            "d":{"HostName":"localhost","DNSName":"atolye-mobil-fold.x.ts.net.","OS":"linux","Online":true,"TailscaleIPs":["100.64.0.4"]}}}""")
        val l = Tailscale.makineler(d)
        assertEquals(listOf("Ofis", "kapali"), l.map { it["ad"] })
        assertEquals(mapOf("ad" to "Ofis", "adres" to "ofis.x.ts.net", "ip" to "100.64.0.2", "os" to "windows",
            "cevrimici" to true, "kendi" to false, "ts_ssh" to true), l[0])
        assertTrue(Tailscale.makineler(JSONObject("""{"Peer":null}""")).isEmpty())
    }

    @Test fun adresler() {
        for (a in listOf("ofis.x.ts.net", "100.64.0.2", "100.127.255.1", "fd7a:115c:a1e0::1")) Tailscale.adresiDenetle(a, 8765)
        for (a in listOf("192.168.1.1", "100.1.2.3", "ornek.com", "127.0.0.1", "ts.net", "a.ts.net\r\nX: y", "")) {
            try { Tailscale.adresiDenetle(a, 8765); fail(a) } catch (_: IllegalArgumentException) {}
        }
        assertEquals("atolye-mobil-erkan-in-tableti-isil", Tailscale.makineAdi("Erkan'ın Tableti IŞIL").replace("ı", "i"))
        assertEquals("atolye-mobil-cihaz", Tailscale.makineAdi("手机"))
    }

    private val acildi = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: ts-dial\r\n\r\n"

    @Test fun kopruYaniti() {
        val y = ByteArrayOutputStream()
        assertTrue(sahte((acildi + "HTTP/1.1 200 OK\r\nContent-Length: 13\r\n\r\natolye 0.79.0").toByteArray(), y).kopruVar("100.64.0.2"))
        assertTrue("Dial-Host: 100.64.0.2\r\nDial-Port: 8765\r\n" in y.toString() && "GET /saglik " in y.toString())
        assertFalse(sahte((acildi + "HTTP/1.1 200 OK\r\n\r\n<html>baska").toByteArray()).kopruVar("100.64.0.2"))
        assertFalse(sahte("HTTP/1.1 502 Bad Gateway\r\n\r\nolmadi".toByteArray()).kopruVar("100.64.0.2"))
    }

    @Test fun eslesme() {
        fun cevir(s: String): ByteArray {
            val b = s.toByteArray()
            return (if (b.size < 126) byteArrayOf(0x81.toByte(), b.size.toByte())
                else byteArrayOf(0x81.toByte(), 126, (b.size shr 8).toByte(), b.size.toByte())) + b
        }
        val ws = (acildi + "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\n").toByteArray()
        val uzun = "x".repeat(300)
        val y = ByteArrayOutputStream()
        val s = sahte(ws + byteArrayOf(0x89.toByte(), 1, 65) + cevir("""{"no":1,"sonuc":{"token":"$uzun"}}"""), y)
            .esles("100.64.0.2", 8765, JSONObject(mapOf("ad" to "Fold")))
        assertEquals(uzun, s.getString("token"))
        // Giden ileti maskelidir ve tanışma süzgecinden geçmez
        val giden = y.toByteArray()
        val bas = String(giden, Charsets.ISO_8859_1).lastIndexOf("\r\n\r\n") + 4
        try { TailscaleKapisi.ilkMesaj(ByteArrayInputStream(giden, bas, giden.size - bas)); fail() } catch (e: IOException) { assertEquals("izinsiz", e.message) }
        try {
            sahte(ws + cevir("""{"no":1,"hata":"izin yok"}""")).esles("100.64.0.2", 8765, JSONObject()); fail()
        } catch (e: IOException) { assertEquals("izin yok", e.message) }
    }

    private fun cerceve(metin: String, sikisik: Boolean = false, bir: Int = 0x81): ByteArray {
        var v = metin.toByteArray()
        if (sikisik) {
            val d = Deflater(9, true).apply { setInput(v) }
            val t = ByteArray(4096)
            v = t.copyOf(d.deflate(t, 0, t.size, Deflater.SYNC_FLUSH) - 4)
        }
        val m = byteArrayOf(1, 2, 3, 4)
        val boy = if (v.size < 126) byteArrayOf((0x80 or v.size).toByte()) else byteArrayOf(0xfe.toByte(), (v.size shr 8).toByte(), v.size.toByte())
        return byteArrayOf((if (sikisik) bir or 0x40 else bir).toByte()) + boy + m + ByteArray(v.size) { (v[it].toInt() xor m[it and 3].toInt()).toByte() }
    }

    @Test fun suzgecYalnizTanismayiGecirir() {
        for (sik in listOf(false, true)) for (op in listOf("hello", "selam")) {
            val c = cerceve("""{"op":"$op","imza":"${"a".repeat(200)}"}""", sik)
            val ping = cerceve("", bir = 0x89)
            assertArrayEquals(ping + c, TailscaleKapisi.ilkMesaj(ByteArrayInputStream(ping + c + cerceve("sonraki"))))
        }
        for (k in listOf(cerceve("""{"op":"ts_esles"}"""), cerceve("""{"op":"ts_esles"}""", true), cerceve("""{"op":"hello"}""", bir = 0x01),
            cerceve("""{"op":"hello"}""", bir = 0x82), byteArrayOf(0x81.toByte(), 2, 1, 1), cerceve("bozuk"))) {
            try { TailscaleKapisi.ilkMesaj(ByteArrayInputStream(k)); fail() } catch (_: IOException) {}
        }
        // Bitmeyen ping yağmuru belleği doldurmaz
        val ping = cerceve("x".repeat(100), bir = 0x89)
        var okunan = 0
        val yagmur = object : java.io.InputStream() {
            override fun read() = (ping[okunan++ % ping.size].toInt() and 255)
        }
        try { TailscaleKapisi.ilkMesaj(yagmur); fail() } catch (_: IOException) {}
        assertTrue(okunan < 300 * 1024)
    }

    /** Kapı gerçek soketlerle: HTTP gidip gelir, izinsiz ilk iletide bağlantı kapanır. */
    @Test fun kapi() {
        val sunucu = ServerSocket(0).also { kapanacak += it }
        Thread {
            while (true) {
                val s = try { sunucu.accept() } catch (_: IOException) { break }
                Thread {
                    val b = Tailscale.baslikOku(s.getInputStream())
                    if ("upgrade" in b.lowercase()) {
                        s.getOutputStream().write("HTTP/1.1 101 x\r\n\r\n".toByteArray())
                        s.getInputStream().copyTo(s.getOutputStream()) // yankı
                    } else s.getOutputStream().write(("HTTP/1.1 200 OK\r\n\r\n" + "v".repeat(200_000)).toByteArray())
                    s.close()
                }.start()
            }
        }.apply { isDaemon = true }.start()
        val k = TailscaleKapisi { _, _ -> Socket("127.0.0.1", sunucu.localPort).let { s -> Hat(s.getInputStream(), s.getOutputStream(), { s.soTimeout = it }) { s.close() } } }
        kapanacak += AutoCloseable { k.kapat() }
        val port = k.ac("ofis.x.ts.net", 8765)
        assertEquals(port, k.ac("ofis.x.ts.net", 8765))
        assertEquals(20000 + "95b09e3d".toLong(16).let { java.math.BigInteger(1, java.security.MessageDigest.getInstance("SHA-256")
            .digest("ofis.x.ts.net:8765".toByteArray())).shiftRight(224).toLong() % 20000 }.toInt(), port)
        fun ac(ek: String) = Socket("127.0.0.1", port).also { it.soTimeout = 5000; it.getOutputStream().write("GET / HTTP/1.1\r\n$ek\r\n".toByteArray()) }
        assertEquals(200_000, ac("").getInputStream().readBytes().toString(Charsets.UTF_8).count { it == 'v' })
        val iyi = ac("Upgrade: websocket\r\n")
        val c = cerceve("""{"op":"hello"}""") + cerceve("""{"op":"ts_esles"}""")
        iyi.getOutputStream().write(c)
        assertTrue(Tailscale.baslikOku(iyi.getInputStream()).startsWith("HTTP/1.1 101"))
        assertArrayEquals(c, Tailscale.tam(iyi.getInputStream(), c.size))
        iyi.close()
        val kotu = ac("Upgrade: websocket\r\n")
        kotu.getOutputStream().write(cerceve("""{"op":"ts_esles"}"""))
        assertFalse("ts_esles" in runCatching { kotu.getInputStream().readBytes().toString(Charsets.ISO_8859_1) }.getOrDefault(""))
    }

    @Test fun reddedilinceNedeniGorunur() {
        try {
            sahte("HTTP/1.0 403 Forbidden\r\n\r\naccess denied".toByteArray()).gir("x")
            throw AssertionError("hata bekleniyordu")
        } catch (e: IOException) {
            assertEquals("prefs: HTTP 403 access denied", e.message)
        }
    }

    /** ATOLYE_TS_DENE=1: gerçek tailscaled ayrı klasörde açılır, giriş adresine kadar gidilir (giriş yapılmaz). */
    @Test fun gercekProgramGirisAdresiVerir() {
        assumeTrue(System.getenv("ATOLYE_TS_DENE") == "1")
        val k = Files.createTempDirectory("ts").toFile()
        val p = ProcessBuilder("tailscaled", "--tun=userspace-networking", "--statedir=$k/durum", "--socket=$k/s.sock", "--no-logs-no-support")
            .redirectErrorStream(true).redirectOutput(File(k, "gunluk")).start()
        try {
            val t = gercek("$k/s.sock")
            fun bekle(ne: (JSONObject) -> Boolean): JSONObject {
                repeat(80) {
                    try { t.durum().let { if (ne(it)) return it } } catch (_: IOException) {}
                    Thread.sleep(250)
                }
                throw AssertionError(t.durum().optString("BackendState") + File(k, "gunluk").readText().takeLast(1500))
            }
            bekle { it.optString("BackendState") == "NeedsLogin" }
            t.agDegisti()
            t.gir("atolye-mobil-sinama")
            val d = bekle { it.optString("AuthURL").isNotEmpty() }
            assertTrue(d.getString("AuthURL").startsWith("https://login.tailscale.com/"))
            t.cik()
        } finally {
            p.destroy()
            p.waitFor()
            k.deleteRecursively()
        }
    }
}
