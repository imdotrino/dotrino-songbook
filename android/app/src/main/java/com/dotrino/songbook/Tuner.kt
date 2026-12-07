package com.dotrino.songbook

import android.Manifest
import android.app.Activity
import android.app.Dialog
import android.content.pm.PackageManager
import android.graphics.Canvas
import android.graphics.Paint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * The tuner's core, the same as the PWA's src/lib/tuner.js (the vectors in vectors.json say so):
 * from a piece of sound to a frequency (McLeod's NSDF), and from the frequency to the note and the
 * string. The sound is analyzed on the device and goes nowhere.
 */
object TunerCore {
    val NOTE_NAMES = listOf("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")
    const val MIN_HZ = 60.0
    const val MAX_HZ = 1000.0
    const val MIN_RMS = 0.01
    const val MIN_CLARITY = 0.8
    const val IN_TUNE_CENTS = 5.0

    data class Pitch(val freq: Double, val clarity: Double)
    data class Note(val midi: Int, val name: String, val cents: Double)
    data class Nearest(val index: Int, val cents: Double)

    fun detectPitch(buf: DoubleArray, sampleRate: Double): Pitch? {
        val n = buf.size
        var sum = 0.0
        for (x in buf) sum += x * x
        if (sqrt(sum / n) < MIN_RMS) return null

        val minLag = floor(sampleRate / MAX_HZ).toInt()
        val maxLag = minOf(ceil(sampleRate / MIN_HZ).toInt(), n - 1)
        val nsdf = DoubleArray(maxLag + 2)
        var tau = 0
        while (tau <= maxLag + 1 && tau < n) {
            var acf = 0.0
            var m = 0.0
            var i = 0
            while (i + tau < n) {
                val a = buf[i]; val b = buf[i + tau]
                acf += a * b
                m += a * a + b * b
                i++
            }
            nsdf[tau] = if (m > 0) (2 * acf) / m else 0.0
            tau++
        }

        // One maximum per positive stretch, from the first zero crossing.
        val peaks = ArrayList<Int>()
        tau = 1
        while (tau <= maxLag && nsdf[tau] > 0) tau++
        while (tau <= maxLag) {
            while (tau <= maxLag && nsdf[tau] <= 0) tau++
            var best = -1
            while (tau <= maxLag && nsdf[tau] > 0) {
                if (best < 0 || nsdf[tau] > nsdf[best]) best = tau
                tau++
            }
            if (best >= minLag) peaks.add(best)
        }
        if (peaks.isEmpty()) return null

        var highest = 0.0
        for (p in peaks) highest = maxOf(highest, nsdf[p])
        val pick = peaks.firstOrNull { nsdf[it] >= 0.9 * highest }
        if (pick == null || highest < MIN_CLARITY) return null

        val y0 = nsdf[pick - 1]; val y1 = nsdf[pick]; val y2 = nsdf[pick + 1]
        val den = y0 - 2 * y1 + y2
        val shift = if (den != 0.0) (0.5 * (y0 - y2)) / den else 0.0
        return Pitch(sampleRate / (pick + shift), y1)
    }

    private fun log2(x: Double) = ln(x) / ln(2.0)

    fun midiToFreq(midi: Int) = 440.0 * 2.0.pow((midi - 69) / 12.0)
    fun centsBetween(freq: Double, ref: Double) = 1200 * log2(freq / ref)
    fun noteName(midi: Int) = NOTE_NAMES[((midi % 12) + 12) % 12] + (Math.floorDiv(midi, 12) - 1)

    fun noteOf(freq: Double): Note {
        val exact = 69 + 12 * log2(freq / 440)
        // floor(x + 0.5): what Math.round does in the PWA, also for the halves.
        val midi = floor(exact + 0.5).toInt()
        return Note(midi, noteName(midi), (exact - midi) * 100)
    }

    fun nearestString(freq: Double, tuning: List<Int>): Nearest {
        var index = 0
        var cents = Double.POSITIVE_INFINITY
        tuning.forEachIndexed { i, midi ->
            val c = centsBetween(freq, midiToFreq(midi))
            if (abs(c) < abs(cents)) { index = i; cents = c }
        }
        return Nearest(index, cents)
    }

    /** "in" in tune, "up" tune it up, "down" tune it down. */
    fun tuneDirection(cents: Double) = if (abs(cents) <= IN_TUNE_CENTS) "in" else if (cents < 0) "up" else "down"

    /** A test tone: the sum of the harmonics of [freq] (the tests and the vectors use it). */
    fun synth(freq: Double, sampleRate: Double, n: Int, harmonics: List<Double>): DoubleArray = DoubleArray(n) { i ->
        var v = 0.0
        harmonics.forEachIndexed { k, a -> v += a * sin((2 * PI * freq * (k + 1) * i) / sampleRate) }
        0.3 * v
    }
}

/**
 * The tuner as a sheet (the PWA's src/components/Tuner.vue): instrument, big note, a needle of
 * ±50 cents, the strings (tapping one locks it and plays its note), Listen / Stop. Back closes
 * it (it is a dialog); closing or leaving stops the microphone.
 */
class TunerSheet(private val activity: Activity, startInstrument: String, private val onClosed: () -> Unit) {
    companion object {
        const val PERMISSION_REQUEST = 4711
        private const val RATE = 44100
        private const val WINDOW = 2048
        private const val HOP = 1024
    }

    private val main = Handler(Looper.getMainLooper())
    private val dialog: Dialog
    private val body: LinearLayout
    private var instrument = startInstrument
    private val tuning get() = Voicings.INSTRUMENTS.getValue(instrument).tuning
    private var locked: Int? = null
    /** idle, on, denied, failed */
    private var status = "idle"
    private var freq: Double? = null

    @Volatile private var running = false
    private var thread: Thread? = null
    private var record: AudioRecord? = null
    private var track: AudioTrack? = null
    @Volatile private var mutedUntil = 0L
    private val recent = ArrayList<Double>()
    private var lastHeard = 0L

    private lateinit var noteView: TextView
    private lateinit var needle: Needle
    private lateinit var stateView: TextView
    private lateinit var stringsRow: LinearLayout

    init {
        val (d, b) = activity.sheet(t("tuner.title"))
        dialog = d; body = b
        dialog.setOnDismissListener { close() }
    }

    fun show() { render(); dialog.show() }

    private fun render() {
        val a = activity
        body.removeAllViews()
        body.add(LinearLayout(a).apply {
            for (id in Voicings.IDS) {
                val on = id == instrument
                addView(a.label(t("instruments.$id"), 14f, a.col(if (on) R.color.n_on_accent else R.color.n_text)).apply {
                    tag = "tuner-instrument-$id"
                    background = rounded(a.col(if (on) R.color.n_accent else R.color.n_card), a.px(16), if (on) 0 else a.px(1), a.col(R.color.n_line))
                    setPadding(a.px(12), a.px(5), a.px(12), a.px(5)); isClickable = true
                    setOnClickListener { instrument = id; locked = null; render() }
                }, LinearLayout.LayoutParams(-2, -2).apply { marginEnd = a.px(6) })
            }
        }.let { android.widget.HorizontalScrollView(a).apply { isHorizontalScrollBarEnabled = false; addView(it) } })

        noteView = a.label("—", 56f, bold = true).apply { gravity = Gravity.CENTER; tag = "tuner-note" }
        body.add(noteView, top = 10)
        needle = Needle().apply { minimumHeight = a.px(40) }
        body.add(needle, top = 6)
        stateView = a.label("", 15f).apply { gravity = Gravity.CENTER; tag = "tuner-state"; minLines = 2 }
        body.add(stateView, top = 8)

        stringsRow = LinearLayout(a).apply {
            gravity = Gravity.CENTER
            tuning.forEachIndexed { i, midi ->
                val isLocked = locked == i
                addView(LinearLayout(a).apply {
                    orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER
                    tag = "tuner-string-$i"; isClickable = true
                    setPadding(a.px(10), a.px(6), a.px(10), a.px(6))
                    addView(a.label(TunerCore.noteName(midi), 15f, a.col(if (isLocked) R.color.n_on_accent else R.color.n_text), bold = true).apply { gravity = Gravity.CENTER })
                    addView(a.label("${tuning.size - i}", 12f, a.col(if (isLocked) R.color.n_on_accent else R.color.n_muted)).apply { gravity = Gravity.CENTER })
                    setOnClickListener { pickString(i) }
                }, LinearLayout.LayoutParams(-2, -2).apply { marginEnd = a.px(6) })
            }
        }
        body.add(stringsRow, top = 10)
        body.add(a.label(if (locked == null) t("tuner.reference") else t("tuner.lockedHint"), 13f, a.col(R.color.n_muted)).apply { gravity = Gravity.CENTER }, top = 8)

        when (status) {
            "denied" -> body.add(a.label(t("tuner.denied"), 14f, a.col(R.color.n_danger)).apply { gravity = Gravity.CENTER; tag = "tuner-error" }, top = 8)
            "failed" -> body.add(a.label(t("tuner.noMic"), 14f, a.col(R.color.n_danger)).apply { gravity = Gravity.CENTER; tag = "tuner-error" }, top = 8)
        }
        body.add(LinearLayout(a).apply {
            gravity = Gravity.CENTER
            if (status == "on") addView(a.pill(t("tuner.stop")) { pause() }.apply { tag = "tuner-stop" })
            else addView(a.pill(t("tuner.start"), filled = true) { start() }.apply { tag = "tuner-start" })
        }, top = 12)
        body.add(a.label(t("tuner.private"), 12f, a.col(R.color.n_muted)).apply { gravity = Gravity.CENTER }, top = 10)
        paint()
    }

    /** The reading on screen, without rebuilding the sheet. */
    private fun paint() {
        val f = freq
        val target = f?.let { fr -> locked?.let { TunerCore.Nearest(it, TunerCore.centsBetween(fr, TunerCore.midiToFreq(tuning[it]))) } ?: TunerCore.nearestString(fr, tuning) }
        val dir = target?.let { TunerCore.tuneDirection(it.cents) }
        noteView.text = f?.let { TunerCore.noteOf(it).name } ?: "—"
        noteView.setTextColor(activity.col(if (dir == "in") R.color.n_accent else R.color.n_text))
        needle.set(target?.cents, dir == "in")
        stateView.text = when {
            status != "on" -> ""
            target == null || f == null -> t("tuner.hint")
            else -> {
                val c = target.cents.roundToInt()
                t("tuner.string", "n" to (tuning.size - target.index)) + " (" + TunerCore.noteName(tuning[target.index]) + ") · " +
                    t("tuner.$dir") + " · " + (if (c > 0) "+$c" else "$c") + " ¢ · " + String.format(java.util.Locale.ROOT, "%.1f", f) + " Hz"
            }
        }
        // The strings: the one that sounds gets the accent outline, the locked one is filled.
        for (i in 0 until stringsRow.childCount) {
            val on = target?.index == i; val isLocked = locked == i
            stringsRow.getChildAt(i).background = rounded(activity.col(if (isLocked) R.color.n_accent else R.color.n_card), activity.px(12),
                activity.px(if (on || isLocked) 2 else 1), activity.col(if (on || isLocked) R.color.n_accent else R.color.n_line))
        }
    }

    private fun pickString(i: Int) {
        locked = if (locked == i) null else i
        locked?.let { playTone(TunerCore.midiToFreq(tuning[it])) }
        render()
    }

    private fun start() {
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION_REQUEST)
            return
        }
        val am = activity.getSystemService(AudioManager::class.java)
        // Unprocessed when the phone has it (no gain control nor noise filter); else the source for
        // speech recognition, which by definition goes without them too.
        val source = if (am.getProperty(AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED) == "true") MediaRecorder.AudioSource.UNPROCESSED
            else MediaRecorder.AudioSource.VOICE_RECOGNITION
        val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_FLOAT)
        val rec = try {
            @Suppress("MissingPermission")
            AudioRecord(source, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_FLOAT, maxOf(min, WINDOW * 4 * 2))
        } catch (e: Exception) { android.util.Log.e("songbook", "tuner microphone", e); null }
        if (rec == null || rec.state != AudioRecord.STATE_INITIALIZED) {
            rec?.release(); status = "failed"; render(); return
        }
        try { rec.startRecording() } catch (e: Exception) {
            android.util.Log.e("songbook", "tuner microphone", e); rec.release(); status = "failed"; render(); return
        }
        record = rec
        recent.clear(); freq = null
        running = true
        status = "on"
        thread = Thread({ listen(rec) }, "songbook-tuner").also { it.start() }
        render()
    }

    fun onPermission(granted: Boolean) {
        if (granted) start() else { status = "denied"; render() }
    }

    /** Reads hops of 1024 samples and analyzes the last 2048: about 21 readings a second. */
    private fun listen(rec: AudioRecord) {
        val window = DoubleArray(WINDOW)
        val hop = FloatArray(HOP)
        while (running) {
            var got = 0
            while (got < HOP && running) {
                val r = rec.read(hop, got, HOP - got, AudioRecord.READ_BLOCKING)
                if (r < 0) { main.post { if (running) { stop(); status = "failed"; render() } }; return }
                got += r
            }
            System.arraycopy(window, HOP, window, 0, WINDOW - HOP)
            for (i in 0 until HOP) window[WINDOW - HOP + i] = hop[i].toDouble()
            if (SystemClock.uptimeMillis() < mutedUntil) continue
            val p = TunerCore.detectPitch(window, RATE.toDouble())
            main.post { if (running) heard(p?.freq) }
        }
    }

    private fun heard(f: Double?) {
        val now = SystemClock.uptimeMillis()
        if (now < mutedUntil) return
        if (f != null) {
            recent.add(f); if (recent.size > 5) recent.removeAt(0)
            freq = recent.sorted()[recent.size / 2]
            lastHeard = now
        } else if (now - lastHeard > 1200) {
            recent.clear(); freq = null
        }
        paint()
    }

    /** The reference note, 1.5 s; the microphone does not listen meanwhile (it would hear the speaker). */
    private fun playTone(f: Double) {
        track?.let { runCatching { it.stop() }; it.release() }
        val n = (RATE * 1.5).toInt()
        val pcm = ShortArray(n) { i ->
            val ph = (f * i / RATE) % 1.0
            val tri = if (ph < 0.5) 4 * ph - 1 else 3 - 4 * ph
            val tt = i.toDouble() / RATE
            val env = if (tt < 0.03) tt / 0.03 else 0.0001.pow((tt - 0.03) / 1.47)
            (tri * env * 0.3 * Short.MAX_VALUE).toInt().toShort()
        }
        val t = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .setAudioFormat(AudioFormat.Builder().setSampleRate(RATE).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
            .setTransferMode(AudioTrack.MODE_STATIC).setBufferSizeInBytes(n * 2).build()
        t.write(pcm, 0, n)
        t.play()
        track = t
        recent.clear()
        mutedUntil = SystemClock.uptimeMillis() + 1600
    }

    /** The app goes to the background: the microphone is let go. */
    fun pause() { if (status == "on") { stop(); render() } }

    private fun stop() {
        running = false
        record?.let { runCatching { it.stop() }; it.release() }
        record = null
        thread = null
        freq = null
        if (status == "on") status = "idle"
    }

    fun close() {
        stop()
        track?.let { runCatching { it.stop() }; it.release() }
        track = null
        if (dialog.isShowing) dialog.dismiss() else onClosed()
    }

    /** The needle: from -50 to +50 cents; the band in the middle is «in tune». */
    private inner class Needle : View(activity) {
        private var cents: Double? = null
        private var inTune = false
        private val p = Paint(Paint.ANTI_ALIAS_FLAG)
        init { tag = "tuner-needle" }
        fun set(c: Double?, ok: Boolean) { cents = c; inTune = ok; invalidate() }
        override fun onDraw(c: Canvas) {
            val w = width.toFloat(); val h = height.toFloat(); val r = activity.px(12).toFloat()
            p.style = Paint.Style.FILL; p.color = activity.col(R.color.n_card2)
            c.drawRoundRect(0f, 0f, w, h, r, r, p)
            p.color = activity.col(R.color.n_accent_soft)
            c.drawRect(w * 0.44f, 0f, w * 0.56f, h, p)
            val x = w * ((50 + (cents ?: 0.0).coerceIn(-50.0, 50.0)) / 100).toFloat()
            p.color = activity.col(if (inTune) R.color.n_accent else R.color.n_muted)
            val nw = activity.px(4).toFloat()
            c.drawRoundRect(x - nw / 2, h * 0.1f, x + nw / 2, h * 0.9f, nw / 2, nw / 2, p)
        }
    }
}
