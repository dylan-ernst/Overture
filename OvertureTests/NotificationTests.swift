import XCTest
@testable import Overture

/// Records what would have been shown, and answers the permission question as told.
private final class RecordingNotifier: UserNotifying, @unchecked Sendable {
    var current: NotificationPermission
    var answer: Bool
    var deliveryError: Error?
    private(set) var prompts = 0
    private(set) var delivered: [(title: String, body: String)] = []

    init(permission: NotificationPermission = .allowed, answer: Bool = true) {
        self.current = permission
        self.answer = answer
    }

    func permission() async -> NotificationPermission { current }

    func requestPermission() async throws -> Bool {
        prompts += 1
        current = answer ? .allowed : .denied
        return answer
    }

    func deliver(title: String, body: String) async throws {
        if let deliveryError { throw deliveryError }
        delivered.append((title, body))
    }
}

@MainActor
final class AlertNotifierTests: XCTestCase {
    /// A fresh suite per test, since XCTest makes a new instance for each.
    private let suiteName = "OvertureTests-\(UUID().uuidString)"

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func make(_ notifier: RecordingNotifier) -> (AlertNotifier, AppSettings, ActivityLog) {
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        let activity = ActivityLog()
        return (AlertNotifier(notifier: notifier, settings: settings, activity: activity), settings, activity)
    }

    private func event(_ message: String, at date: Date = Date()) -> ActivityEvent {
        ActivityEvent(date: date, kind: .failure, message: message)
    }

    func testAnAlertIsShownWithItsTitleAndTheEventAsItsBody() async {
        let notifier = RecordingNotifier()
        let (alerts, _, _) = make(notifier)

        await alerts.handle(event("API exited with code 1."), as: .serviceCrashed)

        XCTAssertEqual(notifier.delivered.map(\.title), ["Service crashed"])
        XCTAssertEqual(notifier.delivered.map(\.body), ["API exited with code 1."])
    }

    func testRecordingAnAlertReachesTheHandlerAndAPlainEventDoesNot() {
        let activity = ActivityLog()
        var seen: [AlertKind] = []
        activity.alertHandler = { _, kind in seen.append(kind) }

        activity.record(.info, "Found 3 development services.")
        activity.record(.failure, "API exited with code 1.", about: .service(nil), alert: .serviceCrashed)

        XCTAssertEqual(seen, [.serviceCrashed])
        XCTAssertEqual(activity.events.count, 2, "An alert is still an ordinary entry in the log")
    }

    func testASwitchedOffAlertIsNotShown() async {
        let notifier = RecordingNotifier()
        let (alerts, settings, _) = make(notifier)
        settings.setAlert(.workspaceStarted, enabled: false)

        await alerts.handle(event("Started the Mint Theory workspace."), as: .workspaceStarted)
        await alerts.handle(event("API exited with code 1."), as: .serviceCrashed)

        XCTAssertEqual(notifier.delivered.map(\.title), ["Service crashed"])
    }

    func testTheSameAlertIsShownOnceAMinute() async {
        let notifier = RecordingNotifier()
        let (alerts, _, _) = make(notifier)
        let start = Date()

        await alerts.handle(event("API exited with code 1.", at: start), as: .serviceCrashed)
        await alerts.handle(event("API exited with code 1.", at: start.addingTimeInterval(5)), as: .serviceCrashed)
        await alerts.handle(event("Web exited with code 1.", at: start.addingTimeInterval(6)), as: .serviceCrashed)
        await alerts.handle(event("API exited with code 1.", at: start.addingTimeInterval(61)), as: .serviceCrashed)

        XCTAssertEqual(notifier.delivered.map(\.body), [
            "API exited with code 1.",
            "Web exited with code 1.",
            "API exited with code 1.",
        ])
    }

    func testThePromptWaitsForTheFirstAlertAndComesOnce() async {
        let notifier = RecordingNotifier(permission: .notDetermined)
        let (alerts, _, _) = make(notifier)

        await alerts.refreshPermission()
        XCTAssertEqual(notifier.prompts, 0, "Reading the permission never asks")

        await alerts.handle(event("one"), as: .serviceCrashed)
        await alerts.handle(event("two"), as: .serviceCrashed)

        XCTAssertEqual(notifier.prompts, 1)
        XCTAssertEqual(notifier.delivered.count, 2)
    }

    func testARefusedPermissionIsSaidOnceInTheLog() async {
        let notifier = RecordingNotifier(permission: .notDetermined, answer: false)
        let (alerts, _, activity) = make(notifier)

        await alerts.handle(event("one"), as: .serviceCrashed)
        await alerts.handle(event("two"), as: .serviceCrashed)

        XCTAssertTrue(notifier.delivered.isEmpty)
        XCTAssertEqual(alerts.permission, .denied)
        XCTAssertEqual(activity.events.filter { $0.message.contains("turned off") }.count, 1)
    }

    func testAFailedDeliveryIsSaidOnceInTheLog() async {
        struct Refused: LocalizedError { var errorDescription: String? { "Refused." } }
        let notifier = RecordingNotifier()
        notifier.deliveryError = Refused()
        let (alerts, _, activity) = make(notifier)

        await alerts.handle(event("one"), as: .serviceCrashed)
        await alerts.handle(event("two"), as: .serviceCrashed)

        XCTAssertEqual(activity.events.filter { $0.message.contains("could not be shown") }.count, 1)
    }

    /// Through a real UserDefaults suite and a second instance, so the switch is proven to
    /// be written to disk, not only held in memory.
    func testAlertSwitchesSurviveARelaunchAndReset() {
        let settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertTrue(AlertKind.allCases.allSatisfy(settings.isAlertEnabled), "Every alert starts on")

        settings.setAlert(.portConflict, enabled: false)
        XCTAssertFalse(settings.isUsingDefaults)

        let reopened = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertFalse(reopened.isAlertEnabled(.portConflict))
        XCTAssertTrue(reopened.isAlertEnabled(.serviceCrashed))

        reopened.resetToDefaults()
        XCTAssertTrue(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).isAlertEnabled(.portConflict))
    }

    func testAnUnknownStoredAlertNameIsIgnored() {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(["portConflict", "somethingFromTheFuture"], forKey: "disabledAlerts")

        let settings = AppSettings(defaults: defaults)

        XCTAssertFalse(settings.isAlertEnabled(.portConflict))
        XCTAssertTrue(settings.isAlertEnabled(.serviceCrashed))
    }
}

@MainActor
private final class FakeLoginItem: LoginItemControlling {
    var status: LoginItemStatus = .disabled
    var failure: Error?
    var nextStatusAfterRegister: LoginItemStatus = .enabled
    private(set) var openedSettings = false

    func register() throws {
        if let failure { throw failure }
        status = nextStatusAfterRegister
    }

    func unregister() throws {
        if let failure { throw failure }
        status = .disabled
    }

    func openSystemSettings() { openedSettings = true }
}

@MainActor
final class LaunchAtLoginTests: XCTestCase {
    func testTurningItOnAndOffFollowsWhatMacOSReports() {
        let item = FakeLoginItem()
        let login = LaunchAtLogin(item: item, activity: ActivityLog())
        XCTAssertFalse(login.isOn)

        login.setEnabled(true)
        XCTAssertEqual(login.status, .enabled)

        login.setEnabled(false)
        XCTAssertEqual(login.status, .disabled)
    }

    func testWaitingForApprovalCountsAsOn() {
        let item = FakeLoginItem()
        item.nextStatusAfterRegister = .requiresApproval
        let login = LaunchAtLogin(item: item, activity: ActivityLog())

        login.setEnabled(true)

        XCTAssertTrue(login.isOn, "The switch must not flip back while macOS waits for the user")
        XCTAssertEqual(login.status, .requiresApproval)
    }

    func testAFailureIsShownAndLogged() {
        struct Denied: LocalizedError { var errorDescription: String? { "Operation not permitted." } }
        let item = FakeLoginItem()
        item.failure = Denied()
        let activity = ActivityLog()
        let login = LaunchAtLogin(item: item, activity: activity)

        login.setEnabled(true)

        XCTAssertFalse(login.isOn)
        XCTAssertEqual(login.lastError, "Operation not permitted.")
        XCTAssertEqual(activity.events.first?.kind, .failure)
    }

    func testAChangeMadeInSystemSettingsIsPickedUpOnRefresh() {
        let item = FakeLoginItem()
        let login = LaunchAtLogin(item: item, activity: ActivityLog())

        item.status = .enabled
        XCTAssertFalse(login.isOn)
        login.refresh()
        XCTAssertTrue(login.isOn)
    }
}
