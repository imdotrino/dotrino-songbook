import DotrinoNative
import XCTest
@testable import Songbook

/// «Compartir cerca» must merge exactly as the PWA's src/lib/share.js: the golden vectors
/// (`shareCases`, `shareRead`, `sharePrints`, `listKeys`) come from it (scripts/native-vectors.mjs).
final class ShareTests: XCTestCase {
    static let v: JSON = {
        let url = Bundle(for: ShareTests.self).url(forResource: "vectors", withExtension: "json")!
        return try! JSON.parse(Data(contentsOf: url))
    }()

    func testMergeCases() {
        let cases = Self.v["shareCases"]?.array ?? []
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"]?.string ?? "?"
            var ids = (c["ids"]?.array ?? []).compactMap(\.string)
            let now = c["now"]?.int ?? 0
            guard let incoming = Share.read(c["payload"] ?? .null) else { XCTFail("\(name): payload not read"); continue }
            let r = Share.merge(localSongs: c["local"]?["songs"]?.array ?? [], localLists: c["local"]?["lists"]?.array ?? [],
                                incoming: incoming, newId: { ids.removeFirst() }, now: now)
            XCTAssertEqual(r.json, c["out"], name)
        }
    }

    func testRead() {
        for c in Self.v["shareRead"]?.array ?? [] {
            let want = c["out"] ?? .null
            let got = Share.read(c["input"] ?? .null) ?? .null
            XCTAssertEqual(got, want, c["input"]?.text ?? "")
        }
    }

    func testPrintsAndListKeys() {
        for c in Self.v["sharePrints"]?.array ?? [] {
            XCTAssertEqual(Share.print(c["song"] ?? .null), c["print"]?.string, c["song"]?.text ?? "")
        }
        for c in Self.v["listKeys"]?.array ?? [] {
            XCTAssertEqual(Share.listKey(c["name"]?.string ?? ""), c["key"]?.string, c["name"]?.string ?? "")
        }
    }

    /// What is built leaves out the star, the song's lists and the «★» record, and keeps in each
    /// list's order only the songs that travel.
    func testBuild() {
        let a: JSON = ["id": "a", "title": "Uno", "artist": "G", "body": "x", "star": true, "lists": ["L"], "speed": 4]
        let msg = Share.build(nick: "Ana", songs: [a], lists: [
            SongList(id: "L", name: "Misa", order: ["a", "zz"], created: 1, ts: 1),
            SongList(id: Share.starred, name: "★", order: ["a"], created: 1, ts: 1),
        ])
        XCTAssertEqual(msg["songs"], .array([["id": "a", "title": "Uno", "artist": "G", "body": "x"]]))   // the speed is of the device: it does not travel
        XCTAssertEqual(msg["lists"], .array([["id": "L", "name": "Misa", "order": ["a"]]]))
        XCTAssertNotNil(Share.read(msg))
    }
}
