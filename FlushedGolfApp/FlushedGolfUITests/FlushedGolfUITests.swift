// MARK: - FlushedGolfUITests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// UI tests for the app: Swings, with Film and Import beside it in the tab bar. The app skips onboarding when
// launched with --uitesting. The app draws its own bottom row (redesign R5, 19 Nov 2026), so the
// tabs are iPhone's own tab bar, found by their names: iOS drops identifiers given to tabs about half the time (19 Nov 2026).

import XCTest

// MARK: - LibraryTiles

/// The swing tiles on Swings. A test opens a swing with a swing found in it when there is one. The
/// query's own order is not the order on screen: on 19 Nov 2026 the first tile it returned had its
/// middle under the bottom row, so a tap missed it. The app ships no sample swing, so a test that
/// needs a swing is skipped on an empty library.
enum LibraryTiles {
    /// Home is showing again, with the tab bar. After a swing's screen closes, iOS 27's tab bar is
    /// on screen and takes taps, but about half the time the tests can no longer see its buttons
    /// (the bar reports no children; found 19 Nov 2026). So this asks for the bar, not a button.
    static func homeIsBack(_ app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
        app.navigationBars["Swings"].waitForExistence(timeout: timeout) && app.tabBars.firstMatch.waitForExistence(timeout: timeout)
    }

    static func own(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Swing '"))
    }

    /// The first swing to open: one with a swing found in it (its tile has a tempo), or any;
    /// nil with an empty library
    static func first(_ app: XCUIApplication, timeout: TimeInterval) -> XCUIElement? {
        let any = own(app).firstMatch
        guard any.waitForExistence(timeout: timeout) else { return nil }
        let found = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Swing ' AND label CONTAINS 'tempo'")).firstMatch
        // The list is lazy: a swing with a tempo may be further down than the first screenful
        // (it was, once a newer clip with no swing sat above it; 20 Nov 2026)
        for _ in 0 ..< 4 where !found.exists { app.swipeUp() }
        if found.exists { return found }
        for _ in 0 ..< 4 { app.swipeDown() }
        return any
    }

    static func all(_ app: XCUIApplication) -> [XCUIElement] {
        own(app).allElementsBoundByIndex
    }

    /// Scrolls until the tile's middle is clear of the bar at the foot of the screen, then taps it
    static func tap(_ tile: XCUIElement, in app: XCUIApplication) {
        let bars = [app.tabBars.buttons["Film"], app.buttons["library.compareSelected"]]
        for _ in 0 ..< 4 {
            guard let bar = bars.first(where: { $0.exists }), tile.frame.midY > bar.frame.minY - 16 else { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        }
        tile.tap()
    }
}

// MARK: - FlushedGolfUITests

final class FlushedGolfUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    func testAppLaunches() {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func testTwoTabsInOrder() {
        let tabBar = TabBarPage(app: app)
        XCTAssertTrue(tabBar.waitForTabBar(), "The tab bar should appear without onboarding under --uitesting")
        XCTAssertEqual(tabBar.tabTitles, ["Swings", "Film", "Import"])
    }

    /// The app opens on the golfer's swings, with Film and Import in reach
    func testOpensOnSwingsWithFilmAndImport() {
        let swings = SwingsPage(app: app)
        XCTAssertTrue(swings.navigationBar.waitForExistence(timeout: 10))
        XCTAssertTrue(swings.filmButton.waitForExistence(timeout: 5))
        XCTAssertTrue(swings.importButton.exists)
        XCTAssertTrue(swings.settingsButton.exists)
        if let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            Thread.sleep(forTimeInterval: 2)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("home.png"))
        }
    }

    /// Film opens the camera over everything, with no tab bar, and closing it returns to the swings
    func testFilmOpensTheCameraAndCloseReturns() {
        let practice = PracticePage(app: app).open()
        XCTAssertTrue(practice.closeButton.waitForExistence(timeout: 10))
        // The simulator has no camera: the screen says so, with a way to try again and the way out
        if !practice.startSessionButton.exists {
            XCTAssertTrue(app.staticTexts["Camera Unavailable"].waitForExistence(timeout: 10), "without a camera the screen says so")
            XCTAssertTrue(app.buttons["Try Again"].exists)
        }
        XCTAssertFalse(app.tabBars.buttons["Swings"].isHittable, "No bottom row over the camera")
        if let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            Thread.sleep(forTimeInterval: 2)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("camera.png"))
        }
        practice.closeButton.tap()
        XCTAssertTrue(SwingsPage(app: app).filmButton.waitForExistence(timeout: 5))
    }

    /// Tempo Trainer opens from its row on Swings; the TV help and How to Film open from Settings.
    /// Until 19 Nov 2026 the first two were in a Tools menu on Swings, and until 18 Nov all of
    /// them were in a ••• menu on the camera. How to Film from the camera's ? is in `FilmUITests`.
    /// Skipped at the end without a swing of the golfer's own: the row comes with the first one.
    func testTempoRowAndHelpInSettings() throws {
        let swings = SwingsPage(app: app)
        XCTAssertTrue(swings.filmButton.waitForExistence(timeout: 10))

        swings.settingsButton.tap()
        let tvHelp = app.buttons["settings.tvHelp"]
        XCTAssertTrue(app.buttons["settings.howToFilm"].waitForExistence(timeout: 5), "Settings has How to Film")
        // The TV has a screen of its own only from iOS 27 (`TVSupport`)
        if #available(iOS 27.0, *) {
            XCTAssertTrue(tvHelp.waitForExistence(timeout: 5), "Settings has the TV help")
            tvHelp.tap()
            XCTAssertTrue(app.navigationBars["Replays on a TV"].waitForExistence(timeout: 5), "The TV help sheet did not open from Settings")
            XCTAssertTrue(app.staticTexts["No TV connected yet."].exists, "With no display connected the sheet must say so")
            app.navigationBars["Replays on a TV"].buttons["sheet.close"].tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        } else {
            XCTAssertFalse(tvHelp.exists, "iOS 26 can only copy the phone to a TV, so nothing offers more")
        }

        app.buttons["settings.howToFilm"].tap()
        XCTAssertTrue(app.navigationBars["How to Film"].waitForExistence(timeout: 5), "How to Film did not open from Settings")
        XCTAssertFalse(app.buttons["setupGuide.done"].exists, "as help it has the one close, and no button to open the camera")
        // Settings underneath has a close of its own now, so this one is named by its sheet
        app.navigationBars["How to Film"].buttons["sheet.close"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))

        // Tempo Trainer is a card at the top of Settings (20 Nov 2026); it was a row on Swings
        let tempo = app.buttons["settings.tempo"]
        for _ in 0 ..< 4 where !tempo.exists || !tempo.isHittable { app.swipeDown() }
        XCTAssertTrue(tempo.waitForExistence(timeout: 5), "Settings has Tempo Trainer")
        tempo.tap()
        XCTAssertTrue(app.buttons["Close tempo trainer"].waitForExistence(timeout: 5), "The tempo trainer did not open from Settings")
        app.buttons["Close tempo trainer"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        app.navigationBars["Settings"].buttons["sheet.close"].tap()
        XCTAssertFalse(swings.tempoRow.exists, "and no row on Swings")
    }

    /// A training focus set in Settings shows as "Working on" on Swings, opens its own screen
    /// with what makes a rep count, and stops from there (Docs/COACH_LOOP_PLAN_2026-12-01.md).
    /// Skipped with an empty library, where Swings shows neither the row nor Report Card.
    func testAFocusIsSetShownAndStopped() throws {
        guard LibraryTiles.first(app, timeout: 10) != nil else { throw XCTSkip("Needs a swing in the library") }
        let swings = SwingsPage(app: app)
        swings.settingsButton.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let focusRow = app.buttons["settings.focus"]
        XCTAssertTrue(focusRow.waitForExistence(timeout: 5))
        focusRow.tap()
        let choice = app.buttons["focus.choice.tempoQuick"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        // Set once the baseline is worked out; the choices are off until then
        XCTAssertTrue(app.buttons["focus.choice.overTheTop"].waitForExistence(timeout: 5))
        var waited = 0.0
        while !app.buttons["focus.choice.overTheTop"].isEnabled, waited < 90 {
            Thread.sleep(forTimeInterval: 0.5)
            waited += 0.5
        }
        XCTAssertTrue(app.buttons["focus.choice.overTheTop"].isEnabled, "the focus was set")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(focusRow.label.contains("A smoother backswing"), "Settings names the focus: \(focusRow.label)")
        app.navigationBars["Settings"].buttons["sheet.close"].tap()

        let row = app.buttons["focus.row"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Swings says what is being worked on")
        XCTAssertTrue(row.label.contains("Working on: a smoother backswing"), row.label)
        if let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("focus-row.png"))
        }
        row.tap()
        XCTAssertTrue(app.staticTexts["A smoother backswing"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "A rep counts when its tempo is in the app's own range")).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["focus.next"].waitForExistence(timeout: 30), "the next step is given")
        if let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("focus-detail.png"))
        }
        let stop = app.buttons["focus.stop"]
        var swipes = 0
        while !stop.isHittable, swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        stop.tap()
        let confirm = app.buttons["Stop"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(swings.navigationBar.waitForExistence(timeout: 5))
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "no focus, no row")
    }

    /// Swings › Select, two swings, Compare: both side by side with their labels, and back
    /// (stage 5, 18 Nov 2026). Skipped when the library has fewer than two swings.
    func testCompareTwoFromSelect() throws {
        guard LibraryTiles.first(app, timeout: 10) != nil, LibraryTiles.all(app).count >= 2 else {
            throw XCTSkip("Needs two swings in the library")
        }
        let tiles = LibraryTiles.all(app)
        app.buttons["Select"].firstMatch.tap()
        let compare = app.buttons["library.compareSelected"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        XCTAssertFalse(compare.isEnabled, "Compare needs two swings")
        LibraryTiles.tap(tiles[0], in: app)
        XCTAssertFalse(compare.isEnabled)
        LibraryTiles.tap(tiles[1], in: app)
        XCTAssertTrue(compare.isEnabled, "two selected: Compare is on")
        compare.tap()

        XCTAssertTrue(app.buttons["compare.play"].waitForExistence(timeout: 10), "Compare opened")
        XCTAssertTrue(app.buttons["Side by Side"].exists)
        XCTAssertTrue(app.buttons["compare.change"].exists)
        app.buttons["compare.back"].tap()
        XCTAssertTrue(app.tabBars.buttons["Film"].waitForExistence(timeout: 5))
    }

    func testSettingsOpensFromSwings() {
        let swings = SwingsPage(app: app)
        XCTAssertTrue(swings.settingsButton.waitForExistence(timeout: 10))
        swings.settingsButton.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["settings.voicePrompts"].exists)
        app.navigationBars["Settings"].buttons["sheet.close"].tap()
        XCTAssertTrue(swings.navigationBar.waitForExistence(timeout: 5))
    }

    /// Settings › Help › Reading the Lines says what each line on a swing is (the owner, 1 Dec 2026)
    func testTheLinesAreExplainedInSettings() {
        let swings = SwingsPage(app: app)
        XCTAssertTrue(swings.settingsButton.waitForExistence(timeout: 10))
        swings.settingsButton.tap()
        let guide = app.buttons["settings.linesGuide"]
        var swipes = 0
        while !guide.isHittable, swipes < 5 {
            app.swipeUp()
            swipes += 1
        }
        guide.tap()
        XCTAssertTrue(app.navigationBars["Reading the Lines"].waitForExistence(timeout: 5))
        for title in ["Dashed: shaft at address", "Dotted: shoulders", "Solid white: your body", "Coloured: the club head"] {
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.exists, title)
        }
        XCTAssertTrue(app.staticTexts["Coming down between the lines, or under the dashed one, isn't a fault."].exists, "under the shaft line is not called a fault (1 Dec 2026)")
        if let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("lines-guide.png"))
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars["Settings"].buttons["sheet.close"].tap()
        XCTAssertTrue(swings.navigationBar.waitForExistence(timeout: 5))
    }

    /// Eco Mode is a visible switch in Settings, off by default, with its line under it (the
    /// owner, 29 Nov 2026), and the filming trials are not in the App Store build's Settings
    func testEcoModeIsInSettingsAndOffByDefault() {
        let swings = SwingsPage(app: app)
        XCTAssertTrue(swings.settingsButton.waitForExistence(timeout: 10))
        swings.settingsButton.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let eco = app.switches["settings.ecoMode"]
        var swipes = 0
        while !eco.isHittable, swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(eco.waitForExistence(timeout: 5))
        XCTAssertEqual(eco.value as? String, "0", "off by default")
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Keeps your phone cooler in the sun'")).firstMatch.exists,
            "its line says what it does"
        )
        XCTAssertFalse(app.staticTexts["Filming Trials"].exists)
        if let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("settings-eco-mode.png"))
        }
        eco.switches.firstMatch.tap()
        XCTAssertEqual(eco.value as? String, "1", "it turns on")
        eco.switches.firstMatch.tap()
        XCTAssertEqual(eco.value as? String, "0", "and off again")
        app.navigationBars["Settings"].buttons["sheet.close"].tap()
        XCTAssertTrue(swings.navigationBar.waitForExistence(timeout: 5))
    }

    func testTabButtonsHaveLabels() {
        let tabBar = TabBarPage(app: app)
        XCTAssertTrue(tabBar.waitForTabBar())
        for button in tabBar.tabs {
            XCTAssertFalse(button.label.isEmpty)
        }
    }
}

// MARK: - FlushedGolfPerformanceTests

final class FlushedGolfPerformanceTests: XCTestCase {
    func testAppLaunchPerformance() throws {
        throw XCTSkip("Launch performance tests require physical device")
    }
}

// MARK: - ScreenTourUITests

/// Not a pass/fail test. With `UX_TOUR_DIR` set (pass `TEST_RUNNER_UX_TOUR_DIR=<folder>` to
/// xcodebuild) it walks the reachable screens and writes a screenshot of each there, for a UX
/// review. Skipped otherwise. Every step finds its control by identifier or label, so the tour
/// works at any text size and on any iPhone; a control that isn't there is skipped and named in
/// `missing.txt`. Until 18 Nov 2026 it tapped positions on an iPhone 18 Pro, in the old layout with
/// a Practice tab, and most of its taps missed.
final class ScreenTourUITests: XCTestCase {
    private var app: XCUIApplication!
    private var folder: URL!
    private var missing: [String] = []

    override func setUpWithError() throws {
        guard let directory = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] else {
            throw XCTSkip("UX_TOUR_DIR not set")
        }
        folder = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let folder, !missing.isEmpty {
            try? missing.joined(separator: "\n").write(to: folder.appendingPathComponent("missing.txt"), atomically: true, encoding: .utf8)
        }
        app = nil
        super.tearDown()
    }

    private func shot(_ name: String, after delay: TimeInterval = 1.5) {
        Thread.sleep(forTimeInterval: delay)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }

    /// Taps the control if it appears; otherwise notes it and goes on
    @discardableResult
    private func tap(_ element: XCUIElement, _ name: String, timeout: TimeInterval = 5) -> Bool {
        guard element.waitForExistence(timeout: timeout), element.isHittable else {
            missing.append(name)
            return false
        }
        element.tap()
        return true
    }

    private func button(_ identifierOrLabel: String) -> XCUIElement {
        app.buttons[identifierOrLabel].firstMatch
    }

    private var firstTile: XCUIElement {
        return LibraryTiles.own(app).firstMatch
    }

    func testScreenTour() throws {
        app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        // Swings, its Tools and the camera
        _ = app.tabBars.buttons["Film"].waitForExistence(timeout: 30)
        shot("10_swings", after: 3)
        if tap(app.navigationBars["Swings"].buttons["Settings"], "Settings") {
            shot("11_settings", after: 2)
            if tap(button("settings.tvHelp"), "Replays on a TV") {
                shot("12_tv_help", after: 2)
                tap(app.navigationBars["Replays on a TV"].buttons["sheet.close"], "TV help Done")
            }
            tap(app.navigationBars["Settings"].buttons["sheet.close"], "Settings Done")
        }
        // The row is there once the golfer has a swing of their own
        if button("library.report").waitForExistence(timeout: 2) {
            if tap(button("library.report"), "Report Card") {
                shot("12_report", after: 2)
                tap(button("report.close"), "Close the Report Card")
            }
        }
        if false {
            if tap(button("library.tempo"), "Tempo Trainer") {
                shot("13_tempo", after: 2)
                if tap(button("Start tempo"), "Start tempo") {
                    shot("14_tempo_running", after: 2)
                    tap(button("Stop tempo"), "Stop tempo")
                }
                tap(button("Close tempo trainer"), "Close tempo trainer")
            }
        }
        if tap(app.tabBars.buttons["Film"], "Film") {
            shot("20_camera", after: 3)
            // The ? is there with a camera (a phone, or `--fake-camera` on the simulator)
            if button("How to film").waitForExistence(timeout: 2), tap(button("How to film"), "How to film") {
                shot("21_how_to_film", after: 2)
                app.swipeUp()
                shot("22_how_to_film_lower")
                tap(button("sheet.close"), "How to film Close")
            }
            tap(button("Close camera"), "Close camera")
        }

        // A swing: its menu, then the review and what opens from it
        if firstTile.waitForExistence(timeout: 30) {
            firstTile.press(forDuration: 1.0)
            shot("15_swing_menu")
            // Close the menu by tapping the dimmed screen over the large "Swings" title, outside the
            // menu on any iPhone and harmless if no menu opened. Not the status bar: it belongs to
            // the system, and the menu stayed open (18 Nov 2026). Choosing an item would star or
            // delete the swing.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.16)).tap()
            Thread.sleep(forTimeInterval: 1)
            if app.buttons["Delete"].exists { missing.append("Swing menu still open") }
        }
        if tap(button("library.select"), "Select") {
            shot("16_select")
            tap(button("library.select"), "Select Done")
        }
        if tap(firstTile, "First swing", timeout: 30) {
            _ = button("review.summary").waitForExistence(timeout: 600)
            if button("Pause").exists { tap(button("review.play"), "Pause") }
            shot("30_review", after: 3)
            if tap(button("review.tool.draw"), "Draw") {
                shot("31_draw")
                tap(button("draw.done"), "Draw Done")
            }
            if tap(button("review.tool.strike"), "Strike") {
                shot("32_strike", after: 2)
                tap(button("review.strike.close"), "Strike Close")
            }
            if tap(button("review.tool.compare"), "Compare") {
                shot("33_compare", after: 3)
                if button("sheet.close").waitForExistence(timeout: 2) { button("sheet.close").tap() }
            }
            if tap(button("review.tool.layers"), "Layers") {
                shot("36_layers")
                tap(button("sheet.close"), "Layers Close")
            }
            if tap(button("review.summary"), "Findings") {
                shot("34_insights", after: 3)
                app.swipeUp()
                shot("35_insights_lower")
            }
            if tap(button("review.share"), "Share") {
                shot("37_share", after: 3)
                tap(button("sheet.close"), "Share Close")
            }
            tap(button("review.back"), "Back to swings")
        }

        // Progress and Settings
        let progress = ProgressPage(app: app).open()
        if progress.navigationBar.waitForExistence(timeout: 5) {
            shot("40_progress", after: 2)
            app.swipeUp()
            shot("41_progress_lower")
            if tap(button("report.close"), "Close the Report Card"), tap(app.navigationBars["Swings"].buttons["Settings"], "Settings") {
                shot("42_settings")
                app.swipeUp()
                shot("43_settings_lower")
                tap(app.navigationBars["Settings"].buttons["sheet.close"], "Settings Close")
            }
        }
    }

    /// The player opening on the swing. With `UX_IMPORT_VIDEO` set as well (a movie file's path)
    /// it first imports that clip, answering the club question with Irons, and waits for the
    /// player to open by itself; otherwise it opens the first swing in the library.
    func testSwingFirst() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["UX_TOUR_DIR"] else { throw XCTSkip("UX_TOUR_DIR not set") }
        let folder = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        if let video = environment["UX_IMPORT_VIDEO"] {
            app.launchArguments += ["--import-video", video, "--import-ask-club"]
        }
        app.launch()

        func shot(_ name: String, after delay: TimeInterval = 2) {
            Thread.sleep(forTimeInterval: delay)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func element(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any)[identifier].firstMatch
        }

        if environment["UX_IMPORT_VIDEO"] != nil {
            let irons = element("import.club.Irons")
            XCTAssertTrue(irons.waitForExistence(timeout: 60), "the import asks which club")
            shot("A0_import_club", after: 1)
            irons.tap()
            element("import.confirm").tap()
            shot("A1_import_analysing", after: 4)
        } else {
            let tile = try XCTUnwrap(LibraryTiles.first(app, timeout: 30), "the library has a swing")
            LibraryTiles.tap(tile, in: app)
        }

        let clubMenu = element("player.clubMenu")
        XCTAssertTrue(clubMenu.waitForExistence(timeout: 600), "the player opens")
        shot("A2_player_opened", after: 1.5)
        shot("A3_player_later", after: 1.5)
        shot("A4_player_later_still", after: 2.5)

        let rangeSwitch = element("timeline.rangeSwitch")
        XCTAssertTrue(rangeSwitch.waitForExistence(timeout: 10), "the timeline offers the whole clip")
        rangeSwitch.tap(); shot("A5_whole_clip", after: 3)
        rangeSwitch.tap(); shot("A6_swing_again", after: 3)

        clubMenu.tap(); shot("A7_club_menu", after: 1.5)
        app.buttons["Wedges"].firstMatch.tap(); shot("A8_club_wedges", after: 1.5)
        clubMenu.tap(); Thread.sleep(forTimeInterval: 1)
        app.buttons["Irons"].firstMatch.tap(); shot("A9_club_irons", after: 1.5)
    }
}

// MARK: - TVReplayDeviceTests

/// The on-device test of Replays on a TV (plan stage 7), run by `Scripts/tv_device_test.sh` on the
/// owner's iPhone with their Apple TV. Skipped unless `TV_TEST` is set (the script passes
/// `TEST_RUNNER_TV_TEST=1`), so simulator runs of the suite never touch AirPlay.
///
/// It reads the TV sheet, mirrors the phone to the Apple TV from Control Centre, opens Film,
/// starts a session and hands two saved swings to it with the DEBUG "Fake swing" button, then ends
/// the session, closes the camera and stops mirroring. Each step attaches a phone screenshot and
/// its time; the script pairs them with the Apple TV's screenshots and the app's trace
/// (`--tv-trace`, `TVTrace` in TVDisplay.swift). With `TV_TEST_MANUAL` set it also waits for the
/// golfer to stand at address (the plane line) and hit one real swing.
///
/// It never taps Delete: the replay's Delete removes a real swing from the library.
final class TVReplayDeviceTests: XCTestCase {
    private var app: XCUIApplication!
    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    private let environment = ProcessInfo.processInfo.environment
    private var tvName: String { environment["TV_NAME"] ?? "" }
    private var steps: [[String: Any]] = []
    private var stepNumber = 0
    private var mirroringStarted = false

    override func setUpWithError() throws {
        guard environment["TV_TEST"] != nil else { throw XCTSkip("Run by Scripts/tv_device_test.sh on a phone with an Apple TV") }
        // A failed check is recorded and the run goes on, so one failure doesn't hide the rest
        continueAfterFailure = true
    }

    override func tearDown() {
        if mirroringStarted { stopMirroring() }
        if let data = try? JSONSerialization.data(withJSONObject: steps, options: [.prettyPrinted]) {
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
            attachment.name = "steps"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        app = nil
        super.tearDown()
    }

    // MARK: The run

    func testReplaysOnTheTV() throws {
        app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--tv-trace", "--tv-fake-swing"]
        app.launch()
        let swings = SwingsPage(app: app)
        XCTAssertTrue(swings.filmButton.waitForExistence(timeout: 30), "Swings opens")
        step("launched")

        tvSheetStep("tv_sheet_before_mirroring")

        // `--mirrored`: the owner turned Screen Mirroring on by hand before the run (their Control
        // Centre has no Screen Mirroring control, 19 Nov 2026), so it is neither started nor stopped here
        if environment["TV_MIRRORED"] != nil {
            step("mirroring_on", "started by hand before the run")
        } else {
            mirroringStarted = startMirroring()
            step("mirroring_on", mirroringStarted ? "started from Control Centre" : "not started")
            check(mirroringStarted, "Screen Mirroring to \(tvName) started from Control Centre")
        }
        pause(4)
        step("phone_mirrored_on_tv")

        tvSheetStep("tv_sheet_while_mirroring")

        // Film: the TV should change from a copy of the phone to the app's own screen
        swings.filmButton.tap()
        let start = app.buttons["practice.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15), "Film opens")
        let enabled = NSPredicate(format: "isEnabled == true")
        check(XCTWaiter().wait(for: [expectation(for: enabled, evaluatedWith: start)], timeout: 15) == .completed, "Start session is enabled (camera running)")
        pause(5)
        step("film_open")

        start.tap()
        pause(4)
        step("session_ready")

        // Two saved swings, handed over as if just recorded
        let fake = app.buttons["debug.fakeSwing"]
        for number in 1 ... 2 {
            guard fake.waitForExistence(timeout: 10) else {
                check(false, "The Fake swing button is there (DEBUG build, --tv-fake-swing)")
                break
            }
            fake.tap()
            step("fake\(number)_handed")
            check(app.staticTexts["practice.replay.saved"].waitForExistence(timeout: 10), "Fake swing \(number): the phone shows its replay (after the call-it-first wait)")
            pause(3)
            step("fake\(number)_replay_3s")
            pause(10)
            step("fake\(number)_replay_13s")
            // A tap on the picture closes the phone's replay; the TV keeps looping the swing
            let keep = app.buttons["practice.replay.close"]
            if keep.exists, keep.isHittable { keep.tap() }
            pause(2)
        }

        if environment["TV_TEST_MANUAL"] != nil {
            step("manual_waiting", "Stand at address for a few seconds, then hit one real swing")
            let third = element(labelContaining: "3 swings saved")
            let saved = third.waitForExistence(timeout: 240)
            check(saved, "A real swing was saved within 4 minutes")
            step("manual_swing_saved", saved ? "" : "no swing")
            if saved {
                pause(4)
                step("manual_replay_4s")
                pause(10)
                step("manual_replay_14s")
            }
        }

        // End the session (the dialog asks once), then close the camera
        let end = app.buttons["practice.endSession"]
        if end.waitForExistence(timeout: 5) {
            end.tap()
            let confirm = app.alerts.buttons["End Session"]
            if confirm.waitForExistence(timeout: 5) { confirm.tap() }
        }
        pause(4)
        step("session_ended")

        let close = app.buttons["Close camera"]
        check(close.waitForExistence(timeout: 10), "Close camera is there after the session")
        close.tap()
        pause(5)
        step("camera_closed")

        if mirroringStarted {
            mirroringStarted = !stopMirroring()
            pause(3)
            step("mirroring_off", mirroringStarted ? "still on" : "stopped")
            check(!mirroringStarted, "Screen Mirroring stopped from Control Centre")
        }
    }

    // MARK: Steps and checks

    /// One step: a phone screenshot and the time, attached for the script's report
    private func step(_ name: String, _ note: String = "") {
        stepNumber += 1
        let label = String(format: "%02d_%@", stepNumber, name)
        steps.append(["step": label, "time": Date().timeIntervalSince1970, "note": note])
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = label
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func check(_ passed: Bool, _ what: String) {
        steps.append(["check": what, "passed": passed, "time": Date().timeIntervalSince1970])
        XCTAssertTrue(passed, what)
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func element(label: String, in root: XCUIApplication? = nil) -> XCUIElement {
        (root ?? app).descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func element(labelContaining text: String, in root: XCUIApplication? = nil) -> XCUIElement {
        (root ?? app).descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Swings › Settings › Replays on a TV: a step with the sheet open, noting what its status says
    private func tvSheetStep(_ name: String) {
        let settings = app.navigationBars["Swings"].buttons["Settings"]
        guard settings.waitForExistence(timeout: 10) else { return step(name, "Settings not found") }
        settings.tap()
        let item = app.buttons["settings.tvHelp"]
        guard item.waitForExistence(timeout: 5) else { return step(name, "Replays on a TV not found in Settings") }
        item.tap()
        let status = app.descendants(matching: .any)["tv.status"].firstMatch
        let text = status.waitForExistence(timeout: 5) ? status.label : "tv.status not found"
        pause(1)
        step(name, text)
        app.navigationBars["Replays on a TV"].buttons["sheet.close"].tap()
        pause(1)
        app.navigationBars["Settings"].buttons["sheet.close"].tap()
        pause(1)
    }

    // MARK: Control Centre

    /// Swipes down from the top-right corner, where Control Centre opens
    private func openControlCentre() {
        let frame = springboard.frame
        let origin = springboard.coordinate(withNormalizedOffset: .zero)
        let corner = origin.withOffset(CGVector(dx: frame.width - 30, dy: 3))
        let below = origin.withOffset(CGVector(dx: frame.width - 30, dy: frame.height * 0.5))
        corner.press(forDuration: 0.1, thenDragTo: below)
        pause(1.5)
    }

    /// Back to the app: home closes Control Centre, then the app comes back to the front
    private func closeControlCentre() {
        XCUIDevice.shared.press(.home)
        pause(1)
        app.activate()
        pause(1.5)
    }

    /// The Screen Mirroring tile: "Screen Mirroring", or the TV's name while mirroring. Control
    /// Centre opens on the page last used (on the owner's phone, 19 Nov 2026, the music page), so
    /// it looks on that page, then the one before, then the ones after. If the tile is on none of
    /// them, Control Centre's elements are attached for the next fix.
    private func mirroringTile() -> XCUIElement? {
        func find() -> XCUIElement? {
            for label in ["Screen Mirroring", tvName] {
                let tile = element(label: label, in: springboard)
                if tile.exists, tile.isHittable { return tile }
            }
            return nil
        }
        let frame = springboard.frame
        let origin = springboard.coordinate(withNormalizedOffset: .zero)
        func page(down: Bool) {
            let high = origin.withOffset(CGVector(dx: frame.width * 0.5, dy: frame.height * 0.35))
            let low = origin.withOffset(CGVector(dx: frame.width * 0.5, dy: frame.height * 0.7))
            if down { high.press(forDuration: 0.05, thenDragTo: low) } else { low.press(forDuration: 0.05, thenDragTo: high) }
            pause(1.2)
        }
        pause(0.5)
        if let tile = find() { return tile }
        page(down: true)
        if let tile = find() { return tile }
        for _ in 0 ..< 3 {
            page(down: false)
            if let tile = find() { return tile }
        }
        let tree = XCTAttachment(string: springboard.debugDescription)
        tree.name = "control_centre_elements"
        tree.lifetime = .keepAlways
        add(tree)
        return nil
    }

    private func startMirroring() -> Bool {
        openControlCentre()
        step("control_centre")
        guard let tile = mirroringTile() else {
            closeControlCentre()
            return false
        }
        tile.tap()
        pause(2)
        step("mirroring_menu")
        let tv = element(labelContaining: tvName, in: springboard)
        guard tv.waitForExistence(timeout: 10) else {
            closeControlCentre()
            return false
        }
        tv.tap()
        pause(3)
        // A TV seen for the first time shows a code to type on the phone: wait for the owner
        let code = element(labelContaining: "AirPlay Code", in: springboard)
        if code.exists {
            step("airplay_code", "Type the code the TV shows")
            _ = XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: code)], timeout: 90)
        }
        let started = springboard.buttons["Stop Mirroring"].waitForExistence(timeout: 10)
        step("mirroring_chosen", started ? "Stop Mirroring shown" : "no Stop Mirroring button")
        closeControlCentre()
        return started
    }

    /// True when mirroring was stopped
    @discardableResult
    private func stopMirroring() -> Bool {
        openControlCentre()
        guard let tile = mirroringTile() else {
            closeControlCentre()
            return false
        }
        tile.tap()
        pause(2)
        let stop = springboard.buttons["Stop Mirroring"]
        let found = stop.waitForExistence(timeout: 5)
        if found { stop.tap() }
        pause(1)
        closeControlCentre()
        return found
    }
}

// MARK: - NewReviewScreenUITests

/// The redesigned review screen (redesign R2 and R5, 19 Nov 2026; Docs/REDESIGN_PLAN_2026-11-19.md),
/// the app's only review screen since R5. Opens the first swing in the library; skipped when the
/// library is empty.
final class NewReviewScreenUITests: XCTestCase {
    func testTheNewReviewScreen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        guard let tile = LibraryTiles.first(app, timeout: 5) else {
            throw XCTSkip("Needs a swing in the library")
        }
        LibraryTiles.tap(tile, in: app)

        // At rest: the sheet under the video with one line of findings
        let summary = app.buttons["review.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 600), "the sheet rests under the video with one line of findings")

        // The plan's target: the video across the screen's width, at least 75% of the screen
        let video = app.buttons["review.video"]
        XCTAssertTrue(video.waitForExistence(timeout: 5), "the video can be reached with the sheet open")
        let screen = app.windows.firstMatch.frame
        let atRest = video.frame
        XCTAssertEqual(atRest.width, screen.width, accuracy: 2, "the video fills the width")
        XCTAssertGreaterThanOrEqual(
            (atRest.width * atRest.height) / (screen.width * screen.height), 0.75,
            "the video is at least 75% of the screen"
        )

        // Tools on the video; frame step beside them. They step aside while the swing plays, so
        // stop it first.
        if app.buttons["Pause"].exists { app.buttons["review.play"].tap() }
        XCTAssertTrue(app.buttons["review.tool.layers"].waitForExistence(timeout: 5), "the tools are there once playback stops")
        XCTAssertTrue(app.buttons["review.tool.compare"].exists)
        XCTAssertTrue(app.buttons["Back one frame"].exists)
        XCTAssertTrue(app.buttons["review.play"].exists)

        // The swing's menu offers to analyse it again (22 Nov 2026). Not chosen here: it would
        // change the library's swing.
        app.buttons["review.more"].tap()
        let analyseAgain = app.buttons["Analyse Again"]
        XCTAssertTrue(analyseAgain.waitForExistence(timeout: 5), "the swing can be analysed again from its menu")
        // A touch away from the menu closes it
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.62)).tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: analyseAgain)
        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 5), .completed, "the menu closes")

        // Layers opens over the resting sheet, and closes at the leading side
        app.buttons["review.tool.layers"].tap()
        XCTAssertTrue(app.navigationBars["Layers"].waitForExistence(timeout: 5), "Layers opens from the video")
        XCTAssertTrue(app.staticTexts["Club Path"].exists)
        app.buttons["sheet.close"].tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 5))

        // Draw: the tools take the sheet, the video keeps its width, Done brings the findings back
        app.buttons["review.tool.draw"].tap()
        XCTAssertTrue(app.buttons["draw.tool.angle"].waitForExistence(timeout: 5), "Draw shows the drawing tools")
        XCTAssertTrue(app.switches["Snap to joints"].exists)
        XCTAssertTrue(app.buttons["Undo"].exists)
        XCTAssertFalse(app.buttons["review.tool.layers"].exists, "the review's tools leave while drawing")
        XCTAssertEqual(video.frame.width, screen.width, accuracy: 24, "the video stays close to full width while drawing")
        app.buttons["draw.done"].tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 5), "Done brings the findings back")
        XCTAssertFalse(app.buttons["draw.tool.angle"].exists)

        // Pulled up: the findings, with the whole video smaller above them
        summary.tap()
        let title = app.staticTexts["review.findings.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "pulling the sheet up shows What This Swing Showed")
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in video.frame.height < atRest.height - 100 }, object: nil
        )
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 5), .completed, "the video shrinks as the sheet rises")
        XCTAssertLessThanOrEqual(video.frame.maxY, title.frame.minY, "the whole video stays above the findings")
        XCTAssertEqual(video.frame.midX, screen.midX, accuracy: 2, "and centred")
        // The advice is the app's own, there at once: Apple's model no longer rewords it (M5, 6 Dec 2026)
        let advice = app.descendants(matching: .any)["review.findings.advice"]
        XCTAssertTrue(advice.waitForExistence(timeout: 5))
        XCTAssertTrue(advice.label.contains("The app's own advice"), advice.label)
        XCTAssertFalse(app.staticTexts["Writing the coaching…"].exists, "nothing waits on a model")

        // The measurement cards (the owner's wording, 6 Dec 2026): every swing found has one, for
        // its tempo or for nothing standing out. More about it opens behind a tap.
        let more = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'review.card.' AND identifier ENDSWITH '.more'")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "a measurement card under what it is about")
        let key = String(more.identifier.dropFirst("review.card.".count).dropLast(".more".count))
        var swipes = 0
        while !more.isHittable, swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        more.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["review.card.\(key).limits"].waitForExistence(timeout: 5),
            "More about this shows what it doesn't tell you"
        )
        let back = app.buttons["review.back"]
        var downs = 0
        while !back.isHittable, downs < 8 {
            app.swipeDown()
            downs += 1
        }

        // Back leaves nothing behind on Swings
        back.tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app), "back on Swings, with the tab bar")
        XCTAssertFalse(app.buttons["review.play"].waitForExistence(timeout: 2), "the sheet goes with the screen")
    }
}

// MARK: - ReviewFocusUITests

/// A swing's "one thing to work on" becomes the training focus from its own card
/// (Docs/COACH_LOOP_PLAN_2026-12-01.md, change A). None of the simulator's six fixture swings has
/// anything to train (each is "keep this one" or has no swing found), so until 7 Dec 2026 this
/// test always skipped there. It now brings its own swing, as `FilmUITests` does: a face-on wedge
/// from the 17 Nov range, tempo about 4:1 ("keep the backswing moving to the top"), imported at
/// launch and deleted at the end, so the library is left as it was. The clip is kept outside git:
/// without it the test is skipped.
final class ReviewFocusUITests: XCTestCase {
    func testASwingsThingToWorkOnBecomesTheFocus() throws {
        continueAfterFailure = false
        let clip = KeptOutsideGit.root
            .appendingPathComponent("TestVideos/CaptureProbe/2026-11-17/range/20261117-174821_faceon_wedge_1920x1080_240fps_1-2000.mov")
        guard FileManager.default.fileExists(atPath: clip.path) else {
            throw XCTSkip("The 17 Nov range clip is not on this Mac (it is kept outside git)")
        }

        // What is there before, from a launch that imports nothing
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        XCTAssertTrue(LibraryTiles.homeIsBack(app, timeout: 15))
        _ = LibraryTiles.own(app).firstMatch.waitForExistence(timeout: 5)
        let before = LibraryTiles.all(app).map { $0.label }

        // No focus to begin with (a run that failed may have left one)
        func clearFocus() {
            app.navigationBars["Swings"].buttons["Settings"].tap()
            app.buttons["settings.focus"].tap()
            app.buttons["focus.choice.none"].tap()
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.navigationBars["Settings"].buttons["sheet.close"].tap()
        }
        clearFocus()
        XCTAssertTrue(app.buttons["focus.row"].waitForNonExistence(timeout: 5))

        // The imported swing is the newest, so the first row: delete it, and only it
        func isImport(_ tile: XCUIElement) -> Bool {
            tile.exists && !before.contains(tile.label) && tile.label.contains("Wedges")
        }
        func deleteImported() -> Bool {
            let newest = LibraryTiles.own(app).firstMatch
            guard newest.waitForExistence(timeout: 10), isImport(newest) else { return false }
            app.buttons["library.select"].tap()
            newest.tap()
            app.buttons["library.deleteSelected"].tap()
            let confirm = app.buttons["Delete swing"]
            guard confirm.waitForExistence(timeout: 5) else { return false }
            confirm.tap()
            return LibraryTiles.homeIsBack(app)
        }
        // Left by a failure part way (the last step deletes it): a fresh launch, then the same delete
        addTeardownBlock {
            if LibraryTiles.homeIsBack(app, timeout: 2), !isImport(LibraryTiles.own(app).firstMatch) { return }
            app.terminate()
            app.launchArguments = ["--uitesting"]
            app.launch()
            _ = LibraryTiles.homeIsBack(app, timeout: 15)
            let newest = LibraryTiles.own(app).firstMatch
            if newest.waitForExistence(timeout: 10), isImport(newest) {
                XCTAssertTrue(deleteImported(), "the imported swing was left by a failure and not deleted: remove it by hand")
            }
        }

        // The import analyses the clip and opens its review by itself
        app.terminate()
        app.launchArguments = ["--uitesting", "--import-dated-now", "--import-video", clip.path, "--import-club", "wedges"]
        app.launch()
        let summary = app.buttons["review.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 600), "the imported swing's review opens")
        summary.tap()
        XCTAssertTrue(app.staticTexts["review.findings.title"].waitForExistence(timeout: 5))
        let make = app.buttons["review.focus.make"]
        var swipes = 0
        while !make.exists || !make.isHittable, swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(make.exists, "a slow backswing has something to train: Make This My Focus")
        make.tap()
        // Asks first if another focus is set
        let instead = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Work on'")).firstMatch
        if instead.waitForExistence(timeout: 2) { instead.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["review.focus.current"].waitForExistence(timeout: 60), "the card says it is the focus now")
        if let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("review-focus.png"))
        }

        // The sheet down again, so the screen's Back is reachable
        let back = app.buttons["review.back"]
        var downs = 0
        while !back.isHittable, downs < 8 {
            app.swipeDown()
            downs += 1
        }
        back.tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app))

        // Swings says so, and the focus is cleared again in Settings
        XCTAssertTrue(app.buttons["focus.row"].waitForExistence(timeout: 10))
        clearFocus()
        XCTAssertTrue(app.buttons["focus.row"].waitForNonExistence(timeout: 5))

        // Leave the library as it was
        XCTAssertTrue(deleteImported(), "the imported swing is the first row and is deleted")
        XCTAssertEqual(LibraryTiles.all(app).map { $0.label }, before, "the library is as it was")
    }
}

// MARK: - StrobeEffectUITests

/// Strobe Effect (the owner, 2 Dec 2026): a tool in the review for swings filmed at 240 fps that
/// draws each club head as the swing plays, and an option in Share. Opens the first swing, which
/// on the test simulator is filmed at 240 fps; skipped when the library is empty.
final class StrobeEffectUITests: XCTestCase {
    func testStrobeEffectIsATool240fpsSwingsCanShare() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        guard let tile = LibraryTiles.first(app, timeout: 10) else { throw XCTSkip("Needs a swing in the library") }
        LibraryTiles.tap(tile, in: app)
        XCTAssertTrue(app.buttons["review.summary"].waitForExistence(timeout: 600))
        // The tools step aside while the swing plays: stop it first
        if app.buttons["Pause"].exists { app.buttons["review.play"].tap() }
        let tool = app.buttons["review.tool.strobe"]
        guard tool.waitForExistence(timeout: 5) else {
            throw XCTSkip("The first swing is not filmed at 240 fps, so it has no Strobe Effect")
        }
        XCTAssertEqual(tool.value as? String, "Off")
        // Playback may start just after the check above: stop it again and wait for the rail
        for _ in 0 ..< 20 where !tool.isHittable {
            if app.buttons["Pause"].exists { app.buttons["review.play"].tap() }
            Thread.sleep(forTimeInterval: 0.5)
        }
        tool.tap()
        XCTAssertEqual(tool.value as? String, "On")
        // Made in the background: the label says so meanwhile
        let ready = NSPredicate(format: "label CONTAINS 'Strobe Effect'")
        var waited = 0.0
        while !ready.evaluate(with: tool), waited < 90 {
            Thread.sleep(forTimeInterval: 0.5)
            waited += 0.5
        }
        XCTAssertTrue(ready.evaluate(with: tool), "the heads were made: \(tool.label)")
        XCTAssertEqual(tool.value as? String, "On", "still on once made")
        // Played through, the heads build up and stay; the tools come back when it stops
        app.buttons["review.play"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 6)
        if app.buttons["Pause"].exists { app.buttons["review.play"].tap() }
        if let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("strobe-review.png"))
        }
        // Share offers it, already on
        app.buttons["review.share"].firstMatch.tap()
        let row = app.switches["Strobe Effect"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Share offers Strobe Effect for a 240 fps swing")
        XCTAssertEqual(row.value as? String, "1", "on, as it is in the review")
        if let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("strobe-share.png"))
        }
        // One or the other, never both (the owner, 2 Dec 2026)
        let path = app.switches["Club Path"]
        XCTAssertTrue(path.exists)
        XCTAssertEqual(path.value as? String, "0", "the path is off while the heads are shared")
        guard path.isEnabled else { return }
        path.switches.firstMatch.tap()
        assertValue(of: path, becomes: "1", "the path turns on")
        assertValue(of: row, becomes: "0", "turning the path on turns the heads off")
        row.switches.firstMatch.tap()
        assertValue(of: row, becomes: "1", "the heads turn on")
        assertValue(of: path, becomes: "0", "and the other way round")
    }

    /// A switch's value can be read before its tap has taken effect on a busy Mac (28 Dec 2026)
    private func assertValue(of element: XCUIElement, becomes value: String, _ message: String) {
        let changed = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 5), .completed, message)
    }
}

// MARK: - ReviewZoomAndSwipeUITests

/// Pinch to zoom, drawing while zoomed, and a sideways swipe to the next swing (users' feedback,
/// 28 Nov 2026; Docs/USER_FEEDBACK_PLAN_2026-11-28.md, items 1 and 5). Nothing is kept: the line
/// drawn is undone. Skipped with fewer than two swings in the library.
final class ReviewZoomAndSwipeUITests: XCTestCase {
    /// Which swing is on show: the video's label names it ("Swing video, Swing 3 · Today 18:39")
    private func shownSwing(_ app: XCUIApplication) -> String? {
        let video = app.buttons["review.video"]
        return video.waitForExistence(timeout: 30) ? video.label : nil
    }

    /// With `UX_TOUR_DIR` set, a screenshot of each step, for checking the layout on other phones
    private func snapshot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] else { return }
        Thread.sleep(forTimeInterval: 1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    func testPinchDrawWhileZoomedAndSwipeToTheNextSwing() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        guard let tile = LibraryTiles.first(app, timeout: 5) else {
            throw XCTSkip("Needs two swings in the library")
        }
        LibraryTiles.tap(tile, in: app)
        let video = app.buttons["review.video"]
        XCTAssertTrue(app.buttons["review.play"].waitForExistence(timeout: 600))
        if app.buttons["Pause"].exists { app.buttons["review.play"].tap() }
        snapshot("review_paused")

        // Pinch: the zoom shows as on the Camera app
        let zoom = app.buttons["review.zoom"]
        XCTAssertFalse(zoom.exists, "no zoom label at 1×")
        video.pinch(withScale: 2.5, velocity: 1)
        XCTAssertTrue(zoom.waitForExistence(timeout: 5), "a pinch zooms the video")
        snapshot("review_zoomed")

        // Drawing while zoomed: the canvas has the touch, and the zoom stays
        app.buttons["review.tool.draw"].tap()
        XCTAssertTrue(app.buttons["draw.tool.angle"].waitForExistence(timeout: 5))
        let undo = app.buttons["Undo"]
        XCTAssertFalse(undo.isEnabled, "nothing drawn yet")
        let from = video.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
        from.press(forDuration: 0.1, thenDragTo: video.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6)))
        XCTAssertTrue(undo.waitForEnabled(timeout: 5), "a line drawn while zoomed: the drag went to the canvas, not to a pan")
        undo.tap()
        snapshot("review_drawn_zoomed")
        app.buttons["draw.done"].tap()
        snapshot("review_after_drawing")
        XCTAssertTrue(zoom.waitForExistence(timeout: 5), "the zoom is kept after drawing")

        // Back to 1×, then a swipe to the left opens the next swing down the list
        zoom.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: zoom)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed, "the label takes the video back to 1×")
        let before = try XCTUnwrap(shownSwing(app))
        // A deliberate sideways drag across the middle of the picture, clear of the tools at the
        // right. The swing opened may be the last in the list, where a swipe to the left only
        // bumps: then a swipe to the right, which must open the one above it.
        // Faint arrows say a swipe opens another swing, shown for 3 s on the swing it opens
        // (29 Nov 2026): looked for at once, before anything slower
        let hint = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'review.swipeHint.'")).firstMatch
        var hintSeen = false
        func drag(from: CGFloat, to: CGFloat) {
            video.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.45))
                .press(forDuration: 0.05, thenDragTo: video.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.47)), withVelocity: 600, thenHoldForDuration: 0)
            if !hintSeen, hint.waitForExistence(timeout: 1.5) {
                hintSeen = true
                if let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
                    try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("review-swipe-hint.png"))
                }
            }
            sleep(2)
        }
        drag(from: 0.6, to: 0.1)
        if shownSwing(app) == before { drag(from: 0.3, to: 0.85) }
        snapshot("review_just_swiped")
        guard app.buttons["review.back"].waitForExistence(timeout: 10) else {
            return XCTFail("the review is still on screen after the swipe")
        }
        let after = try XCTUnwrap(shownSwing(app))
        XCTAssertNotEqual(before, after, "the swipe opened another swing")
        // At least one side has a swing to go to, since one was just swiped from
        XCTAssertTrue(hintSeen, "an arrow shows where a swipe leads")
        let hintGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: hint)
        XCTAssertEqual(XCTWaiter().wait(for: [hintGone], timeout: 6), .completed, "and goes after a few seconds")
        snapshot("review_swiped")

        // Back still returns to Swings at once
        app.buttons["review.back"].tap()
        snapshot("review_back")
        // On an iPhone Duo's outer screen the tabs are a column at the side and Swings has no bar
        XCTAssertTrue(
            LibraryTiles.homeIsBack(app, timeout: 5) || app.staticTexts["Swings"].waitForExistence(timeout: 5),
            "back on Swings after one tap"
        )
    }
}

private extension XCUIElement {
    func waitForEnabled(timeout: TimeInterval) -> Bool {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: self)
        return XCTWaiter().wait(for: [enabled], timeout: timeout) == .completed
    }
}

// MARK: - NoSwingReviewUITests

/// A clip in which no swing was found still opens: the whole clip plays, the sheet is up and says
/// why, and nothing says the swing could not be loaded. Until 19 Nov 2026 the redesigned review
/// screen took the reason for a failure, showed "Could not load this swing" and closed; opened
/// straight from an import, the alert also stopped the sheet appearing. Skipped without such a
/// clip in the library.
final class NoSwingReviewUITests: XCTestCase {
    func testAClipWithNoSwingStillOpens() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Swing ' AND label CONTAINS 'no swing found'")).firstMatch
        guard tile.waitForExistence(timeout: 10) else {
            throw XCTSkip("Needs a clip with no swing found in the library")
        }
        LibraryTiles.tap(tile, in: app)

        let play = app.buttons["review.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 30), "the sheet is up, with Play")
        XCTAssertTrue(app.descendants(matching: .any)["review.noSwing"].firstMatch.waitForExistence(timeout: 10), "the sheet says the whole clip is shown")
        XCTAssertFalse(app.alerts.firstMatch.exists, "a clip with no swing is not a swing that could not be loaded")
        // The way on (25 Dec 2026): how to film, opened over the review and closed again
        let howToFilm = app.buttons["review.howToFilm"]
        XCTAssertTrue(howToFilm.waitForExistence(timeout: 10) && howToFilm.isHittable, "How to Film is on the resting sheet")
        howToFilm.tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(app.staticTexts["How to Film"].waitForExistence(timeout: 10) && close.waitForExistence(timeout: 5), "How to Film opens")
        close.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 10), "and closes back to the swing")

        // The video keeps its place above the sheet: across the screen, or most of its height
        let video = app.buttons["review.video"]
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(
            video.frame.width >= screen.width - 1 || video.frame.height >= screen.height * 0.5,
            "the video is \(video.frame.size) on a \(screen.size) screen"
        )
        if let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            Thread.sleep(forTimeInterval: 2)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("review_no_swing.png"))
        }

        app.buttons["review.back"].tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app), "Back returns to Swings, with the tab bar")
        // The bar works after coming back, wherever the tests can or can't see its buttons: by place
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94)).tap()
        XCTAssertTrue(app.buttons["Close camera"].waitForExistence(timeout: 10), "the tab bar takes a tap after a swing closes: Film opened")
    }
}

// MARK: - CompareAndShareUITests

/// Share, choosing the other swing, and Compare, as rebuilt in redesign R5 (19 Nov 2026), opened
/// from a swing's review. Nothing is saved or sent: Save to Photos and Share are not pressed.
/// Skipped with fewer than two swings in the library.
final class CompareAndShareUITests: XCTestCase {
    func testShareThenCompareFromTheReview() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        func shot(_ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] else { return }
            Thread.sleep(forTimeInterval: 1.5)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("compare_" + name + ".png"))
        }

        guard let tile = LibraryTiles.first(app, timeout: 10), LibraryTiles.all(app).count >= 2 else {
            throw XCTSkip("Needs two swings in the library")
        }
        LibraryTiles.tap(tile, in: app)
        let play = app.buttons["review.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 60), "the review opened")
        if app.buttons["Pause"].exists { play.tap() }

        // Share: a sheet with the one close, three switches, one green button; no Done alone
        app.buttons["review.share"].tap()
        XCTAssertTrue(app.navigationBars["Share"].waitForExistence(timeout: 10))
        let close = app.buttons["sheet.close"]
        XCTAssertTrue(close.exists)
        XCTAssertLessThan(close.frame.midX, app.windows.firstMatch.frame.midX, "the close is at the leading side")
        XCTAssertFalse(app.navigationBars["Share"].buttons["Done"].exists, "no Done standing alone")
        XCTAssertTrue(app.buttons["share.save"].exists, "Save to Photos")
        XCTAssertTrue(app.buttons["share.share"].exists, "Share…")
        for name in ["Club Path", "Body", "Flushed Golf Logo"] {
            XCTAssertTrue(app.switches[name].exists, "\(name) has a switch")
        }
        shot("1_share")
        close.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 5))

        // Choosing the other swing: the other swings as tiles, by day
        let compareTool = app.buttons["review.tool.compare"]
        if !compareTool.isHittable, app.buttons["Pause"].exists { play.tap() }
        XCTAssertTrue(compareTool.waitForExistence(timeout: 5))
        compareTool.tap()
        XCTAssertTrue(app.navigationBars["Compare With"].waitForExistence(timeout: 10))
        let others = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Swing '"))
        XCTAssertTrue(others.firstMatch.waitForExistence(timeout: 5), "the other swings are offered as tiles")
        shot("2_picker")
        let other = others.allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(other, "one of them can be tapped")
        other?.tap()

        // Compare: both swings, one timeline, each swing's numbers
        let playBoth = app.buttons["compare.play"]
        XCTAssertTrue(playBoth.waitForExistence(timeout: 15), "Compare opened")
        XCTAssertTrue(app.staticTexts["compare.lineUp"].exists, "it says how the two are lined up")
        XCTAssertTrue(app.descendants(matching: .any)["compare.timeline"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Side by Side"].isSelected)
        shot("3_side_by_side")
        app.buttons["Overlaid"].tap()
        XCTAssertTrue(app.buttons["Overlaid"].isSelected)
        shot("4_overlaid")
        app.buttons["Side by Side"].tap()

        // Change opens the same picker; its close leaves the pair as it was
        app.buttons["compare.change"].tap()
        XCTAssertTrue(app.navigationBars["Compare With"].waitForExistence(timeout: 10))
        app.buttons["sheet.close"].tap()
        XCTAssertTrue(playBoth.waitForExistence(timeout: 5))

        app.buttons["compare.back"].tap()
        XCTAssertTrue(play.waitForExistence(timeout: 10), "Back returns to the review")
        app.buttons["review.back"].tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app), "back on Swings, with the tab bar")
    }
}

// MARK: - ProgressUITests

/// The Report Card (Progress as rebuilt in redesign R5, a row on Swings since 20 Nov 2026), and
/// Import from the tab bar and from +. Skipped on an
/// empty library.
final class ProgressUITests: XCTestCase {
    func testProgressAndImportFromTheTabBar() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        func shot(_ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] else { return }
            Thread.sleep(forTimeInterval: 1.5)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("progress_" + name + ".png"))
        }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

        guard LibraryTiles.first(app, timeout: 10) != nil else { throw XCTSkip("Needs a swing in the library") }

        // Import is in the tab bar: it asks where from, and the tab stays as it was
        app.tabBars.buttons["Import"].tap()
        XCTAssertTrue(app.buttons["From Photos"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["From Files"].exists)
        shot("0_import")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(app.navigationBars["Swings"].waitForExistence(timeout: 5), "still on Swings")

        // + on Swings asks the same (once the first dialog has finished going away)
        Thread.sleep(forTimeInterval: 1)
        app.buttons["library.add"].tap()
        XCTAssertTrue(app.buttons["From Photos"].waitForExistence(timeout: 5), "+ imports too")
        // Below the menu, which opens over the + itself
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()

        let report = app.buttons["library.report"]
        XCTAssertTrue(report.waitForExistence(timeout: 5), "Swings has a Report Card row")
        report.tap()
        XCTAssertTrue(app.navigationBars["Report Card"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("progress.week").waitForExistence(timeout: 5), "Last 7 Days")
        XCTAssertTrue(element("progress.tempo").exists, "Tempo")
        XCTAssertTrue(app.staticTexts["Last 7 Days"].exists)
        shot("1_all")

        // A club's numbers
        app.buttons["progress.filter.wedges"].tap()
        XCTAssertTrue(app.buttons["progress.filter.wedges"].isSelected)
        XCTAssertTrue(app.staticTexts["Wedges"].exists || element("progress.week").exists)
        shot("2_wedges")
        app.buttons["progress.filter.all"].tap()

        // The swing of the week opens, with no tab bar over it, and comes back here
        let typical = app.buttons["progress.typical"]
        guard typical.waitForExistence(timeout: 3) else { return }
        if !typical.isHittable { app.swipeUp() }
        typical.tap()
        XCTAssertTrue(app.buttons["review.play"].waitForExistence(timeout: 60), "the swing opened")
        XCTAssertTrue(app.buttons["review.back"].waitForExistence(timeout: 5), "the swing itself is on screen, not only its sheet")
        app.buttons["review.back"].tap()
        XCTAssertTrue(app.navigationBars["Report Card"].waitForExistence(timeout: 10), "back on the Report Card")
        app.buttons["report.close"].tap()
        XCTAssertTrue(app.navigationBars["Swings"].waitForExistence(timeout: 5), "closing it returns to Swings")
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5), "with the tab bar")
    }
}

// MARK: - FirstOpenUITests

/// First open as rebuilt in redesign R5 (19 Nov 2026): two screens over home, then home itself.
/// Launched with `--first-open`, which shows first open whether or not it has been seen. The
/// hand is put back as it was. Nothing is added to the library: the app ships no sample swing.
final class FirstOpenUITests: XCTestCase {
    func testFirstOpen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--first-open"]
        app.launch()

        func shot(_ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] else { return }
            Thread.sleep(forTimeInterval: 1.5)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("first_" + name + ".png"))
        }

        // Welcome: the name, one sentence, one button; home is underneath and out of reach
        let getStarted = app.buttons["welcome.getStarted"]
        XCTAssertTrue(getStarted.waitForExistence(timeout: 15), "first open starts on Welcome")
        XCTAssertTrue(app.staticTexts["Flushed Golf"].exists)
        XCTAssertFalse(app.tabBars.buttons["Film"].isHittable, "home is under first open, out of reach")
        shot("1_welcome")
        getStarted.tap()

        // The tour: six pages, Next through them, Continue on the last (25 Nov 2026)
        let next = app.buttons["welcome.tourNext"]
        XCTAssertTrue(next.waitForExistence(timeout: 5), "the tour follows Welcome")
        XCTAssertTrue(app.buttons["welcome.tourSkip"].exists)
        XCTAssertTrue(app.staticTexts["Film Hands-Free"].exists)
        shot("1b_tour")
        for _ in 0 ..< 5 { next.tap() }
        XCTAssertTrue(app.staticTexts["Save, Compare and Share"].waitForExistence(timeout: 3))
        XCTAssertEqual(next.label, "Continue")
        next.tap()

        // Which way: two choices, one chosen, and it can be changed
        let right = app.buttons["welcome.hand.right"]
        let left = app.buttons["welcome.hand.left"]
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Which Way Do You Swing?"].exists)
        XCTAssertNotEqual(right.isSelected, left.isSelected, "one of the two is chosen")
        let wasLeft = left.isSelected
        (wasLeft ? right : left).tap()
        XCTAssertEqual(left.isSelected, !wasLeft, "the other can be chosen")
        (wasLeft ? left : right).tap()
        XCTAssertEqual(left.isSelected, wasLeft, "and put back")
        shot("2_hand")

        // Then home: no third screen asking how to start
        app.buttons["welcome.continue"].tap()
        let film = app.tabBars.buttons["Film"]
        XCTAssertTrue(film.waitForExistence(timeout: 10))
        let reachable = NSPredicate(format: "isHittable == true")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: reachable, evaluatedWith: film)], timeout: 5), .completed, "home is in reach once first open is done")
        XCTAssertFalse(app.staticTexts["How do you want to start?"].exists, "the third screen has gone")
        XCTAssertFalse(app.buttons["welcome.continue"].exists)

        // Home as it is: the golfer's swings, or an empty library that says what to do. No sample
        // swing is added or offered.
        XCTAssertTrue(
            LibraryTiles.own(app).firstMatch.waitForExistence(timeout: 5) || app.staticTexts["No Swings Yet"].exists,
            "home shows the swings, or says there are none yet"
        )
        XCTAssertFalse(app.buttons["start.sample"].exists, "no sample swing is offered")
        XCTAssertFalse(app.descendants(matching: .any)["import.progress"].firstMatch.exists, "nothing is imported at first open")
        shot("3_home")
    }
}

// MARK: - PolishTourUITests

/// A walk through every screen for the polish pass (R6, 21 Nov 2026). It asserts nothing: with
/// `UX_TOUR_DIR` set it saves a picture of each screen and a list of what VoiceOver would find
/// wrong on it (a button with no name, a name that is a symbol's file name). Run it at the usual
/// text size and at the largest (`xcrun simctl ui <udid> content_size …`) and read the results.
/// It changes nothing in the library.
final class PolishTourUITests: XCTestCase {
    private var folder: URL? {
        ProcessInfo.processInfo.environment["UX_TOUR_DIR"].map { URL(fileURLWithPath: $0) }
    }

    private var findings: [String] = []

    /// On the screen, judged from its frame: asking XCUITest whether a half-hidden control can be
    /// hit records a failure of its own
    private func onScreen(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        guard frame.width > 0, frame.height > 0 else { return false }
        return app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    /// `audit: false` for a screen that is gone in a few seconds: the picture only
    private func look(_ app: XCUIApplication, _ name: String, audit: Bool = true) {
        guard let folder else { return }
        Thread.sleep(forTimeInterval: audit ? 1.2 : 0.4)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
        guard audit else { return }
        // A control partly off the side of the screen
        let screen = app.windows.firstMatch.frame
        for button in app.buttons.allElementsBoundByIndex where button.exists {
            let frame = button.frame
            guard frame.width > 0, frame.midY > 0, frame.midY < screen.height else { continue }
            if frame.minX < -1 || frame.maxX > screen.width + 1, frame.maxX > 0, frame.minX < screen.width, !button.identifier.hasPrefix("library.filter") {
                findings.append("\(name): \(button.label.isEmpty ? button.identifier : button.label) runs off the side of the screen, at \(frame)")
            }
        }
        // What VoiceOver reads: every button needs a name in words
        let buttons = app.buttons.allElementsBoundByIndex.filter { onScreen($0, in: app) }
        let named = buttons.filter { !$0.label.isEmpty }.map { $0.frame }
        for button in buttons {
            let label = button.label
            // A menu is seen twice, once inside itself without its name: not a finding
            let insideNamed = named.contains { $0.insetBy(dx: -2, dy: -2).contains(button.frame) }
            if label.isEmpty, !insideNamed {
                findings.append("\(name): a button with no name (\(button.identifier.isEmpty ? "no identifier" : button.identifier)) at \(button.frame)")
            } else if label.contains(".") && !label.contains(" ") && label.lowercased() == label {
                findings.append("\(name): a button named like a symbol: \(label)")
            }
            // Under an open sheet the screen is drawn a little smaller: 44 pt measures 42
            if button.frame.width < 41.5 || button.frame.height < 41.5 {
                findings.append("\(name): \(label.isEmpty ? button.identifier : label) is \(Int(button.frame.width)) x \(Int(button.frame.height)) pt, under 44")
            }
        }
        // Pictures are not listed: XCUITest reports images VoiceOver never stops on (a
        // hidden picture, a tab's icon), so its list says nothing about what is read
    }

    private func tap(_ element: XCUIElement, wait: TimeInterval = 5) -> Bool {
        guard element.waitForExistence(timeout: wait) else { return false }
        // A sheet that is closing still covers what is under it
        Thread.sleep(forTimeInterval: 0.9)
        let frame = element.frame
        let screen = XCUIScreen.main.screenshot().image.size
        guard frame.width > 0, frame.midX > 0, frame.midX < screen.width, frame.midY > 0, frame.midY < screen.height else { return false }
        element.tap()
        return true
    }

    /// Closes the sheet on top: under it another sheet may have a close button of the same name
    @discardableResult
    private func closeSheet(_ app: XCUIApplication) -> Bool {
        Thread.sleep(forTimeInterval: 0.9)
        guard let top = app.buttons.matching(identifier: "sheet.close").allElementsBoundByIndex.last(where: { $0.exists }) else { return false }
        top.tap()
        return true
    }

    override func tearDown() {
        if let folder {
            try? findings.joined(separator: "\n").write(to: folder.appendingPathComponent("voiceover-" + name.replacingOccurrences(of: "[^A-Za-z]", with: "", options: .regularExpression) + ".txt"), atomically: true, encoding: .utf8)
        }
        super.tearDown()
    }

    func testFirstOpen() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--first-open"]
        app.launch()
        guard app.buttons["welcome.getStarted"].waitForExistence(timeout: 20) else { return }
        look(app, "01_welcome")
        app.buttons["welcome.getStarted"].tap()
        _ = app.buttons["welcome.tourNext"].waitForExistence(timeout: 5)
        look(app, "02_tour")
        app.buttons["welcome.tourSkip"].tap()
        _ = app.buttons["welcome.continue"].waitForExistence(timeout: 5)
        look(app, "02_hand")
    }

    func testHomeSettingsAndTrainer() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        guard app.tabBars.buttons["Film"].waitForExistence(timeout: 20) else { return }
        _ = LibraryTiles.own(app).firstMatch.waitForExistence(timeout: 5)
        look(app, "10_swings")
        if tap(app.buttons["library.layout"]) {
            look(app, "11_swings_grid")
            _ = tap(app.buttons["library.layout"])
        }
        if tap(app.buttons["library.select"]) {
            if let first = LibraryTiles.all(app).first(where: { onScreen($0, in: app) }) { first.tap() }
            look(app, "12_swings_selecting")
            _ = tap(app.buttons["library.select"]) || tap(app.buttons["Done"])
        }
        if tap(app.buttons["library.report"]) {
            _ = app.buttons["report.close"].waitForExistence(timeout: 5)
            look(app, "20_report_card")
            app.swipeUp()
            look(app, "21_report_card_lower")
            _ = tap(app.buttons["report.close"])
        }
        if tap(app.buttons["Settings"]) {
            _ = app.buttons["settings.tempo"].waitForExistence(timeout: 5)
            look(app, "30_settings")
            app.swipeUp()
            look(app, "31_settings_lower")
            app.swipeDown()
            if tap(app.buttons["settings.tempo"]) {
                _ = app.buttons["Close tempo trainer"].waitForExistence(timeout: 5)
                look(app, "32_tempo_trainer")
                if tap(app.buttons["tempo.speed"]) {
                    look(app, "33_tempo_speed")
                    _ = closeSheet(app)
                }
                if tap(app.buttons["tempo.club"]) {
                    look(app, "34_tempo_club")
                    _ = closeSheet(app)
                }
                _ = tap(app.buttons["Close tempo trainer"])
            }
            if tap(app.buttons["settings.howToFilm"]) {
                look(app, "35_how_to_film")
                app.swipeUp()
                look(app, "36_how_to_film_lower")
                _ = tap(app.buttons["setupGuide.done"]) || closeSheet(app)
            }
            if tap(app.buttons["settings.tvHelp"]) {
                look(app, "37_tv_help")
                _ = closeSheet(app)
            }
            app.swipeUp()
            if tap(app.buttons["settings.privacy"]) {
                look(app, "38_privacy")
                _ = tap(app.navigationBars.buttons.firstMatch)
            }
        }
    }

    func testASwingsScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        guard app.tabBars.buttons["Film"].waitForExistence(timeout: 20), let swing = LibraryTiles.first(app, timeout: 8) else { return }
        LibraryTiles.tap(swing, in: app)
        guard app.buttons["review.back"].waitForExistence(timeout: 15) else { return }
        Thread.sleep(forTimeInterval: 3)
        look(app, "40_swing_at_rest")
        // Paused, the tools come back
        _ = tap(app.buttons["Pause"], wait: 1)
        if tap(app.buttons["review.tool.layers"]) {
            look(app, "43_swing_layers")
            _ = closeSheet(app)
        }
        if tap(app.buttons["review.tool.draw"]) {
            look(app, "44_swing_draw")
            _ = tap(app.buttons["draw.done"])
        }
        if tap(app.buttons["review.share"]) {
            look(app, "45_swing_share")
            _ = closeSheet(app)
        }
        if tap(app.buttons["review.tool.compare"]) {
            look(app, "46_swing_compare_picker")
            _ = closeSheet(app)
        }
        if tap(app.buttons["review.tool.strike"]) {
            look(app, "47_swing_strike")
            _ = closeSheet(app)
        }
        if tap(app.buttons["review.summary"]) {
            look(app, "41_swing_findings")
            app.swipeUp()
            look(app, "42_swing_findings_lower")
        }
    }

    func testFilming() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--fake-camera", "--tv-fake-swing"]
        app.launch()
        guard tap(app.tabBars.buttons["Film"], wait: 20), app.buttons["practice.start"].waitForExistence(timeout: 10) else { return }
        look(app, "50_film_ready")
        app.buttons["practice.start"].tap()
        guard app.buttons["practice.endSession"].waitForExistence(timeout: 5) else { return }
        look(app, "51_film_running")
        if tap(app.buttons["debug.fakeSwing"]) {
            if app.buttons["practice.call.good"].waitForExistence(timeout: 5) {
                look(app, "52_film_call_it_first", audit: false)
                app.buttons["practice.call.good"].tap()
            }
            if app.staticTexts["practice.replay.saved"].waitForExistence(timeout: 5) {
                look(app, "53_film_replay")
                _ = tap(app.buttons["practice.replay.close"])
            }
        }
        if tap(app.buttons["practice.endSession"]) {
            _ = app.alerts.firstMatch.waitForExistence(timeout: 3)
            look(app, "54_film_end")
            _ = tap(app.alerts.buttons["End Session"])
            Thread.sleep(forTimeInterval: 1)
            look(app, "55_film_finished")
        }
    }
}

// MARK: - LongRecordingImportUITests

/// A long recording, imported, becomes its swings (21 Nov 2026). One of the owner's recordings
/// of 20 Nov (3 minutes 25 seconds, seven swings) is imported; the simulator can't run the pose
/// check, so the looks the Mac saved for it stand in. The seven swings are deleted at the end, so
/// the library is left as it was. The recording is kept outside git: without it the test is skipped.
final class LongRecordingImportUITests: XCTestCase {
    func testALongRecordingBecomesItsSwings() throws {
        continueAfterFailure = false
        let root = KeptOutsideGit.root
        let recording = root.appendingPathComponent("Own Swings/IMG_0217.MOV")
        let looks = root.appendingPathComponent("TestResults/live-replay/tracks-other/IMG_0217.csv")
        guard FileManager.default.fileExists(atPath: recording.path), FileManager.default.fileExists(atPath: looks.path) else {
            throw XCTSkip("The owner's recording of 20 Nov or its saved looks are not on this Mac (kept outside git)")
        }
        func shot(_ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] else { return }
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("long_" + name + ".png"))
        }

        // The list is lazy, so rows are counted by scrolling through it. The recording's swings
        // are the Irons rows filmed at 17:26 to 17:28 on 20 Nov.
        func recordingRows(_ app: XCUIApplication) -> Set<String> {
            var seen: Set<String> = []
            for _ in 0 ..< 8 {
                for row in LibraryTiles.all(app) where row.label.contains(", Irons, 17:2") {
                    seen.insert(row.label.replacingOccurrences(of: ", selected", with: "").replacingOccurrences(of: ", not selected", with: ""))
                }
                app.swipeUp()
            }
            for _ in 0 ..< 8 { app.swipeDown() }
            return seen
        }

        // What is there before, from a launch that imports nothing
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Film"].waitForExistence(timeout: 15))
        _ = LibraryTiles.own(app).firstMatch.waitForExistence(timeout: 5)
        let before = recordingRows(app).count
        app.terminate()

        app.launchArguments = ["--uitesting", "--import-video", recording.path, "--import-club", "irons", "--import-looks", looks.path]
        app.launch()

        // It says it is looking for swings, and how many it has found
        let looking = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Looking for swings'")).firstMatch
        XCTAssertTrue(looking.waitForExistence(timeout: 60), "a long recording is searched for its swings")
        let some = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Looking for swings' AND label ENDSWITH 'found'")).firstMatch
        XCTAssertTrue(some.waitForExistence(timeout: 240), "it says how many it has found so far")
        shot("1_looking")

        // Then each swing in turn
        let saving = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES '.*Swing [0-9]+ of 7 · .*'")).firstMatch
        XCTAssertTrue(saving.waitForExistence(timeout: 300), "seven swings are found and saved one by one")
        shot("2_saving")

        // When the import is over the library has seven more swings
        let hide = app.buttons["waiting.hide"]
        var waited = 0
        while app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES '.*Swing [0-9]+ of 7 · .*' OR label CONTAINS 'Looking for swings'")).firstMatch.exists, waited < 900 {
            Thread.sleep(forTimeInterval: 5)
            waited += 5
        }
        // The waiting screen closes itself when the import ends; tap Hide only if it stays
        // (it closed between `exists` and the tap on 29 Nov 2026 and failed the test)
        if hide.exists, !hide.waitForNonExistence(timeout: 15) { hide.tap() }
        XCTAssertTrue(LibraryTiles.homeIsBack(app, timeout: 30))
        Thread.sleep(forTimeInterval: 2)
        shot("3_swings")
        let after = recordingRows(app).count
        XCTAssertEqual(after, before + 7, "seven swings were added")

        // Leave the library without them (and without any an earlier, failed run left behind)
        app.buttons["library.select"].tap()
        var picked: Set<String> = []
        // Down the list and back up: a row under the floating tab bar can't be tapped on the way
        // down (on 25 Nov 2026 the rows' new text moved one there, and it was missed)
        for step in 0 ..< 20 where picked.count < after {
            for row in LibraryTiles.all(app) where row.isHittable && row.label.contains(", Irons, 17:2") && row.label.contains("not selected") {
                let name = row.label.replacingOccurrences(of: ", not selected", with: "")
                row.tap()
                picked.insert(name)
            }
            if picked.count < after { step < 10 ? app.swipeUp() : app.swipeDown() }
        }
        XCTAssertEqual(picked.count, after, "the imported swings were found to remove")
        app.buttons["library.deleteSelected"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label MATCHES 'Delete [0-9]+ swings'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app))
        XCTAssertEqual(recordingRows(app).count, 0, "none of the recording's swings is left")
    }
}

// MARK: - FilmUITests

/// The filming screen as rebuilt in redesign R5 (19 Nov 2026), walked through a whole session.
/// The simulator has no camera, so the app is launched with `--fake-camera` (a still picture
/// where the camera's would be) and `--tv-fake-swing` (a button that hands a saved swing to the
/// session as if it had just been filmed). Nothing is deleted or changed in the library.
final class FilmUITests: XCTestCase {
    /// A real swing, filmed from start to finish with no camera: one of the range clips of
    /// 17 Nov 2026 plays into the camera service (`--film-from`), slowly, as the simulator
    /// compresses video slowly. The swing watcher has to notice it, the recorder save it,
    /// the session ask about it and replay it, and the analysis find a tempo in the saved file.
    /// The swing is deleted at the end, so the library is left as it was. The clip is kept outside
    /// git: without it the test is skipped.
    func testARealSwingIsFilmedSavedAndAnalysed() throws {
        continueAfterFailure = false
        let clip = KeptOutsideGit.root
            .appendingPathComponent("TestVideos/CaptureProbe/2026-11-17/range/20261117-173920_dtl_7iron_1920x1080_240fps_Auto.mov")
        // The simulator can't run the pose check, so the looks the Mac's replay saved for this
        // clip stand in for it (`LiveSwingReplayTests` writes them)
        let looks = KeptOutsideGit.root
            .appendingPathComponent("TestResults/live-replay/tracks/20261117-173920_dtl_7iron_1920x1080_240fps_Auto.csv")
        guard FileManager.default.fileExists(atPath: clip.path), FileManager.default.fileExists(atPath: looks.path) else {
            throw XCTSkip("The 17 Nov range clip or its saved looks are not on this Mac (they are kept outside git)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--fake-camera", "--film-from", clip.path, "--film-speed", "0.25", "--film-looks", looks.path]
        // `FG_ECO_MODE=1` (TEST_RUNNER_ in the environment) films with Eco Mode on (29 Nov 2026),
        // which holds every analysis until the session ends; without it Eco Mode is off.
        // `FG_ANALYSIS_TIMING` sets a development build's own timing over it.
        let eco = ProcessInfo.processInfo.environment["FG_ECO_MODE"] == "1"
        app.launchArguments += ["-eco_mode", eco ? "YES" : "NO"]
        let override = ProcessInfo.processInfo.environment["FG_ANALYSIS_TIMING"]
        if let override { app.launchArguments += ["-trial_analysis_timing", override] }
        let timing = override ?? (eco ? "afterSession" : "straightAway")
        app.launch()

        let film = app.tabBars.buttons["Film"]
        XCTAssertTrue(film.waitForExistence(timeout: 15))
        _ = LibraryTiles.own(app).firstMatch.waitForExistence(timeout: 5)
        let before = LibraryTiles.all(app).map { $0.label }
        film.tap()
        let start = app.buttons["practice.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        // The clip starts to play when the screen opens; the swing in it comes at 2 to 3.3 s
        // (8 to 13 s at this speed), so the session must be running by then
        start.tap()
        let end = app.buttons["practice.endSession"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))

        // The swing is noticed and saved, and the phone asks about it
        let yes = app.buttons["practice.call.good"]
        guard yes.waitForExistence(timeout: 300) else {
            end.tap()
            app.alerts.buttons["End Session"].tap()
            return XCTFail("No swing was noticed and saved")
        }
        yes.tap()
        XCTAssertTrue(app.staticTexts["practice.replay.saved"].waitForExistence(timeout: 10), "the filmed swing is replayed")

        if app.buttons["practice.replay.close"].exists { app.buttons["practice.replay.close"].tap() }
        end.tap()
        XCTAssertTrue(app.alerts["End the Session?"].waitForExistence(timeout: 5))
        app.alerts.buttons["End Session"].tap()
        if timing == "afterSession" {
            // Held back until now: the filming screen shows the batch being analysed
            XCTAssertTrue(
                app.descendants(matching: .any)["practice.analysisQueue"].waitForExistence(timeout: 10),
                "after the session the held-back swing is analysed, with its progress shown"
            )
        }

        // In the library the new swing is the first row, and says how it was called
        let close = app.buttons["Close camera"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app))
        let newest = LibraryTiles.own(app).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        guard newest.label.contains("called good"), !before.contains(newest.label) else {
            return XCTFail("The filmed swing is not the first row (\(newest.label)): nothing was deleted, remove it by hand")
        }

        // Its analysis runs to the end on the file the recorder wrote. (Whether it finds the swing
        // is not asked here: the simulator can't see the body, so its analysis is not the phone's.
        // On the Mac the analysis finds all 18 range swings in the recorder's files.)
        var waited = 0
        // Held back ("waiting to be analysed", 28 Nov 2026) or analysing: wait for it to end
        func busy(_ label: String) -> Bool { label.contains("analysing") || label.contains("waiting to be analysed") }
        while busy(LibraryTiles.own(app).firstMatch.label), waited < 240 {
            Thread.sleep(forTimeInterval: 2)
            waited += 2
        }
        let analysed = LibraryTiles.own(app).firstMatch
        XCTAssertFalse(busy(analysed.label), "the analysis finished")
        XCTContext.runActivity(named: "The filmed swing's row: \(analysed.label)") { _ in }

        // Leave the library as it was
        app.buttons["library.select"].tap()
        analysed.tap()
        app.buttons["library.deleteSelected"].tap()
        let confirm = app.buttons["Delete swing"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app))
        XCTAssertEqual(LibraryTiles.all(app).map { $0.label }, before, "the library is as it was")
    }

    /// With a training focus set, a filmed swing is judged as a rep once it is analysed, and the
    /// session goes on while it is (Docs/COACH_LOOP_PLAN_2026-12-01.md, change B). The simulator
    /// can't see the body, so the verdict isn't asked: the film log's "rep against" line is read
    /// on the Mac. The swing and the focus are removed at the end.
    func testAFilmedSwingIsJudgedAgainstTheFocus() throws {
        continueAfterFailure = false
        let root = KeptOutsideGit.root
        let clip = root.appendingPathComponent("TestVideos/CaptureProbe/2026-11-17/range/20261117-173920_dtl_7iron_1920x1080_240fps_Auto.mov")
        let looks = root.appendingPathComponent("TestResults/live-replay/tracks/20261117-173920_dtl_7iron_1920x1080_240fps_Auto.csv")
        guard FileManager.default.fileExists(atPath: clip.path), FileManager.default.fileExists(atPath: looks.path) else {
            throw XCTSkip("The 17 Nov range clip or its saved looks are not on this Mac (they are kept outside git)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--fake-camera", "--film-from", clip.path, "--film-speed", "0.25", "--film-looks", looks.path, "-eco_mode", "NO"]
        app.launch()

        // The focus first, in Settings
        let settings = app.navigationBars["Swings"].buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        app.buttons["settings.focus"].tap()
        app.buttons["focus.choice.tempoQuick"].tap()
        var waited = 0.0
        while !app.buttons["focus.choice.overTheTop"].isEnabled, waited < 90 {
            Thread.sleep(forTimeInterval: 0.5)
            waited += 0.5
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars["Settings"].buttons["sheet.close"].tap()
        _ = LibraryTiles.own(app).firstMatch.waitForExistence(timeout: 5)
        let before = LibraryTiles.all(app).map { $0.label }

        let film = app.tabBars.buttons["Film"]
        XCTAssertTrue(film.waitForExistence(timeout: 5))
        film.tap()
        let start = app.buttons["practice.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        let end = app.buttons["practice.endSession"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        let yes = app.buttons["practice.call.good"]
        guard yes.waitForExistence(timeout: 300) else {
            end.tap()
            app.alerts.buttons["End Session"].tap()
            return XCTFail("No swing was noticed and saved")
        }
        yes.tap()
        if app.buttons["practice.replay.close"].waitForExistence(timeout: 10) { app.buttons["practice.replay.close"].tap() }
        // The session stays open while the swing is analysed, so its rep is judged and said
        Thread.sleep(forTimeInterval: 150)
        end.tap()
        XCTAssertTrue(app.alerts["End the Session?"].waitForExistence(timeout: 5))
        app.alerts.buttons["End Session"].tap()
        if let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            Thread.sleep(forTimeInterval: 1)
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("focus-session-end.png"))
        }
        let close = app.buttons["Close camera"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app))

        // Leave the library and the focus as they were
        let newest = LibraryTiles.own(app).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        if newest.label.contains("called good"), !before.contains(newest.label) {
            app.buttons["library.select"].tap()
            newest.tap()
            app.buttons["library.deleteSelected"].tap()
            let confirm = app.buttons["Delete swing"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
            XCTAssertTrue(LibraryTiles.homeIsBack(app))
        } else {
            XCTFail("The filmed swing is not the first row (\(newest.label)): remove it by hand")
        }
        let row = app.buttons["focus.row"]
        if row.waitForExistence(timeout: 5) {
            row.tap()
            let stop = app.buttons["focus.stop"]
            var swipes = 0
            while !stop.isHittable, swipes < 4 {
                app.swipeUp()
                swipes += 1
            }
            stop.tap()
            app.buttons["Stop"].tap()
        }
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }

    /// "Check With a Practice Swing": the first swing is filmed and analysed, the phone says
    /// whether the club stayed in the picture, and that swing is not kept. A range clip stands in
    /// for the camera, as in `testARealSwingIsFilmedSavedAndAnalysed`.
    func testAPracticeSwingIsCheckedAndNotKept() throws {
        continueAfterFailure = false
        let repository = KeptOutsideGit.root
        let clip = repository.appendingPathComponent("TestVideos/CaptureProbe/2026-11-17/range/20261117-173920_dtl_7iron_1920x1080_240fps_Auto.mov")
        let looks = repository.appendingPathComponent("TestResults/live-replay/tracks/20261117-173920_dtl_7iron_1920x1080_240fps_Auto.csv")
        guard FileManager.default.fileExists(atPath: clip.path), FileManager.default.fileExists(atPath: looks.path) else {
            throw XCTSkip("The 17 Nov range clip or its saved looks are not on this Mac (they are kept outside git)")
        }
        let pictures = ProcessInfo.processInfo.environment["UX_TOUR_DIR"].map { URL(fileURLWithPath: $0) }
        func picture(_ name: String) {
            guard let pictures else { return }
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: pictures.appendingPathComponent(name + ".png"))
        }
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--fake-camera", "--film-from", clip.path, "--film-speed", "0.25", "--film-looks", looks.path]
        app.launch()

        let film = app.tabBars.buttons["Film"]
        XCTAssertTrue(film.waitForExistence(timeout: 15))
        _ = LibraryTiles.own(app).firstMatch.waitForExistence(timeout: 5)
        let before = LibraryTiles.all(app).map { $0.label }
        film.tap()
        let check = app.buttons["practice.check"]
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        picture("practice-swing-1-start")
        check.tap()
        let end = app.buttons["practice.endSession"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["practice.state"].label, "Make a practice swing")
        picture("practice-swing-2-waiting")

        // The swing in the clip is filmed and analysed, then the phone says what it saw
        let verdict = app.descendants(matching: .any).matching(identifier: "practice.picture").firstMatch
        guard verdict.waitForExistence(timeout: 600) else {
            end.tap()
            app.alerts.buttons["End Session"].tap()
            return XCTFail("The practice swing was never judged")
        }
        Thread.sleep(forTimeInterval: 1)
        picture("practice-swing-3-verdict")
        XCTContext.runActivity(named: "The verdict: \(verdict.label)") { _ in }
        XCTAssertFalse(app.staticTexts["practice.replay.saved"].exists, "a practice swing is not replayed")
        XCTAssertFalse(app.buttons["practice.call.good"].exists, "and nobody is asked how it felt")

        end.tap()
        XCTAssertTrue(app.alerts["End the Session?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.alerts.staticTexts["No swings saved yet."].exists, "the practice swing is not counted")
        app.alerts.buttons["End Session"].tap()
        let close = app.buttons["Close camera"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app))
        XCTAssertEqual(LibraryTiles.all(app).map { $0.label }, before, "the library is as it was: the practice swing is gone")
    }

    func testAFilmingSession() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--fake-camera", "--tv-fake-swing"]
        app.launch()

        func shot(_ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] else { return }
            Thread.sleep(forTimeInterval: 1.5)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("film_" + name + ".png"))
        }

        let film = app.tabBars.buttons["Film"]
        XCTAssertTrue(film.waitForExistence(timeout: 15))
        // The session is handed a swing from the library, so there must be one
        let hasSwing = LibraryTiles.first(app, timeout: 5) != nil
        film.tap()

        // Before a session: the way out, the view and club in one control, help, and one Start
        let start = app.buttons["practice.start"]
        let close = app.buttons["Close camera"]
        let setup = app.buttons["practice.setup"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "Start Session is on the filming screen")
        XCTAssertTrue(close.exists)
        XCTAssertTrue(setup.exists, "the view and the club are one control")
        XCTAssertTrue(app.buttons["How to film"].exists)
        XCTAssertFalse(app.tabBars.buttons["Swings"].isHittable, "no bottom row over the camera")
        // On the simulator neither can be judged, and the chips say so without a warning
        let checks = "label BEGINSWITH 'OK: ' OR label BEGINSWITH 'Check: ' OR label == 'Checking level' OR label BEGINSWITH 'Stand where'"
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: checks)).count >= 2, "the level and the framing are checked")
        shot("1_ready")

        // The one control sets both. Swings is still underneath with its own "Wedges" chip, so a
        // menu item is the button of that name that can be tapped.
        func choose(_ title: String) {
            setup.tap()
            let items = app.buttons.matching(NSPredicate(format: "label == %@", title))
            XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5), "\(title) is in the menu")
            // The menu takes a moment to open: look again until its item can be tapped
            var item = items.allElementsBoundByIndex.first { $0.isHittable }
            for _ in 0 ..< 10 where item == nil {
                Thread.sleep(forTimeInterval: 0.3)
                item = items.allElementsBoundByIndex.first { $0.isHittable }
            }
            XCTAssertNotNil(item, "\(title) can be tapped")
            item?.tap()
        }
        choose("Face On")
        XCTAssertTrue((setup.value as? String ?? "").hasPrefix("Face On"), "the control says the view chosen: \(String(describing: setup.value))")
        choose("Wedges")
        XCTAssertEqual(setup.value as? String, "Face On · Wedges")
        choose("From Behind")

        // Help is a sheet with the one close
        app.buttons["How to film"].tap()
        XCTAssertTrue(app.navigationBars["How to Film"].waitForExistence(timeout: 5))
        shot("2_how_to_film")
        app.buttons["sheet.close"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))

        // A session: only what is needed from the mat
        XCTAssertTrue(start.isEnabled)
        start.tap()
        let end = app.buttons["practice.endSession"]
        XCTAssertTrue(end.waitForExistence(timeout: 5), "a session has End Session")
        XCTAssertFalse(close.exists, "no close while a session runs")
        XCTAssertFalse(app.buttons["practice.setup"].exists, "the view and club can't be changed while a session runs")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == '0 swings saved'")).firstMatch.exists)
        shot("3_running")

        // A swing: its replay, with a way to delete it and none needed to keep it
        let fake = app.buttons["debug.fakeSwing"]
        guard fake.waitForExistence(timeout: 5) else { throw XCTSkip("Needs a Debug build") }
        guard hasSwing else {
            // With no swing in the library there is nothing to hand over
            end.tap()
            app.alerts.buttons["End Session"].tap()
            throw XCTSkip("Needs a swing in the library to hand to the session")
        }
        fake.tap()
        // Call it first: the replay waits while the phone asks how the swing felt
        let yes = app.buttons["practice.call.good"]
        XCTAssertTrue(yes.waitForExistence(timeout: 5), "the question comes before the replay")
        XCTAssertTrue(app.staticTexts["Was that a good one?"].exists)
        XCTAssertTrue(app.buttons["practice.call.not"].exists)
        XCTAssertFalse(app.staticTexts["practice.replay.saved"].exists, "the swing is not shown yet")
        shot("3b_call_it_first")
        yes.tap()
        let saved = app.staticTexts["practice.replay.saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5), "the swing just saved is replayed")
        XCTAssertTrue(app.buttons["practice.replay.delete"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Keep'")).firstMatch.exists, "keeping needs no button")
        shot("4_replay")
        app.buttons["practice.replay.close"].tap()
        XCTAssertFalse(saved.waitForExistence(timeout: 2), "a tap on the picture puts the replay away")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == '1 swing saved'")).firstMatch.waitForExistence(timeout: 5))

        // Ending asks once
        end.tap()
        XCTAssertTrue(app.alerts["End the Session?"].waitForExistence(timeout: 5))
        shot("5_end")
        app.alerts.buttons["Keep Filming"].tap()
        XCTAssertTrue(end.waitForExistence(timeout: 5), "Keep Filming keeps the session")
        end.tap()
        app.alerts.buttons["End Session"].tap()

        // Afterwards the camera is still there, with what was saved and a way to it
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the camera stays after a session")
        let view = app.buttons["practice.viewSaved"]
        XCTAssertTrue(view.waitForExistence(timeout: 5), "what the session saved, with a way to see it")
        shot("6_after")
        // The session's readout, from the same strip
        let readout = app.buttons["practice.readout"]
        XCTAssertTrue(readout.exists, "the session's readout, beside the way to its swings")
        readout.tap()
        XCTAssertTrue(app.navigationBars["Session Readout"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1 swing"].waitForExistence(timeout: 5), "it counts the session's own swings")
        shot("7_readout")
        app.buttons["sheet.close"].tap()
        XCTAssertTrue(view.waitForExistence(timeout: 5), "the strip is still there after the readout")
        view.tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app), "back on Swings, with the tab bar")
    }
}

// MARK: - AdviceSourcesUITests

/// Settings › Help › Where the Advice Comes From (coach plan stage 4, 8 Dec 2026). With
/// `UX_TOUR_DIR` set it saves a picture of the page. It opens no link: that leaves the app.
final class AdviceSourcesUITests: XCTestCase {
    func testThePageListsTheSources() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--open-screen", "settings"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 30))
        let row = app.buttons["settings.adviceSources"]
        for _ in 0 ..< 8 where !row.exists || !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable, "Help has the row")
        row.tap()
        XCTAssertTrue(app.navigationBars["Where the Advice Comes From"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["The advice is the app's own, written from the research listed here, in its own words."].exists)
        // A source by its register id: Grober and Cholewicki's tempo paper
        let source = app.buttons["adviceSources.BIO-28"]
        for _ in 0 ..< 8 where !source.exists || !source.isHittable { app.swipeUp() }
        XCTAssertTrue(source.exists, "the tempo paper is listed")
        XCTAssertTrue(source.label.contains("Grober"), "with its authors: \(source.label)")
        if let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("advice_sources.png"))
        }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "back to Settings")
    }
}

// MARK: - FocusFirstSwingsUITests

/// The focus screen's "First five swings of each session" (coach stage 3, W1). The focus is set
/// as if 60 days ago (`--focus-set-back`, which also counts the fixtures' unset views as from
/// behind), so the fixture swings are its reps; it is stopped again each time.
final class FocusFirstSwingsUITests: XCTestCase {
    /// The fixture session's first five swings hold two that were measured: under three, so
    /// nothing is said of them
    func testNothingIsSaidOfFirstSwingsThatWereTooFewToJudge() throws {
        try openFocus(extra: []) { app in
            XCTAssertTrue(app.staticTexts["3 of 3 so far. Too early to tell: 20 reps needed."].exists, "the session's reps are counted")
            // By their words: the progress card's own identifier hides its texts' identifiers
            let line = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "last session.")).firstMatch
            XCTAssertFalse(line.exists, "two judged of the first five: no line")
            XCTAssertFalse(app.staticTexts["First five swings of each session"].exists)
        }
    }

    /// With a tally, the line as the plan words it (the figures are given by a launch argument)
    func testTheFocusScreenSaysWhatTheFirstFiveSwingsShowed() throws {
        try openFocus(extra: ["--focus-fake-first-swings", "4,5"]) { app in
            XCTAssertTrue(app.staticTexts["First five swings of each session"].exists)
            XCTAssertTrue(app.staticTexts["4 of 5 last session. These show what has stuck; the rest show how you're hitting it today."].exists)
            if let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] {
                try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("focus_first_swings.png"))
            }
        }
    }

    /// Sets the tempo focus, opens its screen, runs `check`, and stops the focus whatever it found
    private func openFocus(extra: [String], check: (XCUIApplication) -> Void) throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--focus-set-back", "--open-screen", "settings"] + extra
        app.launch()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 30))
        let focusRow = app.buttons["settings.focus"]
        XCTAssertTrue(focusRow.waitForExistence(timeout: 5))
        focusRow.tap()
        let choice = app.buttons["focus.choice.tempoQuick"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        var waited = 0.0
        while !app.buttons["focus.choice.overTheTop"].isEnabled, waited < 90 {
            Thread.sleep(forTimeInterval: 0.5)
            waited += 0.5
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        app.navigationBars["Settings"].buttons["sheet.close"].tap()
        let row = app.buttons["focus.row"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Swings says what is being worked on")
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["focus.next"].waitForExistence(timeout: 30))
        check(app)
        let stop = app.buttons["focus.stop"]
        for _ in 0 ..< 4 where !stop.isHittable { app.swipeUp() }
        stop.tap()
        let confirm = app.buttons["Stop"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "no focus, no row")
    }
}

// MARK: - SessionReadoutUITests

/// The coach's session readout (stage 2, 8 Dec 2026) from a session's line on Swings. It changes
/// nothing in the library.
final class SessionReadoutUITests: XCTestCase {
    func testTheReadoutOpensFromASessionOnSwings() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        guard LibraryTiles.own(app).firstMatch.waitForExistence(timeout: 30) else { throw XCTSkip("Needs a swing in the library") }

        let link = app.buttons.matching(identifier: "session.readout").firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5), "each session's line has its readout")
        link.tap()
        XCTAssertTrue(app.navigationBars["Session Readout"].waitForExistence(timeout: 5))
        let count = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ swings?'")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5), "how many swings the session holds")
        // Analysed swings say something: what stood out, what wasn't checked, or that they are still being analysed
        let parts = ["readout.What stood out", "readout.Not checked", "readout.Tempo", "readout.Next time", "readout.Still analysing"]
        XCTAssertTrue(parts.contains { app.descendants(matching: .any)[$0].waitForExistence(timeout: 3) }, "the readout has a part to show")
        app.buttons["sheet.close"].tap()
        XCTAssertTrue(LibraryTiles.homeIsBack(app), "back on Swings")

        // While selecting, the link is put away: a tap there would not pick a swing
        app.buttons["Select"].firstMatch.tap()
        XCTAssertFalse(link.waitForExistence(timeout: 2), "no readout while selecting")
    }
}

// MARK: - HomeUITests

/// Home as rebuilt in redesign R5 (19 Nov 2026): one bottom row on both tabs, the search field,
/// the chips, Tempo Trainer's row, and selecting. With `UX_TOUR_DIR` set it saves a picture of
/// each state. It stars a swing and takes the star off again; it deletes nothing.
final class HomeUITests: XCTestCase {
    func testHome() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        func shot(_ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] else { return }
            Thread.sleep(forTimeInterval: 1.5)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("home_" + name + ".png"))
        }

        // The system tab bar: the two tabs, Import and Film, each big enough to hit
        let row = ["Swings", "Film", "Import"].map { app.tabBars.buttons[$0] }
        XCTAssertTrue(row[1].waitForExistence(timeout: 15), "Film is on home")
        for control in row {
            XCTAssertTrue(control.exists, "\(control.label) is in the bottom row")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(control.label) is at least 44 pt tall")
            XCTAssertGreaterThanOrEqual(control.frame.width, 44, "\(control.label) is at least 44 pt wide")
        }
        let centres = row.map { $0.frame.midY }
        XCTAssertLessThan(centres.max()! - centres.min()!, 6, "the tabs, Import and Film are one row")
        XCTAssertEqual(row.map { $0.frame.midX }, row.map { $0.frame.midX }.sorted(), "Swings, Film, Import, left to right")
        XCTAssertTrue(row[0].isSelected, "the app opens on Swings")
        XCTAssertFalse(app.buttons["library.tools"].exists, "the Tools menu is gone")
        shot("1_swings")

        XCTAssertFalse(app.tabBars.buttons["Progress"].exists, "Progress is not a tab")

        guard let tile = LibraryTiles.first(app, timeout: 5) else {
            XCTAssertTrue(app.staticTexts["No Swings Yet"].exists, "an empty library says so")
            XCTAssertFalse(app.buttons["start.sample"].exists, "and offers no sample swing")
            return
        }

        // Search, the chips and Tempo Trainer come with the golfer's first own swing
        let search = app.textFields["library.search"]
        if search.exists {
            XCTAssertTrue(app.buttons["library.report"].exists, "the Report Card has a row on home")
            XCTAssertTrue(app.buttons["library.filter.all"].isSelected)

            search.tap()
            search.typeText("zzzz")
            XCTAssertTrue(app.staticTexts["No Swings Found"].waitForExistence(timeout: 5), "a search nothing matches says so")
            XCTAssertFalse(app.buttons["library.report"].exists, "only swings while searching")
            shot("3_search_nothing")
            app.buttons["Clear the search"].tap()
            search.typeText("\n")
            XCTAssertTrue(app.buttons["library.report"].waitForExistence(timeout: 5))

            app.buttons["library.filter.starred"].tap()
            XCTAssertTrue(app.buttons["library.filter.starred"].isSelected)
            shot("4_starred")
            app.buttons["library.filter.all"].tap()
        }

        // Selecting: the bottom row gives way to Compare, Star and Delete, and the tiles stay put
        // The first swing on screen: the one opened earlier may be further down a list of rows
        let pick = LibraryTiles.own(app).firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        let top = pick.frame.minY
        app.buttons["library.select"].tap()
        let compare = app.buttons["library.compareSelected"]
        let star = app.buttons["library.starSelected"]
        let delete = app.buttons["library.deleteSelected"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        XCTAssertFalse(app.tabBars.buttons["Film"].exists, "the bottom row gives way while selecting")
        XCTAssertTrue(app.navigationBars["Select Swings"].exists)
        XCTAssertFalse(compare.isEnabled)
        XCTAssertFalse(star.isEnabled)
        XCTAssertFalse(delete.isEnabled)

        XCTAssertEqual(pick.frame.minY, top, accuracy: 1, "the tiles stay where they were when selecting starts")
        LibraryTiles.tap(pick, in: app)
        XCTAssertTrue(app.navigationBars["1 Selected"].waitForExistence(timeout: 5))
        XCTAssertFalse(compare.isEnabled, "Compare needs two swings")
        XCTAssertTrue(star.isEnabled)
        XCTAssertTrue(delete.isEnabled)
        shot("5_selecting")

        // Star, then put it back as it was
        let before = star.label
        star.tap()
        XCTAssertNotEqual(star.label, before, "Star turns to Unstar once the swing is starred, and back")
        star.tap()
        XCTAssertEqual(star.label, before)

        app.buttons["library.select"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5), "Done brings the tab bar back")
    }
}


// MARK: - LibraryScrollUITests

/// Not run by default. With `FG_SCROLL_CHECK=1` (TEST_RUNNER_ in the environment) and a library of
/// about sixty swings on the simulator (made for the check and taken away after, never in git), it
/// scrolls Swings and measures the scroll's hitches and the app's memory: the address pictures
/// of 29 Nov 2026 are up to 400 points tall, about 360 KB each decoded.
final class LibraryScrollUITests: XCTestCase {
    func testScrollingASixtySwingLibrary() throws {
        guard ProcessInfo.processInfo.environment["FG_SCROLL_CHECK"] == "1" else {
            throw XCTSkip("FG_SCROLL_CHECK not set: needs a sixty-swing library on the simulator")
        }
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Film"].waitForExistence(timeout: 15))
        // Every tile's preview and address picture made first, by scrolling through once
        for _ in 0 ..< 12 { app.swipeUp(velocity: .fast) }
        Thread.sleep(forTimeInterval: 20)
        for _ in 0 ..< 12 { app.swipeDown(velocity: .fast) }
        Thread.sleep(forTimeInterval: 5)

        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric, XCTMemoryMetric(application: app)], options: options) {
            app.swipeUp(velocity: .fast)
            app.swipeUp(velocity: .fast)
            app.swipeDown(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
    }
}

// MARK: - ReviewSoundNumberAndSelectAllUITests

/// Three things users asked for when reviewing (5 Dec 2026): the clips' sound on or off for every
/// swing, which swing is on show, and picking a group of swings at once. Nothing is kept: the sound
/// is put back as it was and nothing is deleted. Skipped with fewer than two swings in the library.
final class ReviewSoundNumberAndSelectAllUITests: XCTestCase {
    /// With `UX_TOUR_DIR` set, a screenshot; with `UX_TEXT_SIZE` (a content size category), that text size
    private func snapshot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["UX_TOUR_DIR"] else { return }
        Thread.sleep(forTimeInterval: 1)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        if let size = ProcessInfo.processInfo.environment["UX_TEXT_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
        }
        app.launch()
        return app
    }

    private func stopPlaying(_ app: XCUIApplication, until tool: XCUIElement) {
        // The tools step aside while the swing plays
        for _ in 0 ..< 20 where !tool.isHittable {
            if app.buttons["Pause"].exists { app.buttons["review.play"].tap() }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    func testSoundIsOneSettingAndTheSwingNumberShows() throws {
        continueAfterFailure = false
        let app = launch()
        guard let tile = LibraryTiles.first(app, timeout: 10) else { throw XCTSkip("Needs two swings in the library") }
        LibraryTiles.tap(tile, in: app)
        XCTAssertTrue(app.buttons["review.play"].waitForExistence(timeout: 600))
        let video = app.buttons["review.video"]
        XCTAssertTrue(video.waitForExistence(timeout: 30))

        // The number at the top is the one the Swings list gives the swing ("Swing 3 · Today 18:39")
        let number = app.descendants(matching: .any)["review.swingNumber"]
        XCTAssertTrue(number.waitForExistence(timeout: 10), "the swing's number is shown")
        XCTAssertTrue(video.label.contains(number.label + " ·"), "\(number.label) is the swing on show: \(video.label)")

        let sound = app.buttons["review.tool.sound"]
        XCTAssertTrue(sound.waitForExistence(timeout: 10))
        stopPlaying(app, until: sound)
        let wasOn = sound.value as? String == "On"
        if !wasOn { sound.tap() }
        XCTAssertEqual(sound.value as? String, "On")
        sound.tap()
        XCTAssertEqual(sound.value as? String, "Off", "the tool turns the sound off")
        snapshot(app, "review-sound-off")

        // Another swing, by a swipe across the picture: the sound stays off, and the number follows
        let before = video.label
        func drag(from: CGFloat, to: CGFloat) {
            video.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.45))
                .press(forDuration: 0.05, thenDragTo: video.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.47)), withVelocity: 600, thenHoldForDuration: 0)
            sleep(2)
        }
        drag(from: 0.6, to: 0.1)
        if video.label == before { drag(from: 0.3, to: 0.85) }
        XCTAssertTrue(app.buttons["review.back"].waitForExistence(timeout: 10))
        XCTAssertNotEqual(video.label, before, "the swipe opened another swing")
        XCTAssertTrue(number.waitForExistence(timeout: 10))
        XCTAssertTrue(video.label.contains(number.label + " ·"), "the number follows the swipe: \(number.label), \(video.label)")
        stopPlaying(app, until: sound)
        XCTAssertEqual(sound.value as? String, "Off", "one setting for every swing")
        if wasOn { sound.tap() }
    }

    func testSelectAllPicksASessionAndEverything() throws {
        continueAfterFailure = false
        let app = launch()
        guard LibraryTiles.first(app, timeout: 10) != nil else { throw XCTSkip("Needs a swing in the library") }
        app.buttons["library.select"].firstMatch.tap()
        let session = app.buttons["session.selectAll"].firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 5), "each session offers Select All while selecting")
        XCTAssertEqual(session.label, "Select All")
        session.tap()
        XCTAssertEqual(session.label, "Deselect All", "the session's swings are all picked")
        XCTAssertTrue(app.navigationBars.staticTexts.containing(NSPredicate(format: "label ENDSWITH ' Selected'")).firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["library.deleteSelected"].isEnabled, "and can be deleted together")
        snapshot(app, "swings-session-selected")

        let everything = app.buttons["library.selectAll"]
        XCTAssertTrue(everything.exists)
        if everything.label == "Select All" { everything.tap() }
        XCTAssertEqual(everything.label, "Deselect All", "every swing shown is picked")
        everything.tap()
        XCTAssertEqual(everything.label, "Select All")
        XCTAssertEqual(session.label, "Select All", "and unpicked")
        XCTAssertTrue(app.navigationBars.staticTexts["Select Swings"].waitForExistence(timeout: 3))
        app.buttons["library.select"].firstMatch.tap()
    }
}

/// Where the UI tests find what is kept outside git (`TestVideos/`, `TestResults/`, `Own Swings/`).
/// Those folders exist only in the main checkout, so a run from a git worktree looks there; beside
/// its own sources it would find nothing and skip (6 Dec 2026). The Core tests have the same lookup
/// in `FlushedGolfCoreTests/KeptOutsideGit.swift`.
private enum KeptOutsideGit {
    static let root: URL = {
        let checkout = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // FlushedGolfUITests
            .deletingLastPathComponent() // FlushedGolfApp
            .deletingLastPathComponent()
        // In a worktree `.git` is a file, "gitdir: <main>/.git/worktrees/<name>", and that folder's
        // `commondir` names the main `.git` (relative to it, usually "../..").
        guard let text = try? String(contentsOf: checkout.appendingPathComponent(".git"), encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else {
            return checkout
        }
        func resolve(_ path: String, against folder: URL) -> URL {
            (path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path)).standardizedFileURL
        }
        let gitDir = resolve(line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces), against: checkout)
        guard let common = try? String(contentsOf: gitDir.appendingPathComponent("commondir"), encoding: .utf8) else {
            return checkout
        }
        return resolve(common.trimmingCharacters(in: .whitespacesAndNewlines), against: gitDir).deletingLastPathComponent()
    }()
}

// MARK: - Deleting from Swings

/// The question before a swing is deleted comes up beside that swing. Until 8 Dec 2026 it was asked
/// of the whole screen and came up at its top, away from a swing lower down.
final class DeleteQuestionUITests: XCTestCase {
    /// The picture of the question, kept when the test passes too: where it comes up is the point
    private func keep(_ screenshot: XCUIScreenshot) {
        let picture = XCTAttachment(screenshot: screenshot)
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testTheDeleteQuestionComesUpBesideItsSwing() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        guard LibraryTiles.own(app).firstMatch.waitForExistence(timeout: 30) else {
            throw XCTSkip("Needs a swing in the library")
        }
        let screen = app.windows.firstMatch.frame
        // A swing in the lower half of the screen: the first one sits under the top, where the
        // question came up anyway
        app.swipeUp()
        let low = LibraryTiles.all(app).first { $0.isHittable && $0.frame.midY > screen.height * 0.5 && $0.frame.midY < screen.height * 0.8 }
        guard let tile = low else { throw XCTSkip("Needs a swing in the lower half of the screen") }
        let tileFrame = tile.frame
        let name = tile.label

        tile.press(forDuration: 1.0)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the swing's menu has Delete")
        delete.tap()
        let confirm = app.buttons["Delete swing"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the question is asked")
        Thread.sleep(forTimeInterval: 1)
        keep(XCUIScreen.main.screenshot())

        let asked = confirm.frame
        let gap = max(0, max(tileFrame.minY - asked.maxY, asked.minY - tileFrame.maxY))
        // Leave the library as it was, whatever is found
        let cancel = app.buttons["Cancel"]
        // Beside its swing or button the question has no Cancel: a tap outside it closes it. Over the
        // large title, as the screen tour closes a swing's menu.
        if cancel.exists { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.16)).tap() }
        XCTAssertLessThanOrEqual(gap, 160, "the question (\(asked)) is beside its swing (\(tileFrame))")
        XCTAssertFalse(confirm.waitForExistence(timeout: 2), "the question closed")
        // Not a count: the list keeps only the rows near the screen, and the count moves with it
        // By predicate: a row's label (its findings spoken) passes the 128 characters a subscript query takes
        let still = app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(still.waitForExistence(timeout: 5), "nothing was deleted: \(name) is still there")
    }

    /// Deleting what is selected is asked beside the bar's Delete button, not at the screen's top
    func testTheSelectionsDeleteQuestionComesUpBesideItsButton() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        let tile = LibraryTiles.own(app).firstMatch
        guard tile.waitForExistence(timeout: 30) else { throw XCTSkip("Needs a swing in the library") }
        let before = LibraryTiles.all(app).count
        app.buttons["library.select"].tap()
        tile.tap()
        let delete = app.buttons["library.deleteSelected"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        let button = delete.frame
        delete.tap()
        let confirm = app.buttons["Delete swing"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the question is asked")
        Thread.sleep(forTimeInterval: 1)
        keep(XCUIScreen.main.screenshot())

        let asked = confirm.frame
        let gap = max(0, button.minY - asked.maxY)
        // Leave the library as it was, whatever is found
        let cancel = app.buttons["Cancel"]
        // Beside its swing or button the question has no Cancel: a tap outside it closes it. Over the
        // large title, as the screen tour closes a swing's menu.
        if cancel.exists { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.16)).tap() }
        XCTAssertLessThanOrEqual(gap, 160, "the question (\(asked)) is beside its button (\(button))")
        XCTAssertFalse(confirm.waitForExistence(timeout: 2), "the question closed")
        app.buttons["library.select"].tap()
        XCTAssertEqual(LibraryTiles.all(app).count, before, "nothing was deleted")
    }

    /// On the replay after a filmed swing, the question comes up beside Delete This Swing
    func testTheReplaysDeleteQuestionComesUpBesideItsButton() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Film opened by its launch argument, not its tab: closed, the Duo has no tab bar to tap
        app.launchArguments = ["--uitesting", "--open-screen", "film", "--fake-camera", "--tv-fake-swing"]
        app.launch()
        let start = app.buttons["practice.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: start)], timeout: 15), .completed)
        start.tap()
        let fake = app.buttons["debug.fakeSwing"]
        guard fake.waitForExistence(timeout: 10) else { throw XCTSkip("Needs a Debug build") }
        fake.tap()
        let yes = app.buttons["practice.call.good"]
        if yes.waitForExistence(timeout: 5) { yes.tap() }
        guard app.staticTexts["practice.replay.saved"].waitForExistence(timeout: 10) else {
            throw XCTSkip("Needs a swing in the library to hand to the session")
        }

        let delete = app.buttons["practice.replay.delete"]
        let button = delete.frame
        delete.tap()
        let confirm = app.buttons["Delete swing"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the question is asked")
        Thread.sleep(forTimeInterval: 1)
        keep(XCUIScreen.main.screenshot())
        let asked = confirm.frame
        let gap = max(0, button.minY - asked.maxY)

        // Leave the library as it was, whatever is found: the handed-over swing is one of its own
        let keep = app.buttons["Keep it"]
        if keep.exists { keep.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.16)).tap() }
        XCTAssertFalse(confirm.waitForExistence(timeout: 2), "the question closed")
        if app.buttons["practice.replay.close"].exists { app.buttons["practice.replay.close"].tap() }
        let end = app.buttons["practice.endSession"]
        if end.waitForExistence(timeout: 5) {
            end.tap()
            let sure = app.alerts.buttons["End Session"]
            if sure.waitForExistence(timeout: 5) { sure.tap() }
        }
        XCTAssertLessThanOrEqual(gap, 160, "the question (\(asked)) is beside its button (\(button))")
    }
}

// MARK: - The library's backup

/// Settings › Swings: a backup is made, a swing is deleted, and reading the backup brings that
/// swing back and leaves the others (8 Dec 2026). The folder is given by launch arguments:
/// the folder picker belongs to Files and is not driven here.
final class LibraryBackupUITests: XCTestCase {
    private func keep(_ screenshot: XCUIScreenshot) {
        let picture = XCTAttachment(screenshot: screenshot)
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func openSettingsRow(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.navigationBars["Swings"].buttons["Settings"].tap()
        let row = app.buttons[identifier]
        _ = app.navigationBars["Settings"].waitForExistence(timeout: 5)
        for _ in 0 ..< 6 where !row.exists || !row.isHittable { app.swipeUp() }
        return row
    }

    func testADeletedSwingComesBackFromABackup() throws {
        continueAfterFailure = false
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("backup-uitest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: place) }
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--backup-folder", place.path, "--restore-folder", place.path]
        app.launch()

        let tile = LibraryTiles.own(app).firstMatch
        guard tile.waitForExistence(timeout: 30) else { throw XCTSkip("Needs a swing in the library") }
        // The start of its label ("Swing 1, Driver, 16:48"): the whole is too long to ask for by
        let name = tile.label.components(separatedBy: ", ").prefix(3).joined(separator: ", ")
        let swing = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch

        // A backup
        let backUp = openSettingsRow("settings.backUp", in: app)
        XCTAssertTrue(backUp.waitForExistence(timeout: 5), "Settings has Back Up Library")
        keep(XCUIScreen.main.screenshot())
        backUp.tap()
        let made = app.alerts["Backup Made"]
        XCTAssertTrue(made.waitForExistence(timeout: 120), "the backup is made")
        keep(XCUIScreen.main.screenshot())
        made.buttons["OK"].tap()
        let folders = try FileManager.default.contentsOfDirectory(atPath: place.path)
        XCTAssertEqual(folders.count, 1, "one finished folder: \(folders)")
        XCTAssertTrue(folders[0].hasPrefix("Flushed Golf Backup "))
        app.navigationBars["Settings"].buttons["sheet.close"].tap()

        // The first swing is deleted
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        app.buttons["library.select"].tap()
        tile.tap()
        let delete = app.buttons["library.deleteSelected"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirm = app.buttons["Delete swing"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the question is asked")
        confirm.tap()
        XCTAssertTrue(swing.waitForNonExistence(timeout: 10), "\(name) is deleted")
        let select = app.buttons["library.select"]
        if app.buttons["library.deleteSelected"].exists, select.exists { select.tap() }

        // Reading the backup brings it back
        let restore = openSettingsRow("settings.restore", in: app)
        XCTAssertTrue(restore.waitForExistence(timeout: 5), "Settings has Restore From Backup")
        restore.tap()
        let done = app.alerts["Restore Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 120), "the backup is read")
        keep(XCUIScreen.main.screenshot())
        let said = done.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: " ")
        XCTAssertTrue(said.contains("Added 1 swing."), said)
        done.buttons["OK"].tap()
        app.navigationBars["Settings"].buttons["sheet.close"].tap()
        XCTAssertTrue(swing.waitForExistence(timeout: 10), "\(name) is back")
        keep(XCUIScreen.main.screenshot())
    }
}
