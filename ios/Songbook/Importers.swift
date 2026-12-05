import Compression
import Foundation

// Bringing songs in: smartChord files (.sccrd, also inside its zip), ChordPro, plain text and
// what is pasted. The SAME rules as the PWA's src/lib/importers.js.

/// A user's own fingering (smartChord keeps it in the song): root;quality;bass § frets.
struct Grip: Equatable {
    var root: Int
    var quality: String
    var bass: Int
    var frets: [Int]
}

struct SongDraft: Equatable {
    var title = ""
    var artist = ""
    var body = ""
    var key: String?
    var transpose: Int?
    var speed: Int?
    var instrument: String?
    var grips: [Grip]?
    var source: String?
}

enum Importers {
    static let scTunings = ["40;45;50;55;59;64": "guitar", "67;60;64;69": "ukulele", "57;62;66;59": "cuatro"]

    static func splitName(_ name: String) -> (artist: String, title: String) {
        var clean = Re("\\.[a-z0-9]{2,6}$", [.caseInsensitive]).replace(name, "")
        clean = Re("\\s*\\([0-9]+\\)$").replace(clean, "").jsTrim
        let m = Re("^(.+?)\\s+[-–—]\\s+(.+)$").exec(clean) ?? Re("^(.+?)\\s*[-–—]\\s+(.+)$").exec(clean)
        if let m { return ((m[1] ?? "").jsTrim, (m[2] ?? "").jsTrim) }
        return ("", clean)
    }

    private static let directiveRe = Re("^\\s*\\{([^}:]+)(?::([^}]*))?\\}\\s*$")
    private static let keep = Re("^(c|comment|ci|comment_italic|soc|eoc|start_of_[A-Za-z0-9_]+|end_of_[A-Za-z0-9_]+)$")
    private static let httpRe = Re("^https?://")

    static func parseText(_ text: String, _ fileName: String = "") -> SongDraft {
        let lines = SongText.normalize(stripUgTags(text)).jsSplit("\n")
        var draft = SongDraft()
        var body: [String] = []
        var scName = ""
        for line in lines {
            guard let m = directiveRe.exec(line) else { body.append(line); continue }
            let name = (m[1] ?? "").jsTrim.lowercased()
            let value = (m[2] ?? "").jsTrim
            if keep.test(name) { body.append(line); continue }
            switch name {
            case "title", "t": draft.title = value
            case "artist", "subtitle", "st", "a": if draft.artist.isEmpty { draft.artist = value }
            case "key", "k": if Chords.parse(value) != nil { draft.key = value }
            case "x_sccrd_n": scName = value
            case "x_sccrd_tr":
                if let n = jsParseInt(value), n != 0 { draft.transpose = ((n % 12) + 12 + 5) % 12 - 5 }
            case "x_sccrd_ss":
                if let s = jsParseFloat(value), s.isFinite, s > 0 { draft.speed = max(1, min(10, Int((s * 30).rounded(.toNearestOrAwayFromZero)))) }
            case "x_sccrd_t":
                let parts = value.jsSplit("§")
                if parts.count > 2, let inst = scTunings[parts[2]] { draft.instrument = inst }
            case "x_sccrd_g": draft.grips = parseGrips(value)
            case "x_sccrd_href", "source": if httpRe.test(value) { draft.source = value }
            default: break
            }
        }
        let fromName = splitName(scName.isEmpty ? fileName : scName)
        if draft.title.isEmpty { draft.title = fromName.title }
        if draft.artist.isEmpty { draft.artist = fromName.artist }
        draft.body = trimBlank(body).joined(separator: "\n")
        if draft.title.isEmpty { draft.title = firstWords(draft.body) }
        return draft
    }

    static func parseGrips(_ value: String) -> [Grip] {
        var out: [Grip] = []
        for part in value.jsSplit("€") {
            let hf = part.jsSplit("§")
            guard hf.count > 1, !hf[0].isEmpty, !hf[1].isEmpty else { continue }
            let head = hf[0].jsSplit(";")
            let root = jsParseInt(head[0])
            let bass = jsParseInt(head.count > 2 ? head[2] : nil)
            let fs = hf[1].jsSplit(";").map { jsParseInt($0) }
            guard let root, !fs.contains(where: { $0 == nil }) else { continue }
            var q = head.count > 1 ? head[1] : ""
            if q == "7+" { q = "maj7" }
            out.append(Grip(root: root, quality: q, bass: bass ?? root, frets: fs.map { $0! }))
        }
        return out
    }

    private static let ugTags = Re("\\[/?(ch|tab)\\]")
    static func stripUgTags(_ s: String) -> String { ugTags.replace(s, "") }

    static func trimBlank(_ lines: [String]) -> [String] {
        var a = 0, b = lines.count
        while a < b && lines[a].jsTrim.isEmpty { a += 1 }
        while b > a && lines[b - 1].jsTrim.isEmpty { b -= 1 }
        return Array(lines[a..<b])
    }

    private static let bracketStart = Re("^\\s*\\[")
    static func firstWords(_ body: String) -> String {
        let line = body.jsSplit("\n").first { !$0.jsTrim.isEmpty && !bracketStart.test($0) } ?? ""
        return line.jsTrim.jsSlice(0, 40)
    }

    static let textExt = Re("\\.(sccrd|cho|chopro|chordpro|pro|crd|txt)$", [.caseInsensitive])

    /// Files the user picked: loose texts or zips (smartChord's backup).
    static func readFiles(_ files: [(name: String, data: Data)]) throws -> (drafts: [SongDraft], skipped: [String]) {
        var drafts: [SongDraft] = []
        var skipped: [String] = []
        for f in files {
            if f.name.lowercased().hasSuffix(".zip") {
                for e in try Zip.entries(f.data) {
                    let base = e.name.jsSplit("/").last.flatMap { $0.isEmpty ? nil : $0 } ?? e.name
                    if !textExt.test(base) { if !e.name.hasSuffix("/") { skipped.append(base) }; continue }
                    drafts.append(parseText(decode(try e.read()), base))
                }
            } else if textExt.test(f.name) {
                drafts.append(parseText(decode(f.data), f.name))
            } else {
                skipped.append(f.name)
            }
        }
        return (drafts.filter { !$0.body.jsTrim.isEmpty }, skipped)
    }

    /// UTF-8 like TextDecoder (bad bytes become U+FFFD instead of failing).
    static func decode(_ d: Data) -> String {
        String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\u{FEFF}", with: "", options: .anchored)
    }
}

/// A minimal zip reader (central directory + raw deflate). No dependencies: what is in the zip
/// is the user's songs and it does not leave the phone.
enum Zip {
    struct ZipError: Error, CustomStringConvertible { let description: String; let code: String }
    struct Entry { let name: String; let read: () throws -> Data }

    static func entries(_ data: Data) throws -> [Entry] {
        let buf = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(buf[i]) | Int(buf[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard buf.count >= 22 else { throw ZipError(description: "zip: end of central directory not found", code: "zip-invalid") }
        var eocd = -1
        var i = buf.count - 22
        while i >= max(0, buf.count - 65557) {
            if u32(i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        if eocd < 0 { throw ZipError(description: "zip: end of central directory not found", code: "zip-invalid") }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        var out: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= buf.count, u32(p) == 0x02014b50 else { throw ZipError(description: "zip: bad central directory entry", code: "zip-invalid") }
            let method = u16(p + 10)
            let csize = u32(p + 20)
            let usize = u32(p + 24)
            let nlen = u16(p + 28), xlen = u16(p + 30), clen = u16(p + 32)
            let local = u32(p + 42)
            let name = String(decoding: buf[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            p += 46 + nlen + xlen + clen
            out.append(Entry(name: name) {
                let lnlen = u16(local + 26), lxlen = u16(local + 28)
                let start = local + 30 + lnlen + lxlen
                guard start + csize <= buf.count else { throw ZipError(description: "zip: entry out of bounds", code: "zip-invalid") }
                let raw = Array(buf[start..<(start + csize)])
                if method == 0 { return Data(raw) }
                if method != 8 { throw ZipError(description: "zip: compression method \(method) not supported", code: "zip-method") }
                return try inflate(raw, usize)
            })
        }
        return out
    }

    /// Raw deflate (RFC 1951): what `COMPRESSION_ZLIB` decodes.
    static func inflate(_ src: [UInt8], _ size: Int) throws -> Data {
        if size == 0 { return Data() }
        var dst = [UInt8](repeating: 0, count: size)
        let n = src.withUnsafeBufferPointer { s in
            dst.withUnsafeMutableBufferPointer { d in
                compression_decode_buffer(d.baseAddress!, size, s.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        if n != size { throw ZipError(description: "zip: could not inflate (\(n) of \(size) bytes)", code: "zip-invalid") }
        return Data(dst)
    }
}
