plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.protobuf)
    alias(libs.plugins.kover) // test coverage: `:core:koverXmlReport`
}


// The API contract is `protos/*.proto` at the repository root -- the same files every other client is generated from.
// Nothing generated is committed here: Gradle runs protoc (the Maven artifact pinned in libs.versions.toml, kept at
// `protos/PROTOC_VERSION`'s version) and compiles the lite Java classes on every build, so a proto change reaches the
// app by rebuilding.
sourceSets {
    main {
        proto { srcDir("../../../protos") }
    }
}

protobuf {
    protoc { artifact = libs.protoc.get().let { "${it.module}:${it.versionConstraint.requiredVersion}" } }
    generateProtoTasks {
        all().configureEach {
            builtins { named("java") { option("lite") } }
        }
    }
}

dependencies {
    api(libs.protobuf.javalite)
    api(libs.coroutines.core)
    api(libs.serialization.json)
    api(libs.okhttp)
    implementation(libs.jsoup)
    implementation(libs.commonmark)
    implementation(libs.commonmark.tables)
    implementation(libs.commonmark.strikethrough)
    implementation(libs.commonmark.autolink)

    testImplementation(kotlin("test"))
    testImplementation(libs.junit)
    testImplementation(libs.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
}

tasks.test { useJUnit() }
