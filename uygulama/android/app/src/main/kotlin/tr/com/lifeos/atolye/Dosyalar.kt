package tr.com.lifeos.atolye

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileInputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * Dosyalar sayfası: bilgisayara gönderilecek dosyaları seçer ve kopyalamadan, yerinden okur. İzin kalıcı alınır:
 * Atölye yeniden açılınca yarım kalan gönderme sürebilir.
 */
class Dosyalar(private val b: Context, haberci: BinaryMessenger) {
    private val ana = Handler(Looper.getMainLooper())
    // Yanıt vermeyen bir bulut uygulaması ötekileri bekletmesin.
    private val isler = Executors.newCachedThreadPool()
    private val acik = ConcurrentHashMap<Int, FileInputStream>()
    /** Açılmayı bekleyenler: sağlayıcı yanıt vermezse vazgeçilir. */
    private val acilan = ConcurrentHashMap<Int, CancellationSignal>()
    private var bekleyen: MethodChannel.Result? = null

    init {
        MethodChannel(haberci, "atolye/dosyalar").setMethodCallHandler { c, r ->
            when (c.method) {
                "sec" -> sec(c.argument<String>("tur") ?: "", r)
                "ac" -> arkada(r) {
                    ac(c.argument<Int>("no")!!, Uri.parse(c.argument<String>("adres")!!), c.argument<Number>("konum")!!.toLong())
                }
                "oku" -> arkada(r) { oku(c.argument<Int>("no")!!, c.argument<Int>("boy")!!) }
                "kapat" -> arkada(r) {
                    val no = c.argument<Int>("no")!!
                    acilan.remove(no)?.cancel()
                    acik.remove(no)?.close()
                }
                "bilgi" -> arkada(r) { bilgi(Uri.parse(c.argument<String>("adres")!!), 0) }
                "birak" -> arkada(r) { birak(Uri.parse(c.argument<String>("adres")!!)) }
                "goster" -> goster(c, r)
                "uyanik" -> {
                    uyanik(c.argument<Boolean>("acik") == true)
                    r.success(null)
                }
                else -> r.notImplemented()
            }
        }
    }

    private fun arkada(r: MethodChannel.Result, yap: () -> Any?) = isler.execute {
        try {
            val s = yap()
            ana.post { r.success(if (s == Unit) null else s) }
        } catch (e: Exception) {
            ana.post { r.error("dosya", e.message ?: e.javaClass.simpleName, null) }
        }
    }

    // --- seçme

    private fun sec(tur: String, r: MethodChannel.Result) {
        val e = Motor.etkinlik ?: return r.success(null)
        val klasor = tur == "klasor"
        val niyet = if (klasor) {
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true).apply {
                    if (tur == "medya") putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                }
        }
        niyet.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        bekleyen?.success(null)
        bekleyen = r
        try {
            @Suppress("DEPRECATION")
            e.startActivityForResult(niyet, if (klasor) KLASOR else DOSYA)
        } catch (_: ActivityNotFoundException) {
            bekleyen = null
            r.error("secici", Dil.m(b, "Bu telefonda dosya seçici yok", "This phone has no file picker"), null)
        }
    }

    /** Seçiciden dönen yanıt; bizimki değilse false. */
    fun sonucGeldi(kod: Int, sonuc: Int, veri: Intent?): Boolean {
        if (kod != DOSYA && kod != KLASOR) return false
        val r = bekleyen ?: return true
        bekleyen = null
        if (sonuc != Activity.RESULT_OK || veri == null) {
            r.success(null)
            return true
        }
        arkada(r) {
            if (kod == KLASOR) {
                klasoruOku(veri.data!!)
            } else {
                val pano = veri.clipData
                val adresler = if (pano != null) (0 until pano.itemCount).mapNotNull { pano.getItemAt(it).uri }
                               else listOfNotNull(veri.data)
                mapOf("klasor" to null, "dosyalar" to adresler.mapIndexed { i, a -> izinAl(a); bilgi(a, i) })
            }
        }
        return true
    }

    private fun izinAl(adres: Uri) {
        try {
            b.contentResolver.takePersistableUriPermission(adres, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: SecurityException) {
            // Kalıcı izin vermeyen uygulama: Atölye açık kaldıkça yine okunur.
        }
    }

    private val sutunlar =
        arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED)

    private fun bilgi(adres: Uri, i: Int): Map<String, Any?> {
        var ad: String? = null
        var boyut: Long? = null
        var zaman: Long? = null
        try {
            b.contentResolver.query(adres, sutunlar, null, null, null)?.use {
                if (it.moveToFirst()) {
                    ad = it.getString(0)
                    boyut = if (it.isNull(1)) null else it.getLong(1)
                    zaman = if (it.isNull(2)) null else it.getLong(2)
                }
            }
        } catch (_: Exception) {
            // bilgi vermeyen sağlayıcı
        }
        return mapOf(
            "adres" to adres.toString(), "ad" to (ad ?: "dosya${i + 1}"),
            // Sıfır, bazı sağlayıcılarda "bilmiyorum" demektir.
            "boyut" to boyut?.takeIf { it > 0 }, "zaman" to zaman, "alt" to "",
        )
    }

    private fun klasoruOku(agac: Uri): Map<String, Any?> {
        izinAl(agac)
        val kok = DocumentsContract.getTreeDocumentId(agac)
        val ad = b.contentResolver.query(
            DocumentsContract.buildDocumentUriUsingTree(agac, kok), arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null,
        )?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Klasör"
        val dosyalar = mutableListOf<Map<String, Any?>>()
        val boslar = mutableListOf<String>()
        var atlanan = 0
        var eksik = false
        val kuyruk = ArrayDeque(listOf(kok to ""))
        while (kuyruk.isNotEmpty() && !eksik) {
            val (kimlik, alt) = kuyruk.removeFirst()
            val imlec = try {
                b.contentResolver.query(
                    DocumentsContract.buildChildDocumentsUriUsingTree(agac, kimlik),
                    arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_MIME_TYPE) + sutunlar, null, null, null,
                )
            } catch (_: Exception) {
                null
            }
            if (imlec == null) {
                atlanan++
                continue
            }
            imlec.use {
                if (it.count == 0 && alt.isNotEmpty()) boslar.add(alt)
                while (it.moveToNext()) {
                    val cocuk = it.getString(0)
                    val cocukAdi = it.getString(2)
                    if (cocukAdi == null) {
                        atlanan++
                    } else if (it.getString(1) == Document.MIME_TYPE_DIR) {
                        kuyruk.addLast(cocuk to if (alt.isEmpty()) cocukAdi else "$alt/$cocukAdi")
                    } else if (dosyalar.size >= EN_COK) {
                        eksik = true
                        break
                    } else {
                        dosyalar.add(
                            mapOf(
                                "adres" to DocumentsContract.buildDocumentUriUsingTree(agac, cocuk).toString(),
                                // Sıfır, bazı sağlayıcılarda "bilmiyorum" demektir.
                                "ad" to cocukAdi, "boyut" to if (it.isNull(3)) null else it.getLong(3).takeIf { n -> n > 0 },
                                "zaman" to if (it.isNull(4)) null else it.getLong(4), "alt" to alt,
                            ),
                        )
                    }
                }
            }
        }
        if (dosyalar.isEmpty()) birak(agac)
        return mapOf(
            "klasor" to ad, "dosyalar" to dosyalar, "boslar" to boslar, "atlanan" to atlanan, "eksik" to eksik,
            "izin" to agac.toString(),
        )
    }

    // --- okuma

    private fun ac(no: Int, adres: Uri, konum: Long) {
        val vazgec = CancellationSignal()
        acilan[no] = vazgec
        try {
            val akis = b.contentResolver.openAssetFileDescriptor(adres, "r", vazgec)!!.createInputStream()
            acik[no] = akis
            if (vazgec.isCanceled) throw IllegalStateException("kapalı")
            var kalan = konum
            while (kalan > 0) {
                val n = akis.skip(kalan)
                if (n > 0) kalan -= n
                else if (akis.read() < 0) throw IllegalStateException("EOF")
                else kalan--
            }
        } catch (e: Exception) {
            acik.remove(no)?.close()
            throw e
        } finally {
            acilan.remove(no)
        }
    }

    private fun oku(no: Int, boy: Int): ByteArray {
        val akis = acik[no] ?: throw IllegalStateException("kapalı")
        val t = ByteArray(boy)
        var n = 0
        while (n < boy) {
            val k = akis.read(t, n, boy - n)
            if (k < 0) break
            n += k
        }
        return if (n == boy) t else t.copyOf(n)
    }

    private fun birak(adres: Uri) {
        try {
            b.contentResolver.releasePersistableUriPermission(adres, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: SecurityException) {
            // Klasörle gelen dosyanın izni klasörünkidir; yeri dolunca eskisini Android kendisi bırakır.
        }
    }

    // --- inen dosyayı açma

    private fun goster(c: MethodCall, r: MethodChannel.Result) {
        val adres = Uri.parse(c.argument<String>("adres")!!)
        val uzanti = (c.argument<String>("ad") ?: "").substringAfterLast('.', "").lowercase()
        for (tur in listOfNotNull(MimeTypeMap.getSingleton().getMimeTypeFromExtension(uzanti), "*/*")) {
            val niyet = Intent(Intent.ACTION_VIEW).setDataAndType(adres, tur)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                (Motor.etkinlik ?: b).startActivity(niyet)
                return r.success(true)
            } catch (_: ActivityNotFoundException) {
                // bu türü açan yok: bütün uygulamalar sorulsun
            } catch (e: Exception) {
                return r.error("acilamadi", e.message, null)
            }
        }
        r.success(false)
    }

    // --- ekran kapalıyken de sürsün

    private val islemci = b.getSystemService(PowerManager::class.java)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "atolye:aktarim").apply { setReferenceCounted(false) }

    @Suppress("DEPRECATION")
    private val wifi = b.applicationContext.getSystemService(WifiManager::class.java)
        .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "atolye:aktarim").apply { setReferenceCounted(false) }

    private fun uyanik(acik: Boolean) {
        if (acik) {
            islemci.acquire(6 * 60 * 60 * 1000L)
            wifi.acquire()
        } else {
            if (islemci.isHeld) islemci.release()
            if (wifi.isHeld) wifi.release()
        }
    }

    fun kapat() {
        uyanik(false)
        bekleyen?.success(null)
        bekleyen = null
        isler.shutdown()
        acik.values.forEach { runCatching { it.close() } }
        acik.clear()
    }

    private companion object {
        const val DOSYA = 5310
        const val KLASOR = 5311
        const val EN_COK = 20000
    }
}
