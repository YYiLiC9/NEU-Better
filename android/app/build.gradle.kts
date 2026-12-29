plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.neubetterpro.neu_better_pro"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.neubetterpro.neu_better_pro"
        // 传 -PbranchTag=xxx 时生成独立包名与应用名后缀，使分支测试包可与其它包并存。
        val branchTag = ((project.findProperty("branchTag") as String?)
            ?: System.getProperty("branchTag")).orEmpty().trim()
        val branchSuffix = branchTag.lowercase()
            .replace(Regex("[^a-z0-9_]"), "_")
            .trim('_')
        val customAppLabel = ((project.findProperty("appLabel") as String?)
            ?: System.getProperty("appLabel"))?.trim().orEmpty()
        manifestPlaceholders["appLabel"] = if (customAppLabel.isNotEmpty()) {
            customAppLabel
        } else if (branchTag.isNotEmpty()) {
            "NEU Better [$branchTag]"
        } else {
            "NEU Better"
        }
        if (branchSuffix.isNotEmpty()) {
            applicationIdSuffix = ".b_$branchSuffix"
        }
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

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
