import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release imzası deponun dışında: android/key.properties (git'e girmez) ve
// ~/atolye-imza-yedek/atolye-release.jks. Dosya yoksa release derlemesi debug
// anahtarıyla imzalanır; denemeler yine çalışır. Yayımlanan her APK aynı
// release anahtarını taşımalı: Android güncellemeyi yalnız aynı imzanın
// üstüne kurar.
val releaseKey = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) FileInputStream(file).use { load(it) }
}

val deneme = project.hasProperty("atolye.deneme") || System.getenv("ATOLYE_DENEME") == "1"

android {
    namespace = "tr.com.lifeos.atolye"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "tr.com.lifeos.atolye"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // -Patolye.deneme: kurulu Atölye'nin yanına ayrı bir uygulama olarak kurulan deneme (kendi ayarları ve verisi).
        manifestPlaceholders["uygulamaAdi"] = if (deneme) "LifeOS Atölye Deneme" else "LifeOS Atölye"
        if (deneme) applicationIdSuffix = ".deneme"
    }

    signingConfigs {
        if (!releaseKey.isEmpty) {
            create("release") {
                storeFile = file(releaseKey.getProperty("storeFile"))
                storePassword = releaseKey.getProperty("storePassword")
                keyAlias = releaseKey.getProperty("keyAlias")
                keyPassword = releaseKey.getProperty("keyPassword")
            }
        }
    }

    // Yalnız arm64 istenen derlemede (yayımlanan APK) eklentilerin (mpv, WebRTC, onnxruntime) öteki
    // mimarilere ait kütüphaneleri pakete girmesin; Flutter --target-platform'u bu özellikle verir.
    if (project.findProperty("target-platform")?.toString() == "android-arm64") {
        packaging {
            jniLibs {
                excludes += listOf("lib/x86_64/**", "lib/x86/**", "lib/armeabi-v7a/**")
            }
        }
    }

    // Atölye'nin içindeki Linux'u çalıştıran iki program (proot-rs) kitaplık değil, çalıştırılan dosyadır: Android
    // onları ancak kurulumda klasöre çıkarırsa çalıştırır. Kendilerini yerlerinden okudukları için soyulmazlar.
    packaging {
        jniLibs {
            useLegacyPackaging = true
            keepDebugSymbols += "**/libproot*.so"
        }
    }

    if (deneme) sourceSets.getByName("release").res.srcDir("src/deneme/res")

    buildTypes {
        release {
            signingConfig =
                if (releaseKey.isEmpty) signingConfigs.getByName("debug")
                else signingConfigs.getByName("release")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Linux'un arşivi .tar.xz; Android'in kendi açıcısı yok.
    implementation("org.tukaani:xz:1.10")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
}
