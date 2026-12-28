import com.android.build.gradle.internal.api.ApkVariantOutputImpl
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Load upload-keystore credentials from android/key.properties if it exists.
// That file holds signing secrets and must never be committed (see .gitignore).
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

val repoRootDir = rootProject.file("../..").canonicalFile
val whisperCppSourceDir = repoRootDir.resolve("third_party/whisper.cpp")
val whisperReproducibleCompileFlags =
    listOf(
        "-ffile-prefix-map=${whisperCppSourceDir.absolutePath}=third_party/whisper.cpp",
        "-ffile-prefix-map=${repoRootDir.absolutePath}=.",
        "-no-canonical-prefixes",
    ).joinToString(" ")

android {
    namespace = "co.rorystandley.notes_app"
    // flutter_secure_storage requires compiling against Android SDK 37; Flutter's
    // default compileSdkVersion (36) trips :app:checkReleaseAarMetadata. Compiling
    // against a higher SDK is backward compatible and does not change minSdk or
    // targetSdk (runtime behaviour), so the app's supported devices are unchanged.
    // SDK 37 ships as platform "android-37.0"; name the minor version so Gradle
    // finds it after auto-installing it (a bare 37 looks for "android-37").
    compileSdk {
        version = release(37) {
            minorApiLevel = 0
        }
    }
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // --- Reproducible builds (ROADMAP #1) ---------------------------------------
    // Drop the Play "dependency metadata" block from the APK and AAB. AGP otherwise
    // embeds a blob describing the dependency tree, encrypted to a Google public key.
    // That blob is non-deterministic (fresh bytes every build) and would by itself
    // defeat any bit-for-bit comparison, so it is the first thing F-Droid's
    // reproducible-build verification requires turned off. It also leaks the full
    // dependency graph, which we have no reason to ship. See
    // RELEASE.md → "Reproducible / verifiable builds".
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }

    // Two store flavors. `play` is the Google Play build and is the only
    // flavor that depends on the Play Age Signals library. `fdroid` is the
    // F-Droid / GitHub APK build and stays free of Google Play libraries.
    // Same applicationId on both so the installed package stays
    // co.rorystandley.rune.
    flavorDimensions += "store"
    productFlavors {
        create("play") {
            dimension = "store"
        }
        create("fdroid") {
            dimension = "store"
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "co.rorystandley.rune"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        externalNativeBuild {
            cmake {
                cppFlags.add("-std=c++17")
                arguments.addAll(
                    listOf(
                        "-DWHISPER_CPP_SOURCE_DIR=${whisperCppSourceDir.absolutePath}",
                        "-DANDROID_STL=c++_shared",
                        "-DCMAKE_C_FLAGS=$whisperReproducibleCompileFlags",
                        "-DCMAKE_CXX_FLAGS=$whisperReproducibleCompileFlags",
                        "-DCMAKE_SHARED_LINKER_FLAGS=-Wl,--build-id=none",
                    ),
                )
            }
        }

        // Gradle rejects abiFilters alongside ABI splits, so leave them to the
        // Flutter plugin when building with --split-per-abi (F-Droid).
        if (!project.hasProperty("split-per-abi")) {
            ndk {
                abiFilters.addAll(listOf("arm64-v8a", "armeabi-v7a", "x86_64"))
            }
        }
    }

    signingConfigs {
        create("release") {
            val storeFilePath = keystoreProperties["storeFile"] as String?
            if (storeFilePath != null) {
                storeFile = file(storeFilePath)
                storePassword = keystoreProperties["storePassword"] as String?
                keyAlias = keystoreProperties["keyAlias"] as String?
                keyPassword = keystoreProperties["keyPassword"] as String?
            }
        }
    }

    buildTypes {
        release {
            // R8 / code shrinking is intentionally left OFF. R8's output is not
            // guaranteed byte-stable across toolchain versions, which would put the
            // reproducible-build goal at risk; the app is small and ships no Java/Kotlin
            // hot paths, so there is little to gain. If shrinking is enabled later it
            // must be re-verified against the double-build check (see RELEASE.md).
            isMinifyEnabled = false
            isShrinkResources = false
            // The F-Droid recipe uncomments this (sed 's|//f ||') to enable R8 and
            // remove Flutter's unused Play Core classes. F-Droid builds and signs
            // these APKs from source, so the reproducibility check does not apply.
            //f isMinifyEnabled = true
            // Uses the upload keystore when android/key.properties exists; otherwise
            // falls back to debug signing so `flutter run --release` still works locally.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("../../../native/whisper/CMakeLists.txt")
        }
    }
}

// F-Droid selects the appropriate ABI using base versionCode * 10 + ABI code.
// Universal APKs and app bundles have no ABI filter and keep the base code.
val abiCodes = mapOf("armeabi-v7a" to 1, "arm64-v8a" to 2, "x86_64" to 3)
android.applicationVariants.configureEach {
    val variant = this
    variant.outputs.forEach { output ->
        val abiVersionCode = abiCodes[output.filters.find { it.filterType == "ABI" }?.identifier]
        if (abiVersionCode != null) {
            (output as ApkVariantOutputImpl).versionCodeOverride =
                variant.versionCode * 10 + abiVersionCode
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
    // Official Play Age Signals artifact (Google Maven, current stable 0.0.6).
    // Flavor-scoped so the fdroid variant never resolves this library or its
    // com.google.android.play transitive classes.
    "playImplementation"("com.google.android.play:age-signals:0.0.6")
}
