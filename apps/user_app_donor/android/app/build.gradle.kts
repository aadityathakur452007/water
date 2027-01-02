plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

import com.android.build.api.dsl.ApplicationExtension
import java.io.FileInputStream
import java.util.Properties

// Release signing (Phase 4 §4.2): the real keystore is OWNER-provisioned and
// never committed. Create android/key.properties (gitignored) with:
//   storeFile=<path to .jks>  storePassword=…  keyAlias=…  keyPassword=…
// Without it, release falls back to debug keys so `flutter run --release`
// still works. Signed-release smoke (login→order) is an owner step — R8
// (minify + shrink) can strip reflective calls.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// AGP 9 (newDsl): the bare `android {}` block resolves to the removed
// BaseAppModuleExtension accessor (compile error) — configure the public
// ApplicationExtension instead. Body unchanged.
extensions.configure<ApplicationExtension> {
    namespace = "com.shodasha.shodasha_donor"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.shodasha.shodasha_donor"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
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
