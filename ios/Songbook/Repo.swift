import DotrinoNative
import Foundation

// What Songbook keeps in the user's store: the SAME shapes as the PWA's src/lib/repo.js, so the
// vault backup carries them between the PWA and this app.
//
//   songbook.songs   { id, title, artist, body, key?, transpose, speed, instrument?, grips?, source?, created, ts }
//   songbook.prefs   { id: 'prefs', instrument, fontScale, diagrams, ts }

struct Song: Identifiable, Equatable {
    var id: String
    var title: String
    var artist: String
    var body: String
    var key: String?
    var transpose: Int
    var speed: Int
    var instrument: String?
    var grips: [Grip]?
    var source: String?
    var created: Int64
    var ts: Int64
}

struct Prefs: Equatable {
    var instrument = "guitar"
    var fontScale = 1.0
    var diagrams = true
}

enum Repo {
    static let songs = "songbook.songs"
    static let prefs = "songbook.prefs"

    static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    static func num(_ j: JSON?) -> Double? {
        switch j {
        case .int(let n): return Double(n)
        case .double(let d): return d
        default: return nil
        }
    }

    static func song(_ e: JSON) -> Song? {
        guard let id = e["id"]?.string ?? e["id"].flatMap(num).map({ String(Int64($0)) }) else { return nil }
        let speed = num(e["speed"]).map { Int(min(10, max(1, $0)).rounded()) } ?? 3
        let transpose: Int = { if case .int(let n)? = e["transpose"] { return Int(n) }; return 0 }()
        let inst = e["instrument"]?.string.flatMap { Voicings.ids.contains($0) ? $0 : nil }
        let grips: [Grip]? = e["grips"]?.array.map { arr in
            arr.compactMap { g in
                guard let root = num(g["root"]), let frets = g["frets"]?.array else { return nil }
                let fs = frets.compactMap(num).map { Int($0) }
                guard fs.count == frets.count else { return nil }
                return Grip(root: Int(root), quality: g["quality"]?.string ?? "", bass: Int(num(g["bass"]) ?? root), frets: fs)
            }
        }
        let ts = Int64(num(e["ts"]) ?? 0)
        let created = Int64(num(e["created"]) ?? Double(ts))
        return Song(id: id, title: e["title"]?.string ?? "", artist: e["artist"]?.string ?? "", body: e["body"]?.string ?? "",
                    key: e["key"]?.string.flatMap { $0.isEmpty ? nil : $0 }, transpose: transpose, speed: speed,
                    instrument: inst, grips: grips, source: e["source"]?.string, created: created == 0 ? ts : created, ts: ts)
    }

    static func entry(_ s: Song) -> JSON {
        var o: [String: JSON] = [
            "id": .string(s.id), "title": .string(s.title), "artist": .string(s.artist), "body": .string(s.body),
            "transpose": .int(Int64(s.transpose)), "speed": .int(Int64(s.speed)), "created": .int(s.created), "ts": .int(s.ts),
        ]
        if let k = s.key { o["key"] = .string(k) }
        if let i = s.instrument { o["instrument"] = .string(i) }
        if let src = s.source { o["source"] = .string(src) }
        if let g = s.grips {
            o["grips"] = .array(g.map { .object(["root": .int(Int64($0.root)), "quality": .string($0.quality), "bass": .int(Int64($0.bass)),
                                               "frets": .array($0.frets.map { .int(Int64($0)) })]) })
        }
        return .object(o)
    }

    /// A song ready to save: new id if it has none, `ts` now (otherwise the vault does not notice).
    static func make(_ d: SongDraft, id: String? = nil, created: Int64? = nil) -> Song {
        let now = now()
        return Song(id: id ?? UUID().uuidString.lowercased(), title: d.title, artist: d.artist, body: d.body,
                    key: d.key.flatMap { $0.isEmpty ? nil : $0 }, transpose: d.transpose ?? 0, speed: min(10, max(1, d.speed ?? 3)),
                    instrument: d.instrument.flatMap { Voicings.ids.contains($0) ? $0 : nil }, grips: d.grips, source: d.source,
                    created: created ?? now, ts: now)
    }

    static func prefs(_ rows: [JSON]) -> Prefs {
        guard let p = rows.filter({ $0["id"]?.string == "prefs" }).max(by: { (num($0["ts"]) ?? 0) < (num($1["ts"]) ?? 0) }) else { return Prefs() }
        var out = Prefs()
        if let i = p["instrument"]?.string, Voicings.ids.contains(i) { out.instrument = i }
        if let f = num(p["fontScale"]) { out.fontScale = f }
        out.diagrams = p["diagrams"]?.bool != false
        return out
    }

    static func entry(_ p: Prefs) -> JSON {
        // fontScale is a fraction (1.1): JSON keeps it as a double, as the PWA writes it.
        let f = (p.fontScale * 10).rounded() / 10
        let scale: JSON = f == f.rounded() ? .int(Int64(f)) : .double(f)
        return .object(["id": "prefs", "instrument": .string(p.instrument), "fontScale": scale, "diagrams": .bool(p.diagrams), "ts": .int(now())])
    }
}
