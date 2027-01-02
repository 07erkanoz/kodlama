package tr.com.lifeos.atolye

import android.content.Context
import android.net.ConnectivityManager
import android.os.Build
import androidx.annotation.RequiresApi
import java.io.File
import java.io.IOException
import java.util.TimeZone

/**
 * Uygulamanın içindeki Linux: nerede durur, içinde bir komut nasıl çalıştırılır. Root gerekmez; dosya yollarını ve
 * kimlikleri çeviren program proot-rs'dir (kaynağı ve lisansı depoda: proot/).
 */
@RequiresApi(Build.VERSION_CODES.Q)
class Linux(private val b: Context) {
    // Sabit bağlantıların yerine geçen bağlar tam yolu taşır: yol hep aynı yazılmalı (/data/user/0 değil /data/data).
    private val dosyalar: File = b.filesDir.canonicalFile
    val kok = File(dosyalar, "linux")
    val yarim = File(dosyalar, "linux.yarim")
    val arsiv = File(dosyalar, "arch.tar.xz")
    private val gecici = File(dosyalar, "gecici")
    private val programlar = File(b.applicationInfo.nativeLibraryDir)
    private val hazirIsareti = File(dosyalar, "linux.hazir")

    /** Atölye'nin Tailscale'i; Linux'taki köprü aynısını kullanır. */
    val tailscale = File(dosyalar, "tailscale/kok")

    val acildi get() = kok.isDirectory
    var hazir: Boolean
        get() = acildi && hazirIsareti.exists()
        set(v) { if (v) hazirIsareti.writeText("1") else hazirIsareti.delete() }

    /** Program bu işlemci için pakette var mı (yalnız arm64). */
    val programVar get() = "arm64-v8a" in Build.SUPPORTED_64_BIT_ABIS && File(programlar, "libproot_rs.so").exists()

    private fun proot(vararg secenekler: String): ProcessBuilder {
        gecici.mkdirs()
        val p = ProcessBuilder(listOf(File(programlar, "libproot_rs.so").path) + secenekler)
        p.environment().apply {
            clear()
            put("PROOT_LOADER", File(programlar, "libproot_rs_loader.so").path)
            put("PROOT_TMP_DIR", gecici.path)
        }
        return p.redirectErrorStream(true).directory(dosyalar)
    }

    /** Linux'un kökü ve Android'in gizlediği sistem dosyalarının yerine geçenler. */
    private fun kokSecenekleri(kok: File, ev: String): List<String> = listOf("-r", kok.path, "-w", ev,
        "--bind=/dev", "--bind=/proc", "--bind=/sys",
        "--bind=${kok.path}/tmp:/dev/shm", "--bind=/dev/urandom:/dev/random",
        "--bind=/proc/self/fd:/dev/fd", "--bind=/proc/self/fd/0:/dev/stdin",
        "--bind=/proc/self/fd/1:/dev/stdout", "--bind=/proc/self/fd/2:/dev/stderr",
        "--bind=${kok.path}/sys/.bos:/sys/fs/selinux") +
        SAHTE.map { (ad, _) -> "--bind=${kok.path}/proc/.${ad.replace('/', '_')}:/proc/$ad" }

    /** Arch kurulu olmadan tek bir programı çalıştırır: [kok]'te yalnız o program ve birkaç ayar dosyası vardır. */
    fun yalin(kok: File, vararg komut: String): Process {
        hazirla(kok)
        adlariYaz(kok)
        val p = proot(*(kokSecenekleri(kok, "/") + komut).toTypedArray())
        p.environment().putAll(mapOf("HOME" to "/root", "PATH" to "/", "TMPDIR" to "/tmp"))
        return p.start()
    }

    /** İndirmeden önce: bu telefonda çalışıyor mu? Android'in kendi programı, Linux'unkilerin duracağı yerden denenir. */
    fun destekleniyor(): Pair<Boolean, String> {
        val dene = File(dosyalar, "true")
        return try {
            File("/system/bin/toybox").copyTo(dene, overwrite = true)
            dene.setExecutable(true)
            val p = proot("-r", "/", dene.path).start()
            p.outputStream.close()
            val cikti = p.inputStream.bufferedReader().readText()
            (p.waitFor() == 0) to cikti
        } catch (e: Exception) {
            false to (e.message ?: e.toString())
        } finally {
            dene.delete()
        }
    }

    /** [betik]i Linux'un içinde çalıştırır: kullanıcı "atolye" ya da (kurulumda) root olarak. */
    fun komut(
        betik: String, root: Boolean = false, ek: Map<String, String> = emptyMap(), ayar: ProcessBuilder.() -> Unit = {},
    ): Process {
        adlariYaz()
        val ev = if (root) "/root" else "/home/$KULLANICI"
        val a = ArrayList<String>()
        a += kokSecenekleri(kok, ev)
        tailscale.mkdirs()
        File(kok, TS.drop(1)).mkdirs()
        a += "--bind=${tailscale.path}:$TS"
        // Telefonun dosyaları (İndirilenler, Galeri). "Tüm dosyalara erişim" izni sonradan verilince de açılır.
        DEPO.takeIf { it.exists() }?.let {
            File(kok, "sdcard").mkdirs()
            a += "--bind=${it.path}:/sdcard"
        }
        val kimlik = if (root) "root" else KULLANICI
        val cevre = mapOf(
            "HOME" to ev, "USER" to kimlik, "LOGNAME" to kimlik, "SHELL" to "/bin/bash",
            "LANG" to "C.UTF-8", "TERM" to "xterm-256color", "TMPDIR" to "/tmp",
            "TZ" to TimeZone.getDefault().id, "ATOLYE_DIL" to if (Dil.ingilizce(b)) "en" else "tr",
            "PATH" to "$ev/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/bin",
        ) + ek
        a += listOf("/usr/bin/env", "-i") + cevre.map { "${it.key}=${it.value}" }
        if (!root) a += listOf("chroot", "--userspec=$KULLANICI", "/")
        a += listOf("/bin/bash", "-c", betik)
        return proot(*a.toTypedArray()).apply(ayar).start()
    }

    /** Arşiv açıldıktan sonra: Android'in uygulamalardan gizlediği sistem dosyalarının yerine geçenler. */
    fun hazirla(klasor: File) {
        for (ad in listOf("proc", "sys", "sys/.bos", "tmp", "root", "dev", "run")) {
            File(klasor, ad).apply { mkdirs(); setReadable(true, true); setWritable(true, true); setExecutable(true, true) }
        }
        for ((ad, icerik) in SAHTE) File(klasor, "proc/.${ad.replace('/', '_')}").writeText(icerik)
    }

    /** Ad çözümü: Android'de /etc/resolv.conf yok. Telefonun o anki ağındaki sunucular yazılır. */
    fun adlariYaz(kok: File = this.kok) {
        val cm = b.getSystemService(ConnectivityManager::class.java)
        val agdaki = try {
            cm.getLinkProperties(cm.activeNetwork)?.dnsServers.orEmpty().mapNotNull { it.hostAddress }
        } catch (_: SecurityException) {
            emptyList()
        }
        // glibc ilk üç sunucuya bakar; kapsamlı adresler (fe80::1%wlan0) da geçerlidir
        val hepsi = (agdaki + listOf("1.1.1.1", "8.8.8.8")).distinct().take(3)
        val f = File(kok, "etc/resolv.conf")
        val yeni = hepsi.joinToString("") { "nameserver $it\n" }
        try {
            if (f.exists() && f.readText() == yeni) return
            f.delete()
            f.writeText(yeni)
        } catch (_: Exception) {
        }
    }

    /** Bu telefonda çalışmıyorsa nedenini söyleyen hata verir. */
    fun destekle() {
        val (olur, cikti) = if (programVar) destekleniyor() else false to Build.SUPPORTED_ABIS.joinToString()
        if (!olur) throw IOException(Dil.m(b, "Bu cihaz desteklenmiyor", "This device is not supported") +
            " (${cikti.trim().take(200)})")
    }

    /** Uygulamanın paketindeki dosyayı Linux'un içine koyar. */
    fun koy(varlik: String, yol: String) {
        val f = File(kok, yol)
        f.parentFile!!.mkdirs()
        val yeni = File(f.path + ".yeni")
        b.assets.open(varlik).use { g -> yeni.outputStream().use { g.copyTo(it) } }
        yeni.setReadable(true, false)
        yeni.setExecutable(true, false)
        yeni.renameTo(f)
    }

    fun sil() {
        hazir = false
        // `rm` bağları izlemez; Java'nın deleteRecursively'si izleyebilir
        for (k in listOf(kok, yarim, gecici)) {
            ProcessBuilder("/system/bin/sh", "-c", "chmod -R u+rwX \"$1\" 2>/dev/null; rm -rf \"$1\"", "sil", k.path)
                .start().waitFor()
        }
        arsiv.delete()
    }

    companion object {
        const val KULLANICI = "atolye"
        const val TS = "/opt/atolye/ts"
        private val DEPO: File get() = android.os.Environment.getExternalStorageDirectory()

        /** Komut satırı [uyan] uyan süreçlerimiz (uygulama yalnız kendi başlattıklarını görebilir). */
        fun surecler(uyan: (List<String>) -> Boolean): List<Int> =
            File("/proc").listFiles { f -> f.name.all(Char::isDigit) }.orEmpty().mapNotNull { f ->
                val komut = try { File(f, "cmdline").readText().split('\u0000') } catch (_: IOException) { return@mapNotNull null }
                f.name.toInt().takeIf { it != android.os.Process.myPid() && uyan(komut) }
            }

        private val SAHTE = listOf(
            "1/cgroup" to "0::/\n",
            "loadavg" to "0.10 0.10 0.10 1/100 1000\n",
            "stat" to "cpu  1000 0 1000 90000 100 0 100 0 0 0\ncpu0 1000 0 1000 90000 100 0 100 0 0 0\nbtime 1700000000\n",
            "uptime" to "1000.00 900.00\n",
            "version" to "Linux version 6.6.0 (atolye@android) #1 SMP PREEMPT\n",
            "vmstat" to "nr_free_pages 500000\n",
            "sys/kernel/cap_last_cap" to "40\n",
            "sys/fs/inotify/max_user_watches" to "65536\n",
        )
    }
}
