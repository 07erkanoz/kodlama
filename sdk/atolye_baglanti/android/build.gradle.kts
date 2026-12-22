plugins {
    id("com.android.library")
    id("kotlin-android")
}

android {
    namespace = "tr.com.lifeos.atolye_baglanti"
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
