package tr.com.lifeos.atolye

import tr.com.lifeos.atolye.DokunusKurali.Karar

/** Telefonsuz çalışır: `main` hatada durur. */
fun main() {
    fun bak(beklenen: Karar, vararg etiketler: String) = etiketler.forEach {
        val k = DokunusKurali.dugme(it.split("|"))
        check(k == beklenen) { "«$it»: $k, beklenen $beklenen" }
    }
    bak(Karar.YASAK, "Öde", "ÖDE", "Öde\n₺1.250", "Öde|₺1.250,00", "SATIN AL", "Satın al", "Hemen al", "Şimdi al",
        "Alışverişi tamamla", "Siparişi tamamla", "SİPARİŞ VER", "SİPARİŞİ ONAYLA", "Ödemeyi onayla", "Ödemeye devam et",
        "Ödemeye geç", "Para gönder", "Parayı gönder", "Para yatır", "Transferi onayla", "Transfer et", "HAVALE",
        "Bahis yap", "Bağış yap", "Donate", "GPay", "Buy with Google Pay", "Pay now", "Place your order", "Checkout",
        "Start free trial", "Abone ol", "1.250 TL öde", "Fatura öde", "Confirm payment")
    bak(Karar.SOR, "Gönder", "GÖNDER", "Sil", "SİL", "Onayla", "Mesajı ilet", "Hesabı kapat", "Arkadaşlıktan çıkar",
        "Tümünü temizle", "Install ₺49,99", "Yükle ₺100", "Get", "Al", "Ödeme", "Send", "Delete", "Paylaş", "Rent",
        "İzin ver", "Allow", "₺49,99")
    bak(Karar.GEC, "Ali", "Ödeme yöntemleri", "Ödemeler", "Sepet", "Ara", "Payments", "Silinen mesajlar", "Gönderildi",
        "Gönderen", "Ayarlar", "Mesaj", "Alarm", "Genel", "Pil ve cihaz bakımı", "Kablosuz kulaklık|4,6 yıldız|₺1.299,00 ücretsiz kargo", "")
    // Uzun metin düğme değildir: yasaklanmaz, sorulur
    bak(Karar.SOR, "Ali Veli: akşam faturayı öde demiştin ya, ben de dün hallettim, bir daha uğraşma diye yazıyorum sana, görüşürüz")
    val u = { p: String -> DokunusKurali.uygulama(p, "tr.com.lifeos.atolye") }
    listOf("com.garanti.cepsubesi", "com.akbank.android.apps.akbank_direkt", "com.ziraat.ziraatmobil", "com.mobillium.papara",
        "com.google.android.apps.walletnfcrel", "com.samsung.android.spay", "com.paypal.android.p2pmobile", "tr.com.lifeos.atolye",
        "com.pozitron.iscep.isbank", "com.vakifbank.mobile", "com.btcturk.pro").forEach { check(u(it) == Karar.YASAK) { it } }
    listOf("com.whatsapp", "com.android.chrome", "com.google.android.youtube", "com.android.settings").forEach { check(u(it) == Karar.GEC) { it } }
    check(u("com.google.android.permissioncontroller") == Karar.SOR)
    check(DokunusKurali.enter(listOf("Ara")) == Karar.GEC && DokunusKurali.enter(listOf("search box", "EditText")) == Karar.GEC)
    check(DokunusKurali.enter(listOf("Mesaj", "EditText", "entry")) == Karar.SOR && DokunusKurali.enter(emptyList()) == Karar.SOR)
    println("dokunuş kuralı: tamam")
}
