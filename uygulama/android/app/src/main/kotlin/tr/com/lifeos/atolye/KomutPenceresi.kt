package tr.com.lifeos.atolye

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Bundle
import android.speech.RecognizerIntent
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Akış widget'ındaki "Komut yaz" (widget'ın içine yazılamaz). Ana ekranın üstünde açılan küçük
 * penceredir; Atölye'nin tamamı açılmaz. Gönderilmeyen yazı sohbet başına saklanır.
 */
class KomutPenceresi : Activity() {
    private lateinit var yazi: EditText
    private lateinit var hata: TextView
    private lateinit var gonder: TextView
    private lateinit var renk: IntArray
    private var oturum = ""
    private var gidiyor = false

    override fun onCreate(durum: Bundle?) {
        super.onCreate(durum)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        kur()
        if (durum == null && intent.getBooleanExtra("ses", false)) dinle()
    }

    /** Açıkken widget'tan başka sohbet için yeniden istendi. */
    override fun onNewIntent(yeni: Intent) {
        super.onNewIntent(yeni)
        sakla()
        intent = yeni
        kur()
        if (yeni.getBooleanExtra("ses", false)) dinle()
    }

    private fun kur() {
        oturum = intent.getStringExtra("oturum") ?: return finish()
        val kimlik = intent.getIntExtra("kimlik", 0)
        renk = AtolyeWidget.renkler(this, kimlik)
        val (arka, ana, ikinci, vurgu, vurguYazi) = renk
        val dugmeZemin = saydam(ana, .12f)

        fun metin(m: String, boy: Float, r: Int) = TextView(this).apply {
            text = m
            setTextSize(TypedValue.COMPLEX_UNIT_SP, boy)
            setTextColor(r)
        }
        fun dugme(m: String, zemin: Int, r: Int, bas: () -> Unit) = metin(m, 14f, r).apply {
            gravity = Gravity.CENTER
            isSingleLine = true // en az yükseklikten önce: sonra gelirse onu siler
            minHeight = px(44)
            minWidth = px(64)
            setPadding(px(16), 0, px(16), 0)
            background = zemin(zemin, 14)
            setOnClickListener { bas() }
        }

        yazi = EditText(this).apply {
            hint = Dil.m(this@KomutPenceresi, "Ne yapsın?", "What should it do?")
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            setTextColor(ana)
            setHintTextColor(saydam(ikinci, .8f))
            background = zemin(dugmeZemin, 14, false)
            setPadding(px(14), px(12), px(14), px(12))
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            gravity = Gravity.TOP
            minLines = 2
            maxLines = 6
            setText(taslaklar[oturum].orEmpty())
            setSelection(length())
        }
        hata = metin("", 13f, if (parlak(arka)) 0xFFA32D2D.toInt() else 0xFFF09595.toInt()).apply { visibility = View.GONE }
        gonder = dugme(Dil.m(this, "Gönder", "Send"), vurgu, vurguYazi) { yolla(yazi.text.toString()) }
        val haplar = LinearLayout(this)
        for ((i, k) in AtolyeWidget.komutlar(this, kimlik).withIndex()) {
            haplar.addView(
                dugme(k, dugmeZemin, ana) { yolla(k) }.apply { minHeight = px(38); textSize = 13f },
                LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { if (i > 0) marginStart = px(8) },
            )
        }
        val mikrofon = ImageView(this).apply {
            setImageResource(R.drawable.wi_mikrofon)
            imageTintList = ColorStateList.valueOf(ana)
            scaleType = ImageView.ScaleType.CENTER_INSIDE
            setPadding(px(11), px(11), px(11), px(11))
            background = zemin(dugmeZemin, 14)
            contentDescription = Dil.m(this@KomutPenceresi, "Sesle yaz", "Dictate")
            setOnClickListener { dinle() }
        }
        val alt = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(mikrofon, LinearLayout.LayoutParams(px(44), px(44)))
            addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
            addView(dugme(Dil.m(context, "Vazgeç", "Cancel"), dugmeZemin, ana) { finish() })
            addView(gonder, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { marginStart = px(8) })
        }
        fun ust(dp: Int) = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = px(dp) }
        val kart = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = zemin(arka, 24, false)
            setPadding(px(16), px(14), px(16), px(16))
            isClickable = true // karta dokunmak pencereyi kapatmasın
            addView(metin(intent.getStringExtra("baslik").orEmpty(), 14f, ikinci).apply {
                isSingleLine = true
                ellipsize = android.text.TextUtils.TruncateAt.END
            })
            addView(yazi, ust(10))
            addView(hata, ust(8))
            if (haplar.childCount > 0) addView(HorizontalScrollView(context).apply {
                isHorizontalScrollBarEnabled = false
                addView(haplar)
            }, ust(12))
            addView(alt, ust(12))
        }
        val kok = FrameLayout(this).apply {
            setOnClickListener { finish() }
            val en = min(resources.displayMetrics.widthPixels - px(24), px(560))
            addView(kart, FrameLayout.LayoutParams(en, WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
        }
        setContentView(kok)
        ViewCompat.setOnApplyWindowInsetsListener(kok) { v, i ->
            val b = i.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
            v.setPadding(b.left, b.top, b.right, b.bottom + px(12))
            WindowInsetsCompat.CONSUMED
        }
        yazi.requestFocus()
    }

    private fun yolla(metin: String) {
        val m = metin.trim()
        if (m.isEmpty()) return hataGoster(Dil.m(this, "Önce bir komut yaz.", "Write a command first."))
        if (gidiyor) return
        // Uygulama kapalıysa ya da kilidi varsa Atölye açılır, komut oradan gider.
        if (Bildirimler.kanal == null || Kilit.acik(this)) {
            startActivity(AtolyeWidget.komutNiyeti(this, oturum, m))
            return bitir(m)
        }
        gidiyor = true
        gonder.alpha = .5f
        AkisAlici.gonder(this, oturum, m) { neden ->
            gidiyor = false
            gonder.alpha = 1f
            if (neden == null) {
                Toast.makeText(applicationContext, Dil.m(this, "Gönderildi", "Sent"), Toast.LENGTH_SHORT).show()
                bitir(m)
            } else {
                hataGoster(Dil.m(this, "Gönderilemedi: $neden", "Not sent: $neden"))
            }
        }
    }

    /** Hazır komut gittiyse kutudaki yarım yazı durur. */
    private fun bitir(giden: String) {
        if (yazi.text.toString().trim() == giden) yazi.setText("")
        finish()
    }

    private fun hataGoster(m: String) {
        hata.text = m
        hata.visibility = View.VISIBLE
    }

    private fun sakla() {
        if (!::yazi.isInitialized) return
        val m = yazi.text.toString()
        if (m.isBlank()) taslaklar.remove(oturum) else taslaklar[oturum] = m
    }

    override fun onPause() {
        sakla()
        super.onPause()
    }

    /** Telefonun kendi sesle yazma ekranı; duyduğu kutuya yazılır, göndermeden önce görülür. */
    private fun dinle() {
        val niyet = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, if (Dil.ingilizce(this)) "en-US" else "tr-TR")
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(niyet, SES)
        } catch (_: ActivityNotFoundException) {
            hataGoster(Dil.m(this, "Bu telefonda sesle yazma yok; klavyenin mikrofonunu kullanabilirsin.",
                "No dictation on this phone; you can use your keyboard's microphone."))
        }
    }

    @Deprecated("Sesle yazmanın sonucu")
    override fun onActivityResult(istek: Int, kod: Int, veri: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(istek, kod, veri)
        if (istek != SES || kod != RESULT_OK) return
        val duyulan = veri?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull() ?: return
        val once = yazi.text.toString().trimEnd()
        yazi.setText(if (once.isEmpty()) duyulan else "$once $duyulan")
        yazi.setSelection(yazi.length())
    }

    private fun px(dp: Int) = (dp * resources.displayMetrics.density).roundToInt()
    private fun saydam(r: Int, oran: Float) = (r and 0xFFFFFF) or ((255 * oran).roundToInt() shl 24)
    private fun parlak(r: Int) = .299 * (r shr 16 and 255) + .587 * (r shr 8 and 255) + .114 * (r and 255) > 140

    private fun zemin(r: Int, kose: Int, basilir: Boolean = true) =
        GradientDrawable().apply { setColor(r); cornerRadius = px(kose).toFloat() }.let {
            if (basilir) RippleDrawable(ColorStateList.valueOf(saydam(renk[1], .2f)), it, null) else it
        }

    private companion object {
        const val SES = 71

        /** Gönderilmeyen yazılar: sohbet → metin (süreç yaşadıkça). */
        val taslaklar = mutableMapOf<String, String>()
    }
}
