package tr.com.lifeos.atolye

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.text.SpannableString
import android.text.Spanned
import android.text.style.TypefaceSpan
import android.util.SizeF
import android.util.TypedValue
import android.view.View
import android.widget.FrameLayout
import android.widget.RemoteViews
import android.widget.Toast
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
        val turler = kimlikler.map { k -> turu(baglam, k, javaClass).also { ciz(baglam, yonetici, k, it) } }
        if ("akis" in turler) secimiBildir()
    }

    override fun onDeleted(baglam: Context, kimlikler: IntArray) {
        val akisti = kimlikler.any { turu(baglam, it, javaClass) == "akis" }
        val e = baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE).edit()
        for (k in kimlikler) e.remove("akis_$k").remove("tur_$k")
        e.apply()
        ayarSil(baglam, kimlikler)
        if (akisti) secimiBildir()
    }

    override fun onAppWidgetOptionsChanged(
        baglam: Context, yonetici: AppWidgetManager, kimlik: Int, secenekler: Bundle?,
    ) = ciz(baglam, yonetici, kimlik, turu(baglam, kimlik, javaClass))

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
        const val KOMUT = "tr.com.lifeos.atolye.WIDGET_KOMUT"
        private const val DEPO = "atolye_widget"

        /** Widget seçicideki beş kayıt; ilk boyları ve başlangıç ayarları farklı; akış kendi çizimini kullanır. */
        private val TURLER = linkedMapOf(
            "kucuk" to AtolyeWidget::class.java, "buyuk" to AtolyeWidgetBuyuk::class.java,
            "kota" to AtolyeWidgetKota::class.java, "dugme" to AtolyeWidgetDugme::class.java,
            "akis" to AtolyeWidgetAkis::class.java,
        )

        /** Ayardan başka türe çevrildiyse o, yoksa seçicide eklenen tür. */
        private fun turu(baglam: Context, kimlik: Int, sinif: Class<*>): String =
            baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE).getString("tur_$kimlik", null)?.takeIf { it in TURLER }
                ?: TURLER.entries.firstOrNull { it.value == sinif }?.key ?: "kucuk"

        fun turu(baglam: Context, kimlik: Int): String {
            val ad = AppWidgetManager.getInstance(baglam).getAppWidgetInfo(kimlik)?.provider?.className
            return turu(baglam, kimlik, TURLER.values.firstOrNull { it.name == ad } ?: AtolyeWidget::class.java)
        }

        /**
         * Ana ekrandaki widget'ı kaldırıp eklemeden başka türe çevirir. Türe özel içerik ayarı eski
         * türün adıyla saklanır, geri dönülünce yine o gelir.
         */
        fun turDegistir(baglam: Context, kimlik: Int, tur: String) {
            val eski = turu(baglam, kimlik)
            if (tur !in TURLER || tur == eski) return
            depo(baglam).edit().putString("tur_$kimlik", tur).apply()
            val kendi = Veri.oku(baglam).j.optJSONObject("ayarlar")?.optJSONObject("$kimlik")
            if (kendi == null) ciz(baglam, AppWidgetManager.getInstance(baglam), kimlik, tur) else {
                val sakla = JSONObject()
                for (ad in ICERIK) kendi.remove(ad)?.let { sakla.put(ad, it) }
                kendi.put("icerik_$eski", sakla)
                kendi.optJSONObject("icerik_$tur")?.let { i -> for (ad in i.keys()) kendi.put(ad, i.get(ad)) }
                ayarYaz(baglam, mapOf("$kimlik" to kendi))
            }
            secimiBildir()
        }

        // --- ayarlar. Widget'ın kendi penceresi burada değiştirir: hemen çizilir, uygulama kapalı olsa da
        // kaybolmaz; "ayar_bekleyen"deki değişiklikleri Dart açıkken hemen, değilken açılınca alır.

        /** Yalnız özet widget'ları ortak ayarın içeriğini izler; türe özel olanlar bunlar. */
        private val ICERIK = listOf("bolumler", "haric", "baslik", "dugmeler", "kotaBicim", "kotaHepsi", "dokun")
        private val GORUNUM = listOf("tema", "vurgu", "saydamlik", "kose", "yazi", "yaziTipi")

        private fun depo(baglam: Context) = baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE)

        private fun nesne(ham: String?) = try { JSONObject(ham ?: "{}") } catch (_: Exception) { JSONObject() }

        /** Widget'ın geçerli ayarı; kendi ayarı yoksa ortak olan. */
        fun ayarJson(baglam: Context, kimlik: Int): JSONObject = Veri.oku(baglam).ayarJson(kimlik, turu(baglam, kimlik))

        internal fun ayar(baglam: Context, kimlik: Int): Ayar {
            Dil.ingilizce(baglam)
            return Veri.oku(baglam).ayar(kimlik, turu(baglam, kimlik))
        }

        private fun isle(durum: JSONObject, ayarlar: JSONObject): JSONObject {
            val hepsi = durum.optJSONObject("ayarlar") ?: JSONObject().also { durum.put("ayarlar", it) }
            for (k in ayarlar.keys()) {
                hepsi.put(k, ayarlar.get(k))
                if (k == "genel") durum.put("ayar", ayarlar.get(k))
            }
            return durum
        }

        /** [ayarlar]: widget kimliği ya da "genel" → ayarın tamamı. */
        fun ayarYaz(baglam: Context, ayarlar: Map<String, JSONObject>) {
            val p = depo(baglam)
            val yeni = JSONObject(ayarlar)
            val bekleyen = nesne(p.getString("ayar_bekleyen", null))
            for (k in yeni.keys()) bekleyen.put(k, yeni.get(k))
            p.edit().putString("durum", isle(nesne(p.getString("durum", null)), yeni).toString())
                .putString("ayar_bekleyen", bekleyen.toString()).apply()
            hepsi(baglam) { y, k, tur -> if ("genel" in ayarlar || "$k" in ayarlar) ciz(baglam, y, k, tur) }
            ana.removeCallbacks(ayariBildir)
            ana.postDelayed(ayariBildir, 400)
        }

        private val ayariBildir = Runnable { Bildirimler.kanal?.invokeMethod("eylem", "widgetAyarDegisti") }

        /** Dart'ın henüz almadığı ayarlar; alınca silinir. */
        fun ayarAl(baglam: Context): String? {
            val p = depo(baglam)
            return p.getString("ayar_bekleyen", null)?.also { p.edit().remove("ayar_bekleyen").apply() }
        }

        private fun ayarSil(baglam: Context, kimlikler: IntArray) {
            val p = depo(baglam)
            val b = nesne(p.getString("ayar_bekleyen", null))
            if (kimlikler.map { b.remove("$it") }.any { it != null }) p.edit().putString("ayar_bekleyen", b.toString()).apply()
        }

        /** Bu widget'ın görünümü (renk, yazı, saydamlık, köşe) hepsine ve sonradan eklenecek olanlara. */
        fun gorunumuYay(baglam: Context, kimlik: Int) {
            val kaynak = ayarJson(baglam, kimlik)
            val j = Veri.oku(baglam).j
            val yeni = mutableMapOf("genel" to (j.optJSONObject("ayar") ?: JSONObject()))
            j.optJSONObject("ayarlar")?.let { a -> for (k in a.keys()) if (k != "genel") yeni[k] = a.getJSONObject(k) }
            for (a in yeni.values) for (ad in GORUNUM) if (kaynak.has(ad)) a.put(ad, kaynak.get(ad)) else a.remove(ad)
            ayarYaz(baglam, yeni)
        }

        /** Ayar penceresinin seçenekleri: sohbetler (kimlik, ad), projeler ve kullanımı bilinen ajanlar (kimlik, ad). */
        class Secenekler(val sohbetler: List<Pair<String, String>>, val projeler: List<String>, val ajanlar: List<Pair<String, String>>)

        fun secenekler(baglam: Context): Secenekler {
            val j = Veri.oku(baglam).j
            fun liste(ad: String) = j.optJSONArray(ad)?.let { d -> List(d.length()) { d.getJSONObject(it) } }.orEmpty()
            val o = liste("oturumlar")
            return Secenekler(
                o.map { it.optString("id") to it.optString("baslik").ifBlank { it.optString("yer") } }.filter { it.second.isNotBlank() },
                o.map { it.optString("yer") }.filter { it.isNotBlank() }.distinct().sorted(),
                liste("kota").map { it.optString("ajan") to it.optString("ajanAdi") },
            )
        }

        fun akisSohbeti(baglam: Context, kimlik: Int): String = akisDurumu(baglam, kimlik).optString("oturum")

        /** Ana ekranda henüz yeri olmayan widget'ın ayar penceresindeki örneği. */
        fun gorunum(baglam: Context, kimlik: Int, gen: Float, yuk: Float): RemoteViews {
            Dil.ingilizce(baglam)
            val v = Veri.oku(baglam)
            val tur = turu(baglam, kimlik)
            return Cizim(baglam, v, v.ayar(kimlik, tur), gen, yuk, kimlik, if (tur == "akis") akisDurumu(baglam, kimlik).put("liste", false) else null).kur()
        }

        /** Dikey tutuşta genişlik (dp); ana ekranda yeri yoksa 0. */
        fun genislik(baglam: Context, kimlik: Int) =
            AppWidgetManager.getInstance(baglam).getAppWidgetOptions(kimlik).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)

        fun sinif(tur: String?): Class<out AtolyeWidget> = TURLER[tur] ?: AtolyeWidget::class.java

        /** Dart'tan gelen anlık durum (JSON); kaydedip bütün widget'ları çizer. */
        fun kaydet(baglam: Context, json: String) {
            val p = depo(baglam)
            // Dart'ın henüz görmediği ayar değişikliği eski ayarla ezilmesin.
            val yeni = p.getString("ayar_bekleyen", null)?.let { isle(JSONObject(json), nesne(it)).toString() } ?: json
            p.edit().putString("durum", yeni).apply()
            if (ekranAcik(baglam)) hepsiniGuncelle(baglam)
        }

        // --- akış: gösterilen sohbetlerin son adımları

        private val ana = Handler(Looper.getMainLooper())
        @Volatile private var akis: String? = null
        private var kayitBekliyor = false
        private var ekranBekliyor = false

        /** Yazı akarken saniyede bir gelir: bellekte durur, diske seyrek yazılır, yalnız akış widget'ları çizilir. */
        fun akisKaydet(baglam: Context, json: String) {
            akis = json
            val b = baglam.applicationContext
            if (!kayitBekliyor) {
                kayitBekliyor = true
                ana.postDelayed({ kayitBekliyor = false; akisYaz(b) }, 30_000)
            }
            if (ekranAcik(b)) hepsi(b) { y, k, tur -> if (tur == "akis") ciz(b, y, k, tur) }
        }

        /** [hemen]: süreç birazdan bitiyor. */
        fun akisYaz(baglam: Context, hemen: Boolean = false) {
            val e = baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE).edit().putString("akislar", akis ?: return)
            if (hemen) e.commit() else e.apply()
        }

        /** Ekran kapalıyken çizmek pil harcar: açılınca bir kez çizilir. */
        private fun ekranAcik(baglam: Context): Boolean {
            if (baglam.getSystemService(PowerManager::class.java).isInteractive) return true
            if (ekranBekliyor) return false
            ekranBekliyor = true
            val b = baglam.applicationContext
            b.registerReceiver(object : BroadcastReceiver() {
                override fun onReceive(c: Context, i: Intent) {
                    b.unregisterReceiver(this)
                    ekranBekliyor = false
                    hepsiniGuncelle(b)
                }
            }, IntentFilter(Intent.ACTION_SCREEN_ON))
            return false
        }

        private fun akisDurumu(baglam: Context, kimlik: Int): JSONObject = try {
            JSONObject(baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE).getString("akis_$kimlik", null) ?: "{}")
        } catch (_: Exception) { JSONObject() }

        /** Widget'ta sohbet listesi açıldı, sayfası çevrildi ya da sohbet seçildi. */
        fun akisSec(baglam: Context, kimlik: Int, liste: Boolean, sayfa: Int, oturum: String?) {
            val j = akisDurumu(baglam, kimlik).put("liste", liste).put("sayfa", sayfa)
            if (oturum != null) j.put("oturum", oturum)
            baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE).edit().putString("akis_$kimlik", j.toString()).apply()
            ciz(baglam, AppWidgetManager.getInstance(baglam), kimlik, "akis")
            if (oturum != null) secimiBildir()
        }

        /** Dart hangi sohbetleri izleyeceğini buradan öğrenir. */
        private fun secimiBildir() {
            Bildirimler.kanal?.let { k -> ana.post { k.invokeMethod("eylem", "akisSecimi") } }
        }

        /** Pencereler widget'la aynı renkte açılır: zemin, yazı, ikinci yazı, vurgu, vurgunun yazısı. */
        fun renkler(baglam: Context, kimlik: Int): IntArray {
            val r = Renk.sec(baglam, ayar(baglam, kimlik))
            return intArrayOf(r.arka, r.yazi, r.yazi2, r.vurgu, r.vurguYazi)
        }

        fun komutlar(baglam: Context, kimlik: Int): List<String> {
            Dil.ingilizce(baglam)
            return Veri.oku(baglam).ayar(kimlik, "akis").komutlar
        }

        /**
         * MainActivity dışarıya açık: başka bir uygulama aynı niyeti kurup ajana komut veremesin diye
         * widget'ın niyetleri bu cihaza özel anahtarı taşır.
         */
        private fun anahtar(baglam: Context): String {
            val p = baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE)
            return p.getString("anahtar", null) ?: java.util.UUID.randomUUID().toString().also { p.edit().putString("anahtar", it).apply() }
        }

        /** Niyetteki komut; widget'tan gelmediyse null. */
        fun komut(baglam: Context, niyet: Intent?): String? =
            niyet?.takeIf { it.action == KOMUT && it.getStringExtra("anahtar") == anahtar(baglam) }?.getStringExtra("komut")

        /** Uygulamayı komutla açar: kapalıyken ya da uygulama kilidi varken komut oradan gider. */
        fun komutNiyeti(baglam: Context, oturum: String, metin: String?): Intent =
            Intent(baglam, MainActivity::class.java).setAction(KOMUT)
                .setData(Uri.fromParts("atolye-komut", "$oturum/${metin ?: "|dur"}", null))
                .putExtra("anahtar", anahtar(baglam))
                .putExtra("komut", JSONObject().put("oturum", oturum).also { if (metin != null) it.put("metin", metin) }.toString())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

        private fun hepsi(baglam: Context, f: (AppWidgetManager, Int, String) -> Unit) {
            val yonetici = AppWidgetManager.getInstance(baglam)
            for (sinif in TURLER.values) {
                for (k in yonetici.getAppWidgetIds(ComponentName(baglam, sinif))) f(yonetici, k, turu(baglam, k, sinif))
            }
        }

        fun hepsiniGuncelle(baglam: Context) = hepsi(baglam) { y, k, tur -> ciz(baglam, y, k, tur) }

        /** Ana ekrandaki widget'lar: kimlik, tür ve dp olarak boy. */
        fun liste(baglam: Context): List<Map<String, Any>> {
            val sonuc = mutableListOf<Map<String, Any>>()
            hepsi(baglam) { y, k, tur ->
                val (g, yuk) = boy(y.getAppWidgetOptions(k))
                val w = mutableMapOf<String, Any>("kimlik" to k, "tur" to tur, "gen" to g.toDouble(), "yuk" to yuk.toDouble())
                if (tur == "akis") akisDurumu(baglam, k).optString("oturum").takeIf { it.isNotEmpty() }?.let { w["oturum"] = it }
                sonuc += w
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
            val secim = if (tur == "akis") akisDurumu(baglam, kimlik) else null
            val sec = yonetici.getAppWidgetOptions(kimlik)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                @Suppress("DEPRECATION")
                val boylar = sec.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
                if (!boylar.isNullOrEmpty()) {
                    // Android 12+: başlatıcı her boy için hazır görünümden uygun olanı seçer.
                    val harita = boylar.distinct().take(8).associateWith { Cizim(baglam, v, a, it.width, it.height, kimlik, secim).kur() }
                    yonetici.updateAppWidget(kimlik, RemoteViews(harita))
                    return
                }
            }
            val (g, y) = boy(sec)
            yonetici.updateAppWidget(kimlik, Cizim(baglam, v, a, g, y, kimlik, secim).kur())
        }

        /** Ayar ekranının önizlemesi: widget'ın kendisi, [gen]×[yuk] dp boyunda PNG olarak. */
        fun onizle(baglam: Context, json: String, kimlik: Int, tur: String, gen: Float, yuk: Float): ByteArray {
            Dil.ingilizce(baglam)
            val v = Veri(JSONObject(json), true)
            val d = baglam.resources.displayMetrics.density
            val g = (gen * d).roundToInt().coerceIn(1, 2400)
            val y = (yuk * d).roundToInt().coerceIn(1, 2400)
            val kap = FrameLayout(baglam)
            // Önizlemede liste kapalı durur: ayarlanan görünüm akışın kendisi.
            val secim = if (tur == "akis") akisDurumu(baglam, kimlik).put("liste", false) else null
            kap.addView(Cizim(baglam, v, v.ayar(kimlik, tur), gen, yuk, kimlik, secim).kur().apply(baglam, kap))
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

    internal class Ayar(j: JSONObject, val tur: String) {
        val saydamlik = j.optInt("saydamlik", 28).coerceIn(0, 100)
        val kose = j.optInt("kose", 20)
        val tema: String = j.optString("tema", "koyu")

        /** 0: temanın kendi vurgusu. */
        val vurgu = j.optLong("vurgu", 0).toInt()
        val yazi = (j.optInt("yazi", 100) / 100f).coerceIn(.6f, 1.5f)

        /** null: telefonun kendi yazı tipi. */
        val yaziTipi = when (j.optString("yaziTipi")) {
            "dar" -> "sans-serif-condensed"
            "serif" -> "serif"
            "mono" -> "monospace"
            else -> null
        }

        /** Akış widget'ının tek dokunuşluk komutları. */
        val komutlar = dizi(j, "komutlar")
            ?: listOf(Dil.s("Devam et", "Continue"), Dil.s("Testleri çalıştır", "Run the tests"), Dil.s("Özetle", "Summarize"))

        /** Boş: bölümleri tür ve boy seçer. */
        val bolumler = dizi(j, "bolumler")
        val haric = dizi(j, "haric").orEmpty()
        val ayarDugme = j.optBoolean("ayarDugme", true)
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

        fun ayar(kimlik: Int, tur: String) = Ayar(ayarJson(kimlik, tur), tur)

        fun ayarJson(kimlik: Int, tur: String): JSONObject {
            j.optJSONObject("ayarlar")?.optJSONObject("$kimlik")?.let { return it }
            val genel = JSONObject((j.optJSONObject("ayar") ?: JSONObject()).toString())
            // Genel ayarın içeriği özet widget'larınındır; ötekiler yalnız görünümü alır.
            if (tur == "kota" || tur == "dugme" || tur == "akis") {
                for (ad in ICERIK) genel.remove(ad)
            }
            return genel
        }

        fun oturum(id: String): JSONObject? {
            val d = j.optJSONArray("oturumlar") ?: return null
            return (0 until d.length()).firstNotNullOfOrNull { i -> d.getJSONObject(i).takeIf { id.isNotEmpty() && it.optString("id") == id } }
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
                val akislar = akis ?: baglam.getSharedPreferences(DEPO, Context.MODE_PRIVATE).getString("akislar", null)
                if (akislar != null) try { j.put("akislar", JSONObject(akislar)) } catch (_: Exception) {}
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
        val kimlik: Int = 0, val secim: JSONObject? = null,
    ) {
        val r = Renk.sec(baglam, a)

        /** Yazıların kapladığı yer sistemin yazı boyuyla da büyür. */
        val olcek = a.yazi * baglam.resources.configuration.fontScale
        val ic = gen - 28

        fun kur(): RemoteViews {
            val serit = yuk < 100
            val akis = if (a.tur == "akis") AkisCizimi(this) else null
            val g = parca(if (serit) R.layout.w_yatay else if (akis?.iki == true) R.layout.w_akis_iki else R.layout.w_dikey)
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
                if (akis != null) akis.serit(g) else serit(g)
            } else {
                if (akis != null) akis.dikey(g) else dikey(g)
            }
            dokun(g, akis?.oturum)
            return g
        }

        // --- yardımcılar

        fun parca(yerlesim: Int) = RemoteViews(baglam.packageName, yerlesim)
        fun px(dp: Float) = (dp * baglam.resources.displayMetrics.density).roundToInt()
        fun boya(g: RemoteViews, id: Int, renk: Int) = g.setInt(id, "setColorFilter", renk or 0xFF000000.toInt())

        fun yaz(g: RemoteViews, id: Int, metin: CharSequence, renk: Int, boy: Float) {
            g.setTextViewText(id, a.yaziTipi?.let { tip ->
                SpannableString(metin).apply { setSpan(TypefaceSpan(tip), 0, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE) }
            } ?: metin)
            g.setTextColor(id, renk)
            g.setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_SP, boy * a.yazi)
        }

        fun ac(eylem: String, istek: Int): PendingIntent = PendingIntent.getActivity(
            baglam, istek,
            Intent(baglam, MainActivity::class.java).setAction(eylem)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        /** Ana ekranın üstünde açılan ayar penceresi. */
        fun ayarla(): PendingIntent = PendingIntent.getActivity(
            baglam, 0,
            Intent(baglam, WidgetAyarEtkinligi::class.java).setData(Uri.fromParts("atolye-ayar", "$kimlik", null))
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, kimlik).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val ayarAdi = Dil.s("Widget ayarı", "Widget settings")

        /** Başlığı olmayan görünümde: köşede, içerik ona yer açar ([yer]: halkalar zaten boş bırakır). */
        fun ayarKosesi(g: RemoteViews, yer: Boolean) {
            if (!a.ayarDugme) return
            g.setViewVisibility(R.id.ayar_kose, View.VISIBLE)
            boya(g, R.id.ayar_kose_simge, r.yazi2)
            g.setContentDescription(R.id.ayar_kose, ayarAdi)
            g.setOnClickPendingIntent(R.id.ayar_kose, ayarla())
            if (yer) g.setViewPadding(R.id.govde, px(14f), px(14f), px(38f), px(14f))
        }

        /** Tek satırlık şeridin sonundaki ayar düğmesi. */
        fun ayarParcasi() = parca(R.layout.w_dugme_kucuk).also { g ->
            g.setViewVisibility(R.id.dugme_zemin, View.GONE)
            boya(g, R.id.dugme_simge, r.yazi2)
            g.setImageViewResource(R.id.dugme_simge, R.drawable.wi_ayar)
            g.setContentDescription(R.id.dugme, ayarAdi)
            g.setOnClickPendingIntent(R.id.dugme, ayarla())
        }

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

        /** Boş yere dokununca: seçilen iş; yoksa gösterilen ya da onay bekleyen sohbet, o da yoksa uygulama. */
        fun dokun(g: RemoteViews, gosterilen: String? = null) {
            val onay = gosterilen ?: v.onay?.optString("oturum")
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
            } else ayarKosesi(g, !tekKota && b != listOf("ozet"))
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
                val yer = if (a.ayarDugme) 50 else 0
                g.addView(R.id.govde, dugmeSatiri(R.layout.w_dugmeler_tam, dugmeler.take(max(1, ((ic - yer) / 50).toInt())), yuk >= 70, ic - yer).also {
                    if (a.ayarDugme) it.addView(R.id.parcalar, ayarParcasi())
                })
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
                if (a.ayarDugme) g.addView(R.id.govde, ayarParcasi())
                return
            }
            g.addView(R.id.govde, seritOzet(durum()))
            if ("dugmeler" !in b) {
                if (a.ayarDugme) g.addView(R.id.govde, ayarParcasi())
                return
            }
            val kap = parca(R.layout.w_dugmeler_serit)
            kap.removeAllViews(R.id.parcalar)
            for (d in dugmeler.take(((ic - 120 * olcek - if (a.ayarDugme) 50 else 0) / 50).toInt().coerceIn(0, dugmeler.size))) {
                kap.addView(R.id.parcalar, dugmeParcasi(d, R.layout.w_dugme_kucuk, false))
            }
            if (a.ayarDugme) kap.addView(R.id.parcalar, ayarParcasi())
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
            yaz(g, R.id.ad, if (a.ayarDugme && ic < 112 * olcek) "" else "Atölye", r.yazi, 14f) // en küçük boyda yer ayar düğmesinin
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
            // Dar widget'ta ikisi sığmaz: yenileme zaten kendiliğinden olur.
            if (a.ayarDugme && ic < 160 * olcek) g.setViewVisibility(R.id.yenile, View.GONE)
            g.setViewVisibility(R.id.ayar, if (a.ayarDugme) View.VISIBLE else View.GONE)
            boya(g, R.id.ayar_simge, r.yazi2)
            g.setContentDescription(R.id.ayar, ayarAdi)
            g.setOnClickPendingIntent(R.id.ayar, ayarla())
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

        fun dugmeSatiri(yerlesim: Int, liste: List<Dugme>, buyuk: Boolean = false, ic: Float = this.ic): RemoteViews {
            val kap = parca(yerlesim)
            kap.removeAllViews(R.id.parcalar)
            val en = (ic - 6 * (liste.size - 1)) / max(1, liste.size)
            val enUzun = liste.maxOf { it.yazi.length } * 6.2f * olcek
            val yazili = a.dugmeYazi && en >= enUzun + if (buyuk) -4 else 38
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

        fun onayKarti(o: JSONObject, sayi: Int = v.onaySayisi, ic: Float = this.ic) = parca(R.layout.w_onay).also { g ->
            val ek = if (sayi > 1) " (+${sayi - 1})" else ""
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

    /**
     * Akış widget'ı: bir sohbetin son adımları, onayı ve hızlı komutlar. Sohbet adına dokununca
     * widget'ın içinde liste açılır. Kaydırma yoktur, sayfa düğmeleri vardır: başlatıcının kendi
     * kaydırma hareketleriyle çakışmaz, her Android'de aynı çalışır.
     */
    private class AkisCizimi(val c: Cizim) {
        val v = c.v
        val a = c.a
        val r = c.r
        val o = c.olcek
        private val hepsi = v.oturumlar(a)
        private val secili = c.secim?.optString("oturum").orEmpty()

        /** Seçilen sohbet; seçilmediyse ya da silindiyse listenin başındaki (WidgetAkisi.gosterilen ile aynı). */
        val sohbet: JSONObject? = v.oturum(secili) ?: hepsi.firstOrNull()
        val oturum: String? = sohbet?.optString("id")
        private val akis = v.j.optJSONObject("akislar")?.optJSONObject(oturum ?: "")
        private val onay = if (v.canli) akis?.optJSONObject("onay") else null
        private val calisiyor = v.canli && sohbet?.optString("durum") == "calisiyor"
        val iki = c.gen >= 520 && c.yuk >= 170
        private val listeAcik = !iki && c.secim?.optBoolean("liste") == true
        private val sayfa = c.secim?.optInt("sayfa") ?: 0

        /** Akışın sütun genişliği. */
        private val en = if (iki) (c.gen - 49) * .68f else c.ic
        private val satirBoyu = 6 + 16 * o
        private val ust = max(38f, 2 + 30 * o)
        private val kilitli = Kilit.acik(c.baglam)

        // --- niyetler. Veri adresi her düğmeyi ayrı tutar: birinin komutu ötekine geçmez.

        private fun yayin(eylem: String, ayrac: String, doldur: Intent.() -> Unit): PendingIntent = PendingIntent.getBroadcast(
            c.baglam, 0,
            Intent(c.baglam, AkisAlici::class.java).setAction(eylem)
                .setData(Uri.fromParts("atolye-widget", "${c.kimlik}/$ayrac", null)).apply(doldur),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun sec(liste: Boolean, sayfa: Int = 0, oturum: String? = null) =
            yayin(AkisAlici.SEC, "sec/$liste/$sayfa/${oturum ?: "-"}") {
                putExtra("kimlik", c.kimlik).putExtra("liste", liste).putExtra("sayfa", sayfa)
                if (oturum != null) putExtra("oturum", oturum)
            }

        private fun gonder(oturum: String, metin: String?): PendingIntent =
            if (v.canli && !kilitli) yayin(AkisAlici.GONDER, "gonder/$oturum/${metin ?: "|dur"}") {
                putExtra("oturum", oturum)
                if (metin != null) putExtra("metin", metin)
            } else etkinlik(AtolyeWidget.komutNiyeti(c.baglam, oturum, metin))

        private fun etkinlik(niyet: Intent): PendingIntent = PendingIntent.getActivity(
            c.baglam, 0, niyet, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun yazma(ses: Boolean) = etkinlik(
            Intent(c.baglam, KomutPenceresi::class.java)
                .setData(Uri.fromParts("atolye-yaz", "${c.kimlik}/$oturum/$ses", null))
                .putExtra("oturum", oturum).putExtra("baslik", baslik(sohbet!!)).putExtra("kimlik", c.kimlik).putExtra("ses", ses)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )

        // --- parçalar

        /** Android 12+: aynı parça yeniden çizimde korunur, dönen simge her saniye baştan başlamaz. */
        private fun RemoteViews.ekle(kap: Int, parca: RemoteViews, sabit: Int) =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) addStableView(kap, parca, sabit) else addView(kap, parca)

        private fun baslik(x: JSONObject): String {
            val yer = x.optString("yer").trimEnd('/').substringAfterLast('/')
            return x.optString("baslik").ifBlank { yer.ifBlank { Dil.s("Yeni sohbet", "New chat") } }
        }

        private fun ajanRengi(x: JSONObject) = if (x.has("renk")) x.optLong("renk").toInt() else r.vurgu

        /** Sohbetin durumu ve rengi. */
        private fun durum(x: JSONObject): Pair<String, Int> = when {
            v.canli && x.optBoolean("onay") -> Dil.s("onay bekliyor", "needs approval") to r.onayYazi
            v.canli && x.optString("durum") == "calisiyor" -> Dil.s("çalışıyor", "running") to r.yesil
            else -> c.once(x.optDouble("zaman", 0.0)) to r.yazi2
        }

        private fun kare(g: RemoteViews, ad: String, simge: Int, aciklama: String, niyet: PendingIntent) {
            val (kap, zemin, resim) = when (ad) {
                "sol" -> Triple(R.id.sol, R.id.sol_zemin, R.id.sol_simge)
                "sag" -> Triple(R.id.sag, R.id.sag_zemin, R.id.sag_simge)
                "bir" -> Triple(R.id.bir, R.id.bir_zemin, R.id.bir_simge)
                "iki" -> Triple(R.id.iki, R.id.iki_zemin, R.id.iki_simge)
                "ayar" -> Triple(R.id.ayar, R.id.ayar_zemin, R.id.ayar_simge)
                else -> Triple(R.id.mik, R.id.mik_zemin, R.id.mik_simge)
            }
            g.setViewVisibility(kap, View.VISIBLE)
            c.boya(g, zemin, r.zemin)
            c.boya(g, resim, r.yazi)
            g.setImageViewResource(resim, simge)
            g.setContentDescription(kap, aciklama)
            g.setOnClickPendingIntent(kap, niyet)
        }

        private fun hap(yerlesim: Int, metin: String, niyet: PendingIntent, dolu: Boolean = false) = c.parca(yerlesim).also { hapKur(it, metin, niyet, dolu) }

        private fun hapKur(g: RemoteViews, metin: String, niyet: PendingIntent, dolu: Boolean) {
            g.setViewVisibility(R.id.hizli, View.VISIBLE)
            c.boya(g, R.id.hizli_zemin, r.zemin)
            c.boya(g, R.id.hizli_dolu, r.vurgu)
            g.setViewVisibility(R.id.hizli_dolu, if (dolu) View.VISIBLE else View.INVISIBLE)
            c.yaz(g, R.id.hizli_yazi, metin, if (dolu) r.vurguYazi else r.yazi, 12f)
            g.setOnClickPendingIntent(R.id.hizli, niyet)
        }

        private fun hapEni(metin: String) = 30 + metin.length * 6.4f * o

        private fun ayarDugmesi(g: RemoteViews) {
            if (a.ayarDugme) kare(g, "ayar", R.drawable.wi_ayar, c.ayarAdi, c.ayarla())
        }

        private fun ustParca(): RemoteViews = c.parca(R.layout.w_akis_ust).also { g ->
            val s = sohbet
            if (s == null) {
                c.yaz(g, R.id.ad, "Atölye", r.yazi, 14f)
                c.yaz(g, R.id.alt_baslik, c.durum(), r.yazi2, 11f)
                g.setViewVisibility(R.id.ok, View.GONE)
                g.setViewVisibility(R.id.iki, View.GONE)
                ayarDugmesi(g)
                return@also
            }
            c.boya(g, R.id.satir_nokta, ajanRengi(s))
            c.yaz(g, R.id.ad, baslik(s), r.yazi, 14f)
            val (yazi, renk) = when {
                !v.canli -> Dil.s("kapalı · son durum", "closed · last state") to r.yazi2
                !v.bagli -> Dil.s("köprüye bağlanıyor…", "connecting to bridge…") to r.yazi2
                onay == null && calisiyor && akis?.isNull("etkinlik") == false ->
                    akis.optString("etkinlik").replaceFirstChar { it.lowercase(if (Dil.en) java.util.Locale.ENGLISH else java.util.Locale.forLanguageTag("tr")) } to r.yazi2
                else -> durum(s).let { it.first to if (it.second == r.yesil) r.yazi2 else it.second }
            }
            c.yaz(g, R.id.alt_baslik, listOf(s.optString("ajanAdi"), yazi).filter { it.isNotBlank() }.joinToString(" · "), renk, 11f)
            c.boya(g, R.id.ok, r.yazi2)
            if (iki) {
                g.setViewVisibility(R.id.ok, View.GONE)
                g.setOnClickPendingIntent(R.id.sec, c.sohbetiAc(oturum!!))
            } else {
                g.setContentDescription(R.id.sec, Dil.s("${baslik(s)}, sohbet seç", "${baslik(s)}, pick a chat"))
                g.setOnClickPendingIntent(R.id.sec, sec(true))
                val bekleyen = if (v.canli) v.oturumlar(a).count { it.optBoolean("onay") && it.optString("id") != oturum } else 0
                if (bekleyen > 0 && en >= 250 * o) {
                    g.setViewVisibility(R.id.hap, View.VISIBLE)
                    c.yaz(g, R.id.hap, Dil.s("+$bekleyen onay", "+$bekleyen waiting"), r.onayYazi, 11f)
                }
            }
            if (calisiyor && v.bagli) kare(g, "bir", R.drawable.wi_dur, Dil.s("Durdur", "Stop"), gonder(oturum!!, null))
            // Komut satırına yer yoksa yazma düğmesi buraya gelir; sohbet boş yere dokununca açılır.
            if (v.bagli && onay == null && c.yuk - 28 - ust < 46) kare(g, "iki", R.drawable.wi_kalem, Dil.s("Komut yaz", "Write a command"), yazma(false))
            else if (en >= if (a.ayarDugme) 360 else 200) kare(g, "iki", R.drawable.wi_ac, Dil.s("Sohbeti aç", "Open chat"), c.sohbetiAc(oturum!!))
            else g.setViewVisibility(R.id.iki, View.GONE)
            // Dar widget'ta ada yer kalsın: çalışırken yalnız durdurma, ayar sohbet listesinin başında da var.
            if (en >= 200 || !calisiyor) ayarDugmesi(g)
        }

        private fun simge(tur: String) = when (tur) {
            "sen" -> R.drawable.wi_sen
            "komut" -> R.drawable.wi_terminal
            "oku", "dosya" -> R.drawable.wi_dosya
            "yaz" -> R.drawable.wi_kalem
            "ara", "inceleme" -> R.drawable.wi_ara
            "web" -> R.drawable.wi_web
            "plan" -> R.drawable.wi_onay
            "hata" -> R.drawable.wi_hata
            "ajan", "arac" -> R.drawable.wi_ajan
            else -> R.drawable.wi_metin
        }

        /** Son adımlar; sığdığı kadar, en yenisi altta. Ajanın yazdığı son söz birkaç satır tutabilir. */
        private fun satirlar(yer: Float): RemoteViews {
            val kap = c.parca(R.layout.w_akis_satirlar)
            kap.removeAllViews(R.id.parcalar)
            val d = akis?.optJSONArray("satirlar")
            val liste = if (d == null) emptyList() else List(d.length()) { d.getJSONObject(it) }
            if (liste.isEmpty()) {
                val yazi = when {
                    sohbet == null -> if (v.canli) Dil.s("Henüz sohbet yok", "No chats yet") else Dil.s("Açmak için dokun", "Tap to open")
                    !v.canli -> Dil.s("Akışı görmek için Atölye'yi aç", "Open Atölye to see the stream")
                    akis?.optBoolean("hata") == true -> Dil.s("Akış alınamadı", "Could not load the stream")
                    akis == null || akis.optBoolean("yukleniyor") -> Dil.s("Yükleniyor…", "Loading…")
                    else -> Dil.s("Henüz bir şey yok", "Nothing here yet")
                }
                kap.addView(R.id.parcalar, c.not(yazi))
                kap.setInt(R.id.parcalar, "setGravity", android.view.Gravity.TOP)
                return kap
            }
            val sigan = max(1, ((yer - 6) / satirBoyu).toInt())
            var kalan = yer - 6
            val parcalar = mutableListOf<RemoteViews>()
            for ((i, x) in liste.asReversed().withIndex()) {
                if (parcalar.isNotEmpty() && kalan < satirBoyu) break
                val tur = x.optString("t")
                val metin = x.optString("m")
                val ek = x.optString("e")
                val sigar = (en - 21 - if (ek.isEmpty()) 0f else 8 + ek.length * 6 * o) / (6.5f * o)
                // Son söz yerin yarısından çoğunu alabilir, eskiler en çok iki satır.
                val enCok = when {
                    tur != "metin" -> 1
                    i == 0 -> max(1, (sigan * .7f).roundToInt())
                    sigan >= 9 -> 2
                    else -> 1
                }
                val n = min(kotlin.math.ceil(metin.length / sigar * 1.08f).toInt().coerceIn(1, enCok), max(1, 1 + ((kalan - satirBoyu) / (16 * o)).toInt()))
                kalan -= satirBoyu + (n - 1) * 16 * o
                val canli = i == 0 && calisiyor && v.bagli
                val doner = canli && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                val g = c.parca(if (doner) R.layout.w_akis_satir_canli else R.layout.w_akis_satir)
                // Simge ilk satırın hizasında durur.
                g.setViewPadding(R.id.simge_yer, 0, 0, 0, ((n - 1) * 15.2f * o * c.baglam.resources.displayMetrics.density).roundToInt())
                if (doner) {
                    // Eski Android'lerde her çizimde baştan başlardı: orada simge vurgu renginde durur.
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        g.setColorStateList(R.id.donen, "setIndeterminateTintList", android.content.res.ColorStateList.valueOf(r.vurgu))
                    }
                } else {
                    g.setImageViewResource(R.id.satir_nokta, simge(tur))
                    c.boya(g, R.id.satir_nokta, if (tur == "hata") r.kirmizi else if (tur == "sen" || canli) r.vurgu else r.yazi2)
                }
                c.yaz(g, R.id.satir_ad, metin, if (tur == "hata") r.kirmizi else r.yazi, 13f)
                if (n > 1) g.setInt(R.id.satir_ad, "setMaxLines", n)
                c.yaz(g, R.id.satir_durum, ek, if (ek.startsWith("+") || ek.startsWith("−")) r.yazi2 else r.kirmizi, 11f)
                g.setViewVisibility(R.id.satir_durum, if (ek.isEmpty()) View.GONE else View.VISIBLE)
                parcalar += g
            }
            // Satırlar yeri doldurmuyorsa başlığın altından başlar.
            if (kalan >= satirBoyu) kap.setInt(R.id.parcalar, "setGravity", android.view.Gravity.TOP)
            // Dönen simgeli satır hep aynı kimlikte: yeniden çizimde yerinde kalır.
            for ((i, g) in parcalar.asReversed().withIndex()) {
                if (i == parcalar.lastIndex && calisiyor && v.bagli) kap.ekle(R.id.parcalar, g, 7) else kap.addView(R.id.parcalar, g)
            }
            return kap
        }

        private fun yazSatiri(kisayol: Boolean): RemoteViews = c.parca(R.layout.w_akis_yaz).also { g ->
            c.boya(g, R.id.yaz_zemin, r.zemin)
            c.boya(g, R.id.yaz_simge, r.yazi2)
            if (v.canli && !v.bagli) {
                g.setImageViewResource(R.id.yaz_simge, R.drawable.wi_yenile)
                c.yaz(g, R.id.yaz_yazi, Dil.s("Yeniden bağlan", "Reconnect"), r.yazi, 13f)
                g.setOnClickPendingIntent(R.id.yaz, c.yenile())
                g.setViewVisibility(R.id.mik, View.GONE)
                return@also
            }
            c.yaz(g, R.id.yaz_yazi, Dil.s("Komut yaz", "Write a command"), r.yazi2, 13f)
            g.setOnClickPendingIntent(R.id.yaz, yazma(false))
            kare(g, "mik", R.drawable.wi_mikrofon, Dil.s("Sesle yaz", "Dictate"), yazma(true))
            val ilk = a.komutlar.firstOrNull()
            if (kisayol && ilk != null && en - 44 - hapEni(ilk) >= 60 + 62 * o) hapKur(g, ilk, gonder(oturum!!, ilk), true)
        }

        private fun haplar(): RemoteViews? {
            if (v.canli && !v.bagli) return null
            val kap = c.parca(R.layout.w_akis_haplar)
            kap.removeAllViews(R.id.parcalar)
            var yer = en
            for ((i, m) in a.komutlar.withIndex()) {
                yer -= hapEni(m) + if (i > 0) 6 else 0
                if (yer < 0 && i > 0) break
                kap.addView(R.id.parcalar, hap(if (i == 0) R.layout.w_hap_ilk else R.layout.w_hap, m, gonder(oturum!!, m)))
            }
            return kap
        }

        private fun onayJson(x: JSONObject) = JSONObject().put("ajanAdi", sohbet!!.optString("ajanAdi")).put("baslik", baslik(sohbet))
            .put("metin", listOf(x.optString("arac"), x.optString("metin")).filter { it.isNotBlank() }.joinToString(": "))
            .put("kimlik", x.optInt("kimlik")).put("oturum", oturum).put("rid", x.optString("rid"))

        // --- sohbet listesi

        private fun sohbetSatiri(x: JSONObject?, isaretli: Boolean): RemoteViews = c.parca(R.layout.w_akis_sohbet).also { g ->
            c.boya(g, R.id.secili, r.zemin)
            g.setViewVisibility(R.id.secili, if (isaretli) View.VISIBLE else View.GONE)
            if (x == null) {
                c.boya(g, R.id.satir_nokta, r.vurgu)
                c.yaz(g, R.id.satir_ad, Dil.s("Kendiliğinden", "Automatic"), if (secili.isEmpty()) r.vurgu else r.yazi, 13f)
                c.yaz(g, if (iki) R.id.satir_alt else R.id.satir_durum, Dil.s("en son çalışan", "latest active"), r.yazi2, 11f)
            } else {
                val (yazi, renk) = durum(x)
                c.boya(g, R.id.satir_nokta, ajanRengi(x))
                c.yaz(g, R.id.satir_ad, baslik(x), r.yazi, 13f)
                c.yaz(g, if (iki) R.id.satir_alt else R.id.satir_durum, yazi, renk, 11f)
            }
            g.setViewVisibility(if (iki) R.id.satir_durum else R.id.satir_alt, View.GONE)
            if (!iki && en < 200 * o) g.setViewVisibility(R.id.satir_durum, View.GONE)
            // Boş kimlik: seçim yok, listenin başındaki izlenir.
            g.setOnClickPendingIntent(R.id.satir, sec(false, if (iki) sayfa else 0, x?.optString("id") ?: ""))
        }

        /** Sığan sohbetler; [n] sayfadaki satır sayısı. */
        private fun sohbetler(yer: Float, satir: Float): Triple<RemoteViews, Int, Int> {
            val n = max(1, (yer / satir).toInt())
            val tum = listOf<JSONObject?>(null) + hepsi
            val sayfalar = (tum.size + n - 1) / n
            val s = sayfa.coerceIn(0, sayfalar - 1)
            val kap = c.parca(R.layout.w_akis_sohbetler)
            kap.removeAllViews(R.id.parcalar)
            val gosterilen = tum.drop(s * n).take(n)
            for (x in gosterilen) kap.addView(R.id.parcalar, sohbetSatiri(x, x != null && x.optString("id") == oturum))
            repeat(n - gosterilen.size) { kap.addView(R.id.parcalar, c.parca(R.layout.w_bosluk)) }
            return Triple(kap, s, sayfalar)
        }

        private fun liste(g: RemoteViews) {
            val (kap, s, sayfalar) = sohbetler(c.yuk - 28 - ust - 4, max(34f, 12 + 18 * o))
            g.addView(R.id.govde, c.parca(R.layout.w_akis_ust).also { u ->
                u.setViewVisibility(R.id.satir_nokta, View.GONE)
                u.setViewVisibility(R.id.ok, View.GONE)
                val dar = en < 220 * o && sayfalar > 1
                val kacinci = if (sayfalar > 1) "${s + 1}/$sayfalar" else ""
                c.yaz(u, R.id.ad, if (dar) kacinci else Dil.s("Sohbet seç", "Pick a chat"), r.yazi, 14f)
                c.yaz(u, R.id.alt_baslik, kacinci, r.yazi2, 11f)
                u.setViewVisibility(R.id.alt_baslik, if (sayfalar > 1 && !dar) View.VISIBLE else View.GONE)
                u.setOnClickPendingIntent(R.id.sec, sec(false))
                if (sayfalar > 1) sayfaDugmeleri(u, s, sayfalar, true)
                if (dar) u.setViewVisibility(R.id.sol, View.GONE) // ileri düğmesi başa döner
                if (en >= 260 * o) kare(u, "bir", R.drawable.wi_ekle, Dil.s("Yeni sohbet", "New chat"), c.ac(YENI, 3))
                kare(u, "iki", R.drawable.wi_kapat, Dil.s("Kapat", "Close"), sec(false))
                if (en >= 260 * o || sayfalar == 1) ayarDugmesi(u)
            })
            g.addView(R.id.govde, kap)
        }

        private fun sayfaDugmeleri(g: RemoteViews, s: Int, sayfalar: Int, acik: Boolean) {
            kare(g, "sol", R.drawable.wi_sol, Dil.s("Önceki sayfa", "Previous page"), sec(acik, (s + sayfalar - 1) % sayfalar))
            kare(g, "sag", R.drawable.wi_sag, Dil.s("Sonraki sayfa", "Next page"), sec(acik, (s + 1) % sayfalar))
        }

        private fun yan(g: RemoteViews) {
            g.removeAllViews(R.id.yan)
            c.boya(g, R.id.cizgi, r.zemin)
            val (kap, s, sayfalar) = sohbetler(c.yuk - 28 - 50, 14 + 30 * o)
            g.addView(R.id.yan, kap)
            g.addView(R.id.yan, c.parca(R.layout.w_akis_ust).also { u ->
                u.setViewVisibility(R.id.satir_nokta, View.GONE)
                u.setViewVisibility(R.id.ok, View.GONE)
                u.setViewVisibility(R.id.alt_baslik, View.GONE)
                c.yaz(u, R.id.ad, if (sayfalar > 1) "${s + 1}/$sayfalar" else "", r.yazi2, 12f)
                if (sayfalar > 1) sayfaDugmeleri(u, s, sayfalar, false)
                kare(u, "iki", R.drawable.wi_ekle, Dil.s("Yeni sohbet", "New chat"), c.ac(YENI, 3))
            })
        }

        // --- yerleşimler

        fun dikey(g: RemoteViews) {
            if (iki) yan(g)
            if (listeAcik) return liste(g)
            var kalan = c.yuk - 28
            val kart = 72 + 30 * o
            if (sohbet == null) {
                g.addView(R.id.govde, ustParca())
                g.addView(R.id.govde, satirlar(kalan - ust))
                return
            }
            val sigmaz = onay != null && kalan < ust + kart
            if (!sigmaz) {
                g.addView(R.id.govde, ustParca())
                kalan -= ust
            }
            if (onay != null) {
                kalan -= kart
                // Yer varsa onayın üstünde son adımlar, altında komut satırı.
                val yazi = kalan >= 46 + satirBoyu + 6
                if (kalan >= satirBoyu + 6) g.ekle(R.id.govde, satirlar(kalan - if (yazi) 46 else 0), 3)
                else g.addView(R.id.govde, c.parca(R.layout.w_bosluk))
                g.addView(R.id.govde, c.onayKarti(onayJson(onay), onay.optInt("sayi", 1), en))
                if (yazi) g.addView(R.id.govde, yazSatiri(true))
                else if (sigmaz) g.addView(R.id.govde, c.parca(R.layout.w_bosluk))
                return
            }
            if (kalan >= 46) kalan -= 46 else {
                g.ekle(R.id.govde, satirlar(kalan), 3)
                return
            }
            // Hızlı komutlar kendi satırına ancak akışa en az üç satır kalıyorsa geçer.
            val haplar = if (a.komutlar.size > 1 && kalan - 44 >= 3 * satirBoyu + 6) haplar() else null
            if (haplar != null) kalan -= 44
            if (kalan >= satirBoyu + 6) g.ekle(R.id.govde, satirlar(kalan), 3) else g.addView(R.id.govde, c.parca(R.layout.w_bosluk))
            if (haplar != null) g.addView(R.id.govde, haplar)
            g.addView(R.id.govde, yazSatiri(haplar == null))
        }

        /** Tek satırlık şerit: ad, son adım, yazma. */
        fun serit(g: RemoteViews) {
            val s = sohbet
            g.addView(R.id.govde, c.parca(R.layout.w_akis_ust).also { u ->
                if (s == null) return@also c.yaz(u, R.id.ad, c.durum(), r.yazi, 13f).also {
                    u.setViewVisibility(R.id.alt_baslik, View.GONE)
                    u.setViewVisibility(R.id.ok, View.GONE)
                    u.setViewVisibility(R.id.iki, View.GONE)
                }
                val son = akis?.optJSONArray("satirlar")?.let { it.optJSONObject(it.length() - 1) }?.optString("m").orEmpty()
                c.boya(u, R.id.satir_nokta, if (onay != null) r.onayYazi else ajanRengi(s))
                u.setViewVisibility(R.id.ok, View.GONE)
                c.yaz(u, R.id.ad, baslik(s), r.yazi, 13f)
                c.yaz(
                    u, R.id.alt_baslik,
                    if (onay != null) onayJson(onay).optString("metin") else son.ifEmpty { durum(s).first },
                    if (onay != null) r.onayYazi else r.yazi2, 11f,
                )
                if (c.yuk < 28 + 14 * o + 16) u.setViewVisibility(R.id.alt_baslik, View.GONE)
                u.setOnClickPendingIntent(R.id.sec, c.sohbetiAc(oturum!!))
                if (onay != null) {
                    fun karar(k: String) = Bildirimler.kararNiyeti(c.baglam, onay.optInt("kimlik"), oturum, onay.optString("rid"), k)
                    kare(u, "bir", R.drawable.wi_onay, Dil.s("İzin ver", "Allow"), karar("izin"))
                    kare(u, "iki", R.drawable.wi_kapat, Dil.s("Reddet", "Deny"), karar("red"))
                } else {
                    if (calisiyor && v.bagli && en >= 220) kare(u, "bir", R.drawable.wi_dur, Dil.s("Durdur", "Stop"), gonder(oturum, null))
                    kare(u, "iki", R.drawable.wi_kalem, Dil.s("Komut yaz", "Write a command"), yazma(false))
                    if (en >= 260) ayarDugmesi(u)
                }
            })
        }
    }
}

/** Akış widget'ının düğmeleri: sohbet seçme, hızlı komut, durdurma. */
class AkisAlici : BroadcastReceiver() {
    override fun onReceive(baglam: Context, niyet: Intent) {
        val oturum = niyet.getStringExtra("oturum")
        if (niyet.action == SEC) {
            return AtolyeWidget.akisSec(
                baglam, niyet.getIntExtra("kimlik", 0), niyet.getBooleanExtra("liste", false),
                niyet.getIntExtra("sayfa", 0), oturum,
            )
        }
        val metin = niyet.getStringExtra("metin")
        gonder(baglam, oturum ?: return, metin) { hata ->
            val yazi = when {
                hata != null -> Dil.m(baglam, "Gönderilemedi: $hata", "Not sent: $hata")
                metin == null -> Dil.m(baglam, "Durduruluyor", "Stopping")
                else -> Dil.m(baglam, "Gönderildi: $metin", "Sent: $metin")
            }
            Toast.makeText(baglam.applicationContext, yazi, Toast.LENGTH_SHORT).show()
        }
    }

    companion object {
        const val SEC = "tr.com.lifeos.atolye.AKIS_SEC"
        const val GONDER = "tr.com.lifeos.atolye.AKIS_GONDER"

        /** Komutu Dart'a iletir ([metin] null: durdur). [sonuc]: ulaştıysa null, yoksa nedeni. */
        fun gonder(baglam: Context, oturum: String, metin: String?, sonuc: (String?) -> Unit) {
            val kanal = Bildirimler.kanal
            if (kanal == null) {
                // Süreç arada kapanmış, widget eski hâliyle duruyor: komut bildirime dokununca gider.
                if (metin != null) Bildirimler.komutBildirimi(baglam, oturum, metin)
                AtolyeWidget.hepsiniGuncelle(baglam)
                return sonuc(Dil.m(baglam, "Atölye kapalı", "Atölye is closed"))
            }
            Handler(Looper.getMainLooper()).post {
                kanal.invokeMethod("akisKomut", mapOf("oturum" to oturum, "metin" to metin),
                    object : io.flutter.plugin.common.MethodChannel.Result {
                        override fun success(r: Any?) = sonuc((r as? String)?.ifEmpty { Dil.m(baglam, "Atölye hazır değil", "Atölye is not ready") })
                        override fun error(kod: String, mesaj: String?, ek: Any?) = sonuc(mesaj ?: kod)
                        override fun notImplemented() = sonuc(Dil.m(baglam, "Atölye hazır değil", "Atölye is not ready"))
                    })
            }
        }
    }
}

/** Widget seçicideki öteki kayıtlar: ilk boyları ve başlangıçtaki bölümleri farklı, davranışları aynı. */
class AtolyeWidgetBuyuk : AtolyeWidget()
class AtolyeWidgetKota : AtolyeWidget()
class AtolyeWidgetDugme : AtolyeWidget()
class AtolyeWidgetAkis : AtolyeWidget()
