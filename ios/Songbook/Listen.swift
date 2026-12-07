import AVFoundation
import Foundation

/// Hearing that chords of the song are being played, to start the auto scroll on its own — the
/// PWA's src/lib/listen.js, with the same answers (vectors.json: `listenTemplates`,
/// `listenChroma`, `listenSeq`). The sound is analyzed on the iPhone and never leaves it.
///
/// How: the spectrum (FFT with a Hann window) is folded into the 12 notes (chroma) and compared
/// with each chord's template (its notes with their harmonics). A chord «sounds» if it is in the
/// song, close enough, and no other major or minor chord is clearly closer. It starts when
/// several different chords of the song are heard within a short time.
enum Listen {
    /// The part of the spectrum that is looked at, in Hz.
    static let bandLow = 80.0
    static let bandHigh = 2000.0

    /// Radix-2 FFT in place (n a power of 2).
    static func fft(_ re: inout [Double], _ im: inout [Double]) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { re.swapAt(i, j); im.swapAt(i, j) }
        }
        var len = 2
        while len <= n {
            let ang = -2 * Double.pi / Double(len)
            var i = 0
            while i < n {
                for k in 0..<(len / 2) {
                    let wr = cos(ang * Double(k)), wi = sin(ang * Double(k))
                    let a = i + k, b = a + len / 2
                    let xr = re[b] * wr - im[b] * wi
                    let xi = re[b] * wi + im[b] * wr
                    re[b] = re[a] - xr; im[b] = im[a] - xi
                    re[a] += xr; im[a] += xi
                }
                i += len
            }
            len <<= 1
        }
    }

    /// The magnitudes of a chunk's spectrum (length a power of 2), with a Hann window: n/2 values.
    static func spectrum(_ buf: [Double]) -> [Double] {
        let n = buf.count
        var re = [Double](repeating: 0, count: n), im = [Double](repeating: 0, count: n)
        for i in 0..<n { re[i] = buf[i] * (0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))) }
        fft(&re, &im)
        return (0..<(n / 2)).map { (re[$0] * re[$0] + im[$0] * im[$0]).squareRoot() }
    }

    /// The chroma: the energy of each of the 12 notes (0 = C), normalized to length 1. Only peaks
    /// count (a bin above its neighbours and above 5 % of the highest), each for its nearest note.
    /// Zeros if there is nothing.
    static func chroma(_ mags: [Double], sampleRate: Double, n: Int) -> [Double] {
        var out = [Double](repeating: 0, count: 12)
        let lo = max(1, Int((bandLow * Double(n) / sampleRate).rounded(.up)))
        let hi = min(mags.count - 1, Int((bandHigh * Double(n) / sampleRate).rounded(.down)))
        guard lo <= hi else { return out }
        var top = 0.0
        for k in lo...hi { top = max(top, mags[k]) }
        for k in lo...hi {
            let m = mags[k]
            if m < 0.05 * top || m < mags[k - 1] || m < mags[k + 1] { continue }
            let f = Double(k) * sampleRate / Double(n)
            let midi = Int((69 + 12 * log2(f / 440)).rounded(.toNearestOrAwayFromZero))
            out[((midi % 12) + 12) % 12] += m
        }
        return normalized(out)
    }

    private static func normalized(_ v: [Double]) -> [Double] {
        let len = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return len > 0 ? v.map { $0 / len } : v
    }

    /// What each note gives to each pitch class with its harmonics: the 2nd and 4th fall on the
    /// same note, the 3rd and 6th a fifth up, the 5th a major third up; weights 0.6^(harmonic-1).
    static let harmonics: [(Int, Double)] = [(0, 1), (0, 0.6), (7, 0.36), (0, 0.216), (4, 0.13), (7, 0.078)]

    /// A chord's template: its notes with their harmonics, the bass a bit more; normalized. nil if
    /// it is not a chord.
    static func template(_ name: String) -> [Double]? {
        guard let c = Chords.parse(name) else { return nil }
        let n = Chords.notes(c)
        var t = [Double](repeating: 0, count: 12)
        func add(_ pc: Int, _ w: Double) { for (d, h) in harmonics { t[(pc + d) % 12] += w * h } }
        for pc in n.core { add(pc, 1) }
        add(n.bass, 0.5)
        return normalized(t)
    }

    static func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }

    /// The 24 major and minor chords: with them it checks whether another chord is closer.
    static let triadTemplates: [[Double]] = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
        .flatMap { [$0, $0 + "m"] }.compactMap(template)

    /// What starting on its own asks for.
    static let minScore = 0.75
    static let margin = 0.03
    static let hitsNeeded = 3
    static let distinct = 2
    static let windowMs = 8000.0

    struct Result: Equatable { let heard: String?; let start: Bool }

    /// Listens for the song's chords. `push` gets each reading's chroma (nil without sound) and
    /// says which chord of the song sounds and whether to start.
    final class ChordListener {
        private let song: [(name: String, t: [Double])]
        private let need: Int
        private var hits: [(name: String, t: Double)] = []

        /// `songChords`: the song's chords, already transposed as they are shown.
        init(_ songChords: [String]) {
            var seen = Set<String>(), out: [(String, [Double])] = []
            for name in songChords where !seen.contains(name) {
                seen.insert(name)
                if let t = Listen.template(name) { out.append((name, t)) }
            }
            song = out
            need = min(Listen.distinct, out.count)
        }

        func push(_ c: [Double]?, _ t: Double) -> Result {
            hits.removeAll { t - $0.t > Listen.windowMs }
            guard let c, !song.isEmpty, c.contains(where: { $0 != 0 }) else { return Result(heard: nil, start: false) }
            var best: String?, bestScore = -1.0
            for s in song {
                let sc = Listen.dot(c, s.t)
                if sc > bestScore { bestScore = sc; best = s.name }
            }
            var other = -1.0
            for tt in Listen.triadTemplates { other = max(other, Listen.dot(c, tt)) }
            guard let b = best, bestScore >= Listen.minScore, other - bestScore <= Listen.margin else { return Result(heard: nil, start: false) }
            hits.append((b, t))
            var counts: [String: Int] = [:]
            for h in hits { counts[h.name, default: 0] += 1 }
            let enough = counts.values.filter { $0 >= Listen.hitsNeeded }.count
            return Result(heard: b, start: need > 0 && enough >= need)
        }
    }
}

/// The last 8192 samples from the microphone, written by the audio thread and read by the main one.
private final class ListenRing: @unchecked Sendable {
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

/// Starting the auto scroll on its own (the PWA's autoStart.js): while active it listens to the
/// microphone every 150 ms and calls `onStart` when it hears enough chords of the song.
@MainActor
final class AutoStartEngine: ObservableObject {
    enum Status { case off, listening, denied, failed }
    static let size = 8192

    @Published var status: Status = .off
    /// The chord of the song being heard.
    @Published var heard: String?

    private let engine = AVAudioEngine()
    private let ring = ListenRing(size: AutoStartEngine.size)
    private var sampleRate = 48_000.0
    private var timer: Timer?
    private var listener = Listen.ChordListener([])
    private var generation = 0
    var onStart: () -> Void = {}

    func setChords(_ chords: [String]) { listener = Listen.ChordListener(chords) }

    func open(_ chords: [String]) {
        generation += 1
        let mine = generation
        listener = Listen.ChordListener(chords)
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            Task { @MainActor in
                guard mine == self.generation else { return }
                if granted { self.begin() } else { self.status = .denied }
            }
        }
    }

    private func begin() {
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .mixWithOthers])
            try s.setActive(true)
            // Without a microphone, touching inputNode makes Core Audio abort the app (seen in the
            // simulator on a Mac with no input): ask first.
            guard s.isInputAvailable else { throw SongbookError(description: "no audio input", code: "no-mic") }
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw SongbookError(description: "no audio input", code: "no-mic") }
            sampleRate = format.sampleRate
            ring.clear()
            let ring = ring
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { buf, _ in
                guard let ch = buf.floatChannelData?[0] else { return }
                ring.append(ch, Int(buf.frameLength))
            }
            try engine.start()
        } catch {
            print("songbook: auto start microphone:", error)
            if AVAudioSession.sharedInstance().isInputAvailable { engine.inputNode.removeTap(onBus: 0) }
            status = .failed
            return
        }
        status = .listening
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let s = ring.snapshot() else { return }
        let buf = s.map(Double.init)
        let rms = (buf.reduce(0) { $0 + $1 * $1 } / Double(buf.count)).squareRoot()
        let c = rms >= Tuner.minRms ? Listen.chroma(Listen.spectrum(buf), sampleRate: sampleRate, n: Self.size) : nil
        let r = listener.push(c, Date().timeIntervalSinceReferenceDate * 1000)
        heard = r.heard
        if r.start { close(); onStart() }
    }

    func close() {
        generation += 1
        timer?.invalidate()
        timer = nil
        let wasOn = engine.isRunning
        if wasOn {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        heard = nil
        if status == .listening { status = .off }
        if wasOn {
            do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
            catch { print("songbook: auto start audio session:", error) }
        }
    }
}
