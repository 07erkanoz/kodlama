package tr.com.lifeos.atolye

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ExifInterface
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import java.io.ByteArrayOutputStream
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

/** Önizlemesiz tek fotoğraf. Pozlama ve netlik otursun diye çekmeden önce kısa süre akış açılır. */
class Kamera(private val e: Activity) {
    private fun hata(tr: String, en: String): Nothing = throw AracHatasi(Dil.m(e, tr, en))

    /** (tam boy JPEG, modele giden küçük JPEG) */
    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    fun cek(onKamera: Boolean): Pair<ByteArray, ByteArray> {
        val cm = e.getSystemService(CameraManager::class.java)
        val yon = if (onKamera) CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
        val id = cm.cameraIdList.firstOrNull { cm.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) == yon }
            ?: cm.cameraIdList.firstOrNull() ?: hata("Bu cihazda kamera yok.", "This device has no camera.")
        val o = cm.getCameraCharacteristics(id)
        val harita = o.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP) ?: hata("Kamera açılamadı.", "The camera could not be opened.")
        val boylar = harita.getOutputSizes(ImageFormat.JPEG)
        val boy = boylar.filter { it.width.toLong() * it.height <= 13_000_000 }.maxByOrNull { it.width.toLong() * it.height } ?: boylar.minByOrNull { it.width.toLong() * it.height }!!
        val akisBoyu = harita.getOutputSizes(ImageFormat.YUV_420_888).filter { it.width <= 1280 }.maxByOrNull { it.width } ?: boy
        val kol = HandlerThread("atolye-kamera").apply { start() }
        val h = Handler(kol.looper)
        val resim = ImageReader.newInstance(boy.width, boy.height, ImageFormat.JPEG, 2)
        val akis = ImageReader.newInstance(akisBoyu.width, akisBoyu.height, ImageFormat.YUV_420_888, 3)
        var cihaz: CameraDevice? = null
        var gecikti = false // kamera henüz açılmadı: sonradan açılırsa orada kapatılır
        val kilit = Any()
        var birakildi = false
        try {
            akis.setOnImageAvailableListener({ r -> runCatching { r.acquireLatestImage()?.close() } }, h)
            val cihazK = ArrayBlockingQueue<Result<CameraDevice>>(1)
            cm.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(c: CameraDevice) = synchronized(kilit) {
                    if (birakildi) { c.close(); kol.quitSafely(); Unit } else { cihaz = c; cihazK.offer(Result.success(c)); Unit }
                }
                override fun onDisconnected(c: CameraDevice) { c.close(); cihazK.offer(Result.failure(IllegalStateException("disconnected"))) }
                override fun onError(c: CameraDevice, n: Int) { c.close(); cihazK.offer(Result.failure(IllegalStateException("$n"))) }
            }, h)
            gecikti = true
            val c = cihazK.poll(8, TimeUnit.SECONDS)?.getOrNull() ?: hata("Kamera açılamadı; başka bir uygulama kullanıyor olabilir.", "The camera could not be opened; another app may be using it.")
            gecikti = false
            val oturumK = ArrayBlockingQueue<Result<CameraCaptureSession>>(1)
            c.createCaptureSession(listOf(akis.surface, resim.surface), object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(s: CameraCaptureSession) { oturumK.offer(Result.success(s)) }
                override fun onConfigureFailed(s: CameraCaptureSession) { oturumK.offer(Result.failure(IllegalStateException())) }
            }, h)
            val s = oturumK.poll(8, TimeUnit.SECONDS)?.getOrNull() ?: hata("Kamera hazırlanamadı.", "The camera could not be prepared.")
            val odak = o.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)?.contains(CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE) == true
            fun istek(tur: Int) = c.createCaptureRequest(tur).apply {
                set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
                if (odak) set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
            }
            s.setRepeatingRequest(istek(CameraDevice.TEMPLATE_PREVIEW).apply { addTarget(akis.surface) }.build(), null, h)
            Thread.sleep(1500)
            val fotoK = ArrayBlockingQueue<ByteArray>(1)
            resim.setOnImageAvailableListener({ r ->
                r.acquireNextImage()?.use { i -> i.planes[0].buffer.let { b -> fotoK.offer(ByteArray(b.remaining()).also(b::get)) } }
            }, h)
            s.capture(istek(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                addTarget(resim.surface)
                set(CaptureRequest.JPEG_QUALITY, 90.toByte())
                set(CaptureRequest.JPEG_ORIENTATION, donus(o))
            }.build(), null, h)
            val foto = fotoK.poll(12, TimeUnit.SECONDS) ?: hata("Fotoğraf çekilemedi.", "The photo could not be taken.")
            return foto to kucult(foto)
        } finally {
            val kapat = synchronized(kilit) { birakildi = true; cihaz }
            runCatching { kapat?.close() }
            akis.close()
            resim.close()
            if (gecikti && kapat == null) h.postDelayed({ kol.quitSafely() }, 30_000) else kol.quitSafely()
        }
    }

    @Suppress("DEPRECATION")
    private fun donus(o: CameraCharacteristics): Int {
        val ekran = e.windowManager.defaultDisplay.rotation * 90
        val sensor = o.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0
        val on = o.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
        return jpegDonusu(sensor, ekran, on)
    }

    companion object {
        /** JPEG'in dik durması için dönüş: [ekran] telefonun o anki dönüşü (derece). */
        fun jpegDonusu(sensor: Int, ekran: Int, on: Boolean) = (if (on) sensor + ekran else sensor - ekran + 360) % 360

        fun kucult(jpeg: ByteArray, en: Int = 1280): ByteArray {
            val k = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, k)
            var ornek = 1
            while (maxOf(k.outWidth, k.outHeight) / (ornek * 2) >= en) ornek *= 2
            val ham = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, BitmapFactory.Options().apply { inSampleSize = ornek }) ?: return jpeg
            val aci = when (ExifInterface(jpeg.inputStream()).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90f; ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                ExifInterface.ORIENTATION_ROTATE_270 -> 270f; else -> 0f
            }
            val oran = minOf(1f, en.toFloat() / maxOf(ham.width, ham.height))
            val son = Bitmap.createBitmap(ham, 0, 0, ham.width, ham.height, Matrix().apply { postScale(oran, oran); postRotate(aci) }, true)
            return ByteArrayOutputStream().also { son.compress(Bitmap.CompressFormat.JPEG, 80, it) }.toByteArray()
        }
    }
}
