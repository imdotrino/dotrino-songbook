import DotrinoNative
import Foundation

// COMPARTIR CERCA: the message that travels (sealed) from one device to another and how it is
// MERGED into the receiver's library without deleting anything. The same rules as the PWA's
// src/lib/share.js, checked with the golden vectors (`shareCases`, `shareRead`, `sharePrints`,
// `listKeys`). Format and rules: docs/compartir.md. Everything works on the store's JSON entries,
// so what this app does not know of a song travels and lands untouched.

enum Share {
    static let type = "songbook.share"
    static let version: Int64 = 1
    /// The id of the «★» order record in the lists thread: it never travels.
    static let starred = "starred"
    /// What an incoming message may ask for, at most.
    static let maxSongs = 20000
    static let maxLists = 1000
    /// The song fields that travel. The star and the lists are each person's own: no.
    static let songFields = ["id", "title", "artist", "body", "key", "transpose", "speed", "instrument", "grips", "shapes", "source", "created", "ts"]

    /// What the merge gives: what to add and what to change (only appending) in the library.
    struct Merge: Equatable {
        var addSongs: [JSON] = []
        var addLists: [JSON] = []
        var updateLists: [JSON] = []
        /// `{ id, lists }`: a song of yours that joins lists.
        var patchSongs: [JSON] = []
        var skipped = 0
        var copies = 0

        var json: JSON {
            .object(["addSongs": .array(addSongs), "addLists": .array(addLists), "updateLists": .array(updateLists),
                     "patchSongs": .array(patchSongs), "skipped": .int(Int64(skipped)), "copies": .int(Int64(copies))])
        }
    }

    /// The message to send: the songs (without star or lists) and the lists with their order,
    /// which says which songs go in each one (only the ones travelling).
    static func build(nick: String, songs: [JSON], lists: [SongList]) -> JSON {
        let ids = Set(songs.compactMap { $0["id"]?.string })
        return .object([
            "t": .string(type), "v": .int(version), "nick": .string(nick),
            "songs": .array(songs.map { .object(pick($0.object ?? [:])) }),
            "lists": .array(lists.filter { $0.id != starred }.map { l in
                .object(["id": .string(l.id), "name": .string(l.name), "order": .array(l.order.filter(ids.contains).map { .string($0) })])
            }),
        ])
    }

    private static func pick(_ s: [String: JSON]) -> [String: JSON] {
        var out: [String: JSON] = [:]
        for k in songFields { if let v = s[k], v != .null { out[k] = v } }
        return out
    }

    private static func isOne(_ v: JSON?) -> Bool {
        switch v {
        case .int(let n)?: return n == version
        case .double(let d)?: return d == Double(version)
        default: return false
        }
    }

    /// What arrived, checked: the well-formed share message, or nil if it is not one (something
    /// else, another version, or broken). What is extra is dropped; what is missing voids it.
    static func read(_ msg: JSON) -> JSON? {
        guard let m = msg.object, m["t"]?.string == type, isOne(m["v"]) else { return nil }
        guard let songsIn = m["songs"]?.array, songsIn.count <= maxSongs else { return nil }
        let listsIn: [JSON]
        switch m["lists"] {
        case nil, .null?: listsIn = []
        case .array(let a)?: listsIn = a
        default: return nil
        }
        guard listsIn.count <= maxLists else { return nil }
        var songs: [JSON] = []
        for s in songsIn {
            guard let o = s.object, let id = o["id"]?.string, !id.isEmpty, o["title"]?.string != nil, o["body"]?.string != nil else { return nil }
            var p = pick(o)
            p["artist"] = .string(o["artist"]?.string ?? "")
            songs.append(.object(p))
        }
        var lists: [JSON] = []
        for l in listsIn {
            guard let o = l.object, let id = o["id"]?.string, !id.isEmpty, id != starred else { return nil }
            guard let name = o["name"]?.string, !name.jsTrim.isEmpty, let order = o["order"]?.array else { return nil }
            var seen = Set<String>(), ids: [String] = []
            for x in order { if let s = x.string, !s.isEmpty, !seen.contains(s) { seen.insert(s); ids.append(s) } }
            lists.append(.object(["id": .string(id), "name": .string(name.jsTrim), "order": .array(ids.map { .string($0) })]))
        }
        let nick = m["nick"]?.string.map { n in (n as NSString).length > 60 ? (n as NSString).substring(to: 60) : n } ?? ""
        return .object(["t": .string(type), "v": .int(version), "nick": .string(nick), "songs": .array(songs), "lists": .array(lists)])
    }

    /// JavaScript's truthiness, for `a || b` ported as it is.
    private static func truthy(_ v: JSON?) -> Bool {
        switch v {
        case nil, .null?: return false
        case .bool(let b)?: return b
        case .int(let n)?: return n != 0
        case .double(let d)?: return d != 0 && !d.isNaN
        case .string(let s)?: return !s.isEmpty
        default: return true
        }
    }

    /// A song's print, to know whether you already have it: title, artist and lyrics as they are
    /// (without the ends' spaces and with line breaks as `\n`), case-sensitive.
    static func print(title: String, artist: String, body: String) -> String {
        let b = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return [title.jsTrim, artist.jsTrim, b.jsTrim].joined(separator: "\u{0}")
    }

    static func print(_ s: JSON) -> String {
        print(title: s["title"]?.string ?? "", artist: s["artist"]?.string ?? "", body: s["body"]?.string ?? "")
    }

    /// A list name to compare: without accents, lower case, without the ends' spaces.
    static func listKey(_ s: String) -> String {
        let marks: Set<Unicode.GeneralCategory> = [.nonspacingMark, .spacingMark, .enclosingMark]
        var u = String.UnicodeScalarView()
        for c in s.decomposedStringWithCanonicalMapping.unicodeScalars where !marks.contains(c.properties.generalCategory) { u.append(c) }
        return String(u).lowercased().jsTrim
    }

    /// MERGES what arrived into the receiver's library. Deletes or changes nothing of theirs: it
    /// only adds. `localSongs` / `localLists` are the store's entries (`lists` of a song included).
    ///
    /// - A song whose print (title + artist + lyrics) they already have does not come in: theirs is used.
    /// - One with an id they already have but different comes in as a COPY, with a new id («both are kept»).
    /// - A new one comes in with its id. Without a star, and with `ts` = `now`.
    /// - A list with an id they already have, or the same name (no accents or case), appends the
    ///   songs it lacks at the end of its order. If not, it is created with its id.
    /// - Their songs that join a list only gain that list (`patchSongs`).
    static func merge(localSongs: [JSON], localLists: [JSON], incoming: JSON, newId: () -> String, now: Int64) -> Merge {
        var r = Merge()
        var byPrint: [String: String] = [:]
        for s in localSongs { let p = print(s); if byPrint[p] == nil, let id = s["id"]?.string { byPrint[p] = id } }
        var taken = Set(localSongs.compactMap { $0["id"]?.string })
        var idMap: [String: String] = [:]
        var addSongs: [[String: JSON]] = []

        for s in incoming["songs"]?.array ?? [] {
            guard let sid = s["id"]?.string, var o = s.object else { continue }
            let p = print(s)
            if let have = byPrint[p] { idMap[sid] = have; r.skipped += 1; continue }
            var id = sid
            if taken.contains(id) { id = newId(); r.copies += 1 }
            taken.insert(id)
            byPrint[p] = id
            idMap[sid] = id
            o["id"] = .string(id)
            if !truthy(o["created"]) { o["created"] = .int(now) }   // `s.created || now`
            o["ts"] = .int(now)
            addSongs.append(o)
        }

        let addedIndex = Dictionary(uniqueKeysWithValues: addSongs.enumerated().map { ($0.element["id"]!.string!, $0.offset) })
        let localById = Dictionary(localSongs.compactMap { s in s["id"]?.string.map { ($0, s) } }, uniquingKeysWith: { a, _ in a })
        // Their song → lists it gains, in the order they first appear.
        var gainOrder: [String] = []
        var gains: [String: [String]] = [:]
        var addLists: [[String: JSON]] = []
        var updatedOrder: [String] = []
        var updated: [String: [String: JSON]] = [:]

        func order(_ l: [String: JSON]) -> [String] { l["order"]?.array?.compactMap(\.string) ?? [] }
        func name(_ l: [String: JSON]) -> String { l["name"]?.string ?? "" }
        func lid(_ l: [String: JSON]) -> String { l["id"]?.string ?? "" }

        for lj in incoming["lists"]?.array ?? [] {
            guard let l = lj.object else { continue }
            var members: [String] = []
            for x in order(l) { if let id = idMap[x], !members.contains(id) { members.append(id) } }
            // Where it goes: a list created just now (same id or name), one already changed, or one of theirs.
            var list: [String: JSON]
            var newIndex: Int?
            if let i = addLists.firstIndex(where: { lid($0) == lid(l) || listKey(name($0)) == listKey(name(l)) }) {
                list = addLists[i]; newIndex = i
            } else if let u = updated[lid(l)] {
                list = updated[lid(u)] ?? u
            } else if let t = localLists.compactMap(\.object).first(where: { lid($0) == lid(l) })
                        ?? localLists.compactMap(\.object).first(where: { listKey(name($0)) == listKey(name(l)) }) {
                list = updated[lid(t)] ?? t
            } else {
                list = ["id": .string(lid(l)), "name": .string(name(l)), "order": .array([]), "created": .int(now), "ts": .int(now)]
                addLists.append(list); newIndex = addLists.count - 1
            }
            var ord = order(list)
            let before = ord.count
            for id in members {
                if !ord.contains(id) { ord.append(id) }
                if let ai = addedIndex[id] {
                    var cur = addSongs[ai]["lists"]?.array?.compactMap(\.string) ?? []
                    if !cur.contains(lid(list)) { cur.append(lid(list)); addSongs[ai]["lists"] = .array(cur.map { .string($0) }) }
                } else {
                    let cur = localById[id]?["lists"]?.array?.compactMap(\.string) ?? []
                    if !cur.contains(lid(list)) {
                        if gains[id] == nil { gainOrder.append(id); gains[id] = [] }
                        if !gains[id]!.contains(lid(list)) { gains[id]!.append(lid(list)) }
                    }
                }
            }
            list["order"] = .array(ord.map { .string($0) })
            if let i = newIndex {
                addLists[i] = list
            } else if ord.count != before || updated[lid(list)] != nil {
                // One of theirs changes only if its order gained songs.
                var u = list; u["ts"] = .int(now)
                if updated[lid(u)] == nil { updatedOrder.append(lid(u)) }
                updated[lid(u)] = u
            }
        }

        r.addSongs = addSongs.map { .object($0) }
        r.addLists = addLists.map { .object($0) }
        r.updateLists = updatedOrder.compactMap { updated[$0].map { .object($0) } }
        r.patchSongs = gainOrder.map { id in
            let cur = localById[id]?["lists"]?.array?.compactMap(\.string) ?? []
            let next = cur + (gains[id] ?? []).filter { !cur.contains($0) }
            return .object(["id": .string(id), "lists": .array(next.map { .string($0) })])
        }
        return r
    }
}
