import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Key material is supplied by the owner outside Git. Relative paths are
// resolved from frontend/android, regardless of the invoking directory.
val signingProperties = Properties().apply {
    val local = rootProject.file("key.properties")
    if (local.isFile) local.inputStream().use { load(it) }
}

fun signingValue(property: String, environment: String): String? =
    (providers.environmentVariable(environment).orNull
        ?: signingProperties.getProperty(property))?.takeIf { it.isNotBlank() }

val releaseStorePath = signingValue("storeFile", "ASHASATHI_SIGNING_STORE_FILE")
val releaseStorePassword = signingValue("storePassword", "ASHASATHI_SIGNING_STORE_PASSWORD")
val releaseKeyAlias = signingValue("keyAlias", "ASHASATHI_SIGNING_KEY_ALIAS")
val releaseKeyPassword = signingValue("keyPassword", "ASHASATHI_SIGNING_KEY_PASSWORD")
val releaseStore = releaseStorePath?.let { rootProject.file(it) }

val verifyReleaseSigning = tasks.register("verifyReleaseSigning") {
    doLast {
        if (releaseStore?.isFile != true ||
            releaseStorePassword == null || releaseKeyAlias == null || releaseKeyPassword == null) {
            throw GradleException(
                "Android release signing is not configured. Supply your release/upload keystore " +
                "through the ASHASATHI_SIGNING_* environment variables or the ignored " +
                "frontend/android/key.properties file. See docs/QA_AND_RELEASE.md."
            )
        }
        if (releaseStore?.name.equals("debug.keystore", ignoreCase = true) ||
            releaseKeyAlias.equals("androiddebugkey", ignoreCase = true)) {
            throw GradleException("Debug keys are not allowed for Android release signing.")
        }
    }
}

android {
    namespace = "com.ashasathi.frontend"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.ashasathi.frontend"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            storeFile = releaseStore
            storePassword = releaseStorePassword
            keyAlias = releaseKeyAlias
            keyPassword = releaseKeyPassword
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

// Debug builds, IDE sync and check tasks do not require a release keystore.
tasks.matching { it.name == "preReleaseBuild" || it.name == "validateSigningRelease" }
    .configureEach { dependsOn(verifyReleaseSigning) }

flutter {
    source = "../.."
}
