package tr.com.lifeos.atolye

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.concurrent.Executors

/** Atölye'nin içindeki Tailscale ve Linux. Flutter motoruna değil sürece bağlıdır; Android 10'dan eskisinde yoktur. */
object YerelMotor {
    @Volatile var dinle: (() -> Unit)? = null
    private var ts: IcTailscale? = null
    private var linux: YerelLinux? = null

    @Synchronized private fun kur(b: Context) {
        if (linux != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val l = Linux(b.applicationContext)
        val t = IcTailscale(b.applicationContext, l)
        ts = t
        linux = YerelLinux(b.applicationContext, l) { dinle?.invoke() }
        runCatching {
            val isler = Executors.newSingleThreadExecutor { Thread(it, "atolye-ag").apply { isDaemon = true } }
            b.applicationContext.getSystemService(ConnectivityManager::class.java)
                .registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                    override fun onAvailable(ag: Network) = isler.execute {
                        if (l.acildi) l.adlariYaz()
                        runCatching { t.agDegisti() }
                    }
                })
        }
    }

    fun ts(b: Context): IcTailscale? { kur(b); return ts }
    fun linux(b: Context): YerelLinux? { kur(b); return linux }

    /** "Atölye'den çık": süreç öldürülmeden önce ikisi de düzgün kapanır. */
    fun cikiliyor() {
        runCatching { linux?.cikiliyor() }
        runCatching { ts?.kapat() }
    }
}

/** Dart'taki YerelServis'in kanalı ("atolye/yerel"). */
class YerelKanal(private val b: Context, haberci: BinaryMessenger) {
    private val ana = Handler(Looper.getMainLooper())
    private val isler = Executors.newCachedThreadPool { Thread(it, "atolye-yerel").apply { isDaemon = true } }
    private val kanal = MethodChannel(haberci, "atolye/yerel")
    @Volatile private var bekliyor = false

    init {
        kanal.setMethodCallHandler { c, r ->
            isler.execute {
                try {
                    val s = yap(c)
                    ana.post { r.success(if (s == Unit) null else s) }
                } catch (e: Throwable) {
                    ana.post { r.error("yerel", e.message ?: e.javaClass.simpleName, null) }
                }
            }
        }
        // Art arda gelen değişiklikler saniyede en çok dört kez bildirilir.
        YerelMotor.dinle = {
            if (!bekliyor) {
                bekliyor = true
                ana.postDelayed({ bekliyor = false; kanal.invokeMethod("degisti", null) }, 250)
            }
        }
    }

    fun kapat() {
        YerelMotor.dinle = null
        kanal.setMethodCallHandler(null)
        isler.shutdown()
    }

    private fun yap(c: MethodCall): Any? {
        val t = YerelMotor.ts(b)
        val l = YerelMotor.linux(b)
        if (c.method == "durum") return l?.durum() ?: mapOf("destek" to false)
        if (t == null || l == null) {
            throw IllegalStateException(Dil.m(b, "Android 10 ya da yenisi gerekir", "Android 10 or newer is needed"))
        }
        fun s(ad: String) = c.argument<String>(ad)!!
        return when (c.method) {
            "tsDurum" -> if (l.linux.programVar) t.durum() else null
            "tsGir" -> t.gir(s("ad"))
            "tsIptal" -> t.iptal()
            "tsCik" -> t.cik()
            "tsMakineler" -> t.makineler()
            "tsKapi" -> t.kapiAc(s("adres"), c.argument<Int>("port")!!)
            "tsEsles" -> t.esles(s("adres"), c.argument<Int>("port")!!, JSONObject(c.argument<Map<String, Any?>>("cihaz")!!))
            "kur" -> l.kur(s("anahtar"), c.argument<List<String>>("alanlar")!!, c.argument<Boolean>("termuxtan") == true)
            "hazirlan" -> l.hazirlan(c.argument<List<String>>("alanlar")!!, c.argument<Boolean>("termuxtan") == true)
            "termuxtan" -> l.termuxtan()
            "baslat" -> l.baslat(s("anahtar"))
            "durdur" -> l.durdur()
            "guncelle" -> l.guncelle { t.guncelle() }
            "yedekle" -> l.simdiYedekle()
            "geriYukle" -> l.geriYukle(Uri.parse(s("adres")))
            "boyutlar" -> l.boyutlar()
            "kaldir" -> l.kaldir()
            "ayar" -> l.ayar(s("ad"), c.argument<Boolean>("acik")!!)
            else -> throw NoSuchMethodException(c.method)
        }
    }
}
