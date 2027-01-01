package tr.com.lifeos.atolye

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings

/** Üreticiye göre değişenler: Huawei ve Honor'un arka plan yönetimi, cihazdaki tarayıcılar. */
object Cihaz {
    /** "huawei", "honor" ya da boş. HarmonyOS'un Android uygulaması çalıştıran sürümleri de buradan tanınır. */
    fun marka(): String {
        val ad = "${Build.MANUFACTURER} ${Build.BRAND}".lowercase()
        return when {
            "honor" in ad -> "honor"
            "huawei" in ad -> "huawei"
            else -> ""
        }
    }

    /**
     * "Uygulama başlatma" ekranı: burada otomatik yönetilen uygulamayı Huawei arka planda başlatmaz ve kapatır. Ekranın
     * adı sürüme göre değişir, bazı sürümler dışarıdan açtırmaz: sırayla denenir, olmazsa Termux'un uygulama bilgisi
     * açılır. Dönen: "yonetim", "uygulama" ya da null.
     */
    fun baslatmaAyari(b: Context, ac: (Intent) -> Unit): String? {
        fun dene(niyet: Intent?): Boolean = niyet != null && try {
            ac(niyet)
            true
        } catch (_: Exception) { // yok ya da izin vermiyor
            false
        }
        for (paket in listOf("com.huawei.systemmanager", "com.hihonor.systemmanager")) {
            for (sinif in listOf(
                "startupmgr.ui.StartupNormalAppListActivity",
                "appcontrol.activity.StartupAppControlActivity",
                "optimize.bootstart.BootStartActivity",
                "optimize.process.ProtectActivity",
            )) {
                for (kok in listOf(paket, "com.huawei.systemmanager").distinct()) {
                    if (dene(Intent().setComponent(ComponentName(paket, "$kok.$sinif")))) return "yonetim"
                }
            }
            if (dene(b.packageManager.getLaunchIntentForPackage(paket))) return "yonetim"
        }
        val bilgi = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:com.termux"))
        return if (dene(bilgi)) "uygulama" else null
    }

    private fun adresNiyeti(adres: Uri) = Intent(Intent.ACTION_VIEW, adres).addCategory(Intent.CATEGORY_BROWSABLE)

    /** Web adresi açabilen uygulamalar; yalnız belli siteleri açanlar (YouTube gibi) tarayıcı değildir. */
    fun tarayicilar(b: Context): List<Map<String, Any>> {
        val pm = b.packageManager
        val niyet = adresNiyeti(Uri.fromParts("https", "", null)) // sitesi belli filtreler buna uymaz
        val secili = pm.resolveActivity(niyet, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName
        return pm.queryIntentActivities(niyet, PackageManager.MATCH_ALL)
            .filter { it.activityInfo.exported }
            .distinctBy { it.activityInfo.packageName }
            .map {
                mapOf(
                    "paket" to it.activityInfo.packageName,
                    "ad" to it.loadLabel(pm).toString(),
                    "varsayilan" to (it.activityInfo.packageName == secili),
                )
            }
    }

    /** Uygulamanın sayfasını cihazın mağazasında açar: önce AppGallery, yoksa hangisi varsa. */
    fun magazadaAc(paket: String, ac: (Intent) -> Unit): Boolean {
        val magaza = "com.huawei.appmarket"
        for (niyet in listOf(
            Intent(Intent.ACTION_VIEW, Uri.parse("appmarket://details?id=$paket")).setPackage(magaza),
            Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$paket")).setPackage(magaza),
            Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$paket")),
        )) {
            try {
                ac(niyet)
                return true
            } catch (_: Exception) {}
        }
        return false
    }

    fun adresAc(adres: String, paket: String, ac: (Intent) -> Unit): Boolean = try {
        ac(adresNiyeti(Uri.parse(adres)).setPackage(paket))
        true
    } catch (_: Exception) {
        false
    }
}
