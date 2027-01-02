package tr.com.lifeos.atolye

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.os.SystemClock
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Uygulama kilidi: telefonun kendi kilidi sorulur (parmak izi, yüz ya da ekran PIN'i). Atölye bir parola
 * saklamaz. Dart'ta servis/kilit.dart.
 */
object Kilit {
    private const val ISTEK = 4715
    private var bekleyen: ((Boolean) -> Unit)? = null

    fun acik(b: Context): Boolean =
        b.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).getBoolean("flutter.uygulamaKilidi", false)

    /** Ayarlarda kapatıldıysa yalnız ekran PIN'i, deseni ya da şifresi sorulur. */
    private fun parmakIzi(b: Context): Boolean =
        b.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).getBoolean("flutter.kilitParmakIzi", true)

    fun kullanilabilir(b: Context): Boolean = b.getSystemService(KeyguardManager::class.java).isDeviceSecure

    fun dogrula(e: Activity, neden: String, parmak: Boolean = parmakIzi(e), bitti: (Boolean) -> Unit) {
        val sonuc = { tamam: Boolean ->
            if (tamam) sonDogrulama = SystemClock.elapsedRealtime()
            bitti(tamam)
        }
        // Ekran kilidini kaldırmak zaten PIN ister: kilitsiz telefonda kullanıcı uygulamanın dışında kalmasın.
        if (!kullanilabilir(e)) return sonuc(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            BiometricPrompt.Builder(e).setTitle("LifeOS Atölye").setSubtitle(neden)
                .setAllowedAuthenticators(
                    if (parmak) Authenticators.BIOMETRIC_WEAK or Authenticators.DEVICE_CREDENTIAL
                    else Authenticators.DEVICE_CREDENTIAL)
                .build().authenticate(CancellationSignal(), e.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult?) = sonuc(true)
                    override fun onAuthenticationError(kod: Int, metin: CharSequence?) = sonuc(false)
                })
            return
        }
        @Suppress("DEPRECATION")
        val niyet = e.getSystemService(KeyguardManager::class.java).createConfirmDeviceCredentialIntent("LifeOS Atölye", neden)
            ?: return sonuc(true)
        bekleyen?.invoke(false)
        bekleyen = sonuc
        @Suppress("DEPRECATION")
        e.startActivityForResult(niyet, ISTEK)
    }

    /** Etkinliğin onActivityResult'ından; bu isteğe aitse true. */
    fun sonucGeldi(istek: Int, kod: Int): Boolean {
        if (istek != ISTEK) return false
        bekleyen?.also { bekleyen = null }?.invoke(kod == Activity.RESULT_OK)
        return true
    }

    /** Son doğrulamanın anı: launcher sayfasından verilen her izinde yeniden sorulmasın. */
    private var sonDogrulama = 0L

    /** Launcher sayfasından gelen iş için kilit sorulmalı mı; süre uygulamanınkiyle aynı. */
    fun gerek(b: Context): Boolean {
        if (!acik(b)) return false
        val dakika = b.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).getLong("flutter.kilitDakika", 5)
        return sonDogrulama == 0L || SystemClock.elapsedRealtime() - sonDogrulama > dakika * 60_000
    }

    fun kanal(b: Context, haberci: BinaryMessenger) =
        MethodChannel(haberci, "atolye/kilit").setMethodCallHandler { c, r ->
            when (c.method) {
                "kullanilabilir" -> r.success(kullanilabilir(b))
                "parmakIziSecilir" -> r.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
                "dogrula" -> Motor.etkinlik?.let { e ->
                    dogrula(e, c.argument<String>("neden") ?: "", c.argument<Boolean>("parmakIzi") ?: parmakIzi(e)) { r.success(it) }
                } ?: r.success(false)
                "uyanik" -> {
                    val w = Motor.etkinlik?.window
                    if (c.argument<Boolean>("acik") == true) w?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else w?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    r.success(true)
                }
                else -> r.notImplemented()
            }
        }
}
