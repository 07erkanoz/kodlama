package tr.com.lifeos.atolye

import android.app.WallpaperManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Duvar kâğıdının sistemin çıkardığı renkleri (Android 8.1+, izin istemez). Resmin kendisi okunmaz. */
class Duvar(private val b: Context, haberci: BinaryMessenger) {
    init {
        MethodChannel(haberci, "atolye/duvar").setMethodCallHandler { c, r ->
            if (c.method != "renkler") return@setMethodCallHandler r.notImplemented()
            Thread {
                val l = try { renkler() } catch (_: Throwable) { null }
                Handler(Looper.getMainLooper()).post { r.success(l) }
            }.start()
        }
    }

    private fun renkler(): List<Int>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return null
        val w = WallpaperManager.getInstance(b).getWallpaperColors(WallpaperManager.FLAG_SYSTEM) ?: return null
        return listOfNotNull(w.primaryColor, w.secondaryColor, w.tertiaryColor).map { it.toArgb() }
    }
}
