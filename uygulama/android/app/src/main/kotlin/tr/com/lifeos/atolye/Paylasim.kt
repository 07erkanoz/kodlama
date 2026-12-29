package tr.com.lifeos.atolye

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.view.DragEvent
import android.view.View
import android.webkit.MimeTypeMap
import android.widget.Toast
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Android'in paylaş menüsünden Atölye'ye gelenler (metin, bağlantı, resim,
 * dosya). Dosyalar uygulamanın önbelleğine kopyalanır (içerik adresleri
 * paylaşan uygulamanın izniyle kısa süre okunabilir), Dart'a yolları verilir;
 * Dart onları seçilen oturuma ek olarak yükler.
 */
class Paylasim(private val b: Context, haberci: BinaryMessenger) {
    private val ana = Handler(Looper.getMainLooper())
    private val kanal = MethodChannel(haberci, "atolye/paylas")
    private var hazir: Map<String, Any?>? = null
    private var isleniyor = false
    private var bekleyen: MethodChannel.Result? = null
    private var dartHazir = false

    init {
        kanal.setMethodCallHandler { call, result ->
            when (call.method) {
                "acilisPaylasimi" -> {
                    dartHazir = true
                    when {
                        hazir != null -> {
                            result.success(hazir)
                            hazir = null
                        }
                        isleniyor -> {
                            bekleyen?.success(null)
                            bekleyen = result
                        }
                        else -> result.success(null)
                    }
                }
                "indirilenlere" -> {
                    val yol = call.argument<String>("yol")!!
                    val ad = call.argument<String>("ad")!!
                    val alt = call.argument<String>("alt") ?: ""
                    Thread {
                        try {
                            val adres = indirilenlere(File(yol), ad, alt).toString()
                            ana.post { result.success(adres) }
                        } catch (e: Exception) {
                            ana.post { result.error("indirilenler", e.message ?: e.javaClass.simpleName, null) }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Dosyayı telefonun İndirilenler klasörüne ([alt]: içindeki klasöre) koyar; geçici kopya silinir. */
    private fun indirilenlere(dosya: File, ad: String, alt: String): Uri {
        if (Build.VERSION.SDK_INT < 29) throw UnsupportedOperationException("Android 10+")
        val tur = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(ad.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream"
        val cozucu = b.contentResolver
        val adres = cozucu.insert(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
            ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, ad)
                put(MediaStore.Downloads.MIME_TYPE, tur)
                put(MediaStore.Downloads.IS_PENDING, 1)
                if (alt.isNotEmpty()) put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$alt")
            },
        ) ?: throw IllegalStateException("MediaStore")
        try {
            cozucu.openOutputStream(adres)!!.use { cikti -> dosya.inputStream().use { it.copyTo(cikti) } }
            cozucu.update(adres, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        } catch (e: Exception) {
            cozucu.delete(adres, null, null)
            throw e
        }
        dosya.delete()
        return adres
    }

    /** Bölünmüş ekranda başka uygulamadan sürüklenip Atölye'nin üstüne bırakılan dosyalar. */
    fun birakmayiDinle(etkinlik: Activity) {
        etkinlik.findViewById<View>(android.R.id.content)?.setOnDragListener { _, e ->
            if (e.action == DragEvent.ACTION_DROP) birakildi(etkinlik, e)
            true
        }
    }

    private fun birakildi(etkinlik: Activity, e: DragEvent) {
        val izin = etkinlik.requestDragAndDropPermissions(e)
        val pano = e.clipData ?: return
        val ogeler = (0 until pano.itemCount).map { pano.getItemAt(it) }
        val adresler = ogeler.mapNotNull { it.uri }
        val metin = if (adresler.isEmpty()) ogeler.mapNotNull { it.text?.toString() }.joinToString("\n") else ""
        Thread {
            val dosyalar = kopyala(adresler)
            ana.post {
                izin?.release()
                kanal.invokeMethod("birakildi", mapOf("metin" to metin, "dosyalar" to dosyalar))
            }
        }.start()
    }

    /** Paylaşım niyetiyse işler ve true döner. */
    fun isle(niyet: Intent?): Boolean {
        if (niyet == null) return false
        if (niyet.action != Intent.ACTION_SEND && niyet.action != Intent.ACTION_SEND_MULTIPLE) return false
        val metin = listOfNotNull(
            niyet.getStringExtra(Intent.EXTRA_SUBJECT),
            niyet.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString(),
        ).filter { it.isNotBlank() }.distinct().joinToString("\n\n")
        val adresler = akislar(niyet)
        // Dosyalar kopyalanırken ekranda bir şey görünsün.
        if (adresler.isNotEmpty()) {
            Toast.makeText(b, Dil.m(b, "Dosyalar hazırlanıyor…", "Preparing files…"), Toast.LENGTH_SHORT).show()
        }
        isleniyor = true
        Thread {
            val dosyalar = kopyala(adresler)
            val sonuc = mapOf("metin" to metin, "dosyalar" to dosyalar)
            ana.post { teslim(sonuc) }
        }.start()
        return true
    }

    private fun teslim(sonuc: Map<String, Any?>) {
        isleniyor = false
        val sorulan = bekleyen
        when {
            sorulan != null -> {
                bekleyen = null
                sorulan.success(sonuc)
            }
            dartHazir -> kanal.invokeMethod("paylasildi", sonuc)
            else -> hazir = sonuc
        }
    }

    @Suppress("DEPRECATION")
    private fun akislar(niyet: Intent): List<Uri> {
        if (niyet.action == Intent.ACTION_SEND_MULTIPLE) {
            val liste = if (Build.VERSION.SDK_INT >= 33) {
                niyet.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                niyet.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            }
            return liste?.filterNotNull() ?: emptyList()
        }
        val tek = if (Build.VERSION.SDK_INT >= 33) {
            niyet.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            niyet.getParcelableExtra(Intent.EXTRA_STREAM)
        }
        return listOfNotNull(tek)
    }

    private fun kopyala(adresler: List<Uri>): List<Map<String, Any?>> {
        val klasor = File(b.cacheDir, "paylasim/${System.currentTimeMillis()}")
        klasor.mkdirs()
        val cikti = mutableListOf<Map<String, Any?>>()
        for ((i, adres) in adresler.withIndex()) {
            try {
                val asil = adiBul(adres) ?: "dosya$i"
                val ad = "$i-$asil".takeIf { File(klasor, asil.replace(Regex("[^\\w.\\-]"), "_")).exists() }
                    .let { it ?: asil }.replace(Regex("[^\\w.\\-]"), "_")
                val hedef = File(klasor, ad)
                var boyut = 0L
                b.contentResolver.openInputStream(adres)?.use { girdi ->
                    hedef.outputStream().use { boyut = girdi.copyTo(it) }
                } ?: continue
                cikti.add(mapOf("ad" to ad, "asilAd" to asil, "yol" to hedef.absolutePath, "boyut" to boyut))
            } catch (_: Exception) {
                // okunamayan dosya atlanır
            }
        }
        return cikti
    }

    private fun adiBul(adres: Uri): String? {
        if (adres.scheme == "file") return adres.lastPathSegment
        return try {
            b.contentResolver.query(adres, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
        } catch (_: Exception) {
            null
        }
    }
}
