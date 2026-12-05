package com.dotrino.songbook

import java.io.InputStream
import java.util.zip.ZipInputStream

/** A grip of the user's own (smartChord keeps them in the song): root;quality;bass § frets. */
data class Grip(val root: Int, val quality: String, val bass: Int, val frets: List<Int>)

/** What an import or a page brings, before it is a song. The SAME as `SongDraft` in the PWA. */
data class SongDraft(
    var title: String = "",
    var artist: String = "",
    var body: String = "",
    var key: String? = null,
    var transpose: Int? = null,
    var speed: Int? = null,
    var instrument: String? = null,
    var grips: List<Grip>? = null,
    var source: String? = null,
)

/**
 * Bringing songs from outside: smartChord files (.sccrd, also inside its zip), ChordPro and
 * plain text. The SAME rules as the PWA's src/lib/importers.js.
 */
object Importers {
    private val SC_TUNINGS = mapOf("40;45;50;55;59;64" to "guitar", "67;60;64;69" to "ukulele", "57;62;66;59" to "cuatro")
    private val DIRECTIVE = Regex("^[$WS]*\\{([^}:]+)(?::([^}]*))?\\}[$WS]*$")
    private val KEEP = Regex("^(c|comment|ci|comment_italic|soc|eoc|start_of_\\w+|end_of_\\w+)$")
    val TEXT_EXT = Regex("\\.(sccrd|cho|chopro|chordpro|pro|crd|txt)$", RegexOption.IGNORE_CASE)

    fun splitName(name: String): Pair<String, String> {
        val clean = Chords.jsTrim(name.replace(Regex("\\.[a-z0-9]{2,6}$", RegexOption.IGNORE_CASE), "").replace(Regex("[$WS]*\\(\\d+\\)$"), ""))
        val m = Regex("^(.+?)[$WS]+[-–—][$WS]+(.+)$").find(clean) ?: Regex("^(.+?)[$WS]*[-–—][$WS]+(.+)$").find(clean)
        return if (m != null) Chords.jsTrim(m.groupValues[1]) to Chords.jsTrim(m.groupValues[2]) else "" to clean
    }

    /** `parseInt(s, 10)` of JavaScript: the leading integer, or null. */
    fun jsParseInt(s: String): Int? = Regex("^[$WS]*([+-]?\\d+)").find(s)?.groupValues?.get(1)?.toIntOrNull()

    /** `parseFloat` of JavaScript. */
    fun jsParseFloat(s: String): Double? =
        Regex("^[$WS]*([+-]?(\\d+\\.?\\d*|\\.\\d+)([eE][+-]?\\d+)?)").find(s)?.groupValues?.get(1)?.toDoubleOrNull()

    fun parseText(text: String, fileName: String = ""): SongDraft {
        val lines = SongText.normalize(stripUgTags(text)).split("\n")
        val draft = SongDraft()
        val body = mutableListOf<String>()
        var scName = ""
        for (line in lines) {
            val m = DIRECTIVE.find(line)
            if (m == null) { body.add(line); continue }
            val name = Chords.jsTrim(m.groupValues[1]).lowercase()
            val value = Chords.jsTrim(m.groupValues[2])
            if (KEEP.matches(name)) { body.add(line); continue }
            when (name) {
                "title", "t" -> draft.title = value
                "artist", "subtitle", "st", "a" -> if (draft.artist.isEmpty()) draft.artist = value
                "key", "k" -> if (Chords.isChord(value)) draft.key = value
                "x_sccrd_n" -> scName = value
                "x_sccrd_tr" -> jsParseInt(value)?.let { n -> if (n != 0) draft.transpose = ((n % 12) + 12 + 5) % 12 - 5 }
                "x_sccrd_ss" -> jsParseFloat(value)?.let { s -> if (s.isFinite() && s > 0) draft.speed = scSpeed(s) }
                "x_sccrd_t" -> SC_TUNINGS[value.split("§").getOrNull(2)]?.let { draft.instrument = it }
                "x_sccrd_g" -> draft.grips = parseGrips(value)
                "x_sccrd_href", "source" -> if (Regex("^https?://").containsMatchIn(value)) draft.source = value
            }
        }
        val fromName = splitName(scName.ifEmpty { fileName })
        if (draft.title.isEmpty()) draft.title = fromName.second
        if (draft.artist.isEmpty()) draft.artist = fromName.first
        draft.body = trimBlank(body).joinToString("\n")
        if (draft.title.isEmpty()) draft.title = firstWords(draft.body)
        return draft
    }

    /** smartChord keeps the speed between 0 and 1; here it goes from 1 to 10 (`Math.round`, half up). */
    private fun scSpeed(s: Double): Int = Math.round(s * 30).toInt().coerceIn(1, 10)

    fun parseGrips(value: String): List<Grip> {
        val out = mutableListOf<Grip>()
        for (part in value.split("€")) {
            val pieces = part.split("§")
            val head = pieces.getOrNull(0) ?: ""
            val frets = pieces.getOrNull(1) ?: ""
            if (head.isEmpty() || frets.isEmpty()) continue
            val h = head.split(";")
            val root = jsParseInt(h.getOrNull(0) ?: "") ?: continue
            val bass = jsParseInt(h.getOrNull(2) ?: "")
            val fs = frets.split(";").map { jsParseInt(it) }
            if (fs.any { it == null }) continue
            val quality = (h.getOrNull(1) ?: "").let { if (it == "7+") "maj7" else it }
            out.add(Grip(root, quality, bass ?: root, fs.map { it!! }))
        }
        return out
    }

    fun stripUgTags(s: String) = s.replace(Regex("\\[/?(ch|tab)\\]"), "")

    private fun trimBlank(lines: List<String>): List<String> {
        var a = 0
        var b = lines.size
        while (a < b && Chords.jsTrim(lines[a]).isEmpty()) a++
        while (b > a && Chords.jsTrim(lines[b - 1]).isEmpty()) b--
        return lines.subList(a, b)
    }

    private fun firstWords(body: String): String {
        val line = body.split("\n").firstOrNull { Chords.jsTrim(it).isNotEmpty() && !Regex("^[$WS]*\\[").containsMatchIn(it) } ?: ""
        return Chords.jsTrim(line).take(40)
    }

    class Read(val drafts: List<SongDraft>, val skipped: List<String>)

    /** One file chosen by the user: a text, or a zip (smartChord's backup). Read in the phone, nothing goes out. */
    fun readFile(name: String, open: () -> InputStream, into: MutableList<SongDraft>, skipped: MutableList<String>) {
        if (name.endsWith(".zip", ignoreCase = true)) {
            ZipInputStream(open()).use { zip ->
                while (true) {
                    val e = zip.nextEntry ?: break
                    val base = e.name.substringAfterLast('/')
                    if (e.isDirectory) continue
                    if (!TEXT_EXT.containsMatchIn(base)) { skipped.add(base); continue }
                    into.add(parseText(zip.readBytes().toString(Charsets.UTF_8), base))
                }
            }
        } else if (TEXT_EXT.containsMatchIn(name)) {
            into.add(parseText(open().use { it.readBytes().toString(Charsets.UTF_8) }, name))
        } else {
            skipped.add(name)
        }
    }
}
