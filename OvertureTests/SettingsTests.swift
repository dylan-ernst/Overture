import XCTest
@testable import Overture

/// Preferences are written to UserDefaults, so these go through a real store and read the
/// values back out of a second instance. An in memory check would pass on a value the
/// writer never persisted.
@MainActor
final class AppSettingsTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "OvertureTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func reopened() -> AppSettings {
        AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
    }

    func testAFreshInstallStartsOnTheShippedDefaults() {
        let settings = AppSettings(defaults: defaults)

        XCTAssertEqual(settings.refreshInterval, .normal)
        XCTAssertTrue(settings.confirmBeforeTerminating)
        XCTAssertTrue(settings.forceQuitUnresponsive)
        XCTAssertFalse(settings.openUsingHTTPS)
        XCTAssertEqual(settings.appearance, .system)
        XCTAssertFalse(settings.showAllPorts)
        XCTAssertTrue(settings.showPortCountInMenuBar)
        XCTAssertFalse(settings.hideInactiveWorkspacesInPopover)
        XCTAssertTrue(settings.isUsingDefaults)
    }

    func testChangedPreferencesSurviveAReopen() {
        let settings = AppSettings(defaults: defaults)
        settings.refreshInterval = .slow
        settings.confirmBeforeTerminating = false
        settings.forceQuitUnresponsive = false
        settings.openUsingHTTPS = true
        settings.appearance = .dark
        settings.showAllPorts = true
        settings.showPortCountInMenuBar = false
        settings.hideInactiveWorkspacesInPopover = true

        let next = reopened()

        XCTAssertEqual(next.refreshInterval, .slow)
        XCTAssertFalse(next.confirmBeforeTerminating)
        XCTAssertFalse(next.forceQuitUnresponsive)
        XCTAssertTrue(next.openUsingHTTPS)
        XCTAssertEqual(next.appearance, .dark)
        XCTAssertTrue(next.showAllPorts)
        XCTAssertFalse(next.showPortCountInMenuBar)
        XCTAssertTrue(next.hideInactiveWorkspacesInPopover)
        XCTAssertFalse(next.isUsingDefaults)
    }

    func testResetWritesTheDefaultsBackToDiskRatherThanOnlyToMemory() {
        let settings = AppSettings(defaults: defaults)
        settings.refreshInterval = .fast
        settings.showAllPorts = true
        settings.appearance = .light

        settings.resetToDefaults()

        XCTAssertTrue(settings.isUsingDefaults)

        let next = reopened()

        XCTAssertEqual(next.refreshInterval, .normal)
        XCTAssertFalse(next.showAllPorts)
        XCTAssertEqual(next.appearance, .system)
        XCTAssertTrue(next.isUsingDefaults)
    }

    /// The reset control is switched off while there is nothing to reset, so the flag it
    /// reads has to notice a single changed preference.
    func testOneChangedPreferenceIsEnoughToLeaveTheDefaults() {
        let settings = AppSettings(defaults: defaults)

        settings.showPortCountInMenuBar = false

        XCTAssertFalse(settings.isUsingDefaults)

        settings.showPortCountInMenuBar = true

        XCTAssertTrue(settings.isUsingDefaults)
    }
}
