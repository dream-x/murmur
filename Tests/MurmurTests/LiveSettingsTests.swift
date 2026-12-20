import XCTest
@testable import murmur

final class LiveSettingsTests: XCTestCase {
    func testNeverAttachToAnotherMeeting() {
        XCTAssertFalse(LiveTransition.mayStart(confirmed: false, sameSession: true))
        XCTAssertFalse(LiveTransition.mayStart(confirmed: true, sameSession: false))
        XCTAssertTrue(LiveTransition.mayStart(confirmed: true, sameSession: true))
        XCTAssertEqual(LiveTransition.next(active: true, sameSession: false, paused: true, nowPaused: false), .detach)
        XCTAssertEqual(LiveTransition.next(active: false, sameSession: true, paused: false, nowPaused: true), .idle)
    }
    func testPauseAndResumeWithinMeeting() {
        XCTAssertEqual(LiveTransition.next(active: true, sameSession: true, paused: false, nowPaused: true), .pause)
        XCTAssertEqual(LiveTransition.next(active: true, sameSession: true, paused: true, nowPaused: false), .resume)
        XCTAssertEqual(LiveTransition.next(active: true, sameSession: true, paused: false, nowPaused: false), .idle)
    }
    func testFindSettings() {
        XCTAssertTrue(SettingsPage.live.matches(" sol "))
        XCTAssertTrue(SettingsPage.live.matches("подсказки"))
        XCTAssertTrue(SettingsPage.record.matches("hotkey"))
        XCTAssertTrue(SettingsPage.speech.matches("whisper"))
        XCTAssertFalse(SettingsPage.system.matches("whisper"))
    }
    @MainActor
    func testManualPreferencePersists() throws {
        let name = "MurmurTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let panel = LivePanel(preferences: store)
        panel.automatic = false
        let reopened = LivePanel(preferences: store)
        XCTAssertFalse(reopened.automatic)
        reopened.hear(true, "Когда встреча?")
        XCTAssertFalse(reopened.busy)
    }
}
