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
    static let minClarity = 0.8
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
}

/// The last 2048 samples from the microphone, written by the audio thread and read by the main one.
private final class SampleRing: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    let size: Int
    init(size: Int) { self.size = size }

    func append(_ p: UnsafePointer<Float>, _ count: Int) {
        lock.lock(); defer { lock.unlock() }
        samples.append(contentsOf: UnsafeBufferPointer(start: p, count: count))
        if samples.count > size { samples.removeFirst(samples.count - size) }
    }

    func snapshot() -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        return samples.count == size ? samples : nil
    }

    func clear() { lock.lock(); samples = []; lock.unlock() }
}

/// The microphone and the reference tone, with AVAudioEngine. ~20 readings a second, the median
/// of the last 5 so the needle does not shake.
@MainActor
final class TunerEngine: ObservableObject {
    enum Status { case idle, starting, on, denied, failed }

    @Published var status: Status = .idle
    /// The last good reading, held a moment after the string stops.
    @Published var freq: Double?

    private let engine = AVAudioEngine()
    private let ring = SampleRing(size: 2048)
    private var sampleRate = 48_000.0
    private var timer: Timer?
    private var recent: [Double] = []
    private var lastHeard = Date.distantPast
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
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw SongbookError(description: "no audio input", code: "no-mic") }
            sampleRate = format.sampleRate
            ring.clear()
            let ring = ring
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { buf, _ in
                guard let ch = buf.floatChannelData?[0] else { return }
                ring.append(ch, Int(buf.frameLength))
            }
            try engine.start()
        } catch {
            print("songbook: tuner microphone:", error)
            engine.inputNode.removeTap(onBus: 0)
            status = .failed
            return
        }
        recent = []
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.listen() }
        }
        status = .on
    }

    private func listen() {
        let now = Date()
        if now < mutedUntil { return }
        guard let s = ring.snapshot() else { return }
        if let p = Tuner.detectPitch(s.map(Double.init), sampleRate: sampleRate) {
            recent.append(p.freq)
            if recent.count > 5 { recent.removeFirst() }
            let sorted = recent.sorted()
            freq = sorted[sorted.count / 2]
            lastHeard = now
        } else if now.timeIntervalSince(lastHeard) > 1.2 {
            recent = []
            freq = nil
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        freq = nil
        if status != .denied && status != .failed { status = .idle }
        if toneEngine == nil { deactivate() }
    }

    private func deactivate() {
        do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        catch { print("songbook: tuner audio session:", error) }
    }

    /// The reference note, 1.5 s, a triangle wave with a short attack and a fade.
    func playTone(_ f: Double) {
        recent = []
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

    private var target: (index: Int, cents: Double)? {
        guard let f = engine.freq, !tuning.isEmpty else { return nil }
        if let l = locked, tuning.indices.contains(l) { return (l, Tuner.centsBetween(f, Tuner.midiToFreq(tuning[l]))) }
        return Tuner.nearestString(f, tuning)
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
                        Button { instrument = id; locked = nil } label: {
                            Text(t("instruments.\(id)")).font(.subheadline)
                                .foregroundColor(on ? Palette.onAccent : Palette.text)
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(Capsule().fill(on ? Palette.accent : Color.clear))
                                .overlay(Capsule().stroke(on ? Palette.accent : Palette.line))
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("tuner-instrument-\(id)")
                    }
                }
                Text(engine.freq.map { Tuner.noteOf($0).name } ?? "—")
                    .font(.system(size: 56, weight: .bold)).foregroundColor(inTune ? Palette.accent : Palette.text)
                    .accessibilityIdentifier("tuner-note")
                meter(target?.cents, inTune: inTune)
                Group {
                    if engine.status != .on { Text(" ") }
                    else if let target, let dir {
                        let s = tuning[target.index]
                        Text("\(t("tuner.string", ["n": tuning.count - target.index])) (\(Tuner.noteName(s))) · \(t("tuner.\(dir.rawValue)")) ")
                            .foregroundColor(Palette.text)
                        + Text("· \(target.cents > 0 ? "+" : "")\(Int(target.cents.rounded())) ¢ · \(String(format: "%.1f", engine.freq ?? 0)) Hz")
                            .foregroundColor(Palette.muted)
                    } else { Text(t("tuner.hint")).foregroundColor(Palette.text) }
                }
                .font(.subheadline).multilineTextAlignment(.center).accessibilityIdentifier("tuner-state")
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
        .onDisappear { engine.stop() }
        .accessibilityIdentifier("tuner")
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
        if let l = locked { engine.playTone(Tuner.midiToFreq(tuning[l])) }
    }

    private func close() {
        engine.stop()
        dismiss()
    }
}
