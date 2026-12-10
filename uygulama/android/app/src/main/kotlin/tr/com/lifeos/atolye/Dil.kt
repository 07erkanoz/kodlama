package tr.com.lifeos.atolye

import android.content.Context
import java.util.Locale

/**
 * Yerel (Kotlin) metinlerin dili: Dart'taki Ayarlar.dil ile aynı seçim
 * ("flutter.dil": "sistem" | "tr" | "en"). "sistem"de cihaz dili Türkçe
 * değilse İngilizce.
 */
object Dil {
    /** Son okunan seçim: Context'i olmayan yardımcılar (süre yazıları) için. */
    @Volatile
    var en = false
        private set

    fun ingilizce(baglam: Context): Boolean {
        val secim = baglam.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.dil", "sistem") ?: "sistem"
        en = when (secim) {
            "en" -> true
            "tr" -> false
            else -> Locale.getDefault().language != "tr"
        }
        return en
    }

    /** Türkçe ya da İngilizce karşılığı. */
    fun m(baglam: Context, tr: String, en: String) = if (ingilizce(baglam)) en else tr

    /** Son okunan dile göre (Context yokken). */
    fun s(tr: String, en: String) = if (this.en) en else tr
}
