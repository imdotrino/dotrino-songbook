package com.dotrino.songbook

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.net.URLEncoder

/**
 * Searching songs on other sites and turning their page into chord text. The same sites and
 * rules as the PWA's src/lib/sources.js. On the phone there is no extension: the app downloads
 * the page itself, straight from the site, without going through Dotrino. There is no DOM
 * either, so the pages are read with patterns over the HTML.
 */
data class Hit(val source: String, val title: String, val artist: String, val url: String, val detail: String = "")
data class Fetched(val title: String, val artist: String, val body: String, val key: String?, val url: String)

class Source(
    val id: String,
    val name: String,
    /** The site and its subdomains (Ultimate Guitar sends to es., de., …). */
    val domains: List<String>,
    val searchUrl: (String) -> String,
    val parseSearch: (String) -> List<Hit>,
    val parseSong: (String, String) -> Fetched?,
)

object Html {
    private val NAMED = mapOf(
        "amp" to "&", "lt" to "<", "gt" to ">", "quot" to "\"", "apos" to "'", "nbsp" to "\u00A0",
        "aacute" to "á", "eacute" to "é", "iacute" to "í", "oacute" to "ó", "uacute" to "ú",
        "Aacute" to "Á", "Eacute" to "É", "Iacute" to "Í", "Oacute" to "Ó", "Uacute" to "Ú",
        "ntilde" to "ñ", "Ntilde" to "Ñ", "uuml" to "ü", "Uuml" to "Ü", "ccedil" to "ç", "Ccedil" to "Ç",
        "atilde" to "ã", "otilde" to "õ", "Atilde" to "Ã", "Otilde" to "Õ", "acirc" to "â", "ecirc" to "ê", "ocirc" to "ô",
        "agrave" to "à", "egrave" to "è", "ograve" to "ò", "iexcl" to "¡", "iquest" to "¿", "hellip" to "…",
        "ndash" to "–", "mdash" to "—", "lsquo" to "‘", "rsquo" to "’", "ldquo" to "“", "rdquo" to "”", "laquo" to "«", "raquo" to "»",
    )
    private val ENTITY = Regex("&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);")

    fun decode(s: String): String = ENTITY.replace(s) { m ->
        val e = m.groupValues[1]
        when {
            e.startsWith("#x") || e.startsWith("#X") -> e.substring(2).toIntOrNull(16)?.let { String(Character.toChars(it)) } ?: m.value
            e.startsWith("#") -> e.substring(1).toIntOrNull()?.let { String(Character.toChars(it)) } ?: m.value
            else -> NAMED[e] ?: m.value
        }
    }

    private val TAG = Regex("<[^>]*>")
    private val BR = Regex("<br[$WS]*/?>", RegexOption.IGNORE_CASE)

    /** The text of a piece of HTML, the way `textContent` gives it (and <br> as a line break). */
    fun text(html: String): String = decode(TAG.replace(BR.replace(html, "\n"), ""))

    /** The inner HTML of the first element whose opening tag matches [open] (same tag name, nesting counted). */
    fun inner(html: String, open: Regex, from: Int = 0): Pair<String, Int>? {
        val m = open.find(html, from) ?: return null
        val tag = Regex("^<([a-zA-Z0-9]+)").find(m.value)?.groupValues?.get(1)?.lowercase() ?: return null
        val tags = Regex("<(/?)$tag\\b[^>]*>", RegexOption.IGNORE_CASE)
        var depth = 1
        var p = m.range.last + 1
        while (true) {
            val t = tags.find(html, p) ?: return html.substring(m.range.last + 1) to html.length
            if (t.groupValues[1] == "/") depth-- else if (!t.value.endsWith("/>")) depth++
            if (depth == 0) return html.substring(m.range.last + 1, t.range.first) to t.range.last + 1
            p = t.range.last + 1
        }
    }

    fun attr(tag: String, name: String): String? =
        Regex("\\b$name[$WS]*=[$WS]*(\"([^\"]*)\"|'([^']*)')", RegexOption.IGNORE_CASE).find(tag)?.let { m ->
            decode(m.groupValues[2].ifEmpty { m.groupValues[3] })
        }

    /** The text of the first element matching one of [opens], trimmed; "" if none. */
    fun firstText(html: String, vararg opens: Regex): String {
        for (o in opens) inner(html, o)?.let { return Chords.jsTrim(text(it.first)) }
        return ""
    }

    fun openTag(name: String, attrPattern: String = "") = Regex("<$name\\b[^>]*$attrPattern[^>]*>", RegexOption.IGNORE_CASE)

    /** `id=x`, with or without quotes (LaCuerda writes `id=s_main`). */
    fun id(value: String) = "\\bid=[\"']?$value(?=[\"'$WS>/])"

    /** A class among the element's classes, with or without quotes. */
    fun cls(value: String) = "\\bclass=[\"']?[^\"'>]*\\b$value\\b"
}

object Sources {
    private val json = Json { ignoreUnknownKeys = true }

    private fun str(e: JsonElement?): String = (e as? JsonPrimitive)?.content ?: ""
    private fun obj(e: JsonElement?): JsonObject? = e as? JsonObject
    private fun path(e: JsonElement?, vararg keys: String): JsonElement? = keys.fold(e) { acc, k -> obj(acc)?.get(k) }
    private fun enc(q: String) = URLEncoder.encode(q, "UTF-8").replace("+", "%20")

    /** Ultimate Guitar puts all the page's data in a JSON inside `.js-store`. */
    private fun ugStore(html: String): JsonElement? {
        val tag = Regex("<[a-z]+\\b[^>]*class=\"[^\"]*\\bjs-store\\b[^\"]*\"[^>]*>", RegexOption.IGNORE_CASE).find(html)?.value ?: return null
        val raw = Html.attr(tag, "data-content") ?: return null
        return try { json.parseToJsonElement(raw) } catch (e: Exception) { null }
    }

    private fun preText(innerHtml: String): String =
        Chords.jsTrim(SongText.normalize(Html.text(innerHtml)).replace(Regex("\\n{3,}"), "\n\n"))

    private fun fmt1(d: Double) = String.format(java.util.Locale.US, "%.1f", d)

    val ultimateGuitar = Source(
        "ug", "Ultimate Guitar", listOf("ultimate-guitar.com"),
        { q -> "https://www.ultimate-guitar.com/search.php?search_type=title&value=${enc(q)}" },
        { html ->
            val results = path(ugStore(html), "store", "page", "data", "results") as? JsonArray ?: JsonArray(emptyList())
            results.mapNotNull { r ->
                val o = obj(r) ?: return@mapNotNull null
                val type = str(o["type"])
                val url = str(o["tab_url"])
                if (!Regex("chords", RegexOption.IGNORE_CASE).containsMatchIn(type) || !url.contains("/tab/")) return@mapNotNull null
                val version = str(o["version"]).takeIf { it.isNotEmpty() && it != "0" }?.let { "v$it" } ?: ""
                val rating = str(o["rating"]).toDoubleOrNull()?.takeIf { it != 0.0 }?.let { fmt1(it) + " ★" } ?: ""
                val votes = str(o["votes"]).takeIf { it.isNotEmpty() && it != "0" } ?: ""
                Hit("ug", str(o["song_name"]), str(o["artist_name"]), url, listOf(type, version, rating, votes).filter { it.isNotEmpty() }.joinToString(" · "))
            }
        },
        { html, url ->
            val data = path(ugStore(html), "store", "page", "data")
            val content = path(data, "tab_view", "wiki_tab", "content") as? JsonPrimitive
            if (content == null || !content.isString) null
            else Fetched(
                str(path(data, "tab", "song_name")), str(path(data, "tab", "artist_name")),
                Chords.jsTrim(SongText.normalize(Importers.stripUgTags(content.content))),
                str(path(data, "tab", "tonality_name")).ifEmpty { null }, url,
            )
        },
    )

    /** Cifra Club searches with a separate service that answers JSONP: «suggest_callback({...})». */
    private fun unwrapJsonp(text: String): JsonElement? {
        val a = text.indexOf('(')
        val b = text.lastIndexOf(')')
        val body = if (a >= 0 && b > a) text.substring(a + 1, b) else text
        return try { json.parseToJsonElement(body) } catch (e: Exception) { null }
    }

    val cifraClub = Source(
        "cifraclub", "Cifra Club", listOf("cifraclub.com", "cifraclub.com.br", "solr.sscdn.co"),
        { q -> "https://solr.sscdn.co/cc/h2/?q=${enc(q)}&limit=20" },
        { text ->
            val docs = path(unwrapJsonp(text), "response", "docs") as? JsonArray ?: JsonArray(emptyList())
            docs.mapNotNull { d ->
                val o = obj(d) ?: return@mapNotNull null
                if (str(o["t"]) != "2" || str(o["d"]).isEmpty() || str(o["u"]).isEmpty()) return@mapNotNull null
                Hit("cifraclub", str(o["m"]).ifEmpty { str(o["txt"]) }, str(o["a"]).ifEmpty { str(o["art"]) }, "https://www.cifraclub.com/${str(o["d"])}/${str(o["u"])}/")
            }
        },
        { html, url ->
            val cnt = Html.inner(html, Html.openTag("div", Html.cls("cifra_cnt")))?.first
            val pre = (cnt?.let { Html.inner(it, Html.openTag("pre")) } ?: Html.inner(html, Html.openTag("pre")))?.first
            // The new page (2026) gives song and artist in its JSON-LD; the old one, in h1.t1 and h2.t3.
            val rec = ccRecording(html)
            if (pre == null) null
            else Fetched(
                rec?.first ?: Html.firstText(html, Html.openTag("h1", Html.cls("t1"))),
                rec?.second ?: Html.firstText(html, Html.openTag("h2", Html.cls("t3"))),
                preText(pre),
                (Html.inner(html, Html.openTag("button", CHORD_TONE))?.first?.let { Html.text(it).trim() }?.ifEmpty { null }
                    ?: Html.inner(html, Html.openTag("[a-z]+", Html.id("cifra_tom")))?.first?.let { Html.firstText(it, Html.openTag("a")) }?.ifEmpty { null }),
                url,
            )
        },
    )

    private const val CHORD_TONE = "data-anchor\\s*=\\s*[\"']--chord-tone[\"']"
    private val LD_JSON = Regex("<script[^>]*type\\s*=\\s*[\"']application/ld\\+json[\"'][^>]*>(.*?)</script>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))

    /** Song and artist from Cifra Club's MusicRecording JSON-LD («Artist - Song» in name). */
    fun ccRecording(html: String): Pair<String, String>? {
        for (m in LD_JSON.findAll(html)) {
            val data = obj(try { json.parseToJsonElement(m.groupValues[1]) } catch (e: Exception) { null }) ?: continue
            val type = data["@type"]
            val types = (type as? JsonArray)?.map { str(it) } ?: listOf(str(type))
            if ("MusicRecording" !in types) continue
            val artist = str(path(data, "byArtist", "name")).trim()
            var title = str(data["name"]).trim()
            if (artist.isNotEmpty() && title.startsWith("$artist - ")) title = title.substring(artist.length + 3).trim()
            if (title.isNotEmpty()) return title to artist
        }
        return null
    }

    /**
     * How LaCuerda writes each song of a results page in its URL (`lcSongSlugs` in the PWA). The link
     * is not in the HTML: a script of the page builds it from `fns` (the file names) and `lOpen`, which
     * reads `fns[n]` or `fns[NMAX-n]` depending on the page. It cannot come from the title: «Telarañas»
     * is `telaranias`. Null if the page does not bring those data.
     */
    fun lcSongSlugs(html: String): ((Int) -> String?)? {
        val list = Regex("var fns=\\[([^\\]]*)\\]").find(html) ?: return null
        val max = Regex("var NMAX=(\\d+)").find(html) ?: return null
        val open = Regex("function lOpen\\(n,v\\)\\s*\\{[^}]*fns\\[(NMAX-)?n\\]").find(html) ?: return null
        val fns = Regex("'([^']*)'").findAll(list.groupValues[1]).map { it.groupValues[1] }.toList()
        val nmax = max.groupValues[1].toInt()
        return if (open.groupValues[1].isNotEmpty()) { n -> fns.getOrNull(nmax - n) } else { n -> fns.getOrNull(n) }
    }

    /** Thrown when LaCuerda's results page no longer has what the link is built from. */
    class FormatChanged(message: String) : Exception(message)

    private val DOTALL_I = setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL)
    private val LI_ROW = Regex("<li\\b([^>]*)>(.*?)</li>", DOTALL_I)
    private fun rowNumber(attrs: String) = Regex("\\bid=[\"']?r(\\d+)", RegexOption.IGNORE_CASE).find(attrs)?.groupValues?.get(1)?.toInt()

    val laCuerda = Source(
        "lacuerda", "LaCuerda", listOf("lacuerda.net"),
        { q -> "https://acordes.lacuerda.net/busca.php?exp=${enc(q)}" },
        { html ->
            val out = mutableListOf<Hit>()
            val main = Html.inner(html, Html.openTag("[a-z]+", Html.id("s_main")))?.first
            if (main != null && Html.openTag("tr").containsMatchIn(main)) {
                val slugOf = lcSongSlugs(html) ?: throw FormatChanged("LaCuerda: results without fns/lOpen")
                var p = 0
                while (true) {
                    val row = Html.inner(main, Html.openTag("tr"), p) ?: break
                    p = row.second
                    // The first link to an artist page («/artista/») in the row.
                    val a = Regex("<a\\b[^>]*\\bhref=\"(/[^\"]*)\"[^>]*>(.*?)</a>", DOTALL_I).find(row.first) ?: continue
                    val href = Html.decode(a.groupValues[1])
                    val artist = Chords.jsTrim(Html.text(a.groupValues[2]))
                    for (li in LI_ROW.findAll(row.first)) {
                        val n = rowNumber(li.groupValues[1]) ?: continue
                        val title = Chords.jsTrim(Html.text(li.groupValues[2]))
                        val slug = slugOf(n)
                        if (title.isEmpty() || slug == null) continue
                        out.add(Hit("lacuerda", title, artist, "https://acordes.lacuerda.net$href$slug.shtml"))
                    }
                }
                return@Source out
            }
            // Searching an artist redirects to their page: there the links are in the HTML, relative
            // to the page (its <link rel="canonical">).
            val canon = Regex("<link\\b[^>]*\\brel=[\"']?canonical[^>]*>", RegexOption.IGNORE_CASE).find(html)?.value
            val base = canon?.let { Html.attr(it, "href") } ?: ""
            if (!Regex("^https://acordes\\.lacuerda\\.net/[^/]+/$").matches(base)) return@Source out
            val h1 = Html.inner(html, Html.openTag("[a-z]+", Html.cls("a_tit")))?.let { Html.firstText(it.first, Html.openTag("h1")) } ?: ""
            val artist = Regex("acordes de (.+?)\\s*\\(", RegexOption.IGNORE_CASE).find(h1)?.groupValues?.get(1)?.let { Chords.jsTrim(it) } ?: ""
            val list = Html.inner(html, Html.openTag("[a-z]+", Html.id("b_main")))?.first ?: ""
            val byId = sortedMapOf<Int, Hit>()
            for (li in LI_ROW.findAll(list)) {
                val n = rowNumber(li.groupValues[1]) ?: continue
                val a = Regex("<a\\b([^>]*)>(.*?)</a>", DOTALL_I).find(li.groupValues[2]) ?: continue
                val href = Html.attr("<a${a.groupValues[1]}>", "href") ?: continue
                if (!Regex("^[a-z0-9_]+$").matches(href)) continue
                val title = Chords.jsTrim(Html.text(Regex("<em\\b[^>]*>.*?</em>", DOTALL_I).replace(a.groupValues[2], "")))
                if (title.isNotEmpty()) byId[n] = Hit("lacuerda", title, artist, "$base$href.shtml")
            }
            // The most played first (`popOrder`, the list behind the page's «Popularidad» button).
            val pop = Regex("popOrder\\s*=\\s*\\[([\\d,\\s]*)\\]").find(html)?.groupValues?.get(1)
                ?.split(",")?.mapNotNull { it.trim().toIntOrNull() } ?: emptyList()
            for (n in pop) byId.remove(n)?.let { out.add(it) }
            out.addAll(byId.values)
            out
        },
        { html, url ->
            val body = Html.inner(html, Html.openTag("[a-z]+", Html.id("t_body")))?.first
            val pre = (body?.let { Html.inner(it, Html.openTag("pre")) } ?: Html.inner(html, Html.openTag("pre")))?.first
            if (pre == null) null
            else {
                val h1 = Html.firstText(html, Html.openTag("h1")).ifEmpty { Html.firstText(html, Html.openTag("title")) }
                val name = Importers.splitName(h1)
                val head = Html.inner(html, Html.openTag("[a-z]+", Html.id("tH1")))?.first
                val title = head?.let { Html.firstText(it, Html.openTag("h1")) }?.ifEmpty { null } ?: Html.firstText(html, Html.openTag("h1")).ifEmpty { name.second }
                val h2 = (head ?: html).let { Html.inner(it, Html.openTag("h2")) }?.first
                val artist = h2?.let { Html.firstText(it, Html.openTag("a")) }?.ifEmpty { null } ?: name.first
                Fetched(title, artist, preText(pre), null, url)
            }
        },
    )

    val ALL = listOf(cifraClub, ultimateGuitar, laCuerda)

    fun forUrl(url: String): Source? {
        val host = try { java.net.URI(url).host } catch (e: Exception) { null } ?: return null
        return ALL.firstOrNull { src -> src.domains.any { host == it || host.endsWith(".$it") } }
    }

    private val SCRIPTS = Regex("<(script|style|noscript)\\b.*?</\\1>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
    private val BLOCK_END = Regex("</(p|div|li|tr|h[1-6]|section|article|pre)>|<br[$WS]*/?>", RegexOption.IGNORE_CASE)

    /** Any page (one shared to the app): the block with the most chord lines. First the <pre>s; if not, the page's text. */
    fun parseAnyPage(html: String, url: String): Fetched? {
        forUrl(url)?.let { known -> known.parseSong(html, url)?.let { if (it.body.isNotEmpty()) return it } }
        val og = Regex("<meta\\b[^>]*property=\"og:title\"[^>]*>", RegexOption.IGNORE_CASE).find(html)?.value?.let { Html.attr(it, "content") }
        val titleText = og ?: Html.firstText(html, Html.openTag("h1")).ifEmpty { Html.firstText(html, Html.openTag("title")) }
        val name = Importers.splitName(Html.decode(titleText).replace(Regex("[$WS]*[|·].*$"), ""))
        var best = ""
        var bestScore = 0
        var p = 0
        while (true) {
            val pre = Html.inner(html, Html.openTag("pre"), p) ?: break
            p = pre.second
            val text = preText(pre.first)
            val score = text.split("\n").count { SongText.isChordLine(it) }
            if (score > bestScore) { best = text; bestScore = score }
        }
        if (bestScore < 2) {
            val bodyHtml = Html.inner(html, Html.openTag("body"))?.first ?: html
            val lines = SongText.normalize(Html.text(BLOCK_END.replace(SCRIPTS.replace(bodyHtml, ""), "\n"))).split("\n")
            val first = lines.indexOfFirst { SongText.isChordLine(it) }
            val last = lines.indexOfLast { SongText.isChordLine(it) }
            if (first >= 0 && last > first) {
                val block = lines.subList(first, minOf(lines.size, last + 2)).joinToString("\n")
                val score = block.split("\n").count { SongText.isChordLine(it) }
                if (score > bestScore) { best = Chords.jsTrim(block); bestScore = score }
            }
        }
        if (bestScore < 2) return null
        return Fetched(name.second, name.first, best, null, url)
    }

    class HttpError(val status: Int) : Exception("HTTP $status")

    /** Downloads a page straight from the site (no cookies, no Dotrino in the middle). */
    fun fetch(url: String): Pair<String, String> {
        var u = java.net.URL(url)
        repeat(5) {
            val c = u.openConnection() as java.net.HttpURLConnection
            c.instanceFollowRedirects = false
            c.connectTimeout = 15_000; c.readTimeout = 20_000
            // The desktop page: Ultimate Guitar only puts its data in it, and it is the one the PWA reads.
            c.setRequestProperty("User-Agent", "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
            c.setRequestProperty("Accept-Language", "es,en;q=0.8")
            try {
                val code = c.responseCode
                if (code in 300..399) { u = java.net.URL(u, c.getHeaderField("Location") ?: throw HttpError(code)); return@repeat }
                if (code !in 200..299) throw HttpError(code)
                val bytes = c.inputStream.use { s -> s.readNBytes(3_000_000) }
                val charset = Regex("charset=([\\w-]+)", RegexOption.IGNORE_CASE).find(c.contentType ?: "")?.groupValues?.get(1)
                val cs = try { charset?.let { charset(it) } } catch (e: Exception) { null } ?: Charsets.UTF_8
                return String(bytes, cs) to u.toString()
            } finally { c.disconnect() }
        }
        throw HttpError(310)
    }
}
