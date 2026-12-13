package com.dotrino.songbook

/**
 * A song's text → lines to draw. The SAME as the PWA's src/lib/song.js: the text is kept as it
 * arrives (chords above the lyrics, or ChordPro [C] inside them) and read when drawing.
 */
data class Segment(val chord: String?, val text: String, val ann: Boolean = false)

sealed class Line {
    data class Section(val label: String) : Line()
    data class Pair(val segments: List<Segment>) : Line()
    data class Chords(val segments: List<Segment>) : Line()
    data class Lyric(val text: String) : Line()
    data class Tab(val text: String) : Line()
    object Blank : Line()
}

data class Parsed(val lines: List<Line>, val chords: List<String>)

object SongText {
    private val ANNOTATION = Regex("^(\\(.*\\)|[x×]\\d+|\\d+[x×]|[|\\-/.:*%~>]+|N\\.?C\\.?|riff|\\d+)$", RegexOption.IGNORE_CASE)
    private val TOKEN = Regex("\\([^)]*\\)|\\||[^$WS|]+")
    private val TAB = Regex("^[$WS]*[A-Ga-g][#b]?[$WS]?[|:-]")
    private val TAB_BARE = Regex("^[$WS|\\-\\dhpbrxstv~/\\\\().*^<>=:]+$", RegexOption.IGNORE_CASE)
    private val TAB_PART = Regex("^[$WS]*(parte|part)[$WS]+\\d+([$WS]+(de|of)[$WS]+\\d+)?[$WS]*$", RegexOption.IGNORE_CASE)
    private val SECTION = Regex("^[$WS]*\\[([^\\]]{1,40})\\][$WS]*(.*)$")
    private val DIRECTIVE = Regex("^[$WS]*\\{([^}:]*)(?::[$WS]*([^}]*))?\\}[$WS]*$")
    private val INLINE_CHORD = Regex("\\[([^\\]]{1,16})\\]")

    private data class Tok(val text: String, val col: Int)

    private fun tokens(line: String) = TOKEN.findAll(line).map { Tok(it.value, it.range.first) }.toList()

    /** `String.prototype.slice` with its clamping. */
    private fun slice(s: String, a: Int, b: Int = Int.MAX_VALUE): String {
        val from = a.coerceIn(0, s.length)
        val to = b.coerceIn(0, s.length)
        return if (to <= from) "" else s.substring(from, to)
    }

    private fun blank(s: String) = Chords.jsTrim(s).isEmpty()

    // —— Corregir acordes latinos mal escritos (fixChordNames de src/lib/song.js) ——
    // «LA», «MIm», «SOL#7/RE» o «LaM» (mayor a la española) se reescriben a «La», «Mim»,
    // «Sol#7/Re», «La», solo en líneas que corregidas son enteras de acordes, sin mover columnas.
    private val LATIN_ANY = Regex("^(do|re|mi|fa|sol|la|si)([#♯b♭]?)(.*)$", RegexOption.IGNORE_CASE)
    private val LATIN_HINT = Regex("(do|re|mi|fa|sol|la|si)", RegexOption.IGNORE_CASE)
    private fun latinCase(r: String) = r.substring(0, 1).uppercase() + r.substring(1).lowercase()

    private fun fixLatin(tok: String): String? {
        val parts = tok.split("/")
        if (parts.size > 2) return null
        val m = LATIN_ANY.find(parts[0]) ?: return null
        var quality = m.groupValues[3]
        if (quality == "M") quality = ""
        var out = latinCase(m.groupValues[1]) + m.groupValues[2] + quality
        if (parts.size == 2) {
            val b = LATIN_ANY.find(parts[1]) ?: return null
            if (b.groupValues[3].isNotEmpty()) return null
            out += "/" + latinCase(b.groupValues[1]) + b.groupValues[2]
        }
        return if (out != tok && Chords.isChord(out)) out else null
    }

    fun fixChordNames(body: String): String {
        if (!LATIN_HINT.containsMatchIn(body)) return body
        return body.split("\n").joinToString("\n") { line ->
            val ts = tokens(line)
            if (ts.isEmpty()) return@joinToString line
            val fixes = ts.map { if (ANNOTATION.matches(it.text)) null else fixLatin(it.text) }
            if (fixes.none { it != null }) return@joinToString line
            if (ts.indices.any { fixes[it] == null && !Chords.isChord(ts[it].text) && !ANNOTATION.matches(ts[it].text) }) return@joinToString line
            var out = line
            for (i in ts.indices.reversed()) {
                val f = fixes[i] ?: continue
                val t = ts[i]
                out = out.substring(0, t.col) + f.padEnd(t.text.length, ' ') + out.substring(t.col + t.text.length)
            }
            out.trimEnd()
        }
    }

    fun isChordLine(line: String): Boolean {
        var chords = 0
        for (t in tokens(line)) {
            if (Chords.isChord(t.text)) chords++
            else if (!ANNOTATION.matches(t.text)) return false
        }
        return chords > 0
    }

    /** With the string's name («e|--0--») or without it («|--0--|»). The dashes go together: «C - G - Am - F - C» are chords. */
    private fun isTabLine(line: String) = "--" in line && line.count { it == '-' } >= 4 &&
        (TAB.containsMatchIn(line) || ('|' in line && TAB_BARE.matches(line)))

    /**
     * The lines that go away when the tablature is hidden (their indexes): the tablature, its «part»
     * label, and the headings and gaps left empty. Never chords or lyrics. Indexes, because a chord's
     * variant is saved by its place in the song. Empty = the song has no tablature.
     */
    fun tabLines(lines: List<Line>): Set<Int> {
        val hidden = sortedSetOf<Int>()
        var start = 0
        for (end in 1..lines.size) {
            if (end < lines.size && lines[end] !is Line.Section) continue
            val range = start until end
            start = end
            if (range.none { lines[it] is Line.Tab }) continue
            var rest = false
            for (i in range) {
                val l = lines[i]
                if (l is Line.Tab || (l is Line.Lyric && TAB_PART.matches(l.text))) hidden.add(i)
                else if (l !is Line.Blank && l !is Line.Section) rest = true
            }
            if (!rest) hidden.addAll(range)
        }
        if (hidden.isEmpty()) return hidden
        var gap = true
        lines.forEachIndexed { i, l ->
            if (i in hidden) return@forEachIndexed
            if (l is Line.Blank && gap) hidden.add(i)
            gap = l is Line.Blank
        }
        return hidden
    }

    private fun isInlineChordPro(line: String): Boolean {
        val all = INLINE_CHORD.findAll(line).toList()
        if (all.isEmpty()) return false
        return all.all { Chords.isChord(it.groupValues[1]) }
    }

    private fun inlineSegments(line: String): List<Segment> {
        val segs = mutableListOf<Segment>()
        var last = 0
        var chord: String? = null
        for (m in INLINE_CHORD.findAll(line)) {
            val idx = m.range.first
            if (idx > last || chord != null) segs.add(Segment(chord, line.substring(last, idx)))
            chord = m.groupValues[1]
            last = m.range.last + 1
        }
        segs.add(Segment(chord, line.substring(last)))
        return segs.filterIndexed { i, s -> i > 0 || s.chord != null || s.text != "" }
    }

    private fun pairSegments(chordLine: String, lyric: String?): List<Segment> {
        val ts = tokens(chordLine)
        val segs = mutableListOf<Segment>()
        val text = lyric ?: ""
        if (ts.isNotEmpty() && ts[0].col > 0 && !blank(slice(text, 0, ts[0].col))) segs.add(Segment(null, slice(text, 0, ts[0].col)))
        ts.forEachIndexed { i, t ->
            val end = if (i + 1 < ts.size) ts[i + 1].col else Int.MAX_VALUE
            val piece = if (lyric == null) "" else slice(text, t.col, end)
            segs.add(Segment(t.text, piece, !Chords.isChord(t.text)))
        }
        return segs
    }

    fun parse(body: String): Parsed {
        val raw = normalize(body).split("\n")
        val lines = mutableListOf<Line>()
        var i = 0
        while (i < raw.size) {
            val line = raw[i]
            if (blank(line)) { if (lines.isNotEmpty() && lines.last() !is Line.Blank) lines.add(Line.Blank); i++; continue }

            val d = DIRECTIVE.find(line)
            if (d != null) {
                val name = Chords.jsTrim(d.groupValues[1]).lowercase()
                val value = Chords.jsTrim(d.groupValues[2])
                if ((name == "c" || name == "comment" || name == "ci" || name == "comment_italic") && value.isNotEmpty()) lines.add(Line.Section(value))
                else if (name == "soc" || name == "start_of_chorus") lines.add(Line.Section(value.ifEmpty { "Chorus" }))
                else if (name.startsWith("start_of_")) lines.add(Line.Section(value.ifEmpty { name.substring(9) }))
                i++; continue
            }

            if (isTabLine(line)) {
                val block = mutableListOf(line)
                while (i + 1 < raw.size && isTabLine(raw[i + 1])) block.add(raw[++i])
                lines.add(Line.Tab(block.joinToString("\n")))
                i++; continue
            }

            val sec = SECTION.find(line)
            if (sec != null && !Chords.isChord(sec.groupValues[1])) {
                lines.add(Line.Section(Chords.jsTrim(sec.groupValues[1])))
                val rest = sec.groupValues[2]
                if (!blank(rest)) {
                    if (isChordLine(rest)) lines.add(Line.Chords(pairSegments(Chords.jsTrim(rest), null)))
                    else lines.add(Line.Lyric(Chords.jsTrim(rest)))
                }
                i++; continue
            }

            if (isInlineChordPro(line) && !isChordLine(INLINE_CHORD.replace(line, "$1"))) {
                lines.add(Line.Pair(inlineSegments(line)))
                i++; continue
            }

            if (isChordLine(line)) {
                val next = raw.getOrNull(i + 1)
                if (next != null && !blank(next) && !isChordLine(next) && !isTabLine(next) && !SECTION.containsMatchIn(next) && !DIRECTIVE.containsMatchIn(next)) {
                    lines.add(Line.Pair(pairSegments(line, next)))
                    i++
                } else {
                    lines.add(Line.Chords(pairSegments(line, null)))
                }
                i++; continue
            }

            lines.add(Line.Lyric(line))
            i++
        }
        while (lines.isNotEmpty() && lines.last() is Line.Blank) lines.removeAt(lines.size - 1)

        val chords = mutableListOf<String>()
        for (l in lines) {
            val segs = when (l) { is Line.Pair -> l.segments; is Line.Chords -> l.segments; else -> continue }
            for (s in segs) if (!s.chord.isNullOrEmpty() && !s.ann && s.chord !in chords) chords.add(s.chord)
        }
        return Parsed(lines, chords)
    }

    private val BREAKS = Regex("\\r\\n?|\\u0085|\\u2028")

    /** Invisible characters: Cifra Club starts every line with a zero-width space. */
    private val INVISIBLE = Regex("[\u200B\u200C\u200D\uFEFF]")
    fun normalize(s: String): String = s.replace(BREAKS, "\n").replace("\t", "    ").replace(' ', ' ').replace(INVISIBLE, "")

    /** How a transposed chord is written in this song: flats or sharps by the destination key. */
    fun transposer(chords: List<String>, semitones: Int): (String) -> String {
        if (semitones == 0) return { it }
        val first = chords.firstNotNullOfOrNull { Chords.parse(it) }
        var flat = false
        if (first != null) flat = Chords.prefersFlats(first.copy(root = (first.root + semitones + 120) % 12))
        return { Chords.transpose(it, semitones, flat) }
    }

    fun displayKey(key: String?, chords: List<String>, semitones: Int): String {
        val base = key?.takeIf { it.isNotEmpty() } ?: chords.firstOrNull { Chords.isChord(it) } ?: ""
        if (base.isEmpty()) return ""
        return transposer(if (chords.isNotEmpty()) chords else listOf(base), semitones)(base)
    }
}
