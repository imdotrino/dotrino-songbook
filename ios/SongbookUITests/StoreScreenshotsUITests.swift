import XCTest

/// The App Store screenshots (`store/graphics/ios/`), with the invented songs of
/// `store/demo-songs.md` (never anyone's real songs). Three screens per language: the library,
/// a song with its guitar diagrams, and the same song with guitar, ukulele and cuatro. Only runs
/// when asked:
///
///   TEST_RUNNER_SHOT_DIR=/tmp/shots xcodebuild test -project Songbook.xcodeproj -scheme Songbook \
///     -destination 'platform=iOS Simulator,id=<SIM>' -only-testing:SongbookUITests/StoreScreenshotsUITests
///
/// and, at the same time, the loop that takes them (see `shot`):
///
///   while :; do for r in /tmp/shots/*.ready; do [ -e "$r" ] && sleep 1 && \
///     xcrun simctl io <SIM> screenshot "${r%.ready}.png" && rm "$r"; done; sleep 0.3; done
///
/// It runs with `-demo` (the demo store, no profile) and DELETES every song of that store first.
final class StoreScreenshotsUITests: XCTestCase {
    private struct DemoSong { let title, artist, key, body: String }
    private struct Lang {
        let code: String
        let names: [String]          // library, song, diagrams
        let songs: [DemoSong]        // the first one is the one opened
    }

    private let langs = [
        Lang(code: "es", names: ["1-biblioteca", "2-cancion", "3-diagramas"], songs: [
            DemoSong(title: "Luz de mañana", artist: "Los Faroles", key: "G", body: """
            [Verso]
            G           D
            Abro la ventana y entra el sol
            Em          C
            canta la tetera su canción
            G           D
            tengo un día nuevo por delante
            Em      C       D
            y un café que sabe a ti

            [Coro]
            C       G
            Luz de mañana
            D           Em
            quédate un rato más
            C       G       D
            luz de mañana, no te vas
            """),
            DemoSong(title: "Camino al mar", artist: "Ana Ríos", key: "Am", body: """
            [Verso]
            Am          F
            Bajo por la calle de las flores
            C           G
            hasta donde empieza el mar
            Am          F
            llevo en el bolsillo dos canciones
            C       G       Am
            y ninguna prisa por llegar
            """),
            DemoSong(title: "Vals del patio", artist: "Trío Nogal", key: "D", body: """
            D       A
            Gira la ronda en el patio
            Bm      G
            suena la guitarra al pasar
            D       A
            uno, dos y tres, despacio
            G       A       D
            nadie se quiere marchar
            """),
        ]),
        Lang(code: "en", names: ["1-library", "2-song", "3-diagrams"], songs: [
            DemoSong(title: "Morning Light", artist: "The Lanterns", key: "G", body: """
            [Verse]
            G           D
            I open up the window, here's the sun
            Em          C
            the kettle sings a song for everyone
            G           D
            I've got a brand new day ahead of me
            Em      C       D
            and coffee warm as you can be

            [Chorus]
            C       G
            Morning light
            D           Em
            stay a little while
            C       G       D
            morning light, and let me smile
            """),
            DemoSong(title: "Road to the Sea", artist: "Anna Rivers", key: "Am", body: """
            [Verse]
            Am          F
            Walking down the street where flowers grow
            C           G
            to the place the sea begins
            Am          F
            two old songs are in my pocket
            C       G       Am
            and no hurry where the road ends
            """),
            DemoSong(title: "Courtyard Waltz", artist: "Walnut Trio", key: "D", body: """
            D       A
            Round and round the courtyard
            Bm      G
            hear the guitar passing by
            D       A
            one, two, three, and slowly
            G       A       D
            no one wants to say goodbye
            """),
        ]),
    ]

    func testStoreScreenshots() throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOT_DIR"] else {
            throw XCTSkip("store screenshots: set TEST_RUNNER_SHOT_DIR to take them")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 30), "songbook did not open")

        for lang in langs {
            app.buttons["lang-\(lang.code)"].firstMatch.tap()
            XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 5))
            removeAll(app)
            for s in lang.songs { write(app, s) }
            quiet(app)
            try shot(dir, lang.code, lang.names[0])

            app.buttons.matching(NSPredicate(format: "identifier == 'song-item' AND label CONTAINS %@", lang.songs[0].title)).firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["chord-strip-guitar"].waitForExistence(timeout: 5), "no guitar strip")
            quiet(app)
            try shot(dir, lang.code, lang.names[1])

            // Guitar, ukulele and cuatro: the picker, then closed again for the shot.
            let picker = app.buttons["instrument"]
            picker.tap()
            for id in ["ukulele", "cuatro"] {
                let b = app.buttons["instrument-\(id)"]
                XCTAssertTrue(b.waitForExistence(timeout: 3))
                if !b.isSelected { b.tap() }
            }
            picker.tap()
            XCTAssertTrue(app.descendants(matching: .any)["chord-strip-cuatro"].waitForExistence(timeout: 3), "no cuatro strip")
            sleep(1)
            try shot(dir, lang.code, lang.names[2])
            app.buttons["back"].tap()   // not saved: the song stays with the guitar only
            XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 5))
        }
    }

    /// Every song of the demo store, one by one from its screen.
    private func removeAll(_ app: XCUIApplication) {
        while app.buttons["song-item"].firstMatch.exists {
            app.buttons["song-item"].firstMatch.tap()
            let remove = app.buttons["song-remove"]
            XCTAssertTrue(remove.waitForExistence(timeout: 5))
            remove.tap()
            // A confirmationDialog drops the identifier: the button is found by its text.
            let confirm = app.buttons.matching(NSPredicate(format: "label IN %@", ["Sí, eliminar", "Yes, delete"])).firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
            XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 5))
        }
    }

    private func write(_ app: XCUIApplication, _ s: DemoSong) {
        app.buttons["song-new"].tap()
        for (id, text) in [("editor-title", s.title), ("editor-artist", s.artist), ("editor-key", s.key)] {
            let f = app.textFields[id]
            XCTAssertTrue(f.waitForExistence(timeout: 5))
            f.tap(); f.typeText(text)
        }
        let body = app.textViews["editor-body"]
        body.tap(); body.typeText(s.body)
        app.buttons["editor-save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["song-sheet"].waitForExistence(timeout: 5), "the song was not saved")
        app.buttons["back"].tap()
        XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 5))
    }

    /// No toast and no keyboard on the shot.
    private func quiet(_ app: XCUIApplication) {
        let deadline = Date().addingTimeInterval(10)
        while (app.staticTexts["toast"].exists || app.keyboards.count > 0) && Date() < deadline { usleep(300_000) }
        sleep(1)
    }

    /// The screenshot is taken by the Mac, not here: `XCUIScreen.screenshot()` times out on the
    /// simulator. The test leaves `<name>.ready` and waits until a host loop runs
    /// `xcrun simctl io <sim> screenshot <name>.png` and deletes the marker.
    private func shot(_ dir: String, _ lang: String, _ name: String) throws {
        let base = URL(fileURLWithPath: dir).appendingPathComponent("iphone-\(lang)-\(name)")
        let ready = base.appendingPathExtension("ready")
        try Data().write(to: ready)
        let deadline = Date().addingTimeInterval(60)
        while FileManager.default.fileExists(atPath: ready.path) {
            if Date() > deadline { XCTFail("store screenshots: nobody took \(base.lastPathComponent)"); return }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }
}
