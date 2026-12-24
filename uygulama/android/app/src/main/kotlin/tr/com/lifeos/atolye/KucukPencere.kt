package tr.com.lifeos.atolye

import android.app.Activity
import android.content.res.ColorStateList
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Widget'tan, ana ekranın üstünde açılan küçük pencereler (komut yazma, widget ayarı). Widget'ın
 * renkleriyle çizilir; Atölye'nin tamamı açılmaz, dışına dokununca kapanır.
 */
abstract class KucukPencere : Activity() {
    /** Zemin, yazı, ikinci yazı, vurgu, vurgunun yazısı. */
    protected var renk = IntArray(5)
    protected val arka get() = renk[0]
    protected val ana get() = renk[1]
    protected val ikinci get() = renk[2]
    protected val vurgu get() = renk[3]
    protected val vurguYazi get() = renk[4]
    protected val dugmeZemin get() = saydam(ana, .12f)

    override fun onCreate(durum: Bundle?) {
        super.onCreate(durum)
        WindowCompat.setDecorFitsSystemWindows(window, false)
    }

    protected fun px(dp: Int) = (dp * resources.displayMetrics.density).roundToInt()
    protected fun saydam(r: Int, oran: Float) = (r and 0xFFFFFF) or ((255 * oran).roundToInt() shl 24)
    protected fun parlak(r: Int) = .299 * (r shr 16 and 255) + .587 * (r shr 8 and 255) + .114 * (r and 255) > 140

    protected fun zemin(r: Int, kose: Int, basilir: Boolean = true): Drawable =
        GradientDrawable().apply { setColor(r); cornerRadius = px(kose).toFloat() }.let {
            if (basilir) RippleDrawable(ColorStateList.valueOf(saydam(ana, .2f)), it, null) else it
        }

    protected fun metin(m: String, boy: Float, r: Int) = TextView(this).apply {
        text = m
        setTextSize(TypedValue.COMPLEX_UNIT_SP, boy)
        setTextColor(r)
    }

    protected fun dugme(m: String, zemin: Int, r: Int, bas: () -> Unit) = metin(m, 14f, r).apply {
        gravity = Gravity.CENTER
        isSingleLine = true // en az yükseklikten önce: sonra gelirse onu siler
        minHeight = px(44)
        minWidth = px(64)
        setPadding(px(16), 0, px(16), 0)
        background = zemin(zemin, 14)
        setOnClickListener { bas() }
    }

    protected fun simge(resim: Int, aciklama: String?, bas: (() -> Unit)?) = ImageView(this).apply {
        setImageResource(resim)
        imageTintList = ColorStateList.valueOf(ana)
        scaleType = ImageView.ScaleType.CENTER_INSIDE
        setPadding(px(11), px(11), px(11), px(11))
        contentDescription = aciklama
        if (bas != null) {
            background = zemin(dugmeZemin, 14)
            setOnClickListener { bas() }
        }
    }

    protected fun ust(dp: Int) = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = px(dp) }

    protected fun kart() = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = zemin(arka, 24, false)
        setPadding(px(16), px(14), px(16), px(16))
        isClickable = true // karta dokunmak pencereyi kapatmasın
    }

    /** [ustte]: widget ekranın altındaysa pencere onu örtmesin. */
    protected fun goster(kart: View, ustte: Boolean = false) {
        val kok = FrameLayout(this).apply {
            setOnClickListener { finish() }
            val en = min(resources.displayMetrics.widthPixels - px(24), px(560))
            addView(kart, FrameLayout.LayoutParams(en, WRAP_CONTENT, (if (ustte) Gravity.TOP else Gravity.BOTTOM) or Gravity.CENTER_HORIZONTAL))
        }
        setContentView(kok)
        ViewCompat.setOnApplyWindowInsetsListener(kok) { v, i ->
            val b = i.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
            v.setPadding(b.left, b.top + px(12), b.right, b.bottom + px(12))
            WindowInsetsCompat.CONSUMED
        }
        ViewCompat.requestApplyInsets(kok)
    }
}
