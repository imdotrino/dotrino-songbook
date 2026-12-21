import DotrinoNative
import Foundation

// What Songbook keeps in the user's store: the SAME shapes as the PWA's src/lib/repo.js, so the
// vault backup carries them between the PWA and this app.
//
//   songbook.songs   { id, title, artist, body, key?, transpose, instrument?, grips?, shapes?, star?, lists?, source?, created, ts }
//   songbook.lists   { id, name, order, created, ts }   your lists; each song says which it is in (`lists`)
//                    and the list keeps their order (`order`, song ids)
//
// The instruments shown, the font size and the diagrams are not here: they hold for every song
// and belong to THIS device (`ViewPrefs`).
//
// The song's `instrument` is the one of its own fingerings (`grips`, from smartChord): they are
// only valid for it.

struct Song: Identifiable, Equatable {
    var id: String
    var title: String
    var artist: String
    var body: String
    var key: String?
    var transpose: Int
    /// The instrument of the own fingerings (`grips`).
    var instrument: String?
    var grips: [Grip]?
    /// The chosen variant of each chord: `instrument|chord` (whole song) or
    /// `instrument|chord@line.segment` (one occurrence) → frets (`x,3,2,0,1,0`).
    var shapes: [String: String]? = nil
    var star = false
    /// The ids of the lists it is in.
    var lists: [String]? = nil
    var source: String?
    var created: Int64
    var ts: Int64
    /// The entry as it is in the store. Writing goes ON TOP of it: what this app does not know
    /// (fields the PWA added later) is not lost.
    var raw: [String: JSON] = [:]
}

/// How a song looks on THIS device: the instruments shown, font size and diagrams. They hold for
/// every song and do not travel to the other devices (a phone and a tablet want different sizes,
/// and each device plays its own instrument): UserDefaults, the same key and shape as the PWA's
/// `localStorage` (src/lib/view.js).
struct ViewPrefs: Equatable {
    /// At least one, in the order of `Voicings.ids`.
    var instruments = ["guitar"]
    var fontScale = 1.0
    var diagrams = true
    /// The tablature that some songs bring.
    var tabs = true
    /// The auto scroll speed, 1…`scrollMax`: the same for every song.
    var scrollSpeed = 3
    /// Start the auto scroll on its own when the song's first chords are heard.
    var autoStart = false
    /// The screen stays on while the app is open, not only while a song scrolls.
    var keepAwake = false

    static let key = "songbook.view"

    static func load(_ d: UserDefaults = .standard) -> ViewPrefs {
        guard let raw = d.string(forKey: key) else { return ViewPrefs() }
        let v: JSON
        do { v = try JSON.parse(raw) } catch {
            print("songbook: view prefs unreadable, using defaults:", error)
            return ViewPrefs()
        }
        var out = ViewPrefs()
        let i = Repo.cleanInstruments(v["instruments"])
        if !i.isEmpty { out.instruments = i }
        if let f = Repo.num(v["fontScale"]), f.isFinite { out.fontScale = min(2, max(0.7, f)) }
        out.diagrams = v["diagrams"]?.bool != false
        out.tabs = v["tabs"]?.bool != false
        if let n = Repo.num(v["scrollSpeed"]), n == n.rounded() { out.scrollSpeed = min(scrollMax, max(1, Int(n))) }
        out.autoStart = v["autoStart"]?.bool == true
        out.keepAwake = v["keepAwake"]?.bool == true
        return out
    }

    func save(_ d: UserDefaults = .standard) {
        let f = (fontScale * 10).rounded() / 10
        let scale: JSON = f == f.rounded() ? .int(Int64(f)) : .double(f)
        d.set(JSON.object(["instruments": .array(instruments.map { .string($0) }), "fontScale": scale, "diagrams": .bool(diagrams), "tabs": .bool(tabs), "scrollSpeed": .int(Int64(scrollSpeed)), "autoStart": .bool(autoStart), "keepAwake": .bool(keepAwake)]).text, forKey: Self.key)
    }
}

/// The scroll speed goes from 1 to this (the PWA's `SCROLL_MAX`).
let scrollMax = 10

/// Points per second of each speed, as `scrollPxPerSecond` in the PWA: 1 = 2, 10 = 70, each step ×1.48.
func scrollPxPerSecond(_ n: Int) -> Double { 2 * pow(35, Double(n - 1) / Double(scrollMax - 1)) }

/// One of your lists: a name and the order of its songs (ids; the ones not in it go last).
struct SongList: Identifiable, Equatable {
    var id: String
    var name: String
    var order: [String]
    var created: Int64
    var ts: Int64
}

enum Repo {
    static let songs = "songbook.songs"
    static let lists = "songbook.lists"

    /// List ids without repeats; nil if there is none.
    static func cleanIds(_ v: JSON?) -> [String]? {
        guard let a = v?.array else { return nil }
        var seen = Set<String>(), out: [String] = []
        for x in a { if let s = x.string, !s.isEmpty, !seen.contains(s) { seen.insert(s); out.append(s) } }
        return out.isEmpty ? nil : out
    }

    static func list(_ e: JSON) -> SongList? {
        guard let id = e["id"]?.string, let name = e["name"]?.string, !name.isEmpty else { return nil }
        let ts = Int64(num(e["ts"]) ?? 0)
        let created = Int64(num(e["created"]) ?? Double(ts))
        return SongList(id: id, name: name, order: cleanIds(e["order"]) ?? [], created: created == 0 ? ts : created, ts: ts)
    }

    static func listEntry(_ l: SongList) -> JSON {
        .object(["id": .string(l.id), "name": .string(l.name), "order": .array(l.order.map { .string($0) }),
                 "created": .int(l.created), "ts": .int(l.ts)])
    }

    static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    static func num(_ j: JSON?) -> Double? {
        switch j {
        case .int(let n): return Double(n)
        case .double(let d): return d
        default: return nil
        }
    }

    static func song(_ e: JSON) -> Song? {
        guard let raw = e.object, let id = e["id"]?.string ?? e["id"].flatMap(num).map({ String(Int64($0)) }) else { return nil }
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
        return Song(id: id, title: e["title"]?.string ?? "", artist: e["artist"]?.string ?? "",
                    body: e["body"]?.string.map(SongText.fixChordNames) ?? "",
                    key: e["key"]?.string.flatMap { $0.isEmpty ? nil : $0 }, transpose: transpose,
                    instrument: inst, grips: grips,
                    shapes: cleanShapes(e["shapes"]), star: e["star"]?.bool == true, lists: cleanIds(e["lists"]),
                    source: e["source"]?.string, created: created == 0 ? ts : created, ts: ts, raw: raw)
    }

    /// The valid instruments of a list, without repeats and in the order of `Voicings.ids`. Empty
    /// if none is left: whoever uses it decides (the view prefs use guitar).
    static func cleanInstruments(_ v: JSON?) -> [String] {
        guard let a = v?.array else { return [] }
        let names = a.compactMap(\.string)
        return Voicings.ids.filter { names.contains($0) }
    }

    static let shapeKeyRe = Re("^[a-z]+\\|.+$")

    static func cleanShapes(_ v: JSON?) -> [String: String]? {
        guard let o = v?.object else { return nil }
        var out: [String: String] = [:]
        for (k, x) in o { if let s = x.string, shapeKeyRe.test(k) { out[k] = s } }
        return out.isEmpty ? nil : out
    }

    /// The entry to write: the stored one (`raw`) with the known fields on top. An optional field
    /// that is now empty is removed, as the PWA's `strip` leaves out what is `undefined`.
    static func entry(_ s: Song) -> JSON {
        var o = s.raw
        o["id"] = .string(s.id); o["title"] = .string(s.title); o["artist"] = .string(s.artist); o["body"] = .string(s.body)
        o["transpose"] = .int(Int64(s.transpose)); o["created"] = .int(s.created); o["ts"] = .int(s.ts)
        // An empty optional field is REMOVED (not written as null): `JSON` takes `nil` as a literal.
        func put(_ k: String, _ v: JSON?) { if let v { o[k] = v } else { o.removeValue(forKey: k) } }
        put("key", s.key.map { JSON.string($0) })
        // The instruments are no longer per song (they are this device's, `ViewPrefs`).
        o.removeValue(forKey: "instruments")
        o.removeValue(forKey: "speed")   // of the device now (`ViewPrefs.scrollSpeed`)
        put("instrument", s.instrument.map { JSON.string($0) })
        put("source", s.source.map { JSON.string($0) })
        put("shapes", s.shapes.map { JSON.object($0.mapValues { JSON.string($0) }) })
        put("star", s.star ? JSON.bool(true) : Optional<JSON>.none)
        put("lists", s.lists.flatMap { $0.isEmpty ? nil : JSON.array($0.map { .string($0) }) })
        put("grips", s.grips.map { g in
            JSON.array(g.map { JSON.object(["root": .int(Int64($0.root)), "quality": .string($0.quality), "bass": .int(Int64($0.bass)),
                                            "frets": .array($0.frets.map { .int(Int64($0)) })]) })
        })
        return .object(o)
    }

    /// A song ready to save: new id if it has none, `ts` now (otherwise the vault does not notice).
    static func make(_ d: SongDraft, id: String? = nil, created: Int64? = nil) -> Song {
        let now = now()
        return Song(id: id ?? UUID().uuidString.lowercased(), title: d.title, artist: d.artist, body: SongText.fixChordNames(d.body),
                    key: d.key.flatMap { $0.isEmpty ? nil : $0 }, transpose: d.transpose ?? 0,
                    instrument: d.instrument.flatMap { Voicings.ids.contains($0) ? $0 : nil }, grips: d.grips, source: d.source,
                    created: created ?? now, ts: now)
    }

}
