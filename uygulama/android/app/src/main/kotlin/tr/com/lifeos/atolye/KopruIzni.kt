package tr.com.lifeos.atolye

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.os.Bundle
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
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
 * Sonuç: RESULT_OK ile "port", "token", "surum"; olmazsa RESULT_CANCELED ile
 * "hata" (insan okuyabilir).
 */
class KopruIzni : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val paket = callingActivity?.packageName
        if (paket == null || paket == packageName) {
            bitir(null, "Atölye'ye bağlanmak için startActivityForResult ile açılmalı.")
            return
        }
        val etiket = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(paket, 0)).toString()
        } catch (_: Exception) {
            paket
        }
        AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle("$etiket Atölye'ye bağlanmak istiyor")
            .setMessage(
                "$etiket, telefondaki Claude Code ve Codex'e Atölye'nin köprüsü üzerinden soru " +
                    "sorabilecek. Yalnız kendi sohbetlerini görür; Atölye'deki projelerin, sunucuların ve " +
                    "sohbetlerin ona kapalıdır. Ajanların onay isteyen adımlarını $etiket sana sorar.\n\n" +
                    "İzni istediğin zaman Atölye › Ayarlar › Bağlı uygulamalar'dan kaldırabilirsin.\n\n$paket",
            )
            .setPositiveButton("İzin ver") { _, _ -> izinVer(paket, etiket) }
            .setNegativeButton("Reddet") { _, _ -> bitir(null, "Kullanıcı izin vermedi.") }
            .setOnCancelListener { bitir(null, "Kullanıcı izin vermedi.") }
            .show()
    }

    private fun izinVer(paket: String, etiket: String) {
        val tercihler = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
        val anaAnahtar = tercihler.getString("flutter.token", null)
        val port = try {
            tercihler.getLong("flutter.port", 8765L)
        } catch (_: ClassCastException) {
            8765L
        }
        if (anaAnahtar.isNullOrEmpty()) {
            bitir(null, "Atölye henüz kurulmamış: Atölye'yi açıp köprüyü kur.")
            return
        }
        Thread {
            val sonuc = try {
                val adres = URL(
                    "http://127.0.0.1:$port/istemci?paket=" + URLEncoder.encode(paket, "UTF-8") +
                        "&etiket=" + URLEncoder.encode(etiket, "UTF-8"),
                )
                val b = adres.openConnection() as HttpURLConnection
                b.connectTimeout = 4000
                b.readTimeout = 8000
                b.setRequestProperty("X-Atolye-Token", anaAnahtar)
                val kod = b.responseCode
                val govde = (if (kod in 200..299) b.inputStream else b.errorStream)
                    ?.bufferedReader()?.use { it.readText() } ?: ""
                b.disconnect()
                when {
                    kod in 200..299 -> JSONObject(govde)
                    kod == 404 -> throw Exception(
                        "Atölye köprüsü eski: Atölye'yi açıp köprüyü güncelle.",
                    )
                    else -> throw Exception(govde.ifEmpty { "köprü hata verdi ($kod)" })
                }
            } catch (e: java.io.IOException) {
                Exception("Atölye köprüsü çalışmıyor: Atölye'yi açıp köprünün bağlandığını gör, sonra yeniden dene.")
            } catch (e: Exception) {
                e
            }
            runOnUiThread {
                if (sonuc is JSONObject) {
                    bitir(
                        Intent()
                            .putExtra("port", port.toInt())
                            .putExtra("token", sonuc.getString("token"))
                            .putExtra("surum", sonuc.optString("surum")),
                        null,
                    )
                } else {
                    bitir(null, (sonuc as Exception).message ?: "bağlanılamadı")
                }
            }
        }.start()
    }

    private fun bitir(veri: Intent?, hata: String?) {
        if (veri != null) {
            setResult(RESULT_OK, veri)
        } else {
            setResult(RESULT_CANCELED, Intent().putExtra("hata", hata))
        }
        finish()
    }
}
