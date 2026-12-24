package tr.com.lifeos.atolye

import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Bundle
import android.speech.RecognizerIntent
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.EditText
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

/**
 * Akış widget'ındaki "Komut yaz" (widget'ın içine yazılamaz). Ana ekranın üstünde açılan küçük
 * penceredir; Atölye'nin tamamı açılmaz. Gönderilmeyen yazı sohbet başına saklanır.
 */
class KomutPenceresi : KucukPencere() {
    private lateinit var yazi: EditText
    private lateinit var hata: TextView
    private lateinit var gonder: TextView
    private var oturum = ""
    private var gidiyor = false

    override fun onCreate(durum: Bundle?) {
        super.onCreate(durum)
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
        val mikrofon = simge(R.drawable.wi_mikrofon, Dil.m(this, "Sesle yaz", "Dictate")) { dinle() }
        val alt = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(mikrofon, LinearLayout.LayoutParams(px(44), px(44)))
            addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
            addView(dugme(Dil.m(context, "Vazgeç", "Cancel"), dugmeZemin, ana) { finish() })
            addView(gonder, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { marginStart = px(8) })
        }
        val kart = kart().apply {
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
        goster(kart)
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

    private companion object {
        const val SES = 71

        /** Gönderilmeyen yazılar: sohbet → metin (süreç yaşadıkça). */
        val taslaklar = mutableMapOf<String, String>()
    }
}
