import XCTest

/// The app driven by taps in the simulator (debug build, `-demo`: its own store with a sample
/// song, no profile). The search goes to the real sites: it needs a network.
final class SongbookUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"] + args
        app.launch()
        return app
    }

    func testSongTransposePopupAndScroll() {
        let app = launch()
        let item = app.buttons["song-item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.tap()
        let reset = app.buttons["transpose-reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()   // the demo store keeps the last run's transposition: back to the original key
        XCTAssertEqual(reset.value as? String, "C")
        app.buttons["transpose-up"].tap()
        app.buttons["transpose-up"].tap()
        XCTAssertEqual(reset.value as? String, "D", "C + 2 should read D")

        app.buttons["chord"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["chord-pop"].waitForExistence(timeout: 3), "no big diagram")

        app.terminate()
        let again = launch(["-demoSong"])
        let sheet = again.descendants(matching: .any)["song-sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        // The sample is short: big letters make it longer than the screen.
        for _ in 0..<8 { again.buttons["font-up"].tap() }
        let title = again.staticTexts["Canción de prueba"].firstMatch
        let y0 = title.frame.minY
        again.buttons["autoscroll"].tap()
        sleep(4)
        XCTAssertLessThan(title.frame.minY, y0 - 20, "auto scroll did not move the song")
        again.buttons["autoscroll"].tap()
    }

    func testSearchOpenAndSave() {
        let app = launch()
        app.buttons["web-search"].tap()
        let q = app.textFields["web-query"]
        XCTAssertTrue(q.waitForExistence(timeout: 5))
        q.tap(); q.typeText("hotel california")
        app.buttons["web-go"].tap()
        let ug = app.buttons.matching(NSPredicate(format: "identifier == 'web-hit' AND label CONTAINS 'Chords'")).firstMatch
        XCTAssertTrue(ug.waitForExistence(timeout: 40), "no Ultimate Guitar results")
        let lc = app.staticTexts["LaCuerda"]
        XCTAssertTrue(lc.exists)
        ug.tap()
        let body = app.textViews["editor-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 40), "the song did not reach the editor")
        XCTAssertTrue((body.value as? String ?? "").contains("Am"), "the body has no chords")
        app.buttons["editor-save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["song-sheet"].waitForExistence(timeout: 10))
    }

    /// Cifra Club refuses the download: its page opens inside the app and the song comes from it.
    func testCifraClubInAppPage() {
        let app = launch()
        app.buttons["web-search"].tap()
        let q = app.textFields["web-query"]
        XCTAssertTrue(q.waitForExistence(timeout: 5))
        q.tap(); q.typeText("lamento boliviano")
        app.buttons["web-go"].tap()
        let hit = app.buttons.matching(NSPredicate(format: "identifier == 'web-hit' AND label CONTAINS 'Enanitos'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 40), "no results")
        hit.tap()
        let bring = app.buttons["bring-page"]
        let body = app.textViews["editor-body"]
        // The site may refuse (the page opens in the app) or answer (the song goes straight to the editor).
        let deadline = Date().addingTimeInterval(40)
        while !bring.exists && !body.exists && Date() < deadline { sleep(1) }
        if !body.exists {
            XCTAssertTrue(bring.exists, "neither the page nor the editor opened; toast: \(app.staticTexts["toast"].exists ? app.staticTexts["toast"].label : "-")")
            sleep(8)   // let the page load
            bring.tap()
        }
        XCTAssertTrue(body.waitForExistence(timeout: 20), "the song did not reach the editor")
        XCTAssertTrue((body.value as? String ?? "").contains("Em"), "the body has no chords")
    }
}

