import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Notificaciones: se activan solo si existe android/app/google-services.json
// (se descarga de Firebase; NO se sube a GitHub). Sin él, la app funciona sin notificaciones.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

// Llave de firma de la app (android/key.properties, NO se sube a GitHub).
// Ver docs/publicar.md. Si no existe, se firma con la llave de depuración.
val llaveProps = Properties().apply {
    val archivo = rootProject.file("key.properties")
    if (archivo.exists()) archivo.inputStream().use { load(it) }
}

android {
    namespace = "com.stxfreight.stx_control_patio"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.stxfreight.stx_control_patio"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (llaveProps.containsKey("storeFile")) {
            create("stx") {
                storeFile = file(llaveProps.getProperty("storeFile"))
                storePassword = llaveProps.getProperty("storePassword")
                keyAlias = llaveProps.getProperty("keyAlias")
                keyPassword = llaveProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (llaveProps.containsKey("storeFile")) {
                signingConfigs.getByName("stx")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}
