package tr.com.lifeos.atolye

import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.SecureRandom
import java.util.Base64

/** Açık bir bağlantı (yerel soket ya da onun üzerinden bir bilgisayar). [sure]: okuma bekleme süresi, 0 sınırsız. */
class Hat(
    val giris: InputStream, val cikis: OutputStream, val sure: (Int) -> Unit = {}, private val kapat: () -> Unit,
) : Closeable {
    override fun close() = kapat()
}

/**
 * Çalışan Tailscale programıyla onun yerel HTTP arayüzünden konuşur: durum, giriş, bilgisayar listesi ve bağlantı.
 * Android'e bağlı değildir: bilgisayarda gerçek Tailscale ile denenir.
 */
class Tailscale(private val ac: () -> Hat) {
    private fun iste(yontem: String, yol: String, govde: String = ""): String {
        val b = govde.toByteArray()
        ac().use { h ->
            h.sure(15_000)
            // HTTP/1.0: yanıt parçalanmadan gelir, bağlantı sonunda kapanır
            h.cikis.write(("$yontem /localapi/v0/$yol HTTP/1.0\r\nHost: local-tailscaled.sock\r\n" +
                "Content-Type: application/json\r\nContent-Length: ${b.size}\r\n\r\n").toByteArray() + b)
            h.cikis.flush()
            val kod = durumKodu(baslikOku(h.giris))
            val yanit = h.giris.readBytes().toString(Charsets.UTF_8)
            if (kod !in 200..299) throw IOException("$yol: HTTP $kod ${yanit.trim().take(200)}")
            return yanit
        }
    }

    /** [esler]: ağdaki öteki cihazlar da gelsin. */
    fun durum(esler: Boolean = false) = JSONObject(iste("GET", if (esler) "status" else "status?peers=false"))

    /** Giriş ister; adres bir süre sonra durum()'da AuthURL olarak görünür. */
    fun gir(ad: String) {
        ayar(JSONObject().put("WantRunning", true).put("WantRunningSet", true).put("Hostname", ad).put("HostnameSet", true)
            .put("CorpDNS", false).put("CorpDNSSet", true))
        iste("POST", "login-interactive")
    }

    fun devam() = ayar(JSONObject().put("WantRunning", true).put("WantRunningSet", true))
    fun cik() { iste("POST", "logout") }

    /** Telefonun ağı değişti (Wi-Fi, mobil): bağlantılar yeni ağdan kurulsun. */
    fun agDegisti() { iste("POST", "debug?action=rebind") }

    private fun ayar(j: JSONObject) { iste("PATCH", "prefs", j.toString()) }

    /** Ağdaki bir bilgisayarın portuna bağlanır. */
    fun baglan(adres: String, port: Int): Hat {
        adresiDenetle(adres, port)
        val h = ac()
        try {
            h.sure(20_000)
            h.cikis.write(("POST /localapi/v0/dial HTTP/1.1\r\nHost: local-tailscaled.sock\r\nUpgrade: ts-dial\r\n" +
                "Connection: upgrade\r\nDial-Host: $adres\r\nDial-Port: $port\r\nContent-Length: 0\r\n\r\n").toByteArray())
            h.cikis.flush()
            val kod = durumKodu(baslikOku(h.giris))
            if (kod != 101) throw IOException("dial: HTTP $kod")
            h.sure(0)
            return h
        } catch (e: Exception) {
            h.close()
            throw e
        }
    }

    /** O bilgisayarda bize açık bir Atölye köprüsü var mı. */
    fun kopruVar(adres: String, port: Int = 8765): Boolean = try {
        baglan(adres, port).use { h ->
            h.sure(6_000)
            h.cikis.write("GET /saglik HTTP/1.1\r\nHost: atolye\r\nConnection: close\r\n\r\n".toByteArray())
            h.cikis.flush()
            durumKodu(baslikOku(h.giris)) == 200 && h.giris.readBytes().toString(Charsets.UTF_8).startsWith("atolye ")
        }
    } catch (_: IOException) {
        false
    }

    /**
     * O bilgisayardaki köprüden bu telefonun anahtarını ister (yalnız aynı Tailscale hesabındaysa verir). Yerel
     * kapıdan ([TailscaleKapisi]) istenemez; yalnız uygulamanın kendi bağlantısından.
     */
    fun esles(adres: String, port: Int, cihaz: JSONObject): JSONObject = baglan(adres, port).use { h ->
        h.sure(20_000)
        val y = JSONObject(wsSor(h, "$adres:$port", JSONObject().put("no", 1).put("op", "ts_esles").put("cihaz", cihaz).toString()))
        y.optString("hata").takeIf { it.isNotEmpty() && it != "null" }?.let { throw IOException(it) }
        y.optJSONObject("sonuc") ?: JSONObject()
    }

    companion object {
        const val ON_EK = "atolye-mobil-" // telefonların adı: bilgisayar listesinde görünmez
        private val TASINIR = setOf("android", "ios", "tvos")
        private val AD = Regex("[a-z0-9-]+(\\.[a-z0-9-]+)*\\.ts\\.net")
        private val IP = Regex("100\\.(\\d{1,3})\\.\\d{1,3}\\.\\d{1,3}|fd7a:115c:a1e0:[0-9a-f:]+")

        /** Yalnız Tailscale ağındaki bir adres: kapı telefonun başka yerlere bağlanması için kullanılamaz. */
        fun adresiDenetle(adres: String, port: Int) {
            val ip = IP.matchEntire(adres)
            val olur = AD.matches(adres) || ip != null && (ip.groupValues[1].toIntOrNull() ?: 64) in 64..127
            if (!olur || port !in 1..65535) throw IllegalArgumentException("Tailscale: $adres")
        }

        /** Telefonun adından Tailscale'deki adı: "Galaxy Z Fold" → "atolye-mobil-galaxy-z-fold". */
        fun makineAdi(ad: String): String {
            val sade = java.text.Normalizer.normalize(ad.lowercase().replace('ı', 'i'), java.text.Normalizer.Form.NFKD)
                .replace(Regex("\\p{M}"), "").replace(Regex("[^a-z0-9]+"), "-").trim('-')
            return ON_EK + sade.take(40).trim('-').ifEmpty { "cihaz" }
        }

        /** Ağdaki bilgisayarlar (telefon ve tabletler dışında), köprünün verdiği biçimde; açık olanlar başta. */
        fun makineler(durum: JSONObject): List<MutableMap<String, Any?>> {
            val p = durum.optJSONObject("Peer") ?: return emptyList()
            return p.keys().asSequence().map { p.getJSONObject(it) }.mapNotNull { d ->
                val dns = d.optString("DNSName").trimEnd('.').lowercase()
                if (d.optString("OS").lowercase() in TASINIR || dns.startsWith(ON_EK)) return@mapNotNull null
                val ipler = d.optJSONArray("TailscaleIPs")
                val ip = (0 until (ipler?.length() ?: 0)).map { ipler!!.getString(it) }.firstOrNull { '.' in it }
                mutableMapOf<String, Any?>(
                    "ad" to d.optString("HostName").ifEmpty { dns.substringBefore('.') }, "adres" to dns.ifEmpty { null },
                    "ip" to ip, "os" to d.optString("OS"), "cevrimici" to d.optBoolean("Online"), "kendi" to false,
                    "ts_ssh" to ((d.optJSONArray("sshHostKeys")?.length() ?: 0) > 0))
            }.sortedWith(compareBy({ it["cevrimici"] != true }, { (it["ad"] as String).lowercase() })).toList()
        }

        /** HTTP başlığını bayt bayt okur: ardından gelen veri akışta kalır. */
        fun baslikOku(g: InputStream, enCok: Int = 16384): String {
            val b = ByteArrayOutputStream()
            var son = 0
            while (true) {
                val k = g.read()
                if (k < 0) throw IOException("bağlantı kapandı")
                b.write(k)
                son = (son shl 8) or k
                if (son == 0x0d0a0d0a) return b.toString("ISO-8859-1")
                if (b.size() > enCok) throw IOException("yanıt anlaşılmadı")
            }
        }

        private fun durumKodu(baslik: String) =
            baslik.split(' ', limit = 3).getOrNull(1)?.toIntOrNull() ?: throw IOException("yanıt anlaşılmadı")

        /** Tek soruluk WebSocket: bir metin gönderir, ilk metin yanıtını döndürür. */
        fun wsSor(h: Hat, sunucu: String, metin: String): String {
            val r = SecureRandom()
            val anahtar = Base64.getEncoder().encodeToString(ByteArray(16).also(r::nextBytes))
            h.cikis.write(("GET / HTTP/1.1\r\nHost: $sunucu\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" +
                "Sec-WebSocket-Key: $anahtar\r\nSec-WebSocket-Version: 13\r\n\r\n").toByteArray())
            h.cikis.flush()
            if (durumKodu(baslikOku(h.giris)) != 101) throw IOException("yanıt anlaşılmadı")
            val veri = metin.toByteArray()
            val maske = ByteArray(4).also(r::nextBytes)
            val c = ByteArrayOutputStream()
            c.write(0x81)
            when {
                veri.size < 126 -> c.write(0x80 or veri.size)
                veri.size < 65536 -> { c.write(0xfe); c.write(veri.size shr 8); c.write(veri.size and 255) }
                else -> throw IOException("ileti uzun")
            }
            c.write(maske)
            veri.forEachIndexed { i, x -> c.write(x.toInt() xor maske[i and 3].toInt()) }
            h.cikis.write(c.toByteArray())
            h.cikis.flush()
            val yanit = ByteArrayOutputStream()
            while (true) {
                val (bas, govde) = cerceve(h.giris, 1 shl 20)
                when (bas and 0x0f) {
                    0, 1 -> yanit.write(govde)
                    8 -> throw IOException("bağlantı kapandı")
                    else -> continue // ping, pong
                }
                if (bas and 0x80 != 0) return yanit.toString("UTF-8")
            }
        }

        private fun cerceve(g: InputStream, enCok: Int): Pair<Int, ByteArray> {
            val bas = tam(g, 2)
            var boy = (bas[1].toInt() and 127).toLong()
            if (boy >= 126) boy = tam(g, if (boy == 126L) 2 else 8).fold(0L) { s, x -> (s shl 8) or (x.toLong() and 255) }
            if (boy < 0 || boy > enCok || bas[1].toInt() and 128 != 0) throw IOException("yanıt anlaşılmadı")
            return (bas[0].toInt() and 255) to tam(g, boy.toInt())
        }

        fun tam(g: InputStream, n: Int): ByteArray {
            val b = ByteArray(n)
            var i = 0
            while (i < n) {
                val k = g.read(b, i, n - i)
                if (k < 0) throw IOException("bağlantı kapandı")
                i += k
            }
            return b
        }
    }
}
