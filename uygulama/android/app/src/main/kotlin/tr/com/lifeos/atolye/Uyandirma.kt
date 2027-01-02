package tr.com.lifeos.atolye

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager

/**
 * Bu cihazdaki köprünün sıradaki zamanlı işi (zamanlanmış iş, kotası dolunca bekleyen sohbet). Telefon uyurken köprü de
 * uyur: saati gelince Android telefonu uyandırır; Atölye kapatılmışsa arka planda yeniden açılır.
 */
object Uyandirma {
    private const val SURE = 3 * 60 * 1000L
    private val ana = Handler(Looper.getMainLooper())
    private var kilit: PowerManager.WakeLock? = null
    @Volatile private var son = 0L

    /** Uyandırma yeni oldu: köprü açılıp işi başlatana kadar servis durdurulmaz. */
    val suruyor get() = System.currentTimeMillis() < son

    /** Bu arada istenen "servisi durdur", süre dolunca yapılır. */
    @Volatile var ertelenen: (() -> Unit)? = null

    private fun kayit(b: Context) = b.getSharedPreferences("yerel_linux", Context.MODE_PRIVATE)

    /** [saniye]: 1970'ten beri; 0 ise uyandırılacak iş yok. */
    fun kur(b: Context, saniye: Long) {
        val k = kayit(b)
        if (k.getLong("sonrakiIs", 0) != saniye) k.edit().putLong("sonrakiIs", saniye).remove("uyanmaDenemesi").apply()
        alarm(b, saniye)
    }

    private fun alarm(b: Context, saniye: Long) {
        val am = b.getSystemService(AlarmManager::class.java)
        val n = PendingIntent.getBroadcast(b, 7301, Intent(b, UyandirmaAlici::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        if (saniye <= 0) return am.cancel(n)
        val ms = maxOf(saniye * 1000 + 1000, System.currentTimeMillis() + 5000)
        try {
            if (Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms()) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, n)
            else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, n)
        } catch (_: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, n)
        }
    }

    /** Telefon ya da Atölye yeniden başladı: Android alarmları unutur. Kaçırılmış iş hemen çalışır. */
    fun yenidenKur(b: Context) = kayit(b).getLong("sonrakiIs", 0).let { if (it > 0) kur(b, it) }

    fun uyan(b: Context) {
        // Köprü işi başlatınca sıradaki saati yazar ve bu alarmın yerine geçer. Yazmazsa açılamamıştır: en çok üç kez daha
        val kez = kayit(b).getInt("uyanmaDenemesi", 0) + 1
        // (günlük iş yarım saatten çok gecikirse atlanır: hepsi ondan önce)
        val simdi = System.currentTimeMillis() / 1000
        if (kez <= 3) alarm(b, maxOf(simdi + 120, kayit(b).getLong("sonrakiIs", 0) + listOf(5, 13, 22)[kez - 1] * 60))
        kayit(b).edit().putInt("uyanmaDenemesi", kez).commit()
        son = System.currentTimeMillis() + SURE
        kilit = (kilit ?: b.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "atolye:uyandirma").apply { setReferenceCounted(false) }).apply { acquire(SURE) }
        if (!AtolyeServisi.calisiyor) {
            try {
                AtolyeServisi.goster(b, Dil.m(b, "Zamanı gelen iş başlıyor", "A scheduled job is starting"), "", null, true, false)
            } catch (_: Exception) {} // Android izin vermedi: süreç yaşadığı sürece yine çalışır
        }
        Motor.uyandir(b)
        YerelMotor.linux(b)?.uyandi()
        ana.postDelayed({ if (!suruyor) ertelenen?.let { ertelenen = null; it() } }, SURE + 500)
    }
}

class UyandirmaAlici : BroadcastReceiver() {
    override fun onReceive(b: Context, n: Intent) {
        val u = b.applicationContext
        when (n.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> Uyandirma.yenidenKur(u)
            null -> Uyandirma.uyan(u)
        }
    }
}
