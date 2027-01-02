package tr.com.lifeos.atolye

import android.Manifest.permission as Izin
import android.app.Activity
import android.app.DownloadManager
import android.app.PendingIntent
import android.app.WallpaperManager
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentProviderOperation
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.database.Cursor
import android.hardware.ConsumerIrManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.usb.UsbManager
import android.location.Location
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.nfc.NfcAdapter
import android.nfc.tech.Ndef
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.AlarmClock
import android.provider.CalendarContract
import android.provider.CallLog
import android.provider.ContactsContract
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.telephony.SmsManager
import android.telephony.TelephonyManager
import android.util.Base64
import android.webkit.MimeTypeMap
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.UUID

/**
 * Ajanların telefonda kullandığı araçlar (pano, kamera, konum, SMS, rehber, takvim, sensörler…). Termux:API gibi ayrı
 * bir uygulama gerekmez. İzni Android, o araç ilk kez istendiğinde sorar. Mesaj göndermeden ve aramadan önce köprü
 * kullanıcıya sorar. Dosya taşıyan işlerde içerik base64 gelir ve döner.
 */
class TelefonAraclari(private val b: Context, haberci: BinaryMessenger?) {
    private val ana = Handler(Looper.getMainLooper())
    private val isler = Executors.newCachedThreadPool { Thread(it, "atolye-arac").apply { isDaemon = true } }

    init {
        haberci?.let {
            MethodChannel(it, "atolye/araclar").setMethodCallHandler { c, r ->
                if (c.method == "iptal") {
                    durdur(c.argument<String>("rid")!!)
                    return@setMethodCallHandler r.success(null)
                }
                // Sırada beklerken gelen iptal de görülsün diye burada kaydedilir
                val is_ = c.argument<Any?>("_rid")?.takeIf { c.method == "yap" }?.let { rid ->
                    Is().also { synchronized(calisan) { calisan[rid.toString()] = it } }
                }
                isler.execute {
                    try {
                        val s: Any? = when (c.method) {
                            "cihaz" -> mapOf("kimlik" to kimlik(), "ad" to cihazAdi(b))
                            "yap" -> sureli(c.arguments<Map<String, Any?>>() ?: emptyMap(), is_)
                            "izinler" -> izinler()
                            "izinIste" -> { izinIste(c.argument<String>("grup")!!); izinler() }
                            else -> throw NoSuchMethodException(c.method)
                        }
                        ana.post { r.success(s) }
                    } catch (e: Throwable) {
                        ana.post { r.error("arac", e.message ?: e.javaClass.simpleName, null) }
                    }
                }
            }
        }
    }

    private fun kimlik(): String = b.getSharedPreferences("araclar", Context.MODE_PRIVATE).let { k ->
        synchronized(calisan) {
            k.getString("kimlik", null) ?: UUID.randomUUID().toString().also { k.edit().putString("kimlik", it).apply() }
        }
    }

    /** Köprünün beklediği süre dolunca ya da iş durdurulunca yarıda bırakılır; sonradan başlamaz. */
    private fun sureli(a: Map<String, Any?>, is_: Is?): Map<String, Any?> {
        val rid = a["_rid"]?.toString()
        if (rid == null || is_ == null) return yap(a)
        val dur = Runnable { durdur(rid) }
        ana.postDelayed(dur, ((a["_sure"] as? Number)?.toLong() ?: 210L) * 1000)
        try {
            synchronized(calisan) {
                if (is_.durdu) throw InterruptedException()
                is_.kol = Thread.currentThread()
            }
            suanki.set(is_)
            return yap(a)
        } catch (_: InterruptedException) {
            hata("İş durduruldu.", "The action was stopped.")
        } finally {
            ana.removeCallbacks(dur)
            suanki.remove()
            synchronized(calisan) { calisan.remove(rid) }
            Thread.interrupted() // iş parçacığı sonraki işe temiz başlar
        }
    }

    /** Geri alınamayan adımdan hemen önce. */
    private fun durdurulduMu() { if (Thread.interrupted()) throw InterruptedException() }

    /** Geri alınamayan adım: durdurma ya ondan önce gelir ve adım atılmaz ya da sonra. Başka kolda da atılabilir. */
    private fun kesin(is_: Is?, adim: () -> Unit) = synchronized(calisan) {
        if (is_?.durdu == true) throw InterruptedException()
        adim()
    }

    private fun m(tr: String, en: String) = Dil.m(b, tr, en)
    private fun hata(tr: String, en: String): Nothing = throw AracHatasi(m(tr, en))
    private inline fun <reified T> hizmet(): T = b.applicationContext.getSystemService(T::class.java)

    // --- izinler

    private fun var_(izin: String) = ContextCompat.checkSelfPermission(b, izin) == PackageManager.PERMISSION_GRANTED

    /** Android'in sorduğu izinler; konumda yaklaşık olan da yeter. */
    private fun grup(ad: String): List<String> = when (ad) {
        "kamera" -> listOf(Izin.CAMERA)
        "mikrofon" -> listOf(Izin.RECORD_AUDIO)
        "konum", "konum_tam" -> listOf(Izin.ACCESS_FINE_LOCATION, Izin.ACCESS_COARSE_LOCATION)
        "sms" -> listOf(Izin.SEND_SMS)
        "arama" -> listOf(Izin.CALL_PHONE, Izin.READ_CALL_LOG) // ayarlarda ikisi birden sorulur
        "ara" -> listOf(Izin.CALL_PHONE)
        "gecmis" -> listOf(Izin.READ_CALL_LOG)
        "rehber" -> listOf(Izin.READ_CONTACTS, Izin.WRITE_CONTACTS)
        "takvim" -> listOf(Izin.READ_CALENDAR, Izin.WRITE_CALENDAR)
        "hareket" -> if (Build.VERSION.SDK_INT >= 29) listOf(Izin.ACTIVITY_RECOGNITION) else emptyList()
        "dosyalar" -> if (Build.VERSION.SDK_INT < 30) listOf(Izin.READ_EXTERNAL_STORAGE, Izin.WRITE_EXTERNAL_STORAGE) else emptyList()
        else -> throw AracHatasi(ad)
    }

    private fun tamam(ad: String): Boolean = when (ad) {
        "dosyalar" -> if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager() else grup(ad).all(::var_)
        "ekran_ayari" -> Settings.System.canWrite(b)
        "konum" -> grup(ad).any(::var_)
        "arama" -> var_(Izin.CALL_PHONE)
        else -> grup(ad).all(::var_)
    }

    fun izinler(): Map<String, Boolean> = GRUPLAR.associateWith { runCatching { tamam(it) }.getOrDefault(false) }

    /** Ayar sayfasından açılan izinler: Android bunları pencereyle sormaz. */
    private fun ayarNiyeti(ad: String): Intent? {
        val paket = Uri.parse("package:${b.packageName}")
        return when {
            ad == "dosyalar" && Build.VERSION.SDK_INT >= 30 -> Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, paket)
            ad == "ekran_ayari" -> Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS, paket)
            else -> null
        }
    }

    private fun adi(ad: String) = when (ad) {
        "kamera" -> m("Kamera", "Camera"); "mikrofon" -> m("Mikrofon", "Microphone"); "konum" -> m("Konum", "Location")
        "konum_tam" -> m("Tam konum", "Precise location"); "ara" -> m("Telefon", "Phone"); "gecmis" -> m("Arama geçmişi", "Call log")
        "sms" -> "SMS"; "arama" -> m("Telefon", "Phone"); "rehber" -> m("Rehber", "Contacts"); "takvim" -> m("Takvim", "Calendar")
        "hareket" -> m("Fiziksel etkinlik", "Physical activity"); "dosyalar" -> m("Tüm dosyalara erişim", "All files access")
        else -> m("Sistem ayarlarını değiştirme", "Modify system settings")
    }

    fun izinIste(ad: String) {
        if (tamam(ad)) return
        val ayar = ayarNiyeti(ad)
        val neden = m("Atölye bir izin istiyor: ${adi(ad)}", "Atölye needs a permission: ${adi(ad)}")
        if (ayar == null) AracPenceresi.ile(b, neden, grup(ad)) { _, _ -> }
        else AracPenceresi.ile(b, neden) { p, _ ->
            p.runOnUiThread { runCatching { p.startActivity(ayar) }.onFailure { p.startActivity(Intent(Settings.ACTION_SETTINGS)) } }
            // Kullanıcı ayarı açınca geri beklenmez; açmadan dönerse hemen biter.
            AracPenceresi.bekle(3000) { !p.hasWindowFocus() }
            AracPenceresi.bekle(90_000) { tamam(ad) || p.hasWindowFocus() }
        }
        if (!tamam(ad)) hata("Kullanıcı \"${adi(ad)}\" iznini vermedi. Sonradan Atölye › Ayarlar › Telefon araçları'ndan verebilir.",
            "The user did not grant \"${adi(ad)}\". They can grant it later in Atölye › Settings › Phone tools.")
    }

    // --- işler

    private class Girdi(val a: Map<String, Any?>) {
        fun s(ad: String) = (a[ad] as? String)?.trim()?.ifEmpty { null }
        fun n(ad: String) = (a[ad] as? Number)?.toDouble() ?: (a[ad] as? String)?.toDoubleOrNull()
        fun b(ad: String) = a[ad] as? Boolean
        fun kac(varsayilan: Int = 20) = (n("sayi")?.toInt() ?: varsayilan).coerceIn(1, 200)
    }

    private fun Girdi.gerek(ad: String) = s(ad) ?: hata("\"$ad\" gerekli", "\"$ad\" is required")

    /** Bir aracı yapar; kamera, pano ve konum bitene kadar bekler. Ana iş parçacığında çağrılmaz. */
    fun yap(a: Map<String, Any?>): Map<String, Any?> {
        val g = Girdi(a)
        val neden = m("Ajan telefonunu kullanmak istiyor", "The agent wants to use your phone")
        return when (val ne = g.gerek("is")) {
            "durum" -> durum()
            "pano_oku" -> AracPenceresi.ile(b, neden) { _, _ -> metin(panoOku()) }
            "pano_yaz" -> { anaKolda { hizmet<ClipboardManager>().setPrimaryClip(ClipData.newPlainText("Atölye", g.gerek("metin"))) }; tamamdir() }
            "foto" -> foto(g, neden)
            "ses_kaydet" -> sesKaydet(g, neden)
            "dinle" -> dinle(g, neden)
            "konus" -> konus(g)
            "cal" -> sesli(neden) { cal(g) }
            "cal_dur" -> { calmayiBirak(); tamamdir() }
            "bildirim" -> bildir(g)
            "titre" -> titre(((g.n("sure") ?: 0.4) * 1000).toLong().coerceIn(20, 10_000))
            "fener" -> fener(g.b("acik") ?: true)
            "ses_duzeyi" -> sesli(neden) { sesDuzeyi(g) }
            "parlaklik" -> parlaklik(g)
            "duvar_kagidi" -> duvarKagidi(g)
            "konum" -> { izinIste("konum"); AracPenceresi.ile(b, neden, kesilir = true) { _, _ -> konum() } }
            "sensor" -> sensor(g)
            "wifi_tara" -> { izinIste("konum_tam"); AracPenceresi.ile(b, neden, kesilir = true) { _, _ -> wifiTara(g) } }
            "hucre" -> { izinIste("konum_tam"); AracPenceresi.ile(b, neden, kesilir = true) { _, _ -> hucre() } }
            "paylas" -> paylas(g, neden)
            "ac" -> ac(g, neden)
            "indir" -> indir(g)
            "alarm", "zamanlayici" -> saat(g, ne, neden)
            "sms_gonder" -> smsGonder(g, neden)
            "ara" -> ara(g, neden)
            "arama_gecmisi" -> { izinIste("gecmis"); aramaGecmisi(g) }
            "rehber" -> { izinIste("rehber"); rehber(g) }
            "rehber_ekle" -> { izinIste("rehber"); rehberEkle(g) }
            "takvim" -> { izinIste("takvim"); takvim(g) }
            "takvim_ekle" -> { izinIste("takvim"); takvimEkle(g) }
            "dosyalar" -> { izinIste("dosyalar"); dosyalar(g) }
            "dosya_al" -> { izinIste("dosyalar"); dosyaAl(g) }
            "dosya_koy" -> { izinIste("dosyalar"); dosyaKoy(g) }
            "dogrula" -> dogrula(g, neden)
            "nfc_oku" -> nfc(neden)
            "kizilotesi" -> kizilotesi(g)
            else -> hata("bilinmeyen iş: $ne", "unknown action: $ne")
        }
    }

    private fun metin(s: String) = mapOf<String, Any?>("metin" to s)
    private fun tamamdir() = metin(m("Yapıldı.", "Done."))
    private fun <T> anaKolda(is_: () -> T): T {
        if (Looper.myLooper() == Looper.getMainLooper()) return is_()
        val k = ArrayBlockingQueue<Result<T>>(1)
        val sahip = AtomicBoolean() // ya ana kol işi alır ya da bekleyen vazgeçer: vazgeçilen iş sonradan yapılmaz
        ana.post { if (sahip.compareAndSet(false, true)) k.add(runCatching(is_)) }
        try {
            (k.poll(20, TimeUnit.SECONDS) ?: if (sahip.compareAndSet(false, true)) null else k.poll(20, TimeUnit.SECONDS))?.let { return it.getOrThrow() }
        } catch (e: InterruptedException) {
            if (sahip.compareAndSet(false, true)) throw e
            // Ana kol işi almıştı (ör. arama başladı): olmamış gibi dönülmez
            k.poll(20, TimeUnit.SECONDS)?.let { return it.getOrThrow() }
            throw e
        }
        hata("Telefon yanıt vermedi", "The phone did not respond")
    }

    /** Android 17, ekranda olmayan ve servisi çalışmayan uygulamanın sesini hata vermeden engeller. */
    private fun <T> sesli(neden: String, yap: () -> T): T =
        if (Build.VERSION.SDK_INT < 37 || AtolyeServisi.calisiyor || AracPenceresi.onde()) yap()
        else AracPenceresi.ile(b, neden) { _, _ -> yap() }

    private fun tarih(ms: Long): String = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).format(Date(ms))

    private fun zaman(s: String): Long {
        for (b in listOf("yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd")) {
            runCatching { return SimpleDateFormat(b, Locale.US).apply { isLenient = false }.parse(s)!!.time }
        }
        hata("tarih YYYY-AA-GG SS:DD biçiminde olmalı: $s", "dates must look like YYYY-MM-DD HH:MM: $s")
    }

    @Suppress("DEPRECATION", "MissingPermission")
    private fun durum(): Map<String, Any?> {
        val s = ArrayList<String>()
        fun ekle(ad: String, v: () -> Any?) { runCatching(v).getOrNull()?.let { s += "$ad: $it" } }
        ekle(m("cihaz", "device")) { "${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE}" }
        ekle(m("pil", "battery")) {
            val p = b.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))!!
            val y = p.getIntExtra(BatteryManager.EXTRA_LEVEL, 0) * 100 / p.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
            val fis = if (p.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0) m("fişte", "plugged in") else m("fişte değil", "not plugged in")
            "%$y, $fis, ${p.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) / 10.0} °C"
        }
        ekle(m("ağ", "network")) {
            val cm = hizmet<ConnectivityManager>()
            val y = cm.getNetworkCapabilities(cm.activeNetwork)
            when {
                y == null -> m("bağlı değil", "not connected")
                y.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> {
                    val w = hizmet<WifiManager>().connectionInfo
                    "Wi-Fi, ${w.rssi} dBm, ${w.linkSpeed} Mbps"
                }
                y.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> m("mobil veri", "mobile data")
                else -> m("diğer", "other")
            } + if (y?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) ", VPN" else ""
        }
        ekle(m("operatör", "carrier")) { hizmet<TelephonyManager>().networkOperatorName.ifBlank { null } }
        val a = hizmet<AudioManager>()
        ekle(m("ses", "volume")) {
            SESLER.entries.joinToString { (ad, k) -> "$ad %${a.getStreamVolume(k) * 100 / a.getStreamMaxVolume(k).coerceAtLeast(1)}" } +
                when (a.ringerMode) { AudioManager.RINGER_MODE_SILENT -> m(", sessiz", ", silent"); AudioManager.RINGER_MODE_VIBRATE -> m(", titreşim", ", vibrate"); else -> "" }
        }
        ekle(m("parlaklık", "brightness")) { "%" + Settings.System.getInt(b.contentResolver, Settings.System.SCREEN_BRIGHTNESS) * 100 / 255 }
        ekle(m("ekran", "screen")) { b.resources.displayMetrics.let { "${it.widthPixels}x${it.heightPixels}" } }
        ekle(m("boş yer", "free space")) { "%.1f GB".format(Locale.US, StatFs(b.filesDir.path).availableBytes / 1e9) }
        ekle("USB") { hizmet<UsbManager>().deviceList.values.joinToString { it.productName ?: it.deviceName }.ifEmpty { null } }
        ekle(m("saat", "time")) { tarih(System.currentTimeMillis()) + " " + java.util.TimeZone.getDefault().id }
        return metin(s.joinToString("\n"))
    }

    private fun panoOku(): String = anaKolda {
        val k = hizmet<ClipboardManager>().primaryClip
        val p = (0 until (k?.itemCount ?: 0)).mapNotNull { k!!.getItemAt(it).coerceToText(b)?.toString() }.joinToString("\n")
        p.ifEmpty { m("Pano boş.", "The clipboard is empty.") }
    }

    private fun foto(g: Girdi, neden: String): Map<String, Any?> {
        izinIste("kamera")
        return AracPenceresi.ile(b, neden, metin = m("Ajan fotoğraf çekiyor…", "The agent is taking a photo…"), kesilir = true) { p, _ ->
            val (tam, kucuk) = Kamera(p).cek(g.s("kamera") == "on")
            mapOf("metin" to m("Fotoğraf çekildi.", "Photo taken."), "ad" to "foto.jpg", "dosya" to b64(tam), "veri" to b64(kucuk), "tur" to "image/jpeg")
        }
    }

    private fun b64(v: ByteArray) = Base64.encodeToString(v, Base64.NO_WRAP)

    @Suppress("DEPRECATION")
    private fun sesKaydet(g: Girdi, neden: String): Map<String, Any?> {
        izinIste("mikrofon")
        val sn = (g.n("sure") ?: 10.0).coerceIn(1.0, 300.0)
        val f = File(b.cacheDir, "arac_ses_${System.nanoTime()}.m4a")
        return AracPenceresi.ile(b, neden, metin = m("Ajan ses kaydediyor", "The agent is recording audio"), dugme = m("Bitir", "Stop")) { _, i ->
            val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(b) else MediaRecorder()
            try {
                r.setAudioSource(MediaRecorder.AudioSource.MIC)
                r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                r.setAudioEncodingBitRate(96_000)
                r.setAudioSamplingRate(44_100)
                r.setOutputFile(f.path)
                r.prepare()
                r.start()
                val bas = System.currentTimeMillis()
                i.birakildi.await((sn * 1000).toLong(), TimeUnit.MILLISECONDS)
                if (System.currentTimeMillis() - bas < 900) Thread.sleep(900) // daha kısası boş dosyadır
                r.stop()
                mapOf("metin" to m("Ses kaydedildi.", "Audio recorded.") + " ${(System.currentTimeMillis() - bas) / 1000} sn", "ad" to "ses.m4a", "dosya" to b64(f.readBytes()))
            } finally {
                r.release()
                f.delete()
            }
        }
    }

    private fun dinle(g: Girdi, neden: String): Map<String, Any?> {
        izinIste("mikrofon")
        if (!SpeechRecognizer.isRecognitionAvailable(b)) hata("Bu telefonda konuşma tanıma yok.", "This phone has no speech recognition.")
        return AracPenceresi.ile(b, neden, metin = m("Ajan seni dinliyor, konuş", "The agent is listening, speak"), dugme = m("Bitir", "Stop")) { _, i ->
            val k = ArrayBlockingQueue<Result<String>>(1)
            val t = anaKolda {
                SpeechRecognizer.createSpeechRecognizer(b).apply {
                    setRecognitionListener(object : RecognitionListener {
                        override fun onResults(v: Bundle?) { k.offer(Result.success(v?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty())) }
                        override fun onError(e: Int) {
                            k.offer(if (e == SpeechRecognizer.ERROR_NO_MATCH || e == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) Result.success("")
                                else Result.failure(AracHatasi(m("Konuşma tanınamadı (hata $e).", "Speech recognition failed (error $e)."))))
                        }
                        override fun onReadyForSpeech(v: Bundle?) {}
                        override fun onBeginningOfSpeech() {}
                        override fun onRmsChanged(v: Float) {}
                        override fun onBufferReceived(v: ByteArray?) {}
                        override fun onEndOfSpeech() {}
                        override fun onPartialResults(v: Bundle?) {}
                        override fun onEvent(t: Int, v: Bundle?) {}
                    })
                    startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE, g.s("dil") ?: m("tr-TR", "en-US")))
                }
            }
            try {
                val son = System.currentTimeMillis() + 60_000
                var y: Result<String>? = null
                var bitirildi = false
                while (y == null && System.currentTimeMillis() < son) {
                    y = k.poll(200, TimeUnit.MILLISECONDS)
                    if (!bitirildi && i.birakildi.count == 0L) { bitirildi = true; ana.post { t.stopListening() } }
                }
                val s = (y ?: hata("Konuşma duyulmadı.", "No speech was heard.")).getOrThrow()
                metin(s.ifEmpty { m("Konuşma duyulmadı.", "No speech was heard.") })
            } finally {
                ana.post { t.destroy() }
            }
        }
    }

    private fun konus(g: Girdi): Map<String, Any?> {
        val soz = g.gerek("metin").take(TextToSpeech.getMaxSpeechInputLength() - 1)
        val acildi = ArrayBlockingQueue<Int>(1)
        val bitti = CountDownLatch(1)
        val t = anaKolda { TextToSpeech(b.applicationContext) { acildi.offer(it) } }
        try {
            if (acildi.poll(10, TimeUnit.SECONDS) != TextToSpeech.SUCCESS) hata("Telefonun sesli okuma motoru açılamadı.", "The phone's text-to-speech engine could not start.")
            val dil = Locale.forLanguageTag(g.s("dil") ?: m("tr-TR", "en-US"))
            if (t.setLanguage(dil) < TextToSpeech.LANG_AVAILABLE) hata("Sesli okuma bu dili bilmiyor: ${dil.toLanguageTag()}", "Text-to-speech does not support ${dil.toLanguageTag()}")
            t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(u: String?) {}
                override fun onDone(u: String?) = bitti.countDown()
                @Deprecated("eski") override fun onError(u: String?) = bitti.countDown()
            })
            t.speak(soz, TextToSpeech.QUEUE_FLUSH, null, "atolye")
            bitti.await(100, TimeUnit.SECONDS)
            return tamamdir()
        } finally {
            t.shutdown()
        }
    }

    private fun cal(g: Girdi): Map<String, Any?> {
        calmayiBirak()
        val p = MediaPlayer()
        try {
            p.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            if (g.s("adres") != null) p.setDataSource(b, Uri.parse(g.s("adres")))
            else p.setDataSource(gelen(g).path)
            val hazir = ArrayBlockingQueue<Boolean>(2)
            p.setOnPreparedListener { hazir.offer(true) }
            p.setOnErrorListener { _, _, _ -> hazir.offer(false); calmayiBirak(p); true }
            p.setOnCompletionListener { calmayiBirak(p) }
            p.prepareAsync()
            if (hazir.poll(30, TimeUnit.SECONDS) != true) throw java.io.IOException(m("açılamadı", "could not be opened"))
            synchronized(calanKilidi) {
                calmayiBirak()
                calan = p
                p.start()
            }
            Thread.sleep(300)
            val caldi = synchronized(calanKilidi) { calan !== p || p.isPlaying } // bitmiş ya da yerine başkası gelmiş olabilir
            if (!caldi) throw java.io.IOException(m("Android sesi başlatmadı", "Android did not start playback"))
        } catch (e: Exception) {
            calmayiBirak(p)
            runCatching { p.release() }
            if (e is InterruptedException || e is AracHatasi) throw e
            hata("Ses çalınamadı: ${e.message}", "Could not play the audio: ${e.message}")
        }
        return metin(m("Çalıyor.", "Playing."))
    }

    /** [yalniz] verilirse yalnız o çalıyorsa. */
    private fun calmayiBirak(yalniz: MediaPlayer? = null) = synchronized(calanKilidi) {
        calan?.takeIf { yalniz == null || it === yalniz }?.let { calan = null; runCatching { it.release() } }
        Unit
    }

    /** Köprüden gelen dosya; paylaşılan uygulama okuyabilsin diye önbellekte durur, sonrakinde eskileri silinir. */
    private fun gelen(g: Girdi): File {
        val veri = g.s("dosya") ?: hata("dosya gerekli", "a file is required")
        val k = File(b.cacheDir, "araclar").apply { mkdirs() }
        k.listFiles()?.filter { System.currentTimeMillis() - it.lastModified() > 3_600_000 }?.forEach { it.deleteRecursively() }
        val ad = File(g.s("ad") ?: "dosya").name.ifEmpty { "dosya" }
        return File(File(k, System.nanoTime().toString()).apply { mkdirs() }, ad).apply { writeBytes(Base64.decode(veri, Base64.DEFAULT)) }
    }

    private fun bildir(g: Girdi): Map<String, Any?> {
        if (!NotificationManagerCompat.from(b).areNotificationsEnabled()) hata("Atölye'nin bildirim izni kapalı.", "Atölye's notifications are turned off.")
        val metni = g.gerek("metin")
        try {
            NotificationManagerCompat.from(b).notify(4800 + (sayac++ % 20), NotificationCompat.Builder(b, Bildirimler.KANAL_OLAYLAR)
                .setSmallIcon(R.drawable.ic_bildirim).setContentTitle(g.s("baslik") ?: "Atölye").setContentText(metni)
                .setStyle(NotificationCompat.BigTextStyle().bigText(metni)).setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH).setContentIntent(Bildirimler.acmaNiyeti(b, null, 4801)).build())
        } catch (_: SecurityException) {}
        return tamamdir()
    }

    @Suppress("DEPRECATION")
    private fun titre(ms: Long): Map<String, Any?> {
        val v = b.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        if (!v.hasVibrator()) hata("Bu cihaz titreşmiyor.", "This device cannot vibrate.")
        if (Build.VERSION.SDK_INT >= 26) v.vibrate(VibrationEffect.createOneShot(ms, VibrationEffect.DEFAULT_AMPLITUDE)) else v.vibrate(ms)
        return tamamdir()
    }

    private fun fener(acik: Boolean): Map<String, Any?> {
        val c = hizmet<CameraManager>()
        val id = c.cameraIdList.firstOrNull { c.getCameraCharacteristics(it).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true }
            ?: hata("Bu cihazda fener yok.", "This device has no flashlight.")
        try { c.setTorchMode(id, acik) } catch (_: Exception) { hata("Fener şu an kullanılamıyor (kamera açık olabilir).", "The flashlight is busy (the camera may be open).") }
        return tamamdir()
    }

    private fun yuzde(g: Girdi) = (g.n("yuzde") ?: hata("\"yuzde\" gerekli (0-100)", "\"yuzde\" is required (0-100)")).toInt().coerceIn(0, 100)

    private fun sesDuzeyi(g: Girdi): Map<String, Any?> {
        val a = hizmet<AudioManager>()
        val k = SESLER[g.s("tur") ?: "muzik"] ?: hata("tur: ${SESLER.keys.joinToString()}", "tur: ${SESLER.keys.joinToString()}")
        val hedef = Math.round(a.getStreamMaxVolume(k) * yuzde(g) / 100f)
        try { a.setStreamVolume(k, hedef, 0) }
        catch (_: SecurityException) { hata("Rahatsız Etmeyin açıkken Android bu sesi değiştirtmiyor.", "Android does not allow this while Do Not Disturb is on.") }
        Thread.sleep(150)
        // Bazı seslerin en küçüğü 1'dir
        if (Math.abs(a.getStreamVolume(k) - hedef) > 1) hata("Android ses düzeyini değiştirtmedi.", "Android did not allow the volume change.")
        return tamamdir()
    }

    private fun parlaklik(g: Girdi): Map<String, Any?> {
        val y = yuzde(g)
        izinIste("ekran_ayari")
        Settings.System.putInt(b.contentResolver, Settings.System.SCREEN_BRIGHTNESS_MODE, Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL)
        Settings.System.putInt(b.contentResolver, Settings.System.SCREEN_BRIGHTNESS, (y * 255 / 100).coerceAtLeast(1))
        return tamamdir()
    }

    private fun duvarKagidi(g: Girdi): Map<String, Any?> {
        val yer = when (g.s("yer")) { "ana" -> WallpaperManager.FLAG_SYSTEM; "kilit" -> WallpaperManager.FLAG_LOCK; else -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK }
        val f = gelen(g)
        try { f.inputStream().use { WallpaperManager.getInstance(b).setStream(it, null, true, yer) } } finally { f.delete() }
        return tamamdir()
    }

    @Suppress("MissingPermission", "DEPRECATION")
    private fun konum(): Map<String, Any?> {
        val lm = hizmet<LocationManager>()
        val acik = lm.getProviders(true).filter { it != LocationManager.PASSIVE_PROVIDER && (it != LocationManager.GPS_PROVIDER || var_(Izin.ACCESS_FINE_LOCATION)) }
        if (acik.isEmpty()) hata("Telefonun konumu kapalı; kullanıcı açmalı.", "Location is turned off on the phone; the user must turn it on.")
        val k = ArrayBlockingQueue<Location>(8)
        val dur = CancellationSignal()
        // Kısa yazılışı Android 11'den öncekilerde öteki çağrılar gelince uygulamayı düşürür
        val dinleyici = object : android.location.LocationListener {
            override fun onLocationChanged(l: Location) { k.offer(l) }
            @Deprecated("Android 10 ve öncesi") override fun onStatusChanged(p: String?, s: Int, e: Bundle?) {}
            override fun onProviderEnabled(p: String) {}
            override fun onProviderDisabled(p: String) {}
        }
        var en: Location?
        try {
            for (s in acik) anaKolda {
                runCatching {
                    if (Build.VERSION.SDK_INT >= 30) lm.getCurrentLocation(s, dur, b.mainExecutor) { if (it != null) k.offer(it) }
                    else lm.requestSingleUpdate(s, dinleyici, Looper.getMainLooper())
                }
            }
            en = k.poll(25, TimeUnit.SECONDS)
            // İlk gelen kaba olabilir: birkaç saniye daha iyisi beklenir.
            val son = System.currentTimeMillis() + 4000
            while (en != null && en.accuracy > 30) en = (k.poll((son - System.currentTimeMillis()).coerceAtLeast(0), TimeUnit.MILLISECONDS) ?: break).let { y -> if (y.accuracy < en.accuracy) y else en }
        } finally {
            dur.cancel()
            lm.removeUpdates(dinleyici)
        }
        val y = en ?: acik.mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }
            ?: hata("Konum bulunamadı (kapalı yerde olabilir).", "Location could not be determined (possibly indoors).")
        return metin("${y.latitude}, ${y.longitude} (±${y.accuracy.toInt()} m, ${tarih(y.time)})\nhttps://maps.google.com/?q=${y.latitude},${y.longitude}")
    }

    private fun sensor(g: Girdi): Map<String, Any?> {
        val sm = hizmet<SensorManager>()
        val hepsi = sm.getSensorList(Sensor.TYPE_ALL).filter { it.reportingMode != Sensor.REPORTING_MODE_ONE_SHOT }.distinctBy { it.stringType }
        val ad = g.s("ad") ?: return metin(hepsi.joinToString("\n") { "${it.stringType.substringAfterLast('.')}: ${it.name}" })
        val s = hepsi.firstOrNull { it.stringType.substringAfterLast('.').equals(ad, true) } ?: hepsi.firstOrNull { it.stringType.contains(ad, true) || it.name.contains(ad, true) }
            ?: hata("Sensör yok: $ad. Adı vermeden çağırınca liste gelir.", "No such sensor: $ad. Call without a name for the list.")
        if (s.type == Sensor.TYPE_STEP_COUNTER || s.type == Sensor.TYPE_STEP_DETECTOR || s.type == Sensor.TYPE_HEART_RATE) izinIste("hareket")
        val k = ArrayBlockingQueue<List<Float>>(1)
        val d = object : SensorEventListener {
            override fun onSensorChanged(e: SensorEvent) { k.offer(e.values.toList()) }
            override fun onAccuracyChanged(s: Sensor?, n: Int) {}
        }
        sm.registerListener(d, s, SensorManager.SENSOR_DELAY_UI, ana)
        try {
            val v = k.poll(6, TimeUnit.SECONDS) ?: hata("Sensör değer vermedi: ${s.name}", "The sensor gave no value: ${s.name}")
            return metin("${s.name}: ${v.joinToString()}")
        } finally {
            sm.unregisterListener(d)
        }
    }

    @Suppress("MissingPermission", "DEPRECATION")
    private fun wifiTara(g: Girdi): Map<String, Any?> {
        val w = hizmet<WifiManager>()
        if (!w.isWifiEnabled) hata("Wi-Fi kapalı.", "Wi-Fi is off.")
        if (w.startScan()) Thread.sleep(3500)
        val l = w.scanResults.sortedByDescending { it.level }.take(g.kac(30))
        if (l.isEmpty()) hata("Ağ bulunamadı; telefonun konumu kapalıysa Android listeyi vermez.", "No networks found; Android hides the list while location is off.")
        return metin(l.joinToString("\n") { "${it.SSID.ifEmpty { m("(gizli)", "(hidden)") }}  ${it.level} dBm  ${it.frequency} MHz  ${it.capabilities}" })
    }

    @Suppress("MissingPermission")
    private fun hucre(): Map<String, Any?> = metin(hizmet<TelephonyManager>().allCellInfo.orEmpty().joinToString("\n") { it.toString().take(400) }
        .ifEmpty { m("Hücre bilgisi yok.", "No cell information.") })

    private fun tur(f: File) = MimeTypeMap.getSingleton().getMimeTypeFromExtension(f.extension.lowercase(Locale.ROOT)) ?: "application/octet-stream"
    private fun adresi(f: File): Uri = FileProvider.getUriForFile(b, "${b.packageName}.dosyalar", f)

    /** Başka bir uygulamayı açar; Android bunu yalnız ekrandaki uygulamaya yaptırır. */
    private fun baslat(neden: String, n: Intent) {
        val is_ = suanki.get()
        fun dene(a: Activity) = try { kesin(is_) { a.startActivity(n) } } catch (_: android.content.ActivityNotFoundException) {
            hata("Bunu açacak uygulama yok.", "No app can open this.")
        }
        val e = Motor.etkinlik
        if (e != null && AracPenceresi.onde()) anaKolda { dene(e) }
        else AracPenceresi.ile(b, neden) { p, _ -> anaKolda { dene(p) } }
    }

    private fun paylas(g: Girdi, neden: String): Map<String, Any?> {
        val n = Intent(Intent.ACTION_SEND).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        g.s("metin")?.let { n.putExtra(Intent.EXTRA_TEXT, it) }
        if (g.s("dosya") != null) gelen(g).let { f ->
            n.setType(tur(f)).putExtra(Intent.EXTRA_STREAM, adresi(f))
            n.clipData = ClipData.newRawUri(f.name, adresi(f))
        } else { n.type = "text/plain"; g.gerek("metin") }
        baslat(neden, Intent.createChooser(n, null).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        return metin(m("Paylaşma penceresi açıldı; nereye gideceğini kullanıcı seçer.", "The share sheet is open; the user picks where it goes."))
    }

    private fun ac(g: Girdi, neden: String): Map<String, Any?> {
        val adres = g.s("adres")
        val n = if (adres != null) {
            val u = Uri.parse(if (':' in adres) adres else "https://$adres")
            if (u.scheme in setOf("file", "content", "intent")) hata("Bu adres açılamaz.", "This address cannot be opened.")
            Intent(Intent.ACTION_VIEW, u)
        } else gelen(g).let { Intent(Intent.ACTION_VIEW).setDataAndType(adresi(it), tur(it)).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        baslat(neden, n)
        return metin(m("Açıldı.", "Opened."))
    }

    private fun indir(g: Girdi): Map<String, Any?> {
        val u = Uri.parse(g.gerek("adres"))
        if (u.scheme != "https" && u.scheme != "http") hata("Yalnız http(s) adresi iner.", "Only http(s) addresses can be downloaded.")
        val ad = File(g.s("ad") ?: u.lastPathSegment ?: "indirilen").name.ifEmpty { "indirilen" }
        if (Build.VERSION.SDK_INT < 29) izinIste("dosyalar")
        hizmet<DownloadManager>().enqueue(DownloadManager.Request(u).setTitle(ad)
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
            .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, ad))
        return metin(m("İndirme başladı: İndirilenler/$ad", "Download started: Download/$ad"))
    }

    private fun saat(g: Girdi, ne: String, neden: String): Map<String, Any?> {
        val n = if (ne == "alarm") {
            val (s, d) = Regex("^(\\d{1,2}):(\\d{2})$").find(g.gerek("saat"))?.destructured ?: hata("saat SS:DD olmalı", "the time must be HH:MM")
            if (s.toInt() > 23 || d.toInt() > 59) hata("saat SS:DD olmalı", "the time must be HH:MM")
            Intent(AlarmClock.ACTION_SET_ALARM).putExtra(AlarmClock.EXTRA_HOUR, s.toInt()).putExtra(AlarmClock.EXTRA_MINUTES, d.toInt())
        } else Intent(AlarmClock.ACTION_SET_TIMER).putExtra(AlarmClock.EXTRA_LENGTH, (g.n("sure") ?: hata("\"sure\" (saniye) gerekli", "\"sure\" (seconds) is required")).toInt().coerceIn(1, 86_400))
        g.s("metin")?.let { n.putExtra(AlarmClock.EXTRA_MESSAGE, it) }
        baslat(neden, n.putExtra(AlarmClock.EXTRA_SKIP_UI, true))
        return metin(m("Saat uygulamasına iletildi.", "Sent to the clock app."))
    }

    // --- mesajlar, aramalar, rehber, takvim

    private fun <T> sorgu(u: Uri, alanlar: List<String>, kosul: String?, degerler: List<String>, sirala: String?, kac: Int, al: (Cursor) -> T): List<T> {
        val l = ArrayList<T>()
        b.contentResolver.query(u, alanlar.toTypedArray(), kosul, degerler.toTypedArray(), sirala)?.use { c ->
            while (l.size < kac && c.moveToNext()) l += al(c)
        }
        return l
    }

    private fun liste(l: List<String>) = metin(if (l.isEmpty()) m("Kayıt yok.", "Nothing found.") else l.joinToString("\n"))

    private fun kisi(no: String?): String {
        if (no.isNullOrEmpty()) return "?"
        if (!var_(Izin.READ_CONTACTS)) return no
        val u = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(no))
        return runCatching { sorgu(u, listOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, emptyList(), null, 1) { it.getString(0) }.firstOrNull() }
            .getOrNull()?.let { "$it ($no)" } ?: no
    }

    private fun telefonlu() {
        if (!b.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY)) hata("Bu cihazda telefon hattı yok.", "This device has no phone line.")
    }

    /** Numaranın ülke kodundan bağımsız sonu. */
    private fun sonu(no: String) = no.filter(Char::isDigit).takeLast(10)

    @Suppress("DEPRECATION")
    private fun smsGonder(g: Girdi, neden: String): Map<String, Any?> {
        telefonlu()
        val no = g.gerek("numara").filter { it.isDigit() || it == '+' }
        if (no.length < 3) hata("geçerli bir numara gerekli", "a valid number is required")
        g.gerek("metin")
        try { izinIste("sms") } catch (_: AracHatasi) {
            baslat(neden, Intent(Intent.ACTION_SENDTO, Uri.fromParts("smsto", no, null)).putExtra("sms_body", g.gerek("metin")))
            return metin(m("SMS izni verilmedi: mesaj GÖNDERİLMEDİ, mesaj uygulamasında hazır yazılı duruyor; gönderme düğmesine kullanıcı basmalı.",
                "No SMS permission: the message was NOT sent, it is ready as a draft in the messaging app; the user must press send."))
        }
        val sm = if (Build.VERSION.SDK_INT >= 31) b.getSystemService(SmsManager::class.java) else SmsManager.getDefault()
        val parcalar = sm.divideMessage(g.gerek("metin"))
        val k = ArrayBlockingQueue<Int>(parcalar.size)
        var gonderildi = false
        val ad = "${b.packageName}.SMS_GITTI.${System.nanoTime()}"
        val alici = object : BroadcastReceiver() { override fun onReceive(c: Context, n: Intent) { k.offer(resultCode) } }
        ContextCompat.registerReceiver(b, alici, IntentFilter(ad), ContextCompat.RECEIVER_NOT_EXPORTED)
        try {
            val gitti = ArrayList(parcalar.indices.map {
                PendingIntent.getBroadcast(b, it, Intent(ad).setPackage(b.packageName), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT)
            })
            durdurulduMu()
            kesin(suanki.get()) {
                sm.sendMultipartTextMessage(no, null, parcalar, gitti, null)
                gonderildi = true
            }
            var giden = 0
            var sorun: Int? = null
            val son = System.currentTimeMillis() + 90_000
            repeat(parcalar.size) {
                val s = k.poll((minOf(son, System.currentTimeMillis() + 40_000) - System.currentTimeMillis()).coerceAtLeast(0), TimeUnit.MILLISECONDS)
                    ?: return metin(m("Gönderildi ama şebekeden onay gelmedi; yeniden gönderme, kullanıcıya baktır.",
                        "Sent, but the network did not confirm; do not resend, ask the user to check."))
                if (s == Activity.RESULT_OK) giden++ else sorun = s
            }
            if (sorun != null && giden == 0) hata("SMS gönderilemedi (hata $sorun).", "The SMS could not be sent (error $sorun).")
            if (sorun != null) return metin(m("Uzun SMS'in yalnız bir bölümü gitti ($giden/${parcalar.size}, hata $sorun). Kendiliğinden yeniden gönderme; kullanıcıya sor.",
                "Only part of the long SMS was sent ($giden/${parcalar.size}, error $sorun). Do not resend on your own; ask the user."))
            return metin(m("SMS gönderildi: ${kisi(no)}", "SMS sent: ${kisi(no)}"))
        } catch (e: InterruptedException) {
            if (!gonderildi) throw e
            return metin(m("SMS gönderildi ama sonucu beklenirken durduruldu; yeniden gönderme, kullanıcıya baktır.",
                "The SMS was sent but stopped while waiting for the result; do not resend, ask the user to check."))
        } finally {
            b.unregisterReceiver(alici)
        }
    }

    private fun ara(g: Girdi, neden: String): Map<String, Any?> {
        telefonlu()
        val no = g.gerek("numara")
        try { izinIste("ara") } catch (_: AracHatasi) {
            baslat(neden, Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", no, null)))
            return metin(m("Arama izni verilmedi: numara telefon uygulamasında yazılı duruyor; aramayı kullanıcı başlatmalı.",
                "No call permission: the number is ready in the phone app; the user must start the call."))
        }
        durdurulduMu()
        baslat(neden, Intent(Intent.ACTION_CALL, Uri.fromParts("tel", no, null)))
        return metin(m("Aranıyor: ${kisi(no)}", "Calling: ${kisi(no)}"))
    }

    private fun aramaGecmisi(g: Girdi): Map<String, Any?> = liste(sorgu(CallLog.Calls.CONTENT_URI,
        listOf(CallLog.Calls.NUMBER, CallLog.Calls.DATE, CallLog.Calls.TYPE, CallLog.Calls.DURATION), null, emptyList(), "date DESC", g.kac()) {
        val t = when (it.getInt(2)) { CallLog.Calls.INCOMING_TYPE -> m("gelen", "incoming"); CallLog.Calls.OUTGOING_TYPE -> m("giden", "outgoing"); CallLog.Calls.MISSED_TYPE -> m("cevapsız", "missed"); else -> m("diğer", "other") }
        "${tarih(it.getLong(1))}  $t  ${kisi(it.getString(0))}  ${it.getLong(3)} sn"
    })

    private fun rehber(g: Girdi): Map<String, Any?> {
        val a = g.s("ara")
        val t = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        val rakam = a?.filter(Char::isDigit).orEmpty()
        val kosul = if (a == null) null else "display_name LIKE ?" + if (rakam.length >= 4) " OR data4 LIKE ? OR data1 LIKE ?" else ""
        return liste(sorgu(t, listOf("display_name", "data1"), kosul, if (a == null) emptyList() else listOf("%$a%") + if (rakam.length >= 4) listOf("%${sonu(a)}", "%$a%") else emptyList(),
            "display_name COLLATE LOCALIZED", g.kac(50)) { "${it.getString(0)}: ${it.getString(1)}" }.distinct())
    }

    private fun rehberEkle(g: Girdi): Map<String, Any?> {
        val (ad, no) = g.gerek("ad") to g.gerek("numara")
        val d = ContactsContract.Data.CONTENT_URI
        fun satir(tur: String, vararg v: Pair<String, Any>) = ContentProviderOperation.newInsert(d)
            .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0).withValue(ContactsContract.Data.MIMETYPE, tur)
            .apply { v.forEach { withValue(it.first, it.second) } }.build()
        b.contentResolver.applyBatch(ContactsContract.AUTHORITY, arrayListOf(
            ContentProviderOperation.newInsert(ContactsContract.RawContacts.CONTENT_URI).withValue("account_type", null).withValue("account_name", null).build(),
            satir(ContactsContract.CommonDataKinds.StructuredName.CONTENT_ITEM_TYPE, ContactsContract.CommonDataKinds.StructuredName.DISPLAY_NAME to ad),
            satir(ContactsContract.CommonDataKinds.Phone.CONTENT_ITEM_TYPE, ContactsContract.CommonDataKinds.Phone.NUMBER to no,
                ContactsContract.CommonDataKinds.Phone.TYPE to ContactsContract.CommonDataKinds.Phone.TYPE_MOBILE)))
        return metin(m("Rehbere eklendi: $ad", "Added to contacts: $ad"))
    }

    private fun takvim(g: Girdi): Map<String, Any?> {
        val bas = g.s("bas")?.let(::zaman) ?: System.currentTimeMillis()
        val son = g.s("son")?.let(::zaman) ?: (bas + 7 * 86_400_000L)
        val u = CalendarContract.Instances.CONTENT_URI.buildUpon().also { ContentUris.appendId(it, bas); ContentUris.appendId(it, son) }.build()
        return liste(sorgu(u, listOf("begin", "end", "title", "eventLocation", "allDay"), g.s("ara")?.let { "title LIKE ?" }, listOfNotNull(g.s("ara")?.let { "%$it%" }), "begin ASC", g.kac(50)) {
            val gun = it.getInt(4) == 1
            (if (gun) SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }.format(Date(it.getLong(0)))
            else "${tarih(it.getLong(0))}–${tarih(it.getLong(1)).takeLast(5)}") + "  ${it.getString(2).orEmpty()}" + (it.getString(3)?.ifEmpty { null }?.let { y -> " ($y)" } ?: "")
        })
    }

    private fun takvimEkle(g: Girdi): Map<String, Any?> {
        val ad = g.gerek("baslik")
        val bas = zaman(g.gerek("bas"))
        val son = g.s("son")?.let(::zaman) ?: (bas + 3_600_000)
        if (son <= bas) hata("bitiş başlangıçtan sonra olmalı", "the end must be after the start")
        val c = sorgu(CalendarContract.Calendars.CONTENT_URI, listOf("_id", "calendar_displayName"), "calendar_access_level >= 500 AND visible = 1", emptyList(), "isPrimary DESC, _id ASC", 1) {
            it.getLong(0) to it.getString(1).orEmpty()
        }.firstOrNull() ?: hata("Telefonda yazılabilir takvim yok.", "The phone has no writable calendar.")
        val u = b.contentResolver.insert(CalendarContract.Events.CONTENT_URI, ContentValues().apply {
            put("calendar_id", c.first); put("title", ad); put("dtstart", bas); put("dtend", son)
            put("eventTimezone", java.util.TimeZone.getDefault().id)
            g.s("metin")?.let { put("description", it) }
            g.s("konum")?.let { put("eventLocation", it) }
        }) ?: hata("Takvime eklenemedi.", "Could not add to the calendar.")
        b.contentResolver.insert(CalendarContract.Reminders.CONTENT_URI, ContentValues().apply {
            put("event_id", ContentUris.parseId(u)); put("minutes", (g.n("hatirlat")?.toInt() ?: 10).coerceIn(0, 40_320)); put("method", 1)
        })
        return metin(m("Takvime eklendi (${c.second}): $ad, ${tarih(bas)}", "Added to calendar (${c.second}): $ad, ${tarih(bas)}"))
    }

    // --- telefonun dosyaları (bilgisayardaki ajan için; telefondaki ajan /sdcard'ı doğrudan okur)

    @Suppress("DEPRECATION")
    private val depo get() = Environment.getExternalStorageDirectory().canonicalFile

    private fun yol(g: Girdi): File {
        val y = (g.s("yol") ?: "").removePrefix("/sdcard").removePrefix(depo.path).trimStart('/')
        val f = File(depo, y).canonicalFile
        if (f != depo && !f.path.startsWith(depo.path + "/")) hata("yol telefonun deposunda olmalı", "the path must be in the phone's storage")
        return f
    }

    private fun dosyalar(g: Girdi): Map<String, Any?> {
        val k = yol(g)
        val l = k.listFiles() ?: hata("Klasör yok: /sdcard/${k.path.removePrefix(depo.path).trimStart('/')}", "No such folder")
        return liste(l.sortedByDescending { it.lastModified() }.filter { g.s("ara")?.let { a -> it.name.contains(a, true) } ?: !it.name.startsWith(".") }.take(g.kac(60))
            .map { "${tarih(it.lastModified())}  ${if (it.isDirectory) m("klasör", "folder") else "${it.length()} B"}  /sdcard${it.path.removePrefix(depo.path)}" })
    }

    private fun dosyaAl(g: Girdi): Map<String, Any?> {
        val f = yol(g)
        if (!f.isFile) hata("Dosya yok.", "No such file.")
        if (f.length() > EN_COK) hata("Dosya çok büyük (en çok ${EN_COK shr 20} MB).", "The file is too large (at most ${EN_COK shr 20} MB).")
        return mapOf("metin" to m("Dosya alındı.", "File received."), "ad" to f.name, "dosya" to b64(f.readBytes()))
    }

    private fun dosyaKoy(g: Girdi): Map<String, Any?> {
        val veri = Base64.decode(g.gerek("dosya"), Base64.DEFAULT)
        val k = if (g.s("yol") == null) File(depo, "Download") else yol(g)
        k.mkdirs()
        val ad = File(g.s("ad") ?: "dosya").name
        // Var olan dosyanın üstüne yazılmaz
        val f = generateSequence(1) { it + 1 }.map { File(k, if (it == 1) ad else "${ad.substringBeforeLast('.')} ($it)" + (if ('.' in ad) "." + ad.substringAfterLast('.') else "")) }.first { it.createNewFile() } // adı ayırır: aynı anda gelen ikinci dosya başka ad alır
        f.writeBytes(veri)
        android.media.MediaScannerConnection.scanFile(b, arrayOf(f.path), null, null)
        return metin(m("Telefona kondu: ", "Saved on the phone: ") + "/sdcard" + f.path.removePrefix(depo.path))
    }

    // --- diğer

    private fun dogrula(g: Girdi, neden: String): Map<String, Any?> {
        if (!Kilit.kullanilabilir(b)) hata("Telefonda ekran kilidi yok.", "The phone has no screen lock.")
        val k = ArrayBlockingQueue<Boolean>(1)
        return AracPenceresi.ile(b, neden) { p, _ ->
            ana.post { Kilit.dogrula(p, g.s("metin") ?: neden) { k.offer(it) } }
            metin(if (k.poll(60, TimeUnit.SECONDS) == true) m("Kullanıcı doğrulandı.", "The user was verified.") else m("Doğrulanmadı.", "Not verified."))
        }
    }

    private fun nfc(neden: String): Map<String, Any?> {
        val n = NfcAdapter.getDefaultAdapter(b) ?: hata("Bu cihazda NFC yok.", "This device has no NFC.")
        if (!n.isEnabled) hata("NFC kapalı; kullanıcı açmalı.", "NFC is off; the user must turn it on.")
        return AracPenceresi.ile(b, neden, metin = m("NFC etiketini telefona yaklaştır", "Hold the NFC tag to the phone"), dugme = m("Vazgeç", "Cancel")) { p, i ->
            val k = ArrayBlockingQueue<String>(1)
            anaKolda { n.enableReaderMode(p, { t ->
                val ndef = runCatching { Ndef.get(t)?.cachedNdefMessage?.records?.joinToString("\n") { r -> r.toUri()?.toString() ?: String(r.payload).drop(if (r.tnf.toInt() == 1 && r.payload.isNotEmpty()) 1 + (r.payload[0].toInt() and 0x3f) else 0) } }.getOrNull()
                k.offer("${m("kimlik", "id")}: ${t.id.joinToString("") { "%02x".format(it) }}\n${t.techList.joinToString { it.substringAfterLast('.') }}" + (ndef?.let { "\n$it" } ?: ""))
            }, NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NFC_B or NfcAdapter.FLAG_READER_NFC_F or NfcAdapter.FLAG_READER_NFC_V, null) }
            var y: String? = null
            AracPenceresi.bekle(45_000) { y = k.poll(); y != null || i.birakildi.count == 0L }
            metin(y ?: hata("Etiket okunmadı.", "No tag was read."))
        }
    }

    private fun kizilotesi(g: Girdi): Map<String, Any?> {
        val k = b.getSystemService(Context.CONSUMER_IR_SERVICE) as? ConsumerIrManager
        if (k?.hasIrEmitter() != true) hata("Bu cihazda kızılötesi verici yok.", "This device has no infrared emitter.")
        val desen = g.gerek("desen").split(Regex("[,\\s]+")).mapNotNull { it.toIntOrNull() }
        if (desen.isEmpty() || desen.any { it <= 0 } || desen.sum() > 2_000_000) hata("desen: mikrosaniye sayıları, virgülle", "desen: microseconds, comma separated")
        k.transmit((g.n("frekans") ?: 38_000.0).toInt(), desen.toIntArray())
        return tamamdir()
    }

    companion object {
        private const val EN_COK = 20L shl 20
        private val calanKilidi = Any()
        private var calan: MediaPlayer? = null
        /** Köprünün istediği, sıradaki ya da süren iş. */
        private class Is { var kol: Thread? = null; var durdu = false }
        private val calisan = HashMap<String, Is>()
        private val suanki = ThreadLocal<Is?>()
        private fun Is.birak() { durdu = true; kol?.interrupt() }

        private fun durdur(rid: String) { synchronized(calisan) { calisan.remove(rid)?.birak() } }

        /** "Durdur": süren ve sırada bekleyen bütün işler bırakılır. */
        fun hepsiniDurdur() = synchronized(calisan) {
            calisan.values.forEach { it.birak() }
            calisan.clear()
        }

        private var sayac = 0
        val SESLER = linkedMapOf("muzik" to AudioManager.STREAM_MUSIC, "zil" to AudioManager.STREAM_RING,
            "bildirim" to AudioManager.STREAM_NOTIFICATION, "alarm" to AudioManager.STREAM_ALARM, "gorusme" to AudioManager.STREAM_VOICE_CALL)
        /** Ayarlar sayfasındaki sırayla. */
        val GRUPLAR = listOf("dosyalar", "kamera", "mikrofon", "konum", "sms", "arama", "rehber", "takvim", "ekran_ayari", "hareket")
    }
}
