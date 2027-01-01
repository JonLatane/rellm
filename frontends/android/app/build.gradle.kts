import java.awt.RenderingHints
import java.awt.image.BufferedImage
import java.util.Properties
import javax.imageio.ImageIO

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kover) // test coverage: `:app:koverXmlReportDebug`
}

// ---- White-labeling ------------------------------------------------------------------------------------------------
// One codebase, one app per brand: `./gradlew :app:assembleDebug -Pbrand=bullcity`. A brand is a folder in `brands/` with a
// `brand.properties` (name, application ID, server host, version name) and its icon (symlinks into docs/branding/).
val brandName = (findProperty("brand") as String?) ?: System.getenv("ANDROID_BRAND") ?: "rellm"
val brandDir = rootProject.file("brands/$brandName")
require(brandDir.resolve("brand.properties").isFile) {
    "Unknown brand '$brandName': there is no brands/$brandName/brand.properties. Known brands: " +
        rootProject.file("brands").listFiles { f -> f.resolve("brand.properties").isFile }!!.map { it.name }.sorted()
}
val brand = Properties().apply { brandDir.resolve("brand.properties").inputStream().use { load(it) } }
fun brandValue(key: String): String = brand.getProperty(key)?.trim()?.takeIf { it.isNotEmpty() } ?: error("brands/$brandName/brand.properties has no '$key'")

// Push notifications (Firebase Cloud Messaging) need this brand's Firebase app: its project ID, app ID, (public) API key and sender ID, from
// the Firebase console's "Your apps" card (the values of a google-services.json). They identify the app, they aren't secrets -- every APK
// carries them -- so they live in brand.properties; the FIREBASE_* environment variables override them (a fork's own project). Any of the
// four missing and the build has no push: everything else works the same (see README.md, "Push notifications").
fun firebaseValue(key: String, env: String): String = (System.getenv(env)?.trim()?.takeIf { it.isNotEmpty() } ?: brand.getProperty(key)?.trim() ?: "")
val firebaseProjectId = firebaseValue("firebaseProjectId", "FIREBASE_PROJECT_ID")
val firebaseAppId = firebaseValue("firebaseAppId", "FIREBASE_APP_ID")
val firebaseApiKey = firebaseValue("firebaseApiKey", "FIREBASE_API_KEY")
val firebaseSenderId = firebaseValue("firebaseSenderId", "FIREBASE_SENDER_ID")
listOf(firebaseProjectId, firebaseAppId, firebaseApiKey, firebaseSenderId).forEach { v ->
    require(Regex("^[A-Za-z0-9:_.\\-]*$").matches(v)) { "A Firebase value for brand '$brandName' has characters that don't belong in one" }
}

val brandApplicationId = brandValue("applicationId")
val brandServerHost = brandValue("serverHost")
require(Regex("^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)+$").matches(brandApplicationId)) { "applicationId '$brandApplicationId' is not a valid Android application ID" }
require(Regex("^[A-Za-z0-9.-]+(:[0-9]+)?$").matches(brandServerHost) && '.' in brandServerHost) { "serverHost '$brandServerHost' must be a bare host like rellm.org" }

// Every brand's server host (docs/branding/brands.txt: `<brand> <host>` lines), this brand's own first. The app declares them all as
// places its sign-in form's saved logins may come from (`asset_statements` in the manifest), so a password manager offers a login saved
// for any of our servers in any brand's app. Each server's /.well-known/assetlinks.json must name every brand's app in turn
// (ANDROID_APP_LINKS: the same list everywhere). A server typed into the form that isn't listed can't be matched.
val brandListFile = rootProject.file("../../docs/branding/brands.txt")
val loginHosts: List<String> = run {
    val listed = if (brandListFile.isFile) {
        brandListFile.readLines().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }.map { line ->
            val parts = line.split(Regex("\\s+"))
            require(parts.size == 2 && Regex("^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$").matches(parts[1]) && '.' in parts[1] && ".." !in parts[1]) {
                "docs/branding/brands.txt: '$line' must be '<brand> <bare host>'"
            }
            parts[1]
        }
    } else emptyList()
    (listOf(brandServerHost.substringBefore(':')) + listed).distinct()
}

// The version code must grow with every upload to Google Play; CI passes the workflow run number.
val brandVersionCode = ((findProperty("versionCode") as String?) ?: System.getenv("ANDROID_VERSION_CODE"))?.toIntOrNull() ?: 1

// ---- Launcher icon, generated from the brand's artwork --------------------------------------------------------------
val generatedRes = layout.buildDirectory.dir("generated/brand/res")

val generateBrandResources by tasks.registering {
    val icon = brandDir.resolve("icon.png")
    val rounded = brandDir.resolve("icon-rounded.png")
    val logo = brandDir.resolve("logo.png")
    inputs.files(icon, rounded).withPropertyName("artwork")
    inputs.files(logo).optional().withPropertyName("logo")
    inputs.property("brand", brandName)
    inputs.property("loginHosts", loginHosts)
    outputs.dir(generatedRes)
    doLast {
        System.setProperty("java.awt.headless", "true")
        val out = generatedRes.get().asFile
        out.deleteRecursively()
        fun scaled(source: BufferedImage, size: Int): BufferedImage {
            val image = BufferedImage(size, size, BufferedImage.TYPE_INT_ARGB)
            val g = image.createGraphics()
            g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC)
            g.setRenderingHint(RenderingHints.KEY_RENDERING, RenderingHints.VALUE_RENDER_QUALITY)
            g.drawImage(source, 0, 0, size, size, null)
            g.dispose()
            return image
        }
        fun write(image: BufferedImage, path: String) {
            val file = File(out, path)
            file.parentFile.mkdirs()
            ImageIO.write(image, "png", file)
        }
        val square = ImageIO.read(icon)
        val round = ImageIO.read(rounded)
        // Pre-Oreo launchers (and the Play listing) take the artwork as is: the pre-rounded one.
        mapOf("mdpi" to 48, "hdpi" to 72, "xhdpi" to 96, "xxhdpi" to 144, "xxxhdpi" to 192).forEach { (density, size) ->
            write(scaled(round, size), "mipmap-$density/ic_launcher.png")
        }
        // Adaptive icon (Android 8+): the launcher masks it to its own shape, so the artwork sits inside the safe zone (the middle
        // 66%) over a flat color taken from the artwork's own edge, and the mask can't cut anything off.
        write(scaled(square, 432), "drawable-nodpi/ic_launcher_art.png")
        val edge = square.getRGB(square.width / 2, 2) and 0xFFFFFF
        File(out, "values").mkdirs()
        File(out, "values/brand_colors.xml").writeText(
            "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<resources>\n    <color name=\"ic_launcher_background\">#%06X</color>\n</resources>\n".format(edge),
        )
        // The hosts whose saved logins the sign-in form may be filled with (see `loginHosts`), as Android's `asset_statements` JSON.
        // The backslashes are meant: this is a string *resource*, where aapt reads `\"` as a double quote (as the Digital Asset Links
        // documentation's own example does), so the app sees valid JSON. Unescaped quotes would be stripped from it.
        val statements = loginHosts.joinToString(",") {
            """{\"relation\":[\"delegate_permission/common.get_login_creds\"],\"target\":{\"namespace\":\"web\",\"site\":\"https://$it\"}}"""
        }
        File(out, "values/asset_statements.xml").writeText(
            "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<resources>\n    <string name=\"asset_statements\" translatable=\"false\">[$statements]</string>\n</resources>\n",
        )
        File(out, "mipmap-anydpi-v26").mkdirs()
        File(out, "mipmap-anydpi-v26/ic_launcher.xml").writeText(
            """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground>
        <inset android:drawable="@drawable/ic_launcher_art" android:inset="19%" />
    </foreground>
    <monochrome>
        <inset android:drawable="@drawable/ic_launcher_art" android:inset="19%" />
    </monochrome>
</adaptive-icon>
""",
        )
        // The splash/launch image: the brand's logo when it has one (Rellm's emblem), else its icon.
        write(scaled(if (logo.isFile) ImageIO.read(logo) else square, 512), "drawable-nodpi/brand_logo.png")
        // Android 12+ shows the app icon on the splash screen; the same art, with the safe-zone padding it needs.
        write(scaled(square, 432), "drawable-nodpi/splash_icon.png")
    }
}

android {
    namespace = "org.rellm.app"
    compileSdk = 36

    defaultConfig {
        applicationId = brandApplicationId
        minSdk = 26
        targetSdk = 36
        versionCode = brandVersionCode
        versionName = brandValue("versionName")
        resValue("string", "app_name", brandValue("appName"))
        // The OAuth redirect (Mastodon sign-in) is `<application ID>:/oauth/mastodon`, so each brand has its own scheme.
        manifestPlaceholders["oauthScheme"] = brandApplicationId
        manifestPlaceholders["serverHost"] = brandServerHost
        buildConfigField("String", "SERVER_HOST", "\"$brandServerHost\"")
        buildConfigField("String", "BRAND", "\"$brandName\"")
        // The hosts the sign-in form's saved logins can come from (`asset_statements`): the form is offered for filling only for these.
        buildConfigField("String", "LOGIN_HOSTS", "\"${loginHosts.joinToString(",")}\"")
        buildConfigField("String", "FIREBASE_PROJECT_ID", "\"$firebaseProjectId\"")
        buildConfigField("String", "FIREBASE_APP_ID", "\"$firebaseAppId\"")
        buildConfigField("String", "FIREBASE_API_KEY", "\"$firebaseApiKey\"")
        buildConfigField("String", "FIREBASE_SENDER_ID", "\"$firebaseSenderId\"")
        buildConfigField("String", "APP_NAME", "\"${brandValue("appName")}\"")
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    // Release signing comes from the environment (CI writes the upload keystore from a secret); without it the release build is
    // unsigned, which is fine for checking that it builds.
    val keystoreFile = System.getenv("ANDROID_KEYSTORE_FILE")?.takeIf { it.isNotBlank() }?.let { file(it) }
    signingConfigs {
        if (keystoreFile != null && keystoreFile.isFile) {
            create("upload") {
                storeFile = keystoreFile
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                // keytool's default PKCS12 keystores use one password for the store and its keys: no separate key password means that one.
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")?.takeIf { it.isNotEmpty() } ?: System.getenv("ANDROID_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfigs.findByName("upload")?.let { signingConfig = it }
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets["main"].res.srcDir(files(generatedRes).builtBy(generateBrandResources))

    // The upload to Google Play wants the native debug symbols and a mapping file; bundles split by language/density/ABI.
    bundle {
        language { enableSplit = false }
    }

    packaging {
        resources.excludes += setOf("/META-INF/{AL2.0,LGPL2.1}", "META-INF/DEPENDENCIES", "META-INF/INDEX.LIST")
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all { it.maxHeapSize = "3g" }
        }
    }

    lint {
        abortOnError = true
        checkReleaseBuilds = true
        warningsAsErrors = false
        // Dependencies are pinned and updated deliberately; lint is not the place that tells us about newer versions.
        disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion", "UnsafeOptInUsageError")
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        freeCompilerArgs.addAll("-opt-in=androidx.compose.material3.ExperimentalMaterial3Api", "-opt-in=androidx.compose.foundation.ExperimentalFoundationApi", "-opt-in=androidx.compose.foundation.layout.ExperimentalLayoutApi", "-opt-in=androidx.media3.common.util.UnstableApi")
    }
}

tasks.named("preBuild") { dependsOn(generateBrandResources) }

dependencies {
    implementation(project(":core"))
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.graphics)
    implementation(libs.compose.ui.tooling.preview)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.compose.material.icons)
    debugImplementation(libs.compose.ui.tooling)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.browser)
    implementation(libs.androidx.webkit)
    implementation(libs.coroutines.android)
    implementation(libs.coil.compose)
    implementation(libs.coil.okhttp)
    implementation(libs.coil.svg)
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.exoplayer.hls)
    implementation(libs.media3.session)
    implementation(libs.media3.ui)
    implementation(libs.media3.datasource.okhttp)
    // (Firebase brings an older Fragment than the Activity Result API needs; lint refuses that, so the newer one is named.)
    implementation(libs.androidx.fragment)
    implementation(platform(libs.firebase.bom))
    implementation(libs.firebase.messaging)

    testImplementation(libs.junit)
    // The UI tests run the real app on the JVM (Robolectric): no emulator.
    testImplementation(platform(libs.compose.bom))
    testImplementation(libs.compose.ui.test.junit4)
    testImplementation(libs.robolectric)
    testImplementation(libs.coil.test)
}
