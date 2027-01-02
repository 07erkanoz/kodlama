package tr.com.lifeos.atolye

import android.Manifest
import android.appwidget.AppWidgetManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.KeyEvent
import android.webkit.MimeTypeMap
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale

/**
 * Atölye'nin Flutter motoru. Ekrana değil sürece bağlıdır: Atölye'nin ekranı kapalıyken de köprüye bağlı kalır,
 * LifeOS Launcher'daki sayfa oradan beslenir. Atölye açılınca ekran aynı motoru gösterir.
 */
object Motor {
    private val ana = Handler(Looper.getMainLooper())
    private var motor: FlutterEngine? = null
    var kanallar: Kanallar? = null
        private set

    /** Açık Atölye ekranı (yoksa null): izin, parmak izi ve başka uygulama açmak onu ister. */
    var etkinlik: MainActivity? = null

    /** Motoru verir, yoksa kurar. Ana iş parçacığında çağrılır. */
    fun al(baglam: Context): FlutterEngine = motor ?: run {
        val b = baglam.applicationContext
        Bildirimler.kanallariKur(b)
        FlutterEngine(b).also {
            motor = it
            kanallar = Kanallar(b, it)
        }
    }

    /** Ekran olmadan çalıştırır (launcher sayfası açıldı). Ekranla açılışta Dart'ı FlutterActivity başlatır. */
    fun uyandir(baglam: Context) {
        val m = al(baglam)
        if (!m.dartExecutor.isExecutingDart) m.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }

    private val bak = Runnable {
        if (etkinlik == null && !AtolyeServisi.calisiyor && !LauncherKapisi.dinleniyor) kapat()
    }

    /** Ekran kapandı, servis durdu ya da launcher ayrıldı: motoru kullanan kalmadıysa birazdan kapanır. */
    fun kapatmayiDusun(gecikme: Long = 1000) {
        ana.removeCallbacks(bak)
        ana.postDelayed(bak, gecikme)
    }

    private fun kapat() {
        val m = motor ?: return
        motor = null
        kanallar?.kapat()
        kanallar = null
        m.destroy()
    }
}

/** Dart'ın Android'e açılan kanalları. Termux ile konuşan tek yer de burasıdır: kurulu mu diye bakılır, öne getirilir,
 * kullanıcının izin verdiği RUN_COMMAND ile içinde komut çalıştırılır.
 * https://github.com/termux/termux-app/wiki/RUN_COMMAND-Intent
 */
class Kanallar(private val b: Context, private val motor: FlutterEngine) {
    private val termux = "com.termux"
    private val izin = "com.termux.permission.RUN_COMMAND"
    private val haberci = motor.dartExecutor.binaryMessenger
    val kanal = MethodChannel(haberci, "atolye/bildirim")
    val paylasim = Paylasim(b, haberci)
    val dosyalar = Dosyalar(b, haberci)
    private val uzakMedya = UzakMedya(motor)
    private val dikte = Dikte(b, haberci)
    private val yerel = YerelKanal(b, haberci)

    /** Dart'ın açılışta bir kez sorduğu niyetler; sorduktan sonra gelenler olay olarak gider. */
    private inner class Acilis {
        private val bekleyen = mutableMapOf<String, String>()
        private val soruldu = mutableSetOf<String>()

        fun al(ad: String): String? {
            soruldu += ad
            return bekleyen.remove(ad)
        }

        fun ver(ad: String, deger: String) {
            if (ad in soruldu) kanal.invokeMethod(ad, deger) else bekleyen[ad] = deger
        }
    }

    private val acilis = Acilis()

    /** Atölye ekranını açan niyet: bildirim, kısayol, widget düğmesi, paylaşım. [eski]: son uygulamalardan ya da
     * ekran yeniden kurulurken yinelenen niyet, komut ikinci kez gitmesin. */
    fun niyet(niyet: Intent?, eski: Boolean = false) {
        // Motor zaten çalışıyorsa yinelenen niyet kullanıcıyı bulunduğu yerden koparmasın.
        if (niyet == null || eski && motor.dartExecutor.isExecutingDart) return
        if (niyet.action == Bildirimler.SES) {
            if (!eski) acilis.ver("ses", "")
            return
        }
        val eylem = when (niyet.action) {
            AtolyeWidget.YENI -> "yeni"
            AtolyeWidget.ARA -> "ara"
            AtolyeWidget.KULLANIM -> "kullanim"
            AtolyeWidget.MASAUSTU -> "masaustu"
            AtolyeWidget.TERMINAL -> "terminal"
            LauncherKapisi.GEMINI -> "gemini"
            AtolyeWidget.KOMUT -> if (eski) null else AtolyeWidget.komut(b, niyet)?.let { "akisKomut:$it" }
            else -> null
        }
        if (eylem != null) return acilis.ver("eylem", eylem)
        if (paylasim.isle(niyet)) return
        niyet.getStringExtra(Bildirimler.EK_OTURUM)?.let { acilis.ver("acildi", it) }
    }

    private fun ac(niyet: Intent) =
        Motor.etkinlik?.startActivity(niyet) ?: b.startActivity(niyet.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    private val izinBekleyen = mutableMapOf<Int, MethodChannel.Result>()
    private var izinSirasi = 4720

    /** Verildiyse sormaz; ekran yoksa sorulamaz. */
    private fun izinIste(ad: String, sonuc: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(b, ad) == PackageManager.PERMISSION_GRANTED) return sonuc.success(true)
        val e = Motor.etkinlik ?: return sonuc.success(false)
        val kod = izinSirasi++
        izinBekleyen[kod] = sonuc
        ActivityCompat.requestPermissions(e, arrayOf(ad), kod)
    }

    fun izinSonucu(kod: Int, verildi: Boolean) {
        izinBekleyen.remove(kod)?.success(verildi)
    }

    /** Ekran kapandı: cevabı gelmeyecek izin soruları Dart'ta asılı kalmasın. */
    fun ekranKapandi() {
        dikte.kapat()
        izinBekleyen.values.toList().also { izinBekleyen.clear() }.forEach { it.success(false) }
    }

    fun kapat() {
        ekranKapandi()
        uzakMedya.kapat()
        dosyalar.kapat()
        yerel.kapat()
        LauncherKapisi.kopar(motor)
        Bildirimler.kanal = null
        AtolyeWidget.hepsiniGuncelle(b)
    }

    init {
        Pano(b, haberci)
        Duvar(b, haberci)
        EkranKanali(b, haberci, ::ac)
        Kilit.kanal(b, haberci)
        TelefonAraclari(b, haberci)
        LauncherKapisi.bagla(b, motor)
        kanal.apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "izinVar" -> result.success(bildirimIzniVar())
                    // Araç girişi bitti: üstteki tarayıcı sekmesi kapanır, Atölye öne gelir.
                    "oneGetir" -> {
                        Motor.etkinlik?.let {
                            it.startActivity(Intent(it, MainActivity::class.java).addFlags(
                                Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
                        }
                        result.success(null)
                    }
                    // Gemini sesi: mikrofon izni WebRTC'siz istenir (WebRTC sesi ahizeye alır)
                    "mikrofonIzni" -> izinIste(Manifest.permission.RECORD_AUDIO, result)
                    "yankiGidermeVar" ->
                        result.success(android.media.audiofx.AcousticEchoCanceler.isAvailable())
                    "izinIste" -> {
                        if (bildirimIzniVar()) result.success(true)
                        else izinIste(Manifest.permission.POST_NOTIFICATIONS, result)
                    }
                    "servis" -> try {
                        if (call.argument<Boolean>("calisiyor") == true) {
                            Uyandirma.ertelenen = null
                            AtolyeServisi.goster(
                                b,
                                call.argument<String>("baslik") ?: Dil.m(b, "Atölye açık", "Atölye is running"),
                                call.argument<String>("metin") ?: "",
                                call.argument<String>("oturum"),
                                call.argument<Boolean>("ilerleme") ?: true,
                                // Launcher sayfasından başlayan konuşma: mikrofonu pencere aldı, Dart birazdan bildirecek.
                                call.argument<Boolean>("ses") == true || LauncherKapisi.sesBekleniyor(),
                            )
                        } else {
                            val dur = {
                                b.stopService(Intent(b, AtolyeServisi::class.java))
                                Motor.kapatmayiDusun()
                            }
                            if (Uyandirma.suruyor) Uyandirma.ertelenen = dur else dur()
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        // ör. Android 12+ arka plandan ön plan servisi başlatmaya izin vermez
                        result.error("servis", e.message, null)
                    }
                    "goster" -> {
                        Bildirimler.goster(
                            b,
                            call.argument<Int>("kimlik") ?: 100,
                            call.argument<String>("baslik") ?: "Atölye",
                            call.argument<String>("metin") ?: "",
                            call.argument<String>("oturum"),
                            call.argument<Boolean>("onemli") ?: false,
                            call.argument<String>("rid"),
                        )
                        result.success(null)
                    }
                    "pilMuaf" -> {
                        val pm = b.getSystemService(android.os.PowerManager::class.java)
                        result.success(pm.isIgnoringBatteryOptimizations(b.packageName))
                    }
                    "pilIzniIste" -> {
                        try {
                            ac(
                                Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                                    .setData(android.net.Uri.parse("package:${b.packageName}")),
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "termuxPilAyari" -> {
                        // Termux'un uygulama bilgisi: oradan pil kullanımı "Kısıtlamasız" yapılır.
                        try {
                            ac(
                                Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                                    .setData(android.net.Uri.parse("package:com.termux")),
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "iptal" -> {
                        Bildirimler.iptal(b, call.argument<Int>("kimlik") ?: 0)
                        result.success(null)
                    }
                    "ekranVar" -> result.success(Motor.etkinlik != null)
                    "acilisOturumu" -> result.success(acilis.al("acildi"))
                    "acilisSes" -> result.success(acilis.al("ses") != null)
                    "acilisEylem" -> result.success(acilis.al("eylem"))
                    "widget" -> {
                        AtolyeWidget.kaydet(b, call.argument<String>("json") ?: "{}")
                        result.success(null)
                    }
                    "widgetAkis" -> {
                        AtolyeWidget.akisKaydet(b, call.argument<String>("json") ?: "{}")
                        result.success(null)
                    }
                    "medyaTusu" -> {
                        b.medyaTusu(call.argument<String>("komut") ?: "")
                        result.success(null)
                    }
                    "widgetListe" -> result.success(AtolyeWidget.liste(b))
                    "widgetOnizle" -> try {
                        result.success(
                            AtolyeWidget.onizle(
                                b, call.argument<String>("json") ?: "{}",
                                call.argument<Int>("kimlik") ?: 0, call.argument<String>("tur") ?: "kucuk",
                                call.argument<Double>("gen")!!.toFloat(), call.argument<Double>("yuk")!!.toFloat(),
                            )
                        )
                    } catch (e: Exception) {
                        result.error("cizilemedi", e.message, null)
                    }
                    "widgetTur" -> {
                        AtolyeWidget.turDegistir(
                            b, call.argument<Int>("kimlik") ?: 0, call.argument<String>("tur") ?: "",
                        )
                        result.success(null)
                    }
                    "widgetAyarAl" -> result.success(AtolyeWidget.ayarAl(b))
                    "widgetEkle" -> {
                        // Android 8+: başlatıcının "ana ekrana ekle" sorusu.
                        val yonetici = AppWidgetManager.getInstance(b)
                        val sinif = AtolyeWidget.sinif(call.argument<String>("tur"))
                        result.success(
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                yonetici.isRequestPinAppWidgetSupported &&
                                yonetici.requestPinAppWidget(
                                    android.content.ComponentName(b, sinif), null, null,
                                )
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        }
        Bildirimler.kanal = kanal
        MethodChannel(motor.dartExecutor.binaryMessenger, "atolye/termux")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "kurulu" -> result.success(kurulu())
                    "ac" -> {
                        val niyet = b.packageManager.getLaunchIntentForPackage(termux)
                        if (niyet == null) {
                            result.error("yok", Dil.m(b, "Termux kurulu değil", "Termux is not installed"), null)
                        } else {
                            ac(niyet.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            result.success(null)
                        }
                    }
                    "izinVar" -> result.success(izinVar())
                    "atolyeAyarlari" -> try {
                        ac(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${b.packageName}")))
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("acilamadi", e.message, null)
                    }
                    "marka" -> result.success(Cihaz.marka())
                    "baslatmaAyari" -> result.success(Cihaz.baslatmaAyari(b, ::ac))
                    "tarayicilar" -> result.success(Cihaz.tarayicilar(b))
                    "magazadaAc" -> result.success(Cihaz.magazadaAc(call.argument<String>("paket")!!, ::ac))
                    "adresAc" -> result.success(
                        Cihaz.adresAc(call.argument<String>("adres")!!, call.argument<String>("paket")!!, ::ac))
                    "abiler" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "surum" -> {
                        val bilgi = b.packageManager.getPackageInfo(b.packageName, 0)
                        val kod = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) bilgi.longVersionCode
                                  else @Suppress("DEPRECATION") bilgi.versionCode.toLong()
                        result.success(mapOf("kod" to kod, "ad" to (bilgi.versionName ?: "")))
                    }
                    "termuxAyarlari" -> {
                        try {
                            ac(
                                Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:$termux"),
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("acilamadi", e.message, null)
                        }
                    }
                    "kurulumIzniVar" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            b.packageManager.canRequestPackageInstalls()
                    )
                    "kurulumIzniAc" -> {
                        ac(
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:${b.packageName}"),
                            )
                        )
                        result.success(null)
                    }
                    "apkKur" -> {
                        try {
                            val dosya = File(call.argument<String>("yol")!!)
                            val adres = FileProvider.getUriForFile(b, "${b.packageName}.dosyalar", dosya)
                            ac(
                                Intent(Intent.ACTION_VIEW)
                                    .setDataAndType(adres, "application/vnd.android.package-archive")
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("kurulamadi", e.message, null)
                        }
                    }
                    "dosyaAc" -> try {
                        dosyaAc(File(call.argument<String>("yol")!!))
                        result.success(true)
                    } catch (_: ActivityNotFoundException) {
                        result.success(false)
                    } catch (e: Exception) {
                        result.error("acilamadi", e.message, null)
                    }
                    "izinIste" -> {
                        if (izinVar()) {
                            result.success(true)
                        } else if (!kurulu()) {
                            result.success(false)
                        } else {
                            izinIste(izin, result)
                        }
                    }
                    "calistir" -> {
                        try {
                            termuxtaCalistir(
                                b,
                                call.argument<String>("yol")!!,
                                call.argument<List<String>>("args") ?: emptyList(),
                                call.argument<Boolean>("arkaPlan") ?: true,
                                call.argument<String>("klasor"),
                            )
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("calistirilamadi", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** İnen dosyayı türüne uygun uygulamada açar; o türü açan yoksa bütün uygulamalar sorulur. */
    private fun dosyaAc(dosya: File) {
        val adres = FileProvider.getUriForFile(b, "${b.packageName}.dosyalar", dosya)
        val tur = MimeTypeMap.getSingleton().getMimeTypeFromExtension(dosya.extension.lowercase(Locale.ROOT))
        fun goster(tur: String) = ac(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(adres, tur)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        if (tur != null) {
            try {
                return goster(tur)
            } catch (_: ActivityNotFoundException) {
            }
        }
        goster("*/*")
    }

    private fun kurulu(): Boolean = try {
        b.packageManager.getPackageInfo(termux, 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    private fun izinVar(): Boolean =
        ContextCompat.checkSelfPermission(b, izin) == PackageManager.PERMISSION_GRANTED

    private fun bildirimIzniVar(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(b, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
}

/** Kullanıcının izin verdiği RUN_COMMAND ile Termux'ta komut çalıştırır. */
fun termuxtaCalistir(b: Context, yol: String, args: List<String>, arkaPlan: Boolean = true, klasor: String? = null) {
    val niyet = Intent().apply {
        setClassName("com.termux", "com.termux.app.RunCommandService")
        action = "com.termux.RUN_COMMAND"
        putExtra("com.termux.RUN_COMMAND_PATH", yol)
        putExtra("com.termux.RUN_COMMAND_ARGUMENTS", args.toTypedArray())
        putExtra("com.termux.RUN_COMMAND_BACKGROUND", arkaPlan)
        if (klasor != null) putExtra("com.termux.RUN_COMMAND_WORKDIR", klasor)
        // ön planda açılan oturuma geç (giriş ekranları için)
        putExtra("com.termux.RUN_COMMAND_SESSION_ACTION", "0")
    }
    ContextCompat.startForegroundService(b, niyet)
}

/** Sesle "durdur", "sonraki", "sesi aç": çalan uygulama ortam tuşuna basılmış gibi uyar. */
private fun Context.medyaTusu(komut: String) {
    val ses = getSystemService(Context.AUDIO_SERVICE) as AudioManager
    val yon = when (komut) {
        "ses_ac" -> AudioManager.ADJUST_RAISE
        "ses_kis" -> AudioManager.ADJUST_LOWER
        else -> null
    }
    if (yon != null) {
        repeat(2) { ses.adjustStreamVolume(AudioManager.STREAM_MUSIC, yon, AudioManager.FLAG_SHOW_UI) }
        return
    }
    val tus = when (komut) {
        "durdur" -> KeyEvent.KEYCODE_MEDIA_PAUSE
        "devam" -> KeyEvent.KEYCODE_MEDIA_PLAY
        "sonraki" -> KeyEvent.KEYCODE_MEDIA_NEXT
        "onceki" -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
        else -> return
    }
    ses.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, tus))
    ses.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, tus))
}
