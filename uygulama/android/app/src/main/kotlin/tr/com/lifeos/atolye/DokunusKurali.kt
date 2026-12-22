package tr.com.lifeos.atolye

import java.text.Normalizer
import java.util.Locale

/**
 * Ajan telefonda bir şeye dokunmadan önce: dokunulacak düğmenin yazısı ve uygulaması ne diyor.
 * Android'e bağlı değildir (telefonsuz sınanır). Yazı [EkranHizmeti]'nde, dokunma anında, parmağın altındaki
 * düğmenin tamamından okunur; ajanın ya da köprünün söylediğine güvenilmez.
 */
object DokunusKurali {
    enum class Karar { GEC, SOR, YASAK }

    private val HARF_USTU = Regex("\\p{Mn}+")
    private val BOSLUK = Regex("[\\s_\\u00a0]+")

    /** Büyük/küçük harf, Türkçe harf ve boşluk farkı kalmaz: "SATIN  AL", "Satın al" → "satin al". */
    fun sade(s: String): String = HARF_USTU.replace(
        Normalizer.normalize(s.replace('ı', 'i').replace('İ', 'I'), Normalizer.Form.NFD), "",
    ).lowercase(Locale.ROOT).replace(BOSLUK, " ").trim()

    private val ODEME = Regex(
        "\\b(ode|odemeyi? (yap|tamamla|onayla|gonder)|odemeye (gec|devam)|satin al|hemen al|simdi al|" +
            "alisverisi (tamamla|bitir)|siparisi? (ver|onayla|tamamla|gonder)|sepeti onayla|" +
            "paray?i? (gonder|yatir|cek|yolla|aktar)|para transferi|transferi? (et|yap|onayla|baslat)|havale|eft|" +
            "abone ol|aboneligi baslat|bahis yap|bagis yap|bakiye yukle|" +
            "pay|g ?pay|buy|purchase|check ?out|(place|submit|complete|confirm) (your |my |the )?(order|payment|purchase|transfer)|" +
            "send money|transfer money|subscribe|start (subscription|(your )?free trial)|donate)\\b",
    )
    private val ONAY = Regex(
        "\\b(gonder|yolla|ilet|sil|kaldir|yayinla|paylas|tweetle|onayla|onayliyorum|kabul et|izin ver|engelle|kirala|" +
            "tumunu (temizle|sil|onayla)|hesab\\w* (kapat|dondur)|(arkadasliktan|gruptan|listeden) cikar|yukselt|" +
            "send|forward|delete|remove|publish|post|share|tweet|reply all|confirm|approve|accept|allow|authorize|" +
            "install|rent|upgrade|clear all|(close|deactivate) (my )?account)\\b|^(al|get|odeme|kaydir|slide)$",
    )
    private val FIYAT = Regex("([₺$€£]|\\btl\\b|\\btry\\b|\\busd\\b|\\beur\\b) ?\\d|\\d[\\d.,]* ?([₺$€£]|tl\\b|try\\b|usd\\b|eur\\b)")

    private val PARA_UYGULAMASI = Regex(
        "bank|banka|garanti|akbank|isbank|ziraat|yapikredi|vakif|finans|enpara|papara|tosla|ininal|paycell|paypal|" +
            "wallet|cuzdan|\\.pay\\b|spay|revolut|wise|payoneer|binance|btcturk|paribu|coinbase|crypto|bitexen|" +
            "midas|trading|\\bbroker",
    )
    private val IZIN_PENCERESI = Regex("packageinstaller|permissioncontroller")

    /** Uygulamanın kendisi: para uygulamasında ve Atölye'nin kendisinde ajan hiçbir şeye dokunmaz. */
    fun uygulama(paket: String, kendimiz: String): Karar {
        val p = paket.lowercase(Locale.ROOT)
        return when {
            p == kendimiz || PARA_UYGULAMASI.containsMatchIn(p) -> Karar.YASAK
            IZIN_PENCERESI.containsMatchIn(p) -> Karar.SOR
            else -> Karar.GEC
        }
    }

    /** Düğmenin içindeki bütün yazılar. Uzun metin (haber, sohbet satırı) düğme sayılmaz: yasak yerine sorulur. */
    fun dugme(yazilar: List<String>): Karar {
        val tek = yazilar.map(::sade).filter { it.isNotEmpty() }
        val hepsi = tek.joinToString(" ")
        if (ODEME.containsMatchIn(hepsi)) return if (hepsi.length <= 80) Karar.YASAK else Karar.SOR
        if (hepsi.length <= 24 && FIYAT.containsMatchIn(hepsi)) return Karar.SOR
        val bakilan = if (hepsi.length <= 120) listOf(hepsi) + tek else tek.filter { it.length <= 40 }
        return if (bakilan.any { ONAY.containsMatchIn(it) }) Karar.SOR else Karar.GEC
    }

    private val ARAMA = Regex("\\b(ara|arama|search|query|url|adres|address)\\b|url bar|search box")

    /** Klavyenin eylem tuşu (Enter): arama alanında serbest; başka yerde mesaj gönderebilir, sorulur. */
    fun enter(alanYazilari: List<String>): Karar =
        if (alanYazilari.any { ARAMA.containsMatchIn(sade(it)) }) Karar.GEC else Karar.SOR
}
