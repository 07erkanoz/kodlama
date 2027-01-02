package tr.com.lifeos.atolye

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import android.provider.Settings
import androidx.annotation.RequiresApi
import org.tukaani.xz.XZInputStream
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.Executors

/**
 * Bu cihazdaki Linux'un kurulumu, köprüsü, güncellemesi ve yedeği. Sürece bağlıdır: ekran kapansa da iş sürer (Dart,
 * iş varken [AtolyeServisi]ni açık tutar). Uygulama kurulumun ortasında kapatılırsa sonraki açılışta kaldığı yerden sürer.
 */
@RequiresApi(Build.VERSION_CODES.Q)
class YerelLinux(private val b: Context, val linux: Linux, private val haber: () -> Unit) {
    private val sira = Executors.newSingleThreadExecutor { Thread(it, "atolye-linux").apply { isDaemon = true } }
    private val kayit = b.getSharedPreferences("yerel_linux", Context.MODE_PRIVATE)
    private val yedekler = Yedek(b, linux, kayit)
    private val kopruGunlugu = File(b.filesDir, "kopru.log")

    /** Şu an yapılan: kurulum, tasima, guncelleme, yedek, geri, silme; yoksa null. */
    @Volatile private var is_: String? = null
    @Volatile private var adim: String? = null // linux, paket, termux, kopru, arac
    @Volatile private var ayrinti: String? = null
    @Volatile private var oran = 0.0
    @Volatile private var hata: String? = null
    @Volatile private var hataIsi: String? = null
    @Volatile private var hataAdimi: String? = null
    @Volatile private var kopru = "kapali" // kapali, aciliyor, acik
    @Volatile private var calisan = false // köprüde bir ajan iş yapıyor
    @Volatile private var kurulanAlan: String? = null
    @Volatile private var gelenler: List<String>? = null // son geri yüklemede gelen projeler
    @Volatile private var guncellendi: Boolean? = null
    @Volatile private var tasiniyor = false
    @Volatile private var tasimaHatasi: String? = null
    @Volatile private var gelenSohbet = 0
    @Volatile private var okunamayan: List<String> = emptyList()
    private val gunluk = ArrayDeque<String>()

    // Köprüyü yeniden başlatabilmek için; Dart her açılışta verir, diske yazılmaz.
    @Volatile private var anahtar: String? = null
    @Volatile private var istenen = false

    init {
        // Kaldırma yarıda kesilmiş (yedek alınmıştı): biter
        if (kayit.getBoolean("siliniyor", false)) {
            is_ = "silme"
            sira.execute { runCatching { silmeyiBitir() }; is_ = null; haber() }
        }
    }

    private val cihaz = cihazAdi(b)

    fun durum(): Map<String, Any?> = mapOf(
        "cihaz" to cihaz,
        "destek" to linux.programVar, "kurulu" to linux.hazir, "yarim" to (kayit.contains("alanlar") && !kayit.getBoolean("siliniyor", false) && (!linux.hazir || tasima() == "bekliyor" || kalanAlanlar().isNotEmpty())),
        "tasima" to tasima(), "tasimaHatasi" to tasimaHatasi, "gelenSohbet" to gelenSohbet, "okunamayan" to okunamayan,
        "tasimaEksik" to kayit.getString("tasimaEksik", "")!!.split('\n').filter { it.isNotEmpty() },
        "sunucuAdlari" to kayit.getString("sunucuAdlari", null)?.let { s -> JSONObject(s).let { j -> j.keys().asSequence().associateWith { j.getString(it) } } },
        "is" to is_, "adim" to adim, "ayrinti" to ayrinti, "oran" to oran, "hata" to hata, "hataIsi" to hataIsi,
        "hataAdimi" to hataAdimi, "alanlar" to alanlar(), "kuruluAlanlar" to kuruluAlanlar().filter { it.isNotEmpty() }, "kurulanAlan" to kurulanAlan, "kopru" to kopru, "port" to kayit.getInt("port", 0),
        "calisan" to calisan, "ekran" to kayit.getBoolean("ekran", true), "gunluk" to son(),
        "yedek" to kayit.getBoolean("yedek", false), "sonYedek" to kayit.getLong("yedekZamani", 0),
        "sonYedekBoyu" to kayit.getLong("yedekBoyu", 0), "yedekHatasi" to kayit.getString("yedekHatasi", null),
        "gelenler" to gelenler, "guncellendi" to guncellendi, "denetim" to kayit.getLong("denetim", 0),
        "bos" to runCatching { StatFs(b.filesDir.path).availableBytes }.getOrDefault(0L),
    )

    /** Termux'takiler: istenmedi (boş), bekliyor, oldu ya da hata. */
    private fun tasima() = kayit.getString("tasima", "")!!
    private fun alanlar() = kayit.getString("alanlar", "")!!.split(' ').filter { it.isNotEmpty() }
    private fun kuruluAlanlar() = kayit.getString("kuruluAlanlar", "")!!.split(' ').toSet()
    private fun kalanAlanlar() = alanlar().filter { it !in kuruluAlanlar() }
    private fun son() = synchronized(gunluk) { gunluk.takeLast(40).joinToString("\n") }
    private fun yaz(satir: String) {
        val temiz = satir.replace(RENK, "").trimEnd().substringAfterLast('\r')
        if (temiz.isEmpty()) return
        synchronized(gunluk) {
            gunluk += temiz
            while (gunluk.size > 400) gunluk.removeFirst()
        }
    }

    private fun m(tr: String, en: String) = Dil.m(b, tr, en)
    private fun mesgul() = m("Terminalde bir paket işlemi sürüyor; bitince yeniden dene", "A package operation is running in the terminal; try again when it is done")

    // --- sıra: aynı anda tek iş

    private fun yap(ne: String, is_: () -> Unit) {
        sira.execute {
            this.is_ = ne
            hata = null
            hataIsi = null
            hataAdimi = null
            adim = null
            ayrinti = null
            oran = 0.0
            kilidiGuncelle()
            haber()
            try {
                is_()
            } catch (e: Exception) {
                hata = e.message ?: e.toString()
                hataIsi = ne
                hataAdimi = adim
                yaz("! $hata")
                e.cause?.let { yaz("  $it") }
            } finally {
                this.is_ = null
                adim = null
                ayrinti = null
                kilidiGuncelle()
                haber()
            }
        }
    }

    private fun adim(ne: String, oran: Double, ayrinti: String? = null) {
        adim = ne
        this.oran = oran
        this.ayrinti = ayrinti
        haber()
    }

    // --- kurulum

    /** İstek, çalışma yeri buraya geçmeden diske yazılır: arada kapanırsa Termux'takiler unutulmasın. */
    fun hazirlan(alanlar: List<String>, termuxtan: Boolean) {
        if (is_ != null) return
        val e = kayit.edit().putString("alanlar", alanlar.filter { ALAN.matches(it) }.joinToString(" "))
        if (termuxtan) e.putString("tasima", "bekliyor")
        if (!e.commit()) throw IOException(m("Yazılamadı: telefonda yer var mı?", "Could not save: is there free space?"))
    }

    /** [termuxtan]: Termux'taki Atölye'nin projeleri, sohbetleri ve girişleri de gelsin. */
    fun kur(anahtar: String, alanlar: List<String>, termuxtan: Boolean = false) {
        if (is_ != null) return
        this.anahtar = anahtar
        if (termuxtan) kayit.edit().putString("tasima", "bekliyor").apply()
        fun sec() = kayit.edit().putString("alanlar", alanlar.filter { ALAN.matches(it) }.joinToString(" ")).apply()
        sec()
        yap("kurulum") {
            if (kayit.getBoolean("siliniyor", false)) { // açılışta bitirilemeyen kaldırma: üstüne kurulmaz
                silmeyiBitir()
                sec()
            }
            if (!linux.hazir) {
                if (!linux.acildi) {
                    adim("linux", 0.0)
                    linux.destekle()
                    // İnen arşiv zaten yer tutuyorsa o kadarı istenmez
                    val gerek = (4L shl 30) - linux.arsiv.length()
                    if (StatFs(b.filesDir.path).availableBytes < gerek) {
                        throw IOException(m("Yer yok: 4 GB boş yer gerekir", "Not enough space: 4 GB free is needed"))
                    }
                    indir(b, linux.arsiv, Arsiv.ADRES, Arsiv.BOY, Arsiv.OZET) {
                        adim("linux", .25 * it / Arsiv.BOY, "${it shr 20} / ${Arsiv.BOY shr 20} MB")
                    }
                    ac()
                }
                adim("paket", .40)
                betikleriKoy()
                paketler(.40, .45)
                linux.hazir = true
            }
            if (tasima() == "bekliyor") {
                adim("termux", .85)
                try { tasi() } catch (_: IOException) {} // nedeni kendi satırında yazar; kurulum sürer
            }
            adim("kopru", .88)
            kopruyuAc()
            araclar()
            oran = 1.0
        }
    }

    // --- Termux'taki Atölye'den geçiş

    fun termuxtan() {
        if (is_ != null) return
        yap("tasima") {
            if (!linux.hazir) throw IOException(m("Bu cihazda Linux kurulu değil", "Linux is not installed on this device"))
            tasi()
        }
    }

    /** İki betik arasında, yalnız bu cihazın içinden geçen bir bağlantıyla; Termux'takiler olduğu gibi kalır. */
    private fun tasi() {
        tasiniyor = true
        tasimaHatasi = null
        val projeler = mutableListOf<String>()
        val eksik = mutableListOf<String>()
        try {
            bostaOlmali()
            betikleriKoy()
            val gizli = ByteArray(16).also { SecureRandom().nextBytes(it) }.joinToString("") { "%02x".format(it) }
            val betik = b.assets.open("yerel/termuxtan_gonder.sh").use { it.readBytes().decodeToString() }
            val p = linux.komut("exec python3 /opt/atolye/termuxtan.py")
            val yazilan = p.outputStream.writer()
            var neden: Exception? = null
            var sohbet = 0
            try {
                yazilan.write("$gizli\n")
                yazilan.flush()
                p.inputStream.bufferedReader().forEachLine { s ->
                    val v = s.substringAfter(' ', "")
                    when {
                        s.startsWith("@@kapi ") -> try {
                            termuxtaCalistir(b, "$TERMUX/usr/bin/bash", listOf("-c", betik, "termuxtan", v, gizli), klasor = "$TERMUX/home")
                        } catch (e: Exception) {
                            neden = e
                            p.destroy()
                        }
                        s.startsWith("@@mb ") -> { ayrinti = "$v MB"; haber() }
                        // Dosyaları yerine koyarken köprü kayıtlarını yazmasın
                        s == "@@geldi" -> {
                            synchronized(acma) {
                                kapaliDursun = true
                                eskisiniKapat()
                                kopru = "kapali"
                            }
                            yazilan.write("\n")
                            yazilan.flush()
                        }
                        s.startsWith("@@proje ") -> projeler += v
                        s.startsWith("@@sunucular ") -> kayit.edit().putString("sunucuAdlari", v).apply()
                        s.startsWith("@@eksik ") -> eksik += v
                        s.startsWith("@@sohbet ") -> sohbet = v.toIntOrNull() ?: 0
                        else -> yaz(s)
                    }
                }
            } finally {
                runCatching { yazilan.close() }
            }
            val kod = p.waitFor()
            neden?.let { throw IOException(m("Termux'a ulaşılamadı; Atölye ekrandayken yeniden dene", "Could not reach Termux; try again while Atölye is on screen"), it) }
            when (kod) {
                0 -> {}
                3 -> throw IOException(m("Termux yanıt vermedi; Termux'u bir kez açıp yeniden dene", "Termux did not respond; open Termux once and try again"))
                5 -> throw IOException(m("Termux'takiler için boş yer yetmiyor", "Not enough free space for the files in Termux"))
                6 -> throw IOException(m("Termux'ta bir ajan çalışıyor; işi bitince yeniden dene", "An agent is working in Termux; try again when it is done"))
                else -> throw IOException(m("Termux'takiler gelmedi; yeniden dene", "The files in Termux did not arrive; try again") + " ($kod)")
            }
            gelenler = projeler
            gelenSohbet = sohbet
            okunamayan = eksik
            kayit.edit().putString("tasima", "oldu").putString("tasimaEksik", eksik.joinToString("\n")).apply()
        } catch (e: Exception) {
            tasimaHatasi = e.message
            kayit.edit().putString("tasima", "hata").apply()
            throw e as? IOException ?: IOException(e)
        } finally {
            tasiniyor = false
            kapaliDursun = false
            if (istenen && kopru == "kapali") kopruyuAc(yalnizIstenen = true)
        }
    }

    private fun ac() {
        adim("linux", .25, "%0")
        sil(linux.yarim)
        try {
            val boy = linux.arsiv.length()
            var son = 0L
            linux.arsiv.inputStream().buffered(1 shl 18).let { g ->
                Sayan(g) { n ->
                    if (n - son > 1 shl 21) {
                        son = n
                        adim("linux", .25 + .15 * n / boy, "%${n * 100 / boy}")
                    }
                }
            }.use { g -> XZInputStream(g).use { Tar.ac(it, linux.yarim) } }
        } catch (e: IOException) {
            linux.arsiv.delete()
            throw e
        }
        linux.hazirla(linux.yarim)
        if (!linux.yarim.renameTo(linux.kok)) throw IOException("rename")
        linux.arsiv.delete()
    }

    private fun sil(k: File) {
        if (k.exists()) ProcessBuilder("/system/bin/rm", "-rf", k.path).start().waitFor()
    }

    private fun betikleriKoy() {
        for (ad in listOf("kur.sh", "arac.sh", "kopru.sh", "yedek.sh", "termuxtan.py")) linux.koy("yerel/$ad", "opt/atolye/$ad")
        linux.koy("yerel/telefon_rehberi.md", "opt/atolye/telefon_rehberi.md")
        linux.koy("flutter_assets/assets/kurulum/atolye_kopru.py", "opt/atolye/atolye_kopru.py")
        // Git'in sabit bağlantıları Android'de taklit edilir ve çok yavaştır; kullanıcının kendi ayarı varsa kalır
        if (!File(linux.kok, "etc/gitconfig").exists()) linux.koy("yerel/gitconfig", "etc/gitconfig")
    }

    /** kur.sh: paketler ve kullanıcı. Yeni paket geldiyse true. */
    private fun paketler(bas: Double, pay: Double): Boolean {
        var degisti = false
        var yer = ""
        var toplam = 0
        var inen = 0
        val kod = izle(linux.komut("exec /opt/atolye/kur.sh", root = true)) { s ->
            when {
                s.startsWith("@@") -> {
                    yer = s.drop(2).substringBefore(' ')
                    if (yer == "degisti") degisti = true
                }
                else -> {
                    PAKET_SAYISI.find(s)?.let { toplam = it.groupValues[1].toInt(); inen = 0 }
                    if (toplam > 0 && s.trimEnd().endsWith("downloading...")) {
                        inen++
                        adim("paket", bas + pay * .5 * minOf(1.0, inen.toDouble() / toplam), "$inen / $toplam")
                    }
                    PAKET_SIRASI.find(s)?.let {
                        val (i, n) = it.destructured
                        if (n.toInt() == toplam) adim("paket", bas + pay * (.5 + .5 * i.toInt() / toplam), "$i / $n")
                    }
                }
            }
        }
        if (kod != 0) {
            throw IOException(
                if (yer == "mesgul") mesgul()
                // İnternet yalnız paketler inerken suçlanır
                else if (yer == "paket") m("Paketler inemedi; internet bağlantısına bak", "Packages could not be downloaded; check the internet connection")
                else m("Kurulum tamamlanamadı ($yer, $kod)", "Setup did not finish ($yer, $kod)"))
        }
        return degisti
    }

    /** Seçilen geliştirme araçları, biri bitince öteki; kurulan yeniden denenmez. */
    private fun araclar() {
        val kalan = kalanAlanlar()
        if (kalan.isEmpty()) return
        adim("arac", .9)
        var sira = 0
        val yok = mutableListOf<String>()
        var mesgul = false
        try {
            val kod = izle(linux.komut("exec /opt/atolye/arac.sh ${kalan.joinToString(" ")}", root = true)) { s ->
                val ad = s.substringAfter(' ', "")
                when {
                    s.startsWith("@@arac ") -> { kurulanAlan = ad; adim("arac", .9 + .1 * sira++ / kalan.size) }
                    s.startsWith("@@oldu ") -> {
                        kayit.edit().putString("kuruluAlanlar", (kuruluAlanlar() + ad).joinToString(" ").trim()).apply()
                        haber()
                    }
                    s.startsWith("@@yok ") -> yok += ad
                    s == "@@mesgul" -> mesgul = true
                    else -> PAKET_SIRASI.find(s)?.let {
                        adim("arac", .9 + .1 * (sira - 1) / kalan.size, "${it.groupValues[1]} / ${it.groupValues[2]}")
                    }
                }
            }
            // Depoda olmayan, her açılışta yeniden denenmesin
            if (yok.isNotEmpty()) kayit.edit().putString("alanlar", alanlar().filter { it !in yok }.joinToString(" ")).apply()
            if (mesgul) throw IOException(mesgul())
            if (kod != 0) throw IOException(m("Araçların hepsi kurulamadı; internet bağlantısına bak", "Not all tools could be installed; check the internet connection"))
            if (yok.isNotEmpty()) throw IOException(m("Şu an depoda yok: ", "Not available right now: ") + yok.joinToString(", "))
        } finally {
            kurulanAlan = null
        }
    }

    private fun izle(p: Process, satir: (String) -> Unit): Int {
        p.outputStream.close()
        p.inputStream.bufferedReader().forEachLine {
            satir(it)
            if (!it.startsWith("@@") && !it.trimEnd().endsWith("downloading...")) yaz(it)
        }
        return p.waitFor()
    }

    // --- köprü

    /** Köprüyü açar (açıksa dokunmaz) ve portunu döndürür; hazır olana kadar bekler. */
    fun baslat(anahtar: String): Int {
        this.anahtar = anahtar
        if (!linux.hazir) throw IOException(m("Bu cihazda Linux kurulu değil", "Linux is not installed on this device"))
        kopruyuAc()
        yedekGerekirse()
        return kayit.getInt("port", 0)
    }

    private val acma = Any()

    /** Sohbet listesi dışarıdan yazılırken köprü açılırsa eskisini üstüne yazar. */
    @Volatile private var kapaliDursun = false

    /** [yalnizIstenen]: bekçi ve güncelleme, kullanıcının o arada durdurduğu köprüyü açmasın. */
    private fun kopruyuAc(yalnizIstenen: Boolean = false, silmede: Boolean = false): Unit = synchronized(acma) {
        val a = anahtar ?: return
        if (yalnizIstenen && !istenen) return
        if (is_ == "silme" && !silmede) throw IOException(m("Linux kaldırılıyor", "Linux is being removed"))
        istenen = true
        if (no() != null && kayit.getString("ozet", null) == ozet(a) && saglikli(kayit.getInt("port", 0))) {
            kopru = "acik"
            bekciBaslat()
            haber()
            return
        }
        if (kapaliDursun) return // dosyalar yerine konuyor; bitince açılır
        kopru = "aciliyor"
        haber()
        eskisiniKapat()
        betikleriKoy()
        val port = bosPort()
        kayit.edit().putInt("port", port).putString("ozet", ozet(a)).apply()
        if (kopruGunlugu.length() > 1 shl 20) kopruGunlugu.delete()
        val p = linux.komut("exec /opt/atolye/kopru.sh", ek = mapOf(
            "ATOLYE_PORT" to "$port", "ATOLYE_ANAHTAR" to a, "ATOLYE_TELEFON" to "1", "ATOLYE_CIHAZ_ADI" to cihaz,
            "ATOLYE_TS_DIZIN" to Linux.TS, "ATOLYE_ISARET" to "/tmp/atolye-calisiyor",
        )) {
            // Uygulama yeniden başlasa da köprünün yazdığı yer kapanmasın
            redirectOutput(ProcessBuilder.Redirect.appendTo(kopruGunlugu))
        }
        p.outputStream.close()
        val son = System.currentTimeMillis() + 60_000
        while (p.isAlive && System.currentTimeMillis() < son) {
            if (no() != null && saglikli(port)) {
                kopru = "acik"
                bekciBaslat()
                haber()
                return
            }
            Thread.sleep(250)
        }
        kopru = "kapali"
        istenen = false
        if (p.isAlive) p.destroy()
        val neden = runCatching { kopruGunlugu.readLines().lastOrNull { it.isNotBlank() }?.take(200) }.getOrNull()
        haber()
        throw IOException(m("Köprü açılamadı", "The bridge could not start") + if (neden == null) "" else " ($neden)")
    }

    fun durdur() {
        istenen = false
        Uyandirma.kur(b, 0)
        synchronized(acma) {
            eskisiniKapat()
            kopru = "kapali"
        }
        calisiyor(false)
        haber()
    }

    /** Ajan çalışıyor mu; değiştiyse true. Durdurulan köprü için kilit yeniden alınmaz. */
    private fun calisiyor(v: Boolean): Boolean = synchronized(kilit) {
        val c = v && istenen
        if (c == calisan) return false
        calisan = c
        kilidiGuncelle()
        return true
    }

    @Volatile private var bekci: Thread? = null
    @Volatile private var dusme = 0

    /** Köprü düştüyse yeniden açar, ajan çalışırken işlemciyi uyanık tutar. */
    private fun bekciBaslat() {
        // Her açılışın kendi bekçisi vardır; öncekiler kendiliğinden biter
        val t = Thread({
            val ben = Thread.currentThread()
            val dogdu = System.currentTimeMillis()
            val sonraki = File(linux.kok, "tmp/atolye-sonraki")
            var okunan = -1L
            var tur = 0
            while (true) {
                Thread.sleep(2000)
                if (!istenen || bekci !== ben) break
                if (is_ == "silme" || is_ == "guncelleme" || tasiniyor) continue
                // Köprü sıradaki zamanlı işinin saatini yazar
                sonraki.lastModified().let { z ->
                    if (z != okunan) {
                        okunan = z
                        Uyandirma.kur(b, runCatching { sonraki.readText().trim().toLong() }.getOrDefault(0))
                    }
                }
                if (++tur % 900 == 0) yedekGerekirse() // boşta günlerce açık kalabilir
                val canli = no() != null
                if (calisiyor(canli && File(linux.kok, "tmp/atolye-calisiyor").exists())) {
                    haber()
                    if (!calisan) yedekGerekirse()
                }
                if (canli) continue
                kopru = "kapali"
                haber()
                // Açılır açılmaz düşüyorsa üç kez, gittikçe seyrek denenir
                if (System.currentTimeMillis() - dogdu >= 60_000) dusme = 0
                if (dusme < 3) {
                    if (dusme++ > 0) Thread.sleep(10_000L * dusme)
                    try { kopruyuAc(yalnizIstenen = true) } catch (e: IOException) { hata = e.message; hataIsi = "kopru"; haber() }
                }
                break
            }
        }, "atolye-bekci").apply { isDaemon = true }
        bekci = t
        t.start()
    }

    /** Çalışan köprünün süreç numarası. */
    private fun no(): Int? {
        val n = try { File(linux.kok, "tmp/atolye-kopru.pid").readText().trim().toInt() } catch (_: Exception) { return null }
        // Numara başka bir sürece geçmiş olabilir: gerçekten köprü mü? (kopru.sh birazdan köprüye dönüşür)
        return try {
            n.takeIf { "atolye_kopru.py" in File("/proc/$n/cmdline").readText() }
        } catch (_: IOException) { null }
    }

    /** Köprüye düzgün kapanma isteği gönderir (kayıtlarını yazsın); önceki uygulamadan kalan varsa o da kapanır. */
    private fun eskisiniKapat() {
        no()?.let { n ->
            android.os.Process.sendSignal(n, 15)
            // Köprü bağlantıları 10, ajanları ve terminalleri 12 sn'ye kadar bekleyebilir
            val son = System.currentTimeMillis() + 25_000
            while (no() != null && System.currentTimeMillis() < son) Thread.sleep(100)
            if (no() != null) android.os.Process.killProcess(n)
        }
        File(linux.kok, "tmp/atolye-kopru.pid").delete()
        File(linux.kok, "tmp/atolye-calisiyor").delete()
    }

    private val yerel = InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1))

    /** Hep aynı port; başka bir uygulama (ör. Termux'taki köprü) kullanıyorsa sıradaki boş olan. */
    private fun bosPort(): Int = (listOf(kayit.getInt("port", 0)) + (8775..8799)).filter { it > 0 }.firstOrNull { p ->
        try { ServerSocket().use { it.reuseAddress = true; it.bind(InetSocketAddress(yerel, p)) }; true } catch (_: IOException) { false }
    } ?: ServerSocket(0, 1, yerel).use { it.localPort }

    private fun saglikli(port: Int): Boolean = try {
        Socket().use { s ->
            s.connect(InetSocketAddress(yerel, port), 1000)
            s.soTimeout = 2000
            s.getOutputStream().write("GET /saglik HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n".toByteArray())
            " 200 " in s.getInputStream().bufferedReader().readLine().orEmpty()
        }
    } catch (_: Exception) {
        false
    }

    private fun ozet(a: String) =
        MessageDigest.getInstance("SHA-256").digest("$a|$cihaz".toByteArray()).joinToString("") { "%02x".format(it) }

    // --- ekran kapalıyken sürsün

    private val kilit = b.getSystemService(PowerManager::class.java)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "atolye:linux").apply { setReferenceCounted(false) }

    private fun kilidiGuncelle() = synchronized(kilit) {
        if (is_ != null || calisan && kayit.getBoolean("ekran", true)) kilit.acquire(12 * 60 * 60 * 1000L)
        else if (kilit.isHeld) kilit.release()
    }

    fun ayar(ad: String, acik: Boolean) {
        if (ad != "ekran" && ad != "yedek") return
        kayit.edit().putBoolean(ad, acik).apply()
        kilidiGuncelle()
        haber()
        if (ad == "yedek" && acik) yedekGerekirse()
    }

    // --- güncelleme

    private fun bostaOlmali() {
        if (calisan) throw IOException(m("Bir ajan çalışıyor; işi bitince yeniden dene", "An agent is working; try again when it is done"))
    }

    /** Linux'un paketlerini günceller; değişen varsa köprü yenileriyle yeniden açılır. [once]: Tailscale. */
    fun guncelle(once: () -> Boolean) {
        if (is_ != null) return
        yap("guncelleme") {
            bostaOlmali()
            guncellendi = null
            adim("paket", 0.0)
            betikleriKoy()
            val ts = once()
            val p = paketler(0.0, 1.0)
            if (p || ts) {
                val acikti = istenen
                if (p && acikti) synchronized(acma) { // o arada açılmakta olan yarıda kapatılmasın
                    eskisiniKapat()
                    kopruyuAc(yalnizIstenen = true)
                }
            }
            guncellendi = p || ts
            kayit.edit().putLong("denetim", System.currentTimeMillis()).apply()
        }
    }

    // --- yedek

    /** Günde bir, son yedekten beri değişen varsa ve ajan çalışmıyorsa. */
    private fun yedekGerekirse() {
        if (!linux.hazir || calisan || is_ != null || !kayit.getBoolean("yedek", false)) return
        val son = maxOf(kayit.getLong("yedekZamani", 0), kayit.getLong("yedekDenemesi", 0))
        if (System.currentTimeMillis() - son < 24 * 60 * 60 * 1000L) return
        kayit.edit().putLong("yedekDenemesi", System.currentTimeMillis()).apply()
        sira.execute { if (runCatching { yedekler.degisti() }.getOrDefault(false)) yap("yedek") { yedekle() } }
    }

    private fun yedekle(tam: Boolean = false) {
        betikleriKoy()
        try {
            yedekler.al(tam) { ayrinti = "${it shr 20} MB"; haber() }
            kayit.edit().remove("yedekHatasi").apply()
        } catch (e: Exception) {
            kayit.edit().putString("yedekHatasi", e.message ?: e.toString()).apply()
            throw e
        }
    }

    fun simdiYedekle() { if (is_ == null) yap("yedek") { yedekle() } }

    fun geriYukle(adres: Uri) {
        if (is_ != null) return
        gelenler = null
        yap("geri") {
            bostaOlmali()
            tasiniyor = true // sohbet listesi yazılırken köprü kapalı olmalı
            try {
                synchronized(acma) {
                    kapaliDursun = true
                    eskisiniKapat()
                    kopru = "kapali"
                }
                betikleriKoy()
                gelenler = yedekler.geri(adres, m("yedek", "backup"))
                gelenSohbet = yedekler.gelenSohbet
                okunamayan = yedekler.eksik
            } finally {
                tasiniyor = false
                kapaliDursun = false
                if (istenen) kopruyuAc(yalnizIstenen = true)
            }
        }
    }

    // --- depolama

    fun boyutlar(): Map<String, Long> {
        val ev = File(linux.kok, "home/${Linux.KULLANICI}")
        val projeler = boy(File(ev, "projeler"))
        val evBoyu = boy(ev)
        return mapOf("projeler" to projeler, "ajanlar" to maxOf(0, evBoyu - projeler), "linux" to maxOf(0, boy(linux.kok) - evBoyu))
    }

    private fun boy(k: File): Long {
        if (!k.exists()) return 0
        val p = ProcessBuilder("/system/bin/du", "-sk", k.path).redirectError(File("/dev/null")).start()
        val s = p.inputStream.bufferedReader().readText()
        p.waitFor()
        return (s.trim().split(Regex("\\s+")).firstOrNull()?.toLongOrNull() ?: 0) * 1024
    }

    /** Önce projeler yedeklenir; yedeklenemezse hiçbir şey silinmez. */
    fun kaldir() {
        if (is_ != null) return
        yap("silme") {
            bostaOlmali()
            betikleriKoy()
            // Yedeklenirken hiçbir şey yazılmasın: köprü, terminaller ve ajanlar önce kapanır
            val acikti = istenen
            durdur()
            try {
                hepsiniKapat()
                if (linux.hazir && yedekler.varMi()) yedekle(tam = true)
            } catch (e: Exception) {
                if (acikti) runCatching { kopruyuAc(silmede = true) }
                throw e
            }
            // Uygulama silerken kapanırsa yarım Linux'un üstüne kurulmasın
            kayit.edit().putBoolean("siliniyor", true).commit()
            silmeyiBitir()
        }
    }

    /** Zamanı gelen iş için telefon uyandı: köprü düşmüşse açılır. */
    fun uyandi() {
        if (linux.hazir && anahtar != null) sira.execute { runCatching { if (linux.hazir) kopruyuAc() } }
    }

    private fun silmeyiBitir() {
        hepsiniKapat()
        linux.sil()
        Uyandirma.kur(b, 0)
        kayit.edit().remove("tasima").remove("tasimaEksik").remove("sunucuAdlari").remove("alanlar").remove("kuruluAlanlar").remove("port").remove("ozet").remove("siliniyor").apply()
    }

    /** Linux'ta çalışan her şey (proot kapanınca içindekiler de kapanır). */
    private fun hepsiniKapat() {
        val son = System.currentTimeMillis() + 5000
        while (true) {
            val l = Linux.surecler { linux.kok.path in it }
            if (l.isEmpty()) return
            if (System.currentTimeMillis() > son) throw IOException(m("Linux kapatılamadı", "Linux could not be stopped"))
            l.forEach { android.os.Process.killProcess(it) }
            Thread.sleep(100)
        }
    }

    /** "Atölye'den çık": köprü kayıtlarını yazıp kapansın. */
    fun cikiliyor() {
        istenen = false
        if (kopru != "kapali") eskisiniKapat()
    }

    private companion object {
        const val TERMUX = "/data/data/com.termux/files"
        val RENK = Regex("\u001b\\[[0-9;?]*[A-Za-z]")
        val ALAN = Regex("web|python|java|go|rust|php|c|veri|medya|belge")
        val PAKET_SAYISI = Regex("^Packages? \\((\\d+)\\)")
        val PAKET_SIRASI = Regex("^\\(\\s*(\\d+)/(\\d+)\\) (?:installing|upgrading|reinstalling) ")
    }
}

/** Kullanıcının telefona verdiği ad ("Galaxy Z Fold8"), yoksa modeli. */
fun cihazAdi(b: Context): String = runCatching { Settings.Global.getString(b.contentResolver, Settings.Global.DEVICE_NAME) }.getOrNull()
    ?.trim()?.take(60)?.ifEmpty { null } ?: Build.MODEL
