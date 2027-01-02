package tr.com.lifeos.atolye

import android.app.Activity
import android.app.ActivityManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.nfc.NfcAdapter
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock

/**
 * Ajanın telefon aracı için kısa süre açılan saydam pencere. Android izinleri yalnız ekranda sorar; panoyu, kamerayı,
 * mikrofonu ve konumu da yalnız ekrandaki uygulamaya verir. Atölye arkadaysa pencere kendiliğinden açılır; Android
 * izin vermezse bildirime dokununca açılır. İş bitince kapanır.
 */
class AracPenceresi : Activity() {
    private var istek: Istek? = null
    private var hazirlandi = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setFinishOnTouchOutside(false)
        val i = siradaki
        if (i == null || savedInstanceState != null || !i.al(this)) return finish()
        istek = i
        setContentView(i.metin?.let { serit(it, i) } ?: View(this))
        val eksik = i.izinler.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (eksik.isEmpty()) hazirla() else requestPermissions(eksik.toTypedArray(), 1)
    }

    override fun onRequestPermissionsResult(kod: Int, izinler: Array<out String>, sonuc: IntArray) {
        super.onRequestPermissionsResult(kod, izinler, sonuc)
        hazirla()
    }

    private fun hazirla() {
        hazirlandi = true
        if (hasWindowFocus()) istek?.hazir?.countDown()
    }

    /** Pano yalnız odaktaki pencereye açılır. */
    override fun onWindowFocusChanged(odak: Boolean) {
        super.onWindowFocusChanged(odak)
        if (odak && hazirlandi) istek?.hazir?.countDown()
    }

    override fun onStop() {
        super.onStop()
        if (hazirlandi && !isChangingConfigurations) istek?.birak()
    }

    override fun onDestroy() {
        super.onDestroy()
        istek?.apply { kapandi = true; birak(); hazir.countDown() }
    }

    @Deprecated("Ekran kilidi doğrulaması (Android 10 ve öncesi)")
    override fun onActivityResult(istek: Int, kod: Int, veri: Intent?) {
        Kilit.sonucGeldi(istek, kod)
    }

    /** Kamera ya da mikrofon açıkken kullanıcı bunu görür ve bitirebilir. */
    private fun serit(metin: String, i: Istek): View {
        val d = resources.displayMetrics.density
        fun dp(n: Int) = (n * d).toInt()
        val kutu = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(18), dp(8), dp(10), dp(8))
            background = GradientDrawable().apply { cornerRadius = dp(14).toFloat(); setColor(Color.rgb(32, 34, 38)) }
            addView(TextView(context).apply {
                text = metin
                textSize = 15f
                setTextColor(Color.WHITE)
                setPadding(0, dp(6), dp(8), dp(6))
            }, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
            i.dugme?.let { ad ->
                addView(Button(context).apply {
                    text = ad
                    isAllCaps = false
                    setOnClickListener { i.birak() }
                })
            }
        }
        return LinearLayout(this).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            setPadding(dp(16), dp(16), dp(16), dp(56))
            addView(kutu, LinearLayout.LayoutParams(
                minOf(dp(420), resources.displayMetrics.widthPixels - dp(32)), LinearLayout.LayoutParams.WRAP_CONTENT))
        }
    }

    /**
     * [metin]: pencerede yazan; [dugme]: kullanıcının işi erken bitirdiği düğme; [kesilir]: pencere kapanınca süren iş
     * yarıda bırakılır (kamera, konum).
     */
    class Istek(val izinler: List<String>, val metin: String?, val dugme: String?, private val kesilir: Boolean) {
        val hazir = CountDownLatch(1)
        /** Kullanıcı bitirdi ya da pencereden çıktı. */
        val birakildi = CountDownLatch(1)
        @Volatile var pencere: AracPenceresi? = null
        /** Pencere yok oldu: iş onunla yapılamaz. */
        @Volatile var kapandi = false
        private var isci: Thread? = null

        fun birak() {
            birakildi.countDown()
            if (kesilir) synchronized(this) { isci?.interrupt() }
        }

        fun <T> calistir(yap: () -> T): T {
            synchronized(this) {
                if (kesilir && birakildi.count == 0L) throw InterruptedException()
                isci = Thread.currentThread()
            }
            try { return yap() } finally { synchronized(this) { isci = null } }
        }

        @Synchronized fun al(p: AracPenceresi): Boolean {
            if (pencere != null) return false
            pencere = p
            return true
        }
    }

    companion object {
        private const val BILDIRIM = 4730
        private const val BEKLE = 75L
        @Volatile private var siradaki: Istek? = null
        private val sira = ReentrantLock(true)
        private val ana = Handler(Looper.getMainLooper())

        /** Atölye'nin bir ekranı önde mi (arka plan servisi sayılmaz). */
        fun onde(): Boolean = ActivityManager.RunningAppProcessInfo().let {
            ActivityManager.getMyMemoryState(it)
            it.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
        }

        /** Pencereyi açar, izinleri sorar, [yap]ı o öndeyken çalıştırır, kapatır. Ana iş parçacığında çağrılmaz. */
        fun <T> ile(
            b: Context, neden: String, izinler: List<String> = emptyList(), metin: String? = null, dugme: String? = null,
            kesilir: Boolean = false, yap: (AracPenceresi, Istek) -> T,
        ): T {
            sira.lockInterruptibly() // sırada beklerken süresi dolan ya da durdurulan iş hiç başlamaz
            val i = Istek(izinler, metin, dugme, kesilir)
            siradaki = i
            val niyet = Intent(b, AracPenceresi::class.java).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
            val bildirimler = NotificationManagerCompat.from(b)
            try {
                ana.post {
                    try {
                        val e = Motor.etkinlik
                        if (e != null && onde()) e.startActivity(Intent(b, AracPenceresi::class.java)) else b.startActivity(niyet)
                    } catch (_: Exception) {}
                }
                val son = System.currentTimeMillis() + BEKLE * 1000
                // Android arka plandan pencere açtırmadıysa sessiz kalır: bildirimden açılır.
                if (!bekle(1500) { i.pencere != null }) {
                    val ac = PendingIntent.getActivity(b, BILDIRIM, niyet,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                    val izinli = b.getSystemService(NotificationManager::class.java).areNotificationsEnabled()
                    if (!izinli) throw AracHatasi(Dil.m(b, "Atölye ekranda değil ve bildirim izni yok: kullanıcı Atölye'yi açınca yeniden dene.",
                        "Atölye is not on screen and has no notification permission: try again once the user opens Atölye."))
                    try {
                        bildirimler.notify(BILDIRIM, NotificationCompat.Builder(b, Bildirimler.KANAL_OLAYLAR)
                            .setSmallIcon(R.drawable.ic_bildirim)
                            .setContentTitle(neden)
                            .setContentText(Dil.m(b, "Sürmesi için dokun", "Tap to continue"))
                            .setPriority(NotificationCompat.PRIORITY_HIGH)
                            .setAutoCancel(true).setTimeoutAfter(BEKLE * 1000).setContentIntent(ac).build())
                    } catch (_: SecurityException) {}
                    if (!bekle(son - System.currentTimeMillis()) { i.pencere != null }) {
                        throw AracHatasi(Dil.m(b, "Atölye ekranda değildi; kullanıcı bildirime dokunmadı. Atölye'yi öne getirmesini iste, sonra yeniden dene.",
                            "Atölye was not on screen and the user did not tap the notification. Ask them to bring Atölye to the front, then try again."))
                    }
                }
                val vazgecti = { AracHatasi(Dil.m(b, "Kullanıcı vazgeçti ya da yanıt vermedi.", "The user cancelled or did not respond.")) }
                if (!i.hazir.await(BEKLE, TimeUnit.SECONDS) || i.kapandi || i.birakildi.count == 0L && (kesilir || !onde())) throw vazgecti()
                return try {
                    i.calistir { yap(i.pencere!!, i) }
                } catch (e: InterruptedException) {
                    throw if (kesilir && i.birakildi.count == 0L) vazgecti() else e
                }
            } finally {
                if (siradaki === i) siradaki = null
                bildirimler.cancel(BILDIRIM)
                i.pencere?.let { p -> p.runOnUiThread { nfcKapat(p); p.finish() } }
                sira.unlock()
            }
        }

        private fun nfcKapat(p: Activity) {
            runCatching { NfcAdapter.getDefaultAdapter(p)?.disableReaderMode(p) }
        }

        fun bekle(ms: Long, oldu: () -> Boolean): Boolean {
            val son = System.currentTimeMillis() + ms
            while (!oldu()) {
                if (System.currentTimeMillis() >= son) return false
                Thread.sleep(50)
            }
            return true
        }
    }
}

/** Ajana olduğu gibi giden, ne yapılacağını söyleyen hata. */
class AracHatasi(ileti: String) : Exception(ileti)
