pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "rellm-android"

// `:core` is plain Kotlin/JVM (protobuf + gRPC-Web, accounts, parsers, feed models, theme math): it builds and tests
// anywhere without the Android SDK. `:app` is the Jetpack Compose app.
include(":core", ":app")
