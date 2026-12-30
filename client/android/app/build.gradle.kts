plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

// The QA writer compiles the original read-only 1.3 Vault.java. It is
// deliberately unavailable to the production source set.
val legacyWriter by tasks.registering(Copy::class) {
    from(rootProject.file("../../android/src/main/java/app/prism/generation/Vault.java"))
    into(layout.buildDirectory.dir("generated/legacyWriter/app/prism/generation"))
}

android {
    namespace = "app.prism.next.prism_client"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { buildConfig = true }
    androidResources { noCompress += "ttf" }
    sourceSets.maybeCreate("qa").java.srcDir(layout.buildDirectory.dir("generated/legacyWriter"))
    defaultConfig {
        applicationId = "app.prism.generation.nativeapp"
        minSdk = 26
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk { abiFilters += setOf("arm64-v8a", "armeabi-v7a", "x86_64") }
    }
    flavorDimensions += "environment"
    productFlavors {
        create("prod") {
            dimension = "environment"
            // Production is signed outside Gradle so private material is
            // never included in arguments, build scans or daemon logs.
        }
        create("qa") {
            dimension = "environment"
            applicationIdSuffix = ".qa"
            versionNameSuffix = "-qa"
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

tasks.matching { it.name.startsWith("preQa") && it.name.endsWith("Build") }.configureEach {
    dependsOn(legacyWriter)
}

kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    implementation("androidx.core:core:1.15.0")
    implementation("androidx.work:work-runtime:2.10.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    testImplementation("org.xerial:sqlite-jdbc:3.47.2.0")
    testRuntimeOnly("org.slf4j:slf4j-nop:1.7.36")
}

flutter { source = "../.." }
