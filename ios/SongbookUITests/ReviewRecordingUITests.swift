import XCTest

/// The screen recording App Review asks for (Guideline 2.1): the normal use of the songbook, slow
/// enough to follow, on a physical iPhone. Xcode records the screen while the test runs and only
/// keeps the recording of a FAILED test, so the take ends in a failure on purpose.
///
///   TEST_RUNNER_REVIEW_STEP=take xcodebuild test -project Songbook.xcodeproj -scheme Songbook \
///     -destination 'id=<UDID>' -allowProvisioningUpdates \
///     -only-testing:SongbookUITests/ReviewRecordingUITests -resultBundlePath review.xcresult
///   xcrun xcresulttool export attachments --path review.xcresult --output-path out/
///
/// It runs the debug build with `-demo` (a store of its own, no profile of the phone), writes one
/// of the invented songs of `store/demo-songs.md` and deletes it at the end. The web search only
/// lists results: nothing is imported.
///
/// Without TEST_RUNNER_REVIEW_STEP both tests skip themselves, so an ordinary test run (and Xcode
/// Cloud) never takes the recording.
final class ReviewRecordingUITests: XCTestCase {
    private let app = XCUIApplication()
    private var step: String { ProcessInfo.processInfo.environment["REVIEW_STEP"] ?? "" }

    private let title = "Morning Light", artist = "The Lanterns", key = "G"
    private let body = """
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
    """

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-demo"]
    }

    /// Leaves the phone on its home screen.
    override func tearDown() { XCUIDevice.shared.press(.home) }

    /// Read-only: what the profile menu shows on this phone (to know if it can go in the take).
    func testProbe() throws {
        try XCTSkipUnless(step == "probe")
        app.launch()
        XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 30))
        app.buttons["profile-button"].tap(); pause(3)
        dump("profile-menu")
    }

    /// THE TAKE.
    func testTake() throws {
        try XCTSkipUnless(step == "take")
        pause(2)
        app.launch()
        XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 30), "songbook did not open")
        app.buttons["lang-en"].tap(); pause(2)
        removeLeftover()

        // The library.
        pause(2)

        // The profile menu: the Dotrino profiles on this phone (the -demo store uses none of them).
        if ProcessInfo.processInfo.environment["REVIEW_PROFILE"] == "1" {
            app.buttons["profile-button"].tap(); pause(4)
            let close = app.buttons.matching(NSPredicate(format: "label IN %@", ["Close", "Cerrar"])).firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 5), "no Close in the profile menu")
            close.tap(); pause(2)
        }

        // A new song.
        app.buttons["song-new"].tap(); pause(2)
        for (id, text) in [("editor-title", title), ("editor-artist", artist), ("editor-key", key)] {
            let f = app.textFields[id]
            XCTAssertTrue(f.waitForExistence(timeout: 5))
            f.tap(); f.typeText(text); pause(1)
        }
        // The runner cannot write the pasteboard on a device («not available at this time»):
        // the song is typed, which reads the same in the recording.
        let editor = app.textViews["editor-body"]
        editor.tap(); pause(1)
        editor.typeText(body); pause(2)
        XCTAssertTrue((editor.value as? String ?? "").contains("Morning light"), "the song was not written")
        app.buttons["editor-save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["song-sheet"].waitForExistence(timeout: 5), "the song was not saved")
        pause(2)

        // Back to the library, and open it from there.
        app.buttons["back"].tap(); pause(2)
        song().tap()
        XCTAssertTrue(app.buttons["transpose-up"].waitForExistence(timeout: 5)); pause(2)

        // Key up and down.
        for _ in 0..<2 { app.buttons["transpose-up"].tap(); pause(1.5) }
        for _ in 0..<2 { app.buttons["transpose-down"].tap(); pause(1.5) }

        // A chord of the sheet, big.
        app.buttons["chord"].firstMatch.tap(); pause(2.5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap(); pause(1.5)

        // Guitar, ukulele and cuatro.
        let picker = app.buttons["instrument"]
        picker.tap(); pause(1.5)
        for id in ["ukulele", "cuatro"] {
            let b = app.buttons["instrument-\(id)"]
            XCTAssertTrue(b.waitForExistence(timeout: 3))
            if !b.isSelected { b.tap() }
            pause(1.5)
        }
        picker.tap(); pause(1)
        XCTAssertTrue(app.descendants(matching: .any)["chord-strip-cuatro"].waitForExistence(timeout: 3), "no cuatro strip")
        pause(3)

        // Bigger letters, then smaller.
        for _ in 0..<3 { app.buttons["font-up"].tap(); pause(1) }
        pause(1)

        // Auto scroll for a few seconds.
        app.buttons["autoscroll"].tap(); pause(6)
        app.buttons["autoscroll"].tap(); pause(1.5)
        for _ in 0..<3 { app.buttons["font-down"].tap(); pause(1) }
        pause(1)

        // Back to the library. The web search: the list of results only.
        app.buttons["back"].tap(); pause(2)
        app.buttons["web-search"].tap(); pause(1.5)
        let q = app.textFields["web-query"]
        XCTAssertTrue(q.waitForExistence(timeout: 5))
        q.tap(); q.typeText("morning"); pause(1)
        app.buttons["web-go"].tap()
        XCTAssertTrue(app.buttons["web-hit"].firstMatch.waitForExistence(timeout: 40), "no results")
        pause(3)
        app.swipeUp(velocity: .slow); pause(2)
        app.swipeDown(velocity: .slow); pause(1.5)
        app.buttons["back"].firstMatch.tap(); pause(3)

        // Open it again and delete it.
        song().tap()
        XCTAssertTrue(app.buttons["song-remove"].waitForExistence(timeout: 5)); pause(2)
        app.swipeDown(velocity: .slow); pause(1)
        let remove = app.buttons["song-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5)); remove.tap(); pause(2)
        confirmDelete()
        XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 5)); pause(1.5)
        XCTAssertFalse(song().exists, "the song is still there")

        continueAfterFailure = true
        XCTFail("recording")
    }

    private func song() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'song-item' AND label CONTAINS %@", title)).firstMatch
    }

    /// A confirmationDialog drops the identifier: the button is found by its text.
    private func confirmDelete() {
        let confirm = app.buttons.matching(NSPredicate(format: "label IN %@", ["Sí, eliminar", "Yes, delete"])).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap(); pause(1.5)
    }

    /// What a take that stopped half way left behind.
    private func removeLeftover() {
        while song().exists {
            song().tap()
            let remove = app.buttons["song-remove"]
            XCTAssertTrue(remove.waitForExistence(timeout: 5)); remove.tap()
            confirmDelete()
            XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 5))
        }
    }

    private func pause(_ s: TimeInterval) { Thread.sleep(forTimeInterval: s) }

    private func dump(_ name: String) {
        print("=== TREE \(name) ===\n\(app.debugDescription)\n=== END \(name) ===")
    }
}
