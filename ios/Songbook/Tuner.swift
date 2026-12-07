import AVFoundation
import SwiftUI

/// The tuner's core: from a piece of sound to a frequency, and from the frequency to the note and
/// the string — the PWA's src/lib/tuner.js, the same golden vectors (`vectors.json`, `tuner`).
/// The sound is analyzed on the iPhone and never leaves it.
///
/// The frequency comes from McLeod's method (NSDF): the normalized autocorrelation, and of its
/// maxima the first that reaches 90 % of the highest. So it does not mistake the note for its
/// octave even when the harmonics weigh more than the fundamental, as in a string.
enum Tuner {
    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let minHz = 60.0
    static let maxHz = 1000.0
    /// Below this volume (RMS) it is silence.
    static let minRms = 0.01
    /// Below this clarity (0-1) it is not a note.
    static let minClarity = 0.75
    /// How many cents off a string still counts as in tune.
    static let inTuneCents = 5.0

    struct Pitch: Equatable { let freq: Double; let clarity: Double }

    static func detectPitch(_ buf: [Double], sampleRate: Double) -> Pitch? {
        let n = buf.count
        if n == 0 { return nil }
        return buf.withUnsafeBufferPointer { b -> Pitch? in
            var sum = 0.0
            for i in 0..<n { sum += b[i] * b[i] }
            if (sum / Double(n)).squareRoot() < minRms { return nil }

            let minLag = Int((sampleRate / maxHz).rounded(.down))
            let maxLag = min(Int((sampleRate / minHz).rounded(.up)), n - 1)
            var nsdf = [Double](repeating: 0, count: maxLag + 2)
            var tau = 0
            while tau <= maxLag + 1 && tau < n {
                var acf = 0.0, m = 0.0
                var i = 0
                while i + tau < n {
                    let a = b[i], c = b[i + tau]
                    acf += a * c
                    m += a * a + c * c
                    i += 1
                }
                nsdf[tau] = m > 0 ? (2 * acf) / m : 0
                tau += 1
            }

            // One maximum per positive stretch, from the first zero crossing.
            var peaks: [Int] = []
            tau = 1
            while tau <= maxLag && nsdf[tau] > 0 { tau += 1 }
            while tau <= maxLag {
                while tau <= maxLag && nsdf[tau] <= 0 { tau += 1 }
                var best = -1
                while tau <= maxLag && nsdf[tau] > 0 {
                    if best < 0 || nsdf[tau] > nsdf[best] { best = tau }
                    tau += 1
                }
                if best >= minLag { peaks.append(best) }
            }
            if peaks.isEmpty { return nil }

            let highest = peaks.map { nsdf[$0] }.max() ?? 0
            guard let pick = peaks.first(where: { nsdf[$0] >= 0.9 * highest }), highest >= minClarity else { return nil }

            // The maximum between samples, with a parabola through the three points.
            let y0 = nsdf[pick - 1], y1 = nsdf[pick], y2 = nsdf[pick + 1]
            let den = y0 - 2 * y1 + y2
            let shift = den != 0 ? (0.5 * (y0 - y2)) / den : 0
            return Pitch(freq: sampleRate / (Double(pick) + shift), clarity: y1)
        }
    }

    static func midiToFreq(_ midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }

    /// Cents from `freq` to `ref` (positive = sharper).
    static func centsBetween(_ freq: Double, _ ref: Double) -> Double { 1200 * log2(freq / ref) }

    /// «E2», «C#4».
    static func noteName(_ midi: Int) -> String {
        noteNames[((midi % 12) + 12) % 12] + String(Int((Double(midi) / 12).rounded(.down)) - 1)
    }

    static func noteOf(_ freq: Double) -> (midi: Int, name: String, cents: Double) {
        let exact = 69 + 12 * log2(freq / 440)
        let midi = Int(exact.rounded())
        return (midi, noteName(midi), (exact - Double(midi)) * 100)
    }

    /// The closest string to a frequency and how far it is.
    static func nearestString(_ freq: Double, _ tuning: [Int]) -> (index: Int, cents: Double) {
        var index = 0, cents = Double.infinity
        for (i, midi) in tuning.enumerated() {
            let c = centsBetween(freq, midiToFreq(midi))
            if abs(c) < abs(cents) { index = i; cents = c }
        }
        return (index, cents)
    }

    enum Direction: String { case inTune = "in", up, down }

    static func direction(_ cents: Double) -> Direction {
        abs(cents) <= inTuneCents ? .inTune : cents < 0 ? .up : .down
    }

    /// A test tone: the sum of the harmonics of `freq` (same formula, same order as the PWA's).
    static func synth(_ freq: Double, _ sampleRate: Double, _ n: Int, _ harmonics: [Double]) -> [Double] {
        (0..<n).map { i in
            var v = 0.0
            for (k, a) in harmonics.enumerated() { v += a * sin((2 * Double.pi * freq * Double(k + 1) * Double(i)) / sampleRate) }
            return 0.3 * v
        }
    }

    // MARK: Against noise
    // Two readings: the CHROMATIC one (any note, fast, lightly filtered: to see what plays even when
    // it is far off) and the STRING one (filtered: only notes near a string, clear and repeated, and
    // a smoothed needle). Before that, the sound goes through a band filter that removes the low hum
    // and the high hiss.

    /// The band let through, in Hz.
    static let bandLow = 60.0
    static let bandHigh = 1500.0

    struct Biquad { let b0, b1, b2, a1, a2: Double }

    /// Second-order filter coefficients (RBJ, Butterworth with Q = 1/√2), normalized.
    static func biquad(lowpass: Bool, _ f0: Double, _ sampleRate: Double) -> Biquad {
        let w = (2 * Double.pi * f0) / sampleRate
        let c = cos(w)
        let alpha = sin(w) / (2 * 0.5.squareRoot())
        let a0 = 1 + alpha
        let b1 = lowpass ? 1 - c : -(1 + c)
        let b0 = lowpass ? (1 - c) / 2 : (1 + c) / 2
        return Biquad(b0: b0 / a0, b1: b1 / a0, b2: b0 / a0, a1: (-2 * c) / a0, a2: (1 - alpha) / a0)
    }

    /// The band filter for a continuous stream (high-pass, then low-pass). It keeps its state between
    /// calls: the samples must come in order, without gaps.
    final class BandFilter {
        private struct Stage { let c: Biquad; var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0 }
        private var stages: [Stage]
        init(sampleRate: Double) {
            stages = [Stage(c: Tuner.biquad(lowpass: false, Tuner.bandLow, sampleRate)),
                      Stage(c: Tuner.biquad(lowpass: true, Tuner.bandHigh, sampleRate))]
        }
        func process(_ buf: inout [Double]) {
            for k in stages.indices {
                var s = stages[k]
                let c = s.c
                for i in buf.indices {
                    let x = buf[i]
                    let y = c.b0 * x + c.b1 * s.x1 + c.b2 * s.x2 - c.a1 * s.y1 - c.a2 * s.y2
                    s.x2 = s.x1; s.x1 = x; s.y2 = s.y1; s.y1 = y
                    buf[i] = y
                }
                stages[k] = s
            }
        }
    }

    static func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }

    /// How long the last reading is held after the string stops, in ms.
    static let holdMs = 1200.0

    struct ChromaticReading: Equatable { let freq: Double; let midi: Int; let name: String; let cents: Double }

    /// The chromatic reading: the median of the last three clear readings, regardless of strings.
    final class Chromatic {
        private var recent: [Double] = []
        private var out: ChromaticReading?
        private var last = -Double.infinity
        func push(_ r: Pitch?, _ t: Double) -> ChromaticReading? {
            if let r, r.clarity >= Tuner.minClarity {
                recent.append(r.freq)
                if recent.count > 3 { recent.removeFirst() }
                let f = Tuner.median(recent)
                let n = Tuner.noteOf(f)
                out = ChromaticReading(freq: f, midi: n.midi, name: n.name, cents: n.cents)
                last = t
            } else if t - last > Tuner.holdMs {
                recent = []
                out = nil
            }
            return out
        }
    }

    /// What the string reading asks for (the PWA's STABLE).
    static let stableClarity = 0.8
    static let stableWindow = 350.0
    static let stableAgree = 40.0
    static let stableNeed = 4
    static let stableOf = 7
    static let stableSmoothing = 0.2

    struct StableReading: Equatable { let freq: Double; let index: Int; let cents: Double }

    /// The string reading, filtered: drops what is not clear, not near a string or not repeated;
    /// smooths the needle while it stays on the same string. `tuning`: the strings accepted (one
    /// when a string is locked).
    final class Stabilizer {
        private let tuning: [Int]
        private var cands: [Double?] = []
        private var out: StableReading?
        private var last = -Double.infinity
        init(_ tuning: [Int]) { self.tuning = tuning }
        func push(_ r: Pitch?, _ t: Double) -> StableReading? {
            var ok = false
            if let r, r.clarity >= Tuner.stableClarity, abs(Tuner.nearestString(r.freq, tuning).cents) <= Tuner.stableWindow { ok = true }
            cands.append(ok ? r?.freq : nil)
            if cands.count > Tuner.stableOf { cands.removeFirst() }
            let vals = cands.compactMap { $0 }
            if ok && vals.count >= Tuner.stableNeed {
                let m = Tuner.median(vals)
                let agree = vals.filter { abs(Tuner.centsBetween($0, m)) <= Tuner.stableAgree }
                if agree.count >= Tuner.stableNeed {
                    let f = Tuner.median(agree)
                    let s = Tuner.nearestString(f, tuning)
                    let cents = (out.map { $0.index == s.index } ?? false) ? out!.cents + Tuner.stableSmoothing * (s.cents - out!.cents) : s.cents
                    out = StableReading(freq: f, index: s.index, cents: cents)
                    last = t
                    return out
                }
            }
            if t - last > Tuner.holdMs {
                out = nil
                if vals.isEmpty { cands = [] }
            }
            return out
        }
    }
}

/// The last 2048 samples from the microphone, written by the audio thread and read by the main one.
private final class SampleRing: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    let size: Int
    init(size: Int) { self.size = size }

    /// The band filter runs here, on the continuous stream, so its state carries across buffers.
    var filter: Tuner.BandFilter?

    func append(_ p: UnsafePointer<Float>, _ count: Int) {
        lock.lock(); defer { lock.unlock() }
        var chunk = UnsafeBufferPointer(start: p, count: count).map(Double.init)
        filter?.process(&chunk)
        samples.append(contentsOf: chunk.map(Float.init))
        if samples.count > size { samples.removeFirst(samples.count - size) }
    }

    func snapshot() -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        return samples.count == size ? samples : nil
    }

    func clear() { lock.lock(); samples = []; lock.unlock() }
}

/// The microphone and the reference tone, with AVAudioEngine. ~20 readings a second through the
/// band filter, then the two readings (chromatic and string).
@MainActor
final class TunerEngine: ObservableObject {
    enum Status { case idle, starting, on, denied, failed }

    @Published var status: Status = .idle
    @Published var chromatic: Tuner.ChromaticReading?
    /// The string reading; with a locked string its index is 0 (the only one it knows).
    @Published var stable: Tuner.StableReading?

    private let engine = AVAudioEngine()
    private let ring = SampleRing(size: 2048)
    private var sampleRate = 48_000.0
    private var timer: Timer?
    private var chroma = Tuner.Chromatic()
    private var stabilizer = Tuner.Stabilizer([])
    private var targets: [Int] = []
    /// While the reference note plays nothing is heard: the mic would pick it up from the speaker.
    private var mutedUntil = Date.distantPast
    private var tone: AVAudioPlayerNode?
    private var toneEngine: AVAudioEngine?

    func start() {
        status = .starting
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            Task { @MainActor in
                if granted { self.begin() } else { self.status = .denied }
            }
        }
    }

    private func begin() {
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try s.setActive(true)
            // Without a microphone, touching inputNode makes Core Audio abort the app: ask first.
            guard s.isInputAvailable else { throw SongbookError(description: "no audio input", code: "no-mic") }
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw SongbookError(description: "no audio input", code: "no-mic") }
            sampleRate = format.sampleRate
            ring.clear()
            ring.filter = Tuner.BandFilter(sampleRate: sampleRate)
            let ring = ring
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { buf, _ in
                guard let ch = buf.floatChannelData?[0] else { return }
                ring.append(ch, Int(buf.frameLength))
            }
            try engine.start()
        } catch {
            print("songbook: tuner microphone:", error)
            if AVAudioSession.sharedInstance().isInputAvailable { engine.inputNode.removeTap(onBus: 0) }
            status = .failed
            return
        }
        chroma = Tuner.Chromatic()
        setTargets(targets)
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.listen() }
        }
        status = .on
    }

    private func listen() {
        let now = Date()
        if now < mutedUntil { return }
        guard let s = ring.snapshot() else { return }
        let p = Tuner.detectPitch(s.map(Double.init), sampleRate: sampleRate)
        let ms = now.timeIntervalSinceReferenceDate * 1000
        chromatic = chroma.push(p, ms)
        stable = stabilizer.push(p, ms)
    }

    /// The strings the string reading accepts: all of the instrument, or the locked one.
    func setTargets(_ t: [Int]) {
        targets = t
        stabilizer = Tuner.Stabilizer(t)
        stable = nil
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        chromatic = nil
        stable = nil
        if status != .denied && status != .failed { status = .idle }
        if toneEngine == nil { deactivate() }
    }

    private func deactivate() {
        do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        catch { print("songbook: tuner audio session:", error) }
    }

    /// The reference note, 1.5 s, a triangle wave with a short attack and a fade.
    func playTone(_ f: Double) {
        mutedUntil = Date().addingTimeInterval(1.6)
        let s = AVAudioSession.sharedInstance()
        do {
            if status != .on { try s.setCategory(.playback, mode: .default); try s.setActive(true) }
            let e = toneEngine ?? AVAudioEngine()
            let node = tone ?? AVAudioPlayerNode()
            if toneEngine == nil {
                e.attach(node)
                e.connect(node, to: e.mainMixerNode, format: nil)
                toneEngine = e; tone = node
            }
            let format = e.mainMixerNode.outputFormat(forBus: 0)
            let sr = format.sampleRate
            let frames = AVAudioFrameCount(sr * 1.5)
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: sr, channels: format.channelCount),
                  let buf = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: frames) else { return }
            buf.frameLength = frames
            for i in 0..<Int(frames) {
                let t = Double(i) / sr
                let phase = (f * t).truncatingRemainder(dividingBy: 1)
                let tri = 4 * abs(phase - 0.5) - 1
                let env = min(1, t / 0.03) * exp(-3 * t)
                let v = Float(0.3 * tri * env)
                for c in 0..<Int(mono.channelCount) { buf.floatChannelData?[c][i] = v }
            }
            if !e.isRunning { try e.start() }
            node.stop()
            node.scheduleBuffer(buf) { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.toneEngine?.stop()
                    if let n = self.tone { self.toneEngine?.detach(n) }
                    self.toneEngine = nil; self.tone = nil
                    if self.status != .on { self.deactivate() }
                }
            }
            node.play()
        } catch {
            print("songbook: tuner tone:", error)
        }
    }
}

/// The tuner sheet — the PWA's Tuner.vue: instrument, big note, needle of ±50 cents, the strings
/// (a tap locks one and plays its note), Listen/Stop.
struct TunerSheet: View {
    @StateObject private var engine = TunerEngine()
    @Environment(\.dismiss) private var dismiss
    @State private var instrument: String
    /// The string locked by tapping it; nil = whichever plays.
    @State private var locked: Int?

    init(instrument: String) { _instrument = State(initialValue: instrument) }

    private var tuning: [Int] { Voicings.instruments[instrument]?.tuning ?? [] }

    /// The strings the filter accepts: all, or only the locked one.
    private var targets: [Int] {
        if let l = locked, tuning.indices.contains(l) { return [tuning[l]] }
        return tuning
    }

    /// The string reading, with its index in the instrument.
    private var target: (index: Int, cents: Double)? {
        guard let r = engine.stable, !tuning.isEmpty else { return nil }
        let i = locked ?? r.index
        return tuning.indices.contains(i) ? (i, r.cents) : nil
    }

    var body: some View {
        let target = target
        let dir = target.map { Tuner.direction($0.cents) }
        let inTune = dir == .inTune
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Text(t("tuner.title")).font(.title2.weight(.bold)).foregroundColor(Palette.text)
                    Spacer()
                    Button(t("tuner.close")) { close() }.buttonStyle(Pill(small: true)).accessibilityIdentifier("tuner-close")
                }
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(Voicings.ids, id: \.self) { id in
                        let on = instrument == id
                        Button { instrument = id; locked = nil; engine.setTargets(targets) } label: {
                            Text(t("instruments.\(id)")).font(.subheadline)
                                .foregroundColor(on ? Palette.onAccent : Palette.text)
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(Capsule().fill(on ? Palette.accent : Color.clear))
                                .overlay(Capsule().stroke(on ? Palette.accent : Palette.line))
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("tuner-instrument-\(id)")
                    }
                }
                Text(target.map { Tuner.noteName(tuning[$0.index]) } ?? "—")
                    .font(.system(size: 56, weight: .bold)).foregroundColor(inTune ? Palette.accent : Palette.text)
                    .accessibilityIdentifier("tuner-note")
                meter(target?.cents, inTune: inTune)
                Group {
                    if engine.status != .on { Text(" ") }
                    else if let target, let dir {
                        Text("\(t("tuner.string", ["n": tuning.count - target.index])) · \(t("tuner.\(dir.rawValue)")) ")
                            .foregroundColor(Palette.text)
                        + Text("· \(target.cents > 0 ? "+" : "")\(Int(target.cents.rounded())) ¢")
                            .foregroundColor(Palette.muted)
                    } else { Text(t("tuner.hint")).foregroundColor(Palette.text) }
                }
                .font(.subheadline).multilineTextAlignment(.center).accessibilityIdentifier("tuner-state")
                chromaticRow
                HStack(spacing: 6) {
                    ForEach(Array(tuning.enumerated()), id: \.offset) { i, midi in
                        let isLocked = locked == i
                        Button { pick(i) } label: {
                            VStack(spacing: 2) {
                                Text(Tuner.noteName(midi)).font(.subheadline.weight(.bold))
                                Text("\(tuning.count - i)").font(.caption2).opacity(0.8)
                            }
                            .foregroundColor(isLocked ? Palette.onAccent : Palette.text)
                            .frame(minWidth: 46).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 12).fill(isLocked ? Palette.accent : Palette.card))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(target?.index == i || isLocked ? Palette.accent : Palette.line))
                        }
                        .buttonStyle(.plain).accessibilityLabel(t("tuner.string", ["n": tuning.count - i]) + " " + Tuner.noteName(midi))
                        .accessibilityAddTraits(isLocked ? .isSelected : []).accessibilityIdentifier("tuner-string-\(i)")
                    }
                }
                Text(locked == nil ? t("tuner.reference") : t("tuner.lockedHint"))
                    .font(.footnote).foregroundColor(Palette.muted).multilineTextAlignment(.center)
                if engine.status == .denied {
                    Text(t("tuner.denied")).font(.footnote).foregroundColor(Palette.danger).multilineTextAlignment(.center)
                } else if engine.status == .failed {
                    Text(t("tuner.noMic")).font(.footnote).foregroundColor(Palette.danger).multilineTextAlignment(.center)
                }
                if engine.status == .on {
                    Button(t("tuner.stop")) { engine.stop() }.buttonStyle(Pill()).accessibilityIdentifier("tuner-stop")
                } else {
                    Button(t("tuner.start")) { engine.start() }.buttonStyle(Pill(filled: true))
                        .disabled(engine.status == .starting).accessibilityIdentifier("tuner-start")
                }
                Text(t("tuner.private")).font(.footnote).foregroundColor(Palette.muted).multilineTextAlignment(.center)
            }
            .padding(20)
        }
        .background(Palette.bg.ignoresSafeArea())
        .onAppear { engine.setTargets(targets) }
        .onDisappear { engine.stop() }
        .accessibilityIdentifier("tuner")
    }

    /// The chromatic reading: any note, fast; next to the filtered one above.
    private var chromaticRow: some View {
        let c = engine.chromatic
        return HStack(spacing: 8) {
            Text(t("tuner.chromatic")).font(.caption).foregroundColor(Palette.muted)
            Text(c?.name ?? "—").font(.subheadline.weight(.bold)).foregroundColor(Palette.text).frame(minWidth: 36)
                .accessibilityIdentifier("tuner-chromatic-note")
            GeometryReader { g in
                let w = g.size.width
                let x = w * (50 + max(-50, min(50, c?.cents ?? 0))) / 100
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.card2)
                    Rectangle().fill(Palette.accent.opacity(0.18)).frame(width: w * 0.12).offset(x: w * 0.44)
                    Rectangle().fill(Palette.muted).frame(width: 3).offset(x: x - 1.5)
                }
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Palette.line))
            }
            .frame(height: 14).accessibilityHidden(true)
            Text(c.map { "\($0.cents > 0 ? "+" : "")\(Int($0.cents.rounded())) ¢ · \(String(format: "%.1f", $0.freq)) Hz" } ?? "")
                .font(.caption).foregroundColor(Palette.muted).frame(minWidth: 96, alignment: .trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line))
    }

    /// From -50 to +50 cents; the band in the middle is «in tune».
    private func meter(_ cents: Double?, inTune: Bool) -> some View {
        GeometryReader { g in
            let w = g.size.width
            let x = w * (50 + max(-50, min(50, cents ?? 0))) / 100
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 12).fill(Palette.card2)
                Rectangle().fill(Palette.accent.opacity(0.18)).frame(width: w * 0.12).offset(x: w * 0.44)
                RoundedRectangle(cornerRadius: 2).fill(inTune ? Palette.accent : Palette.muted)
                    .frame(width: 4, height: g.size.height * 0.8).offset(x: x - 2)
                    .animation(.linear(duration: 0.12), value: x)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line))
        }
        .frame(height: 40)
        .accessibilityHidden(true)
    }

    private func pick(_ i: Int) {
        locked = locked == i ? nil : i
        engine.setTargets(targets)
        if let l = locked { engine.playTone(Tuner.midiToFreq(tuning[l])) }
    }

    private func close() {
        engine.stop()
        dismiss()
    }
}
