package com.dotrino.songbook

import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

/**
 * The parsers against pages saved from the real sites (not in the repo: they are the sites'
 * pages). `SONGBOOK_PAGES=<folder> ./gradlew :app:testDebugUnitTest` with ugd.html (UG search),
 * ugs.html (UG song), lcd.html (LaCuerda search), lcs.html (LaCuerda song).
 */
class RealPagesTest {
    private val dir = System.getenv("SONGBOOK_PAGES")?.let(::File)
    private fun page(name: String): String? = dir?.resolve(name)?.takeIf { it.exists() }?.readText()

    @Test fun ultimateGuitar() {
        val search = page("ugd.html"); assumeTrue(search != null)
        val hits = Sources.ultimateGuitar.parseSearch(search!!)
        println("UG hits: ${hits.take(3)}")
        assertTrue(hits.isNotEmpty())
        page("ugs.html")?.let { val s = Sources.ultimateGuitar.parseSong(it, "u"); println("UG song: ${s?.title} / ${s?.artist} / ${s?.key}\n${s?.body?.take(200)}"); assertTrue(s!!.body.isNotEmpty()) }
    }

    @Test fun laCuerda() {
        val search = page("lcd.html"); assumeTrue(search != null)
        val hits = Sources.laCuerda.parseSearch(search!!)
        println("LC hits: ${hits.take(3)}")
        assertTrue(hits.isNotEmpty())
        page("lcs.html")?.let { val s = Sources.laCuerda.parseSong(it, "u"); println("LC song: ${s?.title} / ${s?.artist}\n${s?.body?.take(300)}"); assertTrue(s!!.body.isNotEmpty()) }
    }
}
