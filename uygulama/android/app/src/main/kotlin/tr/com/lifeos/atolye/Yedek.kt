package tr.com.lifeos.atolye

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.annotation.RequiresApi
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

/**
 * Projelerin ve sohbetlerin yedeği: Belgeler/Atölye klasöründe bir .tar.gz. Uygulama silinse de kalır; izin gerekmez. Son üçü tutulur.
 */
@RequiresApi(Build.VERSION_CODES.Q)
class Yedek(private val b: Context, private val linux: Linux, private val kayit: SharedPreferences) {
    private val liste = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
    private val damga = File(linux.kok, "opt/atolye/son_yedek")
    private val hataYok: ProcessBuilder.() -> Unit = {
        // Arşiv stdout'tan akar: uyarılar içine karışmasın
        redirectErrorStream(false)
        redirectError(File("/dev/null"))
    }

    private fun m(tr: String, en: String) = Dil.m(b, tr, en)

    private val projeler = File(linux.kok, "home/${Linux.KULLANICI}/projeler")

    /** Klasör okunamıyorsa (ya da başka yere bağsa) "proje yok" sayılmaz, hata verir. */
    fun projeVar(): Boolean {
        projeler.takeUnless { Files.isSymbolicLink(it.toPath()) }?.list()?.let { return it.isNotEmpty() }
        if (Files.exists(projeler.toPath(), LinkOption.NOFOLLOW_LINKS)) {
            throw IOException(m("Projeler klasörü okunamadı", "The projects folder could not be read"))
        }
        return false
    }

    /** Yedeklenecek bir şey var mı. */
    fun varMi() = projeVar() || listOf(".atolye/kayit", ".claude/projects", ".codex/sessions", ".codex/archived_sessions", ".atolye/hafiza.md", ".atolye/zamanlanmis.json", ".local/share/opencode/opencode.db")
        .map { File(projeler.parentFile, it) }.any { it.isFile || it.list()?.isNotEmpty() == true }

    /** Son yedekten beri değişen dosya var mı. */
    fun degisti(): Boolean {
        if (!varMi()) return false
        linux.koy("yerel/yedek.sh", "opt/atolye/yedek.sh")
        val p = linux.komut("exec /opt/atolye/yedek.sh degisti", ayar = hataYok)
        p.outputStream.close()
        val s = p.inputStream.bufferedReader().readText()
        p.waitFor()
        return s.isNotBlank()
    }

    /** [tam]: Linux kaldırılacak; okunamayan tek dosya bile hatadır. */
    fun al(tam: Boolean = false, haber: (Long) -> Unit) {
        // Okunurken değişen dosya yarım girmiş olabilir: bir kez daha, yine değişiyorsa öyle kalır
        if (!dene(tam, tam, haber)) dene(tam, true, haber)
    }

    /** [kabul]: okunurken değişen dosya olsa da yayımlanır; değilse o yedek silinir ve false döner. */
    private fun dene(tam: Boolean, kabul: Boolean, haber: (Long) -> Unit): Boolean {
        if (!varMi()) throw IOException(m("Yedeklenecek proje yok", "There are no projects to back up"))
        val c = b.contentResolver
        // Yarım kalmış bir önceki deneme; bitip yayımlanmışsa durur
        kayit.getString("yarimYedek", null)?.let { Uri.parse(it) }?.let { u ->
            runCatching {
                val bitmis = c.query(u, arrayOf(MediaStore.MediaColumns.IS_PENDING), null, null, null)
                    ?.use { it.moveToFirst() && it.getInt(0) == 0 } == true
                if (!bitmis) c.delete(u, null, null)
            }
        }
        if (tam && projeler.exists()) {
            ProcessBuilder("/system/bin/chmod", "-R", "u+rwX", projeler.path).redirectErrorStream(true)
                .redirectOutput(File("/dev/null")).start().waitFor()
        }
        val simdi = System.currentTimeMillis()
        val ad = ON_EK + DateTimeFormatter.ofPattern("yyyy-MM-dd-HHmmss").format(LocalDateTime.now()) + ".tar.gz"
        val adres = c.insert(liste, ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, ad)
            put(MediaStore.MediaColumns.MIME_TYPE, "application/gzip")
            put(MediaStore.MediaColumns.RELATIVE_PATH, KLASOR)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }) ?: throw IOException(m("Belgeler klasörüne yazılamadı", "Could not write to the Documents folder"))
        kayit.edit().putString("yarimYedek", adres.toString()).apply()
        var boy = 0L
        try {
            val p = linux.komut("exec /opt/atolye/yedek.sh al${if (tam) " tam" else ""}", ayar = hataYok)
            p.outputStream.close()
            try {
                c.openOutputStream(adres)!!.use { cikis ->
                    val t = ByteArray(1 shl 17)
                    var son = 0L
                    while (true) {
                        val n = p.inputStream.read(t)
                        if (n < 0) break
                        cikis.write(t, 0, n)
                        boy += n
                        if (boy - son > 1 shl 21) { son = boy; haber(boy) }
                    }
                }
                val kod = p.waitFor()
                if (kod == 1 && !kabul) {
                    c.delete(adres, null, null)
                    kayit.edit().remove("yarimYedek").apply()
                    return false
                }
                if (kod > (if (tam) 0 else 1) || boy == 0L) throw IOException(m("Yedek alınamadı", "The backup failed") + " ($kod)")
            } finally {
                p.destroy()
            }
            if (c.update(adres, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null) != 1) {
                throw IOException(m("Yedek alınamadı", "The backup failed"))
            }
        } catch (e: Exception) {
            runCatching { c.delete(adres, null, null) }
            kayit.edit().remove("yarimYedek").apply()
            throw e
        }
        // Yedek sürerken değişenler bir sonrakine girsin diye başlangıç anı
        damga.writeText("")
        damga.setLastModified(simdi)
        kayit.edit().remove("yarimYedek").putLong("yedekZamani", simdi).putLong("yedekBoyu", boy).apply()
        eskileriSil()
        return true
    }

    private fun eskileriSil() = runCatching {
        val no = MediaStore.MediaColumns._ID
        b.contentResolver.query(
            liste, arrayOf(no),
            "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND " +
                "${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ?",
            arrayOf("$ON_EK%", KLASOR, b.packageName), "${MediaStore.MediaColumns.DISPLAY_NAME} DESC",
        )?.use { i ->
            val silinecek = mutableListOf<Long>()
            while (i.moveToNext()) if (i.position >= 3) silinecek += i.getLong(0)
            silinecek.forEach { b.contentResolver.delete(ContentUris.withAppendedId(liste, it), null, null) }
        }
    }

    var gelenSohbet = 0
        private set
    var eksik: List<String> = emptyList()
        private set

    /** Yedekteki projeleri getirir; aynı adda proje varsa yanına, tarihli adla konur. Gelenlerin adlarını döndürür. */
    fun geri(adres: Uri, ek: String): List<String> {
        val p = linux.komut("exec /opt/atolye/yedek.sh geri $ek", ayar = hataYok)
        var hata: Exception? = null
        val yaz = Thread {
            try {
                b.contentResolver.openInputStream(adres)!!.use { g -> p.outputStream.use { g.copyTo(it, 1 shl 17) } }
            } catch (e: Exception) {
                hata = e
                p.outputStream.runCatching { close() }
            }
        }.apply { start() }
        val satirlar = p.inputStream.bufferedReader().readLines()
        val gelen = satirlar.filter { it.startsWith("@@geldi ") }.map { it.drop(8) }
        eksik = satirlar.filter { it.startsWith("@@eksik ") }.map { it.drop(8) }
        gelenSohbet = satirlar.firstOrNull { it.startsWith("@@sohbet ") }?.drop(9)?.toIntOrNull() ?: 0
        val kod = p.waitFor()
        yaz.join()
        if (kod == 3) {
            throw IOException(m("Bu dosya bir Atölye yedeği değil ya da yarım", "This file is not an Atölye backup, or it is incomplete"), hata)
        }
        if (kod != 0) throw IOException(m("Geri yüklenemedi", "Could not restore") + " ($kod)", hata)
        return gelen
    }

    private companion object {
        const val ON_EK = "atolye-projeler-"
        val KLASOR = "${Environment.DIRECTORY_DOCUMENTS}/Atölye/"
    }
}
