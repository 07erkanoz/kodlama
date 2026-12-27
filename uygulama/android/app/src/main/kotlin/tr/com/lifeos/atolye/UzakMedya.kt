package tr.com.lifeos.atolye

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger

/**
 * Uzak masaüstünün hareketli görüntüsü (H.264) ve sesi (Opus): köprüden gelen paketler telefonun kendi çözücüsüyle
 * açılır, görüntü Flutter dokusuna çizilir. Çözücü düşerse Dart'a "hata" gider, orada parça parça görüntüye dönülür.
 */
class UzakMedya(private val motor: FlutterEngine) {
    private val ana = Handler(Looper.getMainLooper())
    private val kanal = MethodChannel(motor.dartExecutor.binaryMessenger, "atolye/uzakmedya")
    private var goruntu: Goruntu? = null
    private var ses: Ses? = null

    init {
        kanal.setMethodCallHandler { c, r ->
            try {
                when (c.method) {
                    "videoAc" -> {
                        goruntu?.kapat()
                        val g = Goruntu(
                            motor.renderer.createSurfaceProducer(),
                            c.argument<Int>("genislik")!!,
                            c.argument<Int>("yukseklik")!!,
                        ) { g, neden -> hata(g, neden) }
                        goruntu = g
                        r.success(g.kimlik)
                    }
                    "videoKare" -> {
                        val g = goruntu
                        if (g != null && g.kimlik == (c.argument<Number>("doku"))?.toLong()) {
                            g.ekle(c.argument<ByteArray>("veri")!!, c.argument<Boolean>("anahtar") == true)
                        }
                        r.success(g?.bekleyenSayi?.get() ?: 0)
                    }
                    "videoBekleyen" -> {
                        val g = goruntu?.takeIf { it.kimlik == (c.argument<Number>("doku"))?.toLong() }
                        r.success(g?.bekleyenSayi?.get() ?: 0)
                    }
                    "videoKapat" -> {
                        val g = goruntu
                        if (g != null && g.kimlik == (c.argument<Number>("doku"))?.toLong()) {
                            goruntu = null
                            g.kapat()
                        }
                        r.success(null)
                    }
                    "sesAc" -> {
                        ses?.kapat()
                        ses = null
                        ses = Ses()
                        r.success(null)
                    }
                    "sesPaketleri" -> {
                        ses?.ekle(c.argument<List<ByteArray>>("paketler")!!)
                        r.success(null)
                    }
                    "sesKapat" -> {
                        ses?.kapat()
                        ses = null
                        r.success(null)
                    }
                    else -> r.notImplemented()
                }
            } catch (e: Exception) {
                r.error("medya", e.message ?: e.javaClass.simpleName, null)
            }
        }
    }

    private fun hata(g: Goruntu, neden: String) = ana.post {
        if (goruntu === g) kanal.invokeMethod("videoHatasi", neden)
    }

    fun kapat() {
        kanal.setMethodCallHandler(null)
        goruntu?.kapat()
        goruntu = null
        ses?.kapat()
        ses = null
    }

    private class Goruntu(
        private val yuzey: TextureRegistry.SurfaceProducer,
        private val en: Int,
        private val boy: Int,
        private val hata: (Goruntu, String) -> Unit,
    ) {
        val kimlik: Long = yuzey.id()
        private val is_ = HandlerThread("uzak-goruntu").apply { start() }
        private val el = Handler(is_.looper)

        /** Çözücüye henüz girmemiş kareler: Dart buna bakıp yavaşlar. */
        val bekleyenSayi = AtomicInteger()

        // Buradan aşağısına yalnız `el` iş parçacığından dokunulur.
        private var cozucu: MediaCodec? = null
        private val bosYerler = ArrayDeque<Int>()
        private val bekleyen = ArrayDeque<ByteArray>()
        private var sayi = 0L
        private var bitti = false

        init {
            yuzey.setSize(en, boy)
            yuzey.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() {}

                // Uygulama arkaya geçince yüzey gider: çözücü ona çizmeyi bırakmadan dönülmez.
                override fun onSurfaceCleanup() {
                    bekle { birak() }
                    hata(this@Goruntu, "yuzey")
                }
            })
        }

        fun ekle(veri: ByteArray, anahtar: Boolean) {
            bekleyenSayi.incrementAndGet()
            el.post {
                if (bitti) return@post
                try {
                    if (cozucu == null) {
                        if (!anahtar) {
                            bekleyenSayi.decrementAndGet()
                            return@post
                        }
                        baslat(veri)
                    }
                    bekleyen.add(veri)
                    if (bekleyen.size > 120) throw IllegalStateException("cozucu yetismiyor")
                    besle()
                } catch (e: Exception) {
                    dus(e)
                }
            }
        }

        private fun baslat(ilk: ByteArray) {
            val bicim = MediaFormat.createVideoFormat("video/avc", en, boy)
            val parcalar = nalParcalari(ilk)
            parcalar.firstOrNull { it.first == 7 }?.let { bicim.setByteBuffer("csd-0", ByteBuffer.wrap(it.second)) }
            parcalar.firstOrNull { it.first == 8 }?.let { bicim.setByteBuffer("csd-1", ByteBuffer.wrap(it.second)) }
            bicim.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, maxOf(1 shl 20, en * boy))
            bicim.setInteger(MediaFormat.KEY_PRIORITY, 0)
            if (Build.VERSION.SDK_INT >= 30) bicim.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            val c = MediaCodec.createDecoderByType("video/avc")
            cozucu = c
            c.setCallback(object : MediaCodec.Callback() {
                override fun onInputBufferAvailable(k: MediaCodec, yer: Int) {
                    if (k !== cozucu) return
                    bosYerler.add(yer)
                    try {
                        besle()
                    } catch (e: Exception) {
                        dus(e)
                    }
                }

                override fun onOutputBufferAvailable(k: MediaCodec, yer: Int, b: MediaCodec.BufferInfo) {
                    if (k !== cozucu) return
                    try {
                        k.releaseOutputBuffer(yer, b.size > 0)
                    } catch (e: Exception) {
                        dus(e)
                    }
                }

                override fun onOutputFormatChanged(k: MediaCodec, f: MediaFormat) {}

                override fun onError(k: MediaCodec, e: MediaCodec.CodecException) {
                    if (k === cozucu) dus(e)
                }
            }, el)
            c.configure(bicim, yuzey.surface, null, 0)
            c.start()
        }

        private fun besle() {
            val c = cozucu ?: return
            while (bosYerler.isNotEmpty() && bekleyen.isNotEmpty()) {
                val yer = bosYerler.removeFirst()
                val veri = bekleyen.removeFirst()
                val t = c.getInputBuffer(yer) ?: throw IllegalStateException("girdi yeri yok")
                t.clear()
                t.put(veri)
                c.queueInputBuffer(yer, 0, veri.size, sayi++ * 33_333L, 0)
                bekleyenSayi.decrementAndGet()
            }
        }

        private fun dus(e: Exception) {
            if (bitti) return
            birak()
            hata(this, e.message ?: e.javaClass.simpleName)
        }

        private fun birak() {
            bitti = true
            val c = cozucu
            cozucu = null
            bekleyen.clear()
            bekleyenSayi.set(0)
            bosYerler.clear()
            try {
                c?.stop()
            } catch (_: Exception) {
            }
            c?.release()
        }

        private fun bekle(is2: () -> Unit) {
            val kilit = java.util.concurrent.CountDownLatch(1)
            if (el.post { try { is2() } finally { kilit.countDown() } }) {
                kilit.await(1, java.util.concurrent.TimeUnit.SECONDS)
            }
        }

        fun kapat() {
            bekle { birak() }
            is_.quitSafely()
            yuzey.release()
        }

        /** Annex B biriminin parçaları: (tür, başlangıç koduyla birlikte baytları). */
        private fun nalParcalari(v: ByteArray): List<Pair<Int, ByteArray>> {
            val yerler = mutableListOf<Int>()
            var i = 0
            while (i + 3 < v.size && yerler.size < 8) {
                if (v[i].toInt() == 0 && v[i + 1].toInt() == 0 && v[i + 2].toInt() == 1) {
                    yerler.add(i)
                    i += 3
                } else {
                    i++
                }
            }
            return yerler.mapIndexed { s, bas ->
                var son = if (s + 1 < yerler.size) yerler[s + 1] else v.size
                while (son > bas + 4 && s + 1 < yerler.size && v[son - 1].toInt() == 0) son--
                (v[bas + 3].toInt() and 0x1f) to (byteArrayOf(0) + v.copyOfRange(bas, son))
            }
        }
    }

    private class Ses {
        private val is_ = HandlerThread("uzak-ses").apply { start() }
        private val el = Handler(is_.looper)
        private val kilit = Any()
        private val bekleyen = ArrayDeque<ByteArray>()
        private val bosYerler = ArrayDeque<Int>()
        private var sayi = 0L

        @Volatile private var bitti = false
        private val calar: AudioTrack
        private val cozucu: MediaCodec

        init {
            val bicim = AudioFormat.Builder().setSampleRate(48000).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
            // 200 ms: ağdaki dalgalanma duyulmasın, dudak uyumu bozulmasın
            val boyut = maxOf(
                48000 * 4 / 5,
                AudioTrack.getMinBufferSize(48000, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT),
            )
            calar = AudioTrack(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build(),
                bicim, boyut, AudioTrack.MODE_STREAM, 0,
            )
            val f = MediaFormat.createAudioFormat("audio/opus", 48000, 2)
            f.setByteBuffer(
                "csd-0",
                ByteBuffer.wrap(
                    ByteBuffer.allocate(19).order(ByteOrder.LITTLE_ENDIAN).put("OpusHead".toByteArray()).put(1).put(2)
                        .putShort(312).putInt(48000).putShort(0).put(0).array(),
                ),
            )
            f.setByteBuffer("csd-1", nano(6_500_000))
            f.setByteBuffer("csd-2", nano(80_000_000))
            cozucu = MediaCodec.createDecoderByType("audio/opus")
            cozucu.setCallback(object : MediaCodec.Callback() {
                override fun onInputBufferAvailable(k: MediaCodec, yer: Int) = synchronized(kilit) {
                    bosYerler.add(yer)
                    besle()
                }

                override fun onOutputBufferAvailable(k: MediaCodec, yer: Int, b: MediaCodec.BufferInfo) {
                    if (bitti) return
                    try {
                        k.getOutputBuffer(yer)?.let {
                            it.position(b.offset)
                            it.limit(b.offset + b.size)
                            calar.write(it, b.size, AudioTrack.WRITE_BLOCKING)
                        }
                        k.releaseOutputBuffer(yer, false)
                    } catch (_: IllegalStateException) {
                    }
                }

                override fun onOutputFormatChanged(k: MediaCodec, f: MediaFormat) {}
                override fun onError(k: MediaCodec, e: MediaCodec.CodecException) {}
            }, el)
            cozucu.configure(f, null, null, 0)
            cozucu.start()
            calar.play()
        }

        private fun nano(v: Long): ByteBuffer =
            ByteBuffer.wrap(ByteBuffer.allocate(8).order(ByteOrder.nativeOrder()).putLong(v).array())

        fun ekle(paketler: List<ByteArray>) = synchronized(kilit) {
            bekleyen.addAll(paketler)
            // Geride kalan ses çalınmaz: görüntüden kopmasın
            while (bekleyen.size > 15) bekleyen.removeFirst()
            besle()
        }

        private fun besle() {
            if (bitti) return
            try {
                while (bosYerler.isNotEmpty() && bekleyen.isNotEmpty()) {
                    val yer = bosYerler.removeFirst()
                    val veri = bekleyen.removeFirst()
                    val t = cozucu.getInputBuffer(yer) ?: continue
                    t.clear()
                    t.put(veri)
                    cozucu.queueInputBuffer(yer, 0, veri.size, sayi++ * 20_000L, 0)
                }
            } catch (_: IllegalStateException) {
            }
        }

        fun kapat() {
            bitti = true
            try {
                calar.pause() // bekleyen yazma döner
                calar.flush()
            } catch (_: IllegalStateException) {
            }
            el.post {
                try {
                    cozucu.stop()
                } catch (_: Exception) {
                }
                cozucu.release()
                calar.release()
            }
            is_.quitSafely()
        }
    }
}
