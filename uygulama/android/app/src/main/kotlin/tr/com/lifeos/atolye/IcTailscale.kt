package tr.com.lifeos.atolye

import android.content.Context
import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.os.Build
import androidx.annotation.RequiresApi
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import java.util.Base64
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream

/**
 * Atölye'nin kendi Tailscale'i: resmî program iner, uygulamanın süreci olarak çalışır. VPN izni, ayrı uygulama, Linux ya
 * da Termux gerekmez. Dart'taki karşılığı Calisma.tsIc'tir; durumun alanları köprünün `ts_ic_durum`uyla aynıdır.
 */
@RequiresApi(Build.VERSION_CODES.Q)
class IcTailscale(private val b: Context, private val linux: Linux) {
    private val dizin = File(b.filesDir.canonicalFile, "tailscale")

    /** Programın gördüğü kök. Linux kuruluysa köprüsü de bu klasörden aynı Tailscale'i kullanır. */
    val kok = File(dizin, "kok")
    private val program = File(kok, "tailscaled")
    private val girildi = File(kok, "girildi")
    private val surumu = File(dizin, "surum")
    private val gunluk = File(dizin, "gunluk")

    private val api = Tailscale {
        val s = LocalSocket()
        try {
            s.connect(LocalSocketAddress(File(kok, "s.sock").path, LocalSocketAddress.Namespace.FILESYSTEM))
        } catch (e: IOException) {
            s.close()
            throw e
        }
        Hat(s.inputStream, s.outputStream, { s.soTimeout = it }) {
            // Yalnız close(), başka iş parçacığındaki okumayı uyandırmaz
            runCatching { s.shutdownInput() }
            runCatching { s.shutdownOutput() }
            s.close()
        }
    }
    private val kapi = TailscaleKapisi { adres, port -> hazirla(); api.baglan(adres, port) }

    private var surec: Process? = null
    @Volatile private var is_: Thread? = null
    @Volatile private var vazgec = false
    @Volatile private var yuzde: Int? = null
    @Volatile private var hata: String? = null

    private class Vazgecildi : RuntimeException() // IOException olsa indirme yeniden denerdi
    private fun bak(t: Thread = Thread.currentThread()) { if (vazgec || is_ !== t) throw Vazgecildi() }

    val kurulu get() = program.exists()
    val girisVar get() = kurulu && girildi.exists()

    // --- durum

    fun durum(): Map<String, Any?> {
        val suruyor = is_?.isAlive == true
        // Girilmişse uygulama açılınca kendiliğinden bağlanır.
        if (girisVar && !suruyor) runCatching { baslat() }
        val d = if (kurulu) runCatching { api.durum() }.getOrNull() else null
        val ne = d?.optString("BackendState")
        val bagli = ne == "Running"
        if (bagli && !girildi.exists()) girildi.writeText("1")
        // Hesaptan başka yerden çıkarılmış: yeniden giriş ister.
        if (ne == "NeedsLogin" && !suruyor) girildi.delete()
        return mapOf(
            "kurulu" to kurulu, "girildi" to girisVar, "durum" to ne, "bagli" to bagli, "suruyor" to suruyor,
            "yuzde" to yuzde, "hata" to hata,
            "url" to if (suruyor && !bagli) d?.optString("AuthURL")?.ifEmpty { null } else null,
            "ad" to if (bagli) d?.optJSONObject("Self")?.optString("DNSName")?.trimEnd('.')?.ifEmpty { null } else null,
        )
    }

    // --- giriş

    /** Kurar (yoksa), başlatır ve girişi açar; ilerleme ve giriş adresi durum()'dan okunur. */
    @Synchronized fun gir(ad: String) {
        if (is_?.isAlive == true) return
        hata = null
        vazgec = false
        is_ = Thread({
            try {
                // Vazgeçilen önceki indirme bitene dek beklenir: ikisi aynı dosyalara yazmasın
                synchronized(inme) {
                    bak()
                    if (!kurulu) indir { bak() }
                }
                yuzde = null
                bak()
                baslat()
                girisiBekle(Tailscale.makineAdi(ad))
                girildi.writeText("1")
            } catch (_: Vazgecildi) {
            } catch (e: Exception) {
                if (is_ === Thread.currentThread()) hata = nedeni(e)
            } finally {
                if (is_ === Thread.currentThread()) yuzde = null
            }
        }, "atolye-tailscale")
        is_!!.start() // önce atanır: iş, vazgeçildi mi diye buna bakar
    }

    @Synchronized fun iptal() {
        vazgec = true
        is_ = null
        yuzde = null
        hata = null
    }

    /** Hesaptan çıkar; açık kapılar da kapanır. */
    fun cik() {
        iptal()
        kapi.kapat()
        if (kurulu) {
            baslat()
            api.cik()
        }
        girildi.delete()
    }

    private fun girisiBekle(ad: String) {
        val son = System.currentTimeMillis() + 15 * 60_000
        var istendi = 0L
        while (System.currentTimeMillis() < son) {
            bak()
            val d = api.durum()
            when (d.optString("BackendState")) {
                "Running" -> return
                // Adres gelmediyse (internet kopmuştur) yarım dakikada bir yeniden istenir
                "NeedsLogin" -> if (d.optString("AuthURL").isEmpty() && System.currentTimeMillis() - istendi > 30_000) {
                    istendi = System.currentTimeMillis()
                    api.gir(ad)
                }
                "Stopped" -> api.devam()
            }
            Thread.sleep(700)
        }
        throw IOException(Dil.m(b, "Giriş yapılmadı; yeniden dene.", "No sign-in happened; try again."))
    }

    private fun nedeni(e: Exception): String {
        val son = try { gunluk.readLines().lastOrNull { it.isNotBlank() } } catch (_: IOException) { null }
        val ek = if (surec?.isAlive == false && son != null) " (${gizle(son.take(200))})" else ""
        return (e.message ?: e.toString()) + ek
    }

    private fun gizle(s: String) =
        s.replace(Regex("https://login\\S+|\\b\\d+\\.\\d+\\.\\d+\\.\\d+\\b|[\\w.-]+\\.ts\\.net"), "…")

    // --- bağlantı

    /** Girilmişse programın açık ve ağa bağlı olmasını bekler. */
    private fun hazirla() {
        if (!girisVar) throw IOException(Dil.m(b, "Bu cihazda Tailscale'e girilmemiş", "Not signed in to Tailscale on this device"))
        baslat()
        val son = System.currentTimeMillis() + 15_000
        while (true) {
            when (api.durum().optString("BackendState")) {
                "Running" -> return
                "NeedsLogin" -> throw IOException(Dil.m(b, "Bu cihazda Tailscale'e girilmemiş", "Not signed in to Tailscale on this device"))
                "Stopped" -> api.devam()
            }
            if (System.currentTimeMillis() > son) throw IOException(Dil.m(b, "Tailscale bağlanamadı", "Tailscale could not connect"))
            Thread.sleep(300)
        }
    }

    fun kapiAc(adres: String, port: Int): Int {
        hazirla()
        return kapi.ac(adres.lowercase().trimEnd('.'), port)
    }

    fun esles(adres: String, port: Int, cihaz: JSONObject): Map<String, Any?> {
        hazirla()
        val y = api.esles(adres.lowercase().trimEnd('.'), port, cihaz)
        return y.keys().asSequence().associateWith { k -> y.get(k).takeIf { it != JSONObject.NULL } }
    }

    /** Ağdaki bilgisayarlar; açık olanlarda Atölye var mı diye de sorulur. */
    fun makineler(): List<Map<String, Any?>> {
        hazirla()
        var l = Tailscale.makineler(api.durum(esler = true))
        for (i in 0 until 10) { // girişten hemen sonra liste yarım saniye geç gelebilir
            if (l.isNotEmpty()) break
            Thread.sleep(400)
            l = Tailscale.makineler(api.durum(esler = true))
        }
        val h = Executors.newFixedThreadPool(8)
        try {
            l.filter { it["cevrimici"] == true }.map { m ->
                m to h.submit(Callable { api.kopruVar((m["adres"] ?: m["ip"]) as String) })
            }.forEach { (m, s) ->
                m["kopru"] = try { s.get(12, TimeUnit.SECONDS) } catch (_: Exception) { false }
            }
        } finally {
            h.shutdownNow()
        }
        return l.sortedWith(compareBy({ it["kopru"] != true }, { it["cevrimici"] != true }, { (it["ad"] as String).lowercase() }))
    }

    /** Telefon başka ağa geçti. */
    fun agDegisti() {
        if (surec?.isAlive != true) return
        linux.adlariYaz(kok)
        runCatching { api.agDegisti() }
    }

    // --- program

    private fun paket() = JSONObject(metin("?mode=json")).getJSONObject("Tarballs").getString("arm64").also {
        if (!PAKET_ADI.matches(it)) throw IOException(it.take(60))
    }

    private val inme = Any()

    private fun indir(bak: () -> Unit = {}) {
        yuzde = 0
        linux.destekle()
        val ad = paket()
        val ozet = metin("$ad.sha256").trim().substringBefore(' ').lowercase()
        val boy = ac(ad, "HEAD") { it.contentLengthLong }
        if (boy <= 0) throw IOException("Content-Length")
        val arsiv = File(dizin, ad)
        val yeni = File(dizin, "yeni")
        dizin.mkdirs()
        dizin.listFiles { f -> f.name.endsWith(".tgz") && f.name != ad }?.forEach { it.delete() }
        try {
            indir(b, arsiv, ADRES + ad, boy, ozet) {
                bak()
                yuzde = (it * 99 / boy).toInt()
            }
            yeni.deleteRecursively()
            GZIPInputStream(arsiv.inputStream().buffered()).use { Tar.ac(it, yeni) }
            kok.mkdirs()
            // `tailscale` Linux'taki köprünün SSH bağlantıları içindir
            for (x in listOf("tailscale", "tailscaled")) {
                val f = File(yeni, x)
                f.setExecutable(true)
                if (!f.renameTo(File(kok, x))) throw IOException(x)
            }
            surumu.writeText(PAKET_ADI.matchEntire(ad)!!.groupValues[1])
            arsiv.delete()
        } finally {
            yeni.deleteRecursively()
        }
    }

    /** Yenisi çıktıysa indirir ve onunla yeniden başlar. Güncellendiyse true. */
    fun guncelle(): Boolean {
        if (!kurulu || is_?.isAlive == true) return false
        val yeni = PAKET_ADI.matchEntire(paket())!!.groupValues[1]
        if (yeni == surumu.takeIf { it.exists() }?.readText()) return false
        try {
            synchronized(inme) { indir() }
        } finally {
            yuzde = null
        }
        kapat()
        if (girisVar) baslat()
        return true
    }

    private fun <T> ac(yol: String, yontem: String = "GET", oku: (HttpURLConnection) -> T): T {
        val c = URL(ADRES + yol).openConnection() as HttpURLConnection
        c.connectTimeout = 20_000
        c.readTimeout = 30_000
        c.requestMethod = yontem
        c.setRequestProperty("User-Agent", "Atolye")
        try {
            if (c.responseCode != 200) throw IOException("HTTP ${c.responseCode}")
            return oku(c)
        } finally {
            c.disconnect()
        }
    }

    private fun metin(yol: String) = ac(yol) { it.inputStream.bufferedReader().readText() }

    private val acma = Any()

    /** Yanıt vermiyorsa başlatır. */
    private fun baslat() = synchronized(acma) {
        if (surec?.isAlive == true && runCatching { api.durum() }.isSuccess) return@synchronized
        kapat()
        ayarDosyalari()
        File(kok, "s.sock").delete()
        val p = linux.yalin(kok, "/tailscaled", "--tun=userspace-networking", "--statedir=/durum", "--socket=/s.sock", "--no-logs-no-support")
        surec = p
        p.outputStream.close()
        Thread({ gunlukTut(p) }, "atolye-ts-gunluk").apply { isDaemon = true }.start()
        val son = System.currentTimeMillis() + 30_000
        var neden: Exception? = null
        while (System.currentTimeMillis() < son && p.isAlive) {
            try {
                api.durum()
                return@synchronized
            } catch (e: Exception) {
                neden = e
            }
            Thread.sleep(200)
        }
        throw IOException(Dil.m(b, "Tailscale açılamadı", "Tailscale could not start"), neden)
    }

    /** Programın yazdıkları; dosya 512 KB'ı geçince baştan başlar. */
    private fun gunlukTut(p: Process) {
        try {
            RandomAccessFile(gunluk, "rw").use { f ->
                f.setLength(0)
                val t = ByteArray(8192)
                while (true) {
                    val n = p.inputStream.read(t)
                    if (n < 0) break
                    if (f.filePointer > 512 * 1024) f.setLength(0).also { f.seek(0) }
                    f.write(t, 0, n)
                }
            }
        } catch (_: IOException) {
        }
    }

    /** Programın aradığı üç dosya: kullanıcı adı, makine adı ve güvenilen sertifikalar (telefonunkiler). */
    private fun ayarDosyalari() {
        val etc = File(kok, "etc")
        File(etc, "ssl/certs").mkdirs()
        File(etc, "passwd").writeText("root:x:0:0:root:/root:/bin/sh\n")
        File(etc, "group").writeText("root:x:0:\n")
        File(etc, "hosts").writeText("127.0.0.1 localhost\n::1 localhost\n")
        val ks = KeyStore.getInstance("AndroidCAStore").apply { load(null) }
        val b64 = Base64.getMimeEncoder(64, "\n".toByteArray())
        File(etc, "ssl/certs/ca-certificates.crt").writeText(ks.aliases().asSequence()
            // Kullanıcının elle eklediği sertifikalara güvenilmez ("user:")
            .filter { it.startsWith("system:") }.mapNotNull { ks.getCertificate(it) }.joinToString("") {
                "-----BEGIN CERTIFICATE-----\n${b64.encodeToString(it.encoded)}\n-----END CERTIFICATE-----\n"
            })
    }

    /** Programı kapatır; uygulama önceden zorla kapatıldıysa ondan kalanı da. */
    fun kapat() {
        val p = surec
        surec = null
        for (no in Linux.surecler { "--socket=/s.sock" in it }) android.os.Process.sendSignal(no, 15)
        p?.waitFor(3, TimeUnit.SECONDS)
        p?.destroyForcibly()
    }

    private companion object {
        const val ADRES = "https://pkgs.tailscale.com/stable/"
        val PAKET_ADI = Regex("tailscale_([0-9.]+)_arm64\\.tgz")
    }
}
