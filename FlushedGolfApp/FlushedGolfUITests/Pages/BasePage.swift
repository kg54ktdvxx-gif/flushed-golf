// MARK: - BasePage.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Page objects for the app: Swings and its Report Card, with the camera opened from Film.

import XCTest

// MARK: - BasePage

class BasePage {
    let app: XCUIApplication
    let timeout: TimeInterval = 10

    init(app: XCUIApplication) {
        self.app = app
    }

    /// The system's tab bar: Swings and Progress, then Import and Film, which act and leave the
    /// tab as it was. Found by name: identifiers given to tabs are not reliably reported.
    @discardableResult
    func selectTab(_ title: String) -> Bool {
        let tab = app.tabBars.buttons[title]
        guard tab.waitForExistence(timeout: timeout) else { return false }
        tab.tap()
        return true
    }
}

// MARK: - TabBarPage

final class TabBarPage: BasePage {
    var tabs: [XCUIElement] { ["Swings", "Film", "Import"].map { app.tabBars.buttons[$0] } }

    func waitForTabBar() -> Bool {
        app.tabBars.buttons["Swings"].waitForExistence(timeout: timeout)
    }

    /// The tabs' names, left to right
    var tabTitles: [String] {
        tabs.filter { $0.exists }.sorted { $0.frame.minX < $1.frame.minX }.map { $0.label }
    }
}

// MARK: - PracticePage

final class PracticePage: BasePage {
    /// There only with a camera (a phone, or the simulator launched with `--fake-camera`)
    var startSessionButton: XCUIElement { app.buttons["practice.start"] }
    var importButton: XCUIElement { app.buttons["Import a video"] }
    var tempoButton: XCUIElement { app.buttons["Tempo trainer"] }
    var settingsButton: XCUIElement { app.buttons["Settings"] }

    var closeButton: XCUIElement { app.buttons["Close camera"] }

    /// The camera opens over the library from its Film button
    @discardableResult
    func open() -> PracticePage {
        let film = app.tabBars.buttons["Film"]
        if film.waitForExistence(timeout: 10) { film.tap() }
        return self
    }
}

// MARK: - SwingsPage

final class SwingsPage: BasePage {
    var navigationBar: XCUIElement { app.navigationBars["Swings"] }
    var importButton: XCUIElement { app.tabBars.buttons["Import"] }
    var filmButton: XCUIElement { app.tabBars.buttons["Film"] }
    var settingsButton: XCUIElement { app.navigationBars["Swings"].buttons["Settings"] }
    var tempoRow: XCUIElement { app.buttons["library.tempo"] }

    @discardableResult
    func open() -> SwingsPage {
        selectTab("Swings")
        return self
    }
}

// MARK: - ProgressPage

final class ProgressPage: BasePage {
    var navigationBar: XCUIElement { app.navigationBars["Report Card"] }

    @discardableResult
    func open() -> ProgressPage {
        let row = app.buttons["library.report"]
        if row.waitForExistence(timeout: timeout) { row.tap() }
        return self
    }
}
