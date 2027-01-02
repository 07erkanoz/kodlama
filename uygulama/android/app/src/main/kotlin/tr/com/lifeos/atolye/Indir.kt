package tr.com.lifeos.atolye

import android.content.Context
import java.io.File
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/** Arch Linux ARM'ın küçültülmüş arşivi (proot-distro yayımı). Özeti burada sabit: içeriği değişirse kurulmaz. */
object Arsiv {
    const val ADRES =
        "https://github.com/termux/proot-distro/releases/download/v4.29.0/archlinux-aarch64-pd-v4.29.0.tar.xz"
    const val BOY = 151_744_988L
    const val OZET = "08d74365213e647c558e561b0a2a7afb6fa3dfe345a1994c62ccac5af1a1cdc6"
}

/** Yarım kalan indirme kaldığı yerden sürer; bağlantı koparsa birkaç kez yeniden denenir. */
fun indir(b: Context, hedef: File, adres: String, boy: Long, ozet: String, haber: (Long) -> Unit) {
    var sonHata: IOException? = null
    for (deneme in 0 until 6) {
        haber(hedef.length()) // vazgeçildiyse burada durur
        try {
            val var_ = if (hedef.exists()) hedef.length() else 0
            if (var_ > boy) hedef.delete() else if (var_ == boy) break
            val bas = if (hedef.exists()) hedef.length() else 0
            val c = URL(adres).openConnection() as HttpURLConnection
            c.connectTimeout = 20_000
            c.readTimeout = 30_000
            if (bas > 0) c.setRequestProperty("Range", "bytes=$bas-")
            try {
                val kod = c.responseCode
                if (kod != 200 && kod != 206) throw IOException("HTTP $kod")
                RandomAccessFile(hedef, "rw").use { f ->
                    // Sunucu baştan gönderdiyse (200) baştan yazılır
                    var n = if (kod == 206) bas else 0L
                    f.setLength(n)
                    f.seek(n)
                    val t = ByteArray(128 * 1024)
                    c.inputStream.use { g ->
                        while (true) {
                            val k = g.read(t)
                            if (k < 0) break
                            f.write(t, 0, k)
                            n += k
                            haber(n)
                        }
                    }
                }
            } finally {
                c.disconnect()
            }
            if (hedef.length() == boy) break
        } catch (e: IOException) {
            sonHata = e
            Thread.sleep(2000L * (deneme + 1))
        }
    }
    if (hedef.length() != boy) throw IOException(Dil.m(b, "İndirilemedi; internet bağlantısına bak", "Download failed; check the internet connection"), sonHata)
    val sayac = MessageDigest.getInstance("SHA-256")
    hedef.inputStream().use { g ->
        val t = ByteArray(1 shl 20)
        while (true) {
            val k = g.read(t)
            if (k < 0) break
            sayac.update(t, 0, k)
        }
    }
    val bulunan = sayac.digest().joinToString("") { "%02x".format(it) }
    if (bulunan != ozet) {
        hedef.delete()
        throw IOException(Dil.m(b, "İnen dosya bozuk; yeniden dene", "The downloaded file is damaged; try again"))
    }
}

/** Okunan bayt sayısını bildirir (açılışın yüzdesi için). */
class Sayan(g: InputStream, private val haber: (Long) -> Unit) : FilterInputStream(g) {
    private var n = 0L
    override fun read(): Int = super.read().also { if (it >= 0) ekle(1) }
    override fun read(b: ByteArray, yer: Int, boy: Int): Int = super.read(b, yer, boy).also { if (it > 0) ekle(it) }
    private fun ekle(k: Int) { n += k; haber(n) }
}
