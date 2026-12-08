plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val signingHome = providers.environmentVariable("DISTROBOX_HOST_HOME")
    .orElse(providers.systemProperty("user.home"))
val signingDirectory = file(signingHome.get()).resolve(".local/share/granin-signing")
val releaseKeystore = signingDirectory.resolve("release.p12")
val releasePasswordFile = signingDirectory.resolve("release-password")
val releasePassword = providers.fileContents(layout.file(providers.provider { releasePasswordFile }))
    .asText.orNull?.trim().orEmpty()

android {
    namespace = "dev.granin.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.granin.app"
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
        create("release") {
            storeFile = releaseKeystore
            storeType = "PKCS12"
            storePassword = releasePassword
            keyAlias = "granin-release"
            keyPassword = releasePassword
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
        }
        getByName("profile") {
            applicationIdSuffix = ".debug"
        }
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

val checkReleaseSigning = tasks.register("checkReleaseSigning") {
    val hasPassword = releasePassword.isNotEmpty()
    doLast {
        check(releaseKeystore.isFile && releaseKeystore.canRead() && hasPassword) {
            "Granin release signing is missing. Restore the release key and password to " +
                "$signingDirectory, or run dev/granin signing-init for the first release."
        }
    }
}

tasks.matching { it.name == "validateSigningRelease" }.configureEach {
    dependsOn(checkReleaseSigning)
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
