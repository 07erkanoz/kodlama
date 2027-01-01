package tr.com.lifeos.atolye_baglanti

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/** Atölye'nin izin ekranını açar; port ile anahtarı Dart'a verir. */
class AtolyeBaglantiPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.ActivityResultListener {
    private companion object {
        const val PAKET = "tr.com.lifeos.atolye"
        const val EYLEM = "tr.com.lifeos.atolye.KOPRU_BAGLAN"
        const val ISTEK = 4120
    }

    private lateinit var kanal: MethodChannel
    private lateinit var baglam: Context
    private var etkinlik: ActivityPluginBinding? = null
    private var bekleyen: MethodChannel.Result? = null
    private var uyandirma = false

    override fun onAttachedToEngine(b: FlutterPlugin.FlutterPluginBinding) {
        baglam = b.applicationContext
        kanal = MethodChannel(b.binaryMessenger, "atolye_baglanti").also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(b: FlutterPlugin.FlutterPluginBinding) {
        kanal.setMethodCallHandler(null)
        bekleyen = null
    }

    override fun onAttachedToActivity(b: ActivityPluginBinding) {
        etkinlik = b
        b.addActivityResultListener(this)
    }

    private fun ayril() {
        etkinlik?.removeActivityResultListener(this)
        etkinlik = null
    }

    /** Ekran kapandı, yanıtı artık gelmez: bekleyen istek sonraki denemeleri "mesgul" bırakmasın. */
    override fun onDetachedFromActivity() {
        ayril()
        val r = bekleyen ?: return
        bekleyen = null
        r.success(hata("ekran_yok", "Uygulama ekranda değil."))
    }

    override fun onReattachedToActivityForConfigChanges(b: ActivityPluginBinding) = onAttachedToActivity(b)
    override fun onDetachedFromActivityForConfigChanges() = ayril()

    override fun onMethodCall(c: MethodCall, r: MethodChannel.Result) {
        when (c.method) {
            "kurulu" -> r.success(try {
                baglam.packageManager.getPackageInfo(PAKET, 0)
                true
            } catch (_: PackageManager.NameNotFoundException) { false })
            "baglan" -> {
                val a = etkinlik?.activity
                if (a == null) return r.success(hata("ekran_yok", "Uygulama ekranda değil."))
                if (bekleyen != null) return r.success(hata("mesgul", "Bağlantı zaten soruluyor."))
                val niyet = Intent(EYLEM).setPackage(PAKET)
                for (ad in listOf("aciklama", "ajanlar", "model", "effort"))
                    c.argument<String>(ad)?.let { niyet.putExtra(ad, it) }
                niyet.putExtra("uyandir", c.argument<Boolean>("uyandir") == true)
                niyet.putExtra("sorma", c.argument<Boolean>("sorma") == true)
                uyandirma = c.argument<Boolean>("uyandir") == true
                try {
                    bekleyen = r
                    a.startActivityForResult(niyet, ISTEK)
                } catch (e: Exception) {
                    bekleyen = null
                    r.success(hata("kurulu_degil", "Atölye bu telefonda kurulu değil."))
                }
            }
            else -> r.notImplemented()
        }
    }

    override fun onActivityResult(istek: Int, sonuc: Int, veri: Intent?): Boolean {
        if (istek != ISTEK) return false
        val r = bekleyen ?: return true
        bekleyen = null
        r.success(
            if (sonuc == Activity.RESULT_OK && veri != null)
                mapOf("port" to veri.getIntExtra("port", 0), "token" to veri.getStringExtra("token"))
            // Köprü uyandırılırken geri tuşu: izin geri alınmadı, yalnız beklenmedi.
            else if (veri == null && uyandirma) hata("kopru_kapali", "Atölye köprüsü açılmadı.")
            else hata(veri?.getStringExtra("kod") ?: "izin_verilmedi", veri?.getStringExtra("hata") ?: "İzin verilmedi."),
        )
        return true
    }

    private fun hata(kod: String, metin: String) = mapOf("kod" to kod, "hata" to metin)
}
