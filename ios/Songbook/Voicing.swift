import Foundation

// Fingerings: where the fingers go for a chord on a fretted instrument. Computed (no table copied
// from anywhere), the SAME search and scoring as the PWA's src/lib/voicing.js.

struct Instrument {
    let id: String
    /// MIDI of each string, from the top of the diagram (4th/6th) to the 1st.
    let tuning: [Int]
    let reentrant: Bool
    let mutes: Bool
}

struct Voicing: Equatable {
    var frets: [Int?]
    var base: Int
    var barre: Int?
}

enum Voicings {
    static let instruments: [String: Instrument] = [
        "guitar": Instrument(id: "guitar", tuning: [40, 45, 50, 55, 59, 64], reentrant: false, mutes: true),
        "ukulele": Instrument(id: "ukulele", tuning: [67, 60, 64, 69], reentrant: true, mutes: false),
        // Venezuelan cuatro: A D F# B, with the A and the B in the same octave (reentrant).
        "cuatro": Instrument(id: "cuatro", tuning: [57, 62, 66, 59], reentrant: true, mutes: false),
    ]
    static let ids = ["guitar", "ukulele", "cuatro"]
    static let maxBase = 10

    private static var cache: [String: [Voicing]] = [:]
    private static let lock = NSLock()

    static func voicings(_ name: String, _ instrumentId: String) -> [Voicing] {
        let key = instrumentId + "|" + name
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        var out: [Voicing] = []
        if let inst = instruments[instrumentId], let chord = Chords.parse(name) {
            out = search(chord, inst, 3)
            if out.isEmpty { out = search(chord, inst, 4) }
        }
        lock.lock(); cache[key] = out; lock.unlock()
        return out
    }

    private typealias Notes = (core: [Int], optional: [Int], bass: Int)

    private static func search(_ chord: Chord, _ inst: Instrument, _ span: Int) -> [Voicing] {
        let notes = Chords.notes(chord)
        let allowed = Set(notes.core + notes.optional)
        let n = inst.tuning.count
        let required = notes.core.count > n ? Array(notes.core.prefix(n)) : notes.core

        // A JS Map: insertion order, and an update keeps the first position.
        var order: [String] = []
        var found: [String: (v: Voicing, score: Double)] = [:]

        for base in 0...maxBase {
            let options: [[Int?]] = inst.tuning.map { open in
                var o: [Int?] = []
                if allowed.contains(open % 12) { o.append(0) }
                var f = max(1, base)
                while f <= base + span {
                    if allowed.contains((open + f) % 12) { o.append(f) }
                    f += 1
                }
                if inst.mutes { o.append(nil) }
                return o
            }
            if options.contains(where: { $0.isEmpty }) { continue }

            var cur = [Int?](repeating: nil, count: n)
            func walk(_ i: Int) {
                if i == n {
                    guard let scored = evaluate(cur, inst, notes, required, span) else { return }
                    let k = cur.map { $0.map(String.init) ?? "" }.joined(separator: ",")
                    if let prev = found[k] {
                        if prev.score > scored.score { found[k] = scored }
                    } else {
                        order.append(k); found[k] = scored
                    }
                    return
                }
                for f in options[i] {
                    cur[i] = f
                    walk(i + 1)
                }
            }
            walk(0)
        }

        struct Ranked { let offset: Int; let score: Double; let v: Voicing }
        var ranked: [Ranked] = []
        for (i, k) in order.enumerated() {
            let x = found[k]!
            ranked.append(Ranked(offset: i, score: x.score, v: x.v))
        }
        // Stable: on a tie, the one found first (JS's sort is stable).
        ranked.sort { a, b in a.score != b.score ? a.score < b.score : a.offset < b.offset }
        return ranked.prefix(6).map { $0.v }
    }

    private static func evaluate(_ frets: [Int?], _ inst: Instrument, _ notes: Notes, _ required: [Int], _ span: Int) -> (v: Voicing, score: Double)? {
        guard let firstPlayed = frets.firstIndex(where: { $0 != nil }) else { return nil }
        var lastPlayed = frets.count - 1
        while frets[lastPlayed] == nil { lastPlayed -= 1 }
        for i in firstPlayed...lastPlayed where frets[i] == nil { return nil }
        let played = lastPlayed - firstPlayed + 1
        if played < min(required.count > 2 ? 4 : 3, frets.count) { return nil }
        let trebleMuted = frets.count - 1 - lastPlayed

        var pcs = Set<Int>()
        var lowest = Int.max
        var lowestPc = -1
        for (i, f) in frets.enumerated() {
            guard let f else { continue }
            let midi = inst.tuning[i] + f
            pcs.insert(midi % 12)
            if midi < lowest { lowest = midi; lowestPc = midi % 12 }
        }
        for r in required where !pcs.contains(r) { return nil }

        let pressed = frets.compactMap { $0 }.filter { $0 > 0 }
        let minF = pressed.min() ?? 0
        let maxF = pressed.max() ?? 0
        if maxF - minF > span { return nil }

        var barre: Int? = nil
        let atMin = pressed.filter { $0 == minF }.count
        if pressed.count > 4 {
            if atMin < 2 || pressed.count - atMin > 3 { return nil }
            let from = frets.firstIndex { $0 == minF }!
            for i in from..<frets.count where frets[i] == 0 { return nil }
            barre = minF
        } else if atMin >= 3 && minF > 0 && pressed.count == 4 && frets.count == 4 && atMin == 4 {
            barre = minF
        }

        var score = 0.0
        score += Double(frets.count - played) * 1.5
        score += Double(trebleMuted) * 1.5
        score += Double(minF) * 0.6
        score += Double(maxF - minF) * 0.5
        score += Double(pressed.count) * 0.3
        score -= Double(frets.filter { $0 == 0 }.count) * 0.3
        score += Double(maxF) * 0.4
        if barre != nil { score += 1 }
        if maxF >= 4 {
            let first = frets.firstIndex { ($0 ?? 0) > 0 } ?? -1
            var last = frets.count - 1
            while last >= 0 && !((frets[last] ?? 0) > 0) { last -= 1 }
            if first + 1 < last { for i in (first + 1)..<last where frets[i] == 0 { score += 1.5 } }
        }
        for o in notes.optional where !pcs.contains(o) { score += 0.4 }
        if !inst.reentrant && lowestPc != notes.bass { score += 6 }

        let base = maxF <= 4 ? 1 : minF
        return (Voicing(frets: frets, base: base, barre: barre), score)
    }
}

/// One of a chord's variants: `own` = the user's own fingering (from smartChord).
struct VoicingOption: Equatable {
    var voicing: Voicing
    var own: Bool
}

extension Voicings {
    private static func sameQuality(_ q: String) -> String { q == "7M" || q == "7+" ? "maj7" : q }

    /// THE VARIANTS OF A CHORD on an instrument — the PWA's `optionsFor`: the user's own
    /// fingering (smartChord), if there is one for that chord and that number of strings, first;
    /// then the generated ones.
    static func options(_ name: String, _ instrumentId: String, _ grips: [Grip] = []) -> [VoicingOption] {
        let list = voicings(name, instrumentId).map { VoicingOption(voicing: $0, own: false) }
        guard let c = Chords.parse(name), let n = instruments[instrumentId]?.tuning.count else { return list }
        guard let g = grips.first(where: { $0.root == c.root && $0.bass == (c.bass ?? c.root)
            && sameQuality($0.quality) == sameQuality(c.quality) && $0.frets.count == n }) else { return list }
        let frets: [Int?] = g.frets.map { $0 < 0 ? nil : $0 }
        let pressed = frets.compactMap { $0 }.filter { $0 > 0 }
        let maxF = pressed.max() ?? 0, minF = pressed.min() ?? 0
        return [VoicingOption(voicing: Voicing(frets: frets, base: maxF <= 4 ? 1 : minF, barre: nil), own: true)] + list
    }

    /// A variant's frets as text, to save it (`x,3,2,0,1,0`) — the PWA's `shapeKey`.
    static func shapeKey(_ frets: [Int?]) -> String {
        frets.map { $0.map(String.init) ?? "x" }.joined(separator: ",")
    }
}
