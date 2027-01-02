package tr.com.lifeos.atolye

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.os.Bundle
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import org.json.JSONObject

/**
 * Başka bir uygulama (ör. Folio) Atölye'nin köprüsüne bağlanmak ister:
 * `startActivityForResult(Intent("tr.com.lifeos.atolye.KOPRU_BAGLAN"))`.
 *
 * Arayan uygulama Android'in bildirdiği paket adıyla tanınır (kendini başka
 * biri gibi gösteremez); kullanıcı izin verirse köprü o uygulamaya ayrı bir
 * anahtar üretir. Bu anahtarla uygulama yalnız kendi oturumlarını açabilir,
 * Atölye'nin projelerini, sunucularını ve oturumlarını göremez. İzin Atölye
 * Ayarlar > Bağlı uygulamalar'dan kaldırılır.
 *
 * İsteğe bağlı ekler (sdk/BELGE.md): "aciklama" (ne için), "ajanlar" ("claude,codex"), "model", "effort"
 * (öneri; kullanıcı Ayarlar'dan değiştirir). "uyandir" = true: izin daha önce verildiyse sorulmaz, köprü
 * kapalıysa başlatılır ve güncel port ile anahtar döner.
 *
 * Sonuç: RESULT_OK ile "port", "token", "surum", "protokol"; olmazsa RESULT_CANCELED ile
 * "hata" (insan okuyabilir) ve "kod" (sabit: izin_verilmedi, kopru_kapali, kurulu_degil, gecersiz_istek).
 */
class KopruIzni : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val paket = callingActivity?.packageName
        if (paket == null || paket == packageName) {
            bitir(null, Dil.m(this, "Atölye'ye bağlanmak için startActivityForResult ile açılmalı.", "Must be opened with startActivityForResult to connect to Atölye."))
            return
        }
        val etiket = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(paket, 0)).toString()
        } catch (_: Exception) {
            paket
        }
        if (intent.getBooleanExtra("uyandir", false)) {
            iste(paket, etiket, true)
            return
        }
        sor(paket, etiket)
    }

    private fun ek(ad: String, enCok: Int) =
        (intent.getStringExtra(ad) ?: "").replace(Regex("\\s+"), " ").trim().take(enCok)

    private fun sor(paket: String, etiket: String) {
        val neden = ek("aciklama", 200).let { if (it.isEmpty()) "" else "“$it”\n\n" }
        val adlar = mapOf("claude" to "Claude Code", "codex" to "Codex", "opencode" to "OpenCode", "agy" to "Antigravity", "gemini" to "Gemini",
            "kendi" to Dil.m(this, "Kendi modelin", "Your own model"))
        val istenen = ek("ajanlar", 100).split(",").mapNotNull { adlar[it.trim()] }
        // Ajan söylemeyen uygulamayı kullanıcının Atölye'de seçtiği yanıtlar.
        val ajanlar = if (istenen.isEmpty()) "" else " (${istenen.joinToString(", ")})"
        AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle(Dil.m(this, "$etiket Atölye'ye bağlanmak istiyor", "$etiket wants to connect to Atölye"))
            .setMessage(
                neden + if (Dil.ingilizce(this))
                    "$etiket will be able to ask your AI agents$ajanlar through Atölye's bridge. " +
                        "It only sees its own chats; your projects, servers and chats in Atölye stay closed to it. " +
                        "$etiket will ask you about agent steps that need approval.\n\n" +
                        "You can change its model or revoke this any time in Atölye › Settings › Connected apps.\n\n$paket"
                else
                    "$etiket, yapay zekâ ajanlarına$ajanlar Atölye'nin köprüsü üzerinden soru " +
                        "sorabilecek. Yalnız kendi sohbetlerini görür; Atölye'deki projelerin, sunucuların ve " +
                        "sohbetlerin ona kapalıdır. Ajanların onay isteyen adımlarını $etiket sana sorar.\n\n" +
                        "Modelini Atölye › Ayarlar › Bağlı uygulamalar'dan seçersin; izni de oradan kaldırırsın.\n\n$paket",
            )
            .setPositiveButton(Dil.m(this, "İzin ver", "Allow")) { _, _ ->
                if (!Kilit.acik(this)) iste(paket, etiket, false)
                else Kilit.dogrula(this, Dil.m(this, "$etiket için izin ver", "Allow $etiket")) { tamam ->
                    if (tamam) iste(paket, etiket, false)
                    else bitir(null, Dil.m(this, "Kullanıcı izin vermedi.", "The user denied permission."), "izin_verilmedi")
                }
            }
            .setNegativeButton(Dil.m(this, "Reddet", "Deny")) { _, _ -> bitir(null, Dil.m(this, "Kullanıcı izin vermedi.", "The user denied permission."), "izin_verilmedi") }
            .setOnCancelListener { bitir(null, Dil.m(this, "Kullanıcı izin vermedi.", "The user denied permission."), "izin_verilmedi") }
            .show()
    }

    /** Köprüden uygulamanın anahtarını ister. [yalnizVarsa]: izin verilmemişse sormaya döner. */
    private fun iste(paket: String, etiket: String, yalnizVarsa: Boolean) {
        val tercihler = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
        val anaAnahtar = tercihler.getString("flutter.token", null)
        val motor = tercihler.getString("flutter.yerelMotor", null) ?: "termux"
        if (anaAnahtar.isNullOrEmpty()) {
            bitir(null, Dil.m(this, "Atölye henüz kurulmamış: Atölye'yi açıp köprüyü kur.", "Atölye is not set up yet: open Atölye and set up the bridge."), "kurulu_degil")
            return
        }
        if (motor == "yok") {
            bitir(null, Dil.m(this, "Bu cihazda köprü kurulu değil: Atölye › Ayarlar › Bu cihaz'dan kur.", "There is no bridge on this device: set it up in Atölye › Settings › This device."), "kurulu_degil")
            return
        }
        val linux = if (motor == "linux") YerelMotor.linux(this) else null
        // İçteki köprü Atölye'nin süreciyle yaşar: soran uygulama öndeyken Atölye arka planda açık kalsın.
        val servisBizden = linux?.linux?.hazir == true && !AtolyeServisi.calisiyor
        if (servisBizden) {
            runCatching { AtolyeServisi.goster(this, Dil.m(this, "Atölye açık", "Atölye is running"), "", null, false, false) }
        }
        Thread {
            var port = 0
            val sonuc = try {
                port = if (motor == "linux") icteki(linux, anaAnahtar) else try {
                    tercihler.getLong("flutter.port", 8765L).toInt()
                } catch (_: ClassCastException) {
                    8765
                }
                val istek = "/istemci?paket=" + URLEncoder.encode(paket, "UTF-8") +
                        "&etiket=" + URLEncoder.encode(etiket, "UTF-8") +
                        (if (yalnizVarsa) "&yalniz_varsa=1" else "") +
                        listOf("aciklama" to 200, "ajanlar" to 100, "model" to 80, "effort" to 20)
                            .map { it.first to ek(it.first, it.second) }.filter { it.second.isNotEmpty() }
                            .joinToString("") { "&${it.first}=" + URLEncoder.encode(it.second, "UTF-8") }
                val kanit = tanis("http://127.0.0.1:$port", anaAnahtar, istek)
                val b = (URL("http://127.0.0.1:$port$istek").openConnection() as HttpURLConnection).apply {
                    connectTimeout = 4000
                    readTimeout = 8000
                    setRequestProperty("X-Atolye-Kanit", kanit)
                }
                val kod = b.responseCode
                val govde = (if (kod in 200..299) b.inputStream else b.errorStream)
                    ?.bufferedReader()?.use { it.readText() } ?: ""
                b.disconnect()
                when {
                    kod in 200..299 -> JSONObject(govde)
                    kod == 410 -> null
                    kod == 404 -> throw Exception(
                        Dil.m(this, "Atölye köprüsü eski: Atölye'yi açıp köprüyü güncelle.", "Atölye's bridge is outdated: open Atölye and update the bridge."),
                    )
                    else -> throw Exception(govde.ifEmpty { Dil.m(this, "köprü hata verdi ($kod)", "the bridge returned an error ($kod)") })
                }
            } catch (e: LinuxYok) {
                e
            } catch (e: java.io.IOException) {
                Exception(Dil.m(this, "Atölye köprüsü çalışmıyor: Atölye'yi açıp köprünün bağlandığını gör, sonra yeniden dene.", "Atölye's bridge is not running: open Atölye, make sure the bridge is connected, then try again."))
            } catch (e: Exception) {
                e
            }
            runOnUiThread {
                if (servisBizden && sonuc is Exception) stopService(Intent(this, AtolyeServisi::class.java))
                if (sonuc == null && intent.getBooleanExtra("sorma", false)) {
                    bitir(null, Dil.m(this, "Atölye'deki izin kaldırılmış.", "The permission was revoked in Atölye."), "izin_yok")
                } else if (sonuc == null) {
                    sor(paket, etiket) // uyandırma istendi ama izin yok (ya da kaldırılmış)
                } else if (sonuc is JSONObject) {
                    bitir(
                        Intent()
                            .putExtra("port", port)
                            .putExtra("token", sonuc.getString("token"))
                            .putExtra("surum", sonuc.optString("surum"))
                            .putExtra("protokol", sonuc.optInt("protokol", 0)),
                        null,
                    )
                } else {
                    bitir(null, (sonuc as Exception).message ?: Dil.m(this, "bağlanılamadı", "could not connect"), if (sonuc is LinuxYok) "kurulu_degil" else "kopru_kapali")
                }
            }
        }.start()
    }

    private class LinuxYok(ileti: String) : Exception(ileti)

    /** Atölye'nin içindeki Linux'un köprüsünü (kapalıysa) açar, portunu döndürür. */
    private fun icteki(l: YerelLinux?, anahtar: String): Int {
        if (l == null || !l.linux.hazir) {
            throw LinuxYok(Dil.m(this, "Bu cihazdaki Linux'un kurulumu bitmemiş: Atölye'yi açıp tamamla.", "Linux on this device is not fully set up: open Atölye and finish it."))
        }
        return l.baslat(anahtar)
    }

    private fun imza(anahtar: String, metin: String) = Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(anahtar.toByteArray(), "HmacSHA256"))
        doFinal(metin.toByteArray()).joinToString("") { "%02x".format(it) }
    }

    /**
     * Portta gerçekten Atölye'nin köprüsü mü var: önce o, anahtarı bildiğini kanıtlar; dönen, yalnız bu [istek] için
     * geçen bizim kanıtımızdır. Anahtarın kendisi hiç gönderilmez (köprü kapalıyken portu başka bir uygulama tutabilir).
     */
    private fun tanis(kok: String, anahtar: String, istek: String): String {
        val n = ByteArray(16).also { SecureRandom().nextBytes(it) }.joinToString("") { "%02x".format(it) }
        val b = baglan(URL("$kok/selam?iz=${imza(anahtar, "atolye-iz").take(16)}&n=$n"))
        val y = try {
            if (b.responseCode == 200) JSONObject(b.inputStream.bufferedReader().use { it.readText() }) else null
        } catch (_: org.json.JSONException) {
            null
        } finally {
            b.disconnect()
        }
        val bizim = y?.optString("n").orEmpty()
        val beklenen = imza(anahtar, "kopru|$n|$bizim")
        if (bizim.isEmpty() || !MessageDigest.isEqual(beklenen.toByteArray(), y?.optString("kanit").orEmpty().toByteArray())) {
            throw Exception(Dil.m(this, "Atölye köprüsü eski ya da yanıt veren başka bir program: Atölye'yi açıp köprüyü güncelle.", "Atölye's bridge is outdated, or another program is answering: open Atölye and update the bridge."))
        }
        return "$bizim." + imza(anahtar, "uygulama|$n|$bizim|$istek")
    }

    private val icte get() = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE).getString("flutter.yerelMotor", null) == "linux"

    /** Köprüye bağlanır; kapalıysa Termux'ta başlatıp açılmasını bekler (en çok 25 sn). */
    private fun baglan(adres: URL): HttpURLConnection {
        fun dene() = (adres.openConnection() as HttpURLConnection).apply {
            connectTimeout = 4000
            readTimeout = 8000
            connect()
        }
        try {
            return dene()
        } catch (e: java.io.IOException) {
            if (icte || !kopruyuBaslat()) throw e
            for (i in 1..25) {
                Thread.sleep(1000)
                try { return dene() } catch (_: java.io.IOException) {}
            }
            throw e
        }
    }

    private fun kopruyuBaslat(): Boolean = try {
        androidx.core.content.ContextCompat.startForegroundService(this, Intent().apply {
            setClassName("com.termux", "com.termux.app.RunCommandService")
            action = "com.termux.RUN_COMMAND"
            putExtra("com.termux.RUN_COMMAND_PATH", "/data/data/com.termux/files/usr/bin/atolye-kopru")
            putExtra("com.termux.RUN_COMMAND_BACKGROUND", true)
            putExtra("com.termux.RUN_COMMAND_WORKDIR", "/data/data/com.termux/files/home")
        })
        true
    } catch (_: Exception) {
        false // Termux yok ya da komut izni verilmemiş
    }

    @Deprecated("Android 10 ve öncesinde kilit doğrulaması")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        Kilit.sonucGeldi(requestCode, resultCode)
    }

    private fun bitir(veri: Intent?, hata: String?, kod: String = "gecersiz_istek") {
        if (veri != null) {
            setResult(RESULT_OK, veri)
        } else {
            setResult(RESULT_CANCELED, Intent().putExtra("hata", hata).putExtra("kod", kod))
        }
        finish()
    }
}
