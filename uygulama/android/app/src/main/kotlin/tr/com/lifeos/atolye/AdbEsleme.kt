package tr.com.lifeos.atolye

import android.Manifest
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.accessibility.AccessibilityNodeInfo
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import io.flutter.plugin.common.MethodChannel

/**
 * Telefonu adb'ye bağlamanın Android tarafı. Kullanıcı "Telefonu bağla"ya basınca [basla] Ayarlar'ı açar ve
 * kısa bir süre eşleştirme penceresini bekler. Kod iki yoldan gelir:
 *  - telefon kontrolü hizmeti açıksa pencereden okunur ([tara]; yalnız bu bekleyişte, yalnız Ayarlar'dan),
 *  - değilse kullanıcı kodu bildirimin içinden yazar (Ayarlar'dan çıkılmadığı için pencere kapanmaz).
 * Kod Dart'a gider ("adb_kod"), eşleştirmeyi Termux'taki köprü yapar.
 */
object AdbEsleme {
    private const val KIMLIK = 4711
    private const val SURE_MS = 5 * 60 * 1000L
    const val KOD_ANAHTARI = "kod"
    private const val AYARLAR = "com.android.settings"

    private val KOD = Regex("^\\d{3}\\s?\\d{3}$")
    private val ADRES = Regex("^\\d{1,3}(\\.\\d{1,3}){3}:(\\d{2,5})$")
    private val KOD_SATIRI = Regex("(eşleştir.*kod|kod.*eşleştir|pair.*code|code.*pair)", RegexOption.IGNORE_CASE)
    private val HATA_AYIKLAMA = Regex("^(kablosuz hata ayıklama|wireless debugging)$", RegexOption.IGNORE_CASE)

    /** Dart'a giden kanal (EkranKanali kurar; uygulama kapalıysa null). */
    @Volatile var kanal: MethodChannel? = null

    @Volatile private var bitis = 0L
    private var sonKod = ""
    private val dokunulan = HashSet<String>()
    private var sonTarama = 0L

    val bekliyor get() = SystemClock.elapsedRealtime() < bitis

    /** Geliştirici seçenekleri kapalıysa false: Ayarlar açılmaz, kullanıcıya nasıl açılacağı söylenir. */
    fun basla(baglam: Context): Boolean {
        if (Settings.Global.getInt(baglam.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) != 1) return false
        sonKod = ""
        dokunulan.clear()
        bitis = SystemClock.elapsedRealtime() + SURE_MS
        bildir(baglam, Dil.m(baglam, "Eşleştirme kodu bekleniyor", "Waiting for the pairing code"),
            Dil.m(baglam, "Kablosuz hata ayıklama › Eşleştirme koduyla eşleştir. Kod okunmazsa buraya yaz.",
                "Wireless debugging › Pair with pairing code. If the code isn't picked up, type it here."), true)
        // Satır sayfada işaretli gelsin (Ayarlar'ın kendi arama sonuçlarının kullandığı ek bilgi).
        val satir = "toggle_adb_wireless"
        baglam.startActivity(
            Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(":settings:fragment_args_key", satir)
                .putExtra(":settings:show_fragment_args", Bundle().apply { putString(":settings:fragment_args_key", satir) }),
        )
        return true
    }

    /** Eşleştirme sonuçlandı: olduysa Atölye öne gelir, olmadıysa yeni kod beklenir. */
    fun sonuc(baglam: Context, tamam: Boolean, metin: String) {
        if (tamam) {
            bitis = 0
            NotificationManagerCompat.from(baglam).cancel(KIMLIK)
            try { // arka plandan öne gelme izni erişilebilirlik hizmetinde var
                (EkranHizmeti.etkin ?: baglam).startActivity(
                    Intent(baglam, MainActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
            } catch (_: Exception) {}
        } else if (bekliyor) {
            bildir(baglam, Dil.m(baglam, "Eşleşmedi, yeni kodu dene", "Pairing failed, try the new code"), metin, true)
        }
    }

    fun vazgec(baglam: Context) {
        bitis = 0
        NotificationManagerCompat.from(baglam).cancel(KIMLIK)
    }

    fun kodGeldi(baglam: Context, kod: String, port: Int?) {
        val k = kod.filter { it.isDigit() }
        if (k.length != 6 || !bekliyor) return
        bildir(baglam, Dil.m(baglam, "Eşleştiriliyor…", "Pairing…"), "", false)
        Handler(Looper.getMainLooper()).post {
            val c = kanal
            if (c == null) sonuc(baglam, false, Dil.m(baglam, "Atölye kapalı: aç ve yeniden dene.", "Atölye is closed: open it and try again."))
            else c.invokeMethod("adb_kod", mapOf("kod" to k, "port" to port))
        }
    }

    /** Beklerken Ayarlar'ın penceresine bakar: kod görünüyorsa alır, eşleştirme satırı görünüyorsa bir kez dokunur. */
    fun tara(h: EkranHizmeti) {
        val simdi = SystemClock.elapsedRealtime()
        if (simdi - sonTarama < 250) return
        sonTarama = simdi
        val kokler = try { h.windows.mapNotNull { it.root }.filter { it.packageName?.toString() == AYARLAR } } catch (_: Exception) { return }
        val yazilar = ArrayList<Pair<String, AccessibilityNodeInfo>>()
        fun gez(n: AccessibilityNodeInfo?, derinlik: Int) {
            if (n == null || derinlik > 40 || yazilar.size > 400) return
            n.text?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { yazilar.add(it to n) }
            for (i in 0 until n.childCount) gez(n.getChild(i), derinlik + 1)
        }
        kokler.forEach { gez(it, 0) }
        // Kod ile adres aynı pencerede görünür; tek başına altı hane başka bir şey olabilir.
        val kod = yazilar.firstOrNull { KOD.matches(it.first) }?.first
        if (kod != null) {
            val port = yazilar.mapNotNull { ADRES.find(it.first)?.groupValues?.get(2)?.toIntOrNull() }.lastOrNull()
            val pencere = yazilar.any { it.second.viewIdResourceName?.endsWith("/pairing_code") == true }
            if ((port != null || pencere) && kod != sonKod) {
                sonKod = kod
                // Port kod penceresininki mi belli değilse (arkadaki sayfa bağlantı portunu gösterir) köprü bulsun.
                val kesin = yazilar.firstOrNull { it.second.viewIdResourceName?.endsWith("/ip_addr") == true }
                    ?.let { ADRES.find(it.first)?.groupValues?.get(2)?.toIntOrNull() }
                kodGeldi(h, kod, kesin)
            }
            return
        }
        val satir = yazilar.firstOrNull { KOD_SATIRI.containsMatchIn(it.first) && it.first.length < 80 } ?:
            yazilar.firstOrNull { HATA_AYIKLAMA.matches(it.first) && tiklanir(it.second) != null }
        if (satir != null && dokunulan.add(satir.first)) tiklanir(satir.second)?.performAction(AccessibilityNodeInfo.ACTION_CLICK)
    }

    private fun tiklanir(n: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        var x: AccessibilityNodeInfo? = n
        repeat(5) {
            val y = x ?: return null
            if (y.isClickable) return if (y.isEnabled) y else null
            x = y.parent
        }
        return null
    }

    /**
     * Kablosuz hata ayıklamayı açar (izin ilk bağlantıda adb ile verilir). Android bunu yalnız Wi-Fi'de açık
     * tutar; tanımadığı ağda kullanıcıya kendisi sorar.
     */
    fun kablosuzAc(baglam: Context, ac: Boolean): Map<String, Any> {
        val cm = baglam.getSystemService(ConnectivityManager::class.java)
        @Suppress("DEPRECATION")
        val wifi = cm.allNetworks.any {
            val y = cm.getNetworkCapabilities(it)
            y != null && y.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && !y.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        }
        val izin = baglam.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) == PackageManager.PERMISSION_GRANTED
        fun acik() = Settings.Global.getInt(baglam.contentResolver, "adb_wifi_enabled", 0) == 1
        if (ac && wifi && izin && !acik()) {
            try { Settings.Global.putInt(baglam.contentResolver, "adb_wifi_enabled", 1) } catch (_: Exception) {}
        }
        return mapOf("wifi" to wifi, "izin" to izin, "acik" to acik())
    }

    private fun bildir(baglam: Context, baslik: String, metin: String, kodSor: Boolean) {
        val b = NotificationCompat.Builder(baglam, Bildirimler.KANAL_OLAYLAR)
            .setSmallIcon(R.drawable.ic_bildirim)
            .setContentTitle(baslik).setContentText(metin)
            .setStyle(NotificationCompat.BigTextStyle().bigText(metin))
            .setOngoing(!kodSor).setOnlyAlertOnce(!kodSor)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setTimeoutAfter(SURE_MS)
        if (kodSor) {
            val niyet = PendingIntent.getBroadcast(
                baglam, KIMLIK, Intent(baglam, AdbKodAlici::class.java),
                // Yazılan metin niyete eklenir: değiştirilebilir olmalı (alıcı dışa kapalı, hedefi belli).
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0),
            )
            b.addAction(
                NotificationCompat.Action.Builder(0, Dil.m(baglam, "Kodu yaz", "Enter code"), niyet)
                    .addRemoteInput(androidx.core.app.RemoteInput.Builder(KOD_ANAHTARI)
                        .setLabel(Dil.m(baglam, "6 haneli kod", "6-digit code")).build())
                    .build(),
            )
        }
        try {
            NotificationManagerCompat.from(baglam).notify(KIMLIK, b.build())
        } catch (_: SecurityException) {
            // bildirim izni yok: kod yalnız pencereden okunur
        }
    }
}

/** Bildirimin içine yazılan eşleştirme kodu. */
class AdbKodAlici : BroadcastReceiver() {
    override fun onReceive(baglam: Context, niyet: Intent) {
        val kod = RemoteInput.getResultsFromIntent(niyet)?.getCharSequence(AdbEsleme.KOD_ANAHTARI)?.toString() ?: ""
        if (kod.count { it.isDigit() } == 6) AdbEsleme.kodGeldi(baglam.applicationContext, kod, null)
        else AdbEsleme.sonuc(baglam.applicationContext, false, Dil.m(baglam, "Kod 6 haneli olmalı.", "The code must have 6 digits."))
    }
}
