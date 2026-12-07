package com.dotrino.songbook

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Recognizing that chords of the song are being played, to start the auto scroll on its own: the
 * PWA's src/lib/listen.js, the SAME answers (test-vectors/vectors.json). Pure functions; the
 * microphone is opened by [AutoStart]. The sound never leaves the phone.
 *
 * The spectrum (FFT with a Hann window) is folded into the 12 notes (chroma) and compared with the
 * template of each chord (its notes with their harmonics). A chord «sounds» if it is of the song,
 * close enough, and no major or minor chord is clearly closer. It starts when several different
 * chords of the song are heard in a short time.
 */
object Listen {
    const val BAND_LOW = 80.0
    const val BAND_HIGH = 2000.0

    /** In-place radix-2 FFT (n a power of 2). */
    fun fft(re: DoubleArray, im: DoubleArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) { j = j xor bit; bit = bit shr 1 }
            j = j xor bit
            if (i < j) {
                var t = re[i]; re[i] = re[j]; re[j] = t
                t = im[i]; im[i] = im[j]; im[j] = t
            }
        }
        var len = 2
        while (len <= n) {
            val ang = -2 * PI / len
            var i = 0
            while (i < n) {
                for (k in 0 until len / 2) {
                    val wr = cos(ang * k)
                    val wi = sin(ang * k)
                    val a = i + k
                    val b = a + len / 2
                    val xr = re[b] * wr - im[b] * wi
                    val xi = re[b] * wi + im[b] * wr
                    re[b] = re[a] - xr; im[b] = im[a] - xi
                    re[a] += xr; im[a] += xi
                }
                i += len
            }
            len = len shl 1
        }
    }

    /** The magnitudes of the spectrum of a piece (length a power of 2), with a Hann window: n/2 values. */
    fun spectrum(buf: DoubleArray): DoubleArray {
        val n = buf.size
        val re = DoubleArray(n) { i -> buf[i] * (0.5 - 0.5 * cos(2 * PI * i / (n - 1))) }
        val im = DoubleArray(n)
        fft(re, im)
        return DoubleArray(n / 2) { k -> Math.hypot(re[k], im[k]) }
    }

    private fun norm(v: DoubleArray): Double { var s = 0.0; for (x in v) s += x * x; return sqrt(s) }

    /** JS Math.round: half up. */
    private fun jsRound(x: Double): Long = Math.floor(x + 0.5).toLong()

    /**
     * The chroma: the energy of each of the 12 notes (0 = C), normalized (length 1). Only the peaks
     * (a bin above its neighbours and above 5 % of the highest) count, each for the nearest note.
     * Zeros if there is nothing.
     */
    fun chroma(mags: DoubleArray, sampleRate: Double, n: Int): DoubleArray {
        val out = DoubleArray(12)
        val lo = maxOf(1, Math.ceil(BAND_LOW * n / sampleRate).toInt())
        val hi = minOf(mags.size - 1, Math.floor(BAND_HIGH * n / sampleRate).toInt())
        var top = 0.0
        for (k in lo..hi) top = maxOf(top, mags[k])
        for (k in lo..hi) {
            val m = mags[k]
            if (m < 0.05 * top || m < mags[k - 1] || m < mags[k + 1]) continue
            val f = k * sampleRate / n
            val pc = (((jsRound(69 + 12 * (ln(f / 440) / ln(2.0))) % 12) + 12) % 12).toInt()
            out[pc] += m
        }
        val len = norm(out)
        return if (len > 0) DoubleArray(12) { out[it] / len } else out
    }

    /** What each note gives to each pitch class with its harmonics: [semitones up, weight]. */
    private val HARMONICS = listOf(0 to 1.0, 0 to 0.6, 7 to 0.36, 0 to 0.216, 4 to 0.13, 7 to 0.078)

    /** The template of a chord: its notes with their harmonics, the bass a bit more; normalized. Null if it is no chord. */
    fun chordTemplate(name: String): DoubleArray? {
        val c = Chords.parse(name) ?: return null
        val nn = Chords.notes(c)
        val t = DoubleArray(12)
        fun add(pc: Int, w: Double) { for ((d, h) in HARMONICS) t[(pc + d) % 12] += w * h }
        for (pc in nn.core) add(pc, 1.0)
        add(nn.bass, 0.5)
        val len = norm(t)
        return DoubleArray(12) { t[it] / len }
    }

    private fun dot(a: DoubleArray, b: DoubleArray): Double { var s = 0.0; for (i in 0 until 12) s += a[i] * b[i]; return s }

    private val TRIADS = listOf("C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B").flatMap { listOf(it, it + "m") }
    private val TRIAD_TEMPLATES by lazy { TRIADS.map { chordTemplate(it)!! } }

    /** What the auto start asks. */
    object Rules {
        const val SCORE = 0.75
        const val MARGIN = 0.03
        const val HITS = 3
        const val DISTINCT = 2
        const val WINDOW_MS = 8000.0
    }

    data class Heard(val heard: String?, val start: Boolean)

    /** Listens for chords of the song (already transposed as shown). */
    class ChordListener(songChords: List<String>) {
        private val song = songChords.distinct().mapNotNull { n -> chordTemplate(n)?.let { n to it } }
        private val need = minOf(Rules.DISTINCT, song.size)
        private var hits = mutableListOf<Pair<String, Double>>()

        fun push(c: DoubleArray?, t: Double): Heard {
            hits = hits.filter { t - it.second <= Rules.WINDOW_MS }.toMutableList()
            if (c == null || song.isEmpty() || c.all { it == 0.0 }) return Heard(null, false)
            var best: String? = null
            var bestScore = -1.0
            for ((name, tpl) in song) {
                val sc = dot(c, tpl)
                if (sc > bestScore) { bestScore = sc; best = name }
            }
            var other = -1.0
            for (tt in TRIAD_TEMPLATES) other = maxOf(other, dot(c, tt))
            if (best == null || bestScore < Rules.SCORE || other - bestScore > Rules.MARGIN) return Heard(null, false)
            hits.add(best to t)
            val counts = hits.groupingBy { it.first }.eachCount()
            val enough = counts.values.count { it >= Rules.HITS }
            return Heard(best, need > 0 && enough >= need)
        }
    }

}

/**
 * Listens to the microphone while the auto start is on (the PWA's src/components/autoStart.js):
 * pieces of 8192 samples about every 150 ms, quiet ones skipped (the tuner's MIN_RMS), and tells
 * [onHeard] which chord of the song it hears and, once, [onStart]. The sound never leaves the phone.
 */
class AutoStart(
    private val activity: android.app.Activity,
    songChords: List<String>,
    private val onStatus: (String, String?) -> Unit,
    private val onStart: () -> Unit,
) {
    companion object {
        const val PERMISSION_REQUEST = 4712
        private const val RATE = 44100
        private const val SIZE = 8192
        /** ~150 ms at 44.1 kHz. */
        private const val HOP = 6615
    }

    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    @Volatile private var running = false
    private var record: android.media.AudioRecord? = null
    private var listener = Listen.ChordListener(songChords)

    /** «listening», «denied», «failed» or «off». */
    var status = "off"; private set

    fun start() {
        if (running) return
        if (activity.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), PERMISSION_REQUEST)
            return
        }
        val am = activity.getSystemService(android.media.AudioManager::class.java)
        val source = if (am.getProperty(android.media.AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED) == "true") android.media.MediaRecorder.AudioSource.UNPROCESSED
            else android.media.MediaRecorder.AudioSource.VOICE_RECOGNITION
        val min = android.media.AudioRecord.getMinBufferSize(RATE, android.media.AudioFormat.CHANNEL_IN_MONO, android.media.AudioFormat.ENCODING_PCM_FLOAT)
        val rec = try {
            @Suppress("MissingPermission")
            android.media.AudioRecord(source, RATE, android.media.AudioFormat.CHANNEL_IN_MONO, android.media.AudioFormat.ENCODING_PCM_FLOAT, maxOf(min, SIZE * 4 * 2))
        } catch (e: Exception) { android.util.Log.e("songbook", "auto start microphone", e); null }
        if (rec == null || rec.state != android.media.AudioRecord.STATE_INITIALIZED) { rec?.release(); set("failed", null); return }
        try { rec.startRecording() } catch (e: Exception) {
            android.util.Log.e("songbook", "auto start microphone", e); rec.release(); set("failed", null); return
        }
        record = rec
        running = true
        set("listening", null)
        Thread({ listen(rec) }, "songbook-autostart").start()
    }

    fun onPermission(granted: Boolean) { if (granted) start() else set("denied", null) }

    /** If the song is transposed while listening, it listens for the new chords. */
    fun setChords(c: List<String>) { listener = Listen.ChordListener(c) }

    private fun listen(rec: android.media.AudioRecord) {
        val window = DoubleArray(SIZE)
        val hop = FloatArray(HOP)
        while (running) {
            var got = 0
            while (got < HOP && running) {
                val r = rec.read(hop, got, HOP - got, android.media.AudioRecord.READ_BLOCKING)
                if (r < 0) { main.post { if (running) { stop(); set("failed", null) } }; return }
                got += r
            }
            System.arraycopy(window, HOP, window, 0, SIZE - HOP)
            for (i in 0 until HOP) window[SIZE - HOP + i] = hop[i].toDouble()
            var sum = 0.0
            for (x in window) sum += x * x
            val loud = Math.sqrt(sum / SIZE) >= TunerCore.MIN_RMS
            val c = if (loud) Listen.chroma(Listen.spectrum(window), RATE.toDouble(), SIZE) else null
            val now = android.os.SystemClock.uptimeMillis().toDouble()
            main.post {
                if (!running) return@post
                val r = listener.push(c, now)
                set("listening", r.heard)
                if (r.start) { stop(); onStart() }
            }
        }
    }

    private fun set(s: String, heard: String?) { status = s; onStatus(s, heard) }

    fun stop() {
        running = false
        record?.let { runCatching { it.stop() }; it.release() }
        record = null
        if (status == "listening") status = "off"
    }
}
