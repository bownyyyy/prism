pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "8.11.1" apply false
    id("org.jetbrains.kotlin.android") version "2.2.20" apply false
}

include(":app")
if (providers.gradleProperty("prismLegacyFixture").isPresent) include(":legacyFixture")

// Android Gradle Plugin computes unit-test paths relative to the plugin
// project. Windows cannot relativize the SDK's D: cache against an E: build.
// Keep the cache read-only and test the same sources, including plugin tests.
rootProject.children.forEach { plugin ->
    val source = plugin.projectDir
    if (source.toPath().root != rootDir.toPath().root) {
        val mirror = rootDir.resolve(".gradle/plugin-sources/${source.parentFile.name}/android")
        val inputs = source.walkTopDown()
            .onEnter { it.name !in setOf("build", ".gradle", ".cxx") }
            .filter { it.isFile }
            .associateBy { it.relativeTo(source) }
        mirror.walkBottomUp().filter { it.isFile && it.relativeTo(mirror) !in inputs }.forEach { it.delete() }
        inputs.forEach { (path, file) ->
            val target = mirror.resolve(path)
            if (!target.exists() || java.nio.file.Files.mismatch(file.toPath(), target.toPath()) >= 0) {
                file.copyTo(target, overwrite = true)
            }
        }
        plugin.projectDir = mirror
    }
}
