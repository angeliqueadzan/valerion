import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin
    // plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // Firebase (FCM). Requires android/app/google-services.json at build time.
    id("com.google.gms.google-services")
}

android {
    namespace = "id.valerion.app"
    // Android 16 (API 36) target; minSdk 26 tetap (Blok B).
    compileSdk = 36
    ndkVersion = "30.0.16248370"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Required by flutter_local_notifications (medication reminders).
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "id.valerion.app"
        // Android API 26+ only (AGENTS.md <architecture>).
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true

        // Google Maps API key: local dev reads android/local.properties
        // (gitignored, key `MAPS_API_KEY`); CI/release reads env var
        // MAPS_API_KEY. Empty fallback keeps the build working — map tiles
        // just render gray until a valid key is supplied. Never hardcode
        // the real key here.
        val mapsApiKey: String = try {
            val props = Properties()
            val f = rootProject.file("local.properties")
            if (f.exists()) f.inputStream().use { props.load(it) }
            props.getProperty("MAPS_API_KEY")
                ?: System.getenv("MAPS_API_KEY")
                ?: ""
        } catch (_: Exception) {
            ""
        }
        manifestPlaceholders["MAPS_API_KEY"] = mapsApiKey
    }

    buildTypes {
        release {
            // `flutter run --release` works out of the box with the debug key.
            // Replace with a real signing config before publishing.
            signingConfig = signingConfigs.getByName("debug")
            // R8 removes unused code and shrinks resources. Extra keep rules
            // live in proguard-rules.pro; test a release build on a device
            // (notifications, FCM, FallGuard) after any dependency change.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("org.jetbrains.kotlin:kotlin-stdlib")

    // Firebase Cloud Messaging (BoM keeps the individual artifacts aligned).
    implementation(platform("com.google.firebase:firebase-bom:33.1.2"))
    implementation("com.google.firebase:firebase-messaging")
    // firebase-analytics was removed: nothing in the app logs analytics events
    // and FCM does not need it.

    // FusedLocationProviderClient used directly by FallGuardService.kt for
    // background GPS polling.
    implementation("com.google.android.gms:play-services-location:21.3.0")

    // NotificationCompat / ContextCompat used by FallGuardService.kt.
    implementation("androidx.core:core-ktx:1.13.1")

    // EncryptedSharedPreferences: persists the JWT + API base URL handed down
    // by Dart so a START_STICKY restart (process death) can keep PATCHing
    // background location without waiting for the next startService() call.
    implementation("androidx.security:security-crypto:1.1.0")

    implementation("androidx.multidex:multidex:2.0.1")

    // JVM unit tests (K-06 Dart<->Kotlin fall-detector parity). Test-only:
    // not packaged into the APK. Approved by Izuku 2026-11-16.
    testImplementation("junit:junit:4.13.2")

    // Desugared java.time for flutter_local_notifications' scheduling code.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
