package tr.com.lifeos.atolye

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Path
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.provider.Settings
import android.util.Base64
import android.view.Display
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Telefon kontrolü: ajanlar (köprü üzerinden) ekranı görür, öğeleri okur, dokunur, kaydırır ve yazar.
 * Kullanıcı Ayarlar > Erişilebilirlik'ten açar; Atölye'deki "Bilgisayar kontrolü" de açık olmalı ve
 * her sohbette ilk kullanımda onay kartı çıkar. Hizmet yalnız istendiğinde iş yapar; dinlediği pencere
 * olaylarından yalnız son olayın zamanını tutar (eylemden sonra ekranın durulduğunu anlamak için, sabit
 * beklemeler yerine). Olayların içeriği okunmaz, saklanmaz. Tek istisna: kullanıcı "Telefonu bağla"ya basınca
 * birkaç dakika Ayarlar'ın adb eşleştirme penceresindeki kod beklenir (AdbEsleme).
 */
class EkranHizmeti : AccessibilityService() {
    companion object {
        @Volatile
        var etkin: EkranHizmeti? = null

        /** Modele giden görüntünün uzun kenarı (koordinatlar bu ölçeğe göre verilir). */
        const val EN_UZUN = 1200

        /** Şeritteki "Durdur"a basılınca (EkranKanali Dart'a iletir). */
        @Volatile
        var durdurulunca: (() -> Unit)? = null

        /** "Durdur"a basıldı: köprü kullanıcıdan yeniden izin alana dek ("devam") hiçbir istek yapılmaz. Karar
         *  telefonda verilir; köprüyle bağlantı kopuk olsa da toplu adımlar burada kesilir. */
        @Volatile
        var durduruldu = false

        /** Köprü hatayı bu sözle tanır (metin dile göre değişir). */
        const val DURDU = "[DURDURULDU] "
    }

    private val ana = Handler(Looper.getMainLooper())
    private var serit: View? = null
    private val seridiKapat = Runnable { seritGizle() }

    /** Ajan ekranı kullanırken üstte "Atölye ekranı kullanıyor · Durdur" şeridi; 90 sn işlem olmazsa kaybolur. */
    fun seritGoster() = ana.post {
        ana.removeCallbacks(seridiKapat)
        ana.postDelayed(seridiKapat, 90_000)
        if (serit != null) return@post
        val wm = getSystemService(WINDOW_SERVICE) as WindowManager
        val yogunluk = resources.displayMetrics.density
        val kutu = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding((12 * yogunluk).toInt(), (4 * yogunluk).toInt(), (6 * yogunluk).toInt(), (4 * yogunluk).toInt())
            background = GradientDrawable().apply {
                setColor(Color.argb(235, 30, 30, 40)); cornerRadius = 20 * yogunluk
            }
            addView(TextView(this@EkranHizmeti).apply {
                text = Dil.m(this@EkranHizmeti, "● Atölye ekranı kullanıyor", "● Atölye is using the screen")
                setTextColor(Color.WHITE); textSize = 13f
            })
            addView(Button(this@EkranHizmeti).apply {
                text = Dil.m(this@EkranHizmeti, "Durdur", "Stop")
                textSize = 13f; minHeight = 0; minimumHeight = 0
                setOnClickListener { durduruldu = true; onayKapat(); seritGizle(); durdurulunca?.invoke() }
            })
        }
        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply { gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL; y = (36 * yogunluk).toInt() }
        try {
            wm.addView(kutu, lp)
            serit = kutu
        } catch (_: Exception) {
        }
    }

    private var onayKutusu: View? = null
    private var onayIptal: (() -> Unit)? = null

    /** Gönderme, silme gibi adımlardan önce: telefonun üstünde (açık uygulamanın önünde) "Evet / Hayır" sorusu.
     *  60 sn yanıt gelmezse hayır sayılır. */
    fun onaySor(metin: String, sonuc: (Boolean) -> Unit) = ana.post {
        onayKapat()
        val wm = getSystemService(WINDOW_SERVICE) as WindowManager
        val yogunluk = resources.displayMetrics.density
        var bitti = false
        val zamanAsimi = Runnable { if (!bitti) { bitti = true; onayKapat(); sonuc(false) } }
        fun ver(evet: Boolean) {
            if (bitti) return
            bitti = true
            ana.removeCallbacks(zamanAsimi)
            onayIptal = null
            onayKapat()
            sonuc(evet)
        }
        val kutu = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            val d = (16 * yogunluk).toInt()
            setPadding(d, d, d, (8 * yogunluk).toInt())
            background = GradientDrawable().apply {
                setColor(Color.argb(245, 30, 30, 40)); cornerRadius = 18 * yogunluk
            }
            addView(TextView(this@EkranHizmeti).apply {
                text = Dil.m(this@EkranHizmeti, "Atölye onay istiyor", "Atölye needs your OK")
                setTextColor(Color.argb(200, 255, 255, 255)); textSize = 12f
            })
            addView(TextView(this@EkranHizmeti).apply {
                text = metin
                setTextColor(Color.WHITE); textSize = 16f
                setPadding(0, (6 * yogunluk).toInt(), 0, (6 * yogunluk).toInt())
            })
            addView(LinearLayout(this@EkranHizmeti).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.END
                addView(Button(this@EkranHizmeti).apply {
                    text = Dil.m(this@EkranHizmeti, "Hayır", "No")
                    setOnClickListener { ver(false) }
                })
                addView(Button(this@EkranHizmeti).apply {
                    text = Dil.m(this@EkranHizmeti, "Evet, yap", "Yes, do it")
                    setOnClickListener { ver(true) }
                })
            })
        }
        val lp = WindowManager.LayoutParams(
            (resources.displayMetrics.widthPixels * 0.9).toInt(), WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT,
        ).apply { gravity = Gravity.CENTER; dimAmount = 0.4f; flags = flags or WindowManager.LayoutParams.FLAG_DIM_BEHIND }
        try {
            wm.addView(kutu, lp)
            onayKutusu = kutu
            onayIptal = { ver(false) }
            ana.postDelayed(zamanAsimi, 60_000)
        } catch (_: Exception) {
            ver(false)
        }
    }

    private fun onayKapat() {
        val v = onayKutusu ?: return
        onayKutusu = null
        onayIptal?.let { onayIptal = null; it() } // yanıtsız kapandı (Durdur, yeni soru): hayır sayılır
        try {
            (getSystemService(WINDOW_SERVICE) as WindowManager).removeView(v)
        } catch (_: Exception) {
        }
    }

    fun seritGizle() {
        ana.removeCallbacks(seridiKapat)
        val v = serit ?: return
        serit = null
        try {
            (getSystemService(WINDOW_SERVICE) as WindowManager).removeView(v)
        } catch (_: Exception) {
        }
    }

    override fun onServiceConnected() {
        etkin = this
    }

    override fun onUnbind(intent: Intent?): Boolean {
        etkin = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        seritGizle()
        onayKapat()
        etkin = null
        super.onDestroy()
    }

    /** Son pencere olayının zamanı (SystemClock.uptimeMillis). */
    @Volatile
    private var sonOlay = 0L

    /** Son ağaçtaki numaralı öğeler: [n] → düğüm (öğe numarasıyla dokunma/yazma için). */
    private var sonOgeler: List<AccessibilityNodeInfo> = emptyList()

    /** Son pencere değişiminin (yeni sayfa, iletişim kutusu) zamanı: ardından geçiş animasyonu oynar. */
    @Volatile
    private var sonPencere = 0L

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val simdi = SystemClock.uptimeMillis()
        sonOlay = simdi
        if (event?.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) sonPencere = simdi
        if (AdbEsleme.bekliyor) AdbEsleme.tara(this)
    }

    /** Sayfa geçiş animasyonunun süresi (ms): kullanıcının animasyon ölçeğine göre; kapalıysa 0. */
    private fun gecisSuresi(): Long {
        val olcek = try {
            Settings.Global.getFloat(contentResolver, Settings.Global.TRANSITION_ANIMATION_SCALE, 1f)
        } catch (_: Exception) { 1f }
        return (450 * olcek).toLong()
    }

    /** Ekranın durulmasını bekler, ana iş parçacığını tutmadan; en çok [enCok] ms:
     *  1. değişiklik başlasın: çağrıdan sonra bir pencere olayı gelsin ([olayBekle] ms'ye dek; eylem ekranı
     *     değiştirmediyse boşuna beklenmez),
     *  2. en az [enAz] ms geçsin ve son [sessiz] ms içinde olay gelmesin,
     *  3. yeni bir sayfa/pencere açıldıysa geçiş animasyonu bitsin (animasyon olay üretmez, öğelerin konumu
     *     kayarken ağaç eski konumu verir),
     *  4. [agacla] ise öğe ağacı 80 ms arayla iki okumada aynı olsun.
     *  Sonuç: (beklenen ms, son ağaç ya da null). */
    fun sakin(sessiz: Long, enAz: Long, enCok: Long, olayBekle: Long, agacla: Boolean,
              sonuc: (Long, String?) -> Unit) {
        val bas = SystemClock.uptimeMillis()
        val gecis = gecisSuresi()
        var onceki: String? = null
        val kontrol = object : Runnable {
            override fun run() {
                val simdi = SystemClock.uptimeMillis()
                val gecen = simdi - bas
                val basladi = sonOlay > bas || gecen >= olayBekle
                if (gecen < enCok && (!basladi || gecen < enAz || simdi - sonOlay < sessiz ||
                        simdi - sonPencere < gecis)) {
                    ana.postDelayed(this, 25); return
                }
                if (!agacla) return sonuc(gecen, null)
                val a = try { agac() } catch (e: Exception) { "" }
                if (a == onceki || gecen >= enCok) return sonuc(SystemClock.uptimeMillis() - bas, a)
                onceki = a
                ana.postDelayed(this, 80)
            }
        }
        ana.postDelayed(kontrol, minOf(enAz, 25L))
    }
    override fun onInterrupt() {}

    private fun ekranBoyutu(): Pair<Int, Int> {
        val m = resources.displayMetrics
        return m.widthPixels to m.heightPixels
    }

    /** Ekran px'ini model görüntüsünün ölçeğine çeviren katsayı. */
    fun olcek(): Double {
        val (w, h) = ekranBoyutu()
        return minOf(1.0, EN_UZUN.toDouble() / max(w, h))
    }

    /** Ekrandaki anlamlı öğeler (görüntü ölçeğinde merkez koordinatlarıyla), en çok 200. */
    fun agac(): String {
        val k = olcek()
        val en = Dil.ingilizce(this)
        fun e(tr: String, ing: String) = if (en) ing else tr
        val satirlar = mutableListOf<String>()
        val ogeler = mutableListOf<AccessibilityNodeInfo>()
        val kokler = try {
            windows.filter { it.type != AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY }.mapNotNull { it.root }
        } catch (_: Exception) {
            listOfNotNull(rootInActiveWindow)
        }
        val r = Rect()
        fun gez(n: AccessibilityNodeInfo?, derinlik: Int) {
            if (n == null || satirlar.size >= 200 || derinlik > 40) return
            if (n.isVisibleToUser) {
                val metin = (n.text ?: n.contentDescription ?: n.hintText)?.toString()?.trim()?.take(80)
                val ozellik = buildList {
                    if (n.isClickable) add(e("tıklanır", "clickable"))
                    if (n.isEditable) add(e("yazı alanı", "text field"))
                    if (n.isScrollable) add(e("kaydırılır", "scrollable"))
                    if (n.isCheckable) add(if (n.isChecked) e("işaretli", "checked") else e("işaretsiz", "unchecked"))
                    if (n.isFocused) add(e("odakta", "focused"))
                    if (!n.isEnabled) add(e("kapalı", "disabled"))
                }
                if (!metin.isNullOrEmpty() || n.isClickable || n.isEditable || n.isScrollable) {
                    n.getBoundsInScreen(r)
                    if (r.width() > 0 && r.height() > 0) {
                        val tur = n.className?.toString()?.substringAfterLast('.') ?: "?"
                        val x = (r.centerX() * k).roundToInt()
                        val y = (r.centerY() * k).roundToInt()
                        ogeler += n
                        satirlar += "[${ogeler.size}] $tur ${if (metin.isNullOrEmpty()) "" else "\"$metin\" "}($x,$y)" +
                            if (ozellik.isEmpty()) "" else " ${ozellik.joinToString(", ")}"
                    }
                }
            }
            for (i in 0 until n.childCount) gez(n.getChild(i), derinlik + 1)
        }
        kokler.forEach { gez(it, 0) }
        sonOgeler = ogeler
        return satirlar.joinToString("\n")
    }

    /** Ekran görüntüsü (Android 11+): JPEG, uzun kenarı EN_UZUN. */
    fun goruntu(sonuc: (Map<String, Any?>?, String?) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            sonuc(null, Dil.m(this, "Ekran görüntüsü Android 11 ve sonrasında alınabilir", "Screenshots need Android 11 or later"))
            return
        }
        takeScreenshot(
            Display.DEFAULT_DISPLAY, Executors.newSingleThreadExecutor(),
            object : TakeScreenshotCallback {
                override fun onSuccess(s: ScreenshotResult) {
                    try {
                        val donanim = Bitmap.wrapHardwareBuffer(s.hardwareBuffer, s.colorSpace)
                            ?: throw IllegalStateException(Dil.m(this@EkranHizmeti, "görüntü okunamadı", "could not read the image"))
                        val bmp = donanim.copy(Bitmap.Config.ARGB_8888, false)
                        s.hardwareBuffer.close()
                        val k = olcek()
                        val kucuk = if (k < 1.0) Bitmap.createScaledBitmap(
                            bmp, (bmp.width * k).roundToInt(), (bmp.height * k).roundToInt(), true
                        ) else bmp
                        val cikti = ByteArrayOutputStream()
                        kucuk.compress(Bitmap.CompressFormat.JPEG, 80, cikti)
                        sonuc(
                            mapOf(
                                "veri" to Base64.encodeToString(cikti.toByteArray(), Base64.NO_WRAP),
                                "tur" to "image/jpeg", "genislik" to kucuk.width, "yukseklik" to kucuk.height,
                                "ekran_genislik" to bmp.width, "ekran_yukseklik" to bmp.height,
                            ), null
                        )
                    } catch (e: Exception) {
                        sonuc(null, e.message ?: Dil.m(this@EkranHizmeti, "görüntü hatası", "image error"))
                    }
                }

                override fun onFailure(kod: Int) {
                    sonuc(null, Dil.m(this@EkranHizmeti, "Ekran görüntüsü alınamadı (kod $kod); çok sık istenirse Android reddeder", "Screenshot failed (code $kod); Android refuses if asked too often"))
                }
            },
        )
    }

    // ---- dokunmadan önce denetim (DokunusKurali)

    /** Etiketsiz bir yere (oyun, çizim, yazısız simge) dokunmaya izin verilen uygulamalar → ne zamana dek. */
    private val etiketsizIzin = HashMap<String, Long>()

    private fun yazilar(n: AccessibilityNodeInfo?, derinlik: Int = 0, out: MutableList<String> = mutableListOf()): MutableList<String> {
        if (n == null || derinlik > 12 || out.size > 60) return out
        listOf(n.text, n.contentDescription).forEach { y -> y?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let(out::add) }
        for (i in 0 until n.childCount) yazilar(n.getChild(i), derinlik + 1, out)
        return out
    }

    /** Öğeye dokununca gerçekte neye basılır: kendisi ya da tıklanır en yakın üstü. */
    private fun basilan(n: AccessibilityNodeInfo): AccessibilityNodeInfo {
        var x: AccessibilityNodeInfo? = n
        for (i in 0 until 8) {
            val y = x ?: break
            if (y.isClickable || y.isLongClickable) return y
            x = y.parent
        }
        return n
    }

    /** (x, y) ekran noktasındaki en içteki tıklanır öğe (yoksa en içteki öğe) ve uygulaması. */
    private fun noktadaki(x: Int, y: Int): Pair<AccessibilityNodeInfo?, String> {
        val r = Rect()
        val kok = try {
            windows.filter { it.type != AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY }
                .sortedByDescending { it.layer }
                .firstOrNull { it.getBoundsInScreen(r); r.contains(x, y) && it.root != null }?.root
        } catch (_: Exception) { null } ?: rootInActiveWindow
        var bulunan: AccessibilityNodeInfo? = null
        fun gez(n: AccessibilityNodeInfo?, derinlik: Int) {
            if (n == null || derinlik > 50 || !n.isVisibleToUser) return
            n.getBoundsInScreen(r)
            if (r.contains(x, y) && (n.isClickable || bulunan?.isClickable != true)) bulunan = n
            for (i in 0 until n.childCount) gez(n.getChild(i), derinlik + 1)
        }
        gez(kok, 0)
        return bulunan to (kok?.packageName?.toString() ?: "")
    }

    private fun acikPaket() = rootInActiveWindow?.packageName?.toString() ?: ""

    /** Ajanın ortak engelleri: durduruldu mu, telefonda soru mu açık, uygulama yasak mı. Yoksa null. */
    private fun engel(paket: String): String? = when {
        durduruldu -> DURDU + Dil.m(this, "Kullanıcı telefon kontrolünü durdurdu", "The user stopped phone control")
        onayKutusu != null -> Dil.m(this, "Telefonda yanıt bekleyen bir soru var; kullanıcı yanıtlayacak", "A question is waiting for the user on the phone")
        DokunusKurali.uygulama(paket, packageName) == DokunusKurali.Karar.YASAK ->
            Dil.m(this, "Atölye banka, cüzdan ve ödeme uygulamalarında (ve kendi ekranında) hiçbir şeye dokunmaz. " +
                "Kullanıcıya bu adımı kendisinin yapmasını söyle.",
                "Atölye never touches anything in banking, wallet and payment apps (or its own screen). Tell the " +
                    "user to do this step themselves.")
        else -> null
    }

    private fun yasakMetni(yazi: String) = Dil.m(this,
        "«$yazi» bir ödeme adımı: Atölye ödeme, satın alma ve para gönderme adımlarına dokunmaz. Kullanıcıya bu son " +
            "adımı kendisinin yapmasını söyle.",
        "“$yazi” is a payment step: Atölye never touches payments, purchases or money transfers. Tell the user to do " +
            "this last step themselves.")

    /** [bak] dokunulacak yeri okur; kurala göre [yap] çalışır, kullanıcıya sorulur ya da reddedilir. */
    private fun denetle(bak: () -> Pair<AccessibilityNodeInfo?, String>, yap: () -> Unit, sonuc: (String?) -> Unit) {
        fun oku(): Triple<List<String>, String, Boolean> {
            val (n, paket) = bak()
            val b = n?.let(::basilan)
            val yazi = yazilar(b).ifEmpty {
                listOfNotNull(b?.viewIdResourceName?.substringAfterLast('/')?.replace('_', ' ')?.trim()?.takeIf { it.isNotEmpty() })
            }
            return Triple(yazi, paket, yazi.isEmpty())
        }
        val (yazi, paket, etiketsiz) = oku()
        engel(paket)?.let { return sonuc(it) }
        val kisa = yazi.joinToString(" ").replace(Regex("\\s+"), " ").take(80)
        val karar = DokunusKurali.dugme(yazi)
        if (karar == DokunusKurali.Karar.YASAK) return sonuc(yasakMetni(kisa))
        val serbest = karar == DokunusKurali.Karar.GEC && DokunusKurali.uygulama(paket, packageName) == DokunusKurali.Karar.GEC &&
            (!etiketsiz || (etiketsizIzin[paket] ?: 0L) > SystemClock.uptimeMillis())
        if (serbest) return yap()
        val uygulama = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(paket, 0)).toString()
        } catch (_: Exception) { paket }
        val soru = if (etiketsiz) Dil.m(this,
            "Ajan $uygulama içinde yazısı okunamayan yerlere dokunmak istiyor. 10 dakika izin verilsin mi?",
            "The agent wants to tap unlabeled places in $uygulama. Allow for 10 minutes?")
        else Dil.m(this, "$uygulama: ajan «$kisa» düğmesine dokunmak istiyor.", "$uygulama: the agent wants to tap “$kisa”.")
        onaySor(soru) { evet ->
            if (!evet) return@onaySor sonuc(if (durduruldu) engel(paket) else Dil.m(this,
                "Kullanıcı «$kisa» adımını onaylamadı; yapma ve ne yapmak istediğini sor.",
                "The user did not approve “$kisa”; don't do it, ask what they want."))
            if (etiketsiz) etiketsizIzin[paket] = SystemClock.uptimeMillis() + 600_000
            // Soru açıkken ekran değişmiş olabilir: onaylanan düğme hâlâ orada mı?
            ana.postDelayed({
                val (yeni, yeniPaket, _) = oku()
                if (yeni != yazi || yeniPaket != paket) sonuc(Dil.m(this,
                    "Onay beklerken ekran değişti; ekran_ogeleri ile yeniden bak.",
                    "The screen changed while waiting for approval; look again with ekran_ogeleri."))
                else engel(paket)?.let(sonuc) ?: yap()
            }, 150)
        }
    }

    /** Ekran px'inde ajanın hareketi: dokunuşta ve sürüklemede parmağın altına bakılır. */
    fun ajanHareketi(x: Float, y: Float, dx: Float, dy: Float, sure: Long, kaydirma: Boolean, sonuc: (String?) -> Unit) = ana.post {
        val esik = 24 * resources.displayMetrics.density
        val yap = { hareket(x, y, dx, dy, sure, sonuc) }
        if (kaydirma && kotlin.math.abs(dy) >= esik) engel(acikPaket())?.let(sonuc) ?: yap()
        else denetle({ noktadaki(x.roundToInt(), y.roundToInt()) }, yap, sonuc)
    }

    fun ajanOgeDokun(no: Int, uzun: Boolean, sonuc: (String?) -> Unit) = ana.post {
        val (n, hata) = oge(no)
        if (n == null) sonuc(hata)
        else denetle({ n.refresh(); n to (n.packageName?.toString() ?: "") }, { ogeDokun(no, uzun, sonuc) }, sonuc)
    }

    fun ajanYaz(no: Int?, metin: String, sonuc: (String?) -> Unit) = ana.post {
        sonuc(engel(acikPaket()) ?: if (no == null) yaz(metin) else ogeYaz(no, metin))
    }

    fun ajanTus(ad: String, sonuc: (String?) -> Unit) = ana.post {
        val enter = ad.lowercase() in setOf("enter", "return")
        val e = engel(if (enter) acikPaket() else "")
        if (e != null || !enter) return@post sonuc(e ?: tus(ad))
        val n = rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        val alan = listOfNotNull(n?.hintText?.toString(), n?.contentDescription?.toString(), n?.className?.toString()?.substringAfterLast('.'),
            n?.viewIdResourceName?.substringAfterLast('/')?.replace('_', ' '))
        if (DokunusKurali.enter(alan) == DokunusKurali.Karar.GEC) return@post sonuc(tus(ad))
        val metin = n?.text?.toString()?.replace(Regex("\\s+"), " ")?.take(80) ?: ""
        onaySor(Dil.m(this, "Ajan Enter'a basmak istiyor (gönderebilir): «$metin»", "The agent wants to press Enter (may send): “$metin”")) { evet ->
            sonuc(if (evet) engel(acikPaket()) ?: tus(ad) else if (durduruldu) engel("") else Dil.m(this,
                "Kullanıcı Enter'ı onaylamadı; yapma ve ne yapmak istediğini sor.", "The user did not approve Enter; ask what they want."))
        }
    }

    /** Ekran px'inde bir hareket: dokunma (sure kısa), uzun basma ya da kaydırma (dx/dy). Bitiş ekranın içinde
     *  tutulur (dışarı taşan hareketi Android iptal eder). */
    fun hareket(x: Float, y: Float, dx: Float, dy: Float, sure: Long, sonuc: (String?) -> Unit) {
        val (w, h) = ekranBoyutu()
        val yol = Path().apply {
            moveTo(x.coerceIn(1f, w - 2f), y.coerceIn(1f, h - 2f))
            if (dx != 0f || dy != 0f) lineTo((x + dx).coerceIn(1f, w - 2f), (y + dy).coerceIn(1f, h - 2f))
        }
        val g = GestureDescription.Builder().addStroke(GestureDescription.StrokeDescription(yol, 0, sure)).build()
        val gitti = dispatchGesture(g, object : GestureResultCallback() {
            override fun onCompleted(d: GestureDescription?) = sonuc(null)
            override fun onCancelled(d: GestureDescription?) = sonuc(Dil.m(this@EkranHizmeti, "Hareket iptal edildi", "Gesture cancelled"))
        }, null)
        if (!gitti) sonuc(Dil.m(this, "Hareket gönderilemedi", "Could not send the gesture"))
    }

    /** Adı (ya da paket adı) verilen uygulamayı açar; açılanın adını döner. */
    fun uygulamaAc(ad: String): Pair<String?, String?> {
        val aranan = ad.trim().lowercase()
        if (aranan.isEmpty()) return null to Dil.m(this, "Uygulama adı verilmedi", "No app name given")
        val pm = packageManager
        val niyet = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val liste = pm.queryIntentActivities(niyet, 0).map { it to it.loadLabel(pm).toString() }
        val bulunan = liste.firstOrNull { it.second.lowercase() == aranan || it.first.activityInfo.packageName == ad }
            ?: liste.firstOrNull { it.second.lowercase().contains(aranan) }
            ?: return null to Dil.m(this, "Bu adla bir uygulama bulunamadı: $ad", "No app found with this name: $ad")
        val ai = bulunan.first.activityInfo
        startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            .setClassName(ai.packageName, ai.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return bulunan.second to null
    }

    /** Son ağaçtaki [no] numaralı öğe: hâlâ ekrandaysa düğümü, değilse hata. */
    private fun oge(no: Int): Pair<AccessibilityNodeInfo?, String?> {
        val n = sonOgeler.getOrNull(no - 1)
            ?: return null to Dil.m(this, "Öğe $no yok: önce ekran_ogeleri ile güncel listeyi al", "No element $no: get the current list with ekran_ogeleri first")
        if (!n.refresh() || !n.isVisibleToUser)
            return null to Dil.m(this, "Öğe $no artık ekranda değil (ekran değişti): ekran_ogeleri ile yeniden bak", "Element $no is no longer on screen (the screen changed): look again with ekran_ogeleri")
        return n to null
    }

    /** Öğeye dokunur (uzun: uzun basar). Öğe ya da tıklanır bir üstü tıklama eylemini kabul ederse onunla
     *  (koordinat tahmini yok), etmezse öğenin ortasına hareketle. */
    fun ogeDokun(no: Int, uzun: Boolean, sonuc: (String?) -> Unit) {
        val (n, hata) = oge(no)
        if (n == null) return sonuc(hata)
        val eylem = if (uzun) AccessibilityNodeInfo.ACTION_LONG_CLICK else AccessibilityNodeInfo.ACTION_CLICK
        var d: AccessibilityNodeInfo? = n
        for (i in 0 until 4) {
            val x = d ?: break
            if ((if (uzun) x.isLongClickable else x.isClickable) && x.isEnabled) {
                if (x.performAction(eylem)) return sonuc(null)
                break
            }
            d = x.parent
        }
        val r = Rect()
        n.getBoundsInScreen(r)
        hareket(r.exactCenterX(), r.exactCenterY(), 0f, 0f, if (uzun) 700L else 60L, sonuc)
    }

    /** Öğeye (yazı alanı) metin ekler ve onu odaklar (ardından enter çalışsın). */
    fun ogeYaz(no: Int, metin: String): String? {
        val (n, hata) = oge(no)
        if (n == null) return hata
        if (!n.isEditable) return Dil.m(this, "Öğe $no yazı alanı değil", "Element $no is not a text field")
        n.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
        val eski = if (n.isShowingHintText) "" else (n.text?.toString() ?: "")
        val b = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, eski + metin)
        }
        if (n.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, b)) return null
        // Alan yeni açıldıysa düğüm henüz hazır olmayabilir: odaklandı, odaktaki alana yaz.
        return yaz(metin)
    }

    /** Odaktaki yazı alanının sonuna metin ekler. */
    fun yaz(metin: String): String? {
        val n = rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            ?: return Dil.m(this, "Odakta yazı alanı yok: önce alana dokun", "No text field has focus: tap the field first")
        if (!n.isEditable) return Dil.m(this, "Odaktaki öğe yazı alanı değil", "The focused element is not a text field")
        val eski = if (n.isShowingHintText) "" else (n.text?.toString() ?: "")
        val b = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, eski + metin)
        }
        return if (n.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, b)) null else Dil.m(this, "Metin yazılamadı", "Could not type the text")
    }

    /** Tuşlar: enter (odaktaki alanın klavye eylemi), geri, ana_ekran, son_uygulamalar, bildirimler. */
    fun tus(ad: String): String? {
        val tamam = when (ad.lowercase()) {
            "enter", "return" -> {
                val n = rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                    ?: return Dil.m(this, "Odakta yazı alanı yok", "No text field has focus")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
                    n.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
                else return Dil.m(this, "Enter Android 11 ve sonrasında", "Enter needs Android 11 or later")
            }
            "geri", "back", "esc", "escape" -> performGlobalAction(GLOBAL_ACTION_BACK)
            "ana_ekran", "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
            "son_uygulamalar", "recents" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
            "bildirimler", "notifications" -> performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
            else -> return Dil.m(this, "Telefonda bu tuş yok: $ad (enter, geri, ana_ekran, son_uygulamalar, bildirimler)", "No such key on the phone: $ad (enter, geri, ana_ekran, son_uygulamalar, bildirimler)")
        }
        return if (tamam) null else Dil.m(this, "Tuş uygulanamadı: $ad", "Could not press the key: $ad")
    }
}

/** Dart'a "atolye/ekran" kanalı: köprünün telefon kontrolü istekleri buradan hizmete gider. */
class EkranKanali(private val etkinlik: Activity, haberci: BinaryMessenger) {
    init {
        val kanal = MethodChannel(haberci, "atolye/ekran")
        EkranHizmeti.durdurulunca = { etkinlik.runOnUiThread { kanal.invokeMethod("durdur", null) } }
        AdbEsleme.kanal = kanal
        kanal.setMethodCallHandler { call, result ->
            fun bitir(deger: Any?, hata: String?) = etkinlik.runOnUiThread {
                if (hata != null) result.error("ekran", hata, null) else result.success(deger)
            }
            if (call.method == "durum") {
                result.success(mapOf("etkin" to (EkranHizmeti.etkin != null), "surum" to Build.VERSION.SDK_INT))
                return@setMethodCallHandler
            }
            if (call.method == "ayarAc") {
                etkinlik.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                result.success(true)
                return@setMethodCallHandler
            }
            when (call.method) {
                "adbEslemeBasla" -> {
                    val acildi = try { AdbEsleme.basla(etkinlik) } catch (_: Exception) { false }
                    // Geliştirici seçenekleri kapalı: "Yapı numarası"nın olduğu sayfa açılır.
                    if (!acildi) try {
                        etkinlik.startActivity(Intent(Settings.ACTION_DEVICE_INFO_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: Exception) {}
                    result.success(acildi)
                    return@setMethodCallHandler
                }
                "adbEslemeSonuc" -> {
                    AdbEsleme.sonuc(etkinlik.applicationContext, call.argument<Boolean>("tamam") == true,
                        call.argument<String>("metin") ?: "")
                    result.success(true)
                    return@setMethodCallHandler
                }
                "adbEslemeVazgec" -> {
                    AdbEsleme.vazgec(etkinlik.applicationContext)
                    result.success(true)
                    return@setMethodCallHandler
                }
                "kablosuzHataAyiklama" -> {
                    result.success(AdbEsleme.kablosuzAc(etkinlik.applicationContext, call.argument<Boolean>("ac") == true))
                    return@setMethodCallHandler
                }
            }
            val h = EkranHizmeti.etkin
            if (h == null) {
                result.error("ekran", Dil.m(etkinlik, "Atölye'nin erişilebilirlik hizmeti kapalı: telefonda Ayarlar > " +
                    "Erişilebilirlik > Atölye telefon kontrolü'nü aç", "Atölye's accessibility service is off: on the " +
                    "phone, turn on Settings > Accessibility > Atölye phone control"), null)
                return@setMethodCallHandler
            }
            if (call.method == "devam") { // köprü kullanıcıdan (yeniden) izin aldı
                EkranHizmeti.durduruldu = false
                result.success(true)
                return@setMethodCallHandler
            }
            if (EkranHizmeti.durduruldu) {
                result.error("ekran", EkranHizmeti.DURDU + Dil.m(etkinlik, "Kullanıcı telefon kontrolünü durdurdu", "The user stopped phone control"), null)
                return@setMethodCallHandler
            }
            h.seritGoster()
            val k = h.olcek()
            fun px(ad: String) = ((call.argument<Number>(ad)?.toDouble() ?: 0.0) / k).toFloat()
            when (call.method) {
                "goruntu" -> h.goruntu { d, hata ->
                    if (d == null) bitir(null, hata)
                    else bitir(d + ("agac" to try { h.agac() } catch (e: Exception) { "" }), null)
                }
                "agac" -> bitir(h.agac(), null)
                // Ekran duruluncaya dek bekle (eylemden sonra), istenirse sonra ağacı ver.
                "sakin", "sakin_agac" -> h.sakin(
                    call.argument<Number>("sessiz")?.toLong() ?: 150L,
                    call.argument<Number>("en_az")?.toLong() ?: 150L,
                    call.argument<Number>("en_cok")?.toLong() ?: 2000L,
                    call.argument<Number>("olay_bekle")?.toLong() ?: 0L,
                    call.method == "sakin_agac",
                ) { ms, agac -> bitir(if (call.method == "sakin") ms else agac, null) }
                "oge" -> {
                    val no = call.argument<Number>("no")?.toInt() ?: 0
                    if (call.argument<String>("eylem") == "yaz") h.ajanYaz(no, call.argument<String>("metin") ?: "") { bitir(true, it) }
                    else h.ajanOgeDokun(no, call.argument<Boolean>("uzun") == true) { bitir(true, it) }
                }
                "dokun" -> h.ajanHareketi(px("x"), px("y"), 0f, 0f,
                    if (call.argument<Boolean>("uzun") == true) 700L else 60L, false) { bitir(true, it) }
                "kaydir" -> {
                    // miktar > 0 (1-10 adım): içerik aşağı kayar, parmak yukarı çekilir; adım ekranın ~%8'i
                    val miktar = (call.argument<Number>("miktar")?.toFloat() ?: 3f).coerceIn(-10f, 10f)
                    val dy = -miktar * h.resources.displayMetrics.heightPixels * 0.08f
                    h.ajanHareketi(px("x"), px("y"), 0f, dy, 400L, true) { bitir(true, it) }
                }
                "surukle" -> h.ajanHareketi(px("x"), px("y"), px("x2") - px("x"), px("y2") - px("y"), 450L, false) {
                    bitir(true, it)
                }
                "uygulama_ac" -> {
                    val (acilan, hata) = h.uygulamaAc(call.argument<String>("ad") ?: "")
                    bitir(mapOf("acilan" to acilan), hata)
                }
                "yaz" -> h.ajanYaz(null, call.argument<String>("metin") ?: "") { bitir(true, it) }
                "tus" -> h.ajanTus(call.argument<String>("tus") ?: "") { bitir(true, it) }
                "onay" -> h.onaySor(call.argument<String>("metin") ?: "") { bitir(it, null) }
                else -> result.notImplemented()
            }
        }
    }
}
