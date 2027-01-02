package tr.com.lifeos.atolye

import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.MessageDigest
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.Inflater

/**
 * Uygulamanın bağlandığı yerel port: 127.0.0.1:port → Tailscale'deki bilgisayarın portu. Telefondaki her uygulama
 * 127.0.0.1'e bağlanabilir, karşıdaki köprü ise buradan geleni bu telefon sanıp anahtar verebilir (ts_esles). Bu yüzden
 * kapıdan yalnız anahtarını kanıtlayacak olan geçer (köprüdeki IcTailscale ile aynı kural).
 */
class TailscaleKapisi(private val baglan: (String, Int) -> Hat) {
    private val kapilar = HashMap<Pair<String, Int>, ServerSocket>()
    private val isler: ExecutorService = Executors.newCachedThreadPool { r ->
        Thread(null, r, "atolye-kapi", 64 * 1024).apply { isDaemon = true }
    }

    private val saat = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "atolye-kapi-saat").apply { isDaemon = true } }
    private val acik = AtomicInteger()

    /** [is_] sürede bitmezse bağlantı kapanır: soket zaman aşımı tek tek okumalara bakar, yavaş yavaş gönderen takılı kalırdı. */
    private fun <T> sureli(c: Socket, is_: () -> T): T {
        val s = saat.schedule({ runCatching { c.close() } }, 20, TimeUnit.SECONDS)
        try { return is_() } finally { s.cancel(false) }
    }

    @Synchronized fun ac(adres: String, port: Int): Int {
        Tailscale.adresiDenetle(adres, port)
        kapilar[adres to port]?.takeIf { !it.isClosed }?.let { return it.localPort }
        // Aynı bilgisayara hep aynı port: uygulama yeniden açılınca da bağlantısı yerini bulur.
        val ozet = MessageDigest.getInstance("SHA-256").digest("$adres:$port".toByteArray())
        val istenen = 20000 + (((ozet[0].toLong() and 255) shl 24 or ((ozet[1].toLong() and 255) shl 16) or
            ((ozet[2].toLong() and 255) shl 8) or (ozet[3].toLong() and 255)) % 20000).toInt()
        val yerel = InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1))
        val s = try { ServerSocket(istenen, 50, yerel) } catch (_: IOException) { ServerSocket(0, 50, yerel) }
        kapilar[adres to port] = s
        isler.execute {
            while (true) {
                val c = try { s.accept() } catch (_: IOException) { break }
                if (acik.incrementAndGet() > EN_COK) {
                    acik.decrementAndGet()
                    runCatching { c.close() }
                    continue
                }
                isler.execute { try { tasi(c, adres, port) } finally { acik.decrementAndGet() } }
            }
        }
        return s.localPort
    }

    @Synchronized fun kapat() {
        kapilar.values.forEach { runCatching { it.close() } }
        kapilar.clear()
    }

    private fun tasi(c: Socket, adres: String, port: Int) {
        var h: Hat? = null
        try {
            c.tcpNoDelay = true
            c.soTimeout = 20_000
            val g = BufferedInputStream(c.getInputStream(), 64 * 1024)
            val bas = sureli(c) { Tailscale.baslikOku(g, 64 * 1024) }
            h = baglan(adres, port)
            val uzak = h
            uzak.cikis.write(bas.toByteArray(Charsets.ISO_8859_1))
            uzak.cikis.flush()
            val donus = isler.submit { akit(uzak.giris, c.getOutputStream()); runCatching { c.close() } }
            if ("\r\nupgrade" in bas.lowercase()) {
                uzak.cikis.write(sureli(c) { ilkMesaj(g) })
                uzak.cikis.flush()
            }
            c.soTimeout = 0
            // İstemci kapattıysa yanıtın gerisi de gerekmez; yanıt bittiyse istemcinin okuması da biter.
            akit(g, uzak.cikis)
            uzak.close()
            donus.get()
        } catch (_: Exception) {
            // bağlantı koptu ya da izinsiz: iki uç da aşağıda kapanır
        } finally {
            runCatching { c.close() }
            runCatching { h?.close() }
        }
    }

    private fun akit(g: InputStream, c: OutputStream) {
        val t = ByteArray(32 * 1024)
        try {
            while (true) {
                val n = g.read(t)
                if (n < 0) break
                c.write(t, 0, n)
                c.flush()
            }
        } catch (_: IOException) {
        }
    }

    companion object {
        private const val EN_COK = 128

        /** İstemcinin WebSocket'teki ilk iletisi, ham hâliyle. Tanışma ("hello", "selam") değilse hata verir. */
        fun ilkMesaj(g: InputStream): ByteArray {
            val ham = ByteArrayOutputStream()
            fun al(n: Int) = Tailscale.tam(g, n).also { ham.write(it) }
            while (true) {
                if (ham.size() > 256 * 1024) throw IOException("beklenmeyen çerçeve")
                val b = al(2)
                val bir = b[0].toInt() and 255
                var boy = (b[1].toInt() and 127).toLong()
                if (boy >= 126) boy = al(if (boy == 126L) 2 else 8).fold(0L) { s, x -> (s shl 8) or (x.toLong() and 255) }
                if (boy !in 0..65536 || b[1].toInt() and 128 == 0) throw IOException("beklenmeyen çerçeve")
                val maske = al(4)
                val veri = al(boy.toInt())
                if (bir and 15 in 9..10) continue // ping, pong
                if (bir and 0x8f != 0x81) throw IOException("beklenmeyen çerçeve") // tek parça metin değil
                for (i in veri.indices) veri[i] = (veri[i].toInt() xor maske[i and 3].toInt()).toByte()
                val metin = (if (bir and 0x40 != 0) ac(veri) else veri).toString(Charsets.UTF_8)
                val op = try { JSONObject(metin).optString("op") } catch (_: Exception) { "" }
                if (op != "hello" && op != "selam") throw IOException("izinsiz")
                return ham.toByteArray()
            }
        }

        private fun ac(veri: ByteArray): ByteArray {
            val i = Inflater(true)
            try {
                i.setInput(veri + byteArrayOf(0, 0, -1, -1))
                val c = ByteArray(256 * 1024)
                var n = 0
                while (n < c.size) {
                    val k = i.inflate(c, n, c.size - n)
                    if (k == 0) break
                    n += k
                }
                return c.copyOf(n)
            } finally {
                i.end()
            }
        }
    }
}
