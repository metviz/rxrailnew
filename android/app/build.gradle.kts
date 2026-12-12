import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing lives outside the repository (this repo is public).
// Point RXRAIL_KEY_PROPERTIES at a key.properties file, or keep one at
// ~/.rxrail-signing/key.properties. Without it, release builds fall back to
// the debug key so contributors can still build; such builds must not be published.
val keyPropertiesFile = file(
    System.getenv("RXRAIL_KEY_PROPERTIES")
        ?: "${System.getProperty("user.home")}/.rxrail-signing/key.properties"
)
val keyProperties = Properties().apply {
    if (keyPropertiesFile.exists()) keyPropertiesFile.inputStream().use { load(it) }
}
val hasReleaseKey = keyPropertiesFile.exists()

android {
    aaptOptions {
        noCompress += "mp3"
    }

    namespace = "com.rxrail.app"
    compileSdk = 36
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        applicationId = "com.rxrail.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        getByName("release") {
            if (hasReleaseKey) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                logger.warn("WARNING: no release key at $keyPropertiesFile; signing release with the DEBUG key. Do not publish this build.")
                signingConfig = signingConfigs.getByName("debug")
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    // ✅ Foreground service receiver patch (final AGP 8.7 compatible)
    applicationVariants.all {
        outputs.forEach {
            it.processManifestProvider.configure {
                doLast {
                    // Access merged manifest directory
                    val manifestDir = outputs.files.firstOrNull()
                    val manifestFile = manifestDir?.resolve("AndroidManifest.xml")

                    if (manifestFile != null && manifestFile.exists()) {
                        var content = manifestFile.readText()

                        if (content.contains("com.pravera.flutter_foreground_task.receiver")) {
                            println("🔧 Fixing ForegroundTask receivers in merged manifest...")

                            content = content
                                .replace(
                                    "<receiver android:name=\"com.pravera.flutter_foreground_task.receiver.ForegroundServiceReceiver\"",
                                    "<receiver android:name=\"com.pravera.flutter_foreground_task.receiver.ForegroundServiceReceiver\" android:exported=\"false\""
                                )
                                .replace(
                                    "<receiver android:name=\"com.pravera.flutter_foreground_task.receiver.RestartReceiver\"",
                                    "<receiver android:name=\"com.pravera.flutter_foreground_task.receiver.RestartReceiver\" android:exported=\"false\""
                                )

                            manifestFile.writeText(content)
                        }
                    }
                }
            }
        }
    }

}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
