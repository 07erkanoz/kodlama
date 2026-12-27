package tr.com.lifeos.atolye

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import android.os.SystemClock
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/**
 * LifeOS Launcher'daki Atölye sayfasının bağlandığı servis. Sayfa görünürken bağlı kalır; Atölye kapalıysa motorunu
 * ekran açmadan başlatır. Mesajların biçimi: launcher sözleşmesi, sürüm 1.
 */
class LauncherServisi : Service() {
    private val kapi by lazy {
        Messenger(object : Handler(Looper.getMainLooper()) {
            // Başka bir uygulamanın bozuk mesajı Atölye'yi düşürmesin.
            override fun handleMessage(m: Message) {
                if (!LauncherKapisi.launcherMi(this@LauncherServisi, m.sendingUid)) return
                try {
                    LauncherKapisi.mesaj(this@LauncherServisi, m)
                } catch (_: Exception) {}
            }
        })
    }

    override fun onBind(niyet: Intent?): IBinder = kapi.binder

    override fun onDestroy() {
        LauncherKapisi.hepsiniBirak(this)
        super.onDestroy()
    }
}

object LauncherKapisi {
    /** Atölye'yi Gemini anahtarı ekranıyla açar. */
    const val GEMINI = "tr.com.lifeos.atolye.GEMINI"

    private const val PAKET = "com.erkan.lifeos.launcher"
    private const val IMZA = "72b2d4275a7cf7f4e48079bc8d3e2b2335c11b6bb19f737d10d32a4c049aa134"
    private const val DEPO = "atolye_launcher"

    private const val DURUM = 101
    private const val AKIS = 102
    private const val SONUC = 103
    private const val SES = 104
    private const val SEVIYE = 105
    private const val SECENEK = 106
    private val ADLAR = linkedMapOf("durum" to DURUM, "akis" to AKIS, "ses" to SES, "secenek" to SECENEK)

    private val ana = Handler(Looper.getMainLooper())
    private val istemciler = mutableListOf<Messenger>()
    private val son = mutableMapOf<String, String>()
    private var kanal: MethodChannel? = null
    private var motor: FlutterEngine? = null
    private var dartHazir = false
    private val kuyruk = mutableListOf<() -> Unit>()

    val dinleniyor get() = istemciler.isNotEmpty()

    /** Yalnız LifeOS Launcher (deneme derlemesindeki Atölye imzaya bakmaz). */
    fun launcherMi(b: Context, uid: Int): Boolean {
        if (b.packageManager.getPackagesForUid(uid)?.contains(PAKET) != true) return false
        if (b.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) return true
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && b.packageManager.hasSigningCertificate(
            PAKET, IMZA.chunked(2).map { it.toInt(16).toByte() }.toByteArray(), PackageManager.CERT_INPUT_SHA256,
        )
    }

    // --- Dart

    fun bagla(b: Context, m: FlutterEngine) {
        motor = m
        dartHazir = false
        kanal = MethodChannel(m.dartExecutor.binaryMessenger, "atolye/launcher").apply {
            setMethodCallHandler { c, r ->
                when (c.method) {
                    // Dart dinlemeye başladı: bekleyen komutlar gider.
                    "hazir" -> {
                        dartHazir = true
                        r.success(dinleniyor)
                        kuyruk.toList().also { kuyruk.clear() }.forEach { it() }
                    }
                    "ver" -> {
                        ver(c.argument<String>("ad")!!, c.argument<String>("json")!!)
                        r.success(null)
                    }
                    "seviye" -> {
                        val v = (c.arguments as Number).toFloat()
                        yolla { Message.obtain(null, SEVIYE).apply { data = Bundle().apply { putFloat("v", v) } } }
                        r.success(null)
                    }
                    else -> r.notImplemented()
                }
            }
        }
    }

    fun kopar(m: FlutterEngine) {
        if (motor !== m) return
        motor = null
        kanal = null
        dartHazir = false
        son.remove("ses")
    }

    private fun ver(ad: String, json: String) {
        if (ad !in ADLAR || son.put(ad, json) == json) return
        yolla { iletisi(ad, json) }
    }

    private fun iletisi(ad: String, json: String) =
        Message.obtain(null, ADLAR.getValue(ad)).apply { data = Bundle().apply { putString("json", json) } }

    private fun yolla(ileti: () -> Message) {
        for (i in istemciler.toList()) if (!gonder(i, ileti())) istemciler.remove(i)
    }

    private fun gonder(hedef: Messenger, ileti: Message): Boolean = try {
        hedef.send(ileti)
        true
    } catch (_: RemoteException) {
        false
    }

    /** Dart'a komut; motor yeni açılıyorsa hazır olunca gider. [bitti]: hata metni ya da null. */
    private fun dartaIlet(b: Context, json: String, bitti: (String?) -> Unit) {
        Motor.uyandir(b)
        var cevaplandi = false
        fun cevap(hata: String?) {
            if (cevaplandi) return
            cevaplandi = true
            bitti(hata)
        }
        val is_ = {
            kanal?.invokeMethod("komut", json, object : MethodChannel.Result {
                override fun success(r: Any?) = cevap((r as? String)?.ifEmpty { null })
                override fun error(kod: String, mesaj: String?, ek: Any?) = cevap(mesaj ?: kod)
                override fun notImplemented() = cevap(hazirDegil(b))
            }) ?: cevap(hazirDegil(b))
        }
        if (dartHazir) return is_()
        kuyruk += is_
        // Dart hiç açılamadıysa komut sonradan, kullanıcı vazgeçtikten sonra gitmesin.
        ana.postDelayed({ if (kuyruk.remove(is_)) cevap(hazirDegil(b)) }, 20_000)
    }

    private fun hazirDegil(b: Context) = Dil.m(b, "Atölye hazır değil", "Atölye is not ready")

    private fun dinleyiciDegisti() {
        kanal?.invokeMethod("dinle", dinleniyor)
    }

    // --- launcher

    fun mesaj(b: Context, m: Message) {
        when (m.what) {
            1 -> kaydol(b, m.replyTo ?: return)
            2 -> birak(b, m.replyTo ?: return)
            3 -> komut(b, m.replyTo ?: return, m.arg1, JSONObject(m.data.getString("json") ?: return))
        }
    }

    private fun kaydol(b: Context, i: Messenger) {
        val uygulama = b.applicationContext
        if (istemciler.none { it.binder === i.binder }) {
            try {
                i.binder.linkToDeath({ ana.post { birak(uygulama, i) } }, 0)
            } catch (_: RemoteException) {
                return
            }
            istemciler += i
        }
        if (motor?.dartExecutor?.isExecutingDart != true && son.isEmpty()) sakliOku(b)
        for (ad in ADLAR.keys) gonder(i, iletisi(ad, son[ad] ?: if (ad == "ses") SESSIZ else continue))
        Motor.uyandir(b)
        dinleyiciDegisti()
    }

    private const val SESSIZ = """{"durum":"kapali","sessiz":false,"hata":null,"satirlar":[]}"""

    private fun birak(b: Context, i: Messenger) {
        if (istemciler.removeAll { it.binder === i.binder } && istemciler.isEmpty()) ayrildi(b)
    }

    fun hepsiniBirak(b: Context) {
        if (istemciler.isEmpty()) return
        istemciler.clear()
        ayrildi(b)
    }

    private fun ayrildi(b: Context) {
        dinleyiciDegisti()
        sakla(b)
        Motor.kapatmayiDusun(30_000)
    }

    /** Son görülenler: süreç kapandıktan sonra sayfa açılınca boş durmasın. */
    private fun sakla(b: Context) {
        b.getSharedPreferences(DEPO, Context.MODE_PRIVATE).edit().apply {
            for (ad in ADLAR.keys) if (ad != "ses") son[ad]?.let { putString(ad, it) }
        }.apply()
    }

    private fun sakliOku(b: Context) {
        val p = b.getSharedPreferences(DEPO, Context.MODE_PRIVATE)
        for (ad in ADLAR.keys) p.getString(ad, null)?.let { ham ->
            son[ad] = if (ad != "durum") ham else try {
                JSONObject(ham).put("taze", false).put("bagli", false).put("baglaniyor", true).toString()
            } catch (_: Exception) {
                return@let
            }
        }
    }

    private fun komut(b: Context, kime: Messenger, istek: Int, j: JSONObject) {
        val u = b.applicationContext
        fun sonuc(hata: String?, niyet: PendingIntent? = null) {
            gonder(kime, Message.obtain(null, SONUC, istek, 0).apply {
                data = Bundle().apply {
                    putString("json", JSONObject().put("tamam", hata == null && niyet == null || niyet != null && !kilitli(j))
                        .also { if (hata != null) it.put("hata", hata) }.toString())
                    if (niyet != null) putParcelable("niyet", niyet)
                }
            })
        }
        when (j.optString("ad")) {
            "ac" -> sonuc(null, Bildirimler.acmaNiyeti(u, j.optString("oturum").ifEmpty { null }, 7))
            "acGemini" -> sonuc(null, PendingIntent.getActivity(
                u, 8, Intent(u, MainActivity::class.java).setAction(GEMINI)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            ))
            "ses" -> {
                Motor.uyandir(u)
                sonuc(null, LauncherPenceresi.niyeti(u, j))
            }
            else -> if (kilitli(j) && Kilit.gerek(u)) sonuc(null, LauncherPenceresi.niyeti(u, j))
            else dartaIlet(u, j.toString()) { sonuc(it) }
        }
    }

    /** Uygulama kilidi açıkken parmak izi isteyen işler: ajana iş verdirenler. */
    private fun kilitli(j: JSONObject) = when (j.optString("ad")) {
        "gonder" -> true
        "onay" -> j.optString("karar") != "red"
        else -> false
    }

    // --- LauncherPenceresi

    private var sesBekleyen = 0L

    /** Mikrofonu pencere aldı, konuşma birazdan açılacak: servis bu arada mikrofonu bırakmasın. */
    fun sesBekleniyor() = sesBekleyen != 0L && SystemClock.elapsedRealtime() < sesBekleyen

    fun sesiBaslat(b: Context) {
        sesBekleyen = SystemClock.elapsedRealtime() + 40_000
        try {
            AtolyeServisi.goster(b, Dil.m(b, "Sesli konuşma sürüyor", "Voice conversation in progress"), "", null, false, true)
        } catch (_: Exception) {
            // Servis açılamadıysa konuşma sayfa görünürken yine sürer.
        }
        dartaIlet(b, """{"ad":"ses"}""") { hata ->
            sesBekleyen = 0
            if (hata != null) sesHatasi(hata)
        }
    }

    fun sesHatasi(hata: String) =
        yolla { iletisi("ses", JSONObject(SESSIZ).put("hata", hata).toString()).also { son.remove("ses") } }

    fun isle(b: Context, json: String) = dartaIlet(b, json) { hata ->
        if (hata != null) android.widget.Toast.makeText(
            b, Dil.m(b, "Gönderilemedi: $hata", "Not sent: $hata"), android.widget.Toast.LENGTH_LONG,
        ).show()
    }
}

/**
 * Launcher sayfasından başlayan, ekran isteyen işlerin görünmez penceresi: Android mikrofonu ve parmak izini yalnız
 * görünen bir pencereye verir. İşini bitirince hemen kapanır, sayfa yerinde kalır.
 */
class LauncherPenceresi : Activity() {
    private lateinit var is_: JSONObject

    override fun onCreate(durum: Bundle?) {
        super.onCreate(durum)
        is_ = JSONObject(intent.getStringExtra("json") ?: return finish())
        if (durum != null) return finish() // yeniden kurulduysa iş ikinci kez yapılmasın
        if (!Kilit.gerek(this)) return surdur()
        Kilit.dogrula(this, Dil.m(this, "Atölye kilidini aç", "Unlock Atölye")) { if (it) surdur() else finish() }
    }

    private fun surdur() {
        if (is_.optString("ad") != "ses") {
            LauncherKapisi.isle(applicationContext, is_.toString())
            return finish()
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) return konus()
        requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 1)
    }

    override fun onRequestPermissionsResult(kod: Int, izinler: Array<out String>, sonuclar: IntArray) {
        super.onRequestPermissionsResult(kod, izinler, sonuclar)
        if (sonuclar.isEmpty()) return finish()
        if (sonuclar[0] == PackageManager.PERMISSION_GRANTED) return konus()
        LauncherKapisi.sesHatasi(Dil.m(this, "Mikrofon izni verilmedi.", "Microphone permission was not granted."))
        finish()
    }

    private fun konus() {
        LauncherKapisi.sesiBaslat(applicationContext)
        kapan(20)
    }

    /** Servis mikrofonu alana dek (en çok bir saniye) görünür kalır. */
    private fun kapan(kalan: Int) {
        if (AtolyeServisi.mikrofonla || kalan == 0) finish()
        else window.decorView.postDelayed({ kapan(kalan - 1) }, 50)
    }

    @Deprecated("Android 10 ve öncesinde kilit doğrulaması")
    override fun onActivityResult(istek: Int, kod: Int, veri: Intent?) {
        if (Kilit.sonucGeldi(istek, kod)) return
        @Suppress("DEPRECATION")
        super.onActivityResult(istek, kod, veri)
    }

    override fun finish() {
        super.finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }

    companion object {
        private var sira = 0

        fun niyeti(b: Context, j: JSONObject): PendingIntent = PendingIntent.getActivity(
            b, 0,
            Intent(b, LauncherPenceresi::class.java)
                .setData(Uri.fromParts("atolye-launcher", "${sira++}", null)) // her iş ayrı niyet
                .putExtra("json", j.toString())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION),
            PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
