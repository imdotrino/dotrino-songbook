package com.dotrino.songbook

/**
 * Chords: read a name («F#m7b5/E», «Solm», «Cadd9»), transpose it and know its notes.
 * The SAME rules as the PWA's src/lib/chords.js (the PWA goes first, CONVENCIONES §16.1);
 * test-vectors/vectors.json checks that both answer the same.
 */
/**
 * What `\s` matches in JavaScript, as the contents of a character class. Android's regex engine
 * (ICU) does not take `(?U)`, and its plain `\s` leaves out the no-break space and the others.
 */
const val WS = "\t\n\u000B\u000C\r \u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF"

data class Chord(val root: Int, val quality: String, val bass: Int?, val latin: Boolean, val flat: Boolean)

object Chords {
    private val SHARP = listOf("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")
    private val FLAT = listOf("C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B")
    private val LATIN_SHARP = listOf("Do", "Do#", "Re", "Re#", "Mi", "Fa", "Fa#", "Sol", "Sol#", "La", "La#", "Si")
    private val LATIN_FLAT = listOf("Do", "Reb", "Re", "Mib", "Mi", "Fa", "Solb", "Sol", "Lab", "La", "Sib", "Si")
    private val LETTER_PC = mapOf("C" to 0, "D" to 2, "E" to 4, "F" to 5, "G" to 7, "A" to 9, "B" to 11)
    private val LATIN_PC = mapOf("do" to 0, "re" to 2, "mi" to 4, "fa" to 5, "sol" to 7, "la" to 9, "si" to 11)

    private const val ROOT = "(Do|Re|Mi|Fa|Sol|La|Si|[A-G])([#♯b♭]?)"
    private const val QUALITY = "((?:maj|min|dim|aug|sus|add|alt|no|omit|M|m|Δ|°|ø|\\+|-|[0-9]|\\(|\\)|#|♯|b|♭|/(?=[0-9]))*)"
    private val CHORD_RE = Regex("^$ROOT$QUALITY(?:/$ROOT)?$")

    private fun pcOf(letter: String, acc: String): Int? {
        val base = (if (letter.length == 1) LETTER_PC[letter] else LATIN_PC[letter.lowercase()]) ?: return null
        val shift = when (acc) { "#", "♯" -> 1; "b", "♭" -> -1; else -> 0 }
        return (base + shift + 12) % 12
    }

    private val jsSpace = Regex("^[$WS]+|[$WS]+$")
    /** `String.prototype.trim` of JavaScript. */
    fun jsTrim(s: String): String = s.replace(jsSpace, "")

    fun parse(name: String): Chord? {
        val s = jsTrim(name)
        if (s.isEmpty() || s.length > 16) return null
        val m = CHORD_RE.find(s) ?: return null
        val g = m.groupValues
        val quality = g[3]
        if (quality.count { it == '(' } != quality.count { it == ')' }) return null
        if (quality.contains("--")) return null
        val root = pcOf(g[1], g[2]) ?: return null
        val bass = if (g[4].isNotEmpty()) pcOf(g[4], g[5]) else null
        return Chord(root, quality, bass, g[1].length > 1, g[2] == "b" || g[2] == "♭")
    }

    fun isChord(s: String) = parse(s) != null

    fun noteName(pc: Int, flat: Boolean = false, latin: Boolean = false): String {
        val table = if (latin) (if (flat) LATIN_FLAT else LATIN_SHARP) else (if (flat) FLAT else SHARP)
        return table[((pc % 12) + 12) % 12]
    }

    fun format(c: Chord, flat: Boolean? = null, latin: Boolean? = null): String {
        val f = flat ?: c.flat
        val l = latin ?: c.latin
        var out = noteName(c.root, f, l) + c.quality
        if (c.bass != null) out += "/" + noteName(c.bass, f, l)
        return out
    }

    private val FLAT_MAJOR = setOf(5, 10, 3, 8, 1, 6)
    private val FLAT_MINOR = setOf(2, 7, 0, 5, 10, 3)
    private val MINOR = Regex("^(m(?!aj)|min|-)")

    fun prefersFlats(tonic: Chord): Boolean =
        if (MINOR.containsMatchIn(tonic.quality)) tonic.root in FLAT_MINOR else tonic.root in FLAT_MAJOR

    fun transpose(name: String, semitones: Int, flat: Boolean? = null): String {
        val c = parse(name) ?: return name
        if (semitones == 0) return name
        val t = c.copy(root = (c.root + semitones + 120) % 12, bass = c.bass?.let { (it + semitones + 120) % 12 })
        return format(t, flat ?: c.flat, c.latin)
    }

    private fun sign(s: String) = when (s) { "+" -> "#"; "-" -> "b"; else -> s }

    private fun alter(tok0: String): String {
        var tok = tok0
        Regex("^(\\d+)([b#+-])$").find(tok)?.let { tok = sign(it.groupValues[2]) + it.groupValues[1] }
        Regex("^([b#+-])(\\d+)$").find(tok)?.let { return sign(it.groupValues[1]) + it.groupValues[2] }
        return when (tok) {
            "9", "2" -> "add9"; "4" -> "sus4"; "11" -> "add11"; "6" -> "add6"; "13" -> "add13"; "7" -> "7"; "5" -> ""
            else -> tok
        }
    }

    /** Different spellings of the same thing → one (`normalizeQuality` in the PWA). */
    fun normalizeQuality(quality: String): String {
        var q = quality.replace('♯', '#').replace('♭', 'b')
        q = Regex("\\(([^)]*)\\)").replace(q) { m -> m.groupValues[1].split(Regex("[,/]")).joinToString("") { alter(jsTrim(it)) } }
        q = Regex("/(\\d+)").replace(q) { m -> alter(m.groupValues[1]) }
        q = Regex("^(m?)7(M|\\+)").replaceFirst(q, "$1maj7")
        q = Regex("^maj$").replaceFirst(q, "")
        q = Regex("^(m?)4$").replace(q) { it.groupValues[1] + "sus4" }
        q = Regex("^(m?)2$").replace(q) { it.groupValues[1] + "add9" }
        return q
    }

    data class Intervals(val core: List<Int>, val optional: List<Int>)

    fun intervals(quality: String): Intervals {
        var q = normalizeQuality(quality)
        val core = linkedSetOf(0)
        val optional = linkedSetOf<Int>()
        var third = 4
        var fifth = 7
        var fifthCore = false
        var seventh: Int? = null
        fun take(re: String): Boolean {
            val m = Regex(re).find(q) ?: return false
            q = q.substring(0, m.range.first) + q.substring(m.range.last + 1)
            return true
        }
        if (take("^(5)$")) return Intervals(listOf(0, 7), emptyList())
        if (take("^ø7?")) { third = 3; fifth = 6; fifthCore = true; seventh = 10 }
        else if (take("^(dim|°)")) { third = 3; fifth = 6; fifthCore = true; if (take("^7")) seventh = 9 }
        else if (take("^(aug|\\+)")) { fifth = 8; fifthCore = true }
        else if (take("^(min|m(?!aj)|-(?=\\d|$|maj|M))")) { third = 3 }

        var major7 = false
        if (take("^(maj|M|Δ|7M)")) major7 = true
        val ext = if (take("^13")) 13 else if (take("^11")) 11 else if (take("^9")) 9 else if (take("^7")) 7
            else if (take("^6/?9")) 69 else if (take("^6")) 6 else null
        if (major7 && ext == null) seventh = 11
        if (ext == 7 || ext == 9 || ext == 11 || ext == 13) { if (seventh == null) seventh = if (major7) 11 else 10 }
        if (ext == 6) core.add(9)
        if (ext == 69) { core.add(9); core.add(2) }
        if (ext == 9) optional.add(2)
        if (ext == 11) { optional.add(2); core.add(5) }
        if (ext == 13) { optional.add(2); core.add(9) }

        if (take("sus2")) third = 2 else if (take("sus4?")) third = 5
        while (true) {
            if (take("add9|add2")) core.add(2)
            else if (take("add11|add4")) core.add(5)
            else if (take("add13|add6")) core.add(9)
            else if (take("(b|-)5")) { fifth = 6; fifthCore = true }
            else if (take("(#|\\+)5")) { fifth = 8; fifthCore = true }
            else if (take("(b|-)9")) { optional.remove(2); core.add(1) }
            else if (take("(#|\\+)9")) { optional.remove(2); core.add(3) }
            else if (take("(#|\\+)11")) core.add(6)
            else if (take("(b|-)13")) core.add(8)
            else if (take("(no3|omit3)")) third = -1
            else if (take("alt")) { core.add(1); core.add(8) }
            else break
        }
        if (third >= 0) core.add(third)
        seventh?.let { core.add(it) }
        if (fifthCore) core.add(fifth) else optional.add(fifth)
        for (c in core) optional.remove(c)
        return Intervals(core.toList(), optional.toList())
    }

    data class Notes(val core: List<Int>, val optional: List<Int>, val bass: Int)

    fun notes(c: Chord): Notes {
        val iv = intervals(c.quality)
        val core = iv.core.map { (c.root + it) % 12 }.toMutableList()
        if (c.bass != null && c.bass !in core) core.add(c.bass)
        return Notes(core, iv.optional.map { (c.root + it) % 12 }, c.bass ?: c.root)
    }
}
