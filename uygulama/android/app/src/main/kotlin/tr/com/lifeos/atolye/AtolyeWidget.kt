package tr.com.lifeos.atolye

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.SizeF
import android.util.TypedValue
import android.view.View
import android.widget.FrameLayout
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Ana ekran widget'ı. Küçük parçalardan kurulur (res/layout/w_*, üreten:
 * tool/widget_yerlesim.py): hangi bölümlerin hangi sırayla görüneceği, yazı
 * boyu, renkler ve düğmeler her widget için ayrı ayarlanır; verilmeyen ayar
 * widget'ın türüne göredir. Her boya uyar: ince bırakılınca tek satır şerit,
 * büyütülünce sığdığı kadar sohbet.
 *
 * Veriyi ve ayarları Dart gönderir (WidgetYoneticisi → "widget" kanalı) ve
 * burada SharedPreferences'ta saklanır; uygulama kapalıyken widget son bilinen
 * hâli "kapalı" olarak gösterir. Ayar ekranındaki önizleme de buradaki
 * çizimdir (onizle): ana ekranda görünenle aynıdır.
 */
open class AtolyeWidget : AppWidgetProvider() {
    override fun onUpdate(baglam: Context, yonetici: AppWidgetManager, kimlikler: IntArray) {
        for (k in kimlikler) ciz(baglam, yonetici, k, turu(javaClass))
    }

    override fun onAppWidgetOptionsChanged(
        baglam: Context, yonetici: AppWidgetManager, kimlik: Int, secenekler: Bundle?,
    ) = ciz(baglam, yonetici, kimlik, turu(javaClass))

    override fun onReceive(baglam: Context, niyet: Intent) {
        super.onReceive(baglam, niyet)
        if (niyet.action == YENILE) {
            Bildirimler.kanal?.let { k ->
                Handler(Looper.getMainLooper()).post { k.invokeMethod("widgetYenile", null) }
            }
            hepsiniGuncelle(baglam)
        }
    }

    companion object {
        const val YENILE = "tr.com.lifeos.atolye.WIDGET_YENILE"
        const val YENI = "tr.com.lifeos.atolye.YENI"
        const val ARA = "tr.com.lifeos.atolye.ARA"
        const val KULLANIM = "tr.com.lifeos.atolye.KULLANIM"
        const val MASAUSTU = "tr.com.lifeos.atolye.MASAUSTU"
        const val TERMINAL = "tr.com.lifeos.atolye.TERMINAL"
        const val AYAR = "tr.com.lifeos.atolye.WIDGET_AYAR"
        private const val DEPO = "atolye_widget"

        /** Widget seçicideki dört kayıt; yalnız ilk boyları ve başlangıç ayarları farklı. */
        private val TURLER = linkedMapOf(
            "kucuk" to AtolyeWidget::class.java, "buyuk" to AtolyeWidgetBuyuk::class.java,
            "kota" to AtolyeWidgetKota::class.java, "dugme" to AtolyeWidgetDugme::class.java,
        )

        private fun turu(sinif: Class<*>) = TURLER.entries.firstOrNull { it.value == sinif }?.key ?: "kucuk"
        fun sinif(tur: String?): Class<out AtolyeWidget> = TURLER[tur] ?: AtolyeWidget::class.java

        /** Dart'tan gelen anlık durum (JSON); kaydedip bütün widget'ları çizer. */
        fun kaydet(baglam: Context, json: String) {
            baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE).edit().putString("durum", json).apply()
            hepsiniGuncelle(baglam)
        }

        private fun hepsi(baglam: Context, f: (AppWidgetManager, Int, String) -> Unit) {
            val yonetici = AppWidgetManager.getInstance(baglam)
            for ((tur, sinif) in TURLER) {
                for (k in yonetici.getAppWidgetIds(ComponentName(baglam, sinif))) f(yonetici, k, tur)
            }
        }

        fun hepsiniGuncelle(baglam: Context) = hepsi(baglam) { y, k, tur -> ciz(baglam, y, k, tur) }

        /** Ana ekrandaki widget'lar: kimlik, tür ve dp olarak boy. */
        fun liste(baglam: Context): List<Map<String, Any>> {
            val sonuc = mutableListOf<Map<String, Any>>()
            hepsi(baglam) { y, k, tur ->
                val (g, yuk) = boy(y.getAppWidgetOptions(k))
                sonuc += mapOf("kimlik" to k, "tur" to tur, "gen" to g.toDouble(), "yuk" to yuk.toDouble())
            }
            return sonuc
        }

        // Dikeyde genişlik en dar, yükseklik en uzun değerdir.
        private fun boy(sec: Bundle): Pair<Float, Float> =
            sec.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0).let { if (it > 0) it else 110 }.toFloat() to
                sec.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0).let { if (it > 0) it else 110 }.toFloat()

        private fun ciz(baglam: Context, yonetici: AppWidgetManager, kimlik: Int, tur: String) {
            Dil.ingilizce(baglam) // Dil.s için seçimi tazele
            val v = Veri.oku(baglam)
            val a = v.ayar(kimlik, tur)
            val sec = yonetici.getAppWidgetOptions(kimlik)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                @Suppress("DEPRECATION")
                val boylar = sec.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
                if (!boylar.isNullOrEmpty()) {
                    // Android 12+: başlatıcı her boy için hazır görünümden uygun olanı seçer.
                    val harita = boylar.distinct().take(8).associateWith { Cizim(baglam, v, a, it.width, it.height).kur() }
                    yonetici.updateAppWidget(kimlik, RemoteViews(harita))
                    return
                }
            }
            val (g, y) = boy(sec)
            yonetici.updateAppWidget(kimlik, Cizim(baglam, v, a, g, y).kur())
        }

        /** Ayar ekranının önizlemesi: widget'ın kendisi, [gen]×[yuk] dp boyunda PNG olarak. */
        fun onizle(baglam: Context, json: String, kimlik: Int, tur: String, gen: Float, yuk: Float): ByteArray {
            Dil.ingilizce(baglam)
            val v = Veri(JSONObject(json), true)
            val d = baglam.resources.displayMetrics.density
            val g = (gen * d).roundToInt().coerceIn(1, 2400)
            val y = (yuk * d).roundToInt().coerceIn(1, 2400)
            val kap = FrameLayout(baglam)
            kap.addView(Cizim(baglam, v, v.ayar(kimlik, tur), gen, yuk).kur().apply(baglam, kap))
            kap.measure(
                View.MeasureSpec.makeMeasureSpec(g, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(y, View.MeasureSpec.EXACTLY),
            )
            kap.layout(0, 0, g, y)
            val resim = Bitmap.createBitmap(g, y, Bitmap.Config.ARGB_8888)
            kap.draw(Canvas(resim))
            return ByteArrayOutputStream().also { resim.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
        }
    }

    // --- veri

    private class Ayar(j: JSONObject, val tur: String) {
        val saydamlik = j.optInt("saydamlik", 28).coerceIn(0, 100)
        val kose = j.optInt("kose", 20)
        val tema: String = j.optString("tema", "koyu")

        /** 0: temanın kendi vurgusu. */
        val vurgu = j.optLong("vurgu", 0).toInt()
        val yazi = (j.optInt("yazi", 100) / 100f).coerceIn(.8f, 1.5f)

        /** Boş: bölümleri tür ve boy seçer. */
        val bolumler = dizi(j, "bolumler")
        val haric = dizi(j, "haric").orEmpty()
        val baslik = if (j.has("baslik")) j.optBoolean("baslik") else tur == "kucuk" || tur == "buyuk"
        val dugmeler = dizi(j, "dugmeler") ?: when (tur) {
            "dugme" -> listOf("konus", "yeni", "masaustu", "terminal")
            "buyuk" -> listOf("konus", "yeni", "ara")
            else -> null
        }
        val dugmeYazi = j.optBoolean("dugmeYazi", true)
        val dokun: String = j.optString("dokun", "uygulama")
        val satir = j.optInt("oturum", 0)
        val ikiSatir = j.optBoolean("ikiSatir", false)
        val yalnizCalisan = j.optBoolean("yalnizCalisan", false)
        val proje: String = j.optString("proje", "")
        val halka = j.optString("kotaBicim", if (tur == "kota") "halka" else "cubuk") == "halka"
        val kotaHepsi = j.optBoolean("kotaHepsi", tur == "kota")
        val kotaAjan = dizi(j, "kotaAjan")

        private fun dizi(j: JSONObject, ad: String) =
            j.optJSONArray(ad)?.let { d -> List(d.length()) { d.optString(it) } }
    }

    private class Kota(val ad: String, val pencere: String, val renk: Int, val yuzde: Int, val sifirlanma: Double)

    private class Veri(val j: JSONObject, val canli: Boolean) {
        val bagli = canli && j.optBoolean("bagli", false)
        val calisan = if (canli) j.optInt("calisan", 0) else 0
        val onay: JSONObject? = if (canli) j.optJSONObject("onay") else null
        val onaySayisi = if (canli) j.optInt("onaySayisi", 0) else 0

        fun ayar(kimlik: Int, tur: String): Ayar {
            val kendi = j.optJSONObject("ayarlar")?.optJSONObject("$kimlik")
            if (kendi != null) return Ayar(kendi, tur)
            val genel = JSONObject((j.optJSONObject("ayar") ?: JSONObject()).toString())
            // Genel ayarın içeriği özet widget'larınındır; kullanım ve kısayol widget'ı yalnız görünümü alır.
            if (tur == "kota" || tur == "dugme") {
                for (ad in listOf("bolumler", "haric", "baslik", "dugmeler", "kotaBicim", "kotaHepsi", "dokun")) genel.remove(ad)
            }
            return Ayar(genel, tur)
        }

        fun oturumlar(a: Ayar): List<JSONObject> {
            val d = j.optJSONArray("oturumlar") ?: JSONArray()
            return List(d.length()) { d.getJSONObject(it) }.filter {
                (a.proje.isEmpty() || it.optString("yer") == a.proje) &&
                    (!a.yalnizCalisan || it.optBoolean("onay") || it.optString("durum") == "calisiyor")
            }
        }

        fun kotalar(a: Ayar): List<Kota> {
            val d = j.optJSONArray("kota") ?: return emptyList()
            val sonuc = mutableListOf<Kota>()
            for (i in 0 until d.length()) {
                val k = d.getJSONObject(i)
                if (a.kotaAjan != null && k.optString("ajan") !in a.kotaAjan) continue
                val p = k.optJSONArray("pencereler") ?: continue
                val hepsi = List(p.length()) { n ->
                    val x = p.getJSONObject(n)
                    val sifir = x.optDouble("sifirlanma", 0.0)
                    // Uygulama kapalıyken de: zamanı geçen sınır yenilenmiştir.
                    val doldu = sifir > 0 && sifir * 1000 <= System.currentTimeMillis()
                    Kota(
                        k.optString("ajanAdi"), x.optString("ad"), k.optLong("renk", 0xFF10A37F).toInt(),
                        if (doldu) 0 else x.optInt("yuzde", 0).coerceIn(0, 100), if (doldu) 0.0 else sifir,
                    )
                }
                if (a.kotaHepsi) sonuc += hepsi else hepsi.maxByOrNull { it.yuzde }?.let { sonuc += it }
            }
            return sonuc
        }

        companion object {
            fun oku(baglam: Context): Veri {
                val ham = baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE).getString("durum", null)
                val j = try { JSONObject(ham ?: "{}") } catch (_: Exception) { JSONObject() }
                // Flutter motoru yoksa uygulama kapalıdır: son bilinen hâl gösterilir.
                return Veri(j, Bildirimler.kanal != null)
            }
        }
    }

    // --- renkler

    private class Renk(val arka: Int, val yazi: Int, val yazi2: Int, val vurgu: Int, val koyu: Boolean) {
        val onayYazi = if (koyu) 0xFFFAC775.toInt() else 0xFF854F0B.toInt()
        val yesil = if (koyu) 0xFF5DCAA5.toInt() else 0xFF0F6E56.toInt()
        val kirmizi = if (koyu) 0xFFF09595.toInt() else 0xFFA32D2D.toInt()
        val zemin = if (koyu) 0xFFFFFFFF.toInt() else 0xFF000000.toInt()

        /** Vurgu renginin üstündeki yazı. */
        val vurguYazi: Int
            get() {
                val parlak = .299 * (vurgu shr 16 and 255) + .587 * (vurgu shr 8 and 255) + .114 * (vurgu and 255)
                return if (parlak > 140) 0xFF14141C.toInt() else 0xFFFFFFFF.toInt()
            }

        companion object {
            private const val MOR = 0xFF8B8CF8.toInt()
            private val KOYU = Renk(0xFF14141C.toInt(), 0xFFECEBFF.toInt(), 0xFFC4C3DE.toInt(), MOR, true)
            private val SIYAH = Renk(0xFF000000.toInt(), 0xFFF5F5F7.toInt(), 0xFFB4B4BE.toInt(), MOR, true)
            private val GECE = Renk(0xFF0F1C33.toInt(), 0xFFEAF1FF.toInt(), 0xFFB3C2DE.toInt(), 0xFF7FB2FF.toInt(), true)
            private val ACIK = Renk(0xFFFAFAFC.toInt(), 0xFF1B1B24.toInt(), 0xFF3E3D4C.toInt(), 0xFF534AB7.toInt(), false)

            fun sec(baglam: Context, a: Ayar): Renk {
                val r = tema(baglam, a.tema)
                return if (a.vurgu == 0) r else Renk(r.arka, r.yazi, r.yazi2, a.vurgu or 0xFF000000.toInt(), r.koyu)
            }

            private fun tema(baglam: Context, tema: String): Renk {
                val gece = (baglam.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
                    Configuration.UI_MODE_NIGHT_YES
                return when (tema) {
                    "acik" -> ACIK
                    "siyah" -> SIYAH
                    "gece" -> GECE
                    "sistem" -> if (gece) KOYU else ACIK
                    "duvar" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        // Material You: duvar kağıdından türeyen sistem renkleri.
                        fun c(id: Int) = baglam.getColor(id)
                        if (gece) Renk(
                            c(android.R.color.system_neutral1_900), c(android.R.color.system_neutral1_50),
                            c(android.R.color.system_neutral2_200), c(android.R.color.system_accent1_200), true,
                        ) else Renk(
                            c(android.R.color.system_neutral1_50), c(android.R.color.system_neutral1_900),
                            c(android.R.color.system_neutral2_700), c(android.R.color.system_accent1_600), false,
                        )
                    } else if (gece) KOYU else ACIK
                    else -> KOYU
                }
            }
        }
    }

    // --- çizim

    private class Dugme(val simge: Int, val yazi: String, val eylem: String, val istek: Int)

    /** Bir widget'ın [gen]×[yuk] dp boyundaki görünümü. */
    private class Cizim(
        val baglam: Context, val v: Veri, val a: Ayar, val gen: Float, val yuk: Float,
    ) {
        val r = Renk.sec(baglam, a)

        /** Yazıların kapladığı yer sistemin yazı boyuyla da büyür. */
        val olcek = a.yazi * baglam.resources.configuration.fontScale
        val ic = gen - 28

        fun kur(): RemoteViews {
            val serit = yuk < 100
            val g = parca(if (serit) R.layout.w_yatay else R.layout.w_dikey)
            val adim = (a.kose.coerceIn(0, 32) / 4.0).roundToInt() * 4
            g.setImageViewResource(
                R.id.arka,
                when (adim) {
                    0 -> R.drawable.widget_arka_0; 4 -> R.drawable.widget_arka_4
                    8 -> R.drawable.widget_arka_8; 12 -> R.drawable.widget_arka_12
                    16 -> R.drawable.widget_arka_16; 20 -> R.drawable.widget_arka_20
                    24 -> R.drawable.widget_arka_24; 28 -> R.drawable.widget_arka_28
                    else -> R.drawable.widget_arka_32
                },
            )
            boya(g, R.id.arka, r.arka)
            g.setInt(R.id.arka, "setImageAlpha", (100 - a.saydamlik) * 255 / 100)
            g.removeAllViews(R.id.govde)
            if (serit) {
                val dolgu = px(if (yuk < 60) 8f else 12f)
                g.setViewPadding(R.id.govde, px(14f), dolgu, px(14f), dolgu)
                serit(g)
            } else {
                dikey(g)
            }
            dokun(g)
            return g
        }

        // --- yardımcılar

        fun parca(yerlesim: Int) = RemoteViews(baglam.packageName, yerlesim)
        fun px(dp: Float) = (dp * baglam.resources.displayMetrics.density).roundToInt()
        fun boya(g: RemoteViews, id: Int, renk: Int) = g.setInt(id, "setColorFilter", renk or 0xFF000000.toInt())

        fun yaz(g: RemoteViews, id: Int, metin: CharSequence, renk: Int, boy: Float) {
            g.setTextViewText(id, metin)
            g.setTextColor(id, renk)
            g.setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_SP, boy * a.yazi)
        }

        fun ac(eylem: String, istek: Int): PendingIntent = PendingIntent.getActivity(
            baglam, istek,
            Intent(baglam, MainActivity::class.java).setAction(eylem)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        /** Her sohbetin isteği kendine ait: widget'lar farklı sohbetler gösterebilir. */
        fun sohbetiAc(oturum: String): PendingIntent =
            Bildirimler.acmaNiyeti(baglam, oturum, oturum.hashCode() or 0x40000000)

        fun yenile(): PendingIntent =
            // Uygulama kapalıyken yenileyecek kimse yok: açılınca tazelenir.
            if (!v.canli) Bildirimler.acmaNiyeti(baglam, null, 6)
            else PendingIntent.getBroadcast(
                baglam, 5, Intent(baglam, AtolyeWidget::class.java).setAction(YENILE),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

        fun dugme(ad: String): Dugme? = when (ad) {
            "konus" -> Dugme(R.drawable.wi_mikrofon, Dil.s("Konuş", "Talk"), Bildirimler.SES, 2)
            "yeni" -> Dugme(R.drawable.wi_ekle, Dil.s("Yeni", "New"), YENI, 3)
            "ara" -> Dugme(R.drawable.wi_ara, Dil.s("Ara", "Search"), ARA, 4)
            "masaustu" -> Dugme(R.drawable.wi_masaustu, Dil.s("Bilgisayar", "Computer"), MASAUSTU, 7)
            "terminal" -> Dugme(R.drawable.wi_terminal, "Terminal", TERMINAL, 8)
            "kota" -> Dugme(R.drawable.wi_kota, Dil.s("Kullanım", "Usage"), KULLANIM, 9)
            "yenile" -> Dugme(R.drawable.wi_yenile, Dil.s("Yenile", "Refresh"), YENILE, 5)
            else -> null
        }

        fun niyet(d: Dugme) = if (d.eylem == YENILE) yenile() else ac(d.eylem, d.istek)

        /** Boş yere dokununca: seçilen iş; yoksa onay bekleyen sohbet ya da uygulama. */
        fun dokun(g: RemoteViews) {
            val onay = v.onay?.optString("oturum")
            val d = dugme(a.dokun)
            g.setOnClickPendingIntent(
                R.id.kok,
                if (d != null) niyet(d) else if (onay != null) sohbetiAc(onay) else Bildirimler.acmaNiyeti(baglam, null, 6),
            )
        }

        fun nokta(g: RemoteViews) = boya(
            g, R.id.nokta,
            when {
                !v.canli -> r.yazi2
                v.onaySayisi > 0 -> r.onayYazi
                v.bagli -> r.yesil
                else -> r.kirmizi
            },
        )

        // --- bölümler

        val dugmeler = (a.dugmeler ?: if (gen < 200) listOf("konus", "yeni") else listOf("konus", "yeni", "ara"))
            .mapNotNull { ad -> dugme(ad) }
        val kotalar = v.kotalar(a)

        /** Gösterilecek bölümler; verisi olmayan (onay yok, kota okunmadı) yer tutmaz. */
        fun bolumler(): List<String> {
            val secili = a.bolumler ?: when {
                a.tur == "kota" -> listOf("kota")
                a.tur == "dugme" -> listOf("dugmeler")
                gen < 200 -> listOf("ozet", "dugmeler")
                else -> listOf("onay", "liste", "kota", "dugmeler")
            } - a.haric.toSet()
            return secili.distinct().filter {
                when (it) {
                    "onay" -> v.onay != null
                    "dugmeler" -> dugmeler.isNotEmpty()
                    "kota" -> kotalar.isNotEmpty() || secili.size == 1
                    "ozet", "liste" -> true
                    else -> false
                }
            }
        }

        fun dikey(g: RemoteViews) {
            var kalan = yuk - 28
            var baslik = a.baslik
            val b = bolumler().toMutableList()
            val satirBoyu = if (a.ikiSatir) 12 + 30 * olcek else 12 + 16 * olcek
            val tekKota = b == listOf("kota") && a.halka && kotalar.isNotEmpty()
            val kotaSatiri = 19 + 13 * olcek
            fun boy(ad: String): Float = when (ad) {
                "ozet" -> 6 + 34 * olcek + if (v.onaySayisi > 0) 12 + 13 * olcek else 0f
                "onay" -> 76 + 30 * olcek
                "liste" -> 5 + satirBoyu
                "kota" -> if (a.halka) 94 + 6 * olcek else kotaSatiri * min(kotalar.size, 2)
                else -> 46f
            }
            // Yer darsa en az gerekli olan çıkar; bekleyen onay en son.
            for (ad in listOf("kota", "ozet", "dugmeler", "baslik", "liste")) {
                val gereken = (if (baslik) 24f else 0f) + b.sumOf { boy(it).toDouble() }.toFloat()
                if (gereken <= kalan || b.size <= 1 && !baslik) break
                if (ad == "baslik") baslik = false else if (b.size > 1) b.remove(ad)
            }
            if (baslik) {
                kalan -= 24
                g.addView(R.id.govde, baslikParcasi())
            }
            if (b == listOf("dugmeler")) return dugmeIzgarasi(g, kalan)
            if (tekKota) return halkaIzgarasi(g, kalan)
            for (ad in b) kalan -= boy(ad)
            // Artan yer önce sohbetlere, liste yoksa kotanın öteki pencerelerine.
            val kotaSayisi = if (a.halka || "kota" !in b) 0 else min(
                kotalar.size, min(kotalar.size, 2) + if ("liste" in b) 0 else max(0, (kalan / kotaSatiri).toInt()),
            )
            val ortala = b.size == 1 && "liste" !in b
            if (ortala) g.addView(R.id.govde, parca(R.layout.w_bosluk))
            for ((i, ad) in b.withIndex()) {
                if (i > 0 && i == b.lastIndex && "liste" !in b) g.addView(R.id.govde, parca(R.layout.w_bosluk))
                when (ad) {
                    "ozet" -> g.addView(R.id.govde, ozet())
                    "onay" -> g.addView(R.id.govde, onayKarti(v.onay!!))
                    "liste" -> {
                        g.addView(R.id.govde, liste(1 + max(0f, kalan / satirBoyu).toInt()))
                        if (i < b.lastIndex) g.addView(R.id.govde, parca(R.layout.w_bosluk))
                    }
                    "kota" -> if (a.halka) g.addView(R.id.govde, halkalar(R.layout.w_halkalar, enDolu(sigan()), 58f))
                    else if (kotalar.isEmpty()) g.addView(R.id.govde, not(kotaYok()))
                    else for (k in kotalar.take(kotaSayisi)) g.addView(R.id.govde, cubuk(k))
                    "dugmeler" -> g.addView(R.id.govde, dugmeSatiri(R.layout.w_dugmeler, dugmeler.take(max(1, (ic / 50).toInt()))))
                }
            }
            if (ortala) g.addView(R.id.govde, parca(R.layout.w_bosluk))
        }

        fun serit(g: RemoteViews) {
            val b = bolumler()
            if (b == listOf("dugmeler")) {
                g.addView(R.id.govde, dugmeSatiri(R.layout.w_dugmeler_tam, dugmeler.take(max(1, (ic / 50).toInt())), yuk >= 70))
                return
            }
            if ("kota" in b && "ozet" !in b && "liste" !in b) {
                if (kotalar.isEmpty()) return g.addView(R.id.govde, seritOzet(kotaYok()))
                val kap = parca(R.layout.w_halka_serit)
                kap.removeAllViews(R.id.parcalar)
                for (k in enDolu(max(1, (ic / (if (a.kotaHepsi) 40 + 62 * olcek else 50 + 34 * olcek)).toInt()))) {
                    val p = parca(R.layout.w_kota_serit)
                    p.setImageViewBitmap(R.id.halka, halkaResmi(k, 30f))
                    yaz(p, R.id.halka_ad, k.ad, r.yazi2, 11f)
                    yaz(p, R.id.halka_yuzde, yuzde(k) + if (a.kotaHepsi) " · ${k.pencere}" else "", r.yazi, 11f)
                    kap.addView(R.id.parcalar, p)
                }
                g.addView(R.id.govde, kap)
                return
            }
            g.addView(R.id.govde, seritOzet(durum()))
            if ("dugmeler" !in b) return
            val kap = parca(R.layout.w_dugmeler_serit)
            kap.removeAllViews(R.id.parcalar)
            for (d in dugmeler.take(((ic - 120 * olcek) / 50).toInt().coerceIn(0, dugmeler.size))) {
                kap.addView(R.id.parcalar, dugmeParcasi(d, R.layout.w_dugme_kucuk, false))
            }
            g.addView(R.id.govde, kap)
        }

        fun durum(): String {
            val parca = mutableListOf<String>()
            if (v.onaySayisi > 0) parca += Dil.s("${v.onaySayisi} onay", if (v.onaySayisi == 1) "1 approval" else "${v.onaySayisi} approvals")
            if (v.calisan > 0) parca += Dil.s("${v.calisan} çalışıyor", "${v.calisan} running")
            return when {
                !v.canli -> Dil.s("Atölye kapalı", "Atölye is closed")
                parca.isNotEmpty() -> parca.joinToString(" · ")
                v.bagli -> Dil.s("Boşta · köprü bağlı", "Idle · bridge connected")
                else -> Dil.s("Köprüye bağlanıyor…", "Connecting to bridge…")
            }
        }

        fun seritOzet(metin: String) = parca(R.layout.w_serit_ozet).also { g ->
            boya(g, R.id.simge, r.vurgu)
            nokta(g)
            yaz(g, R.id.ozet, metin, r.yazi, 13f)
        }

        fun baslikParcasi() = parca(R.layout.w_baslik).also { g ->
            boya(g, R.id.simge, r.vurgu)
            nokta(g)
            yaz(g, R.id.ad, "Atölye", r.yazi, 14f)
            val alt = when {
                ic < 190 * olcek -> ""
                !v.canli -> Dil.s("· kapalı, açmak için dokun", "· closed, tap to open")
                !v.bagli -> Dil.s("· köprüye bağlanıyor…", "· connecting to bridge…")
                v.calisan > 0 -> Dil.s("· ${v.calisan} çalışıyor", "· ${v.calisan} running")
                else -> Dil.s("· köprü bağlı", "· bridge connected")
            }
            yaz(g, R.id.alt_baslik, alt, r.yazi2, 11f)
            boya(g, R.id.yenile_simge, r.yazi2)
            g.setContentDescription(R.id.yenile, Dil.s("Yenile", "Refresh"))
            g.setOnClickPendingIntent(R.id.yenile, yenile())
        }

        fun ozet() = parca(R.layout.w_ozet).also { g ->
            yaz(g, R.id.sayi, if (v.canli) "${v.calisan}" else "–", r.yazi, 28f)
            yaz(
                g, R.id.sayi_yazi,
                when {
                    !v.canli -> Dil.s("Atölye kapalı", "Atölye is closed")
                    v.calisan > 0 -> Dil.s("ajan çalışıyor", if (v.calisan == 1) "agent running" else "agents running")
                    v.bagli -> Dil.s("boşta", "idle")
                    else -> Dil.s("bağlanıyor…", "connecting…")
                },
                r.yazi2, 12f,
            )
            if (v.onaySayisi > 0) {
                g.setViewVisibility(R.id.hap, View.VISIBLE)
                yaz(
                    g, R.id.hap,
                    Dil.s("${v.onaySayisi} onay bekliyor", if (v.onaySayisi == 1) "1 approval" else "${v.onaySayisi} approvals"),
                    r.onayYazi, 11f,
                )
                g.setOnClickPendingIntent(R.id.hap, sohbetiAc(v.onay?.optString("oturum") ?: ""))
            }
        }

        fun not(metin: String) = parca(R.layout.w_not).also { yaz(it, R.id.not, metin, r.yazi2, 12f) }

        fun liste(enCok: Int): RemoteViews {
            val kap = parca(R.layout.w_liste)
            kap.removeAllViews(R.id.parcalar)
            val hepsi = v.oturumlar(a)
            if (hepsi.isEmpty()) {
                kap.addView(
                    R.id.parcalar,
                    not(
                        when {
                            !v.canli -> Dil.s("Atölye kapalı", "Atölye is closed")
                            a.yalnizCalisan -> Dil.s("Çalışan sohbet yok", "Nothing running")
                            else -> Dil.s("Henüz sohbet yok", "No chats yet")
                        },
                    ),
                )
            }
            for (o in hepsi.take(min(enCok, if (a.satir > 0) a.satir else 20))) kap.addView(R.id.parcalar, satir(o))
            return kap
        }

        fun satir(o: JSONObject): RemoteViews {
            val g = parca(if (a.ikiSatir) R.layout.w_satir_iki else R.layout.w_satir)
            boya(g, R.id.satir_nokta, if (o.has("renk")) o.optLong("renk").toInt() else r.vurgu)
            val ajan = o.optString("ajanAdi")
            val yer = o.optString("yer").trimEnd('/').substringAfterLast('/')
            val baslik = o.optString("baslik").ifBlank { yer.ifBlank { Dil.s("Yeni sohbet", "New chat") } }
            yaz(g, R.id.satir_ad, if (a.ikiSatir || ic < 200) baslik else "$ajan · $baslik", r.yazi, 13f)
            if (a.ikiSatir) yaz(g, R.id.satir_alt, listOf(ajan, yer).filter { it.isNotBlank() }.joinToString(" · "), r.yazi2, 11f)
            val dar = ic < 200 // yer başlığın: zaman yazılmaz
            val (durum, renk) = when {
                v.canli && o.optBoolean("onay") -> (if (dar) Dil.s("onay", "approve") else Dil.s("onay bekliyor", "needs approval")) to r.onayYazi
                v.canli && o.optString("durum") == "calisiyor" -> Dil.s("çalışıyor", "running") to r.yesil
                else -> (if (dar) "" else once(o.optDouble("zaman", 0.0))) to r.yazi2
            }
            yaz(g, R.id.satir_durum, durum, renk, 11f)
            g.setOnClickPendingIntent(R.id.satir, sohbetiAc(o.optString("id")))
            return g
        }

        // --- düğmeler

        fun dugmeParcasi(d: Dugme, yerlesim: Int, yazili: Boolean) = parca(yerlesim).also { g ->
            boya(g, R.id.dugme_zemin, r.zemin)
            boya(g, R.id.dugme_simge, r.yazi)
            g.setImageViewResource(R.id.dugme_simge, d.simge)
            if (yerlesim != R.layout.w_dugme_kucuk) {
                g.setViewVisibility(R.id.dugme_yazi, if (yazili) View.VISIBLE else View.GONE)
                yaz(g, R.id.dugme_yazi, d.yazi, r.yazi, 12f)
            }
            g.setContentDescription(R.id.dugme, d.yazi)
            g.setOnClickPendingIntent(R.id.dugme, niyet(d))
        }

        fun dugmeSatiri(yerlesim: Int, liste: List<Dugme>, buyuk: Boolean = false): RemoteViews {
            val kap = parca(yerlesim)
            kap.removeAllViews(R.id.parcalar)
            val en = (ic - 6 * (liste.size - 1)) / max(1, liste.size)
            val enUzun = liste.maxOf { it.yazi.length } * 6.2f * olcek
            val yazili = a.dugmeYazi && en >= enUzun + if (buyuk) 8 else 38
            for ((i, d) in liste.withIndex()) {
                val y = when {
                    buyuk -> if (i == 0) R.layout.w_dugme_buyuk_ilk else R.layout.w_dugme_buyuk
                    else -> if (i == 0) R.layout.w_dugme_ilk else R.layout.w_dugme
                }
                kap.addView(R.id.parcalar, dugmeParcasi(d, y, yazili))
            }
            return kap
        }

        /** Yalnız düğmeler: alanı dolduran, sığmayınca alt satıra geçen büyük düğmeler. */
        fun dugmeIzgarasi(g: RemoteViews, kalan: Float) {
            val sutun = max(1, (ic / 72).toInt())
            val satir = min((dugmeler.size + sutun - 1) / sutun, max(1, (kalan / 56).toInt()))
            val adet = (dugmeler.size + satir - 1) / satir
            for ((i, l) in dugmeler.chunked(adet).take(satir).withIndex()) {
                if (i > 0) g.addView(R.id.govde, parca(R.layout.w_not).also {
                    it.setTextViewText(R.id.not, "")
                    it.setTextViewTextSize(R.id.not, TypedValue.COMPLEX_UNIT_SP, 1f)
                    it.setViewPadding(R.id.not, 0, px(4f), 0, 0)
                })
                g.addView(R.id.govde, dugmeSatiri(R.layout.w_dugmeler_dolu, l, true))
            }
        }

        // --- kota

        fun kotaYok() = Dil.s("Kullanım bilgisi henüz yok", "No usage data yet")
        fun yuzde(k: Kota) = Dil.s("%${k.yuzde}", "${k.yuzde}%")
        fun sigan() = max(1, (ic / 58).toInt())

        /** Hepsi sığmıyorsa sınıra en yakın olanlar, kendi sıralarıyla. */
        fun enDolu(n: Int) = kotalar.sortedByDescending { it.yuzde }.take(n).toSet().let { s -> kotalar.filter { it in s } }

        fun kalanSure(k: Kota): String {
            val s = (k.sifirlanma - System.currentTimeMillis() / 1000.0).toLong()
            return when {
                k.sifirlanma <= 0 || s <= 0 -> ""
                s >= 86400 -> Dil.s("${s / 86400} g", "${s / 86400} d")
                s >= 3600 -> Dil.s("${s / 3600} sa", "${s / 3600} h")
                else -> Dil.s("${max(1, s / 60)} dk", "${max(1, s / 60)} min")
            }
        }

        fun cubuk(k: Kota) = parca(R.layout.w_kota).also { g ->
            yaz(g, R.id.kota_ad, if (a.kotaHepsi) "${k.ad} · ${k.pencere}" else k.ad, r.yazi2, 11f)
            yaz(g, R.id.kota_yazi, listOf(yuzde(k), kalanSure(k)).filter { it.isNotEmpty() }.joinToString(" · "), r.yazi2, 11f)
            boya(g, R.id.kota_dolu, doluluk(k))
            g.setInt(R.id.kota_dolu, "setImageLevel", k.yuzde * 100)
        }

        /** Sınıra yaklaşınca ajanın rengi yerine uyarı rengi. */
        fun doluluk(k: Kota) = if (k.yuzde >= 90) r.kirmizi else k.renk

        fun halkalar(yerlesim: Int, liste: List<Kota>, cap: Float): RemoteViews {
            val kap = parca(yerlesim)
            kap.removeAllViews(R.id.parcalar)
            for (k in liste) {
                val g = parca(R.layout.w_halka)
                g.setImageViewBitmap(R.id.halka, halkaResmi(k, cap))
                yaz(g, R.id.halka_yuzde, yuzde(k), r.yazi, (cap * .24f / olcek * a.yazi).coerceIn(9f, 26f))
                yaz(g, R.id.halka_ad, k.ad, r.yazi, 11f)
                val alt = listOf(if (a.kotaHepsi) k.pencere else "", kalanSure(k)).filter { it.isNotEmpty() }.joinToString(" · ")
                yaz(g, R.id.halka_alt, alt, r.yazi2, 10f)
                kap.addView(R.id.parcalar, g)
            }
            return kap
        }

        fun halkaIzgarasi(g: RemoteViews, kalan: Float) {
            val sutun = sigan()
            val satir = min((kotalar.size + sutun - 1) / sutun, max(1, (kalan / 88).toInt()))
            val gosterilen = enDolu(sutun * satir)
            val adet = min(sutun, (gosterilen.size + satir - 1) / satir)
            val cap = min(ic / adet - 10, kalan / satir - 12 - 27 * olcek).coerceIn(28f, 120f)
            for (l in gosterilen.chunked(adet)) g.addView(R.id.govde, halkalar(R.layout.w_halkalar_dolu, l, cap))
        }

        fun halkaResmi(k: Kota, cap: Float): Bitmap {
            val n = px(cap)
            val resim = Bitmap.createBitmap(n, n, Bitmap.Config.ARGB_8888)
            val kalin = n * .1f
            val f = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = kalin
                strokeCap = Paint.Cap.ROUND
                color = 0x40888780
            }
            val alan = RectF(kalin / 2, kalin / 2, n - kalin / 2, n - kalin / 2)
            val c = Canvas(resim)
            c.drawArc(alan, 0f, 360f, false, f)
            f.color = doluluk(k)
            if (k.yuzde > 0) c.drawArc(alan, -90f, 3.6f * k.yuzde, false, f)
            return resim
        }

        // --- onay

        fun onayKarti(o: JSONObject) = parca(R.layout.w_onay).also { g ->
            val ek = if (v.onaySayisi > 1) " (+${v.onaySayisi - 1})" else ""
            yaz(g, R.id.onay_baslik, "${o.optString("ajanAdi")} · ${o.optString("baslik")}$ek", r.onayYazi, 12f)
            yaz(g, R.id.onay_metin, o.optString("metin"), r.yazi, 13f)
            val kimlik = o.optInt("kimlik", 90)
            val oturum = o.optString("oturum")
            val rid = o.optString("rid")
            fun karar(kap: Int, zemin: Int, yazi: Int, karar: String, metin: String) {
                g.setOnClickPendingIntent(kap, Bildirimler.kararNiyeti(baglam, kimlik, oturum, rid, karar))
                boya(g, zemin, if (karar == "izin") r.vurgu else r.zemin)
                yaz(g, yazi, metin, if (karar == "izin") r.vurguYazi else r.yazi, 12f)
            }
            karar(R.id.izin, R.id.izin_zemin, R.id.izin_yazi, "izin", Dil.s("İzin ver", "Allow"))
            karar(R.id.red, R.id.red_zemin, R.id.red_yazi, "red", Dil.s("Reddet", "Deny"))
            if (ic >= 250 * olcek) {
                karar(R.id.hep, R.id.hep_zemin, R.id.hep_yazi, "hep", Dil.s("Hep izin ver", "Always"))
            } else {
                g.setViewVisibility(R.id.hep, View.GONE)
            }
        }

        fun once(zaman: Double): String {
            if (zaman <= 0) return ""
            val d = (System.currentTimeMillis() / 1000.0 - zaman).toLong()
            return when {
                d < 60 -> Dil.s("az önce", "just now")
                d < 3600 -> Dil.s("${d / 60} dk önce", "${d / 60} min ago")
                d < 86400 -> Dil.s("${d / 3600} sa önce", "${d / 3600} h ago")
                d < 172800 -> Dil.s("dün", "yesterday")
                else -> Dil.s("${d / 86400} g önce", "${d / 86400} d ago")
            }
        }
    }
}

/** Widget seçicideki öteki kayıtlar: ilk boyları ve başlangıçtaki bölümleri farklı, davranışları aynı. */
class AtolyeWidgetBuyuk : AtolyeWidget()
class AtolyeWidgetKota : AtolyeWidget()
class AtolyeWidgetDugme : AtolyeWidget()

/**
 * Widget'ın "ayarla" adımı (yerleştirirken ya da uzun basıp yeniden
 * yapılandırırken). Ayarlar uygulamanın içinde, canlı önizlemeyle yapılır:
 * burası yalnızca Atölye'yi o widget'ın sayfasında açıp hemen kapanır.
 */
class WidgetAyarEtkinligi : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val kimlik = intent?.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
            ?: AppWidgetManager.INVALID_APPWIDGET_ID
        val ek = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, kimlik)
        setResult(RESULT_OK, ek)
        startActivity(
            Intent(this, MainActivity::class.java).setAction(AtolyeWidget.AYAR).putExtras(ek)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        )
        AtolyeWidget.hepsiniGuncelle(this)
        finish()
    }
}
