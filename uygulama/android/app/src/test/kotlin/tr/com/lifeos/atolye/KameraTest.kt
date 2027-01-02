package tr.com.lifeos.atolye

import org.junit.Assert.assertEquals
import org.junit.Test

/** Fotoğraf dik dursun: arka kameranın algılayıcısı çoğu telefonda 90, ön kameranınki 270 derece dönüktür. */
class KameraTest {
    @Test fun donus() {
        assertEquals(90, Kamera.jpegDonusu(90, 0, false))
        assertEquals(0, Kamera.jpegDonusu(90, 90, false))
        assertEquals(180, Kamera.jpegDonusu(90, 270, false))
        assertEquals(270, Kamera.jpegDonusu(270, 0, true))
        assertEquals(0, Kamera.jpegDonusu(270, 90, true))
    }
}
