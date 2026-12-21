import Compression
import DotrinoNative
import XCTest
@testable import Songbook

/// The core must answer exactly what the PWA's answers: vectors.json is generated from the PWA
/// (scripts/native-vectors.mjs) and the Android tests read the same file.
final class SongbookTests: XCTestCase {
    static let v: [String: Any] = {
        let url = Bundle(for: SongbookTests.self).url(forResource: "vectors", withExtension: "json")!
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }()

    private func list(_ k: String) -> [[String: Any]] { Self.v[k] as! [[String: Any]] }
    private func int(_ a: Any?) -> Int? { (a as? NSNumber)?.intValue }
    private func optInt(_ a: Any?) -> Int? { a is NSNull ? nil : int(a) }

    func testChords() {
        for c in list("chords") {
            let name = c["name"] as! String
            let got = Chords.parse(name)
            if let want = c["chord"] as? [String: Any] {
                guard let got else { XCTFail("\(name): expected a chord"); continue }
                XCTAssertEqual(got.root, int(want["root"]), name)
                XCTAssertEqual(got.quality, want["quality"] as? String, name)
                XCTAssertEqual(got.bass, optInt(want["bass"]), name)
                XCTAssertEqual(got.latin, want["latin"] as? Bool, name)
                XCTAssertEqual(got.flat, want["flat"] as? Bool, name)
                XCTAssertEqual(Chords.format(got), c["format"] as? String, name)
                let iv = Chords.intervals(got.quality)
                let wiv = c["intervals"] as! [String: [Int]]
                XCTAssertEqual(iv.core.sorted(), wiv["core"], "\(name) core")
                XCTAssertEqual(iv.optional.sorted(), wiv["optional"], "\(name) optional")
            } else {
                XCTAssertNil(got, name)
            }
            XCTAssertEqual(Chords.transpose(name, 2), c["up2"] as? String, "\(name) +2")
            XCTAssertEqual(Chords.transpose(name, -3), c["down3"] as? String, "\(name) -3")
            XCTAssertEqual(Chords.transpose(name, 1, flat: true), c["up1flat"] as? String, "\(name) +1b")
            XCTAssertEqual(Chords.transpose(name, 1, flat: false), c["up1sharp"] as? String, "\(name) +1#")
        }
    }

    func testVoicings() {
        for x in list("voicings") {
            let name = x["name"] as! String, inst = x["instrument"] as! String
            let want = (x["voicings"] as! [[String: Any]]).map { w in
                Voicing(frets: (w["frets"] as! [Any]).map { optInt($0) }, base: int(w["base"])!, barre: optInt(w["barre"]))
            }
            XCTAssertEqual(Voicings.voicings(name, inst), want, "\(inst) \(name)")
        }
    }

    private func segs(_ a: Any?) -> [Segment] {
        (a as! [[String: Any]]).map { s in
            Segment(chord: s["chord"] as? String, text: s["text"] as! String, ann: (s["ann"] as? Bool) ?? false)
        }
    }

    private func line(_ l: [String: Any]) -> Line {
        switch l["kind"] as! String {
        case "section": return .section(l["label"] as! String)
        case "pair": return .pair(segs(l["segments"]))
        case "chords": return .chords(segs(l["segments"]))
        case "lyric": return .lyric(l["text"] as! String)
        case "tab": return .tab(l["text"] as! String)
        default: return .blank
        }
    }

    func testSongs() {
        for s in list("songs") {
            let body = s["body"] as! String
            let p = SongText.parse(body)
            let want = s["parsed"] as! [String: Any]
            XCTAssertEqual(p.lines, (want["lines"] as! [[String: Any]]).map(line), body)
            XCTAssertEqual(p.chords, want["chords"] as? [String], body)
            XCTAssertEqual(SongText.tabLines(p.lines).sorted(), s["tabLines"] as? [Int], body)
            for (k, v) in s["transposed"] as! [String: [String]] {
                XCTAssertEqual(p.chords.map(SongText.transposer(p.chords, Int(k)!)), v, "\(body) tr \(k)")
            }
            for (k, v) in s["keys"] as! [String: String] {
                XCTAssertEqual(SongText.displayKey(nil, p.chords, Int(k)!), v, "\(body) key \(k)")
            }
        }
    }

    func testTexts() {
        for x in list("texts") {
            let d = Importers.parseText(x["text"] as! String, x["name"] as! String)
            let w = x["draft"] as! [String: Any]
            let label = x["text"] as! String
            XCTAssertEqual(d.title, w["title"] as? String, label)
            XCTAssertEqual(d.artist, w["artist"] as? String, label)
            XCTAssertEqual(d.body, w["body"] as? String, label)
            XCTAssertEqual(d.key, w["key"] as? String, label)
            XCTAssertEqual(d.transpose, int(w["transpose"]), label)
            XCTAssertEqual(d.instrument, w["instrument"] as? String, label)
            XCTAssertEqual(d.source, w["source"] as? String, label)
            XCTAssertEqual(d.grips, (w["grips"] as? [[String: Any]]).map(grips), label)
        }
    }

    private func grips(_ a: [[String: Any]]) -> [Grip] {
        a.map { Grip(root: int($0["root"])!, quality: $0["quality"] as! String, bass: int($0["bass"])!, frets: $0["frets"] as! [Int]) }
    }

    func testNamesLinesGripsDisplay() {
        for x in list("names") {
            let s = Importers.splitName(x["name"] as! String)
            let w = x["split"] as! [String: String]
            XCTAssertEqual(s.artist, w["artist"], x["name"] as! String)
            XCTAssertEqual(s.title, w["title"], x["name"] as! String)
        }
        for x in list("lines") {
            XCTAssertEqual(SongText.isChordLine(x["line"] as! String), x["chordLine"] as? Bool, x["line"] as! String)
        }
        let g = Self.v["grips"] as! [String: Any]
        XCTAssertEqual(Importers.parseGrips(g["value"] as! String), grips(g["grips"] as! [[String: Any]]))
        for x in list("display") {
            XCTAssertEqual(SongText.displayKey(x["key"] as? String, x["chords"] as! [String], int(x["semis"])!), x["out"] as? String)
        }
    }

    // MARK: beyond the vectors: what only the native side does

    func testZipStoredAndDeflated() throws {
        // A zip built here: one stored entry, one deflated (raw deflate, as zip writers do), one
        // that is not a song.
        let texts = [("a/one.sccrd", "C\nuno", 0), ("a/Grupo - Dos.cho", String(repeating: "G  D\nla la la\n", count: 40), 8), ("a/x.pdf", "pdf", 0)]
        var z = Data()
        func le16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8 & 0xFF)) }
        func le32(_ v: Int, _ d: inout Data) { le16(v & 0xFFFF, &d); le16(v >> 16 & 0xFFFF, &d) }
        var central = Data()
        for (n, text, method) in texts {
            let raw = Data(text.utf8)
            let body: Data
            if method == 8 {
                var dst = [UInt8](repeating: 0, count: raw.count + 64)
                let src = [UInt8](raw)
                let k = compression_encode_buffer(&dst, dst.count, src, src.count, nil, COMPRESSION_ZLIB)
                body = Data(dst.prefix(k))
            } else { body = raw }
            let name = Data(n.utf8)
            let offset = z.count
            le32(0x04034b50, &z); le16(20, &z); le16(0, &z); le16(method, &z); le16(0, &z); le16(0, &z); le32(0, &z)
            le32(body.count, &z); le32(raw.count, &z); le16(name.count, &z); le16(0, &z)
            z.append(name); z.append(body)
            le32(0x02014b50, &central); le16(20, &central); le16(20, &central); le16(0, &central); le16(method, &central)
            le16(0, &central); le16(0, &central); le32(0, &central); le32(body.count, &central); le32(raw.count, &central)
            le16(name.count, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central); le32(0, &central); le32(offset, &central)
            central.append(name)
        }
        let cd = z.count
        z.append(central)
        le32(0x06054b50, &z); le16(0, &z); le16(0, &z); le16(texts.count, &z); le16(texts.count, &z); le32(central.count, &z); le32(cd, &z); le16(0, &z)
        let r = try Importers.readFiles([("backup.zip", z)])
        XCTAssertEqual(r.drafts.map(\.title), ["one", "Dos"])
        XCTAssertEqual(r.drafts[0].body, "C\nuno")
        XCTAssertEqual(r.drafts[1].artist, "Grupo")
        XCTAssertEqual(r.drafts[1].body, texts[1].1.jsTrim)
        XCTAssertEqual(r.skipped, ["x.pdf"])
    }

    func testRepoRoundTrip() {
        var d = Importers.parseText("{x_sccrd_g:9;m;9§2;0;0;0}\n{x_sccrd_tr:2}\nAm\nletra", "Grupo - Tema.sccrd")
        d.instrument = "ukulele"
        var s = Repo.make(d)
        s.shapes = ["guitar|Am": "x,0,2,2,1,0", "cuatro|Am@3.1": "2,2,2,0"]
        s.star = true
        var back = Repo.song(Repo.entry(s))
        back?.raw = [:]   // what was read; `s` was made here and has none
        XCTAssertEqual(back, s)
    }

    /// Writing a song back keeps what this app does not know (fields the PWA added later), and an
    /// optional field that became empty is removed, not written as null.
    func testRepoKeepsUnknownFields() throws {
        let stored = try JSON.parse("{\"id\":\"a\",\"title\":\"T\",\"artist\":\"\",\"body\":\"C\",\"transpose\":0,\"speed\":3,\"created\":1,\"ts\":1,\"star\":true,\"key\":\"C\",\"future\":{\"x\":[1,2]},\"shapes\":{\"guitar|C\":\"x,3,2,0,1,0\",\"BAD\":\"1\",\"ukulele|G\":5}}")
        guard var s = Repo.song(stored) else { return XCTFail("not read") }
        XCTAssertEqual(s.shapes, ["guitar|C": "x,3,2,0,1,0"])
        XCTAssertTrue(s.star)
        s.star = false
        s.key = nil
        s.transpose = 2
        let out = Repo.entry(s)
        XCTAssertEqual(out["future"], stored["future"])
        XCTAssertNil(out["star"])
        XCTAssertNil(out["key"])
        XCTAssertEqual(out["transpose"], .int(2))
    }

    func testCleanInstrumentsAndPrefs() throws {
        XCTAssertEqual(Repo.cleanInstruments(try JSON.parse("[\"cuatro\",\"x\",\"guitar\",\"cuatro\"]")), ["guitar", "cuatro"])
        XCTAssertEqual(Repo.cleanInstruments(try JSON.parse("\"guitar\"")), [])
        // The instruments shown are this device's, with the view prefs (the PWA's localStorage).
        let d = UserDefaults(suiteName: "songbook-tests-\(UUID().uuidString)")!
        XCTAssertEqual(ViewPrefs.load(d).instruments, ["guitar"])
        var v = ViewPrefs(); v.instruments = ["ukulele", "cuatro"]; v.fontScale = 1.2; v.keepAwake = true; v.tabs = false
        v.save(d)
        XCTAssertEqual(ViewPrefs.load(d), v)
        d.set("{\"instruments\":[\"x\"],\"fontScale\":1,\"diagrams\":false}", forKey: ViewPrefs.key)
        XCTAssertEqual(ViewPrefs.load(d).instruments, ["guitar"])
        XCTAssertFalse(ViewPrefs.load(d).diagrams)
        XCTAssertEqual(SongSession.toggled("guitar", ["guitar"]), nil)
        XCTAssertEqual(SongSession.toggled("cuatro", ["guitar"]), ["guitar", "cuatro"])
    }

    /// Font size and diagrams: this device only (UserDefaults, as the PWA's localStorage).
    func testViewPrefs() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "songbook-tests-view"))
        d.removePersistentDomain(forName: "songbook-tests-view")
        XCTAssertEqual(ViewPrefs.load(d), ViewPrefs(fontScale: 1, diagrams: true))
        ViewPrefs(fontScale: 1.3, diagrams: false).save(d)
        XCTAssertEqual(ViewPrefs.load(d), ViewPrefs(fontScale: 1.3, diagrams: false))
        d.set("{\"fontScale\":9}", forKey: ViewPrefs.key)
        XCTAssertEqual(ViewPrefs.load(d), ViewPrefs(fontScale: 2, diagrams: true))
        d.set("not json", forKey: ViewPrefs.key)
        XCTAssertEqual(ViewPrefs.load(d), ViewPrefs())
    }

    /// The same cases as the PWA's test/core.test.js («fixes Latin chords written in capitals…»).
    func testFixChordNames() {
        XCTAssertEqual(SongText.fixChordNames("   LA                    MI\nA cantar una niña"), "   La                    Mi\nA cantar una niña")
        XCTAssertEqual(SongText.fixChordNames(" LA       RE       LA       MI"), " La       Re       La       Mi")
        XCTAssertEqual(SongText.fixChordNames("SOL#m7/RE  LaM  x2"), "Sol#m7/Re  La   x2")
        XCTAssertEqual(SongText.fixChordNames("LA NOCHE ES MIA"), "LA NOCHE ES MIA")
        XCTAssertEqual(SongText.fixChordNames("Tiene las notas LaM MiM y ReM"), "Tiene las notas LaM MiM y ReM")
        XCTAssertEqual(SongText.fixChordNames("Am   G"), "Am   G")
        XCTAssertEqual(SongText.parse(SongText.fixChordNames("LA   MI\nhola")).chords.count, 2)
    }

    /// The same answers as the PWA's `fixChordNames` (vectors.json, `fixes`).
    func testFixChordNamesVectors() {
        for x in list("fixes") {
            let body = x["body"] as! String
            XCTAssertEqual(SongText.fixChordNames(body), x["out"] as? String, body)
        }
    }

    func testOptionsAndShapeKey() {
        let own = Grip(root: 9, quality: "m", bass: 9, frets: [-1, 0, 2, 2, 1, 0])
        let opts = Voicings.options("Am", "guitar", [own])
        XCTAssertEqual(opts.first, VoicingOption(voicing: Voicing(frets: [nil, 0, 2, 2, 1, 0], base: 1, barre: nil), own: true))
        XCTAssertEqual(opts.count, Voicings.voicings("Am", "guitar").count + 1)
        XCTAssertEqual(Voicings.options("Am", "ukulele", [own]).first?.own, false)
        XCTAssertEqual(Voicings.shapeKey([nil, 3, 2, 0, 1, 0]), "x,3,2,0,1,0")
    }

    func testParseAnyPage() throws {
        let html = "<html><head><meta property=\"og:title\" content=\"Grupo - Tema | Sitio\"></head><body><pre>  <b>C</b>    <b>G</b>\nhola  mundo\n<b>Am</b>  F\nadios</pre></body></html>"
        let r = Sources.parseAnyPage(html, "https://example.com/x")
        XCTAssertEqual(r?.title, "Tema")
        XCTAssertEqual(r?.artist, "Grupo")
        XCTAssertEqual(r?.body, "C    G\nhola  mundo\nAm  F\nadios")
        let ug = "<div class=\"js-store\" data-content=\"{&quot;store&quot;:{&quot;page&quot;:{&quot;data&quot;:{&quot;tab&quot;:{&quot;song_name&quot;:&quot;S&quot;,&quot;artist_name&quot;:&quot;A&quot;},&quot;tab_view&quot;:{&quot;wiki_tab&quot;:{&quot;content&quot;:&quot;[ch]C[/ch]\\nla&quot;}}}}}}\"></div>"
        let u = Sources.parseAnyPage(ug, "https://tabs.ultimate-guitar.com/tab/x")
        XCTAssertEqual(u?.title, "S")
        XCTAssertEqual(u?.body, "C\nla")
        let cc = try Sources.cifraClub.parseSearch("suggest_callback({\"response\":{\"docs\":[{\"t\":\"2\",\"d\":\"grupo\",\"u\":\"tema\",\"m\":\"Tema\",\"a\":\"Grupo\"},{\"t\":\"1\",\"d\":\"x\"}]}})")
        XCTAssertEqual(cc, [Hit(source: "cifraclub", title: "Tema", artist: "Grupo", url: "https://www.cifraclub.com/grupo/tema/")])
    }

    /// Cifra Club's 2026 page, as the in-app browser sees it: JSON-LD, the key in a button, zero-width spaces.
    func testCifraClubNewPage() {
        let html = "<html><head><script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":[\"MusicRecording\",\"Article\"],\"name\":\"Grupo - Tema\",\"byArtist\":{\"@type\":\"MusicGroup\",\"name\":\"Grupo\"}}</script></head><body>"
            + "<h2 class=\"u-srOnly\">Menú principal</h2><h1><span>Tema</span><span>(Cifra verificada)</span></h1>"
            + "<div><span>Tono<!-- -->: </span> <button type=\"button\" class=\"eVroG\" data-anchor=\"--chord-tone\">Em</button></div>"
            + "<pre class=\"_crVx\">[Intro]\n\u{200B}   <b>Em</b>   <b>B7</b>\n\u{200B}letra</pre></body></html>"
        let r = Sources.cifraClub.parseSong(html, "https://www.cifraclub.com/grupo/tema/")
        XCTAssertEqual(r, Fetched(title: "Tema", artist: "Grupo", body: "[Intro]\n   Em   B7\nletra", key: "Em", url: "https://www.cifraclub.com/grupo/tema/"))
    }

    /// What the real sites do: Ultimate Guitar sends to es.ultimate-guitar.com, LaCuerda writes ids without quotes.
    func testRealSiteShapes() throws {
        XCTAssertEqual(Sources.source(forUrl: "https://es.ultimate-guitar.com/tab/a/b-chords-1")?.id, "ug")
        XCTAssertNil(Sources.source(forUrl: "https://ultimate-guitar.com.evil.example/x"))
        XCTAssertNil(Sources.source(forUrl: "https://notultimate-guitar.com/x"))
        let lc = "<table id=s_main onclick='chOpen(event)'><tr><td>\n<a href=\"/bon_jovi/\">Bon Jovi</A></TD><td><ul class=b_main><li id='r002' lcd='R-1'><a href=\"javascript:\">Hotel California</a></li></ul></td></tr></table>" + "<script>var fns=['hotel_california','otra'];var NMAX=2;</script><script>function lOpen(n,v) { fn=''+hds[NMAX-n]+'/'+fns[NMAX-n]; }</script>"
        XCTAssertEqual(try Sources.laCuerda.parseSearch(lc), [Hit(source: "lacuerda", title: "Hotel California", artist: "Bon Jovi", url: "https://acordes.lacuerda.net/bon_jovi/hotel_california.shtml")])
        // Searching an artist lands on their page: links in #b_main, relative to the canonical, by popOrder.
        let artistPage = "<link rel='canonical' href='https://acordes.lacuerda.net/manu_chao/'><div class=a_tit><h1>Canciones y acordes de Manu Chao (chords)</h1></div>" +
            "<ul id=b_main><li id='r001' lcd='R-1'><a href=\"clandestino\">Clandestino <em>acordes</em></A></li><li id='r002'><a href=\"bongo_bong\">Bongo Bong</a></li></ul><script>popOrder = [2,1];</script>"
        let hits = try Sources.laCuerda.parseSearch(artistPage)
        XCTAssertEqual(hits.map(\.title), ["Bongo Bong", "Clandestino"])
        XCTAssertEqual(hits.first?.artist, "Manu Chao")
        XCTAssertEqual(hits.last?.url, "https://acordes.lacuerda.net/manu_chao/clandestino.shtml")
        XCTAssertNil(Sources.lcSongSlugs("<table id=s_main></table>"))
        let song = "<div id=tH1><h1><a class=r href='x'>Tema</a></h1><h2><a href=./>Grupo</a></h2></div><pre id='tCode'></pre><div id=t_body><PRE>intro\n<A>G</A>     <A>D</A>\nletra aqui</PRE></div>"
        let r = Sources.laCuerda.parseSong(song, "u")
        XCTAssertEqual(r?.title, "Tema")
        XCTAssertEqual(r?.artist, "Grupo")
        XCTAssertEqual(r?.body, "intro\nG     D\nletra aqui")
    }

    /// The tuner answers what the PWA's src/lib/tuner.js answers (vectors.json, `tuner`). The
    /// signal is generated here with the same formula; the frequency is compared within 0.05 Hz.
    func testTunerVectors() {
        let cases = list("tuner")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let f = (c["freq"] as! NSNumber).doubleValue
            let sr = (c["sampleRate"] as! NSNumber).doubleValue
            let n = int(c["n"])!
            let h = (c["harmonics"] as! [NSNumber]).map(\.doubleValue)
            let inst = c["instrument"] as! String
            let p = Tuner.detectPitch(Tuner.synth(f, sr, n, h), sampleRate: sr)
            if let want = c["detected"] as? NSNumber {
                guard let p else { XCTFail("\(f) Hz: no pitch"); continue }
                XCTAssertEqual(p.freq, want.doubleValue, accuracy: 0.05, "\(f) Hz")
                let note = c["note"] as! [String: Any]
                XCTAssertEqual(Tuner.noteOf(p.freq).midi, int(note["midi"]), "\(f) Hz midi")
                XCTAssertEqual(Tuner.noteOf(p.freq).name, note["name"] as? String, "\(f) Hz name")
                XCTAssertEqual(Tuner.nearestString(p.freq, Voicings.instruments[inst]!.tuning).index, int(c["string"]), "\(f) Hz string")
            } else {
                XCTAssertNil(p, "\(f) Hz")
            }
        }
        XCTAssertNil(Tuner.detectPitch([Double](repeating: 0, count: 2048), sampleRate: 48000))
        XCTAssertEqual(Tuner.direction(3), .inTune)
        XCTAssertEqual(Tuner.direction(-12), .up)
        XCTAssertEqual(Tuner.direction(12), .down)
    }

    /// The band filter gives the PWA's impulse response (vectors.json, `tunerBand`).
    func testTunerBandVectors() {
        let cases = list("tunerBand")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let sr = (c["sampleRate"] as! NSNumber).doubleValue
            let want = (c["impulse"] as! [NSNumber]).map(\.doubleValue)
            var imp = [Double](repeating: 0, count: want.count)
            imp[0] = 1
            Tuner.BandFilter(sampleRate: sr).process(&imp)
            for (k, w) in want.enumerated() { XCTAssertEqual(imp[k], w, accuracy: 1e-9, "\(sr) Hz sample \(k)") }
        }
    }

    /// The chromatic and string readings give the PWA's answers over a fixed sequence
    /// (vectors.json, `tunerReadings`).
    func testTunerReadingsVectors() {
        let cases = list("tunerReadings")
        XCTAssertFalse(cases.isEmpty)
        let chroma = Tuner.Chromatic()
        let stable = Tuner.Stabilizer([40, 45, 50, 55, 59, 64])
        for (k, c) in cases.enumerated() {
            let t = (c["t"] as! NSNumber).doubleValue
            let r = (c["freq"] as? NSNumber).map { Tuner.Pitch(freq: $0.doubleValue, clarity: (c["clarity"] as! NSNumber).doubleValue) }
            let gc = chroma.push(r, t)
            let gs = stable.push(r, t)
            if let w = c["chromatic"] as? [String: Any] {
                guard let gc else { XCTFail("step \(k): no chromatic"); continue }
                XCTAssertEqual(gc.freq, (w["freq"] as! NSNumber).doubleValue, accuracy: 1e-6, "step \(k) chromatic freq")
                XCTAssertEqual(gc.midi, int(w["midi"]), "step \(k) chromatic midi")
                XCTAssertEqual(gc.cents, (w["cents"] as! NSNumber).doubleValue, accuracy: 1e-6, "step \(k) chromatic cents")
            } else { XCTAssertNil(gc, "step \(k) chromatic") }
            if let w = c["stable"] as? [String: Any] {
                guard let gs else { XCTFail("step \(k): no stable"); continue }
                XCTAssertEqual(gs.freq, (w["freq"] as! NSNumber).doubleValue, accuracy: 1e-6, "step \(k) stable freq")
                XCTAssertEqual(gs.index, int(w["index"]), "step \(k) stable index")
                XCTAssertEqual(gs.cents, (w["cents"] as! NSNumber).doubleValue, accuracy: 1e-6, "step \(k) stable cents")
            } else { XCTAssertNil(gs, "step \(k) stable") }
        }
    }

    /// The chord templates are the PWA's (vectors.json, `listenTemplates`).
    func testListenTemplates() {
        let cases = list("listenTemplates")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as! String
            let got = Listen.template(name)
            if let want = c["template"] as? [NSNumber] {
                guard let got else { XCTFail("\(name): no template"); continue }
                for k in 0..<12 { XCTAssertEqual(got[k], want[k].doubleValue, accuracy: 1e-6, "\(name) \(k)") }
            } else { XCTAssertNil(got, name) }
        }
    }

    /// The chroma of a synthetic chord (MIDI notes, 5 harmonics falling as 1/h^1.5, 8192 samples at
    /// 48 kHz) is the PWA's (vectors.json, `listenChroma`).
    func testListenChroma() {
        let cases = list("listenChroma")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as! String
            let notes = (c["notes"] as! [NSNumber]).map(\.intValue)
            let want = (c["chroma"] as! [NSNumber]).map(\.doubleValue)
            var x = [Double](repeating: 0, count: 8192)
            for i in 0..<x.count {
                var v = 0.0
                for m in notes {
                    let f = 440 * pow(2, Double(m - 69) / 12)
                    for h in 1...5 { v += sin(2 * Double.pi * f * Double(h) * Double(i) / 48000) / pow(Double(h), 1.5) }
                }
                x[i] = 0.05 * v
            }
            let got = Listen.chroma(Listen.spectrum(x), sampleRate: 48000, n: 8192)
            for k in 0..<12 { XCTAssertEqual(got[k], want[k], accuracy: 1e-6, "\(name) \(k)") }
        }
    }

    /// The listener says what the PWA's says over a fixed sequence (vectors.json, `listenSeq`).
    func testListenSequence() {
        let chroma = Dictionary(uniqueKeysWithValues: list("listenChroma").map { ($0["name"] as! String, ($0["chroma"] as! [NSNumber]).map(\.doubleValue)) })
        let song = (Self.v["listenSong"] as! [String])
        let l = Listen.ChordListener(song)
        let cases = list("listenSeq")
        XCTAssertFalse(cases.isEmpty)
        var started = false
        for (k, c) in cases.enumerated() {
            let t = (c["t"] as! NSNumber).doubleValue
            let r = l.push((c["chord"] as? String).flatMap { chroma[$0] }, t)
            let out = c["out"] as! [String: Any]
            XCTAssertEqual(r.heard, out["heard"] as? String, "step \(k) heard")
            XCTAssertEqual(r.start, out["start"] as? Bool, "step \(k) start")
            started = started || r.start
        }
        XCTAssertTrue(started, "the sequence should start the scroll")
    }

    /// The list ids of a song: unique, not empty, nil when there is none (repo.js `cleanIds`).
    func testCleanIds() {
        XCTAssertEqual(Repo.cleanIds(.array([.string("a"), .string(""), .string("a"), .string("b"), .int(3)])), ["a", "b"])
        XCTAssertNil(Repo.cleanIds(.array([])))
        XCTAssertNil(Repo.cleanIds(nil))
        var song = Repo.song(.object(["id": .string("x"), "title": .string("T"), "lists": .array([.string("l1"), .string("l1")])]))!
        XCTAssertEqual(song.lists, ["l1"])
        song.lists = nil
        XCTAssertNil(Repo.entry(song)["lists"])
    }

    /// 300 invented songs, like `-demo300`.
    static func many() -> [Song] {
        let words = ["luna", "camino", "río", "canción", "noche", "corazón", "mañana", "viento", "fuego", "mar", "ciudad", "tiempo"]
        let chords = ["C", "G", "Am", "F", "Em", "D", "Bm", "E7"]
        return (0..<300).map { i in
            var d = SongDraft()
            d.title = "\(words[i % 12].capitalized) \(words[(i / 12) % 12]) \(i)"
            d.artist = "Grupo \(i % 37)"
            d.body = (0..<40).map { k in
                k % 2 == 0 ? "\(chords[(i + k) % 8])       \(chords[(i + k + 3) % 8])" : "Línea \(k) de la \(words[(i + k) % 12]) número \(i), con acentos: ñandú, acción"
            }.joined(separator: "\n")
            return Repo.make(d, id: "many\(i)")
        }
    }

    /// What one change of the library costs with 300 songs: the three sorts and a search typed
    /// letter by letter («corazon»), each as the library computes it.
    @MainActor func testLibraryFilterSpeed() {
        let m = AppModel()
        m.songs = Self.many()
        let opts = XCTMeasureOptions(); opts.iterationCount = 5
        measure(metrics: [XCTClockMetric()], options: opts) {
            for s in [AppModel.Sort.artist, .title] { m.sort = s; _ = m.visibleSongs() }
            m.listFilter = AppModel.starred; _ = m.visibleSongs(); m.listFilter = nil
            for n in 1...7 { m.filter = String("corazon".prefix(n)); _ = m.visibleSongs() }
            m.filter = ""
            _ = m.visibleSongs()
        }
    }

    /// The library computed in the model follows the songs and the filters, and a song's search
    /// text is made again when the song changes.
    @MainActor func testVisibleFollowsChanges() {
        let m = AppModel()
        m.songs = Self.many()
        XCTAssertEqual(m.visible.count, 300)
        m.filter = "Corazon"
        let hits = m.visible.count
        XCTAssertGreaterThan(hits, 0)
        XCTAssertTrue(m.visible.allSatisfy { String(decoding: m.searchKey($0).text, as: UTF8.self).contains("corazon") })
        XCTAssertTrue(AppModel.contains(Array("ñandu y acción".utf8), Array("accion".utf8)) == false, "the search text is folded first")
        XCTAssertTrue(AppModel.contains(Array("abc".utf8), Array("bc".utf8)))
        XCTAssertFalse(AppModel.contains(Array("ab".utf8), Array("abc".utf8)))
        m.filter = "pajaro"
        XCTAssertEqual(m.visible.count, 0)
        m.songs[5].body += "\nun pájaro"
        XCTAssertEqual(m.visible.map(\.id), ["many5"])
        m.filter = ""
        m.sort = .artist
        XCTAssertEqual(m.visible.first?.artist, "Grupo 0")
        m.songs[7].star = true
        m.songs[3].star = true
        m.listFilter = AppModel.starred
        XCTAssertEqual(Set(m.visible.map(\.id)), ["many3", "many7"], "«★» shows only the starred songs")
        m.starOrder = ["many7", "many3"]
        XCTAssertEqual(m.visible.map(\.id), ["many7", "many3"], "in the «★» order")
        XCTAssertEqual(m.neighbours("many7").next?.id, "many3")
        XCTAssertEqual(m.browsing("many3"), t("song.inList", ["name": "★ " + t("library.byStar"), "pos": 2, "total": 2]))
        // A list ordered by hand (not alphabetical): previous / next and the place follow that order.
        for id in ["many9", "many2", "many5"] { if let i = m.songs.firstIndex(where: { $0.id == id }) { m.songs[i].lists = ["misa"] } }
        m.setLists([SongList(id: "misa", name: "Misa", order: ["many9", "many2", "many5"], created: 1, ts: 1)])
        m.listFilter = "misa"
        XCTAssertEqual(m.visible.map(\.id), ["many9", "many2", "many5"])
        let nb = m.neighbours("many2")
        XCTAssertEqual(nb.prev?.id, "many9"); XCTAssertEqual(nb.next?.id, "many5")
        XCTAssertEqual(m.browsing("many2"), t("song.inList", ["name": "Misa", "pos": 2, "total": 3]))
        m.listFilter = nil
        XCTAssertEqual(m.browsing("many2"), t("song.inList", ["name": t("song.allSongs"), "pos": m.neighbours("many2").pos, "total": 300]))
    }

    /// The order of «★» is a record of the lists thread that is not one of your lists; a field
    /// written as null (the PWA does so for what is taken away) reads as absent.
    @MainActor func testStarredRecordAndNulls() throws {
        let m = AppModel()
        m.setLists([SongList(id: AppModel.starred, name: "★", order: ["a", "b"], created: 1, ts: 1),
                    SongList(id: "x", name: "Misa", order: [], created: 1, ts: 1)])
        XCTAssertEqual(m.lists.map(\.id), ["x"])
        XCTAssertEqual(m.starOrder, ["a", "b"])
        let e = try JSON.parse(#"{"id":"s","title":"T","artist":"","body":"C","transpose":0,"speed":3,"created":1,"ts":2,"key":null,"instrument":null,"grips":null,"shapes":null,"source":null,"star":null,"lists":null}"#)
        let song = try XCTUnwrap(Repo.song(e))
        XCTAssertFalse(song.star); XCTAssertNil(song.lists); XCTAssertNil(song.key); XCTAssertNil(song.grips); XCTAssertNil(song.shapes); XCTAssertNil(song.source); XCTAssertNil(song.instrument)
    }
}
