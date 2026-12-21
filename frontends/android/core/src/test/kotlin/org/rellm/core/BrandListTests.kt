package org.rellm.core

import java.io.File
import java.util.Properties
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * `docs/branding/brands.txt` -- every brand's server host, which each app declares as a place its sign-in form's saved logins may come from
 * (`asset_statements`, see `app/build.gradle.kts`) -- against the brands this app ships (`brands/<brand>/brand.properties`). The iOS app's
 * `BrandConfigurationTests` checks the same file against `Brands/<brand>/brand.xcconfig`.
 */
class BrandListTests {
    private val androidRoot = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "brands").isDirectory }
    private val list: Map<String, String> = File(androidRoot, "../../docs/branding/brands.txt").readLines()
        .map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }
        .associate { line -> line.split(Regex("\\s+")).let { assertEquals(2, it.size, "brands.txt: '$line'"); it[0] to it[1] } }

    private fun serverHost(brand: String): String =
        Properties().apply { File(androidRoot, "brands/$brand/brand.properties").inputStream().use { load(it) } }.getProperty("serverHost").trim()

    @Test fun everyShippedBrandIsListedWithItsOwnHost() {
        val brands = File(androidRoot, "brands").listFiles { f -> File(f, "brand.properties").isFile }!!.map { it.name }.sorted()
        assertTrue(brands.isNotEmpty())
        for (brand in brands) assertEquals(serverHost(brand), list[brand], "docs/branding/brands.txt has no (or a different) host for '$brand'")
    }

    @Test fun everyListedBrandIsShipped() {
        for (brand in list.keys) assertTrue(File(androidRoot, "brands/$brand/brand.properties").isFile, "brands.txt lists '$brand', which has no brands/$brand")
    }

    @Test fun hostsAreBareAndDistinct() {
        for ((brand, host) in list) assertTrue(Regex("^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$").matches(host) && '.' in host && ".." !in host, "$brand: '$host'")
        assertEquals(list.size, list.values.toSet().size, "two brands share a host")
    }
}
