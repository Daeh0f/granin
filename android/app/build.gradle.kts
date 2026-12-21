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
val dictationProbe = providers.gradleProperty("target").orNull
    ?.replace('\\', '/')
    ?.endsWith("lib/dev/dictation_probe.dart") == true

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
        manifestPlaceholders["dictationHotkeyEnabled"] = (!dictationProbe).toString()
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Use the build number from pubspec.yaml. Keep the same version code in ABI splits
        // by passing --android-project-arg=force-version-code-ignoring-abi=true to Flutter.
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
            applicationIdSuffix = if (dictationProbe) ".dictationprobe" else ".debug"
        }
        getByName("profile") {
            applicationIdSuffix = ".debug"
        }
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.useLegacyPackaging.set(true)
    }
}

dependencies {
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.30.0")
    testImplementation("junit:junit:4.13.2")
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
