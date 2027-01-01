plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val mhmCoreJniDir = layout.buildDirectory.dir("generated/mhmcoreJniLibs")
val mhmRepoRoot = rootProject.projectDir.parentFile.parentFile
val buildMhmCore by tasks.registering(Exec::class) {
    workingDir = mhmRepoRoot
    commandLine(
        "bash",
        File(rootProject.projectDir.parentFile, "scripts/build_go_core.sh").absolutePath,
        "android",
        mhmCoreJniDir.get().asFile.absolutePath,
    )
    inputs.dir(File(mhmRepoRoot, "minihomemusic/internal"))
    inputs.dir(File(mhmRepoRoot, "minihomemusic/cmd"))
    inputs.dir(File(mhmRepoRoot, "minihomemusic/web/dist"))
    inputs.files(
        File(mhmRepoRoot, "minihomemusic/main.go"),
        File(mhmRepoRoot, "minihomemusic/go.mod"),
        File(mhmRepoRoot, "minihomemusic/go.sum"),
    )
    outputs.dir(mhmCoreJniDir)
}
tasks.named("preBuild") {
    dependsOn(buildMhmCore)
}

android {
    namespace = "com.minihomemusic.client"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.minihomemusic.client"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    sourceSets {
        getByName("main") {
            jniLibs.srcDir(mhmCoreJniDir)
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}
