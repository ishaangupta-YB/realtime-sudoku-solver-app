import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: android/key.properties (not committed) names the
// keystore. Without it the release build is signed with the debug key, so
// it installs for testing but cannot be published. See the README.
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    // Read as UTF-8, so a password need not be ASCII.
    if (file.exists()) file.reader().use { load(it) }
}
val hasReleaseKey = keyProperties.containsKey("storeFile")

android {
    namespace = "com.ishaangupta.sudoku_ar"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ishaangupta.sudoku_ar"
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
    }

    // The Dart code and OpenCV are built only for the ABIs named by
    // `--target-platform`. Plugins ship small libraries for the others;
    // with them the APK would install on those devices and crash at start.
    val abiOfPlatform = mapOf(
        "android-arm" to "armeabi-v7a",
        "android-arm64" to "arm64-v8a",
        "android-x86" to "x86",
        "android-x64" to "x86_64",
    )
    val builtAbis = (project.findProperty("target-platform") as String?)
        ?.split(",")?.mapNotNull { abiOfPlatform[it.trim()] }.orEmpty()
    if (builtAbis.isNotEmpty()) {
        packaging {
            jniLibs {
                excludes += (abiOfPlatform.values - builtAbis.toSet()).map { "lib/$it/**" }
            }
        }
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = rootProject.file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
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
