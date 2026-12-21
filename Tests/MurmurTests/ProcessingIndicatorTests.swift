import AppKit
import XCTest
@testable import murmur

final class ProcessingIndicatorTests: XCTestCase {
    @MainActor
    func testProgressLabels() {
        for value in [0.0, 0.009, -1, .nan, .infinity] {
            XCTAssertNil(ProcessingIndicator.percent(value))
        }
        XCTAssertEqual(ProcessingIndicator.percent(0.42), "42%")
        XCTAssertEqual(ProcessingIndicator.percent(1), "100%")
    }

    @MainActor
    func testFixedSizeMotionAndStop() async throws {
        _ = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        let indicator = ProcessingIndicator()
        indicator.display(on: button, reducedMotion: false)
        let first = try XCTUnwrap(button.image)
        try await Task.sleep(nanoseconds: 260_000_000)
        let second = try XCTUnwrap(button.image)
        XCTAssertEqual(first.size, second.size)
        XCTAssertTrue(second.isTemplate)
        XCTAssertNotEqual(first.tiffRepresentation, second.tiffRepresentation)
        indicator.stop()
        button.image = nil
        try await Task.sleep(nanoseconds: 170_000_000)
        XCTAssertNil(button.image)
        indicator.display(on: button, reducedMotion: true)
        let still = button.image
        try await Task.sleep(nanoseconds: 170_000_000)
        XCTAssertTrue(button.image === still)
    }
}
