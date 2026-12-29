package tr.com.lifeos.atolye

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** Atölye'nin ekranı. Motor sürece aittir (Motor.kt); ekran kapanıp açılınca aynı motor gösterilir. */
class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine = Motor.al(this)

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        Motor.etkinlik = this
        Motor.al(this)
        // Son uygulamalardan dönünce ya da ekran yeniden kurulunca eski niyet yinelenir.
        val eski = savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        Motor.kanallar?.niyet(intent, eski)
        super.onCreate(savedInstanceState)
        window.decorView.post { Motor.kanallar?.paylasim?.birakmayiDinle(this) }
    }

    override fun onDestroy() {
        super.onDestroy()
        if (Motor.etkinlik !== this) return // yeni ekran eskisinden önce kuruldu
        Motor.etkinlik = null
        Motor.kanallar?.ekranKapandi()
        Motor.kapatmayiDusun()
    }

    /** Kulaklığın tuşu (uygulama öndeyken): sesli konuşmayı aç/kapat. */
    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (keyCode == KeyEvent.KEYCODE_HEADSETHOOK || keyCode == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) {
            if (event?.repeatCount == 0) Bildirimler.kanal?.invokeMethod("ses", null)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    /** Uygulama açıkken bildirime, widget'a ya da paylaş menüsüne dokunuldu. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        Motor.kanallar?.niyet(intent)
    }

    @Deprecated("Kilit doğrulaması (Android 10 ve öncesi) ve dosya seçici")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (Kilit.sonucGeldi(requestCode, resultCode)) return
        if (Motor.kanallar?.dosyalar?.sonucGeldi(requestCode, resultCode, data) == true) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        Motor.kanallar?.izinSonucu(requestCode, grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
    }
}
