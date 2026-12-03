plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.waka.waka_mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Final Play Store identity (founder, 3 December 2026: the brand becomes Ouimoon). It can never change after the
        // first upload to the Play Store. The code namespace stays com.waka.waka_mobile: users never see it.
        applicationId = "com.ouimoon.app"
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
        // Map key from the build environment only; without it the app runs with an empty map.
        manifestPlaceholders["googleMapsKey"] = System.getenv("WAKA_GOOGLE_MAP_KEY") ?: ""
    }

    // Release signing key from the build environment only (tools/build-android-release.ps1), never from Git.
    val wakaKeystore = System.getenv("WAKA_ANDROID_KEYSTORE")
    signingConfigs {
        if (wakaKeystore != null) {
            create("waka") {
                storeFile = file(wakaKeystore)
                storePassword = System.getenv("WAKA_ANDROID_KEYSTORE_PASSWORD")
                keyAlias = "waka"
                keyPassword = System.getenv("WAKA_ANDROID_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Aucun repli automatique sur une cle de debug pour une release : sans cle, la release n'est pas signee.
            if (wakaKeystore != null) signingConfig = signingConfigs.getByName("waka")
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
