// Android app module (Compose + Material 3, BLE GATT client, Room). Depends on the pure-Kotlin :core module.
import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("com.google.devtools.ksp")
}

// Shared signing key: one keystore for every machine (ThinkingMachine, Book 13) so builds can install over each other.
// keystore.properties is never committed. Looked up in this order:
//   1. -PomronbpKeystoreProps=<path> or env OMRONBP_KEYSTORE_PROPS
//   2. Android/keystore.properties
//   3. <user home>/Grokbot/keys/keystore.properties  (C:\Users\anuso\Grokbot\keys on Windows)
// Keys: storeFile, storePassword, keyAlias, keyPassword. Without it, Gradle's default debug key is used.
val keystorePropsFile: File? = listOfNotNull(
    (findProperty("omronbpKeystoreProps") as String?) ?: System.getenv("OMRONBP_KEYSTORE_PROPS"),
    rootProject.file("keystore.properties").path,
    File(System.getProperty("user.home"), "Grokbot/keys/keystore.properties").path,
).map { File(it) }.firstOrNull { it.isFile }
val keystoreProps = Properties().apply { keystorePropsFile?.inputStream()?.use { load(it) } }

// App icon: use the generated launcher icon when tools/make_icons.py has produced it.
val hasLauncherIcon = file("src/main/res/mipmap-anydpi-v26/ic_launcher.xml").isFile

android {
    namespace = "com.anusorn.omronbp"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.anusorn.omronbp"
        minSdk = 26
        targetSdk = 36
        versionCode = 1
        versionName = "1.0"
        manifestPlaceholders["appIcon"] = if (hasLauncherIcon) "@mipmap/ic_launcher" else "@android:drawable/sym_def_app_icon"
        manifestPlaceholders["appRoundIcon"] = if (hasLauncherIcon) "@mipmap/ic_launcher_round" else "@android:drawable/sym_def_app_icon"
    }
    signingConfigs {
        if (keystorePropsFile != null) {
            create("shared") {
                storeFile = File(keystoreProps.getProperty("storeFile")).let { if (it.isAbsolute) it else File(keystorePropsFile!!.parentFile, it.path) }
                storePassword = keystoreProps.getProperty("storePassword")
                keyAlias = keystoreProps.getProperty("keyAlias")
                keyPassword = keystoreProps.getProperty("keyPassword")
            }
        }
    }
    buildTypes {
        val shared = signingConfigs.findByName("shared")
        getByName("debug") { if (shared != null) signingConfig = shared }
        getByName("release") {
            isMinifyEnabled = false
            if (shared != null) signingConfig = shared
        }
    }
    buildFeatures { compose = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
}

kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    implementation(project(":core"))
    implementation(platform("androidx.compose:compose-bom:2025.10.01"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-process:2.9.4")
    implementation("androidx.room:room-runtime:2.8.3")
    implementation("androidx.room:room-ktx:2.8.3")
    ksp("androidx.room:room-compiler:2.8.3")
}
