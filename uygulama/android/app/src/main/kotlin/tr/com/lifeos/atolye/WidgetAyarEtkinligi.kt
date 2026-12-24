package tr.com.lifeos.atolye

import android.annotation.SuppressLint
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.InputFilter
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Widget'ın ayarı, widget'ın kendisinden: üstündeki düğmeye basınca ana ekranın üstünde açılır,
 * her değişiklik arkadaki widget'ta hemen görünür. Yerleştirirken de bu açılır; o sırada widget
 * ekranda olmadığından örneği pencerenin içinde durur. Atölye'nin açık olması gerekmez.
 */
class WidgetAyarEtkinligi : KucukPencere() {
    private var kimlik = 0
    private var tur = "buyuk"
    private var ayar = JSONObject()
    private var sekme = 0
    private var ustte = false
    private var yeni = false
    private var kaydir: ScrollView? = null
    private var ornek: FrameLayout? = null
    private lateinit var govde: LinearLayout

    /** Düzenlenen hızlı komutun sırası; null: yeni komut. */
    private var duzenlenen: Int? = null
    private var yarim = ""

    private val zaman = Handler(Looper.getMainLooper())
    private val kaydet = Runnable { yolla() }
    private var bekliyor = false

    private fun d(tr: String, en: String) = Dil.m(this, tr, en)

    override fun onCreate(durum: Bundle?) {
        super.onCreate(durum)
        sekme = durum?.getInt("sekme") ?: 0
        basla()
    }

    /** Açıkken başka bir widget'ın düğmesine basıldı. */
    override fun onNewIntent(niyet: Intent) {
        super.onNewIntent(niyet)
        hemen()
        intent = niyet
        sekme = 0
        duzenlenen = null
        yarim = ""
        basla()
    }

    private fun basla() {
        kimlik = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 0)
        if (AppWidgetManager.getInstance(this).getAppWidgetInfo(kimlik)?.provider?.packageName != packageName) return finish()
        // Geri tuşuyla kapatılsa da başlatıcı widget'ı yerleştirir.
        setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, kimlik))
        yeni = intent.action == AppWidgetManager.ACTION_APPWIDGET_CONFIGURE
        ustte = intent.sourceBounds?.let { it.centerY() > resources.displayMetrics.heightPixels / 2 } == true
        kur()
    }

    override fun onSaveInstanceState(durum: Bundle) {
        super.onSaveInstanceState(durum)
        durum.putInt("sekme", sekme)
    }

    override fun onConfigurationChanged(yeni: Configuration) {
        super.onConfigurationChanged(yeni)
        if (!isFinishing) kur(true)
    }

    override fun onPause() {
        hemen()
        super.onPause()
    }

    // --- kaydetme

    /** null: varsayılana döner. [cizme]: sürgü çekilirken pencere yeniden kurulmaz. */
    private fun yaz(vararg degisen: Pair<String, Any?>, kurma: Boolean = false) {
        for ((ad, deger) in degisen) if (deger == null) ayar.remove(ad) else ayar.put(ad, if (deger is List<*>) JSONArray(deger) else deger)
        if (kurma) {
            if (!bekliyor) zaman.postDelayed(kaydet, 80)
            bekliyor = true
        } else {
            yolla()
            kur(true)
        }
    }

    private fun yolla() {
        bekliyor = false
        AtolyeWidget.ayarYaz(this, mapOf("$kimlik" to ayar))
        ornekCiz()
    }

    private fun hemen() {
        zaman.removeCallbacks(kaydet)
        if (bekliyor) yolla()
    }

    // --- pencere

    private fun kur(yerinde: Boolean = false) {
        val y = if (yerinde) kaydir?.scrollY ?: 0 else 0
        tur = AtolyeWidget.turu(this, kimlik)
        ayar = AtolyeWidget.ayarJson(this, kimlik)
        renk = AtolyeWidget.renkler(this, kimlik)
        govde = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        when (sekme) {
            0 -> gorunum()
            1 -> icerik()
            else -> turler()
        }
        val enCok = (resources.displayMetrics.heightPixels * if (yeni) .42f else .46f).roundToInt()
        val kutu = object : ScrollView(this) {
            override fun onMeasure(en: Int, boy: Int) = super.onMeasure(
                en,
                MeasureSpec.makeMeasureSpec(
                    if (MeasureSpec.getMode(boy) == MeasureSpec.UNSPECIFIED) enCok else min(enCok, MeasureSpec.getSize(boy)), MeasureSpec.AT_MOST,
                ),
            )
        }.apply {
            addView(govde)
            // Kaydırma çubuğu içeriğin üstüne değil, kartın kenar boşluğuna.
            setPadding(0, 0, px(12), 0)
            scrollBarStyle = View.SCROLLBARS_OUTSIDE_OVERLAY
        }
        kaydir = kutu
        val kart = kart().apply {
            addView(LinearLayout(context).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(metin(d("Widget ayarı", "Widget settings"), 16f, ana).apply { typeface = Typeface.DEFAULT_BOLD }, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
                addView(dugme(d("Bitti", "Done"), vurgu, vurguYazi) { finish() })
            })
            if (yeni) addView(ornekKutusu(), ust(12))
            addView(LinearLayout(context).apply {
                val adlar = listOf(d("Görünüm", "Look"), d("İçerik", "Content"), d("Tür", "Type"))
                for ((i, ad) in adlar.withIndex()) addView(
                    hap(ad, i == sekme) { sekme = i; kur() }.apply { minHeight = px(42) },
                    LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f).apply { if (i > 0) marginStart = px(6) },
                )
            }, ust(12))
            addView(kutu, ust(4).apply { marginEnd = -px(12) })
        }
        goster(kart, ustte)
        if (y > 0) kutu.post { kutu.scrollTo(0, y) }
    }

    /** Boyları seçicidekiyle aynı (dp). */
    private val boylar = mapOf("kucuk" to (160 to 160), "buyuk" to (340 to 250), "kota" to (230 to 150), "dugme" to (340 to 72), "akis" to (340 to 180))

    private fun ornekKutusu(): View = FrameLayout(this).apply {
        background = GradientDrawable(GradientDrawable.Orientation.TL_BR, intArrayOf(0xFF35507A.toInt(), 0xFF7A5C8E.toInt(), 0xFFD98C5F.toInt()))
            .apply { cornerRadius = px(16).toFloat() }
        setPadding(px(10), px(10), px(10), px(10))
        val ic = FrameLayout(context).also { ornek = it }
        addView(ic, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        ornekCiz()
        // Örneğin düğmeleri çalışmaz. (Düz View bütün yüksekliği kaplardı.)
        addView(FrameLayout(context).apply { isClickable = true }, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
    }

    private fun ornekCiz() {
        val kap = ornek?.takeIf { yeni } ?: return
        val (g, y) = boylar.getValue(tur)
        val en = min(g, (min(resources.displayMetrics.widthPixels - px(24), px(560)) - px(52)) * 160 / resources.displayMetrics.densityDpi)
        kap.removeAllViews()
        val w = AtolyeWidget.gorunum(this, kimlik, en.toFloat(), y.toFloat()).apply(this, kap)
        kap.addView(w, FrameLayout.LayoutParams(px(en), px(y), Gravity.CENTER))
    }

    // --- parçalar

    private fun baslik(m: String) = govde.addView(metin(m, 13f, ikinci), ust(16))

    private fun hap(ad: String, secili: Boolean, bas: () -> Unit) = metin(ad, 14f, if (secili) vurguYazi else ana).apply {
        gravity = Gravity.CENTER
        isSingleLine = true
        ellipsize = android.text.TextUtils.TruncateAt.END
        minHeight = px(38)
        setPadding(px(13), 0, px(13), 0)
        background = zemin(if (secili) vurgu else dugmeZemin, 12)
        isSelected = secili
        setOnClickListener { bas() }
    }

    private fun haplar(liste: List<View>) = govde.addView(Akan(this, px(7)).apply { liste.forEach { addView(it) } }, ust(8))

    private fun secim(anahtar: String, secili: String, liste: List<Pair<String, String>>, varsayilan: String) =
        haplar(liste.map { (deger, ad) -> hap(ad, deger == secili) { yaz(anahtar to deger.takeIf { it != varsayilan }) } })

    @SuppressLint("SetTextI18n")
    private fun surgu(ad: String, anahtar: String, deger: Int, enAz: Int, enCok: Int, adim: Int, yazi: (Int) -> String) {
        val sayi = metin(yazi(deger), 14f, ana).apply { typeface = Typeface.DEFAULT_BOLD }
        val kademe = SeekBar(this).apply {
            max = (enCok - enAz) / adim
            progress = ((deger - enAz) / adim.toFloat()).roundToInt()
            progressTintList = ColorStateList.valueOf(vurgu)
            thumbTintList = ColorStateList.valueOf(vurgu)
            progressBackgroundTintList = ColorStateList.valueOf(ikinci)
            contentDescription = ad
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(s: SeekBar, p: Int, elle: Boolean) {
                    val v = enAz + p * adim
                    sayi.text = yazi(v)
                    yaz(anahtar to v, kurma = true)
                }
                override fun onStartTrackingTouch(s: SeekBar) {}
                override fun onStopTrackingTouch(s: SeekBar) {}
            })
        }
        fun adimla(yon: Int) = metin(if (yon < 0) "−" else "+", 20f, ana).apply {
            gravity = Gravity.CENTER
            background = zemin(dugmeZemin, 12)
            contentDescription = "$ad ${if (yon < 0) d("azalt", "less") else d("artır", "more")}"
            setOnClickListener { kademe.progress += yon }
        }
        govde.addView(LinearLayout(this).apply {
            addView(metin(ad, 13f, ikinci), LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            addView(sayi)
        }, ust(16))
        govde.addView(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(adimla(-1), LinearLayout.LayoutParams(px(42), px(40)))
            addView(kademe, LinearLayout.LayoutParams(0, px(40), 1f))
            addView(adimla(1), LinearLayout.LayoutParams(px(42), px(40)))
        }, ust(6))
    }

    @Suppress("UseSwitchCompatOrMaterialCode")
    private fun anahtar(acik: Boolean, ad: String, f: (Boolean) -> Unit) = Switch(this).apply {
        isChecked = acik
        contentDescription = ad
        val durumlar = arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf())
        thumbTintList = ColorStateList(durumlar, intArrayOf(vurgu, ikinci))
        trackTintList = ColorStateList(durumlar, intArrayOf(saydam(vurgu, .5f), saydam(ikinci, .4f)))
        setOnCheckedChangeListener { _, v -> f(v) }
    }

    private fun satir(ad: String, alt: String?, acik: Boolean, f: (Boolean) -> Unit) {
        val a = anahtar(acik, ad, f)
        govde.addView(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = px(48)
            setOnClickListener { a.toggle() }
            addView(LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                addView(metin(ad, 14f, ana))
                if (alt != null) addView(metin(alt, 12f, ikinci), ust(1))
            }, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            addView(a, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { marginStart = px(10) })
        }, ust(8))
    }

    private fun yukari(ad: String, bas: () -> Unit) = simge(R.drawable.wi_asagi, "$ad, ${d("yukarı taşı", "move up")}", bas).apply {
        rotation = 180f
        setPadding(px(8), px(8), px(8), px(8))
    }

    /** Açık olanlar kendi sırasıyla, kapalılar altta; ok bir üste taşır. */
    private fun siralanan(acik: List<String>, hepsi: Map<String, String>, degisti: (List<String>) -> Unit) {
        val gosterilen = acik.filter { it in hepsi }
        for (k in gosterilen + hepsi.keys.filter { it !in acik }) {
            val i = gosterilen.indexOf(k)
            val ad = hepsi.getValue(k)
            govde.addView(LinearLayout(this).apply {
                gravity = Gravity.CENTER_VERTICAL
                if (i > 0) addView(yukari(ad) { degisti(gosterilen.toMutableList().apply { add(i - 1, removeAt(i)) }) }, LinearLayout.LayoutParams(px(36), px(36)))
                else addView(View(context), LinearLayout.LayoutParams(px(36), px(36)))
                addView(metin(ad, 14f, if (i >= 0) ana else ikinci), LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f).apply { marginStart = px(10) })
                val acma = anahtar(i >= 0, ad) { v ->
                    val l = if (v) gosterilen + k else gosterilen - k
                    if (l.isEmpty()) kur(true) else degisti(l) // sonuncusu kapanmaz: widget boş kalırdı
                }
                addView(acma)
                setOnClickListener { acma.toggle() }
            }, ust(8))
        }
    }

    // --- görünüm

    private fun gorunum() {
        val yuzde = { n: Int -> d("%$n", "$n%") }
        surgu(d("Yazı boyu", "Text size"), "yazi", ayar.optInt("yazi", 100), 60, 150, 5, yuzde)
        baslik(d("Yazı tipi", "Font"))
        val tip = ayar.optString("yaziTipi").ifEmpty { "sistem" }
        haplar(
            listOf(
                Triple("sistem", d("Sistem", "System"), null), Triple("dar", d("Dar", "Condensed"), "sans-serif-condensed"),
                Triple("serif", "Serif", "serif"), Triple("mono", d("Eş aralıklı", "Monospace"), "monospace"),
            ).map { (deger, ad, aile) ->
                hap(ad, deger == tip) { yaz("yaziTipi" to deger.takeIf { it != "sistem" }) }.apply { if (aile != null) typeface = Typeface.create(aile, Typeface.NORMAL) }
            },
        )
        baslik(d("Zemin", "Background"))
        secim(
            "tema", ayar.optString("tema", "koyu"),
            listOf(
                "koyu" to d("Koyu", "Dark"), "siyah" to d("Siyah", "Black"), "gece" to d("Gece mavisi", "Midnight blue"),
                "acik" to d("Açık", "Light"), "sistem" to d("Sistem", "System"), "duvar" to d("Duvar kâğıdı", "Wallpaper"),
            ), "",
        )
        baslik(d("Vurgu rengi", "Accent color"))
        val secili = ayar.optLong("vurgu", 0).toInt()
        haplar(
            listOf(0L, 0xFF8B8CF8, 0xFF4C9AFF, 0xFF22B8CF, 0xFF10B981, 0xFFF5B83D, 0xFFF0803C, 0xFFEF5D6C, 0xFFE36BC0).withIndex().map { (i, r) ->
                val bu = r.toInt() == secili
                metin(if (r == 0L) "A" else "", 14f, ana).apply {
                    gravity = Gravity.CENTER
                    layoutParams = ViewGroup.LayoutParams(px(38), px(38))
                    background = GradientDrawable().apply {
                        shape = GradientDrawable.OVAL
                        setColor(if (r == 0L) dugmeZemin else r.toInt())
                        if (bu) setStroke(px(3), ana)
                    }
                    contentDescription = if (r == 0L) d("Temanın rengi", "Theme color") else d("Renk $i", "Color $i")
                    isSelected = bu
                    setOnClickListener { yaz("vurgu" to r.takeIf { it != 0L }) }
                }
            },
        )
        surgu(d("Saydamlık", "Transparency"), "saydamlik", ayar.optInt("saydamlik", 28), 0, 100, 5, yuzde)
        surgu(d("Köşe yuvarlaklığı", "Corner radius"), "kose", ayar.optInt("kose", 20), 0, 32, 4) { "$it" }
        govde.addView(dugme(d("Bu görünümü bütün widget'lara uygula", "Use this look for all widgets"), dugmeZemin, ana) {
            hemen()
            AtolyeWidget.gorunumuYay(this, kimlik)
            Toast.makeText(this, d("Bütün Atölye widget'larına uygulandı", "Applied to all Atölye widgets"), Toast.LENGTH_SHORT).show()
        }, ust(18))
    }

    // --- içerik

    private fun icerik() {
        val a = AtolyeWidget.ayar(this, kimlik)
        val s = AtolyeWidget.secenekler(this)
        if (tur == "akis") {
            komutlar(a.komutlar)
            baslik(d("Gösterdiği sohbet", "Chat it shows"))
            val secili = AtolyeWidget.akisSohbeti(this, kimlik)
            val liste = s.sohbetler.take(8).let { l -> l + s.sohbetler.filter { it.first == secili && it !in l } }
            haplar((listOf("" to d("Kendiliğinden: en son çalışan", "Automatic: latest active")) + liste).map { (id, ad) ->
                hap(ad, id == secili) { AtolyeWidget.akisSec(this, kimlik, false, 0, id); ornekCiz(); kur(true) }.apply { maxWidth = px(260) }
            })
            daralt(s, a)
        } else {
            val dar = AtolyeWidget.genislik(this, kimlik).let { if (it > 0) it < 200 else tur == "kucuk" }
            val acik = a.bolumler ?: (when {
                tur == "kota" -> listOf("kota")
                tur == "dugme" -> listOf("dugmeler")
                dar -> listOf("ozet", "dugmeler")
                else -> listOf("onay", "liste", "kota", "dugmeler")
            } - a.haric.toSet())
            baslik(d("Bölümler", "Sections"))
            siralanan(
                acik, linkedMapOf(
                    "ozet" to d("Özet: kaç ajan çalışıyor", "Summary: how many agents run"), "onay" to d("Onay kartı", "Approval card"),
                    "liste" to d("Sohbetler", "Chats"), "kota" to d("Kullanım sınırları", "Usage limits"), "dugmeler" to d("Düğmeler", "Buttons"),
                ),
            ) { yaz("bolumler" to it, "haric" to null) }
            satir(d("Başlık satırı", "Title row"), d("Atölye adı, bağlantı durumu ve yenileme.", "Atölye name, connection status and refresh."), a.baslik) { yaz("baslik" to it) }
            if ("dugmeler" in acik) {
                baslik(d("Düğmeler", "Buttons"))
                siralanan(a.dugmeler ?: if (dar) listOf("konus", "yeni") else listOf("konus", "yeni", "ara"), eylemler()) { yaz("dugmeler" to it) }
                satir(d("Düğme adları", "Button names"), d("Yer varsa simgenin yanında yazar.", "Shown next to the icon when there is room."), a.dugmeYazi) { yaz("dugmeYazi" to it) }
            }
            if ("liste" in acik) {
                baslik(d("En çok kaç sohbet", "How many chats at most"))
                haplar(listOf(0, 1, 2, 3, 5, 8).map { n -> hap(if (n == 0) d("Sığdığı kadar", "As many as fit") else "$n", a.satir == n) { yaz("oturum" to n) } })
                satir(d("İki satırlı liste", "Two-line list"), d("Altta ajan ve proje de yazar.", "Also shows the agent and project."), a.ikiSatir) { yaz("ikiSatir" to it) }
                daralt(s, a)
            }
            if ("kota" in acik) {
                baslik(d("Kullanım sınırları", "Usage limits"))
                haplar(listOf("cubuk" to d("Çubuk", "Bars"), "halka" to d("Halka", "Rings")).map { (k, ad) -> hap(ad, a.halka == (k == "halka")) { yaz("kotaBicim" to k) } })
                satir(d("Bütün sınırlar", "All limits"), d("Kapalıyken her ajanın yalnız en dolu sınırı görünür.", "When off, only each agent's fullest limit is shown."), a.kotaHepsi) { yaz("kotaHepsi" to it) }
                if (s.ajanlar.size > 1) haplar(s.ajanlar.map { (id, ad) ->
                    val acikAjan = a.kotaAjan ?: s.ajanlar.map { it.first }
                    hap(ad, id in acikAjan) {
                        val l = s.ajanlar.map { it.first }.filter { if (it == id) id !in acikAjan else it in acikAjan }
                        // Hepsi seçiliyse kayıt yok: sonradan eklenen ajan da çıksın.
                        if (l.isNotEmpty()) yaz("kotaAjan" to l.takeIf { it.size < s.ajanlar.size })
                    }
                })
            }
        }
        baslik(d("Boş yerine dokununca", "Tapping an empty area opens"))
        secim("dokun", a.dokun, listOf("uygulama" to if (tur == "akis") d("Gösterdiği sohbet", "The chat it shows") else "Atölye") + eylemler().toList(), "uygulama")
        satir(
            d("Ayar düğmesi", "Settings button"),
            d("Kapatırsan geri açmak için Atölye'nin ayarlarında \"Ana ekran widget'ı\"na git.",
                "To turn it back on, go to \"Home screen widget\" in Atölye's settings."),
            a.ayarDugme,
        ) { yaz("ayarDugme" to if (it) null else false) }
    }

    private fun eylemler() = linkedMapOf(
        "konus" to d("Konuş", "Talk"), "yeni" to d("Yeni", "New"), "ara" to d("Ara", "Search"), "masaustu" to d("Bilgisayar", "Computer"),
        "terminal" to "Terminal", "kota" to d("Kullanım", "Usage"), "yenile" to d("Yenile", "Refresh"),
    )

    private fun daralt(s: AtolyeWidget.Companion.Secenekler, a: AtolyeWidget.Ayar) {
        satir(d("Yalnız çalışanlar", "Only running"), d("Çalışan ve onay bekleyen sohbetler.", "Chats that run or wait for approval."), a.yalnizCalisan) { yaz("yalnizCalisan" to it) }
        if (s.projeler.size < 2 && a.proje.isEmpty()) return
        baslik(d("Hangi proje", "Which project"))
        val hepsi = (s.projeler + a.proje).filter { it.isNotEmpty() }.distinct()
        haplar((listOf("" to d("Bütün projeler", "All projects")) + hepsi.map { it to it }).map { (deger, ad) ->
            hap(ad, deger == a.proje) { yaz("proje" to deger.ifEmpty { null }) }.apply { maxWidth = px(260) }
        })
    }

    private fun komutlar(l: List<String>) {
        baslik(d("Hızlı komutlar (dokununca sohbete hemen gider)", "Quick commands (sent to the chat on tap)"))
        for ((i, k) in l.withIndex()) govde.addView(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            if (i > 0) addView(yukari(k) { yaz("komutlar" to l.toMutableList().apply { add(i - 1, removeAt(i)) }) }, LinearLayout.LayoutParams(px(36), px(36)))
            else addView(View(context), LinearLayout.LayoutParams(px(36), px(36)))
            addView(metin(k, 14f, if (duzenlenen == i) vurgu else ana).apply {
                maxLines = 2
                minHeight = px(40)
                gravity = Gravity.CENTER_VERTICAL
                setPadding(px(10), 0, px(10), 0)
                setOnClickListener { duzenlenen = i; yarim = k; kur(true) }
            }, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            addView(simge(R.drawable.wi_kapat, "$k, ${d("kaldır", "remove")}") {
                duzenlenen = null
                yaz("komutlar" to l.filterIndexed { n, _ -> n != i })
            }.apply { setPadding(px(9), px(9), px(9), px(9)) }, LinearLayout.LayoutParams(px(36), px(36)))
        }, ust(8))
        if (l.size >= 8 && duzenlenen == null) return
        val kutu = EditText(this).apply {
            hint = d("Yeni komut", "New command")
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            setTextColor(ana)
            setHintTextColor(saydam(ikinci, .8f))
            background = zemin(dugmeZemin, 12, false)
            setPadding(px(12), px(9), px(12), px(9))
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            imeOptions = EditorInfo.IME_ACTION_DONE
            filters = arrayOf(InputFilter.LengthFilter(200))
            setText(yarim)
            setSelection(length())
        }
        fun ekle() {
            val m = kutu.text.toString().trim()
            val i = duzenlenen?.takeIf { it < l.size }
            val baska = if (i == null) l else l.filterIndexed { n, _ -> n != i }
            duzenlenen = null
            yarim = ""
            if (m.isEmpty() || m in baska) return kur(true)
            yaz("komutlar" to baska.toMutableList().apply { add(i ?: size, m) })
        }
        kutu.setOnEditorActionListener { _, _, _ -> ekle(); true }
        govde.addView(LinearLayout(this).apply {
            addView(kutu, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            addView(dugme(if (duzenlenen == null) d("Ekle", "Add") else d("Kaydet", "Save"), dugmeZemin, ana) { ekle() }.apply { minHeight = px(40) },
                LinearLayout.LayoutParams(WRAP_CONTENT, MATCH_PARENT).apply { marginStart = px(8) })
        }, ust(10))
        if (duzenlenen != null) kutu.requestFocus()
    }

    // --- tür

    private fun turler() {
        val liste = listOf(
            Triple("akis", d("Akış", "Stream"), d("Bir sohbetin son adımları, hızlı komutlar ve onay", "A chat's latest steps, quick commands and approval")),
            Triple("buyuk", d("Ayrıntılı", "Detailed"), d("Son sohbetler, onay kartı ve kullanım sınırları", "Recent chats, approval card and usage limits")),
            Triple("kucuk", d("Küçük", "Small"), d("Kaç ajan çalışıyor ve iki düğme", "How many agents run and two buttons")),
            Triple("kota", d("Kullanım", "Usage"), d("Ajanların kullanım sınırları", "Agents' usage limits")),
            Triple("dugme", d("Kısayollar", "Shortcuts"), d("Konuş, yeni sohbet, bilgisayar, terminal", "Talk, new chat, computer, terminal")),
        )
        for ((deger, ad, aciklama) in liste) {
            val bu = deger == tur
            govde.addView(LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                background = zemin(if (bu) vurgu else dugmeZemin, 14)
                setPadding(px(14), px(10), px(14), px(10))
                isSelected = bu
                addView(metin(ad, 15f, if (bu) vurguYazi else ana).apply { typeface = Typeface.DEFAULT_BOLD })
                addView(metin(aciklama, 12.5f, if (bu) vurguYazi else ikinci), ust(2))
                setOnClickListener { AtolyeWidget.turDegistir(context, kimlik, deger); ornekCiz(); kur(true) }
            }, ust(8))
        }
    }
}

/** Sığmayanı alt satıra geçiren kap. */
private class Akan(baglam: Context, private val ara: Int) : ViewGroup(baglam) {
    override fun onMeasure(enOlcu: Int, boyOlcu: Int) {
        val en = MeasureSpec.getSize(enOlcu)
        setMeasuredDimension(en, diz(en, true))
    }

    override fun onLayout(d: Boolean, sol: Int, ust: Int, sag: Int, alt: Int) {
        diz(sag - sol, false)
    }

    private fun diz(en: Int, olc: Boolean): Int {
        var x = 0
        var y = 0
        var satir = 0
        for (i in 0 until childCount) {
            val c = getChildAt(i)
            if (olc) measureChild(c, MeasureSpec.makeMeasureSpec(en, MeasureSpec.AT_MOST), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            if (x > 0 && x + c.measuredWidth > en) {
                x = 0
                y += satir + ara
                satir = 0
            }
            if (!olc) c.layout(x, y, x + c.measuredWidth, y + c.measuredHeight)
            x += c.measuredWidth + ara
            satir = max(satir, c.measuredHeight)
        }
        return y + satir
    }

    override fun generateDefaultLayoutParams() = LayoutParams(WRAP_CONTENT, WRAP_CONTENT)
}
