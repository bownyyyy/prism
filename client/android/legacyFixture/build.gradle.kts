plugins {
    id("com.android.application")
    id("kotlin-android")
}

// A throwaway, isolated 1.3-format writer. Build only with
// gradlew -PprismLegacyFixture :legacyFixture:assembleDebug.
val copyLegacySources by tasks.registering(Copy::class) {
    from(rootProject.file("../../android/src/main/java/app/prism/generation/Vault.java"))
    from(rootProject.file("app/src/qa/kotlin/app/prism/generation/LegacyWriter.kt"))
    into(layout.buildDirectory.dir("generated/legacySource/app/prism/generation"))
}

android {
    namespace = "app.prism.generation"
    compileSdk = 36
    defaultConfig {
        applicationId = "app.prism.generation.nativeapp.qa"
        minSdk = 26
        targetSdk = 35
        versionCode = 10300
        versionName = "1.3.0-fixture"
    }
    sourceSets.getByName("main").java.srcDir(layout.buildDirectory.dir("generated/legacySource"))
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
tasks.named("preBuild").configure { dependsOn(copyLegacySources) }
