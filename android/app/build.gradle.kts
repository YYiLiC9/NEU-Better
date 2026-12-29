import java.io.File
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

val releaseStoreFile = keystoreProperties.getProperty("storeFile")?.let { path ->
    val candidate = File(path)
    if (candidate.isAbsolute) candidate else rootProject.file(path)
}

val releaseSigningReady =
    releaseStoreFile?.isFile == true &&
        !keystoreProperties.getProperty("storePassword").isNullOrBlank() &&
        !keystoreProperties.getProperty("keyAlias").isNullOrBlank() &&
        !keystoreProperties.getProperty("keyPassword").isNullOrBlank()

// CI 出包时通过 ORG_GRADLE_PROJECT_requireReleaseSigning=true 强制要求正式密钥。
val requireReleaseSigning = project.hasProperty("requireReleaseSigning")

android {
    namespace = "com.neubetterpro.neu_better_pro"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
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
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseSigningReady) {
            create("release") {
                storeFile = releaseStoreFile
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (releaseSigningReady) {
                signingConfigs.getByName("release")
            } else if (requireReleaseSigning) {
                throw GradleException(
                    "缺少正式签名配置：请在 android/key.properties 中填写 storeFile/storePassword/" +
                        "keyAlias/keyPassword（模板见 android/key.properties.example）。",
                )
            } else {
                logger.warn(
                    "未配置正式签名（android/key.properties），release 包将临时使用调试密钥，" +
                        "不能用于分发。",
                )
                signingConfigs.getByName("debug")
            }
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