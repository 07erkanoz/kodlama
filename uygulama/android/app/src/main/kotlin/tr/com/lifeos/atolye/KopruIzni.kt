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
            bitir(null, Dil.m(this, "Atölye'ye bağlanmak için startActivityForResult ile açılmalı.", "Must be opened with startActivityForResult to connect to Atölye."))
            return
        }
        val etiket = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(paket, 0)).toString()
        } catch (_: Exception) {
            paket
        }
        AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle(Dil.m(this, "$etiket Atölye'ye bağlanmak istiyor", "$etiket wants to connect to Atölye"))
            .setMessage(
                if (Dil.ingilizce(this))
                    "$etiket will be able to ask Claude Code and Codex on this phone through Atölye's bridge. " +
                        "It only sees its own chats; your projects, servers and chats in Atölye stay closed to it. " +
                        "$etiket will ask you about agent steps that need approval.\n\n" +
                        "You can revoke this any time in Atölye › Settings › Connected apps.\n\n$paket"
                else
                    "$etiket, telefondaki Claude Code ve Codex'e Atölye'nin köprüsü üzerinden soru " +
                        "sorabilecek. Yalnız kendi sohbetlerini görür; Atölye'deki projelerin, sunucuların ve " +
                        "sohbetlerin ona kapalıdır. Ajanların onay isteyen adımlarını $etiket sana sorar.\n\n" +
                        "İzni istediğin zaman Atölye › Ayarlar › Bağlı uygulamalar'dan kaldırabilirsin.\n\n$paket",
            )
            .setPositiveButton(Dil.m(this, "İzin ver", "Allow")) { _, _ -> izinVer(paket, etiket) }
            .setNegativeButton(Dil.m(this, "Reddet", "Deny")) { _, _ -> bitir(null, Dil.m(this, "Kullanıcı izin vermedi.", "The user denied permission.")) }
            .setOnCancelListener { bitir(null, Dil.m(this, "Kullanıcı izin vermedi.", "The user denied permission.")) }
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
            bitir(null, Dil.m(this, "Atölye henüz kurulmamış: Atölye'yi açıp köprüyü kur.", "Atölye is not set up yet: open Atölye and set up the bridge."))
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
                        Dil.m(this, "Atölye köprüsü eski: Atölye'yi açıp köprüyü güncelle.", "Atölye's bridge is outdated: open Atölye and update the bridge."),
                    )
                    else -> throw Exception(govde.ifEmpty { Dil.m(this, "köprü hata verdi ($kod)", "the bridge returned an error ($kod)") })
                }
            } catch (e: java.io.IOException) {
                Exception(Dil.m(this, "Atölye köprüsü çalışmıyor: Atölye'yi açıp köprünün bağlandığını gör, sonra yeniden dene.", "Atölye's bridge is not running: open Atölye, make sure the bridge is connected, then try again."))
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
                    bitir(null, (sonuc as Exception).message ?: Dil.m(this, "bağlanılamadı", "could not connect"))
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
