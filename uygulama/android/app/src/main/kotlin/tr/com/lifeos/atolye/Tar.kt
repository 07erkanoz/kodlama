package tr.com.lifeos.atolye

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.FileTime
import java.nio.file.attribute.PosixFilePermission

/**
 * Linux'un arşivini (tar) açar. Android'in kendi `tar`ı xz bilmez ve sabit bağlantıda durur, bu yüzden elle okunur.
 * Yalnız Java kitaplığı kullanır: bilgisayarda da denenebilir.
 */
object Tar {
    private const val BLOK = 512

    /** [giris]'i [hedef]'e açar. [kirp] baştaki klasör sayısıdır. Yazılan dosya sayısını döndürür. */
    fun ac(giris: InputStream, hedef: File, kirp: Int = 1, haber: (Int) -> Unit = {}): Int {
        val kok = hedef.toPath()
        Files.createDirectories(kok)
        val baslik = ByteArray(BLOK)
        val tampon = ByteArray(128 * 1024)
        // Sabit bağlantıların hedefi kendisinden sonra gelebilir; klasör izinleri içi dolduktan sonra verilir.
        val baglar = ArrayList<Pair<Path, Path>>()
        val klasorler = ArrayList<Triple<Path, Int, FileTime>>()
        var uzunAd: String? = null
        var uzunBag: String? = null
        var pax = emptyMap<String, String>()
        var adet = 0
        while (true) {
            if (!doldur(giris, baslik)) break
            if (baslik.all { it == 0.toByte() }) break
            toplamiDenetle(baslik)
            val tur = baslik[156].toInt().toChar()
            val boy = pax["size"]?.toLong() ?: sayi(baslik, 124, 12)
            when (tur) {
                'L' -> { uzunAd = metin(oku(giris, boy)); continue }
                'K' -> { uzunBag = metin(oku(giris, boy)); continue }
                'x' -> { pax = paxOku(oku(giris, boy)); continue }
                'g' -> { oku(giris, boy); continue }
            }
            val onEk = if (metin(baslik, 257, 5) == "ustar") metin(baslik, 345, 155) else ""
            val kisaAd = metin(baslik, 0, 100)
            val ad = pax["path"] ?: uzunAd ?: if (onEk.isEmpty()) kisaAd else "$onEk/$kisaAd"
            val bag = pax["linkpath"] ?: uzunBag ?: metin(baslik, 157, 100)
            // Tarihler korunur: pacman, paket listesini sunucudakinden yeni görürse yenilemez.
            val tarih = FileTime.fromMillis(((pax["mtime"]?.toDouble() ?: sayi(baslik, 136, 12).toDouble()) * 1000).toLong())
            uzunAd = null; uzunBag = null; pax = emptyMap()
            val kip = sayi(baslik, 100, 8).toInt()
            val yol = yer(kok, ad, kirp)
            if (yol == null) {
                atla(giris, boy, tampon)
                continue
            }
            when (tur) {
                '5' -> {
                    if (!Files.isDirectory(yol)) Files.createDirectories(yol)
                    klasorler += Triple(yol, kip, tarih)
                }
                '2' -> {
                    Files.createDirectories(yol.parent)
                    Files.deleteIfExists(yol)
                    Files.createSymbolicLink(yol, File(bag).toPath())
                }
                '1' -> yer(kok, bag, kirp)?.let { baglar += yol to it }
                '0', '\u0000', '7' -> {
                    Files.createDirectories(yol.parent)
                    if (Files.exists(yol, LinkOption.NOFOLLOW_LINKS)) Files.delete(yol)
                    Files.newOutputStream(yol).use { cikis ->
                        var kalan = boy
                        while (kalan > 0) {
                            val n = giris.read(tampon, 0, minOf(kalan, tampon.size.toLong()).toInt())
                            if (n < 0) throw IOException("arşiv yarım kalmış")
                            cikis.write(tampon, 0, n)
                            kalan -= n
                        }
                    }
                    atla(giris, dolgu(boy), tampon)
                    // Uygulama kendi dosyasını her zaman okuyup yazabilmeli (ör. 0000 kipli /etc/shadow).
                    Files.setPosixFilePermissions(yol, izinler(kip or 0b110_000_000))
                    Files.setLastModifiedTime(yol, tarih)
                    if (++adet % 200 == 0) haber(adet)
                    continue
                }
                else -> {} // aygıt dosyaları: Android izin vermez, /dev zaten telefonunki
            }
            if (boy > 0) atla(giris, boy + dolgu(boy), tampon)
        }
        // Android uygulamalara sabit bağlantı açtırmaz: dosya kopyalanır.
        for ((yol, kaynak) in baglar) {
            Files.createDirectories(yol.parent)
            if (Files.isSymbolicLink(kaynak)) {
                Files.deleteIfExists(yol)
                Files.createSymbolicLink(yol, Files.readSymbolicLink(kaynak))
            } else {
                Files.copy(kaynak, yol, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.COPY_ATTRIBUTES)
            }
            adet++
        }
        for ((yol, kip, tarih) in klasorler.asReversed()) {
            Files.setPosixFilePermissions(yol, izinler(kip or 0b111_000_000))
            Files.setLastModifiedTime(yol, tarih)
        }
        haber(adet)
        return adet
    }

    /** Arşivdeki ad kökün dışına çıkamaz. null: atlanacak (kırpılan üst klasör). */
    private fun yer(kok: Path, ad: String, kirp: Int): Path? {
        val parcalar = ad.split('/').filter { it.isNotEmpty() && it != "." }
        if (".." in parcalar) throw IOException("arşivde geçersiz yol: $ad")
        val kalan = parcalar.drop(kirp)
        if (kalan.isEmpty()) return null
        return kalan.fold(kok) { y, p -> y.resolve(p) }
    }

    private fun toplamiDenetle(b: ByteArray) {
        var toplam = 0
        for (i in b.indices) toplam += if (i in 148..155) 32 else b[i].toInt() and 0xff
        if (toplam.toLong() != sayi(b, 148, 8)) throw IOException("arşiv bozuk")
    }

    private fun sayi(b: ByteArray, yer: Int, boy: Int): Long {
        if (b[yer].toInt() and 0x80 != 0) { // GNU: 8 GB'tan büyük değerler ikilik yazılır
            var s = (b[yer].toInt() and 0x7f).toLong()
            for (i in 1 until boy) s = (s shl 8) or (b[yer + i].toLong() and 0xff)
            return s
        }
        return metin(b, yer, boy).trim().ifEmpty { "0" }.toLong(8)
    }

    private fun metin(b: ByteArray, yer: Int = 0, boy: Int = b.size): String {
        var son = yer
        while (son < yer + boy && b[son] != 0.toByte()) son++
        return String(b, yer, son - yer, Charsets.UTF_8)
    }

    private fun paxOku(b: ByteArray): Map<String, String> {
        val out = HashMap<String, String>()
        var i = 0
        while (i < b.size && b[i] != 0.toByte()) {
            var j = i
            while (b[j] != ' '.code.toByte()) j++
            val boy = String(b, i, j - i, Charsets.US_ASCII).toInt()
            val satir = String(b, j + 1, i + boy - j - 2, Charsets.UTF_8)
            out[satir.substringBefore('=')] = satir.substringAfter('=')
            i += boy
        }
        return out
    }

    private fun oku(g: InputStream, boy: Long): ByteArray {
        if (boy > 1 shl 20) throw IOException("arşiv bozuk")
        val b = ByteArray((boy + dolgu(boy)).toInt())
        if (!doldur(g, b) && b.isNotEmpty()) throw IOException("arşiv yarım kalmış")
        return b.copyOf(boy.toInt())
    }

    private fun dolgu(boy: Long) = (BLOK - boy % BLOK) % BLOK

    private fun doldur(g: InputStream, b: ByteArray): Boolean {
        var n = 0
        while (n < b.size) {
            val k = g.read(b, n, b.size - n)
            if (k < 0) {
                if (n == 0) return false
                throw IOException("arşiv yarım kalmış")
            }
            n += k
        }
        return true
    }

    private fun atla(g: InputStream, boy: Long, tampon: ByteArray) {
        var kalan = boy
        while (kalan > 0) {
            val n = g.read(tampon, 0, minOf(kalan, tampon.size.toLong()).toInt())
            if (n < 0) throw IOException("arşiv yarım kalmış")
            kalan -= n
        }
    }

    private val SIRA = listOf(
        PosixFilePermission.OTHERS_EXECUTE, PosixFilePermission.OTHERS_WRITE, PosixFilePermission.OTHERS_READ,
        PosixFilePermission.GROUP_EXECUTE, PosixFilePermission.GROUP_WRITE, PosixFilePermission.GROUP_READ,
        PosixFilePermission.OWNER_EXECUTE, PosixFilePermission.OWNER_WRITE, PosixFilePermission.OWNER_READ,
    )

    private fun izinler(kip: Int) = SIRA.filterIndexedTo(HashSet()) { i, _ -> kip shr i and 1 == 1 }
}
