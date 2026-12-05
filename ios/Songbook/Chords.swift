import Foundation

// Chords: read a name («F#m7b5/E», «Solm», «Cadd9»), transpose it and know its notes.
// The SAME rules as the PWA's src/lib/chords.js (the vectors in SongbookTests check it).

struct Chord: Equatable {
    var root: Int
    var quality: String
    var bass: Int?
    var latin: Bool
    var flat: Bool
}

enum Chords {
    static let sharp = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flatNames = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]
    static let latinSharp = ["Do", "Do#", "Re", "Re#", "Mi", "Fa", "Fa#", "Sol", "Sol#", "La", "La#", "Si"]
    static let latinFlat = ["Do", "Reb", "Re", "Mib", "Mi", "Fa", "Solb", "Sol", "Lab", "La", "Sib", "Si"]

    static let letterPc: [String: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
    static let latinPc: [String: Int] = ["do": 0, "re": 2, "mi": 4, "fa": 5, "sol": 7, "la": 9, "si": 11]

    static let rootPattern = "(Do|Re|Mi|Fa|Sol|La|Si|[A-G])([#♯b♭]?)"
    static let qualityPattern = "((?:maj|min|dim|aug|sus|add|alt|no|omit|M|m|Δ|°|ø|\\+|-|[0-9]|\\(|\\)|#|♯|b|♭|/(?=[0-9]))*)"
    static let chordRe = Re("^\(rootPattern)\(qualityPattern)(?:/\(rootPattern))?$")

    static func pcOf(_ letter: String, _ acc: String) -> Int? {
        let base = letter.u16len == 1 ? letterPc[letter] : latinPc[letter.lowercased()]
        guard let base else { return nil }
        let shift = acc == "#" || acc == "♯" ? 1 : acc == "b" || acc == "♭" ? -1 : 0
        return (base + shift + 12) % 12
    }

    static func parse(_ name: String) -> Chord? {
        let s = name.jsTrim
        if s.isEmpty || s.u16len > 16 { return nil }
        guard let m = chordRe.exec(s) else { return nil }
        let r = m[1] ?? "", racc = m[2] ?? "", quality = m[3] ?? ""
        let opens = quality.filter { $0 == "(" }.count, closes = quality.filter { $0 == ")" }.count
        if opens != closes { return nil }
        if quality.contains("--") { return nil }
        guard let root = pcOf(r, racc) else { return nil }
        var bass: Int? = nil
        if let b = m[4], !b.isEmpty { bass = pcOf(b, m[5] ?? "") }
        return Chord(root: root, quality: quality, bass: bass, latin: r.u16len > 1, flat: racc == "b" || racc == "♭")
    }

    static func isChord(_ s: String) -> Bool { parse(s) != nil }

    static func noteName(_ pc: Int, flat: Bool = false, latin: Bool = false) -> String {
        let table = latin ? (flat ? latinFlat : latinSharp) : (flat ? flatNames : sharp)
        return table[((pc % 12) + 12) % 12]
    }

    static func format(_ c: Chord, flat: Bool? = nil, latin: Bool? = nil) -> String {
        let f = flat ?? c.flat, l = latin ?? c.latin
        var out = noteName(c.root, flat: f, latin: l) + c.quality
        if let b = c.bass { out += "/" + noteName(b, flat: f, latin: l) }
        return out
    }

    static let flatMajor: Set<Int> = [5, 10, 3, 8, 1, 6]
    static let flatMinor: Set<Int> = [2, 7, 0, 5, 10, 3]
    static let minorRe = Re("^(m(?!aj)|min|-)")

    static func isMinor(_ c: Chord) -> Bool { minorRe.test(c.quality) }

    static func prefersFlats(_ tonic: Chord) -> Bool {
        isMinor(tonic) ? flatMinor.contains(tonic.root) : flatMajor.contains(tonic.root)
    }

    static func transpose(_ name: String, _ semitones: Int, flat: Bool? = nil) -> String {
        guard let c = parse(name) else { return name }
        if semitones == 0 { return name }
        var t = c
        t.root = (c.root + semitones + 120) % 12
        t.bass = c.bass.map { ($0 + semitones + 120) % 12 }
        return format(t, flat: flat ?? c.flat, latin: c.latin)
    }

    // MARK: intervals

    private static let alterA = Re("^([0-9]+)([b#+-])$")
    private static let alterB = Re("^([b#+-])([0-9]+)$")

    private static func sign(_ s: String) -> String { s == "+" ? "#" : s == "-" ? "b" : s }

    private static func alter(_ tok0: String) -> String {
        var tok = tok0
        if let m = alterA.exec(tok) { tok = sign(m[2]!) + m[1]! }
        if let m = alterB.exec(tok) { return sign(m[1]!) + m[2]! }
        switch tok {
        case "9", "2": return "add9"
        case "4": return "sus4"
        case "11": return "add11"
        case "6": return "add6"
        case "13": return "add13"
        case "7": return "7"
        case "5": return ""
        default: return tok
        }
    }

    private static let parenRe = Re("\\(([^)]*)\\)")
    private static let slashNumRe = Re("/([0-9]+)")
    private static let splitRe = Re("[,/]")

    static func normalizeQuality(_ quality: String) -> String {
        var q = quality.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
        q = parenRe.replace(q) { g in
            let inner = g[1] ?? ""
            return splitPieces(inner).map { alter($0.jsTrim) }.joined()
        }
        q = slashNumRe.replace(q) { g in alter(g[1] ?? "") }
        q = Re("^(m?)7(M|\\+)").replace(q, all: false) { g in (g[1] ?? "") + "maj7" }
        q = Re("^maj$").replace(q, "")
        q = Re("^(m?)4$").replace(q) { g in (g[1] ?? "") + "sus4" }
        q = Re("^(m?)2$").replace(q) { g in (g[1] ?? "") + "add9" }
        return q
    }

    /// `inner.split(/[,/]/)`.
    private static func splitPieces(_ s: String) -> [String] {
        var out: [String] = []
        var last = 0
        for m in splitRe.matches(s) {
            out.append(s.jsSlice(last, m.range.location))
            last = m.range.location + m.range.length
        }
        out.append(s.jsSlice(last))
        return out
    }

    /// An insertion-ordered set (JS `Set`): the order of `core` decides which notes a 4-string
    /// instrument keeps.
    struct OrderedSet {
        private(set) var items: [Int] = []
        mutating func add(_ v: Int) { if !items.contains(v) { items.append(v) } }
        mutating func delete(_ v: Int) { items.removeAll { $0 == v } }
        func has(_ v: Int) -> Bool { items.contains(v) }
    }

    static func intervals(_ quality: String) -> (core: [Int], optional: [Int]) {
        var q = normalizeQuality(quality)
        var core = OrderedSet(); core.add(0)
        var optional = OrderedSet()
        var third = 4, fifth = 7
        var fifthCore = false
        var seventh: Int? = nil

        func take(_ pattern: String) -> Bool {
            guard let m = Re(pattern).firstMatch(q) else { return false }
            q = q.jsSlice(0, m.range.location) + q.jsSlice(m.range.location + m.range.length)
            return true
        }

        if take("^(5)$") { return ([0, 7], []) }
        if take("^ø7?") { third = 3; fifth = 6; fifthCore = true; seventh = 10 }
        else if take("^(dim|°)") {
            third = 3; fifth = 6; fifthCore = true
            if take("^7") { seventh = 9 }
        } else if take("^(aug|\\+)") { fifth = 8; fifthCore = true }
        else if take("^(min|m(?!aj)|-(?=[0-9]|$|maj|M))") { third = 3 }

        var major7 = false
        if take("^(maj|M|Δ|7M)") { major7 = true }
        let ext: Int? = take("^13") ? 13 : take("^11") ? 11 : take("^9") ? 9 : take("^7") ? 7 : take("^6/?9") ? 69 : take("^6") ? 6 : nil
        if major7 && ext == nil { seventh = 11 }
        if ext == 7 || ext == 9 || ext == 11 || ext == 13 {
            if seventh == nil { seventh = major7 ? 11 : 10 }
        }
        if ext == 6 { core.add(9) }
        if ext == 69 { core.add(9); core.add(2) }
        if ext == 9 { optional.add(2) }
        if ext == 11 { optional.add(2); core.add(5) }
        if ext == 13 { optional.add(2); core.add(9) }

        if take("sus2") { third = 2 }
        else if take("sus4?") { third = 5 }
        while true {
            if take("add9|add2") { core.add(2) }
            else if take("add11|add4") { core.add(5) }
            else if take("add13|add6") { core.add(9) }
            else if take("(b|-)5") { fifth = 6; fifthCore = true }
            else if take("(#|\\+)5") { fifth = 8; fifthCore = true }
            else if take("(b|-)9") { optional.delete(2); core.add(1) }
            else if take("(#|\\+)9") { optional.delete(2); core.add(3) }
            else if take("(#|\\+)11") { core.add(6) }
            else if take("(b|-)13") { core.add(8) }
            else if take("(no3|omit3)") { third = -1 }
            else if take("alt") { core.add(1); core.add(8) }
            else { break }
        }
        if third >= 0 { core.add(third) }
        if let s = seventh { core.add(s) }
        if fifthCore { core.add(fifth) } else { optional.add(fifth) }
        for c in core.items { optional.delete(c) }
        return (core.items, optional.items)
    }

    static func notes(_ c: Chord) -> (core: [Int], optional: [Int], bass: Int) {
        let iv = intervals(c.quality)
        var coreAbs = iv.core.map { (c.root + $0) % 12 }
        if let b = c.bass, !coreAbs.contains(b) { coreAbs.append(b) }
        return (coreAbs, iv.optional.map { (c.root + $0) % 12 }, c.bass ?? c.root)
    }
}
