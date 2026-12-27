package tr.com.lifeos.atolye

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Mikrofonla yazma: telefonun kendi konuşma tanıması, penceresiz ve klavyesiz. Android bir susmada dinlemeyi bitirir;
 * kullanıcı "tamam" diyene dek yeniden başlatılır, duyulanlar uç uca eklenir. Dart'ta servis/dikte.dart.
 */
class Dikte(private val b: Context, haberci: BinaryMessenger) : RecognitionListener {
    private val kanal = MethodChannel(haberci, "atolye/dikte")
    private val ana = Handler(Looper.getMainLooper())
    private var taniyici: SpeechRecognizer? = null
    private var dil = "tr-TR"

    /** Kesinleşen ve hâlâ değişebilen söz. */
    private var kesin = ""
    private var ara = ""
    private var sonSoz = 0L
    private var bitiriyor: MethodChannel.Result? = null
    private val gecikti = Runnable { teslim() }

    init {
        kanal.setMethodCallHandler { c, r ->
            when (c.method) {
                "var" -> r.success(SpeechRecognizer.isRecognitionAvailable(b))
                "basla" -> {
                    kapat()
                    dil = c.argument<String>("dil") ?: "tr-TR"
                    kesin = ""
                    ara = ""
                    sonSoz = SystemClock.elapsedRealtime()
                    if (b.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                        r.error("izin", null, null)
                    } else try {
                        dinle()
                        r.success(null)
                    } catch (e: Exception) {
                        kapat()
                        r.error("acilamadi", e.message, null)
                    }
                }
                // Son söz de yazıya dönsün diye tanıyıcının cevabı kısa süre beklenir.
                "bitir" -> {
                    bitiriyor?.success(metin())
                    bitiriyor = r
                    if (taniyici == null) teslim() else {
                        taniyici?.stopListening()
                        ana.postDelayed(gecikti, 1500)
                    }
                }
                "vazgec" -> {
                    kapat()
                    r.success(null)
                }
                else -> r.notImplemented()
            }
        }
    }

    private fun dinle() {
        val t = taniyici ?: SpeechRecognizer.createSpeechRecognizer(b).also {
            it.setRecognitionListener(this)
            taniyici = it
        }
        t.startListening(
            Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE, dil)
                .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                .putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, b.packageName),
        )
    }

    private fun metin() = listOf(kesin, ara).filter { it.isNotBlank() }.joinToString(" ")

    private fun bildir() = kanal.invokeMethod("soz", mapOf("kesin" to kesin, "ara" to ara))

    private fun teslim() {
        val r = bitiriyor
        bitiriyor = null
        val m = metin()
        kapat()
        r?.success(m)
    }

    fun kapat() {
        ana.removeCallbacksAndMessages(null)
        bitiriyor?.success(metin())
        bitiriyor = null
        taniyici?.destroy()
        taniyici = null
    }

    private fun ilk(sonuc: Bundle?) =
        sonuc?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim().orEmpty()

    override fun onPartialResults(sonuc: Bundle?) {
        // Bazı tanıyıcılar arada boş sonuç verir: yazılmış söz silinmesin.
        val m = ilk(sonuc).ifEmpty { return }
        ara = m
        sonSoz = SystemClock.elapsedRealtime()
        bildir()
    }

    override fun onResults(sonuc: Bundle?) {
        val m = ilk(sonuc)
        if (m.isNotEmpty()) ara = m
        parcaBitti()
    }

    /** Söz öbeği kesinleşti: dinlemeye devam edilir. */
    private fun parcaBitti() {
        kesin = metin()
        ara = ""
        if (taniyici == null) return
        if (bitiriyor != null) return teslim()
        bildir()
        yeniden(0)
    }

    private fun yeniden(gecikme: Long) {
        ana.postDelayed({
            if (taniyici != null && bitiriyor == null) try {
                dinle()
            } catch (e: Exception) {
                hata("acilamadi")
            }
        }, gecikme)
    }

    override fun onError(kod: Int) {
        if (taniyici == null) return
        if (bitiriyor != null) return teslim()
        val sustu = SystemClock.elapsedRealtime() - sonSoz > SESSIZLIK
        when (kod) {
            // Bir şey duyulmadı: kullanıcı düşünüyor olabilir, dinlemeye devam.
            SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> if (sustu) hata("sessiz") else {
                if (ara.isNotEmpty()) parcaBitti() else yeniden(0)
            }
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY, SpeechRecognizer.ERROR_CLIENT -> {
                if (sustu) return hata("mesgul")
                taniyici?.destroy()
                taniyici = SpeechRecognizer.createSpeechRecognizer(b).also { it.setRecognitionListener(this) }
                yeniden(300)
            }
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> hata("izin")
            SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT, SpeechRecognizer.ERROR_SERVER -> hata("ag")
            DIL_YOK, DIL_INMEDI -> hata("dil")
            else -> hata("acilamadi")
        }
    }

    /** Dinleme sürdürülemiyor: o ana dek duyulan kaybolmaz, kutuda kalır. */
    private fun hata(neden: String) {
        val m = metin()
        kapat()
        kanal.invokeMethod("durdu", mapOf("neden" to neden, "metin" to m))
    }

    override fun onRmsChanged(db: Float) {
        kanal.invokeMethod("seviye", ((db + 2) / 12).coerceIn(0f, 1f).toDouble())
    }

    override fun onReadyForSpeech(p: Bundle?) {}
    override fun onBeginningOfSpeech() {
        sonSoz = SystemClock.elapsedRealtime()
    }
    override fun onBufferReceived(p: ByteArray?) {}
    override fun onEndOfSpeech() {}
    override fun onEvent(tur: Int, p: Bundle?) {}

    private companion object {
        /** Bu kadar hiç söz gelmezse mikrofon kendiliğinden bırakılır. */
        const val SESSIZLIK = 45_000L

        // SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED / _UNAVAILABLE (Android 12+)
        const val DIL_YOK = 12
        const val DIL_INMEDI = 13
    }
}
