@testable import FlushedGolf
import XCTest

/// What the TV shows and whether one is there (`TVDisplayModel`, 19 Nov 2026): the golfer's choice of
/// the practice screen is on by default and remembered; a TV's availability is the system's answer,
/// and repeating it changes nothing.
@MainActor
final class TVDisplayModelTests: XCTestCase {
    private let key = "tvShowPractice"
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.object(forKey: key)
    }

    override func tearDown() {
        if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        super.tearDown()
    }

    func testThePracticeScreenIsOnUnlessTurnedOffAndTheChoiceIsRemembered() {
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(TVDisplayModel().showOnTV, "on by default: that's why the golfer connected a TV")
        let model = TVDisplayModel()
        model.showOnTV = false
        XCTAssertFalse(TVDisplayModel().showOnTV, "turned off, it stays off next time")
    }

    /// The TV's own screen came with iOS 27; on iOS 26 nothing in the app may promise it (28 Dec 2026)
    func testOnlyIOS27PromisesTheTVItsOwnScreen() {
        if #available(iOS 27.0, *) {
            XCTAssertTrue(TVSupport.hasOwnScreen)
        } else {
            XCTAssertFalse(TVSupport.hasOwnScreen)
        }
        XCTAssertTrue(WelcomeView.anywhereText(tvHasOwnScreen: true).contains("Connect an Apple TV and the camera"))
        XCTAssertTrue(WelcomeView.anywhereText(tvHasOwnScreen: false).contains("Mirror your iPhone"))
    }

    func testAvailabilityIsTheSystemsAnswer() {
        let model = TVDisplayModel()
        XCTAssertFalse(model.isAvailable)
        model.availabilityChanged(true)
        model.availabilityChanged(true)
        XCTAssertTrue(model.isAvailable)
        model.availabilityChanged(false)
        XCTAssertFalse(model.isAvailable)
        XCTAssertFalse(model.isShowing, "available is not showing: the practice screen appears only while filming")
    }
}
