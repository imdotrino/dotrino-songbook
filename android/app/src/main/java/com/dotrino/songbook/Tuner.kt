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
import kotlin.math.cos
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
    const val MIN_CLARITY = 0.75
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

    // —— Against noise (the PWA's tuner.js) ——
    // Two readings: the CHROMATIC one (any note, quick, barely filtered) and the STRING one
    // (filtered: only clear notes near a string that repeat, with a smoothed needle). Before both,
    // a band filter takes off the low hum and the high hiss.

    const val BAND_LOW = 60.0
    const val BAND_HIGH = 1500.0
    const val HOLD_MS = 1200.0

    /** Thresholds of the string reading (STABLE in the PWA). */
    object Stable {
        const val CLARITY = 0.8
        const val WINDOW = 350.0
        const val AGREE = 40.0
        const val NEED = 4
        const val OF = 7
        const val SMOOTHING = 0.2
    }

    class Coeffs(val b0: Double, val b1: Double, val b2: Double, val a1: Double, val a2: Double)

    /** A second-order filter (RBJ, Butterworth with Q = 1/√2), normalized. */
    fun biquad(lowpass: Boolean, f0: Double, sampleRate: Double): Coeffs {
        val w = (2 * PI * f0) / sampleRate
        val c = cos(w)
        val alpha = sin(w) / (2 * sqrt(0.5))
        val a0 = 1 + alpha
        val b1 = if (lowpass) 1 - c else -(1 + c)
        val b0 = if (lowpass) (1 - c) / 2 else (1 + c) / 2
        return Coeffs(b0 / a0, b1 / a0, b0 / a0, (-2 * c) / a0, (1 - alpha) / a0)
    }

    /** The band filter for a CONTINUOUS stream (high-pass, then low-pass); it keeps its state between calls. */
    class BandFilter(sampleRate: Double) {
        private class Stage(val c: Coeffs) { var x1 = 0.0; var x2 = 0.0; var y1 = 0.0; var y2 = 0.0 }
        private val stages = listOf(Stage(biquad(false, BAND_LOW, sampleRate)), Stage(biquad(true, BAND_HIGH, sampleRate)))
        /** Filters in place. */
        fun process(buf: DoubleArray): DoubleArray {
            for (s in stages) {
                val c = s.c
                for (i in buf.indices) {
                    val x = buf[i]
                    val y = c.b0 * x + c.b1 * s.x1 + c.b2 * s.x2 - c.a1 * s.y1 - c.a2 * s.y2
                    s.x2 = s.x1; s.x1 = x; s.y2 = s.y1; s.y1 = y
                    buf[i] = y
                }
            }
            return buf
        }
    }

    private fun median(v: List<Double>): Double = v.sorted()[v.size / 2]

    data class Chroma(val freq: Double, val midi: Int, val name: String, val cents: Double)
    data class Reading(val freq: Double, val index: Int, val cents: Double)

    /** The chromatic reading: the median of the last three clear readings, strings aside. */
    class Chromatic {
        private val recent = ArrayList<Double>()
        private var out: Chroma? = null
        private var last = Double.NEGATIVE_INFINITY
        fun push(reading: Pitch?, t: Double): Chroma? {
            if (reading != null && reading.clarity >= MIN_CLARITY) {
                recent.add(reading.freq); if (recent.size > 3) recent.removeAt(0)
                val f = median(recent)
                val n = noteOf(f)
                out = Chroma(f, n.midi, n.name, n.cents)
                last = t
            } else if (t - last > HOLD_MS) {
                recent.clear(); out = null
            }
            return out
        }
    }

    /** The string reading, filtered; [tuning] = the strings accepted (one when a string is locked). */
    class Stabilizer(private val tuning: List<Int>) {
        private val cands = ArrayList<Double?>()
        private var out: Reading? = null
        private var last = Double.NEGATIVE_INFINITY
        fun push(reading: Pitch?, t: Double): Reading? {
            val ok = reading != null && reading.clarity >= Stable.CLARITY && abs(nearestString(reading.freq, tuning).cents) <= Stable.WINDOW
            cands.add(if (ok) reading!!.freq else null)
            if (cands.size > Stable.OF) cands.removeAt(0)
            val vals = cands.filterNotNull()
            if (ok && vals.size >= Stable.NEED) {
                val m = median(vals)
                val agree = vals.filter { abs(centsBetween(it, m)) <= Stable.AGREE }
                if (agree.size >= Stable.NEED) {
                    val f = median(agree)
                    val s = nearestString(f, tuning)
                    val prev = out
                    val cents = if (prev != null && prev.index == s.index) prev.cents + Stable.SMOOTHING * (s.cents - prev.cents) else s.cents
                    out = Reading(f, s.index, cents)
                    last = t
                    return out
                }
            }
            if (t - last > HOLD_MS) {
                out = null
                if (vals.isEmpty()) cands.clear()
            }
            return out
        }
    }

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
    /** The two readings (TunerCore): chromatic, quick and of any note; and the string's, filtered. */
    private var chroma = TunerCore.Chromatic()
    private var stable = TunerCore.Stabilizer(tuning)
    private var chromatic: TunerCore.Chroma? = null
    private var target: TunerCore.Reading? = null

    @Volatile private var running = false
    private var thread: Thread? = null
    private var record: AudioRecord? = null
    private var track: AudioTrack? = null
    @Volatile private var mutedUntil = 0L

    private lateinit var noteView: TextView
    private lateinit var needle: Needle
    private lateinit var stateView: TextView
    private lateinit var stringsRow: LinearLayout
    private lateinit var chromaNote: TextView
    private lateinit var chromaNeedle: Needle
    private lateinit var chromaNum: TextView

    /** With a string locked the filter accepts only that one. */
    private fun resetStable() {
        stable = TunerCore.Stabilizer(locked?.let { listOf(tuning[it]) } ?: tuning)
        target = null
    }
    /** The string's index in the instrument (with one locked, the filter only knows that one). */
    private fun stringIndex(i: Int) = locked ?: i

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
                    setOnClickListener { instrument = id; locked = null; resetStable(); render() }
                }, LinearLayout.LayoutParams(-2, -2).apply { marginEnd = a.px(6) })
            }
        }.let { android.widget.HorizontalScrollView(a).apply { isHorizontalScrollBarEnabled = false; addView(it) } })

        noteView = a.label("—", 56f, bold = true).apply { gravity = Gravity.CENTER; tag = "tuner-note" }
        body.add(noteView, top = 10)
        needle = Needle().apply { minimumHeight = a.px(40) }
        body.add(needle, top = 6)
        stateView = a.label("", 15f).apply { gravity = Gravity.CENTER; tag = "tuner-state"; minLines = 2 }
        body.add(stateView, top = 8)

        // The chromatic row: label, note, thin needle, cents and Hz.
        chromaNote = a.label("—", 15f, bold = true).apply { gravity = Gravity.CENTER; minWidth = a.px(40) }
        chromaNeedle = Needle(thin = true).apply { minimumHeight = a.px(14) }
        chromaNum = a.label("", 12f, a.col(R.color.n_muted)).apply { gravity = Gravity.END; minWidth = a.px(96) }
        body.add(LinearLayout(a).apply {
            tag = "tuner-chromatic"; gravity = Gravity.CENTER_VERTICAL
            background = rounded(a.col(R.color.n_card), a.px(12), a.px(1), a.col(R.color.n_line))
            setPadding(a.px(10), a.px(6), a.px(10), a.px(6))
            addView(a.label(t("tuner.chromatic"), 12f, a.col(R.color.n_muted)))
            addView(chromaNote, LinearLayout.LayoutParams(-2, -2).apply { marginStart = a.px(8); marginEnd = a.px(8) })
            addView(chromaNeedle, LinearLayout.LayoutParams(0, a.px(14), 1f))
            addView(chromaNum, LinearLayout.LayoutParams(-2, -2).apply { marginStart = a.px(8) })
        }, top = 8)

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

    /** The readings on screen, without rebuilding the sheet. */
    private fun paint() {
        val tg = target
        val current = tg?.let { stringIndex(it.index) }
        val dir = tg?.let { TunerCore.tuneDirection(it.cents) }
        noteView.text = current?.let { TunerCore.noteName(tuning[it]) } ?: "—"
        noteView.setTextColor(activity.col(if (dir == "in") R.color.n_accent else R.color.n_text))
        needle.set(tg?.cents, dir == "in")
        stateView.text = when {
            status != "on" -> ""
            tg == null || current == null -> t("tuner.hint")
            else -> {
                val c = tg.cents.roundToInt()
                t("tuner.string", "n" to (tuning.size - current)) + " · " + t("tuner.$dir") + " · " + (if (c > 0) "+$c" else "$c") + " ¢"
            }
        }
        val ch = chromatic
        chromaNote.text = ch?.name ?: "—"
        chromaNeedle.set(ch?.cents, false)
        chromaNum.text = ch?.let { val c = it.cents.roundToInt(); (if (c > 0) "+$c" else "$c") + " ¢ · " + String.format(java.util.Locale.ROOT, "%.1f", it.freq) + " Hz" } ?: ""
        // The strings: the one that sounds gets the accent outline, the locked one is filled.
        for (i in 0 until stringsRow.childCount) {
            val on = current == i; val isLocked = locked == i
            stringsRow.getChildAt(i).background = rounded(activity.col(if (isLocked) R.color.n_accent else R.color.n_card), activity.px(12),
                activity.px(if (on || isLocked) 2 else 1), activity.col(if (on || isLocked) R.color.n_accent else R.color.n_line))
        }
    }

    private fun pickString(i: Int) {
        locked = if (locked == i) null else i
        resetStable()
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
        chroma = TunerCore.Chromatic(); resetStable(); chromatic = null
        running = true
        status = "on"
        thread = Thread({ listen(rec) }, "songbook-tuner").also { it.start() }
        render()
    }

    fun onPermission(granted: Boolean) {
        if (granted) start() else { status = "denied"; render() }
    }

    /**
     * Reads hops of 1024 samples, passes them through the band filter (the stream is continuous, so
     * the filter keeps its state) and analyzes the last 2048: about 21 readings a second.
     */
    private fun listen(rec: AudioRecord) {
        val window = DoubleArray(WINDOW)
        val hop = FloatArray(HOP)
        val filtered = DoubleArray(HOP)
        val band = TunerCore.BandFilter(RATE.toDouble())
        while (running) {
            var got = 0
            while (got < HOP && running) {
                val r = rec.read(hop, got, HOP - got, AudioRecord.READ_BLOCKING)
                if (r < 0) { main.post { if (running) { stop(); status = "failed"; render() } }; return }
                got += r
            }
            for (i in 0 until HOP) filtered[i] = hop[i].toDouble()
            band.process(filtered)
            System.arraycopy(window, HOP, window, 0, WINDOW - HOP)
            System.arraycopy(filtered, 0, window, WINDOW - HOP, HOP)
            val now = SystemClock.uptimeMillis()
            if (now < mutedUntil) continue
            val p = TunerCore.detectPitch(window, RATE.toDouble())
            main.post { if (running) heard(p, now.toDouble()) }
        }
    }

    private fun heard(p: TunerCore.Pitch?, t: Double) {
        if (SystemClock.uptimeMillis() < mutedUntil) return
        chromatic = chroma.push(p, t)
        target = stable.push(p, t)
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
        mutedUntil = SystemClock.uptimeMillis() + 1600
    }

    /** The app goes to the background: the microphone is let go. */
    fun pause() { if (status == "on") { stop(); render() } }

    private fun stop() {
        running = false
        record?.let { runCatching { it.stop() }; it.release() }
        record = null
        thread = null
        chromatic = null; target = null
        if (status == "on") status = "idle"
    }

    fun close() {
        stop()
        track?.let { runCatching { it.stop() }; it.release() }
        track = null
        if (dialog.isShowing) dialog.dismiss() else onClosed()
    }

    /** The needle: from -50 to +50 cents; the band in the middle is «in tune». */
    private inner class Needle(private val thin: Boolean = false) : View(activity) {
        private var cents: Double? = null
        private var inTune = false
        private val p = Paint(Paint.ANTI_ALIAS_FLAG)
        init { tag = "tuner-needle" }
        fun set(c: Double?, ok: Boolean) { cents = c; inTune = ok; invalidate() }
        override fun onDraw(c: Canvas) {
            val w = width.toFloat(); val h = height.toFloat(); val r = if (thin) h / 2 else activity.px(12).toFloat()
            p.style = Paint.Style.FILL; p.color = activity.col(R.color.n_card2)
            c.drawRoundRect(0f, 0f, w, h, r, r, p)
            p.color = activity.col(R.color.n_accent_soft)
            c.drawRect(w * 0.44f, 0f, w * 0.56f, h, p)
            val x = w * ((50 + (cents ?: 0.0).coerceIn(-50.0, 50.0)) / 100).toFloat()
            p.color = activity.col(if (inTune) R.color.n_accent else R.color.n_muted)
            val nw = activity.px(if (thin) 3 else 4).toFloat()
            val pad = if (thin) 0f else h * 0.1f
            c.drawRoundRect(x - nw / 2, pad, x + nw / 2, h - pad, nw / 2, nw / 2, p)
        }
    }
}
