import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing (README → „Podpis wydania"). key.properties is gitignored and written by the author
// only; the keystore lives outside every project tree (release_keystore_dir in
// friendsheet-agents/.claude/rules/project-config.md).
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        keystorePropertiesFile.inputStream().use { load(it) }
    }
}

android {
    // Application ID (ISSUE-002 D1, the author's decision 2026-12-15) — never change it: Android would treat
    // the app as a different one, Google Play keeps the ID forever, and the new install would not see the
    // phone's data. It must differ from the first version, com.friendsheet.app.
    namespace = "com.friendsheet.journal"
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
        applicationId = "com.friendsheet.journal"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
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
            // Never the debug key: a phone holding real data only ever gets builds from Google Play, and a
            // build signed differently cannot update it — the next update would need an uninstall, and an
            // uninstall deletes the data.
            signingConfig = signingConfigs.findByName("release")
        }
    }
}

// Fail loudly instead of producing an unsigned or debug-signed release build.
gradle.taskGraph.whenReady {
    val releaseRequested = allTasks.any { it.project == project && it.name.contains("Release") }
    if (releaseRequested && !keystorePropertiesFile.exists()) {
        throw GradleException(
            "Missing android/key.properties — release builds of Friendsheet must be signed with the " +
                "author's upload key (README → „Podpis wydania\"). Debug signing is never used for release."
        )
    }
}

flutter {
    source = "../.."
}

dependencies {
    // The background backup (ISSUE-006, as Grobing's ISSUE-010): Jetpack WorkManager directly, no Flutter plugin — the
    // worker starts its own headless engine with the backup's channels. 2.11.x needs minSdk 23 (ours is
    // flutter.minSdkVersion). Adds WAKE_LOCK, ACCESS_NETWORK_STATE, RECEIVE_BOOT_COMPLETED and FOREGROUND_SERVICE to the
    // merged manifest — never INTERNET (PROJECT_BRIEF §Security).
    implementation("androidx.work:work-runtime:2.11.2")
    // The list in the birthdays' widget (ISSUE-021), one way on every Android version. No permission, no network.
    implementation("androidx.core:core-remoteviews:1.1.0")
    // `gradlew :app:testDebugUnitTest` — the widget's rules (src/test/).
    testImplementation("junit:junit:4.13.2")
}
