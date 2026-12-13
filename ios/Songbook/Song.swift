import Foundation

// A song's text → lines to draw. The SAME rules as the PWA's src/lib/song.js: the text is kept
// as it arrives (chords over the lyrics, or ChordPro with [C] inside) and read when drawn.

struct Segment: Equatable {
    var chord: String?
    var text: String
    var ann: Bool = false
}

enum Line: Equatable {
    case section(String)
    case pair([Segment])
    case chords([Segment])
    case lyric(String)
    case tab(String)
    case blank
}

struct ParsedSong: Equatable {
    var lines: [Line]
    var chords: [String]
}

enum SongText {
    static let annotation = Re("^(\\(.*\\)|[x×][0-9]+|[0-9]+[x×]|[|\\-/.:*%~>]+|N\\.?C\\.?|riff|[0-9]+)$", [.caseInsensitive])
    static let tokenRe = Re("\\([^)]*\\)|\\||[^\\s|]+")

    static func tokens(_ line: String) -> [(text: String, col: Int)] {
        let ns = line as NSString
        return tokenRe.matches(line).map { (ns.substring(with: $0.range), $0.range.location) }
    }

    static func isChordLine(_ line: String) -> Bool {
        var chords = 0
        for t in tokens(line) {
            if Chords.parse(t.text) != nil { chords += 1 }
            else if !annotation.test(t.text) { return false }
        }
        return chords > 0
    }

    static let tabHead = Re("^\\s*[A-Ga-g][#b]?\\s?[|:-]")
    static let tabBare = Re("^[\\s|\\-0-9hpbrxstv~/\\\\().*^<>=:]+$", [.caseInsensitive])
    /// With the string's name («e|--0--») or without it («|--0--|»). The dashes go together:
    /// «C - G - Am - F - C» are chords.
    static func isTabLine(_ line: String) -> Bool {
        guard line.contains("--"), line.filter({ $0 == "-" }).count >= 4 else { return false }
        return tabHead.test(line) || (line.contains("|") && tabBare.test(line))
    }

    static let tabPart = Re("^\\s*(parte|part)\\s+[0-9]+(\\s+(de|of)\\s+[0-9]+)?\\s*$", [.caseInsensitive])
    /// The lines that go away when the tablature is hidden (their indexes): the tablature, its «part»
    /// label, and the headings and gaps left empty. Never chords or lyrics. Indexes, because a chord's
    /// variant is saved by its place in the song. Empty = the song has no tablature.
    static func tabLines(_ lines: [Line]) -> Set<Int> {
        var hidden = Set<Int>()
        var start = 0
        for end in stride(from: 1, through: lines.count, by: 1) {
            if end < lines.count { guard case .section = lines[end] else { continue } }
            let range = start..<end
            start = end
            guard range.contains(where: { if case .tab = lines[$0] { return true } else { return false } }) else { continue }
            var rest = false
            for i in range {
                switch lines[i] {
                case .tab: hidden.insert(i)
                case .lyric(let text) where tabPart.test(text): hidden.insert(i)
                case .blank, .section: break
                default: rest = true
                }
            }
            if !rest { hidden.formUnion(range) }
        }
        if hidden.isEmpty { return hidden }
        var gap = true
        for (i, l) in lines.enumerated() where !hidden.contains(i) {
            if l == .blank && gap { hidden.insert(i) }
            gap = l == .blank
        }
        return hidden
    }

    static let section = Re("^\\s*\\[([^\\]]{1,40})\\]\\s*(.*)$")
    static let directive = Re("^\\s*\\{([^}:]*)(?::\\s*([^}]*))?\\}\\s*$")
    static let inlineChord = Re("\\[([^\\]]{1,16})\\]")
    static let startOf = Re("^start_of_")

    static func isInlineChordPro(_ line: String) -> Bool {
        let ns = line as NSString
        let all = inlineChord.matches(line)
        if all.isEmpty { return false }
        return all.allSatisfy { Chords.parse(ns.substring(with: $0.range(at: 1))) != nil }
    }

    static func inlineSegments(_ line: String) -> [Segment] {
        let ns = line as NSString
        var segs: [Segment] = []
        var last = 0
        var chord: String? = nil
        for m in inlineChord.matches(line) {
            let idx = m.range.location
            if idx > last || chord != nil { segs.append(Segment(chord: chord, text: line.jsSlice(last, idx))) }
            chord = ns.substring(with: m.range(at: 1))
            last = idx + m.range.length
        }
        segs.append(Segment(chord: chord, text: line.jsSlice(last)))
        return segs.enumerated().filter { $0.offset > 0 || $0.element.chord != nil || $0.element.text != "" }.map(\.element)
    }

    static func pairSegments(_ chordLine: String, _ lyric: String?) -> [Segment] {
        let ts = tokens(chordLine)
        var segs: [Segment] = []
        let text = lyric ?? ""
        if let first = ts.first, first.col > 0, !text.jsSlice(0, first.col).jsTrim.isEmpty {
            segs.append(Segment(chord: nil, text: text.jsSlice(0, first.col)))
        }
        for (i, t) in ts.enumerated() {
            let end: Int? = i + 1 < ts.count ? ts[i + 1].col : nil
            let piece = lyric == nil ? "" : text.jsSlice(t.col, end)
            segs.append(Segment(chord: t.text, text: piece, ann: Chords.parse(t.text) == nil))
        }
        return segs
    }

    static func parse(_ body: String) -> ParsedSong {
        let raw = normalize(body).jsSplit("\n")
        var lines: [Line] = []
        var i = 0
        while i < raw.count {
            defer { i += 1 }
            let line = raw[i]
            if line.jsTrim.isEmpty {
                if let l = lines.last, l != .blank { lines.append(.blank) }
                continue
            }

            if let d = directive.exec(line) {
                let name = (d[1] ?? "").jsTrim.lowercased()
                let value = (d[2] ?? "").jsTrim
                if (name == "c" || name == "comment" || name == "ci" || name == "comment_italic") && !value.isEmpty { lines.append(.section(value)) }
                else if name == "soc" || name == "start_of_chorus" { lines.append(.section(value.isEmpty ? "Chorus" : value)) }
                else if startOf.test(name) { lines.append(.section(value.isEmpty ? name.jsSlice(9) : value)) }
                continue
            }

            if isTabLine(line) {
                var block = [line]
                while i + 1 < raw.count && isTabLine(raw[i + 1]) { i += 1; block.append(raw[i]) }
                lines.append(.tab(block.joined(separator: "\n")))
                continue
            }

            if let sec = section.exec(line), Chords.parse(sec[1] ?? "") == nil {
                lines.append(.section((sec[1] ?? "").jsTrim))
                let rest = sec[2] ?? ""
                if !rest.jsTrim.isEmpty {
                    if isChordLine(rest) { lines.append(.chords(pairSegments(rest.jsTrim, nil))) }
                    else { lines.append(.lyric(rest.jsTrim)) }
                }
                continue
            }

            if isInlineChordPro(line) && !isChordLine(inlineChord.replace(line, "$1")) {
                lines.append(.pair(inlineSegments(line)))
                continue
            }

            if isChordLine(line) {
                if i + 1 < raw.count {
                    let next = raw[i + 1]
                    if !next.jsTrim.isEmpty && !isChordLine(next) && !isTabLine(next) && !section.test(next) && !directive.test(next) {
                        lines.append(.pair(pairSegments(line, next)))
                        i += 1
                        continue
                    }
                }
                lines.append(.chords(pairSegments(line, nil)))
                continue
            }

            lines.append(.lyric(line))
        }
        while let l = lines.last, l == .blank { lines.removeLast() }

        var chords: [String] = []
        for l in lines {
            let segs: [Segment]
            switch l {
            case .pair(let s), .chords(let s): segs = s
            default: continue
            }
            for s in segs { if let c = s.chord, !s.ann, !chords.contains(c) { chords.append(c) } }
        }
        return ParsedSong(lines: lines, chords: chords)
    }

    static let breaks = Re("\\r\\n?|\\u0085|\\u2028")

    /// Line breaks from any source (also smartChord's NEL) and tabs.
    static func normalize(_ s: String) -> String {
        breaks.replace(s, "\n")
            .replacingOccurrences(of: "\t", with: "    ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            // Invisible characters: Cifra Club starts every line with a zero-width space.
            .replacingOccurrences(of: "[\u{200B}\u{200C}\u{200D}\u{FEFF}]", with: "", options: .regularExpression)
    }

    /// How a transposed chord is written in this song: flats or sharps by the target key.
    static func transposer(_ chords: [String], _ semitones: Int) -> (String) -> String {
        if semitones == 0 { return { $0 } }
        var flat = false
        if var first = chords.lazy.compactMap(Chords.parse).first {
            first.root = (first.root + semitones + 120) % 12
            flat = Chords.prefersFlats(first)
        }
        return { Chords.transpose($0, semitones, flat: flat) }
    }

    static func displayKey(_ key: String?, _ chords: [String], _ semitones: Int) -> String {
        let base = (key?.isEmpty == false ? key : nil) ?? chords.first { Chords.parse($0) != nil } ?? ""
        if base.isEmpty { return "" }
        return transposer(chords.isEmpty ? [base] : chords, semitones)(base)
    }

    // —— Latin chords written wrong ——
    // «LA», «MIm», «SOL#7/RE» or «LaM» (Spanish major) are chords, but written like that nobody
    // reads them. On a line that would be all chords they are rewritten the usual way («La»,
    // «Mim», «Sol#7/Re», «La») without moving the columns: what gets shorter is padded with spaces.
    // The SAME as the PWA's `fixChordNames` (src/lib/song.js).
    static let latinAny = Re("^(do|re|mi|fa|sol|la|si)([#♯b♭]?)(.*)$", [.caseInsensitive])
    static let latinSome = Re("(do|re|mi|fa|sol|la|si)", [.caseInsensitive])
    static let trailingSpace = Re("\\s+$")

    private static func latinCase(_ r: String) -> String { r.prefix(1).uppercased() + r.dropFirst().lowercased() }

    /// The right form of a token, or nil if it is not a Latin chord that needs fixing.
    static func fixLatin(_ tok: String) -> String? {
        let parts = tok.jsSplit("/")
        let head = parts[0]
        let bass: String? = parts.count > 1 ? parts[1] : nil
        guard let m = latinAny.exec(head) else { return nil }
        var quality = m[3] ?? ""
        if quality == "M" { quality = "" }            // «LaM» = La major
        var out = latinCase(m[1] ?? "") + (m[2] ?? "") + quality
        if let bass {
            guard let b = latinAny.exec(bass), (b[3] ?? "").isEmpty else { return nil }
            out += "/" + latinCase(b[1] ?? "") + (b[2] ?? "")
        }
        return out != tok && Chords.parse(out) != nil ? out : nil
    }

    /// Rewrites the Latin chords written wrong. Only touches lines that, fixed, are all chords: a
    /// lyric in capitals («LA NOCHE») does not change.
    static func fixChordNames(_ body: String) -> String {
        if !latinSome.test(body) { return body }
        return body.jsSplit("\n").map { line -> String in
            let ts = tokens(line)
            if ts.isEmpty { return line }
            let fixes = ts.map { annotation.test($0.text) ? nil : fixLatin($0.text) }
            if !fixes.contains(where: { $0 != nil }) { return line }
            for (i, t) in ts.enumerated() where fixes[i] == nil && Chords.parse(t.text) == nil && !annotation.test(t.text) { return line }
            var out = line
            for i in stride(from: ts.count - 1, through: 0, by: -1) {
                guard let f = fixes[i] else { continue }
                let (text, col) = ts[i]
                let padded = f + String(repeating: " ", count: max(0, text.u16len - f.u16len))
                out = out.jsSlice(0, col) + padded + out.jsSlice(col + text.u16len)
            }
            return trailingSpace.replace(out, "")
        }.joined(separator: "\n")
    }
}
