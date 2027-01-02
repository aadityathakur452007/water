plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

import com.android.build.api.dsl.ApplicationExtension
import java.io.FileInputStream
import java.util.Properties

// Release signing: keystore is owner-provisioned and never committed.
// Without key.properties, falls back to debug keys so release builds work.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

extensions.configure<ApplicationExtension> {
    namespace = "com.shodasha.rider_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.shodasha.rider_app"
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = (keystoreProperties["storeFile"] as String?)?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// lucide_icons_flutter declares variable-weight font families (Lucide100-600,
// ~3.3MB) that no code references — AppIcon uses only the base `Lucide`
// family (tree-shaken to ~8KB). Flutter bundles every declared package font
// and AGP packaging excludes do not apply to Flutter-copied assets, so
// delete the dead weights from the merged-assets output before packaging.
tasks.configureEach {
    val n = name.lowercase()
    if ((n.contains("merge") && n.contains("assets")) || n.contains("flutterassets")) {
        doLast {
            val assetsDir = layout.buildDirectory.dir("intermediates/assets").get().asFile
            if (assetsDir.exists()) {
                assetsDir.walkTopDown()
                    .filter { it.isFile && it.name.startsWith("LucideVariable-") }
                    .forEach { it.delete() }
            }
        }
    }
}

flutter {
    source = "../.."
}
