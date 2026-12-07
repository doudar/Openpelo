import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use(keystoreProperties::load)
} else if (System.getenv("OPENPELO_KEYSTORE_FILE") != null) {
    keystoreProperties.setProperty("storeFile", System.getenv("OPENPELO_KEYSTORE_FILE"))
    keystoreProperties.setProperty("storePassword", System.getenv("ANDROID_STORE_PASSWORD"))
    keystoreProperties.setProperty("keyAlias", System.getenv("ANDROID_KEY_ALIAS"))
    keystoreProperties.setProperty("keyPassword", System.getenv("ANDROID_KEY_PASSWORD"))
}
val releaseKeystoreConfigured = listOf(
    "keyAlias",
    "keyPassword",
    "storeFile",
    "storePassword",
).all(keystoreProperties::containsKey)

android {
    packaging.resources.merges.add("META-INF/LICENSE.md")
    namespace = "com.doudar.openpelo"
    compileSdk = maxOf(37, flutter.compileSdkVersion)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.doudar.openpelo"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKeystoreConfigured) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                releaseKeystoreConfigured -> signingConfigs.getByName("release")
                System.getenv("OPENPELO_DEBUG_SIGNING") == "true" -> signingConfigs.getByName("debug")
                else -> null
            }
        }
    }
}

flutter {
    source = "../.."
}

kotlin {
    compilerOptions.jvmTarget.set(JvmTarget.JVM_17)
}

dependencies {
    implementation("com.flyfishxu:kadb:2.1.5")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    implementation("org.conscrypt:conscrypt-android:2.7.0")
}
