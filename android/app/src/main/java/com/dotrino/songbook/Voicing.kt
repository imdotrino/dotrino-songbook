package com.dotrino.songbook

/**
 * Where to put the fingers for a chord: the SAME search as the PWA's src/lib/voicing.js
 * (computed, not copied from any table).
 */
data class Instrument(val id: String, val tuning: List<Int>, val reentrant: Boolean, val mutes: Boolean)

/** [frets]: null = muted string, 0 = open. [base]: first fret drawn (1 = the nut). */
data class Voicing(val frets: List<Int?>, val base: Int, val barre: Int?)

object Voicings {
    val INSTRUMENTS = linkedMapOf(
        "guitar" to Instrument("guitar", listOf(40, 45, 50, 55, 59, 64), reentrant = false, mutes = true),
        "ukulele" to Instrument("ukulele", listOf(67, 60, 64, 69), reentrant = true, mutes = false),
        // Venezuelan cuatro: A D F# B, with the A and the B in the same octave (reentrant).
        "cuatro" to Instrument("cuatro", listOf(57, 62, 66, 59), reentrant = true, mutes = false),
    )
    val IDS = INSTRUMENTS.keys.toList()
    private const val MAX_BASE = 10
    private val cache = java.util.concurrent.ConcurrentHashMap<String, List<Voicing>>()

    fun forChord(name: String, instrumentId: String): List<Voicing> {
        val key = "$instrumentId|$name"
        cache[key]?.let { return it }
        val inst = INSTRUMENTS[instrumentId]
        val chord = Chords.parse(name)
        var out = if (inst != null && chord != null) search(chord, inst, 3) else emptyList()
        if (inst != null && chord != null && out.isEmpty()) out = search(chord, inst, 4)
        cache[key] = out
        return out
    }

    private class Scored(val v: Voicing, val score: Double)

    private fun search(chord: Chord, inst: Instrument, span: Int): List<Voicing> {
        val notes = Chords.notes(chord)
        val allowed = (notes.core + notes.optional).toSet()
        val n = inst.tuning.size
        val required = if (notes.core.size > n) notes.core.subList(0, n) else notes.core
        val found = LinkedHashMap<String, Scored>()
        for (base in 0..MAX_BASE) {
            val options = inst.tuning.map { open ->
                val o = mutableListOf<Int?>()
                if ((open % 12) in allowed) o.add(0)
                for (f in maxOf(1, base)..(base + span)) if (((open + f) % 12) in allowed) o.add(f)
                if (inst.mutes) o.add(null)
                o
            }
            if (options.any { it.isEmpty() }) continue
            val cur = arrayOfNulls<Int>(n)
            fun walk(i: Int) {
                if (i == n) {
                    val scored = evaluate(cur.toList(), inst, notes, required, span) ?: return
                    val k = cur.joinToString(",") { it?.toString() ?: "" }
                    val prev = found[k]
                    if (prev == null || prev.score > scored.score) found[k] = scored
                    return
                }
                for (f in options[i]) { cur[i] = f; walk(i + 1) }
            }
            walk(0)
        }
        return found.values.sortedBy { it.score }.take(6).map { it.v }
    }

    private fun evaluate(frets: List<Int?>, inst: Instrument, notes: Chords.Notes, required: List<Int>, span: Int): Scored? {
        val firstPlayed = frets.indexOfFirst { it != null }
        if (firstPlayed < 0) return null
        var lastPlayed = frets.size - 1
        while (frets[lastPlayed] == null) lastPlayed--
        for (i in firstPlayed..lastPlayed) if (frets[i] == null) return null
        val played = lastPlayed - firstPlayed + 1
        if (played < minOf(if (required.size > 2) 4 else 3, frets.size)) return null
        val trebleMuted = frets.size - 1 - lastPlayed

        val pcs = HashSet<Int>()
        var lowest = Int.MAX_VALUE
        var lowestPc = -1
        frets.forEachIndexed { i, f ->
            if (f == null) return@forEachIndexed
            val midi = inst.tuning[i] + f
            pcs.add(midi % 12)
            if (midi < lowest) { lowest = midi; lowestPc = midi % 12 }
        }
        for (r in required) if (r !in pcs) return null

        val pressed = frets.filterNotNull().filter { it > 0 }
        val minF = pressed.minOrNull() ?: 0
        val maxF = pressed.maxOrNull() ?: 0
        if (maxF - minF > span) return null

        var barre: Int? = null
        val atMin = pressed.count { it == minF }
        if (pressed.size > 4) {
            if (atMin < 2 || pressed.size - atMin > 3) return null
            val from = frets.indexOfFirst { it == minF }
            for (i in from until frets.size) if (frets[i] == 0) return null
            barre = minF
        } else if (atMin >= 3 && minF > 0 && pressed.size == 4 && frets.size == 4 && atMin == 4) {
            barre = minF
        }

        var score = 0.0
        score += (frets.size - played) * 1.5
        score += trebleMuted * 1.5
        score += minF * 0.6
        score += (maxF - minF) * 0.5
        score += pressed.size * 0.3
        score -= frets.count { it == 0 } * 0.3
        score += maxF * 0.4
        if (barre != null) score += 1
        if (maxF >= 4) {
            val first = frets.indexOfFirst { it != null && it > 0 }
            var last = frets.size - 1
            while (last >= 0 && !(frets[last] != null && frets[last]!! > 0)) last--
            for (i in (first + 1) until last) if (frets[i] == 0) score += 1.5
        }
        for (o in notes.optional) if (o !in pcs) score += 0.4
        if (!inst.reentrant && lowestPc != notes.bass) score += 6

        val base = if (maxF <= 4) 1 else minF
        return Scored(Voicing(frets.toList(), base, barre), score)
    }
}
